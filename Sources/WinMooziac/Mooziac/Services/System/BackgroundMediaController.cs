using System.Runtime.InteropServices;

namespace Mooziac.Services.System;

/// <summary>
/// Prevents system idle sleep strictly while audio or video is actively playing,
/// releasing the assertion 2s after pausing to protect battery life.
/// Mirrors BackgroundMediaController.swift.
/// </summary>
public sealed partial class BackgroundMediaController
{
    private static readonly Lazy<BackgroundMediaController> LazyInstance = new(() => new BackgroundMediaController());
    public static BackgroundMediaController Shared => LazyInstance.Value;

    private const uint ES_SYSTEM_REQUIRED = 0x00000001;
    private const uint ES_CONTINUOUS = 0x80000000;

    [LibraryImport("kernel32.dll")]
    private static partial uint SetThreadExecutionState(uint esFlags);

    private readonly object _lock = new();
    private CancellationTokenSource? _releaseCts;
    private bool _isPreventingSleep;
    private bool _isAudioPlaying;
    private bool _isVideoPlaying;

    private BackgroundMediaController() { }

    public void UpdateAudioPlaying(bool isPlaying)
    {
        lock (_lock)
        {
            _isAudioPlaying = isPlaying;
            EvaluateLocked();
        }
    }

    public void UpdateVideoPlaying(bool isPlaying)
    {
        lock (_lock)
        {
            _isVideoPlaying = isPlaying;
            EvaluateLocked();
        }
    }

    public void StopMonitoring()
    {
        lock (_lock)
        {
            _releaseCts?.Cancel();
            _releaseCts = null;
            _isAudioPlaying = false;
            _isVideoPlaying = false;
            ReleaseImmediateLocked();
        }
    }

    private void EvaluateLocked()
    {
        if (_isAudioPlaying || _isVideoPlaying)
        {
            _releaseCts?.Cancel();
            _releaseCts = null;
            if (!_isPreventingSleep)
            {
                _ = SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED);
                _isPreventingSleep = true;
            }
        }
        else if (_isPreventingSleep && _releaseCts is null)
        {
            var cts = new CancellationTokenSource();
            _releaseCts = cts;
            _ = Task.Delay(2000, cts.Token).ContinueWith(t =>
            {
                if (t.IsCanceled) return;
                lock (_lock)
                {
                    if (!_isAudioPlaying && !_isVideoPlaying)
                        ReleaseImmediateLocked();
                }
            }, TaskScheduler.Default);
        }
    }

    private void ReleaseImmediateLocked()
    {
        if (_isPreventingSleep)
        {
            _ = SetThreadExecutionState(ES_CONTINUOUS);
            _isPreventingSleep = false;
        }
    }
}
