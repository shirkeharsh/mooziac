using System.Text.Json;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Settings;
using Mooziac.Services.Library;

namespace Mooziac.Services.Playback;

/// <summary>
/// Processes incoming WebView2 nowPlayingHandler messages and maintains unified PlaybackState.
/// Mirrors ObserverBridge.swift.
/// </summary>
public sealed class ObserverBridge
{
    private static readonly Lazy<ObserverBridge> LazyInstance = new(() => new ObserverBridge());
    public static ObserverBridge Shared => LazyInstance.Value;

    public PlaybackState CurrentState { get; private set; } = new();
    public PlaybackEngineMode EngineMode { get; set; } = PlaybackEngineMode.Online;
    public RepeatMode RepeatMode { get; set; } = RepeatMode.Off;
    public bool IsShuffleActive { get; set; }
    public bool IsWebTextFieldFocused { get; private set; }
    public bool IsRestoringAfterTermination { get; private set; }

    public event Action<PlaybackState>? StateChanged;
    public event Action<string, double, double, string>? VideoEnded;
    public event Action<string, int, string>? PlaybackError;
    public event Action<bool>? AdStateChanged;
    public event Action? OnlineStartedWhileOffline;

    private string _currentVideoId = string.Empty;
    private double _lastTrackChangeTime;

    public void SetWebTextFieldFocused(bool focused) => IsWebTextFieldFocused = focused;

    public void HandleWebContentTermination() => IsRestoringAfterTermination = true;

    public void MarkTerminationRecoveryComplete() => IsRestoringAfterTermination = false;

    public void NotifyStateChanged(PlaybackState state)
    {
        CurrentState = state;
        StateChanged?.Invoke(state);
    }

