using Mooziac.Core.Support;
using Mooziac.Services.Audio;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Windows.System;

namespace Mooziac.Services.Input;

/// <summary>
/// Single source of truth for flyout keyboard media commands:
/// Left/Right Arrow (4s / 8s repeat / 15s Alt / 30s Shift), Up/Down Arrow (±5% volume), Space (Play/Pause).
/// Mirrors KeyboardCommandHandler.swift.
/// </summary>
public static class KeyboardCommandHandler
{
    public static bool Handle(
        VirtualKey key,
        bool ctrlHeld,
        bool shiftHeld,
        bool altHeld,
        bool isRepeat,
        Action<string> showOverlay)
    {
        if (ctrlHeld) return false;

        switch (key)
        {
            case VirtualKey.Left:
            {
                double step = shiftHeld ? 30.0 : (altHeld ? 15.0 : (isRepeat ? 8.0 : 4.0));
                NowPlayingManager.Shared.Rewind(step);
                double curr = NowPlayingManager.Shared.CurrentState.GetAccurateTime();
                double newTime = Math.Max(0.0, curr - step);
                showOverlay($"Rewind {(int)step}s: {StringHelpers.FormatTime(newTime)}");
                return true;
            }

            case VirtualKey.Right:
            {
                double step = shiftHeld ? 30.0 : (altHeld ? 15.0 : (isRepeat ? 8.0 : 4.0));
                NowPlayingManager.Shared.FastForward(step);
                double curr = NowPlayingManager.Shared.CurrentState.GetAccurateTime();
                double dur = NowPlayingManager.Shared.CurrentState.Duration;
                if (dur > 5.0 && (curr + step) >= (dur - 1.5))
                {
                    string msg = PlaylistPlaybackController.Shared.HasActiveContext
                        ? "Next Track in Playlist"
                        : $"Forward {(int)step}s: {StringHelpers.FormatTime(dur)}";
                    showOverlay(msg);
                }
                else
                {
                    double newTime = dur > 0 ? Math.Min(dur, curr + step) : curr + step;
                    showOverlay($"Forward {(int)step}s: {StringHelpers.FormatTime(newTime)}");
                }
                return true;
            }

            case VirtualKey.Up:
            {
                float curr = AppVolumeManager.Shared.GetEffectiveVolume();
                float next = Math.Clamp(curr + 0.05f, 0.0f, 1.0f);
                AppVolumeManager.Shared.SetEffectiveVolume(next);
                int pct = (int)Math.Round(next * 100.0f);
                string prefix = AppVolumeManager.Shared.IsAppVolumeOnly ? "App Sound: " : "Volume: ";
                showOverlay($"{prefix}{pct}%");
                return true;
            }

            case VirtualKey.Down:
            {
                float curr = AppVolumeManager.Shared.GetEffectiveVolume();
                float next = Math.Clamp(curr - 0.05f, 0.0f, 1.0f);
                AppVolumeManager.Shared.SetEffectiveVolume(next);
                int pct = (int)Math.Round(next * 100.0f);
                string prefix = AppVolumeManager.Shared.IsAppVolumeOnly ? "App Sound: " : "Volume: ";
                showOverlay($"{prefix}{pct}%");
                return true;
            }

            case VirtualKey.Space:
            {
                bool targetPlaying = !NowPlayingManager.Shared.CurrentState.IsPlaying;
                NowPlayingManager.Shared.TogglePlayPause();
                showOverlay(targetPlaying ? "Play" : "Pause");
                return true;
            }

            default:
                return false;
        }
    }
}
