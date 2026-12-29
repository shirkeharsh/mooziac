using Microsoft.UI.Dispatching;
using Mooziac.Core.Settings;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace Mooziac.Services.Audio;

/// <summary>
/// Monitors WASAPI default audio render endpoint changes using IMMNotificationClient.
/// Automatically pauses active playback when headphones/DAC are disconnected (suppressed during sleep/lock).
/// Mirrors AudioRouteMonitor.swift.
/// </summary>
public sealed class AudioRouteMonitor : IMMNotificationClient, IDisposable
{
    private static readonly Lazy<AudioRouteMonitor> LazyInstance = new(() => new AudioRouteMonitor());
    public static AudioRouteMonitor Shared => LazyInstance.Value;

    public bool IsAutoPauseOnDisconnectEnabled
    {
        get => SettingsService.Shared.Read(d => d.AutoPauseOnDisconnect);
        set => SettingsService.Shared.Update(d => d.AutoPauseOnDisconnect = value);
    }

    public event Action? RouteChangedPauseRequested;
    public event Action<string>? DeviceChangedOverlayRequested;

    private MMDeviceEnumerator? _enumerator;
    private DispatcherQueue? _dispatcher;
    private string? _lastOutputDeviceId;
    private bool _isMonitoring;
    private bool _isSleepingOrLocked;

    private AudioRouteMonitor() { }

    public void StartMonitoring(DispatcherQueue? dispatcher = null)
    {
        if (_isMonitoring) return;
        _isMonitoring = true;
        _dispatcher = dispatcher ?? DispatcherQueue.GetForCurrentThread();

        try
        {
            _enumerator = new MMDeviceEnumerator();
            _lastOutputDeviceId = GetCurrentDefaultDeviceId();
            _enumerator.RegisterEndpointNotificationCallback(this);
        }
        catch
        {
            // WASAPI may be unavailable in headless test environments
        }
    }

    public void StopMonitoring()
    {
        if (!_isMonitoring) return;
        _isMonitoring = false;

        try
        {
            _enumerator?.UnregisterEndpointNotificationCallback(this);
            _enumerator?.Dispose();
        }
        catch { }
        _enumerator = null;
    }

    public void NotifySystemSleepingOrLocked() => _isSleepingOrLocked = true;

    public void NotifySystemWokeOrUnlocked()
    {
        _ = Task.Delay(500).ContinueWith(_ =>
        {
            _lastOutputDeviceId = GetCurrentDefaultDeviceId();
            _isSleepingOrLocked = false;
        }, TaskScheduler.Default);
    }

    public string CurrentOutputDeviceName
    {
        get
        {
            try
            {
                using var temp = _enumerator is null ? new MMDeviceEnumerator() : null;
                var en = _enumerator ?? temp;
                using var dev = en?.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
                return dev?.FriendlyName ?? "Windows Default Output";
            }
            catch { return "Windows Default Output"; }
        }
    }

    public int CurrentOutputSampleRateHz
    {
        get
        {
            try
            {
                using var temp = _enumerator is null ? new MMDeviceEnumerator() : null;
                var en = _enumerator ?? temp;
                using var dev = en?.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
                return dev?.AudioClient?.MixFormat?.SampleRate ?? 0;
            }
            catch { return 0; }
        }
    }

    private string? GetCurrentDefaultDeviceId()
    {
        try
        {
            return _enumerator?.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia)?.ID;
        }
        catch
        {
            return null;
        }
    }

    public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
    {
        if (!_isMonitoring || _isSleepingOrLocked) return;
        if (flow != DataFlow.Render || role != Role.Multimedia) return;

        string? prev = _lastOutputDeviceId;
        _lastOutputDeviceId = defaultDeviceId;

        if (!string.IsNullOrEmpty(prev) && !string.Equals(prev, defaultDeviceId, StringComparison.OrdinalIgnoreCase))
        {
            if (IsAutoPauseOnDisconnectEnabled)
            {
                void Dispatch()
                {
                    RouteChangedPauseRequested?.Invoke();
                    DeviceChangedOverlayRequested?.Invoke("Audio Device Changed (Paused)");
                }

                if (_dispatcher is not null && !_dispatcher.HasThreadAccess)
                    _dispatcher.TryEnqueue(Dispatch);
                else
                    Dispatch();
            }
        }
    }

    public void OnDeviceStateChanged(string deviceId, DeviceState newState) { }
    public void OnDeviceAdded(string pwstrDeviceId) { }
    public void OnDeviceRemoved(string deviceId) { }
    public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }

    public void Dispose() => StopMonitoring();
}
