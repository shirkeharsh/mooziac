using System.Globalization;
using Mooziac.Core.Services.Audio;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Audio;

/// <summary>
/// Manages unified app volume vs system master volume, -14 LUFS loudness normalization,
/// and smooth 250ms cosine JS gain ramps. Mirrors AppVolumeManager.swift.
/// </summary>
public sealed class AppVolumeManager
{
    private static readonly Lazy<AppVolumeManager> LazyInstance = new(() => new AppVolumeManager());
    public static AppVolumeManager Shared => LazyInstance.Value;

    private readonly Dictionary<string, double> _loudnessCache = new();
    private readonly object _cacheLock = new();
    private int _lastReportedPercent = -1;

    public float CurrentLoudnessAttenuation { get; private set; } = 1.0f;
    public double? CurrentTrackLoudnessDb { get; private set; }
    public string? CurrentTrackId { get; private set; }

    public Func<string, Task>? EvaluateWebJsAsync { get; set; }
    public event Action<int, bool>? VolumeOverlayRequested;
    public event Action<string>? StatusOverlayRequested;

    private AppVolumeManager() { }

    public bool IsLoudnessNormalizationEnabled
    {
        get => SettingsService.Shared.Read(d => d.LoudnessNormalizationEnabled);
        set
        {
            SettingsService.Shared.Update(d => d.LoudnessNormalizationEnabled = value);
            UpdateTrackLoudness(CurrentTrackId, CurrentTrackLoudnessDb, smooth: true);
            StatusOverlayRequested?.Invoke(value ? "Loudness Leveling: ON" : "Loudness Leveling: OFF");
        }
    }

    public bool IsAppVolumeOnly
    {
        get => SettingsService.Shared.Read(d => d.IsAppVolumeOnly);
        set
        {
            SettingsService.Shared.Update(d => d.IsAppVolumeOnly = value);
            if (value)
            {
                ApplyMediaVolume(MediaVolume, smooth: false);
                StatusOverlayRequested?.Invoke("Separate App Sound: ON");
            }
            else
            {
                ResetPlayerVolumeToMax(smooth: false);
                StatusOverlayRequested?.Invoke("System Sound: ON");
            }
        }
    }

    public float MediaVolume
    {
        get => Math.Clamp(SettingsService.Shared.Read(d => d.MediaVolume), 0.0f, 1.0f);
        set
        {
            float clamped = Math.Clamp(value, 0.0f, 1.0f);
            SettingsService.Shared.Update(d => d.MediaVolume = clamped);
            ApplyMediaVolume(clamped, smooth: false);
        }
    }

    public double? GetCachedTrackLoudness(string id)
    {
        if (string.IsNullOrEmpty(id)) return null;
        lock (_cacheLock)
            return _loudnessCache.TryGetValue(id, out double v) ? v : null;
    }

    public void CacheTrackLoudness(string id, double loudnessDb)
    {
        if (string.IsNullOrEmpty(id)) return;
        lock (_cacheLock)
            _loudnessCache[id] = loudnessDb;
    }

    public async Task PrefetchTrackLoudnessAsync(string videoId)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        if (GetCachedTrackLoudness(videoId).HasValue) return;

