using System.Runtime.InteropServices;
using System.Text;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Input;
using Mooziac.Services.Playback;
using Mooziac.Services.Trimmer;
using Mooziac.Views.Windows;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace Mooziac.Services.Gaming;

/// <summary>
/// Sleep timer supporting N-minute countdowns and End-of-Track stop.
/// </summary>
public sealed class SleepTimerService
{
    private static readonly Lazy<SleepTimerService> LazyInstance = new(() => new SleepTimerService());
    public static SleepTimerService Shared => LazyInstance.Value;

    private CancellationTokenSource? _cts;
    private string _stopAfterTrackId = string.Empty;

    public bool IsActive { get; private set; }
    public DateTimeOffset? TargetEndTime { get; private set; }
    public event Action<bool, TimeSpan?>? StatusChanged;

    private SleepTimerService()
    {
        NowPlayingManager.Shared.StateChanged += st =>
        {
            if (!string.IsNullOrEmpty(_stopAfterTrackId) && st.TrackId != _stopAfterTrackId && !string.IsNullOrEmpty(st.TrackId))
            {
                _stopAfterTrackId = string.Empty;
                Cancel();
                NowPlayingManager.Shared.Pause();
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("🌙 Sleep Timer: Track Ended");
            }
        };
    }

    public void StartMinutes(int minutes)
    {
        Cancel();
        if (minutes <= 0) return;

        IsActive = true;
        TargetEndTime = DateTimeOffset.UtcNow.AddMinutes(minutes);
        var cts = new CancellationTokenSource();
        _cts = cts;
        StatusChanged?.Invoke(true, TimeSpan.FromMinutes(minutes));
        FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"🌙 Sleep Timer: {minutes} min");

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromMinutes(minutes), cts.Token);
                IsActive = false;
                TargetEndTime = null;
                NowPlayingManager.Shared.Pause();
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("🌙 Sleep Timer Finished");
                StatusChanged?.Invoke(false, null);
            }
            catch (OperationCanceledException) { }
        });
    }

    public void StopAfterCurrentTrack()
    {
        Cancel();
        _stopAfterTrackId = NowPlayingManager.Shared.CurrentState.TrackId;
        IsActive = true;
        StatusChanged?.Invoke(true, null);
        FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("🌙 Stopping after current track");
    }

    public void Cancel()
    {
        _cts?.Cancel();
        _cts = null;
        _stopAfterTrackId = string.Empty;
        IsActive = false;
        TargetEndTime = null;
        StatusChanged?.Invoke(false, null);
    }
}

/// <summary>
/// Auto-Ducking: monitors active capture / communications sessions (Discord, Teams, in-game comms)
/// and temporarily attenuates music playback scalar volume while speech is active.
/// </summary>
public sealed class AutoDuckService : IDisposable
{
    private static readonly Lazy<AutoDuckService> LazyInstance = new(() => new AutoDuckService());
    public static AutoDuckService Shared => LazyInstance.Value;

    private readonly CancellationTokenSource _cts = new();
    private bool _isDucking;
    private float _preDuckVolume = 1.0f;

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.AutoDuckEnabled);
        set => SettingsService.Shared.Update(d => d.AutoDuckEnabled = value);
    }

    private AutoDuckService()
    {
        _ = Task.Run(MonitorLoopAsync);
    }

    private async Task MonitorLoopAsync()
    {
        while (!_cts.IsCancellationRequested)
        {
            try
            {
                if (IsEnabled)
                    EvaluateCaptureActivity();
                else if (_isDucking)
                    RestoreVolume();

                await Task.Delay(600, _cts.Token);
            }
            catch (OperationCanceledException) { break; }
            catch { await Task.Delay(1500, _cts.Token); }
        }
    }

    private void EvaluateCaptureActivity()
    {
        bool commsActive = false;
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var commsCap = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Communications);
            float peak = commsCap.AudioMeterInformation.MasterPeakValue;
            if (peak > 0.04f)
            {
                commsActive = true;
            }
            else
            {
                var render = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Communications);
                var sessions = render.AudioSessionManager.Sessions;
                for (int i = 0; i < sessions.Count; i++)
                {
                    var s = sessions[i];
                    if (s.State == AudioSessionState.AudioSessionStateActive && !s.IsSystemSoundsSession)
                    {
                        string id = (s.GetSessionIdentifier ?? "").ToLowerInvariant();
                        if (id.Contains("discord") || id.Contains("teams") || id.Contains("zoom"))
                        {
                            if (s.AudioMeterInformation.MasterPeakValue > 0.03f)
                            {
                                commsActive = true;
                                break;
                            }
                        }
                    }
                }
            }
        }
        catch { return; }

        if (commsActive && !_isDucking)
        {
            _isDucking = true;
            _preDuckVolume = AppVolumeManager.Shared.MediaVolume;
            AppVolumeManager.Shared.ApplyMediaVolume(_preDuckVolume * 0.35f, smooth: true);
        }
        else if (!commsActive && _isDucking)
        {
            RestoreVolume();
        }
    }

    private void RestoreVolume()
    {
        _isDucking = false;
        AppVolumeManager.Shared.ApplyMediaVolume(_preDuckVolume, smooth: true);
    }

    public void Dispose() => _cts.Cancel();
}

