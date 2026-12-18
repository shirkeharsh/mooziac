using Mooziac.Controls.Web;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Library;

public sealed class ActivePlaylistPlaybackContext
{
    public string PlaylistId { get; }
    public List<PlaylistItemRecord> Items { get; set; }
    public int CurrentIndex { get; set; }
    public List<LocalTrack> LocalQueue { get; set; }
    public Dictionary<string, int> LocalQueueIndexByItemId { get; set; }

    public ActivePlaylistPlaybackContext(
        string playlistId,
        List<PlaylistItemRecord> items,
        int currentIndex,
        List<LocalTrack> localQueue,
        Dictionary<string, int> localQueueIndexByItemId)
    {
        PlaylistId = playlistId;
        Items = items;
        CurrentIndex = currentIndex;
        LocalQueue = localQueue;
        LocalQueueIndexByItemId = localQueueIndexByItemId;
    }
}

/// <summary>
/// Manages active playlist, liked-songs, downloads, and search-result playback queues,
/// switching cleanly between NAudio offline tracks and WebView2 YTM online tracks.
/// Mirrors the active-context playback portion of PlaylistManager.swift.
/// </summary>
public sealed class PlaylistPlaybackController
{
    private static readonly Lazy<PlaylistPlaybackController> LazyInstance = new(() => new PlaylistPlaybackController());
    public static PlaylistPlaybackController Shared => LazyInstance.Value;

    private readonly object _searchLock = new();
    private readonly Queue<PlaylistItemRecord> _searchQueue = new();

    private YTMWebView? _webView;
    private CancellationTokenSource? _onlineDebounceCts;
    private double _advanceStartSec;
    private double _lastInfiniteFlowSec;

    public ActivePlaylistPlaybackContext? ActiveContext { get; private set; }
    public string? CurrentAnchorTrackId { get; private set; }
    public bool IsAdvancingTrack { get; private set; }

    public bool HasActiveContext => ActiveContext is not null;

    public bool IsAdvancing =>
        IsAdvancingTrack && (PlaybackState.CurrentMonotonicSeconds() - _advanceStartSec) < 6.0;

    public int PendingSearchQueueCount
    {
        get { lock (_searchLock) return _searchQueue.Count; }
    }

    private PlaylistPlaybackController() { }

    public void AttachWebView(YTMWebView webView) => _webView = webView;

    public void ClearActiveContext()
    {
        ActiveContext = null;
        CurrentAnchorTrackId = null;
        IsAdvancingTrack = false;
        _advanceStartSec = 0;
    }

    public void UpdateActiveContextIndex(int index)
    {
        if (ActiveContext is null || index < 0 || index >= ActiveContext.Items.Count) return;
        ActiveContext.CurrentIndex = index;
        CurrentAnchorTrackId = ActiveContext.Items[index].Id;
    }

    public void CompleteAdvancing()
    {
        IsAdvancingTrack = false;
        _advanceStartSec = 0;
    }

    public void EnqueueSearchResult(PlaylistItemRecord item)
    {
        string? videoId = item.YtVideoId ?? (item.RefType == "yt" ? item.RefId : null);
        if (string.IsNullOrEmpty(videoId)) return;
        lock (_searchLock)
            _searchQueue.Enqueue(item);
    }

    public bool PlayNextSearchQueuedTrack()
    {
        PlaylistItemRecord? item;
        lock (_searchLock)
            item = _searchQueue.Count > 0 ? _searchQueue.Dequeue() : null;

        if (item is null) return false;
        string? videoId = item.YtVideoId ?? (item.RefType == "yt" ? item.RefId : null);
        if (string.IsNullOrEmpty(videoId)) return false;

        NowPlayingManager.Shared.SwitchToOnlineMode();
        PlayOnlineVideo(videoId);
        return true;
    }

    public void StartPlaylist(string playlistId, string? startingAtItemId, bool shuffle = false)
    {
        var items = PlaylistManager.Shared.FetchPlaylistItems(playlistId);
        if (items.Count == 0) return;
        StartWithItems(playlistId, items, startingAtItemId, shuffle);
    }

