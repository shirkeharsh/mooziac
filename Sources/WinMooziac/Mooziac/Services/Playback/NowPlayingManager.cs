using System.Globalization;
using Microsoft.UI.Dispatching;
using Mooziac.Controls.Web;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Bridge;
using Mooziac.Services.Library;
using Mooziac.Services.System;
using Mooziac.Services.Web;

namespace Mooziac.Services.Playback;

/// <summary>
/// Central playback coordinator unifying WebView2 YTM online playback, NAudio offline playback,
/// ephemeral drag-and-drop playback, Windows SMTC, sleep/lock protection, and loudness leveling.
/// Mirrors NowPlayingManager.swift.
/// </summary>
public sealed class NowPlayingManager
{
    private static readonly Lazy<NowPlayingManager> LazyInstance = new(() => new NowPlayingManager());
    public static NowPlayingManager Shared => LazyInstance.Value;

    private readonly List<Action<PlaybackState>> _observers = [];
    private readonly object _obsLock = new();
    private DomHealthMonitor? _domHealthMonitor;

    private YTMWebView? _webView;
    private DispatcherQueue? _dispatcher;
    private WindowMessageSink? _sink;

    private double _lastTrackEndedSec;
    private double _lastOptimisticSkipSec;
    private string _lastObservedPlaybackKey = string.Empty;
    private bool _lastObservedIsPlaying;
    private double _lastDiscordDuration;
    private double _lastDiscordPosition;
    private double _lastDiscordHostSec;
    private double _lastDiscordRate = 1.0;

    public PlaybackState CurrentState { get; private set; } = new();
    public PlaybackEngineMode EngineMode { get; set; } = PlaybackEngineMode.Online;
    public RepeatMode RepeatMode { get; set; } = RepeatMode.Off;
    public bool IsShuffleActive { get; set; }

    public bool IsSystemSleeping { get; private set; }
    public bool IsScreenLocked { get; private set; }
    public double LastWakeUnlockSec { get; private set; }

    public bool IsWebTextFieldFocused => ObserverBridge.Shared.IsWebTextFieldFocused;
    public double LastTrackEndedSec => _lastTrackEndedSec;
    public double LastOptimisticSkipSec => _lastOptimisticSkipSec;

    public bool IsPreventAutoplayOnWakeEnabled
    {
        get => SettingsService.Shared.Read(d => d.PreventAutoplayOnWake);
        set
        {
            SettingsService.Shared.Update(d => d.PreventAutoplayOnWake = value);
            SystemMediaTransportController.Shared.IsPreventAutoplayOnWakeEnabled = value;
        }
    }

    public event Action<PlaybackState>? StateChanged;
    public event Action<PlaybackEngineMode>? EngineModeChanged;
    public event Action<PlaybackState>? DiscordPresenceUpdateRequested;
    public event Action<string, string, double, string, string?>? PrefetchLyricsRequested;
    public event Action<bool>? ListenTogetherPlayPauseMirrorRequested;
    public event Action<double>? ListenTogetherSeekMirrorRequested;
    public Func<bool>? IsListenTogetherRoomActive { get; set; }
    public Func<bool>? ListenTogetherSkipNextRequested { get; set; }
    public Func<bool>? ListenTogetherSkipPreviousRequested { get; set; }
    public Action<LocalTrack, IReadOnlyList<LocalTrack>>? ListenTogetherPublishOfflineTrack { get; set; }

    private NowPlayingManager()
    {
        SettingsService.Shared.Update(d =>
        {
            d.LikedTrackKeysSet.Clear();
            d.LastIsLiked = false;
        });

        WireSubsystems();
    }

