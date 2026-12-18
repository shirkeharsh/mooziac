using Mooziac.Core.Data;
using Mooziac.Core.Models;

namespace Mooziac.Core.Services;

/// <summary>
/// Tracks deduplicated online & offline listening history backed by LocalDatabaseManager.
/// Mirrors HistoryManager.swift (omitting unused commitTimer fields per blueprint §E.6).
/// </summary>
public sealed class HistoryManager
{
    private static readonly Lazy<HistoryManager> LazyInstance = new(() => new HistoryManager());
    public static HistoryManager Shared => LazyInstance.Value;

    private readonly LocalDatabaseManager _db;
    private string _pendingTrackKey = string.Empty;

    public event Action? HistoryUpdated;

    public HistoryManager(LocalDatabaseManager? db = null)
    {
        _db = db ?? LocalDatabaseManager.Shared;
    }

    public void TrackDidStartOnline(
        string title,
        string artist,
        string album,
        string artworkUrl,
        string videoId,
        double duration)
    {
        string trimmedTitle = title.Trim();
        if (string.IsNullOrEmpty(trimmedTitle) || trimmedTitle == "Not Playing") return;

        string trackKey = $"{trimmedTitle.ToLowerInvariant()}__{artist.ToLowerInvariant()}__{videoId}";
        if (trackKey == _pendingTrackKey) return;
        _pendingTrackKey = trackKey;

        var record = new HistoryRecord(
            Id: Guid.NewGuid().ToString(),
            Title: trimmedTitle,
            Artist: artist.Trim(),
            Album: album.Trim(),
            ArtworkUrl: artworkUrl,
            YtVideoId: string.IsNullOrEmpty(videoId) ? null : videoId,
            FilePath: null,
            PlayedAt: DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            Duration: duration,
            SourceType: "online");

        _db.RecordHistoryItem(record);
        HistoryUpdated?.Invoke();
    }

    public void TrackDidStartOffline(LocalTrack track)
    {
        string trackKey = $"local__{track.Id}__{track.FilePath}";
        if (trackKey == _pendingTrackKey) return;
        _pendingTrackKey = trackKey;

        var record = new HistoryRecord(
            Id: Guid.NewGuid().ToString(),
            Title: track.Title,
            Artist: track.Artist,
            Album: track.Album,
            ArtworkUrl: track.FilePath,
            YtVideoId: track.YtVideoId,
            FilePath: track.FilePath,
            PlayedAt: DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            Duration: track.Duration,
            SourceType: "local");

        _db.RecordHistoryItem(record);
        HistoryUpdated?.Invoke();
    }

    public List<HistoryRecord> FetchHistory(int limit = 200, int offset = 0) =>
        _db.FetchHistory(limit, offset);

    public bool DeleteHistoryItem(string id)
    {
        bool ok = _db.DeleteHistoryItem(id);
        if (ok) HistoryUpdated?.Invoke();
        return ok;
    }

    public bool ClearHistory()
    {
        bool ok = _db.ClearHistory();
        if (ok) HistoryUpdated?.Invoke();
        return ok;
    }

    public int FetchHistoryCount() => _db.FetchHistoryCount();
}
