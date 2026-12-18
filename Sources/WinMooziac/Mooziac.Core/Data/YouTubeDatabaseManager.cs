using Microsoft.Data.Sqlite;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;

namespace Mooziac.Core.Data;

/// <summary>
/// Manages %LOCALAPPDATA%\Mooziac\mooziactube.sqlite3.
/// Exact schema, PRAGMA, default "Favorites" playlist seed, and CRUD parity with YouTubeDatabaseManager.swift.
/// </summary>
public sealed class YouTubeDatabaseManager : IDisposable
{
    private static readonly Lazy<YouTubeDatabaseManager> LazyInstance = new(() => new YouTubeDatabaseManager());
    public static YouTubeDatabaseManager Shared => LazyInstance.Value;

    public event Action? HistoryDidChange;
    public event Action? PlaylistsDidChange;
    public event Action<bool>? LikedVideosDidChange;

    private readonly object _dbLock = new();
    private SqliteConnection? _connection;
    private string _lastLoggedVideoId = string.Empty;
    private double _lastLoggedAt;

    public string DatabaseFilePath { get; }

    public YouTubeDatabaseManager(string? customDbPath = null)
    {
        DatabaseFilePath = string.IsNullOrWhiteSpace(customDbPath)
            ? Path.Combine(SettingsService.DefaultDataDirectory, "mooziactube.sqlite3")
            : customDbPath;
        OpenAndInitialize();
    }