    public void Initialize(IntPtr flyoutHwnd, DispatcherQueue dispatcher, WindowMessageSink sink)
    {
        _dispatcher = dispatcher;
        _sink = sink;

        NativeAudioPlayer.Shared.AttachDispatcher(dispatcher);
        AudioRouteMonitor.Shared.StartMonitoring(dispatcher);
        WebViewTokenBridge.Shared.InitializeBridgeHooks();

        SystemMediaTransportController.Shared.Initialize(flyoutHwnd);
        SystemMediaTransportController.Shared.IsPreventAutoplayOnWakeEnabled = IsPreventAutoplayOnWakeEnabled;
        SystemMediaTransportController.Shared.IsCurrentlyPlaying = () => CurrentState.IsPlaying;
        SystemMediaTransportController.Shared.PlayRequested += () => Enqueue(Play);
        SystemMediaTransportController.Shared.PauseRequested += () => Enqueue(Pause);
        SystemMediaTransportController.Shared.NextRequested += () => Enqueue(NextTrack);
        SystemMediaTransportController.Shared.PreviousRequested += () => Enqueue(PreviousTrack);
        SystemMediaTransportController.Shared.SeekRequested += sec => Enqueue(() => Seek(sec));

        sink.SystemSuspending += OnSystemSuspending;
        sink.SystemResumed += OnSystemResumed;
        sink.SessionLocked += OnSessionLocked;
        sink.SessionUnlocked += OnSessionUnlocked;

        _domHealthMonitor = new DomHealthMonitor(dispatcher)
        {
            ShouldCheckHealth = () => EngineMode == PlaybackEngineMode.Online && CurrentState.IsPlaying && !IsSystemSleeping
        };
        _domHealthMonitor.Degraded += _ => Enqueue(() => _webView?.ReloadPlayerEngine());
        _domHealthMonitor.StartMonitoring();
    }

    public void AttachWebView(YTMWebView webView)
    {
        _webView = webView;
        PlayerControls.Shared.AttachWebView(webView);
        QueueBridge.Shared.AttachWebView(webView);
        PlaylistPlaybackController.Shared.AttachWebView(webView);
        AppVolumeManager.Shared.EvaluateWebJsAsync = code => EvaluateJsAsync(code);
    }

    private void WireSubsystems()
    {
        ObserverBridge.Shared.StateChanged += OnOnlineStateChanged;
        ObserverBridge.Shared.VideoEnded += OnOnlineVideoEnded;
        ObserverBridge.Shared.PlaybackError += OnOnlinePlaybackError;
        ObserverBridge.Shared.OnlineStartedWhileOffline += () =>
        {
            NativeAudioPlayer.Shared.Pause(broadcastIfOffline: false);
            EngineMode = PlaybackEngineMode.Online;
            EngineModeChanged?.Invoke(EngineMode);
        };

        NativeAudioPlayer.Shared.OfflineStateBroadcast += (state, _) =>
        {
            EngineMode = PlaybackEngineMode.Offline;
            NotifyObservers(state);
        };
        NativeAudioPlayer.Shared.PauseOnlineRequested += () => _ = PauseOnlinePlayerJsAsync();
        NativeAudioPlayer.Shared.SwitchToOnlineRequested += () =>
        {
            SwitchToOnlineMode();
            NextTrack();
        };
        NativeAudioPlayer.Shared.RestoreOnlinePausedRequested += RestoreOnlineStatePaused;
        NativeAudioPlayer.Shared.HasActivePlaylistContext = () => PlaylistPlaybackController.Shared.HasActiveContext;
        NativeAudioPlayer.Shared.PlaylistNextRequested += () => _ = PlaylistPlaybackController.Shared.PlayNextTrackInPlaylist();
        NativeAudioPlayer.Shared.PlaylistPreviousRequested += () => _ = PlaylistPlaybackController.Shared.PlayPreviousTrackInPlaylist();

        AudioRouteMonitor.Shared.RouteChangedPauseRequested += () =>
        {
            if (CurrentState.IsPlaying) Pause();
        };

        NetworkMonitor.Shared.StatusChanged += OnNetworkStatusChanged;
    }

    public void AddObserver(Action<PlaybackState> observer)
    {
        lock (_obsLock)
            _observers.Add(observer);
        observer(CurrentState);
    }

    public void RemoveObserver(Action<PlaybackState> observer)
    {
        lock (_obsLock)
            _observers.Remove(observer);
    }

