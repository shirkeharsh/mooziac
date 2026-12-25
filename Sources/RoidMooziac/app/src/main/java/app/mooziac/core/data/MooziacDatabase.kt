package app.mooziac.core.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import androidx.core.database.sqlite.transaction
import app.mooziac.innertube.models.Artist
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

data class MooziacTrack(
    val id: String,               // YouTube videoId OR local URI string
    val title: String,
    val artist: String,
    val album: String = "",
    val artworkUrl: String = "",
    val durationSec: Int = 0,
    val isLocal: Boolean = false,
    val localUri: String? = null,
    val isLiked: Boolean = false,
    // Optional YouTube Music metadata for inline playback, independent of the YouTube tab.
    val musicVideoType: String? = null,
    val primaryArtist: Artist? = null,
    val queueAudioOnly: Boolean = false,
    // Local library folder path & optional CUE virtual-track range.
    val folderPath: String = "",
    val cueStartMs: Long = 0L,
    val cueEndMs: Long = -1L,
)

data class MooziacPlaylist(
    val id: Long,
    val name: String,
    val createdAt: Long,
    val trackCount: Int = 0,
    val coverUrl: String = "",
    val sourceUrl: String = "",
)

class MooziacDatabase(context: Context) :
    SQLiteOpenHelper(context, "mooziac.db", null, 4) {

    private val changes = MutableStateFlow(0L)
    val libraryRevision = changes.asStateFlow()
    private fun changed() = changes.update { it + 1 }

    @Volatile
    private var pendingLegacyVideoMigration = false

    private fun createAccountTables(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE IF NOT EXISTS account_items (
            session TEXT NOT NULL, bucket TEXT NOT NULL, ordinal INTEGER NOT NULL,
            media_id TEXT NOT NULL, title TEXT NOT NULL, artist TEXT NOT NULL,
            album TEXT NOT NULL, artwork TEXT NOT NULL, duration INTEGER NOT NULL,
            PRIMARY KEY(session, bucket, ordinal))""")
        db.execSQL("""CREATE TABLE IF NOT EXISTS account_refresh (
            session TEXT NOT NULL, bucket TEXT NOT NULL, updated INTEGER NOT NULL,
            PRIMARY KEY(session, bucket))""")
    }

    override fun onCreate(db: SQLiteDatabase) {
        createAccountTables(db)
        db.execSQL(
            """
            CREATE TABLE tracks (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL DEFAULT '',
                artwork_url TEXT NOT NULL DEFAULT '',
                duration_sec INTEGER NOT NULL DEFAULT 0,
                is_local INTEGER NOT NULL DEFAULT 0,
                local_uri TEXT,
                is_liked INTEGER NOT NULL DEFAULT 0,
                is_video INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                track_id TEXT NOT NULL,
                played_at INTEGER NOT NULL,
                is_video INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE playlists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                cover_url TEXT NOT NULL DEFAULT '',
                source_url TEXT NOT NULL DEFAULT ''
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE playlist_tracks (
                playlist_id INTEGER NOT NULL,
                track_id TEXT NOT NULL,
                position INTEGER NOT NULL,
                PRIMARY KEY (playlist_id, track_id)
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE lyrics_cache (
                cache_key TEXT PRIMARY KEY,
                provider TEXT NOT NULL,
                raw_lrc TEXT NOT NULL,
                offset_ms INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE pending_scrobbles (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                service TEXT NOT NULL,
                artist TEXT NOT NULL,
                title TEXT NOT NULL,
                album TEXT NOT NULL DEFAULT '',
                duration_sec INTEGER NOT NULL DEFAULT 0,
                started_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 3) createAccountTables(db)
        if (oldVersion < 4) {
            db.execSQL("ALTER TABLE playlists ADD COLUMN cover_url TEXT NOT NULL DEFAULT ''")
            db.execSQL("ALTER TABLE playlists ADD COLUMN source_url TEXT NOT NULL DEFAULT ''")
        }
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE tracks ADD COLUMN is_video INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE history ADD COLUMN is_video INTEGER NOT NULL DEFAULT 0")
            pendingLegacyVideoMigration = true
        }
    }

    @Synchronized
    fun upsertTrack(track: MooziacTrack, preserveLiked: Boolean = true, isVideoOverride: Boolean? = null) {
        val db = writableDatabase
        val existingLiked = if (preserveLiked) isLiked(track.id) else track.isLiked
        val videoFlag: Int = when (isVideoOverride) {
            true -> 1
            false -> 0
            null -> if (isTrackMarkedVideo(track.id)) 1 else 0
        }
        val cv = ContentValues().apply {
            put("id", track.id)
            put("title", track.title)
            put("artist", track.artist)
            put("album", track.album)
            put("artwork_url", track.artworkUrl)
            put("duration_sec", track.durationSec)
            put("is_local", if (track.isLocal) 1 else 0)
            put("local_uri", track.localUri)
            put("is_liked", if (existingLiked) 1 else 0)
            put("is_video", videoFlag)
            put("updated_at", System.currentTimeMillis())
        }
        db.insertWithOnConflict("tracks", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private fun isTrackMarkedVideo(trackId: String): Boolean {
        readableDatabase.rawQuery(
            "SELECT is_video FROM tracks WHERE id = ? LIMIT 1",
            arrayOf(trackId),
        ).use { c ->
            return c.moveToFirst() && c.getInt(0) == 1
        }
    }

    private fun trackExists(trackId: String): Boolean {
        readableDatabase.rawQuery(
            "SELECT 1 FROM tracks WHERE id = ? LIMIT 1",
            arrayOf(trackId),
        ).use { c ->
            return c.moveToFirst()
        }
    }

    fun setLiked(track: MooziacTrack, liked: Boolean) {
        upsertTrack(track.copy(isLiked = liked), preserveLiked = false)
        changed()
    }

    fun isLiked(trackId: String): Boolean {
        readableDatabase.rawQuery(
            "SELECT is_liked FROM tracks WHERE id = ? LIMIT 1",
            arrayOf(trackId),
        ).use { c ->
            return c.moveToFirst() && c.getInt(0) == 1
        }
    }

    fun searchableTracks(): List<MooziacTrack> = queryTracks(
        """SELECT id, title, artist, album, artwork_url, duration_sec, is_local, local_uri, is_liked
           FROM tracks WHERE is_liked = 1 OR id IN (SELECT track_id FROM playlist_tracks)
           ORDER BY updated_at DESC""",
    )

    fun fetchLikedVideos(): List<MooziacTrack> = queryTracks(
        """SELECT id, title, artist, album, artwork_url, duration_sec, is_local, local_uri, is_liked
           FROM tracks WHERE is_liked = 1 AND is_video = 1 ORDER BY updated_at DESC""",
    )

    fun fetchLikedTracks(limit: Int = -1): List<MooziacTrack> = queryTracks(
        "SELECT id, title, artist, album, artwork_url, duration_sec, is_local, local_uri, is_liked FROM tracks WHERE is_liked = 1 ORDER BY updated_at DESC LIMIT $limit",
    )

    fun recordPlay(track: MooziacTrack, isVideo: Boolean = false) {
        val videoOverride = if (!isVideo) {
            false
        } else {
            // If this track was never played as Music yet, mark it as video-only
            !trackExists(track.id) || isTrackMarkedVideo(track.id)
        }
        upsertTrack(track, isVideoOverride = videoOverride)
        val cv = ContentValues().apply {
            put("track_id", track.id)
            put("played_at", System.currentTimeMillis())
            put("is_video", if (isVideo) 1 else 0)
        }
        if (writableDatabase.insert("history", null, cv) != -1L) changed()
    }

    fun migrateLegacyVideosIfNeeded(watchedVideoIds: Set<String>) {
        if (!pendingLegacyVideoMigration) return
        pendingLegacyVideoMigration = false
        if (watchedVideoIds.isEmpty()) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            val args = arrayOfNulls<String>(1)
            for (id in watchedVideoIds) {
                args[0] = id
                db.execSQL("UPDATE history SET is_video = 1 WHERE track_id = ? AND EXISTS (SELECT 1 FROM tracks t WHERE t.id = ? AND t.album = '')", arrayOf(id, id))
                db.execSQL("UPDATE tracks SET is_video = 1 WHERE id = ? AND album = ''", args)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun fetchRecentTracks(limit: Int = 30): List<MooziacTrack> = queryTracks(
        """
        SELECT t.id, t.title, t.artist, t.album, t.artwork_url, t.duration_sec, t.is_local, t.local_uri, t.is_liked
        FROM history h
        JOIN tracks t ON t.id = h.track_id
        WHERE h.is_video = 0
        GROUP BY t.id
        ORDER BY MAX(h.played_at) DESC
        LIMIT $limit
        """.trimIndent(),
    )

    /** Returns tracks the user has played before (or liked/saved) for Heard-Only Autoplay & Familiar Radio. */
    fun fetchAllHeardTracks(limit: Int = 500): List<MooziacTrack> = queryTracks(
        """
        SELECT t.id, t.title, t.artist, t.album, t.artwork_url, t.duration_sec, t.is_local, t.local_uri, t.is_liked
        FROM tracks t
        LEFT JOIN history h ON h.track_id = t.id AND h.is_video = 0
        WHERE h.track_id IS NOT NULL OR (t.is_liked = 1 AND t.is_video = 0)
        GROUP BY t.id
        ORDER BY COALESCE(MAX(h.played_at), t.updated_at) DESC
        LIMIT $limit
        """.trimIndent(),
    )

    fun createPlaylist(name: String): Long {
        val cv = ContentValues().apply {
            put("name", name.trim().ifBlank { "Untitled Playlist" })
            put("created_at", System.currentTimeMillis())
        }
        return writableDatabase.insertOrThrow("playlists", null, cv).also { changed() }
    }

    fun addTrackToPlaylist(playlistId: Long, track: MooziacTrack) {
        upsertTrack(track)
        val db = writableDatabase
        val nextPos = db.rawQuery(
            "SELECT COALESCE(MAX(position), -1) + 1 FROM playlist_tracks WHERE playlist_id = ?",
            arrayOf(playlistId.toString()),
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else 0 }
        val cv = ContentValues().apply {
            put("playlist_id", playlistId)
            put("track_id", track.id)
            put("position", nextPos)
        }
        db.insertWithOnConflict("playlist_tracks", null, cv, SQLiteDatabase.CONFLICT_IGNORE)
        changed()
    }

    /**
     * Saves an imported playlist in one transaction. Importing the same [sourceUrl] again
     * (or passing [playlistId]) replaces its songs and keeps any name the user gave it.
     */
    @Synchronized
    fun saveImportedPlaylist(
        name: String,
        coverUrl: String,
        sourceUrl: String,
        tracks: List<MooziacTrack>,
        playlistId: Long? = null,
    ): Long {
        val id = writableDatabase.transaction {
            val existing = playlistId ?: rawQuery(
                "SELECT id FROM playlists WHERE source_url = ? LIMIT 1", arrayOf(sourceUrl),
            ).use { if (it.moveToFirst()) it.getLong(0) else null }
            val values = ContentValues().apply {
                put("cover_url", coverUrl)
                put("source_url", sourceUrl)
            }
            val target = if (existing != null) {
                check(update("playlists", values, "id = ?", arrayOf(existing.toString())) == 1) {
                    "That playlist was deleted."
                }
                delete("playlist_tracks", "playlist_id = ?", arrayOf(existing.toString()))
                existing
            } else {
                values.put("name", name)
                values.put("created_at", System.currentTimeMillis())
                insertOrThrow("playlists", null, values)
            }
            tracks.forEachIndexed { position, track ->
                if (!trackExists(track.id)) upsertTrack(track)
                insertWithOnConflict("playlist_tracks", null, ContentValues().apply {
                    put("playlist_id", target)
                    put("track_id", track.id)
                    put("position", position)
                }, SQLiteDatabase.CONFLICT_IGNORE)
            }
            target
        }
        changed()
        return id
    }

    fun renamePlaylist(id: Long, name: String) {
        require(name.isNotBlank())
        writableDatabase.update("playlists", ContentValues().apply { put("name", name.trim()) },
            "id = ?", arrayOf(id.toString()))
        changed()
    }

    fun linkPlaylistToYouTube(id: Long, ytPlaylistId: String) {
        val clean = ytPlaylistId.removePrefix("VL").trim()
        if (clean.isBlank()) return
        writableDatabase.update(
            "playlists",
            ContentValues().apply { put("source_url", "ytmusic:$clean") },
            "id = ?",
            arrayOf(id.toString()),
        )
        changed()
    }

    fun deletePlaylist(id: Long) {
        writableDatabase.transaction {
            delete("playlist_tracks", "playlist_id = ?", arrayOf(id.toString()))
            delete("playlists", "id = ?", arrayOf(id.toString()))
        }
        changed()
    }

    fun removeFromPlaylist(id: Long, track: String): Int? {
        val args = arrayOf(id.toString(), track)
        val position = writableDatabase.transaction {
            val where = "playlist_id = ? AND track_id = ?"
            val pos = rawQuery("SELECT position FROM playlist_tracks WHERE $where", args).use {
                if (it.moveToFirst()) it.getInt(0) else null
            }
            delete("playlist_tracks", where, args)
            pos
        }
        changed()
        return position
    }

    fun restoreMembership(id: Long, track: String, position: Int) {
        writableDatabase.transaction {
            val args = arrayOf(id.toString(), track)
            val valid = rawQuery("""SELECT 1 FROM playlists p, tracks t WHERE p.id=? AND t.id=?
                AND NOT EXISTS (SELECT 1 FROM playlist_tracks WHERE playlist_id=p.id AND track_id=t.id)""", args)
                .use { it.moveToFirst() }
            if (valid) {
                execSQL("UPDATE playlist_tracks SET position=position+1 WHERE playlist_id=? AND position>=?",
                    arrayOf<Any>(id, position))
                execSQL("INSERT INTO playlist_tracks VALUES (?, ?, ?)", arrayOf<Any>(id, track, position))
            }
        }
        changed()
    }

    fun removeHistory(video: Boolean, trackId: String?) {
        val kind = if (video) "1" else "0"
        if (trackId == null) writableDatabase.delete("history", "is_video=?", arrayOf(kind))
        else writableDatabase.delete("history", "is_video=? AND track_id=?", arrayOf(kind, trackId))
        changed()
    }

    fun forgetLocalFile(track: MooziacTrack) {
        require(track.isLocal && track.id.startsWith("local:"))
        writableDatabase.transaction {
            val removed = delete("tracks", "id=? AND is_local=1 AND local_uri=?",
                arrayOf(track.id, requireNotNull(track.localUri)))
            if (removed > 0) {
                delete("playlist_tracks", "track_id=?", arrayOf(track.id))
                delete("history", "track_id=?", arrayOf(track.id))
            }
        }
        changed()
    }

    fun fetchPlaylists(): List<MooziacPlaylist> {
        val list = mutableListOf<MooziacPlaylist>()
        readableDatabase.rawQuery(
            """
            SELECT p.id, p.name, p.created_at, COUNT(pt.track_id),
                   COALESCE(NULLIF(p.cover_url, ''), (
                       SELECT t.artwork_url FROM playlist_tracks link JOIN tracks t ON t.id = link.track_id
                       WHERE link.playlist_id = p.id AND t.artwork_url != ''
                       ORDER BY link.position LIMIT 1
                   ), ''), p.source_url
            FROM playlists p
            LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
            GROUP BY p.id
            ORDER BY p.created_at DESC
            """.trimIndent(),
            null,
        ).use { c ->
            while (c.moveToNext()) {
                list += MooziacPlaylist(
                    id = c.getLong(0),
                    name = c.getString(1),
                    createdAt = c.getLong(2),
                    trackCount = c.getInt(3),
                    coverUrl = c.getString(4),
                    sourceUrl = c.getString(5),
                )
            }
        }
        return list
    }

    fun fetchPlaylistTracks(playlistId: Long, limit: Int = -1): List<MooziacTrack> = queryTracks(
        """
        SELECT t.id, t.title, t.artist, t.album, t.artwork_url, t.duration_sec, t.is_local, t.local_uri, t.is_liked
        FROM playlist_tracks pt
        JOIN tracks t ON t.id = pt.track_id
        WHERE pt.playlist_id = ?
        ORDER BY pt.position ASC LIMIT $limit
        """.trimIndent(),
        arrayOf(playlistId.toString()),
    )

    fun playlistSourceUrl(id: Long): String =
        readableDatabase.rawQuery("SELECT source_url FROM playlists WHERE id = ? LIMIT 1", arrayOf(id.toString()))
            .use { if (it.moveToFirst()) it.getString(0).orEmpty() else "" }

    /** Creates or updates a local playlist backed by a YouTube Music playlist (`ytmusic:<ytId>`). */
    @Synchronized
    fun upsertYouTubePlaylist(
        ytId: String,
        name: String,
        coverUrl: String,
        tracks: List<MooziacTrack>?,
    ): Long {
        val cleanId = ytId.removePrefix("VL")
        val source = "ytmusic:$cleanId"
        var didChange = false
        val id = writableDatabase.transaction {
            val existingRow = rawQuery("SELECT id, name, cover_url FROM playlists WHERE source_url = ? LIMIT 1", arrayOf(source))
                .use { if (it.moveToFirst()) Triple(it.getLong(0), it.getString(1).orEmpty(), it.getString(2).orEmpty()) else null }
            val existing = existingRow?.first
            val values = ContentValues().apply {
                put("source_url", source)
                if (coverUrl.isNotBlank()) put("cover_url", coverUrl)
            }
            val target = if (existing != null) {
                val nextName = name.trim().ifBlank { existingRow.second }
                val nextCover = coverUrl.ifBlank { existingRow.third }
                if (nextName != existingRow.second || nextCover != existingRow.third) {
                    values.put("name", nextName)
                    values.put("cover_url", nextCover)
                    update("playlists", values, "id = ?", arrayOf(existing.toString()))
                    didChange = true
                }
                existing
            } else {
                values.put("name", name.trim().ifBlank { "YouTube Playlist" })
                values.put("cover_url", coverUrl)
                values.put("created_at", System.currentTimeMillis())
                didChange = true
                insertOrThrow("playlists", null, values)
            }
            if (tracks != null) {
                val currentIds = mutableListOf<String>()
                rawQuery("SELECT track_id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC", arrayOf(target.toString()))
                    .use { c -> while (c.moveToNext()) currentIds += c.getString(0) }
                val nextIds = tracks.map { it.id }
                if (currentIds != nextIds) {
                    delete("playlist_tracks", "playlist_id = ?", arrayOf(target.toString()))
                    tracks.forEachIndexed { position, track ->
                        if (!trackExists(track.id)) upsertTrack(track)
                        insertWithOnConflict("playlist_tracks", null, ContentValues().apply {
                            put("playlist_id", target)
                            put("track_id", track.id)
                            put("position", position)
                        }, SQLiteDatabase.CONFLICT_IGNORE)
                    }
                    didChange = true
                }
            }
            target
        }
        if (didChange) changed()
        return id
    }

    fun saveLyricsCache(cacheKey: String, provider: String, rawLrc: String) {
        val cv = ContentValues().apply {
            put("cache_key", cacheKey)
            put("provider", provider)
            put("raw_lrc", rawLrc)
            put("updated_at", System.currentTimeMillis())
        }
        writableDatabase.insertWithOnConflict("lyrics_cache", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun loadLyricsCache(cacheKey: String): Pair<String, String>? {
        readableDatabase.rawQuery(
            "SELECT provider, raw_lrc FROM lyrics_cache WHERE cache_key = ? LIMIT 1",
            arrayOf(cacheKey),
        ).use { c ->
            if (c.moveToFirst()) return c.getString(0) to c.getString(1)
        }
        return null
    }

    fun queuePendingScrobble(service: String, artist: String, title: String, album: String, durationSec: Int, startedAt: Long) {
        val cv = ContentValues().apply {
            put("service", service)
            put("artist", artist)
            put("title", title)
            put("album", album)
            put("duration_sec", durationSec)
            put("started_at", startedAt)
        }
        writableDatabase.insert("pending_scrobbles", null, cv)
    }

    private fun queryTracks(sql: String, args: Array<String>? = null): List<MooziacTrack> {
        val list = mutableListOf<MooziacTrack>()
        readableDatabase.rawQuery(sql, args).use { c ->
            while (c.moveToNext()) {
                list += MooziacTrack(
                    id = c.getString(0),
                    title = c.getString(1),
                    artist = c.getString(2),
                    album = c.getString(3),
                    artworkUrl = c.getString(4),
                    durationSec = c.getInt(5),
                    isLocal = c.getInt(6) == 1,
                    localUri = c.getString(7),
                    isLiked = c.getInt(8) == 1,
                )
            }
        }
        return list
    }
}