    private void OpenAndInitialize()
    {
        lock (_dbLock)
        {
            var dir = Path.GetDirectoryName(DatabaseFilePath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

            _connection = new SqliteConnection($"Data Source={DatabaseFilePath};Pooling=False;");
            _connection.Open();

            ExecuteNonQuery(_connection, """
                PRAGMA journal_mode = WAL;
                PRAGMA synchronous = NORMAL;
                PRAGMA foreign_keys = ON;
                PRAGMA busy_timeout = 5000;
                """);

            ExecuteNonQuery(_connection, $"""
                CREATE TABLE IF NOT EXISTS history (
                    id TEXT PRIMARY KEY,
                    video_id TEXT NOT NULL,
                    title TEXT NOT NULL,
                    channel TEXT DEFAULT '',
                    artwork_url TEXT DEFAULT '',
                    duration REAL DEFAULT 0,
                    played_at REAL NOT NULL,
                    last_position REAL DEFAULT 0
                );
                CREATE INDEX IF NOT EXISTS idx_history_played_at ON history(played_at DESC);
                CREATE INDEX IF NOT EXISTS idx_history_video_id ON history(video_id);

                CREATE TABLE IF NOT EXISTS playlists (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    item_count INTEGER DEFAULT 0
                );

                CREATE TABLE IF NOT EXISTS playlist_items (
                    id TEXT PRIMARY KEY,
                    playlist_id TEXT NOT NULL,
                    video_id TEXT NOT NULL,
                    title TEXT NOT NULL,
                    channel TEXT DEFAULT '',
                    artwork_url TEXT DEFAULT '',
                    duration REAL DEFAULT 0,
                    date_added REAL NOT NULL,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
                );
                CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist ON playlist_items(playlist_id);

                CREATE TABLE IF NOT EXISTS liked_videos (
                    video_id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    channel TEXT DEFAULT '',
                    artwork_url TEXT DEFAULT '',
                    duration REAL DEFAULT 0,
                    date_liked REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_liked_videos_date ON liked_videos(date_liked DESC);

                {TrimCutSqliteStore.CreateTableSql("video_cuts")}
                """);
        }

        if (FetchPlaylists().Count == 0)
        {
            CreatePlaylist("Favorites");
        }
    }

    private static void ExecuteNonQuery(SqliteConnection conn, string sql)
    {
        using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.ExecuteNonQuery();
    }

    // MARK: - History

    public void RecordHistory(string videoId, string title, string channel, double duration, double lastPosition)
    {
        string cleanVid = videoId.Trim();
        string cleanTitle = title.Trim();
        if (string.IsNullOrEmpty(cleanVid) || string.IsNullOrEmpty(cleanTitle)) return;

        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        bool inserted = false;

        lock (_dbLock)
        {
            if (_connection is null) return;
            if (_lastLoggedVideoId == cleanVid && now - _lastLoggedAt < 15.0) return;
            _lastLoggedVideoId = cleanVid;
            _lastLoggedAt = now;

            using var tx = _connection.BeginTransaction();
            using var del = _connection.CreateCommand();
            del.Transaction = tx;
            del.CommandText = "DELETE FROM history WHERE video_id = $vid;";
            del.Parameters.AddWithValue("$vid", cleanVid);
            del.ExecuteNonQuery();

            using var ins = _connection.CreateCommand();
            ins.Transaction = tx;
            ins.CommandText = """
                INSERT INTO history (id, video_id, title, channel, artwork_url, duration, played_at, last_position)
                VALUES ($id, $vid, $title, $channel, $art, $dur, $played, $pos);
                """;
            ins.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
            ins.Parameters.AddWithValue("$vid", cleanVid);
            ins.Parameters.AddWithValue("$title", cleanTitle);
            ins.Parameters.AddWithValue("$channel", channel);
            ins.Parameters.AddWithValue("$art", $"https://i.ytimg.com/vi/{cleanVid}/hqdefault.jpg");
            ins.Parameters.AddWithValue("$dur", duration);
            ins.Parameters.AddWithValue("$played", now);
            ins.Parameters.AddWithValue("$pos", lastPosition);
            inserted = ins.ExecuteNonQuery() > 0;
            tx.Commit();
        }

        if (inserted) HistoryDidChange?.Invoke();
    }

    public List<VideoHistoryRecord> FetchHistory(int limit = 100)
    {
        var results = new List<VideoHistoryRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT id, video_id, title, channel, artwork_url, duration, played_at, last_position FROM history ORDER BY played_at DESC LIMIT $limit;";
            cmd.Parameters.AddWithValue("$limit", limit);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new VideoHistoryRecord(
                    Id: reader.GetString(0),
                    VideoId: reader.GetString(1),
                    Title: reader.GetString(2),
                    Channel: reader.IsDBNull(3) ? "" : reader.GetString(3),
                    ArtworkUrl: reader.IsDBNull(4) ? "" : reader.GetString(4),
                    Duration: reader.IsDBNull(5) ? 0.0 : reader.GetDouble(5),
                    PlayedAt: reader.GetDouble(6),
                    LastPosition: reader.IsDBNull(7) ? 0.0 : reader.GetDouble(7)));
            }
        }
        return results;
    }

    public void DeleteHistory(string videoId)
    {
        string cleanVid = videoId.Trim();
        if (string.IsNullOrEmpty(cleanVid)) return;
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "DELETE FROM history WHERE video_id = $vid;";
            cmd.Parameters.AddWithValue("$vid", cleanVid);
            cmd.ExecuteNonQuery();
        }
        HistoryDidChange?.Invoke();
    }

    public void ClearHistory()
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            ExecuteNonQuery(_connection, "DELETE FROM history;");
        }
        HistoryDidChange?.Invoke();
    }

    // MARK: - Liked Videos

    public bool IsVideoLiked(string videoId)
    {
        if (string.IsNullOrEmpty(videoId)) return false;
        lock (_dbLock)
        {
            if (_connection is null) return false;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT 1 FROM liked_videos WHERE video_id = $vid LIMIT 1;";
            cmd.Parameters.AddWithValue("$vid", videoId);
            return cmd.ExecuteScalar() is not null;
        }
    }

    public bool ToggleLike(string videoId, string title, string channel, double duration)
    {
        string cleanVid = videoId.Trim();
        if (string.IsNullOrEmpty(cleanVid)) return false;

        bool currentlyLiked = IsVideoLiked(cleanVid);
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is null) return false;
            if (currentlyLiked)
            {
                using var del = _connection.CreateCommand();
                del.CommandText = "DELETE FROM liked_videos WHERE video_id = $vid;";
                del.Parameters.AddWithValue("$vid", cleanVid);
                del.ExecuteNonQuery();
            }
            else
            {
                using var ins = _connection.CreateCommand();
                ins.CommandText = """
                    INSERT OR REPLACE INTO liked_videos (video_id, title, channel, artwork_url, duration, date_liked)
                    VALUES ($vid, $title, $channel, $art, $dur, $date);
                    """;
                ins.Parameters.AddWithValue("$vid", cleanVid);
                ins.Parameters.AddWithValue("$title", title);
                ins.Parameters.AddWithValue("$channel", channel);
                ins.Parameters.AddWithValue("$art", $"https://i.ytimg.com/vi/{cleanVid}/hqdefault.jpg");
                ins.Parameters.AddWithValue("$dur", duration);
                ins.Parameters.AddWithValue("$date", now);
                ins.ExecuteNonQuery();
            }
        }

        bool newState = !currentlyLiked;
        LikedVideosDidChange?.Invoke(newState);
        return newState;
    }

    public List<LikedVideoRecord> FetchLikedVideos()
    {
        var results = new List<LikedVideoRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT video_id, title, channel, artwork_url, duration, date_liked FROM liked_videos ORDER BY date_liked DESC;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new LikedVideoRecord(
                    VideoId: reader.GetString(0),
                    Title: reader.GetString(1),
                    Channel: reader.IsDBNull(2) ? "" : reader.GetString(2),
                    ArtworkUrl: reader.IsDBNull(3) ? "" : reader.GetString(3),
                    Duration: reader.IsDBNull(4) ? 0.0 : reader.GetDouble(4),
                    DateLiked: reader.GetDouble(5)));
            }
        }
        return results;
    }

    // MARK: - Playlists

    public string CreatePlaylist(string name)
    {
        string resolved = string.IsNullOrWhiteSpace(name) ? "New Playlist" : name.Trim();
        string id = Guid.NewGuid().ToString();
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is not null)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = "INSERT INTO playlists (id, name, created_at, updated_at, item_count) VALUES ($id, $name, $created, $updated, 0);";
                cmd.Parameters.AddWithValue("$id", id);
                cmd.Parameters.AddWithValue("$name", resolved);
                cmd.Parameters.AddWithValue("$created", now);
                cmd.Parameters.AddWithValue("$updated", now);
                cmd.ExecuteNonQuery();
            }
        }
        PlaylistsDidChange?.Invoke();
        return id;
    }

    public List<LocalPlaylistRecord> FetchPlaylists()
    {
        var results = new List<LocalPlaylistRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT p.id, p.name, p.created_at, p.updated_at, COUNT(pi.id) as count
                FROM playlists p
                LEFT JOIN playlist_items pi ON p.id = pi.playlist_id
                GROUP BY p.id
                ORDER BY p.updated_at DESC;
                """;
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new LocalPlaylistRecord(
                    Id: reader.GetString(0),
                    Name: reader.GetString(1),
                    CreatedAt: reader.GetDouble(2),
                    UpdatedAt: reader.GetDouble(3),
                    ItemCount: reader.GetInt32(4)));
            }
        }
        return results;
    }

    public void DeletePlaylist(string id)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "DELETE FROM playlists WHERE id = $id;";
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
        PlaylistsDidChange?.Invoke();
    }

    public bool AddVideoToPlaylist(string playlistId, string videoId, string title, string channel, double duration)
    {
        string cleanVid = videoId.Trim();
        if (string.IsNullOrEmpty(playlistId) || string.IsNullOrEmpty(cleanVid)) return false;

        bool added = false;
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is null) return false;
            using var chk = _connection.CreateCommand();
            chk.CommandText = "SELECT 1 FROM playlist_items WHERE playlist_id = $pid AND video_id = $vid LIMIT 1;";
            chk.Parameters.AddWithValue("$pid", playlistId);
            chk.Parameters.AddWithValue("$vid", cleanVid);
            if (chk.ExecuteScalar() is not null) return false;

            using var ins = _connection.CreateCommand();
            ins.CommandText = """
                INSERT INTO playlist_items (id, playlist_id, video_id, title, channel, artwork_url, duration, date_added)
                VALUES ($id, $pid, $vid, $title, $channel, $art, $dur, $date);
                """;
            ins.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
            ins.Parameters.AddWithValue("$pid", playlistId);
            ins.Parameters.AddWithValue("$vid", cleanVid);
            ins.Parameters.AddWithValue("$title", title);
            ins.Parameters.AddWithValue("$channel", channel);
            ins.Parameters.AddWithValue("$art", $"https://i.ytimg.com/vi/{cleanVid}/hqdefault.jpg");
            ins.Parameters.AddWithValue("$dur", duration);
            ins.Parameters.AddWithValue("$date", now);
            added = ins.ExecuteNonQuery() > 0;

            using var upd = _connection.CreateCommand();
            upd.CommandText = "UPDATE playlists SET updated_at = $updated WHERE id = $pid;";
            upd.Parameters.AddWithValue("$updated", now);
            upd.Parameters.AddWithValue("$pid", playlistId);
            upd.ExecuteNonQuery();
        }
        if (added) PlaylistsDidChange?.Invoke();
        return added;
    }

    public List<LocalPlaylistItemRecord> FetchPlaylistVideos(string playlistId)
    {
        var results = new List<LocalPlaylistItemRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT id, playlist_id, video_id, title, channel, artwork_url, duration, date_added FROM playlist_items WHERE playlist_id = $pid ORDER BY sort_order ASC, date_added DESC;";
            cmd.Parameters.AddWithValue("$pid", playlistId);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new LocalPlaylistItemRecord(
                    Id: reader.GetString(0),
                    PlaylistId: reader.GetString(1),
                    VideoId: reader.GetString(2),
                    Title: reader.GetString(3),
                    Channel: reader.IsDBNull(4) ? "" : reader.GetString(4),
                    ArtworkUrl: reader.IsDBNull(5) ? "" : reader.GetString(5),
                    Duration: reader.IsDBNull(6) ? 0.0 : reader.GetDouble(6),
                    DateAdded: reader.GetDouble(7)));
            }
        }
        return results;
    }

    public void RemoveVideoFromPlaylist(string playlistId, string videoId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "DELETE FROM playlist_items WHERE playlist_id = $pid AND video_id = $vid;";
            cmd.Parameters.AddWithValue("$pid", playlistId);
            cmd.Parameters.AddWithValue("$vid", videoId);
            cmd.ExecuteNonQuery();
        }
        PlaylistsDidChange?.Invoke();
    }

    public void RenamePlaylist(string id, string name)
    {
        string clean = name.Trim();
        if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(clean)) return;
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET name = $name, updated_at = $updated WHERE id = $id;";
            cmd.Parameters.AddWithValue("$name", clean);
            cmd.Parameters.AddWithValue("$updated", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
        PlaylistsDidChange?.Invoke();
    }

    public void ReorderPlaylistItems(string playlistId, IReadOnlyList<string> orderedVideoIds)
    {
        if (string.IsNullOrEmpty(playlistId)) return;
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = "UPDATE playlist_items SET sort_order = $ord WHERE playlist_id = $pid AND video_id = $vid;";
            var pOrd = cmd.Parameters.Add("$ord", SqliteType.Integer);
            cmd.Parameters.AddWithValue("$pid", playlistId);
            var pVid = cmd.Parameters.Add("$vid", SqliteType.Text);
            for (int i = 0; i < orderedVideoIds.Count; i++)
            {
                pOrd.Value = i;
                pVid.Value = orderedVideoIds[i];
                cmd.ExecuteNonQuery();
            }

            using var touch = _connection.CreateCommand();
            touch.Transaction = tx;
            touch.CommandText = "UPDATE playlists SET updated_at = $updated WHERE id = $pid;";
            touch.Parameters.AddWithValue("$updated", now);
            touch.Parameters.AddWithValue("$pid", playlistId);
            touch.ExecuteNonQuery();
            tx.Commit();
        }
        PlaylistsDidChange?.Invoke();
    }

    // MARK: - Smart Trimmer Video Cuts

    public bool UpsertVideoCut(TrimCutRecord cut)
    {
        lock (_dbLock)
        {
            return _connection is not null && TrimCutSqliteStore.Upsert(_connection, "video_cuts", cut);
        }
    }

    public TrimCutRecord? FetchVideoCut(string mediaKey)
    {
        lock (_dbLock)
        {
            return _connection is null ? null : TrimCutSqliteStore.Fetch(_connection, "video_cuts", mediaKey);
        }
    }

    public List<TrimCutRecord> FetchAllVideoCuts()
    {
        lock (_dbLock)
        {
            return _connection is null ? [] : TrimCutSqliteStore.FetchAll(_connection, "video_cuts");
        }
    }

    public bool DeleteVideoCut(string mediaKey)
    {
        lock (_dbLock)
        {
            return _connection is not null && TrimCutSqliteStore.Delete(_connection, "video_cuts", mediaKey);
        }
    }

    public void CheckpointAndClose()
    {
        lock (_dbLock)
        {
            if (_connection is not null)
            {
                try { ExecuteNonQuery(_connection, "PRAGMA wal_checkpoint(TRUNCATE);"); } catch { }
                _connection.Dispose();
                _connection = null;
            }
        }
    }

    public void Dispose() => CheckpointAndClose();
}
