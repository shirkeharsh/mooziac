using System.Diagnostics;
using Mooziac.Core.Settings;
using NAudio.CoreAudioApi;

namespace Mooziac.Services.Audio;

/// <summary>
/// Thread-safe, ~35Hz-throttled WASAPI master volume controller using NAudio MMDeviceEnumerator.
/// Mirrors macOS VolumeController in EdgeVolumeEngine.swift.
/// </summary>
public sealed class SystemVolumeController
{
    private static readonly Lazy<SystemVolumeController> LazyInstance = new(() => new SystemVolumeController());
    public static SystemVolumeController Shared => LazyInstance.Value;

    private readonly object _stateLock = new();
    private readonly object _writeLock = new();

    private MMDevice? _cachedEndpoint;
    private double _lastDeviceQueryTime;

    private float _inMemoryVolume = 0.3f;
    private bool _isVolumeInitialized;

    private double _lastHardwareSetTime;
    private float _lastHardwareWrittenVolume = -1.0f;
    private float? _pendingHardwareVolume;
    private bool _isDispatchScheduled;
    private CancellationTokenSource? _persistCts;

    private SystemVolumeController()
    {
        float saved = SettingsService.Shared.Read(d => d.LastKnownSystemVolume);
        if (saved >= 0.0f && saved <= 1.0f)
            _inMemoryVolume = saved;

        _ = GetVolume();
    }

    private static double MonotonicSeconds() =>
        Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;

    private MMDevice? GetDefaultRenderDevice(bool forceRefresh = false)
    {
        double now = MonotonicSeconds();
        if (!forceRefresh && _cachedEndpoint is not null && (now - _lastDeviceQueryTime) < 2.0)
            return _cachedEndpoint;

        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var dev = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            _cachedEndpoint = dev;
            _lastDeviceQueryTime = now;
            return dev;
        }
        catch
        {
            return null;
        }
    }

    public float GetVolume()
    {
        lock (_stateLock)
        {
            if (_isVolumeInitialized) return _inMemoryVolume;
        }

        try
        {
            var dev = GetDefaultRenderDevice(forceRefresh: true);
            if (dev?.AudioEndpointVolume is { } endpointVol)
            {
                float v = Math.Clamp(endpointVol.MasterVolumeLevelScalar, 0.0f, 1.0f);
                lock (_stateLock)
                {
                    _inMemoryVolume = v;
                    _isVolumeInitialized = true;
                }
                return v;
            }
        }
        catch
        {
            // Fallback to in-memory/persisted value if WASAPI unavailable
        }

        lock (_stateLock) return _inMemoryVolume;
    }

    public void SetVolume(float volume)
    {
        float clamped = Math.Clamp(volume, 0.0f, 1.0f);
        lock (_stateLock)
        {
            _inMemoryVolume = clamped;
            _isVolumeInitialized = true;
        }

        DebouncePersistVolume(clamped);
        ScheduleHardwareWrite(clamped);
    }

    public void PersistVolumeToDefaults()
    {
        float v;
        lock (_stateLock) v = _inMemoryVolume;
        _persistCts?.Cancel();
        _persistCts = null;
        SettingsService.Shared.Update(d => d.LastKnownSystemVolume = v);
    }

    private void DebouncePersistVolume(float volume)
    {
        _persistCts?.Cancel();
        var cts = new CancellationTokenSource();
        _persistCts = cts;
        _ = Task.Delay(500, cts.Token).ContinueWith(t =>
        {
            if (!t.IsCanceled)
                SettingsService.Shared.Update(d => d.LastKnownSystemVolume = volume);
        }, TaskScheduler.Default);
    }

    private void ScheduleHardwareWrite(float targetVolume)
    {
        lock (_writeLock)
        {
            _pendingHardwareVolume = targetVolume;
            double now = MonotonicSeconds();
            double elapsed = now - _lastHardwareSetTime;

            if (elapsed >= 0.028 || targetVolume == 0.0f || targetVolume == 1.0f)
            {
                ExecuteHardwareWriteNow();
            }
            else if (!_isDispatchScheduled)
            {
                _isDispatchScheduled = true;
                int delayMs = Math.Max(1, (int)Math.Ceiling((0.028 - elapsed) * 1000.0));
                _ = Task.Delay(delayMs).ContinueWith(_ =>
                {
                    lock (_writeLock)
                    {
                        _isDispatchScheduled = false;
                        ExecuteHardwareWriteNow();
                    }
                }, TaskScheduler.Default);
            }
        }
    }

    private void ExecuteHardwareWriteNow()
    {
        if (!_pendingHardwareVolume.HasValue) return;
        float target = _pendingHardwareVolume.Value;
        _pendingHardwareVolume = null;

        if (Math.Abs(target - _lastHardwareWrittenVolume) < 0.003f && target != 0.0f && target != 1.0f)
            return;

        try
        {
            var dev = GetDefaultRenderDevice();
            if (dev?.AudioEndpointVolume is not { } endpointVol) return;

            float previous = _lastHardwareWrittenVolume;
            _lastHardwareSetTime = MonotonicSeconds();
            _lastHardwareWrittenVolume = target;

            endpointVol.MasterVolumeLevelScalar = target;
            if (target > 0.01f && (previous == 0.0f || endpointVol.Mute))
            {
                endpointVol.Mute = false;
            }
        }
        catch
        {
            _cachedEndpoint = null;
        }
    }
}
