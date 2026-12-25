using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services;

public enum PlaylistSortMode
{
    Custom,
    Title,
    Artist,
    Duration,
    DateAdded
}

public static class PlaylistSortModeExtensions
{
    public static string ToStorageString(this PlaylistSortMode mode) => mode switch
    {
        PlaylistSortMode.Custom => "custom",
        PlaylistSortMode.Title => "title",
        PlaylistSortMode.Artist => "artist",
        PlaylistSortMode.Duration => "duration",
        PlaylistSortMode.DateAdded => "dateAdded",
        _ => "custom"
    };

    public static PlaylistSortMode Parse(string? raw) => raw switch
    {
        "title" => PlaylistSortMode.Title,
        "artist" => PlaylistSortMode.Artist,
        "duration" => PlaylistSortMode.Duration,
        "dateAdded" => PlaylistSortMode.DateAdded,
        _ => PlaylistSortMode.Custom
    };
}

/// <summary>
/// Manages local + YTM-synced playlists, smart playlists, folders, sorting, and playlist file import/export.
/// Mirrors PlaylistManager.swift.
/// </summary>
public sealed class PlaylistManager
{
    private static readonly Lazy<PlaylistManager> LazyInstance = new(() => new PlaylistManager());
    public static PlaylistManager Shared => LazyInstance.Value;

    private readonly LocalDatabaseManager _db;
    private readonly LocalLibraryManager _library;
    private readonly HistoryManager _history;
    private readonly SettingsService _settings;

    public event Action? PlaylistsUpdated;
    public event Action? TracksEdited;
    public void RefreshViews() => PlaylistsUpdated?.Invoke();

    public void AppendTrack(PlaylistItemRecord item)
    {
        _db.AppendPlaylistItem(item);
        TracksEdited?.Invoke();
        RefreshViews();
    }

    public void RemoveTrack(string itemId, string playlistId)
    {
        _db.RemovePlaylistItem(itemId, playlistId);
        TracksEdited?.Invoke();
        RefreshViews();
    }

    public PlaylistManager(
        LocalDatabaseManager? db = null,
        LocalLibraryManager? library = null,
        HistoryManager? history = null,
        SettingsService? settings = null)
    {
        _db = db ?? LocalDatabaseManager.Shared;
        _library = library ?? LocalLibraryManager.Shared;
        _history = history ?? HistoryManager.Shared;
        _settings = settings ?? SettingsService.Shared;
        CleanPresetPlaylistsOnceIfNeeded();
    }

    private void CleanPresetPlaylistsOnceIfNeeded()
    {
        if (_settings.Read(d => d.CleanedPresetPlaylistsV1)) return;
        _settings.Update(d => d.CleanedPresetPlaylistsV1 = true);

        var presets = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "chill vibes", "workout & gym", "night drive", "deep focus",
            "lo-fi beats", "top hits", "rock & indie", "rainy acoustic",
            "morning energy", "relax & sleep", "party & dance"
        };

