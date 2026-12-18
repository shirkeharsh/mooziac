using System.Diagnostics;
using Mooziac.Core.Models;
using Windows.Media;
using Windows.Storage.Streams;

namespace Mooziac.Services.System;

/// <summary>
/// Integrates Mooziac with Windows SystemMediaTransportControls via unpackaged HWND COM interop.
/// Includes a 4-second wake/unlock grace period suppressing spurious OS media resume triggers.
/// </summary>
public sealed class SystemMediaTransportController
{
    private static readonly Lazy<SystemMediaTransportController> LazyInstance = new(() => new SystemMediaTransportController());
    public static SystemMediaTransportController Shared => LazyInstance.Value;

    private SystemMediaTransportControls? _smtc;
    private double _lastWakeUnlockSec;
    private string _lastArtworkUrl = string.Empty;
    private string _lastTrackSignature = string.Empty;

    public bool IsPreventAutoplayOnWakeEnabled { get; set; } = true;
    public Func<bool>? IsYouTubeModeActive { get; set; }
    public Func<bool>? IsCurrentlyPlaying { get; set; }

    public event Action? PlayRequested;
    public event Action? PauseRequested;
    public event Action? NextRequested;
    public event Action? PreviousRequested;
    public event Action<double>? SeekRequested;

    private SystemMediaTransportController() { }

    public void Initialize(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero || _smtc is not null) return;
        try
        {
            _smtc = SystemMediaTransportControlsInterop.GetForWindow(hwnd);
            _smtc.IsEnabled = true;
            _smtc.IsPlayEnabled = true;
            _smtc.IsPauseEnabled = true;
            _smtc.IsNextEnabled = true;
            _smtc.IsPreviousEnabled = true;
            _smtc.ButtonPressed += OnButtonPressed;
            _smtc.PlaybackPositionChangeRequested += OnPositionChangeRequested;
        }
        catch
        {
            _smtc = null;
        }
    }

    public void MarkWakeOrUnlock()
    {
        _lastWakeUnlockSec = Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
    }

    public void UpdateState(PlaybackState state)
    {
        if (_smtc is null) return;

        try
        {
            _smtc.PlaybackStatus = state.IsPlaying
                ? MediaPlaybackStatus.Playing
                : MediaPlaybackStatus.Paused;

            string sig = $"{state.TrackId}|{state.Title}|{state.Artist}|{state.Album}";
            if (sig != _lastTrackSignature)
            {
                _lastTrackSignature = sig;
                var updater = _smtc.DisplayUpdater;
                updater.Type = MediaPlaybackType.Music;
                updater.MusicProperties.Title = state.Title;
                updater.MusicProperties.Artist = state.Artist;
                updater.MusicProperties.AlbumTitle = state.Album;

                if (!string.IsNullOrEmpty(state.ArtworkUrl) && state.ArtworkUrl != _lastArtworkUrl)
                {
                    _lastArtworkUrl = state.ArtworkUrl;
                    if (Uri.TryCreate(state.ArtworkUrl, UriKind.Absolute, out var uri))
                    {
                        updater.Thumbnail = RandomAccessStreamReference.CreateFromUri(uri);
                    }
                }
                else if (string.IsNullOrEmpty(state.ArtworkUrl))
                {
                    _lastArtworkUrl = string.Empty;
                    updater.Thumbnail = null;
                }

                updater.Update();
            }

            if (state.Duration > 0)
            {
                var timeline = new SystemMediaTransportControlsTimelineProperties
                {
                    StartTime = TimeSpan.Zero,
                    MinSeekTime = TimeSpan.Zero,
                    Position = TimeSpan.FromSeconds(Math.Clamp(state.GetAccurateTime(), 0, state.Duration)),
                    MaxSeekTime = TimeSpan.FromSeconds(state.Duration),
                    EndTime = TimeSpan.FromSeconds(state.Duration)
                };
                _smtc.UpdateTimelineProperties(timeline);
            }
        }
        catch
        {
            // Transient WinRT SMTC errors must not interrupt playback
        }
    }

    private bool IsInWakeGracePeriod()
    {
        if (!IsPreventAutoplayOnWakeEnabled || _lastWakeUnlockSec <= 0) return false;
        double now = Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
        return (now - _lastWakeUnlockSec) < 4.0;
    }

    private void OnButtonPressed(SystemMediaTransportControls sender, SystemMediaTransportControlsButtonPressedEventArgs args)
    {
        if (IsYouTubeModeActive?.Invoke() == true) return;

        switch (args.Button)
        {
            case SystemMediaTransportControlsButton.Play:
                if (IsInWakeGracePeriod()) return;
                PlayRequested?.Invoke();
                break;

            case SystemMediaTransportControlsButton.Pause:
                PauseRequested?.Invoke();
                break;

            case SystemMediaTransportControlsButton.Next:
                NextRequested?.Invoke();
                break;

            case SystemMediaTransportControlsButton.Previous:
                PreviousRequested?.Invoke();
                break;

            case SystemMediaTransportControlsButton.Stop:
                PauseRequested?.Invoke();
                break;

            default:
                if (IsCurrentlyPlaying?.Invoke() == true)
                    PauseRequested?.Invoke();
                else if (!IsInWakeGracePeriod())
                    PlayRequested?.Invoke();
                break;
        }
    }

    private void OnPositionChangeRequested(SystemMediaTransportControls sender, PlaybackPositionChangeRequestedEventArgs args)
    {
        if (IsYouTubeModeActive?.Invoke() == true) return;
        SeekRequested?.Invoke(args.RequestedPlaybackPosition.TotalSeconds);
    }
}
