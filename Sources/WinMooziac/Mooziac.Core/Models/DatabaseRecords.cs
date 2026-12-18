namespace Mooziac.Core.Models;

public sealed record CachedTrackRecord(
    string Id,
    string FilePath,
    string Title,
    string Artist,
    string Album,
    double Duration,
    double DateAdded,
    double DateModified,
    long FileSize,
    bool IsLiked,
    string? LrcPath,
    string? YtVideoId = null)
{
    public LocalTrack ToLocalTrack() => new(
        id: Id,
        title: Title,
        artist: Artist,
        filePath: FilePath,
        album: Album,
        duration: Duration,
        artworkPath: null,
        lrcPath: string.IsNullOrEmpty(LrcPath) ? null : LrcPath,
        isLiked: IsLiked,
        dateAdded: DateTimeOffset.FromUnixTimeSeconds((long)DateAdded),
        ytVideoId: YtVideoId);
}

public sealed record PlaylistFolderRecord(
    string Id,
    string Name,
    int SortOrder = 0,
    double CreatedAt = 0.0,
    double UpdatedAt = 0.0);

public sealed record PlaylistSyncTombstone(
    string Id,
    string EntityType,
    string YtPlaylistId,
    string? YtVideoId,
    string? YtSetVideoId,
    double CreatedAt);

public sealed record PlaylistRecord(
    string Id,
    string Name,
    double CreatedAt,
    double UpdatedAt,
    int ItemCount,
    string? YtPlaylistId = null,
    bool Synced = false,
    bool Dirty = false,
    string DescriptionText = "",
    string ArtworkPath = "",
    string PrivacyStatus = "private",
    string SortMode = "custom",
    string? FolderId = null,
    bool IsSmart = false,
    string? SmartRule = null);

public sealed record PlaylistItemRecord(
    string Id,
    string PlaylistId,
    int SortOrder,
    string RefType,
    string RefId,
    string? YtVideoId,
    string? YtSetVideoId,
    string Title,
    string Artist = "",
    string ArtworkUrl = "",
    string Duration = "",
    bool IsLiked = false,
    double DateAdded = 0.0);

public sealed record HistoryRecord(
    string Id,
    string Title,
    string Artist = "",
    string Album = "",
    string ArtworkUrl = "",
    string? YtVideoId = null,
    string? FilePath = null,
    double PlayedAt = 0.0,
    double Duration = 0.0,
    string SourceType = "online")
{
    public string RelativePlayedTimeString
    {
        get
        {
            double diff = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - PlayedAt;
            if (diff < 60) return "Just now";
            if (diff < 3600) return $"{Math.Max(1, (int)(diff / 60))}m ago";
            if (diff < 86400) return $"{(int)(diff / 3600)}h ago";
            if (diff < 172800) return "Yesterday";
            return DateTimeOffset.FromUnixTimeSeconds((long)PlayedAt).ToLocalTime().ToString("MMM d, yyyy");
        }
    }
}

public sealed record VideoHistoryRecord(
    string Id,
    string VideoId,
    string Title,
    string Channel = "",
    string ArtworkUrl = "",
    double Duration = 0.0,
    double PlayedAt = 0.0,
    double LastPosition = 0.0);

public sealed record LocalPlaylistRecord(
    string Id,
    string Name,
    double CreatedAt,
    double UpdatedAt,
    int ItemCount = 0);

public sealed record LocalPlaylistItemRecord(
    string Id,
    string PlaylistId,
    string VideoId,
    string Title,
    string Channel = "",
    string ArtworkUrl = "",
    double Duration = 0.0,
    double DateAdded = 0.0);

public sealed record LikedVideoRecord(
    string VideoId,
    string Title,
    string Channel = "",
    string ArtworkUrl = "",
    double Duration = 0.0,
    double DateLiked = 0.0);
