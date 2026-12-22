package app.mooziac.core.sync

import androidx.core.database.sqlite.transaction
import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive

enum class SyncGroup(val label: String, val source: String = "") {
    LIKES("Liked music", "LM"),
    SONGS("Saved songs", "FEmusic_liked_videos"),
    ALBUMS("Albums", "FEmusic_liked_albums"),
    ARTISTS("Followed artists", "FEmusic_library_corpus_artists"),
    PLAYLISTS("Music playlists", "FEmusic_liked_playlists"),
    CHANNELS("Subscriptions"),
    VIDEOS("Liked videos", "VLLL"),
    LATER("Watch Later", "VLWL"),
    MUSIC_HISTORY("Recent music history"),
    VIDEO_HISTORY("Recent watch history", "FEhistory");

    val video get() = this == VIDEOS || this == LATER || this == VIDEO_HISTORY
}

private data class Page(val rows: List<MooziacTrack>, val next: String?, val verifiedEmpty: Boolean = false)

private suspend fun fetch(group: SyncGroup, playlist: String?, token: String?): Page {
    if (playlist != null || group == SyncGroup.LIKES) {
        val page = if (token == null) YouTube.accountPlaylist(playlist ?: "LM").getOrThrow()
            else YouTube.playlistContinuation(token).getOrThrow()
        return Page(page.songs.map { it.toMooziacTrack() }, page.continuation, token == null)
    }
    if (group == SyncGroup.MUSIC_HISTORY) {
        val songs = YouTube.musicHistory().getOrThrow().sections.orEmpty().flatMap { it.songs }
        return Page(songs.map { it.toMooziacTrack() }, null, verifiedEmpty = true)
    }
    if (group.video) {
        val page = YouTube.ytFeed(browseId = group.source, continuation = token).getOrThrow()
        val next = page.continuation.takeUnless { group == SyncGroup.VIDEO_HISTORY }
        return Page(page.videos.map { it.toMooziacTrack() }, next, verifiedEmpty = token == null && next == null)
    }
    if (group == SyncGroup.CHANNELS) {
        val (channels, next) = YouTube.accountChannels(token).getOrThrow()
        return Page(
            channels.map { MooziacTrack(it.channelId, it.title, "", artworkUrl = it.avatarUrl) },
            next,
            verifiedEmpty = token == null && next == null,
        )
    }
    val (items, next) = if (token == null) {
        YouTube.library(group.source).getOrThrow().let { it.items to it.continuation }
    } else {
        YouTube.libraryContinuation(token).getOrThrow().let { it.items to it.continuation }
    }
    val rows = items.mapNotNull { item ->
        when {
            group == SyncGroup.SONGS && item is SongItem -> item.toMooziacTrack()
            group == SyncGroup.PLAYLISTS && item is PlaylistItem ->
                MooziacTrack(item.id.removePrefix("VL"), item.title, item.author?.name.orEmpty(), artworkUrl = item.thumbnail.orEmpty())
            group == SyncGroup.ALBUMS && item is AlbumItem ->
                MooziacTrack(item.browseId, item.title, item.artists.orEmpty().joinToString { it.name }, artworkUrl = item.thumbnail)
            group == SyncGroup.ARTISTS && item is ArtistItem ->
                MooziacTrack(item.id, item.title, "", artworkUrl = item.thumbnail.orEmpty())
            else -> null
        }
    }
    return Page(rows, next, token == null && rows.isEmpty())
}

// Call on IO. Each page is staged separately so network waits never hold a write lock.
internal class AccountCache(private val helper: MooziacDatabase) {
    private val db get() = helper.writableDatabase

    fun clear(session: String) {
        db.transaction {
            delete("account_items", "session=?", arrayOf(session))
            delete("account_refresh", "session=?", arrayOf(session))
        }
    }

    fun lastRefresh(session: String, bucket: String): Long =
        db.rawQuery("SELECT updated FROM account_refresh WHERE session=? AND bucket=?", arrayOf(session, bucket))
            .use { if (it.moveToFirst()) it.getLong(0) else 0L }

    fun contains(session: String, group: SyncGroup, media: String): Boolean =
        db.rawQuery("SELECT 1 FROM account_items WHERE session=? AND bucket=? AND media_id=? LIMIT 1",
            arrayOf(session, group.name, media)).use { it.moveToFirst() }

    fun applyRating(session: String, group: SyncGroup, media: String, liked: Boolean) {
        // A single rating must never replace a library that has not been imported yet.
        if (lastRefresh(session, group.name) == 0L) return
        db.transaction {
            val args = arrayOf(session, group.name, media)
            delete("account_items", "session=? AND bucket=? AND media_id=?", args)
            if (liked) {
                execSQL("""INSERT INTO account_items
                    SELECT ?, ?, (SELECT COALESCE(MIN(ordinal), 0) - 1 FROM account_items WHERE session=? AND bucket=?),
                        id, title, artist, album, artwork_url, duration_sec FROM tracks WHERE id=?""",
                    arrayOf(session, group.name, session, group.name, media))
            }
        }
    }