    public void StartLikedSongsPlayback(IReadOnlyList<LikedSongRecord> records, string? startingAtVideoId = null, bool shuffle = false)
    {
        if (records.Count == 0) return;

        var allLocal = LocalLibraryManager.Shared.AllTracks;
        var items = new List<PlaylistItemRecord>(records.Count);
        for (int i = 0; i < records.Count; i++)
        {
            var r = records[i];
            var localTrack = allLocal.FirstOrDefault(t =>
                (!string.IsNullOrEmpty(t.YtVideoId) && t.YtVideoId == r.VideoId) ||
                string.Equals(t.FilePath, r.VideoId, StringComparison.OrdinalIgnoreCase) ||
                t.Id == r.VideoId);
            bool isLocal = r.SourceType == "local" || localTrack is not null;
            string durStr = r.Duration > 0 ? $"{(int)r.Duration / 60}:{(int)r.Duration % 60:00}" : "";
            items.Add(new PlaylistItemRecord(
                r.VideoId, "liked_songs", i,
                isLocal ? "local" : "yt",
                localTrack?.FilePath ?? r.VideoId,
                r.VideoId, null, r.Title, r.Artist, r.ArtworkUrl, durStr, true, r.DateLiked));
        }
        StartWithItems("liked_songs", items, startingAtVideoId, shuffle);
    }

    public void StartDownloadsPlayback(IReadOnlyList<LocalTrack> tracks, string? startingAtTrackId = null, bool shuffle = false)
    {
        if (tracks.Count == 0) return;

        var items = new List<PlaylistItemRecord>(tracks.Count);
        for (int i = 0; i < tracks.Count; i++)
        {
            var t = tracks[i];
            int total = (int)Math.Round(t.Duration);
            string durStr = total > 0 ? $"{total / 60}:{total % 60:00}" : "";
            items.Add(new PlaylistItemRecord(
                t.Id, "downloads", i,
                "local", t.FilePath, t.YtVideoId, null,
                t.Title, t.Artist, t.ArtworkPath ?? "", durStr, t.IsLiked,
                t.DateAdded.ToUnixTimeSeconds()));
        }
        StartWithItems("downloads", items, startingAtTrackId, shuffle);
    }

    private void StartWithItems(string contextId, List<PlaylistItemRecord> items, string? startId, bool shuffle)
    {
        if (shuffle)
        {
            if (!string.IsNullOrEmpty(startId))
            {
                var first = items.FirstOrDefault(x => x.Id == startId || x.RefId == startId);
                items.RemoveAll(x => x.Id == startId || x.RefId == startId);
                items = items.OrderBy(_ => Random.Shared.Next()).ToList();
                if (first is not null) items.Insert(0, first);
            }
            else
            {
                items = items.OrderBy(_ => Random.Shared.Next()).ToList();
            }
        }

        int startIndex = 0;
        if (!shuffle && !string.IsNullOrEmpty(startId))
        {
            int idx = items.FindIndex(x => x.Id == startId || x.RefId == startId);
            if (idx >= 0) startIndex = idx;
        }

        var (localQueue, localMap) = BuildLocalQueue(items);
        ActiveContext = new ActivePlaylistPlaybackContext(contextId, items, startIndex, localQueue, localMap);
        CurrentAnchorTrackId = items[startIndex].Id;
        PlayTrackAtCurrentContextIndex();
    }

    public void PlayTrackAtCurrentContextIndex()
    {
        if (ActiveContext is not { } ctx || ctx.CurrentIndex < 0 || ctx.CurrentIndex >= ctx.Items.Count)
        {
            ClearActiveContext();
            return;
        }

        IsAdvancingTrack = true;
        _advanceStartSec = PlaybackState.CurrentMonotonicSeconds();

        var item = ctx.Items[ctx.CurrentIndex];
        CurrentAnchorTrackId = item.Id;

        var resolved = ResolveItem(item);
        if (resolved.LocalTrack is { } track)
        {
            int localIdx = ctx.LocalQueueIndexByItemId.TryGetValue(item.Id, out int li) ? li : 0;
            var remaining = localIdx < ctx.LocalQueue.Count
                ? ctx.LocalQueue.GetRange(localIdx, ctx.LocalQueue.Count - localIdx)
                : new List<LocalTrack> { track };
            NowPlayingManager.Shared.PlayOfflineTrack(track, remaining);
        }
        else if (!string.IsNullOrEmpty(resolved.OnlineVideoId))
        {
            NowPlayingManager.Shared.ApplyOptimisticTrackChange(
                item.Title, item.Artist, "", item.ArtworkUrl, resolved.OnlineVideoId);
            PlayOnlineVideo(resolved.OnlineVideoId);
        }
        else
        {
            _ = PlayNextTrackInPlaylist();
        }
    }