    public void NotifyObservers(PlaybackState state)
    {
        CurrentState = state;

        Action<PlaybackState>[] snapshot;
        lock (_obsLock)
            snapshot = [.. _observers];

        foreach (var obs in snapshot)
            obs(state);

        StateChanged?.Invoke(state);
        SystemMediaTransportController.Shared.UpdateState(state);
        BackgroundMediaController.Shared.UpdateAudioPlaying(state.IsPlaying);

        string key = $"{state.TrackId}|{state.Title}|{state.Artist}";
        double nowMono = state.HostTimestampSec > 0.0
            ? state.HostTimestampSec
            : PlaybackState.CurrentMonotonicSeconds();
        bool trackOrPlayChanged = key != _lastObservedPlaybackKey || state.IsPlaying != _lastObservedIsPlaying;
        bool durationChanged = Math.Abs(state.Duration - _lastDiscordDuration) > 0.5;
        bool rateChanged = Math.Abs(state.PlaybackRate - _lastDiscordRate) > 0.05;
        bool seekOrDrift = false;
        if (!trackOrPlayChanged && _lastDiscordHostSec > 0.0)
        {
            double elapsed = Math.Max(0.0, nowMono - _lastDiscordHostSec);
            double expectedPos = _lastObservedIsPlaying
                ? _lastDiscordPosition + (elapsed * _lastDiscordRate)
                : _lastDiscordPosition;
            seekOrDrift = Math.Abs(state.CurrentTime - expectedPos) > 1.5;
        }

        if (trackOrPlayChanged || durationChanged || rateChanged || seekOrDrift)
        {
            _lastObservedPlaybackKey = key;
            _lastObservedIsPlaying = state.IsPlaying;
            _lastDiscordDuration = state.Duration;
            _lastDiscordPosition = state.CurrentTime;
            _lastDiscordHostSec = nowMono;
            _lastDiscordRate = state.PlaybackRate;
            DiscordPresenceUpdateRequested?.Invoke(state);
        }
    }

    public void PlayOfflineTrack(LocalTrack track, IReadOnlyList<LocalTrack>? queue = null)
    {
        if (IsListenTogetherRoomActive?.Invoke() == true && NetworkMonitor.Shared.IsReachable && ListenTogetherPublishOfflineTrack is not null)
        {
            ListenTogetherPublishOfflineTrack(track, queue ?? []);
            return;
        }
        PlayOfflineTrackDirect(track, queue);
    }

    public void PlayOfflineTrackDirect(LocalTrack track, IReadOnlyList<LocalTrack>? queue = null)
    {
        BridgePlayerEngine.Shared.CancelPending();
        BridgePlayerEngine.Shared.SetLocalSourceActive(Path.GetExtension(track.FilePath));
        EngineMode = PlaybackEngineMode.Offline;
        ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Offline;
        _ = PauseOnlinePlayerJsAsync();
        NativeAudioPlayer.Shared.Play(track, queue);
        EngineModeChanged?.Invoke(EngineMode);
    }

