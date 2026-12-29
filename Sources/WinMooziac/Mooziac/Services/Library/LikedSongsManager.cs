using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Network;
using Mooziac.Services.Account;

namespace Mooziac.Services.Library;

/// <summary>
/// Tracks Google sign-in state via SAPISID cookies + DOM fallback and manages Liked Songs persistence/sync.
/// Mirrors LikedSongsManager.swift.
/// </summary>
public sealed class LikedSongsManager
{
    private static readonly Lazy<LikedSongsManager> LazyInstance = new(() => new LikedSongsManager());
    public static LikedSongsManager Shared => LazyInstance.Value;

    public event Action? LikedSongsUpdated;
    public event Action<bool>? SignInStatusChanged;

    public bool IsSignedIn { get; private set; }

    public bool IsLiked(string videoId) => LocalDatabaseManager.Shared.IsLikedSong(videoId);

    public List<LikedSongRecord> FetchLikedSongs() => LocalDatabaseManager.Shared.FetchLikedSongs();

    public async Task RefreshSignInStatusAsync()
    {
        var cookies = await AccountSessionManager.Shared.GetCookiesAsync();
        bool signedIn = cookies.Any(c =>
            (c.Name == "SAPISID" || c.Name == "__Secure-1PAPISID" || c.Name == "__Secure-3PAPISID") &&
            c.Domain.Contains("youtube.com", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrEmpty(c.Value));
        UpdateSignedIn(signedIn);
    }

    public void UpdateSignedIn(bool value)
    {
        if (IsSignedIn == value) return;
        IsSignedIn = value;
        SignInStatusChanged?.Invoke(value);
    }

    public void RefreshViews() => LikedSongsUpdated?.Invoke();

    public void RemoveLikedSong(string videoId)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        var db = LocalDatabaseManager.Shared;
        bool online = IsSignedIn && Core.Support.StringHelpers.IsValidYouTubeVideoId(videoId) &&
            !db.FetchLikedSongs().Any(t => t.VideoId == videoId && t.SourceType == "local");
        db.RemoveLikedSong(videoId, queueUnlike: online);
        if (online) _ = PlaylistSyncManager.Shared.FlushRatingAsync(videoId);
        RefreshViews();
    }

    public void RecordOnlineLikeToggle(
        bool desiredLiked,
        string videoId,
        string title,
        string artist,
        string album,
        string artworkUrl,
        double duration)
    {
        if (desiredLiked)
        {
            LocalDatabaseManager.Shared.AddLikedSong(new LikedSongRecord(
                VideoId: videoId,
                Title: title,
                Artist: artist,
                Album: album,
                ArtworkUrl: artworkUrl,
                Duration: duration,
                DateLiked: DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                Synced: false,
                SourceType: "ytm"));
            if (IsSignedIn) _ = PlaylistSyncManager.Shared.FlushRatingAsync(videoId);
            RefreshViews();
        }
        else
        {
            RemoveLikedSong(videoId);
        }
    }

    public void MirrorOfflineLike(LocalTrack track)
    {
        bool liked = LocalDatabaseManager.Shared.IsLiked(track.Id)
            || LocalDatabaseManager.Shared.IsLiked(track.FilePath)
            || track.IsLiked;
        string key = !string.IsNullOrWhiteSpace(track.YtVideoId) ? track.YtVideoId : track.FilePath;
        if (liked)
        {
            LocalDatabaseManager.Shared.AddLikedSong(new LikedSongRecord(
                VideoId: key,
                Title: track.Title,
                Artist: track.Artist,
                Album: track.Album,
                ArtworkUrl: track.ArtworkPath ?? "",
                Duration: track.Duration,
                DateLiked: DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                Synced: true,
                SourceType: "local"));
        }
        else
        {
            LocalDatabaseManager.Shared.RemoveLikedSong(key);
        }
        LikedSongsUpdated?.Invoke();
    }
}
