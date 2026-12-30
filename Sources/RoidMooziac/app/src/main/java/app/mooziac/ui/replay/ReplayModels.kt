package app.mooziac.ui.replay

import android.content.Context
import app.mooziac.core.data.MooziacDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Calendar
import java.util.Locale

data class ReplayRankedItem(
    val id: String,
    val title: String,
    val subtitle: String,
    val artworkUrl: String,
    val plays: Int,
)

enum class ReplayPersonality(val title: String, val tagline: String) {
    NIGHT_OWL("Night Owl", "Your best songs hit hardest after dark."),
    EARLY_BIRD("Early Bird", "Morning melodies set the tone every day."),
    GOLDEN_HOUR("Golden Hour", "Sunset sessions define your soundtrack."),
    DAYTIME("Daytime Listener", "Music carried you straight through the day."),
    ALL_DAY("All-Day Explorer", "From sunrise to midnight, music never stopped."),
}

data class ReplaySnapshot(
    val year: Int,
    val totalPlays: Int,
    val totalMinutes: Int,
    val uniqueSongs: Int,
    val peakMonthLabel: String,
    val peakMonthPlays: Int,
    val personality: ReplayPersonality,
    val topTracks: List<ReplayRankedItem>,
    val topArtists: List<ReplayRankedItem>,
    val topAlbums: List<ReplayRankedItem>,
    val generatedAtMs: Long,
) {
    val isEmpty: Boolean get() = totalPlays == 0 || topTracks.isEmpty()
}

enum class ReplayBadgeState {
    /** Still building or no listening data yet — keep normal Mooziac icon. */
    HIDDEN,

    /** Cache verified & ready — show animated gift-wrapped Mooziac icon until opened. */
    UNOPENED_GIFT,

    /** User already opened Replay — show normal icon (long-press replays anytime). */
    OPENED,
}

/**
 * Cache-first Replay '26 preparation engine for Android.
 * Aggregates listening history off the main thread, persists `replay_2026.json`,
 * and atomically writes `ready.flag` LAST so the gift badge never appears half-ready.
 */
object ReplayCacheManager {
    private const val PREFS = "mooziac_replay_2026"
    private const val KEY_OPENED_YEAR = "opened_year"
    private const val DIR_NAME = "replay2026"
    private const val SNAPSHOT_FILE = "replay_2026.json"
    private const val READY_FLAG = "ready.flag"
    private const val REFRESH_INTERVAL_MS = 6 * 60 * 60 * 1000L
    // Production gate: gift icon only appears when Replay is ready & unopened
    private const val KEEP_GIFT_FOR_TESTING = false

    private val _badgeState = MutableStateFlow(ReplayBadgeState.HIDDEN)
    val badgeState: StateFlow<ReplayBadgeState> = _badgeState.asStateFlow()

    private val _snapshot = MutableStateFlow<ReplaySnapshot?>(null)
    val snapshot: StateFlow<ReplaySnapshot?> = _snapshot.asStateFlow()

    private val _flashbackStats = MutableStateFlow<app.mooziac.flashback.RealListeningStats?>(null)
    val flashbackStats: StateFlow<app.mooziac.flashback.RealListeningStats?> = _flashbackStats.asStateFlow()

    @Volatile private var building = false

    fun currentYear(): Int = Calendar.getInstance().get(Calendar.YEAR)

    private fun cacheDir(context: Context): File = File(context.applicationContext.filesDir, DIR_NAME)

    fun hasOpened(context: Context, year: Int = currentYear()): Boolean =
        if (KEEP_GIFT_FOR_TESTING) false
        else context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getInt(KEY_OPENED_YEAR, 0) == year

    fun markOpened(context: Context, year: Int = currentYear()) {
        if (KEEP_GIFT_FOR_TESTING) {
            if (_snapshot.value != null) _badgeState.value = ReplayBadgeState.UNOPENED_GIFT
            return
        }
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putInt(KEY_OPENED_YEAR, year).apply()
        if (_snapshot.value != null) {
            _badgeState.value = ReplayBadgeState.OPENED
        }
    }