    fun read(session: String, bucket: String): List<MooziacTrack> =
        db.rawQuery("""SELECT media_id,title,artist,album,artwork,duration FROM account_items
            WHERE session=? AND bucket=? ORDER BY ordinal""", arrayOf(session, bucket)).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(MooziacTrack(
                    cursor.getString(0), cursor.getString(1), cursor.getString(2),
                    cursor.getString(3), cursor.getString(4), cursor.getInt(5),
                    isLiked = bucket == SyncGroup.LIKES.name || bucket == SyncGroup.VIDEOS.name,
                ))
            }
        }

    fun pendingLists(session: String, after: String): List<String> =
        db.rawQuery("""SELECT DISTINCT media_id FROM account_items
            WHERE session=? AND bucket='PLAYLISTS' AND media_id > ?
            ORDER BY media_id LIMIT 9""", arrayOf(session, after)).use { cursor ->
            buildList { while (cursor.moveToNext()) add(cursor.getString(0)) }
        }

    fun applyPlaylistTrack(session: String, ytPlaylistId: String, track: MooziacTrack?, removeMediaId: String?) {
        val bucket = "list/" + ytPlaylistId.removePrefix("VL")
        if (lastRefresh(session, bucket) == 0L) return
        db.transaction {
            if (removeMediaId != null) {
                delete("account_items", "session=? AND bucket=? AND media_id=?",
                    arrayOf(session, bucket, removeMediaId))
            }
            if (track != null) {
                delete("account_items", "session=? AND bucket=? AND media_id=?",
                    arrayOf(session, bucket, track.id))
                val nextOrdinal = rawQuery(
                    "SELECT COALESCE(MAX(ordinal), -1) + 1 FROM account_items WHERE session=? AND bucket=?",
                    arrayOf(session, bucket),
                ).use { if (it.moveToFirst()) it.getLong(0) else 0L }
                compileStatement("INSERT INTO account_items VALUES(?,?,?,?,?,?,?,?,?)").use { stmt ->
                    stmt.bindString(1, session)
                    stmt.bindString(2, bucket)
                    stmt.bindLong(3, nextOrdinal)
                    stmt.bindString(4, track.id)
                    stmt.bindString(5, track.title)
                    stmt.bindString(6, track.artist)
                    stmt.bindString(7, track.album)
                    stmt.bindString(8, track.artworkUrl)
                    stmt.bindLong(9, track.durationSec.toLong())
                    stmt.executeInsert()
                }
            }
        }
    }

    suspend fun refresh(session: String, group: SyncGroup, playlist: String? = null, valid: () -> Boolean) {
        val bucket = playlist?.let { "list/$it" } ?: group.name
        val staging = "pending/$bucket"
        val seen = hashSetOf<String>()
        var token: String? = null
        var ordinal = 0
        db.delete("account_items", "session=? AND bucket=?", arrayOf(session, staging))
        try {
            do {
                currentCoroutineContext().ensureActive()
                check(valid())
                val page = fetch(group, playlist, token)
                currentCoroutineContext().ensureActive()
                check(valid() && (page.rows.isNotEmpty() || (page.verifiedEmpty && page.next == null)))
                db.transaction {
                    compileStatement("INSERT INTO account_items VALUES(?,?,?,?,?,?,?,?,?)").use { stmt ->
                        for (row in page.rows) {
                            stmt.bindString(1, session)
                            stmt.bindString(2, staging)
                            stmt.bindLong(3, (ordinal++).toLong())
                            stmt.bindString(4, row.id)
                            stmt.bindString(5, row.title)
                            stmt.bindString(6, row.artist)
                            stmt.bindString(7, row.album)
                            stmt.bindString(8, row.artworkUrl)
                            stmt.bindLong(9, row.durationSec.toLong())
                            stmt.executeInsert()
                        }
                    }
                }
                token = page.next?.takeIf { it.isNotBlank() }
                if (token != null) {
                    check(seen.add(token))
                    delay(150)
                }
            } while (token != null)
            currentCoroutineContext().ensureActive()
            db.transaction {
                check(valid())
                delete("account_items", "session=? AND bucket=?", arrayOf(session, bucket))
                execSQL("UPDATE account_items SET bucket=? WHERE session=? AND bucket=?", arrayOf(bucket, session, staging))
                execSQL("INSERT OR REPLACE INTO account_refresh VALUES(?,?,?)", arrayOf<Any>(session, bucket, System.currentTimeMillis()))
                if (group == SyncGroup.PLAYLISTS && playlist == null) {
                    for (table in listOf("account_items", "account_refresh")) {
                        execSQL("""DELETE FROM $table WHERE session=? AND bucket LIKE 'list/%' AND bucket NOT IN
                            (SELECT 'list/'||media_id FROM account_items WHERE session=? AND bucket='PLAYLISTS')""",
                            arrayOf(session, session))
                    }
                }
            }
        } finally {
            db.delete("account_items", "session=? AND bucket=?", arrayOf(session, staging))
        }
    }
}