    public void SwitchToOnlineMode()
    {
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.Pause(broadcastIfOffline: false);
            EngineMode = PlaybackEngineMode.Online;
            ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Online;
            EngineModeChanged?.Invoke(EngineMode);
        }
    }

    public async Task PlayOnlineVideoIdAsync(string videoId, string title = "", string artist = "", string artworkUrl = "", bool autoplay = true)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        PlaylistPlaybackController.Shared.ClearActiveContext();

        var next = CloneState(CurrentState);
        bool isNewTrack = !string.Equals(CurrentState.VideoId, videoId, StringComparison.Ordinal);
        if (!string.IsNullOrEmpty(title)) next.Title = title;
        else if (isNewTrack) next.Title = "Loading...";
        if (!string.IsNullOrEmpty(artist)) next.Artist = artist;
        else if (isNewTrack) next.Artist = "";
        if (!string.IsNullOrEmpty(artworkUrl))
            next.ArtworkUrl = artworkUrl;
        else if (isNewTrack)
            // Never leak the previous song's artwork when remote/caller omits artworkUrl (e.g. Android Connect).
            next.ArtworkUrl = $"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg";
        next.VideoId = videoId;
        next.TrackId = videoId;
        next.IsLiked = LikedSongsManager.Shared.IsLiked(videoId);
        next.IsPlaying = autoplay;
        next.CurrentTime = 0.0;
        next.HostTimestampSec = PlaybackState.CurrentMonotonicSeconds();
        NotifyObservers(next);

        // 100% Stream Bridge playback (InnerTube / Addons / JioSaavn -> NativeAudioPlayer + EQ).
        // YTMWebView playback fallback is eliminated (WebView2 is strictly for login-only capture & YouTube video window).
        bool bridged = await BridgePlayerEngine.Shared.TryPlayAsync(videoId, title, artist, artworkUrl, autoplay: autoplay);
        if (CurrentState.VideoId != videoId) return;
        if (bridged)
        {
            EngineMode = PlaybackEngineMode.Offline;
            ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Offline;
            EngineModeChanged?.Invoke(EngineMode);
            return;
        }

        // Notify UI gracefully if no provider could resolve this track (never spin up hidden WebView2).
        var failedState = CloneState(CurrentState);
        failedState.IsPlaying = false;
        NotifyObservers(failedState);
    }

    public void PlayEphemeralDroppedFile(string filePath)
    {
        string ephemeralId = $"DROP_{filePath}";
        var initial = LocalLibraryManager.ExtractMetadata(filePath);
        var ephemeral = new LocalTrack(
            ephemeralId,
            initial.Title,
            initial.Artist,
            filePath,
            initial.Album,
            initial.Duration,
            initial.ArtworkPath,
            initial.LrcPath,
            false,
            DateTimeOffset.UtcNow);

        var previousMode = EngineMode;
        EngineMode = PlaybackEngineMode.Offline;
        ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Offline;
        NativeAudioPlayer.Shared.PlayEphemeralTrack(ephemeral, previousMode);

        _ = Task.Run(() =>
        {
            var enriched = LocalLibraryManager.ExtractMetadata(filePath);
            Enqueue(() => NativeAudioPlayer.Shared.UpdateEphemeralTrackMetadata(
                ephemeralId, enriched.Title, enriched.Artist, enriched.Album, enriched.Duration));
        });
    }

    public void RestoreOnlineStatePaused()
    {
        EngineMode = PlaybackEngineMode.Online;
        ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Online;
        EngineModeChanged?.Invoke(EngineMode);
        _ = EvaluateJsAsync("if (typeof updateNowPlaying === 'function') { updateNowPlaying(true); }");
    }

    public void Play()
    {
        if (TryPlayLastTrackIfNothingLoaded()) return;
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.Play();
            return;
        }
        ApplyOptimisticPlayState(true);
        _ = PlayerControls.Shared.PlayAsync();
    }

    public void Pause()
    {
        BridgePlayerEngine.Shared.CancelPending();
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.Pause();
            return;
        }
        ApplyOptimisticPlayState(false);
        _ = PlayerControls.Shared.PauseAsync();
    }

    public void TogglePlayPause()
    {
        if (!CurrentState.IsPlaying && TryPlayLastTrackIfNothingLoaded())
            return;
        bool targetPlay = !CurrentState.IsPlaying;
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.TogglePlayPause();
        }
        else
        {
            ApplyOptimisticPlayState(targetPlay);
            _ = PlayerControls.Shared.TogglePlayPauseAsync();
        }
        ListenTogetherPlayPauseMirrorRequested?.Invoke(targetPlay);
    }

    /// <summary>When Play is clicked with no track loaded, resume the most recent track from History (or Local Library).</summary>
    private bool TryPlayLastTrackIfNothingLoaded()
    {
        bool hasOnline = !string.IsNullOrWhiteSpace(CurrentState.VideoId);
        bool hasLocal = NativeAudioPlayer.Shared.CurrentTrack is not null;
        if (hasOnline || hasLocal) return false;

        var last = HistoryManager.Shared.FetchHistory(1).FirstOrDefault();
        if (last is not null)
        {
            if (!string.IsNullOrWhiteSpace(last.YtVideoId))
            {
                _ = PlayOnlineVideoIdAsync(last.YtVideoId, last.Title, last.Artist, last.ArtworkUrl, autoplay: true);
                return true;
            }
            if (!string.IsNullOrWhiteSpace(last.FilePath) && File.Exists(last.FilePath))
            {
                var match = LocalLibraryManager.Shared.AllTracks.FirstOrDefault(t => t.FilePath == last.FilePath);
                if (match is not null)
                {
                    PlayOfflineTrackDirect(match, LocalLibraryManager.Shared.AllTracks);
                    return true;
                }
            }
        }

        var firstLocal = LocalLibraryManager.Shared.AllTracks.FirstOrDefault();
        if (firstLocal is not null)
        {
            PlayOfflineTrackDirect(firstLocal, LocalLibraryManager.Shared.AllTracks);
            return true;
        }
        return false;
    }

    public void NextTrack()
    {
        if (ListenTogetherSkipNextRequested?.Invoke() == true)
            return;
        if (PlaylistPlaybackController.Shared.HasActiveContext)
        {
            if (PlaylistPlaybackController.Shared.PlayNextTrackInPlaylist()) return;
        }
        if (BridgePlayerEngine.Shared.IsActive)
        {
            _ = BridgePlayerEngine.Shared.PlayNextAsync();
            return;
        }
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.NextTrack();
            return;
        }
        BeginOptimisticSkip();
        _ = PlayerControls.Shared.NextTrackAsync();
    }

    public void PreviousTrack()
    {
        if (ListenTogetherSkipPreviousRequested?.Invoke() == true)
            return;
        if (CurrentState.GetAccurateTime() > 3.0)
        {
            Seek(0);
            return;
        }
        if (PlaylistPlaybackController.Shared.HasActiveContext)
        {
            if (PlaylistPlaybackController.Shared.PlayPreviousTrackInPlaylist()) return;
        }
        if (BridgePlayerEngine.Shared.IsActive)
        {
            _ = BridgePlayerEngine.Shared.PlayPreviousAsync();
            return;
        }
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.PreviousTrack();
            return;
        }
        BeginOptimisticSkip();
        _ = PlayerControls.Shared.PreviousTrackAsync();
    }

    public void Seek(double seconds)
    {
        if (EngineMode == PlaybackEngineMode.Offline)
            NativeAudioPlayer.Shared.Seek(seconds);
        else
        {
            ApplyOptimisticSeek(seconds);
            _ = PlayerControls.Shared.SeekAsync(seconds);
        }
        ListenTogetherSeekMirrorRequested?.Invoke(seconds);
    }

    public void FastForward(double seconds = 10.0)
    {
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.FastForward(seconds);
            return;
        }
        double curr = CurrentState.GetAccurateTime();
        double dur = CurrentState.Duration;
        if (dur > 5.0 && (curr + seconds) >= (dur - 1.5))
        {
            if (RepeatMode == RepeatMode.One) Seek(0);
            else NextTrack();
            return;
        }
        Seek(dur > 0 ? Math.Min(dur, curr + seconds) : curr + seconds);
    }

    public void Rewind(double seconds = 10.0)
    {
        if (EngineMode == PlaybackEngineMode.Offline)
        {
            NativeAudioPlayer.Shared.Rewind(seconds);
            return;
        }
        Seek(Math.Max(0.0, CurrentState.GetAccurateTime() - seconds));
    }

    public void ToggleRepeat()
    {
        RepeatMode = RepeatMode == RepeatMode.Off ? RepeatMode.One : RepeatMode.Off;
        NativeAudioPlayer.Shared.SetRepeatMode(RepeatMode);
        _ = PlayerControls.Shared.SetRepeatModeAsync(RepeatMode);
        var next = CloneState(CurrentState);
        next.RepeatMode = RepeatMode;
        next.IsRepeatOn = RepeatMode != RepeatMode.Off;
        NotifyObservers(next);
    }

    public void ToggleShuffle()
    {
        IsShuffleActive = !IsShuffleActive;
        NativeAudioPlayer.Shared.SetShuffleState(IsShuffleActive);
        _ = PlayerControls.Shared.SetShuffleAsync(IsShuffleActive);
        var next = CloneState(CurrentState);
        next.IsShuffleOn = IsShuffleActive;
        NotifyObservers(next);
    }

    public void ToggleLike()
    {
        bool isBridgeOnline = BridgePlayerEngine.Shared.IsActive
            || (!string.IsNullOrEmpty(CurrentState.VideoId) && Core.Support.StringHelpers.IsValidYouTubeVideoId(CurrentState.VideoId));

        // True offline local file (not a Stream Bridge online track)
        if (EngineMode == PlaybackEngineMode.Offline && !isBridgeOnline)
        {
            NativeAudioPlayer.Shared.ToggleLike();
            if (NativeAudioPlayer.Shared.ActiveDisplayTrack is { } localTrack)
            {
                LikedSongsManager.Shared.MirrorOfflineLike(localTrack);
                NativeAudioPlayer.Shared.UpdateLikedState(localTrack.IsLiked);
            }
            return;
        }

        // Stream Bridge or online YouTube track: ALWAYS save to SQLite Liked Songs
        // (persists when logged out, and automatically syncs up to YouTube Music when signed in!).
        bool desiredLiked = !CurrentState.IsLiked;
        string vid = !string.IsNullOrEmpty(CurrentState.VideoId)
            ? CurrentState.VideoId
            : (NativeAudioPlayer.Shared.CurrentTrack?.YtVideoId ?? NativeAudioPlayer.Shared.CurrentTrack?.Id ?? "");
        if (!string.IsNullOrEmpty(vid))
        {
            LikedSongsManager.Shared.RecordOnlineLikeToggle(
                desiredLiked: desiredLiked,
                videoId: vid,
                title: CurrentState.Title,
                artist: CurrentState.Artist,
                album: CurrentState.Album,
                artworkUrl: CurrentState.ArtworkUrl,
                duration: CurrentState.Duration);
        }

        if (EngineMode == PlaybackEngineMode.Offline)
            NativeAudioPlayer.Shared.UpdateLikedState(desiredLiked);
        else
            PlayerControls.Shared.SetOnlineLike(desiredLiked);

        var next = CloneState(CurrentState);
        next.IsLiked = desiredLiked;
        NotifyObservers(next);
    }

    public void AdjustVolume(float deltaPercent)
    {
        float curr = AppVolumeManager.Shared.GetEffectiveVolume();
        AppVolumeManager.Shared.SetEffectiveVolume(curr + (deltaPercent / 100.0f));
    }

    public void ApplyOptimisticTrackChange(string title, string artist, string album = "", string artworkUrl = "", string videoId = "", double duration = 0.0)
    {
        string resolvedArtwork = string.IsNullOrEmpty(artworkUrl) && !string.IsNullOrEmpty(videoId)
            ? $"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg"
            : artworkUrl;
        var next = CloneState(CurrentState);
        next.Title = title;
        next.Artist = artist;
        next.Album = album;
        next.ArtworkUrl = resolvedArtwork;
        next.VideoId = videoId;
        next.TrackId = string.IsNullOrEmpty(videoId) ? $"{title}_{artist}" : videoId;
        next.IsPlaying = true;
        next.CurrentTime = 0.0;
        next.Duration = duration > 0 ? duration : 0.0;
        next.HostTimestampSec = PlaybackState.CurrentMonotonicSeconds();
        next.IsAd = false;
        _lastOptimisticSkipSec = next.HostTimestampSec;
        NotifyObservers(next);
    }

    public void BeginOptimisticSkip()
    {
        double now = PlaybackState.CurrentMonotonicSeconds();
        _lastOptimisticSkipSec = now;
        var next = CloneState(CurrentState);
        next.IsPlaying = true;
        next.CurrentTime = 0.0;
        next.Duration = 0.0;
        next.HostTimestampSec = now;
        NotifyObservers(next);
    }

    public void ApplyOptimisticPlayState(bool isPlaying)
    {
        var next = CloneState(CurrentState);
        next.IsPlaying = isPlaying;
        next.HostTimestampSec = PlaybackState.CurrentMonotonicSeconds();
        NotifyObservers(next);
    }

    public void ApplyOptimisticSeek(double seconds)
    {
        var next = CloneState(CurrentState);
        next.CurrentTime = Math.Max(0.0, seconds);
        next.HostTimestampSec = PlaybackState.CurrentMonotonicSeconds();
        NotifyObservers(next);
    }

    public void SetPanelVisibility(bool visible) =>
        _ = EvaluateJsAsync($"window.mooziacPanelVisible = {(visible ? "true" : "false")}; if (window.mooziacPanelVisible && typeof updateNowPlaying === 'function') {{ updateNowPlaying(true); }}");

    public void SetLyricsActive(bool active) =>
        _ = EvaluateJsAsync($"window.mooziacLyricsActive = {(active ? "true" : "false")};");

    public async Task PrefetchNextQueueMetadataAsync()
    {
        var items = await QueueBridge.Shared.FetchQueueAsync();
        int currIdx = items.FindIndex(x => x.IsSelected);
        if (currIdx < 0 || currIdx + 1 >= items.Count) return;

        var next = items[currIdx + 1];
        if (string.IsNullOrWhiteSpace(next.Title) || next.Title.StartsWith("Track ", StringComparison.Ordinal))
            return;

        if (!string.IsNullOrEmpty(next.VideoId))
            _ = AppVolumeManager.Shared.PrefetchTrackLoudnessAsync(next.VideoId);

        double dur = ParseDurationSeconds(next.Duration);
        PrefetchLyricsRequested?.Invoke(next.Artist, next.Title, dur, next.VideoId, string.IsNullOrEmpty(next.VideoId) ? null : next.VideoId);
    }

    public Task FlushSessionStateAsync(bool keepCookies = true)
    {
        CurrentState = new PlaybackState();
        if (!keepCookies)
        {
            SettingsService.Shared.Update(d =>
            {
                d.LastUrl = "";
                d.LastVideoId = "";
                d.LastTime = 0.0;
                d.LastTitle = "";
                d.LastArtist = "";
                d.LastArtwork = "";
            });
        }
        NotifyObservers(CurrentState);
        return EvaluateJsAsync("try { window.ytmObserverInjected = false; } catch(e) {}");
    }

    public Task<string?> EvaluateJsAsync(string js)
    {
        if (IsSystemSleeping || _webView is null) return Task.FromResult<string?>(null);
        return _webView.EvaluateJsAsync(js);
    }

    public Task ClearNativeLoopJsAsync() =>
        EvaluateJsAsync("""
            (function() {
                try {
                    var v = document.querySelector('video');
                    if (v) v.loop = false;
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.setLoop === 'function') p.setLoop(false);
                } catch(e) {}
            })();
            """);

    private Task PauseOnlinePlayerJsAsync() =>
        EvaluateJsAsync("""
            (function() {
                try {
                    var v = document.querySelector('video');
                    if (v) v.pause();
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.pauseVideo === 'function') p.pauseVideo();
                } catch(e) {}
            })();
            """);

    private void OnOnlineStateChanged(PlaybackState state)
    {
        _domHealthMonitor?.RecordSuccessfulUpdate();
        if (EngineMode != PlaybackEngineMode.Online) return;
        double now = PlaybackState.CurrentMonotonicSeconds();
        if ((now - _lastOptimisticSkipSec) < 1.0 && string.IsNullOrEmpty(state.Title))
            return;

        NotifyObservers(state);
    }

    private void OnOnlineVideoEnded(string videoId, double currentTime, double duration, string source)
    {
        if (PlaylistPlaybackController.Shared.IsAdvancing) return;

        double now = PlaybackState.CurrentMonotonicSeconds();
        if (source != "seekPastEnd" && now - _lastTrackEndedSec < 1.2) return;
        _lastTrackEndedSec = now;

        // Listen Along takes precedence over local repeat/playlists/radio so peers stay synced.
        if (Integrations.ListenTogetherManager.Shared.IsInRoom)
        {
            if (Integrations.ListenTogetherManager.Shared.IsHost)
            {
                _ = Integrations.ListenTogetherManager.Shared.SkipToNextInRoom();
                // If room queue is empty, let the host's YTM radio continue and publish the next track.
            }
            return;
        }

        if (RepeatMode == RepeatMode.One)
        {
            Seek(0);
            Play();
            return;
        }

        if (PlaylistPlaybackController.Shared.PendingSearchQueueCount > 0 &&
            PlaylistPlaybackController.Shared.PlayNextSearchQueuedTrack())
        {
            return;
        }

        if (PlaylistPlaybackController.Shared.HasActiveContext &&
            PlaylistPlaybackController.Shared.PlayNextTrackInPlaylist())
        {
            return;
        }
    }

    private void OnOnlinePlaybackError(string videoId, int code, string reason)
    {
        if (IsListenTogetherRoomActive?.Invoke() == true)
            return;
        if (PlaylistPlaybackController.Shared.HasActiveContext)
            _ = PlaylistPlaybackController.Shared.PlayNextTrackInPlaylist();
    }

    private void OnNetworkStatusChanged(bool isReachable, ConnectionType _)
    {
        Enqueue(() =>
        {
            if (!isReachable)
            {
                if (EngineMode == PlaybackEngineMode.Online && CurrentState.IsPlaying)
                    return;

                EngineMode = PlaybackEngineMode.Offline;
                ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Offline;
                if (NativeAudioPlayer.Shared.CurrentTrack is null && LocalLibraryManager.Shared.AllTracks.Count > 0)
                    NativeAudioPlayer.Shared.PrimeLastOrFirstTrack(EngineMode);
                EngineModeChanged?.Invoke(EngineMode);
            }
            else
            {
                // §E.2 Fix: always transition cleanly back to Online mode when network restores and offline audio is not playing
                if (EngineMode == PlaybackEngineMode.Offline && !NativeAudioPlayer.Shared.IsPlaying)
                {
                    EngineMode = PlaybackEngineMode.Online;
                    ObserverBridge.Shared.EngineMode = PlaybackEngineMode.Online;
                    EngineModeChanged?.Invoke(EngineMode);
                }
            }
        });
    }

    private void OnSystemSuspending()
    {
        Enqueue(() =>
        {
            IsSystemSleeping = true;
            AudioRouteMonitor.Shared.NotifySystemSleepingOrLocked();
            if (CurrentState.IsPlaying) Pause();
        });
    }

    private void OnSystemResumed()
    {
        Enqueue(() =>
        {
            IsSystemSleeping = false;
            LastWakeUnlockSec = PlaybackState.CurrentMonotonicSeconds();
            SystemMediaTransportController.Shared.MarkWakeOrUnlock();
            AudioRouteMonitor.Shared.NotifySystemWokeOrUnlocked();
            if (IsPreventAutoplayOnWakeEnabled && CurrentState.IsPlaying)
                Pause();
        });
    }

    private void OnSessionLocked()
    {
        Enqueue(() =>
        {
            IsScreenLocked = true;
            AudioRouteMonitor.Shared.NotifySystemSleepingOrLocked();
            if (IsPreventAutoplayOnWakeEnabled && CurrentState.IsPlaying)
                Pause();
        });
    }

    private void OnSessionUnlocked()
    {
        Enqueue(() =>
        {
            IsScreenLocked = false;
            LastWakeUnlockSec = PlaybackState.CurrentMonotonicSeconds();
            SystemMediaTransportController.Shared.MarkWakeOrUnlock();
            AudioRouteMonitor.Shared.NotifySystemWokeOrUnlocked();
            if (IsPreventAutoplayOnWakeEnabled && CurrentState.IsPlaying)
                Pause();
        });
    }

    public void Enqueue(Action action)
    {
        if (_dispatcher is not null && !_dispatcher.HasThreadAccess)
            _dispatcher.TryEnqueue(() => action());
        else
            action();
    }

    private static double ParseDurationSeconds(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return 0.0;
        var parts = raw.Split(':');
        if (parts.Length == 2 && double.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double m)
            && double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out double s))
            return m * 60.0 + s;
        if (parts.Length == 3 && double.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double h)
            && double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out double m3)
            && double.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out double s3))
            return h * 3600.0 + m3 * 60.0 + s3;
        return double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double plain) ? plain : 0.0;
    }

    private static PlaybackState CloneState(PlaybackState s) => new()
    {
        Title = s.Title,
        Artist = s.Artist,
        Album = s.Album,
        ArtworkUrl = s.ArtworkUrl,
        IsPlaying = s.IsPlaying,
        CurrentTime = s.CurrentTime,
        Duration = s.Duration,
        PageUrl = s.PageUrl,
        VideoId = s.VideoId,
        TrackId = s.TrackId,
        HostTimestampSec = s.HostTimestampSec,
        PlaybackRate = s.PlaybackRate,
        IsLiked = s.IsLiked,
        IsShuffleOn = s.IsShuffleOn,
        IsRepeatOn = s.IsRepeatOn,
        RepeatMode = s.RepeatMode,
        EngineMode = s.EngineMode,
        CurrentAudioQuality = s.CurrentAudioQuality,
        IsHighQualityStream = s.IsHighQualityStream,
        AudioItag = s.AudioItag,
        IsAd = s.IsAd,
        HasVideo = s.HasVideo
    };
}
