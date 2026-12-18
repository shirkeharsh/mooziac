using Microsoft.Data.Sqlite;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Settings;
using Xunit;

namespace Mooziac.Tests;

public class DatabaseAndSettingsTests : IDisposable
{
    private readonly string _tempDir;

    public DatabaseAndSettingsTests()
    {
        _tempDir = Path.Combine(Path.GetTempPath(), "mooziac_db_test_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(_tempDir);
    }

    public void Dispose()
    {
        if (Directory.Exists(_tempDir)) Directory.Delete(_tempDir, recursive: true);
    }

    [Fact]
    public void LocalDatabase_CreatesExactV9SchemaAndCrudWorks()
    {
        string dbPath = Path.Combine(_tempDir, "library.sqlite3");
        using (var db = new LocalDatabaseManager(dbPath))
        {
            string? plId = db.CreatePlaylist("Test Mix");
            Assert.NotNull(plId);

            db.AppendPlaylistItem(new PlaylistItemRecord(
                "item-1", plId!, 0, "yt", "dQw4w9WgXcQ", "dQw4w9WgXcQ", null,
                "Never Gonna Give You Up", "Rick Astley", "", "3:33", true, 100));

            var playlists = db.FetchPlaylists();
            Assert.Single(playlists);
            Assert.Equal(1, playlists[0].ItemCount);

            var cut = new TrimCutRecord("VID_dQw4w9WgXcQ", SmartTrimMediaKind.OnlineMusic, "Test", 10.0, 40.0,
                cropRect: NormalizedCropRect.CenteredVertical9x16());
            Assert.True(db.UpsertTrackCut(cut));
            var fetchedCut = db.FetchTrackCut("VID_dQw4w9WgXcQ");
            Assert.NotNull(fetchedCut);
            Assert.Equal(30.0, fetchedCut!.Duration, 3);

            db.RecordHistoryItem(new HistoryRecord("h1", "Song 1", "Artist 1", YtVideoId: "abcdefghijk", PlayedAt: 200));
            Assert.Equal(1, db.FetchHistoryCount());
        }

        using var verifyConn = new SqliteConnection($"Data Source={dbPath};Pooling=False;");
        verifyConn.Open();
        using var verCmd = verifyConn.CreateCommand();
        verCmd.CommandText = "PRAGMA user_version;";
        Assert.Equal(9L, Convert.ToInt64(verCmd.ExecuteScalar()));

        using var tblCmd = verifyConn.CreateCommand();
        tblCmd.CommandText = "SELECT name FROM sqlite_master WHERE type='table';";
        var tables = new HashSet<string>();
        using var reader = tblCmd.ExecuteReader();
        while (reader.Read()) tables.Add(reader.GetString(0));

        foreach (string expected in new[]
        {
            "tracks", "playlists", "playlist_items", "listening_history",
            "liked_songs", "playlist_folders", "playlist_sync_tombstones", "track_cuts"
        })
        {
            Assert.Contains(expected, tables);
        }
    }

    [Fact]
    public void YouTubeDatabase_SeedsFavoritesAndSupportsHistoryAndLikes()
    {
        string dbPath = Path.Combine(_tempDir, "mooziactube.sqlite3");
        using var db = new YouTubeDatabaseManager(dbPath);

        var playlists = db.FetchPlaylists();
        Assert.Single(playlists);
        Assert.Equal("Favorites", playlists[0].Name);

        Assert.True(db.ToggleLike("dQw4w9WgXcQ", "Test Video", "Test Channel", 212));
        Assert.True(db.IsVideoLiked("dQw4w9WgXcQ"));

        db.RecordHistory("dQw4w9WgXcQ", "Test Video", "Test Channel", 212, 45);
        var hist = db.FetchHistory();
        Assert.Single(hist);
        Assert.Equal(45, hist[0].LastPosition);
    }

    [Fact]
    public void SettingsService_PersistsAndReloadsJsonKeys()
    {
        string settingsPath = Path.Combine(_tempDir, "settings.json");
        var s1 = new SettingsService(settingsPath);
        s1.SetPlayerDesign(PlayerDesign.LiquidFluid);
        s1.SetProgressStyle(ProgressStyle.CyberDots);
        s1.Update(d =>
        {
            d.IsPlayerPinnedOnTop = true;
            d.StreamerModeEnabled = true;
            d.YouTube.PreferredQuality = "hd2160";
        });

        var s2 = new SettingsService(settingsPath);
        Assert.Equal(PlayerDesign.LiquidFluid, s2.GetPlayerDesign());
        Assert.Equal(ProgressStyle.CyberDots, s2.GetProgressStyle());
        Assert.True(s2.Read(d => d.IsPlayerPinnedOnTop));
        Assert.True(s2.Read(d => d.StreamerModeEnabled));
        Assert.Equal("hd2160", s2.Read(d => d.YouTube.PreferredQuality));
        Assert.False(s2.Read(d => d.UseWaveformProgress));
    }

    [Fact]
    public void PlaylistAndHistoryManagers_ImportAndQueryCorrectly()
    {
        string dbPath = Path.Combine(_tempDir, "lib2.sqlite3");
        string settingsPath = Path.Combine(_tempDir, "settings2.json");
        using var db = new LocalDatabaseManager(dbPath);
        var settings = new SettingsService(settingsPath);
        var library = new LocalLibraryManager(db, settings, scanOnInit: false);
        var history = new HistoryManager(db);
        var playlists = new PlaylistManager(db, library, history, settings);

        var doc = new PlaylistFileCodec.Document("Imported Mix",
        [
            new PlaylistFileCodec.Track("https://music.youtube.com/watch?v=dQw4w9WgXcQ", "Track 1", "Artist 1", "dQw4w9WgXcQ")
        ]);

        string? pid = playlists.ImportPlaylistFile(doc);
        Assert.NotNull(pid);
        var items = playlists.FetchPlaylistItems(pid!);
        Assert.Single(items);
        Assert.Equal("dQw4w9WgXcQ", items[0].YtVideoId);

        history.TrackDidStartOnline("Track 1", "Artist 1", "Album 1", "", "dQw4w9WgXcQ", 200);
        Assert.Single(history.FetchHistory());
    }

    [Fact]
    public void LocalDatabase_MigratesLegacyPlaylistsWithoutDescriptionColumn()
    {
        string dbPath = Path.Combine(_tempDir, "legacy.sqlite3");
        using (var legacyConn = new SqliteConnection($"Data Source={dbPath};Pooling=False;"))
        {
            legacyConn.Open();
            using var cmd = legacyConn.CreateCommand();
            cmd.CommandText = """
                CREATE TABLE playlists (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                INSERT INTO playlists (id, name, created_at, updated_at) VALUES ('p1', 'Old List', 10, 20);
                """;
            cmd.ExecuteNonQuery();
        }

        using var db = new LocalDatabaseManager(dbPath);
        var playlists = db.FetchPlaylists();
        Assert.Single(playlists);
        Assert.Equal("Old List", playlists[0].Name);
        Assert.Equal("", playlists[0].DescriptionText);
    }
}
