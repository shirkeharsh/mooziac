using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Support;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Library;

/// <summary>
/// Two-way single-flight sync between local SQLite library and signed-in YouTube Music account.
/// Mirrors PlaylistSyncManager.swift.
/// </summary>
public sealed class PlaylistSyncManager
{
    private static readonly Lazy<PlaylistSyncManager> LazyInstance = new(() => new PlaylistSyncManager());
    public static PlaylistSyncManager Shared => LazyInstance.Value;

    private readonly SemaphoreSlim _syncGate = new(1, 1);

    public bool IsSignedIn => LikedSongsManager.Shared.IsSignedIn;
    public bool IsSyncInProgress { get; private set; }

    public bool Automatic => SettingsService.Shared.Read(d => d.AutoLibrarySync);
    private CancellationTokenSource _session = new();
    private CancellationTokenSource? _scheduled;
    private readonly HashSet<string> _removedThisSession = new(StringComparer.Ordinal);
    private int _failed;

    public bool WasUnliked(string videoId) => _removedThisSession.Contains(videoId) ||
        LocalDatabaseManager.Shared.FetchSyncTombstones().Any(t => t.EntityType == "unlike" && t.YtVideoId == videoId);

    public void SignInChanged(bool signedIn)
    {
        _session.Cancel();
        _session.Dispose();
        _session = new();
        _removedThisSession.Clear();
        if (signedIn)
        {
            SettingsService.Shared.Update(d => d.AutoLibrarySync = true);
            Schedule();
        }
        else SettingsService.Shared.Update(d => d.AutoLibrarySync = false);
    }

    public async void Schedule()
    {
        _scheduled?.Cancel();
        if (!Automatic || !IsSignedIn) return;
        using var pending = CancellationTokenSource.CreateLinkedTokenSource(_session.Token);
        _scheduled = pending;
        try
        {
            await Task.Delay(1800, pending.Token);
            while (IsSyncInProgress) await Task.Delay(500, pending.Token);
            if (Automatic) await SyncNowAsync(_session.Token);
        }
        catch (OperationCanceledException) { }
        finally { if (_scheduled == pending) _scheduled = null; }
    }

    public async Task FlushRatingAsync(string videoId)
    {
        if (!IsSignedIn || !NetworkMonitor.Shared.IsReachable) return;
        var ct = _session.Token;
        await _syncGate.WaitAsync();
        try
        {
            if (ct.IsCancellationRequested) return;
            await PushRatingAsync(videoId, ct);
        }
        catch (Exception) { /* Pending in SQLite until next sync. */ }
        finally { _syncGate.Release(); }
    }

    private async Task PushRatingAsync(string videoId, CancellationToken ct)
    {
        if (!StringHelpers.IsValidYouTubeVideoId(videoId)) return;
        var db = LocalDatabaseManager.Shared;
        var removal = db.FetchSyncTombstones().FirstOrDefault(t => t.EntityType == "unlike" && t.YtVideoId == videoId);
        if (removal is not null)
        {
            await YtmClient.Shared.LikeAsync(videoId, false, ct);
            ct.ThrowIfCancellationRequested();
            _removedThisSession.Add(videoId);
            db.DeleteSyncTombstone(removal.Id);
        }
        else if (db.FetchUnsyncedLikedSongs().Any(t => t.VideoId == videoId && t.SourceType == "ytm"))
        {
            await YtmClient.Shared.LikeAsync(videoId, true, ct);
            ct.ThrowIfCancellationRequested();
            _removedThisSession.Remove(videoId);
            db.SetLikedSongSynced(videoId);
        }
    }

    public async Task<(int SyncedCount, Exception? Error)> SyncNowAsync(CancellationToken ct = default)
    {
        if (!IsSignedIn || !NetworkMonitor.Shared.IsReachable)
            return (0, new YtmException("Not signed in or offline", isNotSignedIn: !IsSignedIn));

        if (IsSyncInProgress) return (0, new InvalidOperationException("Sync in progress"));
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(_session.Token, ct);
        ct = linked.Token;
        IsSyncInProgress = true;
        await _syncGate.WaitAsync();
        try
        {
            ct.ThrowIfCancellationRequested();
            _failed = 0;
            var removed = LocalDatabaseManager.Shared.FetchSyncTombstones();
            await PushLocalToAccountAsync(ct);
            int count = await PullAccountToLocalAsync(removed, ct);
            return (count, _failed == 0 ? null : new YtmException($"{_failed} changes pending"));
        }
        catch (Exception ex)
        {
            return (0, ex);
        }
        finally
        {
            IsSyncInProgress = false;
            _syncGate.Release();
            PlaylistManager.Shared.RefreshViews();
            LikedSongsManager.Shared.RefreshViews();
        }
    }