    suspend fun prepareIfNeeded(
        context: Context,
        db: MooziacDatabase,
        streamResolver: app.mooziac.core.stream.StreamResolver? = null,
        force: Boolean = false,
    ) {
        if (building) return
        building = true
        try {
            val year = currentYear()
            val dir = cacheDir(context)
            val snapFile = File(dir, SNAPSHOT_FILE)
            val flagFile = File(dir, READY_FLAG)

            runCatching { streamResolver?.warmUp() }

            val existing = withContext(Dispatchers.IO) {
                if (!force && flagFile.exists() && snapFile.exists()) {
                    runCatching { parseSnapshot(snapFile.readText()) }.getOrNull()
                } else null
            }

            if (existing != null && existing.year == year && !existing.isEmpty) {
                _snapshot.value = existing
                val fb = withContext(Dispatchers.IO) { app.mooziac.flashback.RealListeningStats.fromMooziacDatabase(context, db, streamResolver) }
                if (fb.totalPlays > 0) _flashbackStats.value = fb
                _badgeState.value = if (hasOpened(context, year)) ReplayBadgeState.OPENED else ReplayBadgeState.UNOPENED_GIFT
                app.mooziac.core.greeting.ReplayReadyNotifier.maybeSend(context, year)
                if (System.currentTimeMillis() - existing.generatedAtMs < REFRESH_INTERVAL_MS && fb.resolvedStreamUrls.isNotEmpty()) return
            }

            val fresh = withContext(Dispatchers.IO) { aggregate(db, year) }
            val freshFb = withContext(Dispatchers.IO) { app.mooziac.flashback.RealListeningStats.fromMooziacDatabase(context, db, streamResolver) }
            if (fresh.isEmpty) {
                if (_snapshot.value == null) _badgeState.value = ReplayBadgeState.HIDDEN
                return
            }

            withContext(Dispatchers.IO) {
                dir.mkdirs()
                val tmp = File(dir, "$SNAPSHOT_FILE.tmp")
                tmp.writeText(serializeSnapshot(fresh))
                tmp.renameTo(snapFile)
                flagFile.writeText(fresh.generatedAtMs.toString())
            }

            _snapshot.value = fresh
            if (freshFb.totalPlays > 0) _flashbackStats.value = freshFb
            _badgeState.value = if (hasOpened(context, year)) ReplayBadgeState.OPENED else ReplayBadgeState.UNOPENED_GIFT
            app.mooziac.core.greeting.ReplayReadyNotifier.maybeSend(context, year)
        } catch (_: Exception) {
            if (_snapshot.value == null) _badgeState.value = ReplayBadgeState.HIDDEN
        } finally {
            building = false
        }
    }

