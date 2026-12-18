using Microsoft.Data.Sqlite;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;

namespace Mooziac.Core.Data;

/// <summary>
/// Manages %LOCALAPPDATA%\Mooziac\library.sqlite3 (schema v9).
/// Exact schema, index, PRAGMA, and CRUD parity with macOS LocalDatabaseManager.swift.
/// </summary>
public sealed class LocalDatabaseManager : IDisposable
{
    private static readonly Lazy<LocalDatabaseManager> LazyInstance = new(() => new LocalDatabaseManager());
    public static LocalDatabaseManager Shared => LazyInstance.Value;

    private readonly object _dbLock = new();
    private readonly object _likedCacheLock = new();
    private readonly Dictionary<string, bool> _likedCache = new(StringComparer.Ordinal);
    private SqliteConnection? _connection;

    public string DatabaseFilePath { get; }

    public LocalDatabaseManager(string? customDbPath = null)
    {
        DatabaseFilePath = string.IsNullOrWhiteSpace(customDbPath)
            ? Path.Combine(SettingsService.DefaultDataDirectory, "library.sqlite3")
            : customDbPath;
        OpenAndInitialize();
    }

    private void OpenAndInitialize()
    {
        lock (_dbLock)
        {
            var dir = Path.GetDirectoryName(DatabaseFilePath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

            try
            {
                _connection = OpenConnection(DatabaseFilePath);
                ApplyPragmas(_connection);
                ApplySchemaV9(_connection);
            }
            catch
            {
                RecoverCorruptDatabase();
            }
        }
    }

    private static SqliteConnection OpenConnection(string path)
    {
        var conn = new SqliteConnection($"Data Source={path};Pooling=False;");
        conn.Open();
        return conn;
    }

    private static void ApplyPragmas(SqliteConnection conn)
    {
        ExecuteNonQuery(conn, """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;
            PRAGMA busy_timeout = 5000;
            PRAGMA mmap_size = 16777216;
            PRAGMA cache_size = -2000;
            PRAGMA temp_store = MEMORY;
            """);
    }

    private static void ApplySchemaV9(SqliteConnection conn)
    {
        ExecuteNonQuery(conn, $"""
            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                file_path TEXT UNIQUE NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL,
                duration REAL NOT NULL,
                date_added REAL NOT NULL,
                date_modified REAL NOT NULL,
                file_size INTEGER NOT NULL,
                is_liked INTEGER NOT NULL DEFAULT 0,
                lrc_path TEXT,
                yt_video_id TEXT
            );
            CREATE INDEX IF NOT EXISTS idx_tracks_file_path ON tracks(file_path);
            CREATE INDEX IF NOT EXISTS idx_tracks_date_added ON tracks(date_added);

            CREATE TABLE IF NOT EXISTS playlists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                yt_playlist_id TEXT,
                synced INTEGER NOT NULL DEFAULT 0,
                dirty INTEGER NOT NULL DEFAULT 0,
                description_text TEXT NOT NULL DEFAULT '',
                artwork_path TEXT NOT NULL DEFAULT '',
                privacy_status TEXT NOT NULL DEFAULT 'private',
                sort_mode TEXT NOT NULL DEFAULT 'custom',
                folder_id TEXT
            );

            CREATE TABLE IF NOT EXISTS playlist_items (
                id TEXT PRIMARY KEY,
                playlist_id TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                ref_type TEXT NOT NULL,
                ref_id TEXT NOT NULL,
                yt_video_id TEXT,
                title TEXT NOT NULL,
                artist TEXT NOT NULL DEFAULT '',
                artwork_url TEXT NOT NULL DEFAULT '',
                duration TEXT NOT NULL DEFAULT '',
                is_liked INTEGER NOT NULL DEFAULT 0,
                date_added REAL NOT NULL,
                yt_set_video_id TEXT,
                FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
            );
            CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist ON playlist_items(playlist_id, sort_order);
            CREATE INDEX IF NOT EXISTS idx_playlist_items_yt_video ON playlist_items(yt_video_id);

            CREATE TABLE IF NOT EXISTS listening_history (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL DEFAULT '',
                album TEXT NOT NULL DEFAULT '',
                artwork_url TEXT NOT NULL DEFAULT '',
                yt_video_id TEXT,
                file_path TEXT,
                played_at REAL NOT NULL,
                duration REAL NOT NULL DEFAULT 0.0,
                source_type TEXT NOT NULL DEFAULT 'online'
            );
            CREATE INDEX IF NOT EXISTS idx_history_played_at ON listening_history(played_at DESC);
            CREATE INDEX IF NOT EXISTS idx_history_video_id ON listening_history(yt_video_id);
            CREATE INDEX IF NOT EXISTS idx_history_file_path ON listening_history(file_path);

            CREATE TABLE IF NOT EXISTS liked_songs (
                video_id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL DEFAULT '',
                album TEXT NOT NULL DEFAULT '',
                artwork_url TEXT NOT NULL DEFAULT '',
                duration REAL NOT NULL DEFAULT 0.0,
                date_liked REAL NOT NULL,
                synced INTEGER NOT NULL DEFAULT 0,
                source_type TEXT NOT NULL DEFAULT 'ytm'
            );
            CREATE INDEX IF NOT EXISTS idx_liked_songs_date ON liked_songs(date_liked DESC);

            CREATE TABLE IF NOT EXISTS playlist_folders (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS playlist_sync_tombstones (
                id TEXT PRIMARY KEY,
                entity_type TEXT NOT NULL,
                yt_playlist_id TEXT NOT NULL,
                yt_video_id TEXT,
                yt_set_video_id TEXT,
                created_at REAL NOT NULL
            );

            {TrimCutSqliteStore.CreateTableSql("track_cuts")}

            PRAGMA user_version = 9;
            """);

        EnsureColumn(conn, "tracks", "is_liked", "INTEGER NOT NULL DEFAULT 0");
        EnsureColumn(conn, "tracks", "lrc_path", "TEXT");
        EnsureColumn(conn, "tracks", "yt_video_id", "TEXT");

        EnsureColumn(conn, "playlists", "yt_playlist_id", "TEXT");
        EnsureColumn(conn, "playlists", "synced", "INTEGER NOT NULL DEFAULT 0");
        EnsureColumn(conn, "playlists", "dirty", "INTEGER NOT NULL DEFAULT 0");
        EnsureColumn(conn, "playlists", "description_text", "TEXT NOT NULL DEFAULT ''");
        EnsureColumn(conn, "playlists", "artwork_path", "TEXT NOT NULL DEFAULT ''");
        EnsureColumn(conn, "playlists", "privacy_status", "TEXT NOT NULL DEFAULT 'private'");
        EnsureColumn(conn, "playlists", "sort_mode", "TEXT NOT NULL DEFAULT 'custom'");
        EnsureColumn(conn, "playlists", "folder_id", "TEXT");

        EnsureColumn(conn, "playlist_items", "yt_set_video_id", "TEXT");
        EnsureColumn(conn, "playlist_items", "is_liked", "INTEGER NOT NULL DEFAULT 0");

        EnsureColumn(conn, "liked_songs", "synced", "INTEGER NOT NULL DEFAULT 0");
        EnsureColumn(conn, "liked_songs", "source_type", "TEXT NOT NULL DEFAULT 'ytm'");

        ExecuteNonQuery(conn, """
            CREATE INDEX IF NOT EXISTS idx_tracks_yt_video_id ON tracks(yt_video_id);
            CREATE INDEX IF NOT EXISTS idx_playlists_yt_playlist_id ON playlists(yt_playlist_id);
            """);
    }

    private static void EnsureColumn(SqliteConnection conn, string table, string column, string ddlTypeAndDefault)
    {
        using var checkCmd = conn.CreateCommand();
        checkCmd.CommandText = $"PRAGMA table_info({table});";
        using var reader = checkCmd.ExecuteReader();
        while (reader.Read())
        {
            if (string.Equals(reader.GetString(1), column, StringComparison.OrdinalIgnoreCase))
            {
                return;
            }
        }
        ExecuteNonQuery(conn, $"ALTER TABLE {table} ADD COLUMN {column} {ddlTypeAndDefault};");
    }

    public void RecoverCorruptDatabase()
    {
        lock (_dbLock)
        {
            _connection?.Dispose();
            _connection = null;

            string dir = Path.GetDirectoryName(DatabaseFilePath) ?? SettingsService.DefaultDataDirectory;
            string backupDir = Path.Combine(dir, "Corrupt_Backups", DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString());
            try
            {
                Directory.CreateDirectory(backupDir);
                if (File.Exists(DatabaseFilePath))
                {
                    File.Copy(DatabaseFilePath, Path.Combine(backupDir, Path.GetFileName(DatabaseFilePath)), overwrite: true);
                }
            }
            catch
            {
                // Ignore backup error
            }

            foreach (string ext in new[] { "", "-wal", "-shm" })
            {
                string target = DatabaseFilePath + ext;
                if (File.Exists(target))
                {
                    try { File.Delete(target); } catch { }
                }
            }

            _connection = OpenConnection(DatabaseFilePath);
            ApplyPragmas(_connection);
            ApplySchemaV9(_connection);
        }
    }

    private static void ExecuteNonQuery(SqliteConnection conn, string sql)
    {
        using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.ExecuteNonQuery();
    }

    // MARK: - Tracks

    public Dictionary<string, CachedTrackRecord> FetchAllRecords()
    {
        var map = new Dictionary<string, CachedTrackRecord>(StringComparer.Ordinal);
        lock (_dbLock)
        {
            if (_connection is null) return map;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT id, file_path, title, artist, album, duration, date_added, date_modified, file_size, is_liked, lrc_path, yt_video_id
                FROM tracks;
                """;
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                string filePath = reader.GetString(1);
                var rec = new CachedTrackRecord(
                    Id: reader.GetString(0),
                    FilePath: filePath,
                    Title: reader.GetString(2),
                    Artist: reader.GetString(3),
                    Album: reader.GetString(4),
                    Duration: reader.GetDouble(5),
                    DateAdded: reader.GetDouble(6),
                    DateModified: reader.GetDouble(7),
                    FileSize: reader.GetInt64(8),
                    IsLiked: reader.GetInt32(9) == 1,
                    LrcPath: reader.IsDBNull(10) ? null : reader.GetString(10),
                    YtVideoId: reader.IsDBNull(11) ? null : reader.GetString(11));
                map[filePath] = rec;
            }
        }
        return map;
    }

    public void UpsertTracks(IEnumerable<CachedTrackRecord> records)
    {
        var list = records.ToList();
        if (list.Count == 0) return;

        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                INSERT INTO tracks (id, file_path, title, artist, album, duration, date_added, date_modified, file_size, is_liked, lrc_path, yt_video_id)
                VALUES ($id, $path, $title, $artist, $album, $dur, $added, $mod, $size, $liked, $lrc, $vid)
                ON CONFLICT(file_path) DO UPDATE SET
                    id = excluded.id,
                    title = excluded.title,
                    artist = excluded.artist,
                    album = excluded.album,
                    duration = excluded.duration,
                    date_added = excluded.date_added,
                    date_modified = excluded.date_modified,
                    file_size = excluded.file_size,
                    is_liked = excluded.is_liked,
                    lrc_path = excluded.lrc_path,
                    yt_video_id = COALESCE(excluded.yt_video_id, tracks.yt_video_id);
                """;

            var pId = cmd.Parameters.Add("$id", SqliteType.Text);
            var pPath = cmd.Parameters.Add("$path", SqliteType.Text);
            var pTitle = cmd.Parameters.Add("$title", SqliteType.Text);
            var pArtist = cmd.Parameters.Add("$artist", SqliteType.Text);
            var pAlbum = cmd.Parameters.Add("$album", SqliteType.Text);
            var pDur = cmd.Parameters.Add("$dur", SqliteType.Real);
            var pAdded = cmd.Parameters.Add("$added", SqliteType.Real);
            var pMod = cmd.Parameters.Add("$mod", SqliteType.Real);
            var pSize = cmd.Parameters.Add("$size", SqliteType.Integer);
            var pLiked = cmd.Parameters.Add("$liked", SqliteType.Integer);
            var pLrc = cmd.Parameters.Add("$lrc", SqliteType.Text);
            var pVid = cmd.Parameters.Add("$vid", SqliteType.Text);

            foreach (var rec in list)
            {
                pId.Value = rec.Id;
                pPath.Value = rec.FilePath;
                pTitle.Value = rec.Title;
                pArtist.Value = rec.Artist;
                pAlbum.Value = rec.Album;
                pDur.Value = rec.Duration;
                pAdded.Value = rec.DateAdded;
                pMod.Value = rec.DateModified;
                pSize.Value = rec.FileSize;
                pLiked.Value = rec.IsLiked ? 1 : 0;
                pLrc.Value = (object?)rec.LrcPath ?? DBNull.Value;
                pVid.Value = string.IsNullOrEmpty(rec.YtVideoId) ? DBNull.Value : rec.YtVideoId;
                cmd.ExecuteNonQuery();
            }

            tx.Commit();
        }
    }

    public void DeleteTracks(IEnumerable<string> filePaths)
    {
        var paths = filePaths.ToList();
        if (paths.Count == 0) return;

        var existing = FetchAllRecords();
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();

            using var delTrack = _connection.CreateCommand();
            delTrack.Transaction = tx;
            delTrack.CommandText = "DELETE FROM tracks WHERE file_path = $path;";
            var pTrackPath = delTrack.Parameters.Add("$path", SqliteType.Text);

            using var delItem = _connection.CreateCommand();
            delItem.Transaction = tx;
            delItem.CommandText = "DELETE FROM playlist_items WHERE (ref_type = 'local' AND ref_id = $path) OR (ref_type = 'yt' AND ref_id = $vid);";
            var pItemPath = delItem.Parameters.Add("$path", SqliteType.Text);
            var pItemVid = delItem.Parameters.Add("$vid", SqliteType.Text);

            foreach (var path in paths)
            {
                pItemPath.Value = path;
                string? vid = existing.TryGetValue(path, out var rec) ? rec.YtVideoId : null;
                pItemVid.Value = string.IsNullOrEmpty(vid) ? DBNull.Value : vid;
                delItem.ExecuteNonQuery();

                pTrackPath.Value = path;
                delTrack.ExecuteNonQuery();
            }

            tx.Commit();
        }

        lock (_likedCacheLock)
        {
            foreach (var path in paths) _likedCache.Remove(path);
        }
    }