    private async Task PushLocalToAccountAsync(CancellationToken ct)
    {
        var db = LocalDatabaseManager.Shared;
        foreach (var tomb in db.FetchSyncTombstones())
        {
            try
            {
                if (tomb.EntityType == "unlike" && tomb.YtVideoId is { } videoId)
                    await PushRatingAsync(videoId, ct);
                else if (tomb.EntityType == "playlist")
                {
                    await YtmClient.Shared.DeletePlaylistAsync(tomb.YtPlaylistId, ct);
                    db.DeleteSyncTombstone(tomb.Id);
                }
                else if (tomb.EntityType == "item" && !string.IsNullOrEmpty(tomb.YtVideoId))
                {
                    string? svid = tomb.YtSetVideoId;
                    if (string.IsNullOrEmpty(svid))
                    {
                        var remote = await YtmClient.Shared.FetchTracksAsync("VL" + tomb.YtPlaylistId, ct);
                        var matching = remote.Where(t => t.VideoId == tomb.YtVideoId).ToList();
                        if (matching.Count > 0)
                        {
                            if (matching.Count != 1 || db.FetchPlaylists().Any(p => p.YtPlaylistId == tomb.YtPlaylistId &&
                                db.FetchPlaylistItems(p.Id).Any(i => i.YtVideoId == tomb.YtVideoId)))
                                throw new YtmException("Ambiguous playlist item");
                            svid = matching[0].SetVideoId;
                            if (string.IsNullOrEmpty(svid)) throw new YtmException("Missing playlist item ID");
                        }
                    }
                    if (!string.IsNullOrEmpty(svid))
                        await YtmClient.Shared.RemoveFromPlaylistAsync(tomb.YtPlaylistId, tomb.YtVideoId, svid, ct);
                    db.DeleteSyncTombstone(tomb.Id);
                }
            }
            catch when (!ct.IsCancellationRequested)
            {
                _failed++;
                // Keep tombstone for retry on next sync
            }
        }

        foreach (var pl in db.FetchUnsyncedPlaylists())
        {
            var items = db.FetchPlaylistItems(pl.Id);
            var videoIds = items.Where(i => !string.IsNullOrEmpty(i.YtVideoId)).Select(i => i.YtVideoId!).ToList();
            if (videoIds.Count == 0) continue;

            try
            {
                string ytmId = await YtmClient.Shared.CreatePlaylistAsync(pl.Name, pl.DescriptionText, pl.PrivacyStatus, videoIds, ct);
                db.SetPlaylistYtmId(pl.Id, ytmId);
                db.SetPlaylistSynced(pl.Id, pl.UpdatedAt);
            }
            catch when (!ct.IsCancellationRequested)
            {
                _failed++;
                // Retry next sync
            }
        }

        foreach (var pl in db.FetchDirtySyncedPlaylists())
        {
            if (string.IsNullOrEmpty(pl.YtPlaylistId)) continue;
            try
            {
                // A track edit must never overwrite an account playlist's description or privacy.
                if (db.FetchSyncTombstones().Any(t => t.YtPlaylistId == pl.YtPlaylistId)) continue;
                var localItems = db.FetchPlaylistItems(pl.Id);
                var remoteTracks = await YtmClient.Shared.FetchTracksAsync("VL" + pl.YtPlaylistId, ct);

                BackfillSetVideoIds(localItems, remoteTracks);
                var remoteVids = remoteTracks.Select(t => t.VideoId).ToHashSet(StringComparer.Ordinal);
                var missing = localItems.Where(i => !string.IsNullOrEmpty(i.YtVideoId) && !remoteVids.Contains(i.YtVideoId!))
                                        .Select(i => i.YtVideoId!)
                                        .ToList();

                if (missing.Count > 0)
                {
                    await YtmClient.Shared.AddToPlaylistAsync(pl.YtPlaylistId, missing, ct);
                    remoteTracks = await YtmClient.Shared.FetchTracksAsync("VL" + pl.YtPlaylistId, ct);
                    BackfillSetVideoIds(localItems, remoteTracks);
                }

                var actions = PlaylistOrderPlanner.MoveActions(localItems, remoteTracks);
                if (actions is not null)
                {
                    if (actions.Count > 0)
                    {
                        var payloadActions = actions.Select(a => new Dictionary<string, object?>
                        {
                            ["action"] = a.Action,
                            ["setVideoId"] = a.SetVideoId,
                            ["movedSetVideoIdSuccessor"] = a.MovedSetVideoIdSuccessor
                        }).ToList();
                        await YtmClient.Shared.EditPlaylistAsync(pl.YtPlaylistId, payloadActions, ct);
                    }
                    db.SetPlaylistSynced(pl.Id, pl.UpdatedAt);
                }
            }
            catch when (!ct.IsCancellationRequested)
            {
                _failed++;
                // Retry next sync
            }
        }

        foreach (var liked in db.FetchUnsyncedLikedSongs())
        {
            try
            {
                await PushRatingAsync(liked.VideoId, ct);
            }
            catch when (!ct.IsCancellationRequested)
            {
                _failed++;
                // Retry next sync
            }
        }
    }