    private fun aggregate(db: MooziacDatabase, year: Int): ReplaySnapshot {
        val calStart = Calendar.getInstance().apply {
            set(year, Calendar.JANUARY, 1, 0, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        var totalPlays = 0
        var totalSeconds = 0L
        val trackCounts = HashMap<String, Triple<ReplayRankedItem, Int, Long>>()
        val artistCounts = HashMap<String, Pair<ReplayRankedItem, Int>>()
        val albumCounts = HashMap<String, Pair<ReplayRankedItem, Int>>()
        val monthPlays = IntArray(12)
        val hourPlays = IntArray(24)
        val cal = Calendar.getInstance()

        fun accumulate(sql: String, args: Array<String>?) {
            db.readableDatabase.rawQuery(sql, args).use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0).orEmpty()
                    val title = c.getString(1).orEmpty().ifBlank { continue }
                    val artist = c.getString(2).orEmpty().ifBlank { "Unknown Artist" }
                    val album = c.getString(3).orEmpty()
                    val art = c.getString(4).orEmpty()
                    val durSec = c.getInt(5).coerceAtLeast(0).let { if (it == 0) 210 else it }
                    val playedAt = c.getLong(6)

                    totalPlays++
                    totalSeconds += durSec.toLong()
                    cal.timeInMillis = if (playedAt > 0L) playedAt else System.currentTimeMillis()
                    monthPlays[cal.get(Calendar.MONTH).coerceIn(0, 11)]++
                    hourPlays[cal.get(Calendar.HOUR_OF_DAY).coerceIn(0, 23)]++

                    val prevTrack = trackCounts[id]
                    if (prevTrack == null) {
                        trackCounts[id] = Triple(ReplayRankedItem(id, title, artist, art, 1), 1, durSec.toLong())
                    } else {
                        trackCounts[id] = Triple(prevTrack.first.copy(plays = prevTrack.second + 1, artworkUrl = prevTrack.first.artworkUrl.ifBlank { art }), prevTrack.second + 1, prevTrack.third + durSec)
                    }

                    val primaryArtist = artist.split(",", "&", "feat.", "ft.", " x ", ignoreCase = true).firstOrNull()?.trim().orEmpty().ifBlank { artist }
                    val artistKey = primaryArtist.lowercase(Locale.ROOT)
                    val prevArtist = artistCounts[artistKey]
                    if (prevArtist == null) {
                        artistCounts[artistKey] = ReplayRankedItem(artistKey, primaryArtist, artist, art, 1) to 1
                    } else {
                        artistCounts[artistKey] = prevArtist.first.copy(plays = prevArtist.second + 1, artworkUrl = prevArtist.first.artworkUrl.ifBlank { art }) to (prevArtist.second + 1)
                    }

                    if (album.isNotBlank()) {
                        val albKey = album.lowercase(Locale.ROOT)
                        val prevAlb = albumCounts[albKey]
                        if (prevAlb == null) {
                            albumCounts[albKey] = ReplayRankedItem(albKey, album, primaryArtist, art, 1) to 1
                        } else {
                            albumCounts[albKey] = prevAlb.first.copy(plays = prevAlb.second + 1, artworkUrl = prevAlb.first.artworkUrl.ifBlank { art }) to (prevAlb.second + 1)
                        }
                    }
                }
            }
        }

        accumulate(
            """
            SELECT t.id, t.title, t.artist, t.album, t.artwork_url, t.duration_sec, h.played_at
            FROM history h
            JOIN tracks t ON t.id = h.track_id
            WHERE h.is_video = 0 AND h.played_at >= ?
            ORDER BY h.played_at DESC
            LIMIT 2500
            """.trimIndent(),
            arrayOf(calStart.toString()),
        )

        // Fallback to all-time history/likes if current calendar year is empty (e.g. fresh install)
        if (totalPlays == 0) {
            accumulate(
                """
                SELECT t.id, t.title, t.artist, t.album, t.artwork_url, t.duration_sec, COALESCE(h.played_at, t.updated_at)
                FROM tracks t
                LEFT JOIN history h ON h.track_id = t.id AND h.is_video = 0
                WHERE h.track_id IS NOT NULL OR (t.is_liked = 1 AND t.is_video = 0)
                LIMIT 1000
                """.trimIndent(),
                null,
            )
        }

        val months = arrayOf("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")
        var peakIdx = 0
        for (i in 1..11) if (monthPlays[i] > monthPlays[peakIdx]) peakIdx = i

        val personality = resolvePersonality(hourPlays)
        val topTracks = trackCounts.values.sortedByDescending { it.second }.take(5).map { it.first }
        val topArtists = artistCounts.values.sortedByDescending { it.second }.take(5).map { it.first }
        val topAlbums = albumCounts.values.sortedByDescending { it.second }.take(4).map { it.first }