    public void SetLiked(string filePath, bool isLiked)
    {
        lock (_likedCacheLock) _likedCache[filePath] = isLiked;
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE tracks SET is_liked = $liked WHERE file_path = $key OR id = $key OR (yt_video_id = $key AND yt_video_id != '');";
            cmd.Parameters.AddWithValue("$liked", isLiked ? 1 : 0);
            cmd.Parameters.AddWithValue("$key", filePath);
            cmd.ExecuteNonQuery();
        }
    }

    public bool IsLiked(string filePath)
    {
        lock (_likedCacheLock)
        {
            if (_likedCache.TryGetValue(filePath, out bool cached)) return cached;
        }

        bool liked = false;
        lock (_dbLock)
        {
            if (_connection is not null)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = "SELECT is_liked FROM tracks WHERE file_path = $key OR id = $key OR (yt_video_id = $key AND yt_video_id != '') LIMIT 1;";
                cmd.Parameters.AddWithValue("$key", filePath);
                var scalar = cmd.ExecuteScalar();
                if (scalar is long l) liked = l == 1;
            }
        }

        lock (_likedCacheLock) _likedCache[filePath] = liked;
        return liked;
    }

    // MARK: - Liked Songs

    public void AddLikedSong(LikedSongRecord record)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                DELETE FROM playlist_sync_tombstones WHERE entity_type = 'unlike' AND yt_video_id = $vid;
                INSERT INTO liked_songs (video_id, title, artist, album, artwork_url, duration, date_liked, synced, source_type)
                VALUES ($vid, $title, $artist, $album, $art, $dur, $date, $synced, $src)
                ON CONFLICT(video_id) DO UPDATE SET
                    title = excluded.title,
                    artist = excluded.artist,
                    album = excluded.album,
                    artwork_url = excluded.artwork_url,
                    duration = excluded.duration,
                    source_type = excluded.source_type, synced = excluded.synced;
                """;
            cmd.Parameters.AddWithValue("$vid", record.VideoId);
            cmd.Parameters.AddWithValue("$title", record.Title);
            cmd.Parameters.AddWithValue("$artist", record.Artist);
            cmd.Parameters.AddWithValue("$album", record.Album);
            cmd.Parameters.AddWithValue("$art", record.ArtworkUrl);
            cmd.Parameters.AddWithValue("$dur", record.Duration);
            cmd.Parameters.AddWithValue("$date", record.DateLiked > 0 ? record.DateLiked : DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$synced", record.Synced ? 1 : 0);
            cmd.Parameters.AddWithValue("$src", record.SourceType);
            cmd.ExecuteNonQuery();
            tx.Commit();
        }
    }

    public void RemoveLikedSong(string videoId, bool queueUnlike = false)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            using var tx = _connection.BeginTransaction();
            cmd.Transaction = tx;
            if (queueUnlike)
            {
                cmd.CommandText = """
                    DELETE FROM playlist_sync_tombstones WHERE entity_type = 'unlike' AND yt_video_id = $vid;
                    INSERT INTO playlist_sync_tombstones (id, entity_type, yt_playlist_id, yt_video_id, created_at)
                    VALUES ($id, 'unlike', 'FEmusic_liked_songs', $vid, $now);
                    DELETE FROM liked_songs WHERE video_id = $vid;
                    """;
                cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
                cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            }
            else cmd.CommandText = "DELETE FROM liked_songs WHERE video_id = $vid;";
            cmd.Parameters.AddWithValue("$vid", videoId);
            cmd.ExecuteNonQuery();
            tx.Commit();
        }
    }

    public bool IsLikedSong(string videoId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return false;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT video_id FROM liked_songs WHERE video_id = $vid LIMIT 1;";
            cmd.Parameters.AddWithValue("$vid", videoId);
            return cmd.ExecuteScalar() is not null;
        }
    }

    public void SetLikedSongSynced(string videoId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE liked_songs SET synced = 1 WHERE video_id = $vid;";
            cmd.Parameters.AddWithValue("$vid", videoId);
            cmd.ExecuteNonQuery();
        }
    }

    public List<LikedSongRecord> FetchLikedSongs() => QueryLikedSongs("SELECT video_id, title, artist, album, artwork_url, duration, date_liked, synced, source_type FROM liked_songs ORDER BY date_liked DESC;");
    public List<LikedSongRecord> FetchUnsyncedLikedSongs() => QueryLikedSongs("SELECT video_id, title, artist, album, artwork_url, duration, date_liked, synced, source_type FROM liked_songs WHERE synced = 0 ORDER BY date_liked DESC;");

    private List<LikedSongRecord> QueryLikedSongs(string sql)
    {
        var results = new List<LikedSongRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = sql;
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new LikedSongRecord(
                    VideoId: reader.GetString(0),
                    Title: reader.GetString(1),
                    Artist: reader.GetString(2),
                    Album: reader.GetString(3),
                    ArtworkUrl: reader.GetString(4),
                    Duration: reader.GetDouble(5),
                    DateLiked: reader.GetDouble(6),
                    Synced: reader.GetInt32(7) == 1,
                    SourceType: reader.GetString(8)));
            }
        }
        return results;
    }

    public int CountLikedSongs()
    {
        lock (_dbLock)
        {
            if (_connection is null) return 0;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT COUNT(*) FROM liked_songs;";
            return Convert.ToInt32(cmd.ExecuteScalar());
        }
    }

    public void SetYTVideoId(string? videoId, string filePath)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE tracks SET yt_video_id = $vid WHERE file_path = $path;";
            cmd.Parameters.AddWithValue("$vid", string.IsNullOrEmpty(videoId) ? DBNull.Value : videoId);
            cmd.Parameters.AddWithValue("$path", filePath);
            cmd.ExecuteNonQuery();
        }
    }

    public List<string> FilePathsByVideoId(string videoId)
    {
        var results = new List<string>();
        if (string.IsNullOrEmpty(videoId)) return results;
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT file_path FROM tracks WHERE yt_video_id = $vid;";
            cmd.Parameters.AddWithValue("$vid", videoId);
            using var reader = cmd.ExecuteReader();
            while (reader.Read()) results.Add(reader.GetString(0));
        }
        return results;
    }

    // MARK: - Playlists

    public List<PlaylistRecord> FetchPlaylists()
    {
        var results = new List<PlaylistRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT p.id, p.name, p.created_at, p.updated_at, COUNT(pi.id) AS item_count,
                       p.yt_playlist_id, p.synced, p.dirty,
                       COALESCE(p.description_text, ''), COALESCE(p.artwork_path, ''),
                       COALESCE(p.privacy_status, 'private'), COALESCE(p.sort_mode, 'custom'),
                       p.folder_id
                FROM playlists p
                LEFT JOIN playlist_items pi ON pi.playlist_id = p.id
                GROUP BY p.id
                ORDER BY p.updated_at DESC, p.created_at DESC;
                """;
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                string? folderIdRaw = reader.IsDBNull(12) ? null : reader.GetString(12);
                results.Add(new PlaylistRecord(
                    Id: reader.GetString(0),
                    Name: reader.GetString(1),
                    CreatedAt: reader.GetDouble(2),
                    UpdatedAt: reader.GetDouble(3),
                    ItemCount: reader.GetInt32(4),
                    YtPlaylistId: reader.IsDBNull(5) ? null : reader.GetString(5),
                    Synced: reader.GetInt32(6) == 1,
                    Dirty: reader.GetInt32(7) == 1,
                    DescriptionText: reader.GetString(8),
                    ArtworkPath: reader.GetString(9),
                    PrivacyStatus: reader.GetString(10),
                    SortMode: reader.GetString(11),
                    FolderId: string.IsNullOrEmpty(folderIdRaw) ? null : folderIdRaw));
            }
        }
        return results;
    }

    public string? CreatePlaylist(string name)
    {
        string id = Guid.NewGuid().ToString();
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is null) return null;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "INSERT INTO playlists (id, name, created_at, updated_at) VALUES ($id, $name, $created, $updated);";
            cmd.Parameters.AddWithValue("$id", id);
            cmd.Parameters.AddWithValue("$name", name);
            cmd.Parameters.AddWithValue("$created", now);
            cmd.Parameters.AddWithValue("$updated", now);
            return cmd.ExecuteNonQuery() > 0 ? id : null;
        }
    }

    public void RenamePlaylist(string id, string name)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET name = $name, updated_at = $updated WHERE id = $id;";
            cmd.Parameters.AddWithValue("$name", name);
            cmd.Parameters.AddWithValue("$updated", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void UpdatePlaylistMetadata(string id, string name, string descriptionText, string artworkPath, string privacyStatus)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                UPDATE playlists
                SET name = $name, description_text = $desc, artwork_path = $art, privacy_status = $priv, updated_at = $updated
                WHERE id = $id;
                """;
            cmd.Parameters.AddWithValue("$name", name);
            cmd.Parameters.AddWithValue("$desc", descriptionText);
            cmd.Parameters.AddWithValue("$art", artworkPath);
            cmd.Parameters.AddWithValue("$priv", privacyStatus);
            cmd.Parameters.AddWithValue("$updated", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void SetPlaylistSortMode(string id, string sortMode)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET sort_mode = $mode WHERE id = $id;";
            cmd.Parameters.AddWithValue("$mode", sortMode);
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void SetPlaylistFolder(string id, string? folderId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET folder_id = $fid, updated_at = $updated WHERE id = $id;";
            cmd.Parameters.AddWithValue("$fid", string.IsNullOrEmpty(folderId) ? DBNull.Value : folderId);
            cmd.Parameters.AddWithValue("$updated", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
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
    }

    public void TouchPlaylist(string id, double? updatedAt = null)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET updated_at = $updated WHERE id = $id;";
            cmd.Parameters.AddWithValue("$updated", updatedAt ?? DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    // MARK: - Folders

    public List<PlaylistFolderRecord> FetchPlaylistFolders()
    {
        var results = new List<PlaylistFolderRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT id, name, sort_order, created_at, updated_at FROM playlist_folders ORDER BY sort_order ASC, name COLLATE NOCASE ASC;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new PlaylistFolderRecord(
                    Id: reader.GetString(0),
                    Name: reader.GetString(1),
                    SortOrder: reader.GetInt32(2),
                    CreatedAt: reader.GetDouble(3),
                    UpdatedAt: reader.GetDouble(4)));
            }
        }
        return results;
    }

    public string? CreatePlaylistFolder(string name)
    {
        string id = Guid.NewGuid().ToString();
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            if (_connection is null) return null;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "INSERT INTO playlist_folders (id, name, sort_order, created_at, updated_at) VALUES ($id, $name, 0, $created, $updated);";
            cmd.Parameters.AddWithValue("$id", id);
            cmd.Parameters.AddWithValue("$name", name);
            cmd.Parameters.AddWithValue("$created", now);
            cmd.Parameters.AddWithValue("$updated", now);
            return cmd.ExecuteNonQuery() > 0 ? id : null;
        }
    }

    public void RenamePlaylistFolder(string id, string name)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlist_folders SET name = $name, updated_at = $updated WHERE id = $id;";
            cmd.Parameters.AddWithValue("$name", name);
            cmd.Parameters.AddWithValue("$updated", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void DeletePlaylistFolder(string id)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd1 = _connection.CreateCommand();
            cmd1.Transaction = tx;
            cmd1.CommandText = "UPDATE playlists SET folder_id = NULL WHERE folder_id = $id;";
            cmd1.Parameters.AddWithValue("$id", id);
            cmd1.ExecuteNonQuery();

            using var cmd2 = _connection.CreateCommand();
            cmd2.Transaction = tx;
            cmd2.CommandText = "DELETE FROM playlist_folders WHERE id = $id;";
            cmd2.Parameters.AddWithValue("$id", id);
            cmd2.ExecuteNonQuery();
            tx.Commit();
        }
    }

    // MARK: - Playlist Items

    public List<PlaylistItemRecord> FetchPlaylistItems(string playlistId)
    {
        var results = new List<PlaylistItemRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT id, playlist_id, sort_order, ref_type, ref_id, yt_video_id, yt_set_video_id, title, artist, artwork_url, duration, is_liked, date_added
                FROM playlist_items
                WHERE playlist_id = $pid
                ORDER BY sort_order ASC, rowid ASC;
                """;
            cmd.Parameters.AddWithValue("$pid", playlistId);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                string? vid = reader.IsDBNull(5) ? null : reader.GetString(5);
                string? setVid = reader.IsDBNull(6) ? null : reader.GetString(6);
                results.Add(new PlaylistItemRecord(
                    Id: reader.GetString(0),
                    PlaylistId: reader.GetString(1),
                    SortOrder: reader.GetInt32(2),
                    RefType: reader.GetString(3),
                    RefId: reader.GetString(4),
                    YtVideoId: string.IsNullOrEmpty(vid) ? null : vid,
                    YtSetVideoId: string.IsNullOrEmpty(setVid) ? null : setVid,
                    Title: reader.GetString(7),
                    Artist: reader.GetString(8),
                    ArtworkUrl: reader.GetString(9),
                    Duration: reader.GetString(10),
                    IsLiked: reader.GetInt32(11) == 1,
                    DateAdded: reader.GetDouble(12)));
            }
        }
        return results;
    }

    public void ReplacePlaylistItems(string playlistId, IReadOnlyList<PlaylistItemRecord> items)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();

            using var delCmd = _connection.CreateCommand();
            delCmd.Transaction = tx;
            delCmd.CommandText = "DELETE FROM playlist_items WHERE playlist_id = $pid;";
            delCmd.Parameters.AddWithValue("$pid", playlistId);
            delCmd.ExecuteNonQuery();

            using var insCmd = _connection.CreateCommand();
            insCmd.Transaction = tx;
            insCmd.CommandText = """
                INSERT INTO playlist_items (id, playlist_id, sort_order, ref_type, ref_id, yt_video_id, yt_set_video_id, title, artist, artwork_url, duration, is_liked, date_added)
                VALUES ($id, $pid, $ord, $rtype, $rid, $vid, $svid, $title, $artist, $art, $dur, $liked, $added);
                """;

            var pId = insCmd.Parameters.Add("$id", SqliteType.Text);
            var pPid = insCmd.Parameters.Add("$pid", SqliteType.Text);
            var pOrd = insCmd.Parameters.Add("$ord", SqliteType.Integer);
            var pRtype = insCmd.Parameters.Add("$rtype", SqliteType.Text);
            var pRid = insCmd.Parameters.Add("$rid", SqliteType.Text);
            var pVid = insCmd.Parameters.Add("$vid", SqliteType.Text);
            var pSvid = insCmd.Parameters.Add("$svid", SqliteType.Text);
            var pTitle = insCmd.Parameters.Add("$title", SqliteType.Text);
            var pArtist = insCmd.Parameters.Add("$artist", SqliteType.Text);
            var pArt = insCmd.Parameters.Add("$art", SqliteType.Text);
            var pDur = insCmd.Parameters.Add("$dur", SqliteType.Text);
            var pLiked = insCmd.Parameters.Add("$liked", SqliteType.Integer);
            var pAdded = insCmd.Parameters.Add("$added", SqliteType.Real);

            foreach (var item in items)
            {
                pId.Value = item.Id;
                pPid.Value = item.PlaylistId;
                pOrd.Value = item.SortOrder;
                pRtype.Value = item.RefType;
                pRid.Value = item.RefId;
                pVid.Value = string.IsNullOrEmpty(item.YtVideoId) ? DBNull.Value : item.YtVideoId;
                pSvid.Value = string.IsNullOrEmpty(item.YtSetVideoId) ? DBNull.Value : item.YtSetVideoId;
                pTitle.Value = item.Title;
                pArtist.Value = item.Artist;
                pArt.Value = item.ArtworkUrl;
                pDur.Value = item.Duration;
                pLiked.Value = item.IsLiked ? 1 : 0;
                pAdded.Value = item.DateAdded;
                insCmd.ExecuteNonQuery();
            }

            tx.Commit();
        }
        TouchPlaylist(playlistId);
    }

    public void AppendPlaylistItem(PlaylistItemRecord item, bool fromAccount = false)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = """
                INSERT INTO playlist_items (id, playlist_id, sort_order, ref_type, ref_id, yt_video_id, yt_set_video_id, title, artist, artwork_url, duration, is_liked, date_added)
                VALUES ($id, $pid, (SELECT COALESCE(MAX(sort_order) + 1, 0) FROM playlist_items WHERE playlist_id = $pid), $rtype, $rid, $vid, $svid, $title, $artist, $art, $dur, $liked, $added);
                UPDATE playlists SET updated_at = $now, dirty = CASE WHEN $remote = 1 THEN dirty ELSE 1 END WHERE id = $pid;
                """;
            cmd.Parameters.AddWithValue("$id", item.Id);
            cmd.Parameters.AddWithValue("$pid", item.PlaylistId);
            cmd.Parameters.AddWithValue("$remote", fromAccount ? 1 : 0);
            cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
            cmd.Parameters.AddWithValue("$rtype", item.RefType);
            cmd.Parameters.AddWithValue("$rid", item.RefId);
            cmd.Parameters.AddWithValue("$vid", string.IsNullOrEmpty(item.YtVideoId) ? DBNull.Value : item.YtVideoId);
            cmd.Parameters.AddWithValue("$svid", string.IsNullOrEmpty(item.YtSetVideoId) ? DBNull.Value : item.YtSetVideoId);
            cmd.Parameters.AddWithValue("$title", item.Title);
            cmd.Parameters.AddWithValue("$artist", item.Artist);
            cmd.Parameters.AddWithValue("$art", item.ArtworkUrl);
            cmd.Parameters.AddWithValue("$dur", item.Duration);
            cmd.Parameters.AddWithValue("$liked", item.IsLiked ? 1 : 0);
            cmd.Parameters.AddWithValue("$added", item.DateAdded);
            cmd.ExecuteNonQuery();
            tx.Commit();
        }
    }

    public void SetPlaylistItemSetVideoId(string itemId, string? setVideoId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlist_items SET yt_set_video_id = $svid WHERE id = $id;";
            cmd.Parameters.AddWithValue("$svid", string.IsNullOrEmpty(setVideoId) ? DBNull.Value : setVideoId);
            cmd.Parameters.AddWithValue("$id", itemId);
            cmd.ExecuteNonQuery();
        }
    }

    public void RemovePlaylistItem(string itemId, string playlistId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            // Only a linked playlist can have a remote deletion. Preserve the occurrence ID for duplicates.
            cmd.CommandText = """
                INSERT INTO playlist_sync_tombstones (id, entity_type, yt_playlist_id, yt_video_id, yt_set_video_id, created_at)
                SELECT $tomb, 'item', p.yt_playlist_id, i.yt_video_id, i.yt_set_video_id, $now
                FROM playlist_items i JOIN playlists p ON p.id = i.playlist_id
                WHERE i.id = $id AND i.playlist_id = $pid AND p.yt_playlist_id <> '' AND i.yt_video_id <> '';
                UPDATE playlists SET dirty = 1, updated_at = $now
                WHERE id = $pid AND EXISTS (SELECT 1 FROM playlist_items WHERE id = $id AND playlist_id = $pid);
                DELETE FROM playlist_items WHERE id = $id AND playlist_id = $pid;
                """;
            cmd.Parameters.AddWithValue("$id", itemId);
            cmd.Parameters.AddWithValue("$pid", playlistId);
            cmd.Parameters.AddWithValue("$tomb", Guid.NewGuid().ToString());
            cmd.Parameters.AddWithValue("$now", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
            cmd.ExecuteNonQuery();
            tx.Commit();
        }
    }

    public void ReorderPlaylistItems(string playlistId, IReadOnlyList<string> orderedItemIds)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();
            using var cmd = _connection.CreateCommand();
            cmd.Transaction = tx;
            cmd.CommandText = "UPDATE playlist_items SET sort_order = $ord WHERE id = $id AND playlist_id = $pid;";
            var pOrd = cmd.Parameters.Add("$ord", SqliteType.Integer);
            var pId = cmd.Parameters.Add("$id", SqliteType.Text);
            cmd.Parameters.AddWithValue("$pid", playlistId);

            for (int i = 0; i < orderedItemIds.Count; i++)
            {
                pOrd.Value = i;
                pId.Value = orderedItemIds[i];
                cmd.ExecuteNonQuery();
            }
            tx.Commit();
        }
        TouchPlaylist(playlistId);
    }

    // MARK: - Sync Tombstones & YTM Sync Support

    public void RecordSyncTombstone(string entityType, string ytPlaylistId, string? ytVideoId = null, string? ytSetVideoId = null)
    {
        if (string.IsNullOrEmpty(ytPlaylistId)) return;
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                INSERT INTO playlist_sync_tombstones (id, entity_type, yt_playlist_id, yt_video_id, yt_set_video_id, created_at)
                VALUES ($id, $type, $pid, $vid, $svid, $created);
                """;
            cmd.Parameters.AddWithValue("$id", Guid.NewGuid().ToString());
            cmd.Parameters.AddWithValue("$type", entityType);
            cmd.Parameters.AddWithValue("$pid", ytPlaylistId);
            cmd.Parameters.AddWithValue("$vid", string.IsNullOrEmpty(ytVideoId) ? DBNull.Value : ytVideoId);
            cmd.Parameters.AddWithValue("$svid", string.IsNullOrEmpty(ytSetVideoId) ? DBNull.Value : ytSetVideoId);
            cmd.Parameters.AddWithValue("$created", DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            cmd.ExecuteNonQuery();
        }
    }

    public List<PlaylistSyncTombstone> FetchSyncTombstones()
    {
        var results = new List<PlaylistSyncTombstone>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT id, entity_type, yt_playlist_id, yt_video_id, yt_set_video_id, created_at FROM playlist_sync_tombstones ORDER BY created_at ASC;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new PlaylistSyncTombstone(
                    Id: reader.GetString(0),
                    EntityType: reader.GetString(1),
                    YtPlaylistId: reader.GetString(2),
                    YtVideoId: reader.IsDBNull(3) ? null : reader.GetString(3),
                    YtSetVideoId: reader.IsDBNull(4) ? null : reader.GetString(4),
                    CreatedAt: reader.GetDouble(5)));
            }
        }
        return results;
    }

    public void DeleteSyncTombstone(string id)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "DELETE FROM playlist_sync_tombstones WHERE id = $id;";
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public string? UpsertPlaylistFromYTM(string ytPlaylistId, string name)
    {
        lock (_dbLock)
        {
            if (_connection is null) return null;
            double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            using var lookup = _connection.CreateCommand();
            lookup.CommandText = "SELECT id, dirty FROM playlists WHERE yt_playlist_id = $ypid LIMIT 1;";
            lookup.Parameters.AddWithValue("$ypid", ytPlaylistId);
            using (var reader = lookup.ExecuteReader())
            {
                if (reader.Read())
                {
                    string existingId = reader.GetString(0);
                    bool dirty = reader.GetInt32(1) == 1;
                    reader.Close();
                    if (!dirty)
                    {
                        using var upd = _connection.CreateCommand();
                        upd.CommandText = "UPDATE playlists SET name = $name, synced = 1, updated_at = $updated WHERE id = $id;";
                        upd.Parameters.AddWithValue("$name", name);
                        upd.Parameters.AddWithValue("$updated", now);
                        upd.Parameters.AddWithValue("$id", existingId);
                        upd.ExecuteNonQuery();
                    }
                    return existingId;
                }
            }

            string id = Guid.NewGuid().ToString();
            using var ins = _connection.CreateCommand();
            ins.CommandText = "INSERT INTO playlists (id, name, created_at, updated_at, yt_playlist_id, synced, dirty) VALUES ($id, $name, $created, $updated, $ypid, 1, 0);";
            ins.Parameters.AddWithValue("$id", id);
            ins.Parameters.AddWithValue("$name", name);
            ins.Parameters.AddWithValue("$created", now);
            ins.Parameters.AddWithValue("$updated", now);
            ins.Parameters.AddWithValue("$ypid", ytPlaylistId);
            return ins.ExecuteNonQuery() > 0 ? id : null;
        }
    }

    public void SetPlaylistSynced(string id, double? expectedUpdate = null)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET synced = 1, dirty = CASE WHEN $expected IS NULL OR updated_at = $expected THEN 0 ELSE dirty END WHERE id = $id;";
            cmd.Parameters.AddWithValue("$expected", (object?)expectedUpdate ?? DBNull.Value);
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void SetPlaylistYtmId(string id, string ytPlaylistId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET yt_playlist_id = $ypid WHERE id = $id;";
            cmd.Parameters.AddWithValue("$ypid", ytPlaylistId);
            cmd.Parameters.AddWithValue("$id", id);
            cmd.ExecuteNonQuery();
        }
    }

    public void MarkPlaylistDirty(string playlistId)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "UPDATE playlists SET dirty = 1 WHERE id = $id;";
            cmd.Parameters.AddWithValue("$id", playlistId);
            cmd.ExecuteNonQuery();
        }
    }

    public List<PlaylistRecord> FetchUnsyncedPlaylists() => FetchPlaylists().Where(p => !p.Synced).ToList();
    public List<PlaylistRecord> FetchSyncedPlaylists() => FetchPlaylists().Where(p => p.YtPlaylistId is not null).ToList();
    public List<PlaylistRecord> FetchDirtySyncedPlaylists() => FetchPlaylists().Where(p => p.YtPlaylistId is not null && p.Dirty).ToList();

    // MARK: - Listening History

    public void RecordHistoryItem(HistoryRecord item)
    {
        lock (_dbLock)
        {
            if (_connection is null) return;
            using var tx = _connection.BeginTransaction();

            if (!string.IsNullOrEmpty(item.YtVideoId))
            {
                using var delVid = _connection.CreateCommand();
                delVid.Transaction = tx;
                delVid.CommandText = "DELETE FROM listening_history WHERE yt_video_id = $vid;";
                delVid.Parameters.AddWithValue("$vid", item.YtVideoId);
                delVid.ExecuteNonQuery();
            }

            if (!string.IsNullOrEmpty(item.FilePath))
            {
                using var delPath = _connection.CreateCommand();
                delPath.Transaction = tx;
                delPath.CommandText = "DELETE FROM listening_history WHERE file_path = $path;";
                delPath.Parameters.AddWithValue("$path", item.FilePath);
                delPath.ExecuteNonQuery();
            }

            using var delMeta = _connection.CreateCommand();
            delMeta.Transaction = tx;
            delMeta.CommandText = "DELETE FROM listening_history WHERE LOWER(TRIM(title)) = LOWER(TRIM($title)) AND LOWER(TRIM(artist)) = LOWER(TRIM($artist));";
            delMeta.Parameters.AddWithValue("$title", item.Title);
            delMeta.Parameters.AddWithValue("$artist", item.Artist);
            delMeta.ExecuteNonQuery();

            using var ins = _connection.CreateCommand();
            ins.Transaction = tx;
            ins.CommandText = """
                INSERT INTO listening_history (id, title, artist, album, artwork_url, yt_video_id, file_path, played_at, duration, source_type)
                VALUES ($id, $title, $artist, $album, $art, $vid, $path, $played, $dur, $src);
                """;
            ins.Parameters.AddWithValue("$id", item.Id);
            ins.Parameters.AddWithValue("$title", item.Title);
            ins.Parameters.AddWithValue("$artist", item.Artist);
            ins.Parameters.AddWithValue("$album", item.Album);
            ins.Parameters.AddWithValue("$art", item.ArtworkUrl);
            ins.Parameters.AddWithValue("$vid", string.IsNullOrEmpty(item.YtVideoId) ? DBNull.Value : item.YtVideoId);
            ins.Parameters.AddWithValue("$path", string.IsNullOrEmpty(item.FilePath) ? DBNull.Value : item.FilePath);
            ins.Parameters.AddWithValue("$played", item.PlayedAt);
            ins.Parameters.AddWithValue("$dur", item.Duration);
            ins.Parameters.AddWithValue("$src", item.SourceType);
            ins.ExecuteNonQuery();

            tx.Commit();
        }
    }

    public List<HistoryRecord> FetchHistory(int limit = 200, int offset = 0)
    {
        var results = new List<HistoryRecord>();
        lock (_dbLock)
        {
            if (_connection is null) return results;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT id, title, artist, album, artwork_url, yt_video_id, file_path, played_at, duration, source_type
                FROM listening_history
                WHERE id IN (
                    SELECT id FROM (
                        SELECT id, MAX(played_at) as max_played
                        FROM listening_history
                        GROUP BY CASE
                            WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id
                            WHEN file_path IS NOT NULL AND file_path != '' THEN file_path
                            ELSE LOWER(TRIM(title)) || '|||' || LOWER(TRIM(artist))
                        END
                    )
                )
                ORDER BY played_at DESC
                LIMIT $limit OFFSET $offset;
                """;
            cmd.Parameters.AddWithValue("$limit", limit);
            cmd.Parameters.AddWithValue("$offset", offset);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(new HistoryRecord(
                    Id: reader.GetString(0),
                    Title: reader.GetString(1),
                    Artist: reader.GetString(2),
                    Album: reader.GetString(3),
                    ArtworkUrl: reader.GetString(4),
                    YtVideoId: reader.IsDBNull(5) ? null : reader.GetString(5),
                    FilePath: reader.IsDBNull(6) ? null : reader.GetString(6),
                    PlayedAt: reader.GetDouble(7),
                    Duration: reader.GetDouble(8),
                    SourceType: reader.GetString(9)));
            }
        }
        return results;
    }

    public int FetchHistoryCount()
    {
        lock (_dbLock)
        {
            if (_connection is null) return 0;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT COUNT(DISTINCT CASE
                    WHEN yt_video_id IS NOT NULL AND yt_video_id != '' THEN yt_video_id
                    WHEN file_path IS NOT NULL AND file_path != '' THEN file_path
                    ELSE LOWER(TRIM(title)) || '|||' || LOWER(TRIM(artist))
                END) FROM listening_history;
                """;
            return Convert.ToInt32(cmd.ExecuteScalar());
        }
    }

    public bool DeleteHistoryItem(string id)
    {
        lock (_dbLock)
        {
            if (_connection is null) return false;
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "DELETE FROM listening_history WHERE id = $id;";
            cmd.Parameters.AddWithValue("$id", id);
            return cmd.ExecuteNonQuery() > 0;
        }
    }

    public bool ClearHistory()
    {
        lock (_dbLock)
        {
            if (_connection is null) return false;
            ExecuteNonQuery(_connection, "DELETE FROM listening_history;");
            return true;
        }
    }

    // MARK: - Smart Trimmer Track Cuts

    public bool UpsertTrackCut(TrimCutRecord cut)
    {
        lock (_dbLock)
        {
            return _connection is not null && TrimCutSqliteStore.Upsert(_connection, "track_cuts", cut);
        }
    }

    public TrimCutRecord? FetchTrackCut(string mediaKey)
    {
        lock (_dbLock)
        {
            return _connection is null ? null : TrimCutSqliteStore.Fetch(_connection, "track_cuts", mediaKey);
        }
    }

    public List<TrimCutRecord> FetchAllTrackCuts()
    {
        lock (_dbLock)
        {
            return _connection is null ? [] : TrimCutSqliteStore.FetchAll(_connection, "track_cuts");
        }
    }

    public bool DeleteTrackCut(string mediaKey)
    {
        lock (_dbLock)
        {
            return _connection is not null && TrimCutSqliteStore.Delete(_connection, "track_cuts", mediaKey);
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