    public void HandleMessage(JsonElement dict)
    {
        if (IsRestoringAfterTermination) return;

        if (dict.TryGetProperty("event", out var evtEl))
        {
            string evt = evtEl.GetString() ?? "";
            if (evt == "focusChanged")
            {
                IsWebTextFieldFocused = dict.TryGetProperty("isTextField", out var tf) && tf.GetBoolean();
                return;
            }
            if (evt == "videoEnded")
            {
                bool endedIsAd = dict.TryGetProperty("isAd", out var adE) && adE.GetBoolean();
                if (endedIsAd) return;
                string vid = GetStr(dict, "videoId");
                double pos = GetDouble(dict, "currentTime");
                double dur = GetDouble(dict, "duration");
                string src = GetStr(dict, "source");
                VideoEnded?.Invoke(vid, pos, dur, src);
                return;
            }
            if (evt == "playbackError")
            {
                string vid = GetStr(dict, "videoId");
                int code = dict.TryGetProperty("code", out var cEl) && cEl.TryGetInt32(out int c) ? c : 0;
                string reason = GetStr(dict, "reason");
                PlaybackError?.Invoke(vid, code, reason);
                return;
            }
        }

        bool isAd = dict.TryGetProperty("isAd", out var isAdEl) && isAdEl.GetBoolean();
        bool isPlaying = dict.TryGetProperty("isPlaying", out var isPlayEl) && isPlayEl.GetBoolean();
        string title = GetStr(dict, "title").Trim();
        string artist = GetStr(dict, "artist").Trim();
        string album = GetStr(dict, "album");
        string artworkUrl = GetStr(dict, "artworkUrl");
        double currentTime = GetDouble(dict, "currentTime");
        double duration = GetDouble(dict, "duration");
        double playbackRate = dict.TryGetProperty("playbackRate", out var prEl) && prEl.ValueKind == JsonValueKind.Number ? prEl.GetDouble() : 1.0;
        string pageUrl = GetStr(dict, "pageUrl");
        string videoId = GetStr(dict, "videoId");
        string msgTrackId = GetStr(dict, "trackID");
        if (string.IsNullOrEmpty(msgTrackId))
            msgTrackId = !string.IsNullOrEmpty(videoId) ? videoId : $"{title}_{artist}";

        if (isAd)
        {
            AdStateChanged?.Invoke(true);
            CurrentState.IsPlaying = isPlaying;
            CurrentState.CurrentTime = currentTime;
            CurrentState.Duration = duration;
            CurrentState.PlaybackRate = playbackRate;
            CurrentState.HostTimestampSec = PlaybackState.CurrentMonotonicSeconds();
            CurrentState.IsAd = true;
            StateChanged?.Invoke(CurrentState);
            return;
        }

        if (EngineMode == PlaybackEngineMode.Offline)
        {
            if (isPlaying && !string.IsNullOrEmpty(title) && title != "Not Playing")
            {
                EngineMode = PlaybackEngineMode.Online;
                OnlineStartedWhileOffline?.Invoke();
            }
            else
            {
                return;
            }
        }

        double now = PlaybackState.CurrentMonotonicSeconds();
        bool trackChanged = !string.IsNullOrEmpty(title) && title != "Not Playing" &&
                            (msgTrackId != _currentVideoId || title != CurrentState.Title);

        if (trackChanged)
        {
            _currentVideoId = msgTrackId;
            currentTime = 0.0;
            _lastTrackChangeTime = now;

            HistoryManager.Shared.TrackDidStartOnline(title, artist, album, artworkUrl, videoId, duration);

            SettingsService.Shared.Update(d =>
            {
                d.LastTitle = title;
                d.LastArtist = artist;
                d.LastArtwork = artworkUrl;
                d.LastVideoId = videoId;
                d.LastUrl = pageUrl;
                d.LastDuration = duration;
            });
        }
        else if (!string.IsNullOrEmpty(msgTrackId) && msgTrackId != _currentVideoId &&
                 (string.IsNullOrEmpty(title) || title == "Not Playing"))
        {
            return;
        }

        SettingsService.Shared.Update(d => d.LastTime = currentTime);

        bool jsLiked = dict.TryGetProperty("isLiked", out var lkEl) && lkEl.GetBoolean();
        bool localLiked = !string.IsNullOrEmpty(videoId) && LikedSongsManager.Shared.IsLiked(videoId);
        bool effectiveLiked = localLiked || (LikedSongsManager.Shared.IsSignedIn && jsLiked &&
            !PlaylistSyncManager.Shared.WasUnliked(videoId));

        string itag = GetStr(dict, "audioItag").Trim();
        bool isHq = itag is "141" or "251";
        string qualityDesc = itag switch
        {
            "141" => "256 kbps AAC (High Quality)",
            "251" => "160 kbps Opus (High Quality)",
            "140" => "128 kbps AAC (Standard Quality)",
            "139" or "249" or "250" => "48–64 kbps (Low Quality)",
            _ => isPlaying && !string.IsNullOrEmpty(itag) ? $"Audio itag {itag}" : "Standard Quality"
        };

        var newState = new PlaybackState
        {
            Title = title,
            Artist = artist,
            Album = album,
            ArtworkUrl = artworkUrl,
            IsPlaying = isPlaying,
            CurrentTime = currentTime,
            Duration = duration,
            PageUrl = pageUrl,
            VideoId = videoId,
            TrackId = msgTrackId,
            HostTimestampSec = now,
            PlaybackRate = playbackRate,
            IsLiked = effectiveLiked,
            IsShuffleOn = dict.TryGetProperty("isShuffle", out var shEl) && shEl.GetBoolean(),
            IsRepeatOn = dict.TryGetProperty("isRepeat", out var rpEl) && rpEl.GetBoolean(),
            RepeatMode = RepeatMode,
            EngineMode = EngineMode,
            CurrentAudioQuality = qualityDesc,
            IsHighQualityStream = isHq,
            AudioItag = itag,
            IsAd = false,
            HasVideo = dict.TryGetProperty("hasVideo", out var hvEl) && hvEl.GetBoolean()
        };

        CurrentState = newState;
        StateChanged?.Invoke(newState);
    }

    public double LastTrackChangeTime => _lastTrackChangeTime;

    private static string GetStr(JsonElement el, string prop) =>
        el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.String ? (v.GetString() ?? string.Empty) : string.Empty;

    private static double GetDouble(JsonElement el, string prop) =>
        el.TryGetProperty(prop, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : 0.0;
}