        return ReplaySnapshot(
            year = year,
            totalPlays = totalPlays,
            totalMinutes = (totalSeconds / 60L).toInt().coerceAtLeast(if (totalPlays > 0) 1 else 0),
            uniqueSongs = trackCounts.size,
            peakMonthLabel = months[peakIdx],
            peakMonthPlays = monthPlays[peakIdx],
            personality = personality,
            topTracks = topTracks,
            topArtists = topArtists,
            topAlbums = topAlbums,
            generatedAtMs = System.currentTimeMillis(),
        )
    }

    private fun resolvePersonality(hours: IntArray): ReplayPersonality {
        val total = hours.sum().toDouble()
        if (total <= 0.0) return ReplayPersonality.ALL_DAY
        fun share(r: IntRange) = r.sumOf { hours[it] } / total
        val night = share(22..23) + share(0..3)
        val morning = share(5..9)
        val evening = share(17..21)
        val daytime = share(10..16)
        return when {
            night >= 0.30 -> ReplayPersonality.NIGHT_OWL
            morning >= 0.30 -> ReplayPersonality.EARLY_BIRD
            evening >= 0.40 -> ReplayPersonality.GOLDEN_HOUR
            daytime >= 0.50 -> ReplayPersonality.DAYTIME
            else -> ReplayPersonality.ALL_DAY
        }
    }

    private fun serializeSnapshot(s: ReplaySnapshot): String {
        fun encodeList(list: List<ReplayRankedItem>) = JSONArray().apply {
            list.forEach {
                put(
                    JSONObject()
                        .put("id", it.id)
                        .put("title", it.title)
                        .put("subtitle", it.subtitle)
                        .put("artworkUrl", it.artworkUrl)
                        .put("plays", it.plays),
                )
            }
        }
        return JSONObject()
            .put("year", s.year)
            .put("totalPlays", s.totalPlays)
            .put("totalMinutes", s.totalMinutes)
            .put("uniqueSongs", s.uniqueSongs)
            .put("peakMonthLabel", s.peakMonthLabel)
            .put("peakMonthPlays", s.peakMonthPlays)
            .put("personality", s.personality.name)
            .put("topTracks", encodeList(s.topTracks))
            .put("topArtists", encodeList(s.topArtists))
            .put("topAlbums", encodeList(s.topAlbums))
            .put("generatedAtMs", s.generatedAtMs)
            .toString()
    }

    private fun parseSnapshot(raw: String): ReplaySnapshot {
        val o = JSONObject(raw)
        fun decodeList(key: String): List<ReplayRankedItem> {
            val arr = o.optJSONArray(key) ?: return emptyList()
            return buildList {
                for (i in 0 until arr.length()) {
                    val item = arr.optJSONObject(i) ?: continue
                    add(
                        ReplayRankedItem(
                            id = item.optString("id"),
                            title = item.optString("title"),
                            subtitle = item.optString("subtitle"),
                            artworkUrl = item.optString("artworkUrl"),
                            plays = item.optInt("plays", 1),
                        ),
                    )
                }
            }
        }
        val pName = o.optString("personality", ReplayPersonality.ALL_DAY.name)
        val personality = runCatching { ReplayPersonality.valueOf(pName) }.getOrDefault(ReplayPersonality.ALL_DAY)
        return ReplaySnapshot(
            year = o.optInt("year", currentYear()),
            totalPlays = o.optInt("totalPlays"),
            totalMinutes = o.optInt("totalMinutes"),
            uniqueSongs = o.optInt("uniqueSongs"),
            peakMonthLabel = o.optString("peakMonthLabel", "December"),
            peakMonthPlays = o.optInt("peakMonthPlays"),
            personality = personality,
            topTracks = decodeList("topTracks"),
            topArtists = decodeList("topArtists"),
            topAlbums = decodeList("topAlbums"),
            generatedAtMs = o.optLong("generatedAtMs"),
        )
    }
}