        foreach (var pl in _db.FetchPlaylists())
        {
            if (presets.Contains(pl.Name) && pl.ItemCount == 0)
            {
                _db.DeletePlaylist(pl.Id);
            }
        }
    }

    public List<PlaylistRecord> FetchPlaylists() => _db.FetchPlaylists();

    public List<PlaylistRecord> FetchSmartPlaylists()
    {
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var allLocal = _library.AllTracks;
        double cutoff = now - (30 * 86400);
        int recentCount = Math.Min(50, allLocal.Count(t => t.DateAdded.ToUnixTimeSeconds() >= cutoff));
        int recentlyAddedCount = recentCount > 0 ? recentCount : Math.Min(50, allLocal.Count);
        int historyCount = Math.Min(50, _history.FetchHistory(50, 0).Count);

        return
        [
            new PlaylistRecord("smart_recently_added", "Recently Added", now, now, recentlyAddedCount,
                DescriptionText: "Latest tracks in your local library", IsSmart: true, SmartRule: "recently_added"),
            new PlaylistRecord("smart_recently_played", "Recently Played", now, now, historyCount,
                DescriptionText: "Last 50 tracks you listened to", IsSmart: true, SmartRule: "recently_played"),
            new PlaylistRecord("smart_offline_ready", "Offline Library", now, now, allLocal.Count,
                DescriptionText: "All downloaded & local tracks", IsSmart: true, SmartRule: "offline_ready")
        ];
    }

    public string? CreatePlaylist(string name)
    {
        string? id = _db.CreatePlaylist(name);
        if (id is not null) PlaylistsUpdated?.Invoke();
        return id;
    }

    public string? DuplicatePlaylist(string sourcePlaylistId, string? newName = null)
    {
        var source = _db.FetchPlaylists().FirstOrDefault(p => p.Id == sourcePlaylistId);
        if (source is null) return null;

        string targetName = string.IsNullOrWhiteSpace(newName) ? $"{source.Name} (Copy)" : newName.Trim();
        string? newId = _db.CreatePlaylist(targetName);
        if (newId is null) return null;

        _db.UpdatePlaylistMetadata(newId, targetName, source.DescriptionText, source.ArtworkPath, source.PrivacyStatus);

        var items = FetchPlaylistItems(sourcePlaylistId);
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var copied = items.Select((item, idx) => new PlaylistItemRecord(
            Guid.NewGuid().ToString(),
            newId,
            idx,
            item.RefType,
            item.RefId,
            item.YtVideoId,
            item.YtSetVideoId,
            item.Title,
            item.Artist,
            item.ArtworkUrl,
            item.Duration,
            item.IsLiked,
            now)).ToList();

        _db.ReplacePlaylistItems(newId, copied);
        PlaylistsUpdated?.Invoke();
        return newId;
    }

    public string? MergePlaylists(IReadOnlyList<string> sourcePlaylistIds, string targetName, bool deduplicate = true)
    {
        string cleanName = targetName.Trim();
        if (string.IsNullOrEmpty(cleanName) || sourcePlaylistIds.Count == 0) return null;

        string? newId = _db.CreatePlaylist(cleanName);
        if (newId is null) return null;

        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var merged = new List<PlaylistItemRecord>();
        var seenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (string srcId in sourcePlaylistIds)
        {
            foreach (var item in FetchPlaylistItems(srcId))
            {
                string key = !string.IsNullOrEmpty(item.YtVideoId)
                    ? $"yt:{item.YtVideoId}"
                    : $"{item.RefType}:{item.RefId}";

                if (deduplicate && !seenKeys.Add(key)) continue;

                merged.Add(new PlaylistItemRecord(
                    Guid.NewGuid().ToString(),
                    newId,
                    merged.Count,
                    item.RefType,
                    item.RefId,
                    item.YtVideoId,
                    null,
                    item.Title,
                    item.Artist,
                    item.ArtworkUrl,
                    item.Duration,
                    item.IsLiked,
                    now));
            }
        }

        _db.ReplacePlaylistItems(newId, merged);
        PlaylistsUpdated?.Invoke();
        return newId;
    }

    public string? ImportFolderAsPlaylist(string folderPath, string? playlistName = null)
    {
        if (string.IsNullOrWhiteSpace(folderPath) || !Directory.Exists(folderPath)) return null;

        var audioExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".mp3", ".flac", ".wav", ".aac", ".m4a", ".ogg", ".opus", ".wma", ".alac"
        };

        var files = Directory.EnumerateFiles(folderPath, "*.*", SearchOption.AllDirectories)
            .Where(f => audioExtensions.Contains(Path.GetExtension(f)))
            .OrderBy(f => f, StringComparer.OrdinalIgnoreCase)
            .ToList();

        if (files.Count == 0) return null;

        string name = string.IsNullOrWhiteSpace(playlistName)
            ? new DirectoryInfo(folderPath).Name
            : playlistName.Trim();

        string? newId = _db.CreatePlaylist(name);
        if (newId is null) return null;

        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var records = new List<PlaylistItemRecord>(files.Count);
        for (int i = 0; i < files.Count; i++)
        {
            string file = files[i];
            var local = _library.AllTracks.FirstOrDefault(t => string.Equals(t.FilePath, file, StringComparison.OrdinalIgnoreCase));
            records.Add(new PlaylistItemRecord(
                Guid.NewGuid().ToString(),
                newId,
                i,
                "local",
                file,
                local?.YtVideoId,
                null,
                local?.Title ?? Path.GetFileNameWithoutExtension(file),
                local?.Artist ?? "Unknown Artist",
                local?.ArtworkPath ?? "",
                local is not null ? StringHelpers.FormatTime(local.Duration) : "",
                local?.IsLiked ?? false,
                now));
        }

        _db.ReplacePlaylistItems(newId, records);
        PlaylistsUpdated?.Invoke();
        return newId;
    }

    public async Task<(string? PlaylistId, string Title, int AddedCount, int TotalCount, bool Truncated)> ImportSoundCloudPlaylistAsync(
        string soundCloudUrl,
        CancellationToken ct = default)
    {
        var meta = await SoundCloudPlaylistImporter.FetchPlaylistAsync(soundCloudUrl, ct).ConfigureAwait(false);
        using var gate = new SemaphoreSlim(4);
        var matched = new YtmTrackRef?[meta.Tracks.Count];

        var tasks = meta.Tracks.Select(async (item, idx) =>
        {
            await gate.WaitAsync(ct).ConfigureAwait(false);
            try
            {
                string query = $"{item.Title} {item.Artist}".Trim();
                var candidates = await Network.YtmClient.Shared
                    .SearchTracksAsync(query, Network.YtmSearchFilter.Songs, 5, ct)
                    .ConfigureAwait(false);
                if (candidates.Count > 0)
                    matched[idx] = candidates[0];
            }
            catch
            {
                // Skip individual search failures so the rest of the playlist still imports.
            }
            finally
            {
                gate.Release();
            }
        });

        await Task.WhenAll(tasks).ConfigureAwait(false);

        var seen = new HashSet<string>(StringComparer.Ordinal);
        var ordered = new List<YtmTrackRef>();
        foreach (var t in matched)
        {
            if (t is not null && !string.IsNullOrEmpty(t.VideoId) && seen.Add(t.VideoId))
                ordered.Add(t);
        }

        if (ordered.Count == 0)
            return (null, meta.Title, 0, meta.Tracks.Count, meta.Truncated);

        string title = string.IsNullOrWhiteSpace(meta.Title) ? "SoundCloud Playlist" : meta.Title;
        string? newId = _db.CreatePlaylist(title);
        if (newId is null)
            return (null, title, 0, meta.Tracks.Count, meta.Truncated);

        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var records = ordered.Select((track, i) => new PlaylistItemRecord(
            Guid.NewGuid().ToString(),
            newId,
            i,
            "yt",
            track.VideoId,
            track.VideoId,
            null,
            track.Title,
            track.Artist,
            track.ArtworkUrl,
            track.Duration,
            false,
            now)).ToList();

        _db.ReplacePlaylistItems(newId, records);
        PlaylistsUpdated?.Invoke();
        return (newId, title, ordered.Count, meta.Tracks.Count, meta.Truncated);
    }

    public void RenamePlaylist(string id, string name)
    {
        _db.RenamePlaylist(id, name);
        MarkSyncedDirtyIfNeeded(id);
        PlaylistsUpdated?.Invoke();
    }

    public void UpdatePlaylistMetadata(string id, string name, string descriptionText, string artworkPath, string privacyStatus)
    {
        string cleanName = name.Trim();
        if (string.IsNullOrEmpty(cleanName)) return;
        _db.UpdatePlaylistMetadata(id, cleanName, descriptionText.Trim(), artworkPath.Trim(), privacyStatus);
        MarkSyncedDirtyIfNeeded(id);
        PlaylistsUpdated?.Invoke();
    }

    public void SetSortMode(PlaylistSortMode mode, string playlistId)
    {
        _db.SetPlaylistSortMode(playlistId, mode.ToStorageString());
        PlaylistsUpdated?.Invoke();
    }

    public void DeletePlaylist(string id, bool deleteFromYtm = false)
    {
        if (deleteFromYtm)
        {
            var pl = _db.FetchPlaylists().FirstOrDefault(p => p.Id == id);
            if (pl?.YtPlaylistId is { Length: > 0 } ytid)
            {
                _db.RecordSyncTombstone("playlist", ytid);
            }
        }
        _db.DeletePlaylist(id);
        PlaylistsUpdated?.Invoke();
    }

    public List<PlaylistFolderRecord> FetchFolders() => _db.FetchPlaylistFolders();

    public string? CreateFolder(string name)
    {
        string clean = name.Trim();
        if (string.IsNullOrEmpty(clean)) return null;
        string? id = _db.CreatePlaylistFolder(clean);
        if (id is not null) PlaylistsUpdated?.Invoke();
        return id;
    }

    public void RenameFolder(string id, string name)
    {
        string clean = name.Trim();
        if (string.IsNullOrEmpty(clean)) return;
        _db.RenamePlaylistFolder(id, clean);
        PlaylistsUpdated?.Invoke();
    }

    public void DeleteFolder(string id)
    {
        _db.DeletePlaylistFolder(id);
        PlaylistsUpdated?.Invoke();
    }

    public void MovePlaylist(string id, string? folderId)
    {
        _db.SetPlaylistFolder(id, folderId);
        PlaylistsUpdated?.Invoke();
    }

    public List<PlaylistItemRecord> FetchPlaylistItems(string playlistId)
    {
        if (playlistId.StartsWith("smart_", StringComparison.Ordinal))
            return FetchSmartPlaylistItems(playlistId);

        var items = _db.FetchPlaylistItems(playlistId);
        var pl = _db.FetchPlaylists().FirstOrDefault(p => p.Id == playlistId);
        var mode = PlaylistSortModeExtensions.Parse(pl?.SortMode);
        return mode == PlaylistSortMode.Custom ? items : SortItems(items, mode);
    }

    private List<PlaylistItemRecord> FetchSmartPlaylistItems(string smartId)
    {
        var tracks = _library.AllTracks;
        return smartId switch
        {
            "smart_recently_added" => tracks.OrderByDescending(t => t.DateAdded).Take(50)
                .Select((t, idx) => new PlaylistItemRecord(
                    $"smart-recent-{t.Id}", smartId, idx, "local", t.FilePath, t.YtVideoId, null,
                    t.Title, t.Artist, t.ArtworkPath ?? "", StringHelpers.FormatTime(t.Duration), t.IsLiked,
                    t.DateAdded.ToUnixTimeSeconds())).ToList(),
            "smart_recently_played" => _history.FetchHistory(50, 0)
                .Select((h, idx) =>
                {
                    bool isLocal = h.SourceType == "local" || !string.IsNullOrEmpty(h.FilePath);
                    return new PlaylistItemRecord(
                        $"smart-hist-{h.Id}", smartId, idx, isLocal ? "local" : "yt",
                        isLocal ? (h.FilePath ?? h.Id) : (h.YtVideoId ?? h.Id), h.YtVideoId, null,
                        h.Title, h.Artist, h.ArtworkUrl, StringHelpers.FormatTime(h.Duration), false, h.PlayedAt);
                }).ToList(),
            "smart_offline_ready" => tracks
                .Select((t, idx) => new PlaylistItemRecord(
                    $"smart-off-{t.Id}", smartId, idx, "local", t.FilePath, t.YtVideoId, null,
                    t.Title, t.Artist, t.ArtworkPath ?? "", StringHelpers.FormatTime(t.Duration), t.IsLiked,
                    t.DateAdded.ToUnixTimeSeconds())).ToList(),
            _ => []
        };
    }

    public static List<PlaylistItemRecord> SortItems(IReadOnlyList<PlaylistItemRecord> items, PlaylistSortMode mode) => mode switch
    {
        PlaylistSortMode.Custom => items.OrderBy(i => i.SortOrder).ToList(),
        PlaylistSortMode.Title => items.OrderBy(i => i.Title, StringComparer.CurrentCultureIgnoreCase).ToList(),
        PlaylistSortMode.Artist => items.OrderBy(i => i.Artist, StringComparer.CurrentCultureIgnoreCase)
                                        .ThenBy(i => i.Title, StringComparer.CurrentCultureIgnoreCase).ToList(),
        PlaylistSortMode.Duration => items.OrderBy(i => StringHelpers.ParseDurationSeconds(i.Duration)).ToList(),
        PlaylistSortMode.DateAdded => items.OrderByDescending(i => i.DateAdded).ToList(),
        _ => items.ToList()
    };

    public PlaylistFileCodec.Document ExportDocument(PlaylistRecord playlist)
    {
        var items = FetchPlaylistItems(playlist.Id);
        var tracks = new List<PlaylistFileCodec.Track>();
        foreach (var item in items)
        {
            if (item.RefType == "local")
            {
                tracks.Add(new PlaylistFileCodec.Track(item.RefId, item.Title, item.Artist));
                continue;
            }
            string vid = !string.IsNullOrEmpty(item.YtVideoId) ? item.YtVideoId : item.RefId;
            if (!string.IsNullOrEmpty(vid))
            {
                tracks.Add(new PlaylistFileCodec.Track($"https://music.youtube.com/watch?v={vid}", item.Title, item.Artist, vid));
            }
        }
        return new PlaylistFileCodec.Document(playlist.Name, tracks);
    }

    public string? ImportPlaylistFile(PlaylistFileCodec.Document document)
    {
        string name = document.Name.Trim();
        if (string.IsNullOrEmpty(name) || document.Tracks.Count == 0) return null;
        string? playlistId = CreatePlaylist(name);
        if (playlistId is null) return null;

        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var records = new List<PlaylistItemRecord>(document.Tracks.Count);
        for (int i = 0; i < document.Tracks.Count; i++)
        {
            var t = document.Tracks[i];
            if (!string.IsNullOrEmpty(t.YtVideoId))
            {
                records.Add(new PlaylistItemRecord(
                    Guid.NewGuid().ToString(), playlistId, i, "yt", t.YtVideoId, t.YtVideoId, null,
                    string.IsNullOrWhiteSpace(t.Title) ? t.YtVideoId : t.Title, t.Artist, "", "", false, now));
            }
            else if (!string.IsNullOrEmpty(t.Path))
            {
                string title = string.IsNullOrWhiteSpace(t.Title) ? Path.GetFileNameWithoutExtension(t.Path) : t.Title;
                records.Add(new PlaylistItemRecord(
                    Guid.NewGuid().ToString(), playlistId, i, "local", t.Path, null, null,
                    title, t.Artist, "", "", false, now));
            }
            else if (!string.IsNullOrEmpty(t.Title))
            {
                // Match local library first, otherwise mark unresolved query for YTMClient lookup
                var local = _library.FindBestLocalTrack($"{t.Title} {t.Artist}");
                if (local is not null)
                {
                    records.Add(new PlaylistItemRecord(
                        Guid.NewGuid().ToString(), playlistId, i, "local", local.FilePath, local.YtVideoId, null,
                        local.Title, local.Artist, local.ArtworkPath ?? "", StringHelpers.FormatTime(local.Duration), local.IsLiked, now));
                }
                else
                {
                    records.Add(new PlaylistItemRecord(
                        Guid.NewGuid().ToString(), playlistId, i, "yt_pending", $"{t.Title} {t.Artist}".Trim(), null, null,
                        t.Title, t.Artist, "", "", false, now));
                }
            }
        }

        _db.ReplacePlaylistItems(playlistId, records);
        PlaylistsUpdated?.Invoke();
        return playlistId;
    }

    private void MarkSyncedDirtyIfNeeded(string playlistId)
    {
        var pl = _db.FetchPlaylists().FirstOrDefault(p => p.Id == playlistId);
        if (pl?.YtPlaylistId is not null)
        {
            _db.MarkPlaylistDirty(playlistId);
        }
    }
}