    public bool PlayNextTrackInPlaylist()
    {
        if (NowPlayingManager.Shared.RepeatMode == RepeatMode.One)
        {
            PlayTrackAtCurrentContextIndex();
            return true;
        }

        if (ActiveContext is not { } ctx) return false;

        int currentPos = ResolveAnchorIndex(ctx);
        int nextIndex = currentPos + 1;

        if (nextIndex < ctx.Items.Count)
        {
            ctx.CurrentIndex = nextIndex;
            PlayTrackAtCurrentContextIndex();
            return true;
        }

        if (NowPlayingManager.Shared.EngineMode == PlaybackEngineMode.Offline && ctx.Items.Count > 0)
        {
            ctx.CurrentIndex = 0;
            PlayTrackAtCurrentContextIndex();
            return true;
        }

        var lastItem = (ctx.CurrentIndex >= 0 && ctx.CurrentIndex < ctx.Items.Count) ? ctx.Items[ctx.CurrentIndex] : null;
        string? seedVid = lastItem?.YtVideoId ?? (lastItem?.RefId.Length == 11 ? lastItem.RefId : null);
        ClearActiveContext();

        if (!string.IsNullOrEmpty(seedVid) &&
            NetworkMonitor.Shared.IsReachable &&
            NowPlayingManager.Shared.EngineMode == PlaybackEngineMode.Online)
        {
            TriggerInfiniteFlow(seedVid);
            return true;
        }

        return false;
    }

    public bool PlayPreviousTrackInPlaylist()
    {
        if (ActiveContext is not { } ctx) return false;
        int currentPos = ResolveAnchorIndex(ctx);
        int prevIndex = currentPos - 1;

        if (prevIndex >= 0)
        {
            ctx.CurrentIndex = prevIndex;
            PlayTrackAtCurrentContextIndex();
            return true;
        }

        if (ctx.Items.Count > 0)
        {
            ctx.CurrentIndex = ctx.Items.Count - 1;
            PlayTrackAtCurrentContextIndex();
            return true;
        }

        return false;
    }

    public void PlayOnlineVideo(string videoId)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        NowPlayingManager.Shared.SwitchToOnlineMode();

        _onlineDebounceCts?.Cancel();
        var cts = new CancellationTokenSource();
        _onlineDebounceCts = cts;

        _ = Task.Delay(75, cts.Token).ContinueWith(t =>
        {
            if (t.IsCanceled || _webView is null) return;
            _webView.DispatcherQueue.TryEnqueue(() => _ = _webView.NavigateToVideoAsync(videoId));
        }, TaskScheduler.Default);
    }

    public void TriggerInfiniteFlow(string seedVideoId = "")
    {
        if (!NetworkMonitor.Shared.IsReachable ||
            NowPlayingManager.Shared.EngineMode != PlaybackEngineMode.Online ||
            NowPlayingManager.Shared.RepeatMode != RepeatMode.Off)
        {
            return;
        }

        double now = PlaybackState.CurrentMonotonicSeconds();
        if (now - _lastInfiniteFlowSec <= 2.5) return;
        _lastInfiniteFlowSec = now;

        _webView?.DispatcherQueue.TryEnqueue(() => _ = _webView.TriggerInfiniteFlowAsync(seedVideoId));
    }

    private int ResolveAnchorIndex(ActivePlaylistPlaybackContext ctx)
    {
        if (!string.IsNullOrEmpty(CurrentAnchorTrackId))
        {
            int idx = ctx.Items.FindIndex(item =>
                item.Id == CurrentAnchorTrackId ||
                item.RefId == CurrentAnchorTrackId ||
                (CurrentAnchorTrackId.Length == 11 && item.YtVideoId == CurrentAnchorTrackId));
            if (idx >= 0) return idx;
        }
        return ctx.CurrentIndex;
    }

    private static (List<LocalTrack> Queue, Dictionary<string, int> IndexById) BuildLocalQueue(
        IReadOnlyList<PlaylistItemRecord> items)
    {
        var all = LocalLibraryManager.Shared.AllTracks;
        var queue = new List<LocalTrack>();
        var map = new Dictionary<string, int>();

        foreach (var item in items)
        {
            var res = ResolveItem(item, all);
            if (res.LocalTrack is { } t)
            {
                map[item.Id] = queue.Count;
                queue.Add(t);
            }
        }
        return (queue, map);
    }

    private static (LocalTrack? LocalTrack, string? OnlineVideoId) ResolveItem(
        PlaylistItemRecord item, IReadOnlyList<LocalTrack>? allTracks = null)
    {
        allTracks ??= LocalLibraryManager.Shared.AllTracks;
        LocalTrack? match = allTracks.FirstOrDefault(t =>
            string.Equals(t.FilePath, item.RefId, StringComparison.OrdinalIgnoreCase) ||
            t.Id == item.RefId ||
            (!string.IsNullOrEmpty(item.YtVideoId) && t.YtVideoId == item.YtVideoId));

        if (match is not null && File.Exists(match.FilePath))
            return (match, null);

        if (!string.IsNullOrEmpty(item.YtVideoId))
            return (null, item.YtVideoId);

        if (item.RefType == "yt" && !string.IsNullOrEmpty(item.RefId))
            return (null, item.RefId);

        return (null, null);
    }
}