        try
        {
            var stream = await YtmClient.Shared.FetchDirectStreamUrlAsync(videoId);
            if (stream?.LoudnessDb is { } lDb)
                CacheTrackLoudness(videoId, lDb);
        }
        catch
        {
            // Best-effort prefetch
        }
    }

    public void UpdateTrackLoudness(string? trackId = null, double? loudnessDb = null, bool smooth = false)
    {
        if (!string.IsNullOrEmpty(trackId))
        {
            CurrentTrackId = trackId;
            if (loudnessDb.HasValue)
                CacheTrackLoudness(trackId, loudnessDb.Value);
        }

        double? resolved = loudnessDb ?? (!string.IsNullOrEmpty(trackId) ? GetCachedTrackLoudness(trackId) : null);
        CurrentTrackLoudnessDb = resolved;

        float nextAttenuation = LoudnessMath.ComputeAttenuation(
            resolved, IsLoudnessNormalizationEnabled, CurrentLoudnessAttenuation);
        CurrentLoudnessAttenuation = nextAttenuation;

        ReapplyCurrentVolume(smooth);
    }

    public void ReapplyCurrentVolume(bool smooth = false)
    {
        if (IsAppVolumeOnly)
            ApplyMediaVolume(MediaVolume, smooth);
        else
            ResetPlayerVolumeToMax(smooth);
    }

    public float GetEffectiveVolume() =>
        IsAppVolumeOnly ? MediaVolume : SystemVolumeController.Shared.GetVolume();

    public void SetEffectiveVolume(float vol)
    {
        float clamped = Math.Clamp(vol, 0.0f, 1.0f);
        int percent = (int)Math.Round(clamped * 100.0f);
        if (IsAppVolumeOnly)
        {
            MediaVolume = clamped;
            if (percent != _lastReportedPercent)
            {
                _lastReportedPercent = percent;
                VolumeOverlayRequested?.Invoke(percent, true);
            }
        }
        else
        {
            SystemVolumeController.Shared.SetVolume(clamped);
            if (percent != _lastReportedPercent)
            {
                _lastReportedPercent = percent;
                VolumeOverlayRequested?.Invoke(percent, false);
            }
        }
    }

    public void ResetVolumeOverlayTracking() => _lastReportedPercent = -1;

    public void ApplyMediaVolume(float vol, bool smooth = false)
    {
        float baseVol = Math.Clamp(vol, 0.0f, 1.0f);
        float effectiveVol = IsLoudnessNormalizationEnabled
            ? Math.Clamp(baseVol * CurrentLoudnessAttenuation, 0.0f, 1.0f)
            : baseVol;

        NativeAudioPlayer.Shared.SetVolume(effectiveVol);
        ApplyWebVolume(effectiveVol, smooth);
    }

    public void ResetPlayerVolumeToMax(bool smooth = false)
    {
        float effectiveVol = IsLoudnessNormalizationEnabled ? CurrentLoudnessAttenuation : 1.0f;
        NativeAudioPlayer.Shared.SetVolume(effectiveVol);
        ApplyWebVolume(effectiveVol, smooth);
    }

    private void ApplyWebVolume(float effectiveVol, bool smooth)
    {
        if (EvaluateWebJsAsync is null) return;
        string volStr = effectiveVol.ToString("0.####", CultureInfo.InvariantCulture);
        int volInt = (int)Math.Round(effectiveVol * 100.0f);

        string js = smooth
            ? $$"""
              (function() {
                  var v = document.querySelector('video');
                  if (!v) return;
                  var startVol = v.volume;
                  var targetVol = {{volStr}};
                  if (Math.abs(startVol - targetVol) < 0.01) {
                      v.volume = targetVol;
                      return;
                  }
                  var startTime = performance.now();
                  var duration = 250;
                  function ramp(now) {
                      var elapsed = now - startTime;
                      var progress = Math.min(1.0, elapsed / duration);
                      var ease = 0.5 - 0.5 * Math.cos(Math.PI * progress);
                      v.volume = Math.max(0.0, Math.min(1.0, startVol + (targetVol - startVol) * ease));
                      if (progress < 1.0) {
                          requestAnimationFrame(ramp);
                      } else {
                          v.volume = targetVol;
                          try {
                              var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                              if (p && typeof p.setVolume === 'function') p.setVolume(Math.round(targetVol * 100));
                          } catch(e) {}
                      }
                  }
                  requestAnimationFrame(ramp);
              })();
              """
            : $$"""
              (function() {
                  var v = document.querySelector('video');
                  if (v) v.volume = {{volStr}};
                  try {
                      var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                      if (p && typeof p.setVolume === 'function') p.setVolume({{volInt}});
                  } catch(e) {}
              })();
              """;

        _ = EvaluateWebJsAsync(js);
    }
}