    private async Task<int> PullAccountToLocalAsync(List<PlaylistSyncTombstone> removed, CancellationToken ct)
    {
        var db = LocalDatabaseManager.Shared;
        var summaries = await YtmClient.Shared.FetchAccountPlaylistsAsync(ct);

        foreach (var summary in summaries)
        {
            if (removed.Any(t => t.EntityType == "playlist" && t.YtPlaylistId == summary.PlaylistId)) continue;
            string? localId = db.UpsertPlaylistFromYTM(summary.PlaylistId, summary.Title);
            if (localId is null) continue;

            List<YtmTrackRef> tracks;
            try { tracks = await YtmClient.Shared.FetchTracksAsync(summary.BrowseId, ct); }
            catch when (!ct.IsCancellationRequested) { _failed++; continue; }
            ct.ThrowIfCancellationRequested();
            var excluded = removed.Concat(db.FetchSyncTombstones()).Where(t => t.YtPlaylistId == summary.PlaylistId)
                .Select(t => t.YtVideoId).ToHashSet();
            var existingItems = db.FetchPlaylistItems(localId);
            var existingByVid = existingItems
                .Where(i => !string.IsNullOrEmpty(i.YtVideoId))
                .GroupBy(i => i.YtVideoId!)
                .ToDictionary(g => g.Key, g => g.First(), StringComparer.Ordinal);

            int sortOrder = existingItems.Count;
            double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            foreach (var track in tracks)
            {
                if (string.IsNullOrEmpty(track.VideoId) || excluded.Contains(track.VideoId)) continue;
                if (existingByVid.TryGetValue(track.VideoId, out var existing))
                {
                    if (existing.YtSetVideoId is null && !string.IsNullOrEmpty(track.SetVideoId))
                        db.SetPlaylistItemSetVideoId(existing.Id, track.SetVideoId);
                    continue;
                }

                db.AppendPlaylistItem(new PlaylistItemRecord(
                    Guid.NewGuid().ToString(), localId, sortOrder++, "yt", track.VideoId,
                    track.VideoId, track.SetVideoId, track.Title, track.Artist,
                    track.ArtworkUrl, track.Duration, false, now), fromAccount: true);
            }
        }
        if (summaries.Count > 0)
            PlaylistManager.Shared.RefreshViews();

        var likedTracks = await YtmClient.Shared.FetchTracksAsync("FEmusic_liked_songs", ct);
        ct.ThrowIfCancellationRequested();
        var unlikes = db.FetchSyncTombstones().Where(t => t.EntityType == "unlike").Select(t => t.YtVideoId).ToHashSet();
        _removedThisSession.IntersectWith(likedTracks.Select(t => t.VideoId));
        double likedNow = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        foreach (var t in likedTracks)
        {
            if (string.IsNullOrEmpty(t.VideoId) || unlikes.Contains(t.VideoId) || _removedThisSession.Contains(t.VideoId) || db.IsLikedSong(t.VideoId)) continue;
            db.AddLikedSong(new LikedSongRecord(
                t.VideoId, t.Title, t.Artist, t.Album, t.ArtworkUrl,
                StringHelpers.ParseDurationDouble(t.Duration), likedNow, true, "ytm"));
        }

        return summaries.Count;
    }

    private static void BackfillSetVideoIds(IReadOnlyList<PlaylistItemRecord> localItems, IReadOnlyList<YtmTrackRef> remoteTracks)
    {
        var matches = PlaylistOrderPlanner.Matches(localItems, remoteTracks, requireComplete: false);
        if (matches is null) return;
        foreach (var (item, setVideoId) in matches)
        {
            if (item.YtSetVideoId is null)
            {
                LocalDatabaseManager.Shared.SetPlaylistItemSetVideoId(item.Id, setVideoId);
            }
        }
    }
}