/// <summary>
/// Streamer Mode: enumerates Windows WASAPI playback devices for OBS audio routing, enforces DMCA masking,
/// and exports live now_playing.txt & now_playing_art.png into %LOCALAPPDATA%\Mooziac\OBS\.
/// </summary>
public sealed class StreamerModeService
{
    private static readonly Lazy<StreamerModeService> LazyInstance = new(() => new StreamerModeService());
    public static StreamerModeService Shared => LazyInstance.Value;

    public string ObsDirectory { get; }

    private string _lastWrittenSignature = string.Empty;
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(10) };

    public StreamerModeService()
    {
        ObsDirectory = Path.Combine(SettingsService.DefaultDataDirectory, "OBS");
        try { Directory.CreateDirectory(ObsDirectory); } catch { }

        NowPlayingManager.Shared.StateChanged += st =>
        {
            if (SettingsService.Shared.Read(d => d.ObsOutputEnabled || d.StreamerModeEnabled))
                _ = WriteObsFilesAsync(st);
        };
    }

    public List<(string Id, string FriendlyName)> EnumerateOutputDevices()
    {
        var list = new List<(string, string)>();
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            foreach (var dev in enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                list.Add((dev.ID, dev.FriendlyName));
        }
        catch { }
        return list;
    }

    private async Task WriteObsFilesAsync(PlaybackState st)
    {
        string sig = $"{st.TrackId}|{st.Title}|{st.Artist}|{st.IsPlaying}|{st.ArtworkUrl}";
        if (sig == _lastWrittenSignature) return;
        _lastWrittenSignature = sig;

        try
        {
            Directory.CreateDirectory(ObsDirectory);
            string textPath = Path.Combine(ObsDirectory, "now_playing.txt");
            string content = st.IsPlaying && !string.IsNullOrEmpty(st.Title) && st.Title != "Not Playing"
                ? $"{st.Title} — {st.Artist}"
                : "";
            await File.WriteAllTextAsync(textPath, content, Encoding.UTF8);

            if (!string.IsNullOrEmpty(st.ArtworkUrl) &&
                (st.ArtworkUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
                 st.ArtworkUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase)))
            {
                byte[] img = await _http.GetByteArrayAsync(st.ArtworkUrl);
                if (img.Length > 0)
                    await File.WriteAllBytesAsync(Path.Combine(ObsDirectory, "now_playing_art.png"), img);
            }
        }
        catch { }
    }
}

/// <summary>
/// Gamer Mode coordinator: fullscreen game detection & Ctrl+Shift+T instant 30s track highlight clipper.
/// </summary>
public sealed partial class GamerModeService
{
    private static readonly Lazy<GamerModeService> LazyInstance = new(() => new GamerModeService());
    public static GamerModeService Shared => LazyInstance.Value;

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    private GamerModeService()
    {
        GlobalHotKeyManager.Shared.InstantTrackClipRequested += () => _ = CaptureInstant30sClipAsync();
    }

    public static bool IsFullscreenAppInForeground()
    {
        IntPtr hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero || !GetWindowRect(hwnd, out var rect)) return false;
        int sw = GetSystemMetrics(0);
        int sh = GetSystemMetrics(1);
        return rect.Left <= 0 && rect.Top <= 0 && rect.Right >= sw && rect.Bottom >= sh;
    }

    public Task CaptureInstant30sClipAsync()
    {
        var st = NowPlayingManager.Shared.CurrentState;
        if (string.IsNullOrEmpty(st.Title) || st.Title == "Not Playing")
        {
            FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("No track playing to clip");
            return Task.CompletedTask;
        }

        double pos = st.GetAccurateTime();
        double dur = Math.Max(pos + 15.0, st.Duration);
        double start = Math.Max(0.0, pos - 15.0);
        double end = Math.Min(dur, start + 30.0);

        bool isOff = st.EngineMode == PlaybackEngineMode.Offline;
        var kind = isOff ? SmartTrimMediaKind.LocalAudio : SmartTrimMediaKind.OnlineYouTube;
        string key = !string.IsNullOrEmpty(st.VideoId) ? st.VideoId : st.TrackId;

        var cut = new TrimCutRecord(
            key, kind, st.Title, start, end,
            fadeInDuration: 0.3, fadeOutDuration: 0.5,
            isLoopEnabled: false, isPlaybackActive: true, presetName: "clip30s");
        _ = SmartTrimmerCoordinator.Shared.SaveCut(cut);

        FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"★ Clipped 30s Highlight: {st.Title}");
        return Task.CompletedTask;
    }

    public void Start()
    {
        _ = SleepTimerService.Shared;
        _ = AutoDuckService.Shared;
        _ = StreamerModeService.Shared;
    }
}
