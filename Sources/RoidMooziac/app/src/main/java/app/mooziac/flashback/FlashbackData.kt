package app.mooziac.flashback

import android.content.Context
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.async
import org.json.JSONObject
import kotlin.math.cos
import kotlin.math.PI

data class RealArtist(
    val rank: Int,
    val name: String,
    val plays: Int,
    val artworkUrl: String,
    val ytVideoId: String,
    val photoBitmap: ImageBitmap? = null,
    val uniqueSongs: Int = 0,
    val sharePct: Float = 0f,
    val topSong: String = "",
)

data class RealTrack(
    val rank: Int,
    val title: String,
    val artist: String,
    val plays: Int,
    val artworkUrl: String,
    val ytVideoId: String,
)

data class RealMonth(
    val ym: String,
    val label: String,
    val plays: Int,
    val topTrack: String,
    val topArtist: String,
    val artworkUrl: String,
    val ytVideoId: String,
)

data class BundleTrack(
    val id: Int,
    val title: String,
    val artist: String,
    val audioAsset: String,
    val coverBitmap: ImageBitmap?,
)

data class RealListeningStats(
    val spanLabel: String,
    val totalPlays: Int,
    val totalMinutes: Int,
    val totalHours: Int,
    val activeDays: Int,
    val streakDays: Int,
    val uniqueTracks: Int,
    val uniqueArtists: Int,
    val discoveryPct: Int,
    val hourlyPlays: List<Int>,
    val peakHour: Int,
    val peakHourPlays: Int,
    val afternoonPct: Int,
    val lateNightPct: Int,
    val morningPct: Int,
    val busiestDayRaw: String,
    val busiestDayLabel: String,
    val busiestDayPlays: Int,
    val busiestDayTopLine: String,
    val busiestDayArtworkUrl: String,
    val busiestDayVideoId: String,
    val busiestDaySongTitle: String,
    val topArtistVideoId: String,
    val topArtistSongTitle: String,
    val topArtistAltVideoId: String,
    val topArtistAltSongTitle: String,
    val dayPlays: Map<String, Int>,
    val topArtists: List<RealArtist>,
    val topTracks: List<RealTrack>,
    val months: List<RealMonth>,
    val artByUrl: Map<String, ImageBitmap>,
    val availableClips: Set<String>,
    val bundleTracks: List<BundleTrack>,
    val resolvedStreamUrls: Map<String, String> = emptyMap(),
    val streamHeadersByUrl: Map<String, Map<String, String>> = emptyMap(),
) {
    val allCovers: List<ImageBitmap> by lazy { artByUrl.values.toList() }

    val peakHourFormatted: String by lazy {
        when {
            peakHour == 0 -> "12 AM"
            peakHour < 12 -> "$peakHour AM"
            peakHour == 12 -> "12 PM"
            else -> "${peakHour - 12} PM"
        }
    }

    /** 1:1 port of FlashbackController.desiredClip(for:ms:) in FlashbackApp.swift */
    fun desiredClip(slideId: String, slideMs: Double): Pair<String, String>? {
        fun pick(vid: String, title: String): Pair<String, String>? {
            if (vid.isEmpty() || vid !in availableClips) return null
            return vid to title
        }
        return when (slideId) {
            "minutes" -> topTracks.getOrNull(1)?.let { pick(it.ytVideoId, it.title) }
            "busiest" -> pick(busiestDayVideoId, busiestDaySongTitle)
            "clock" -> topTracks.getOrNull(2)?.let { pick(it.ytVideoId, it.title) }
            "artistReveal" -> pick(topArtistVideoId, topArtistSongTitle)
            "topArtists" -> pick(topArtistAltVideoId, topArtistAltSongTitle)
                ?: pick(topArtistVideoId, topArtistSongTitle)
            "songReveal" -> topTracks.firstOrNull()?.let { pick(it.ytVideoId, it.title) }
            "topSongs" -> topTracks.getOrNull(3)?.let { pick(it.ytVideoId, it.title) }
                ?: topTracks.firstOrNull()?.let { pick(it.ytVideoId, it.title) }
            "months" -> {
                val mos = months.take(4)
                if (mos.isEmpty()) return null
                val baseAngle = (slideMs / 1000.0) * 1.05
                var bestIdx = 0
                var bestZ = -2.0
                for (i in mos.indices) {
                    val a = i * (2.0 * PI / mos.size) - baseAngle
                    val z = cos(a)
                    if (z > bestZ) { bestZ = z; bestIdx = i }
                }
                val m = mos[bestIdx]
                pick(m.ytVideoId, m.topTrack)
            }
            "discovery" -> topTracks.getOrNull(4)?.let { pick(it.ytVideoId, it.title) }
            "summary" -> topTracks.firstOrNull()?.let { pick(it.ytVideoId, it.title) }
            else -> null
        }
    }

    fun coverForUrl(url: String?, fallbackIndex: Int = 0): ImageBitmap? {
        if (!url.isNullOrEmpty()) artByUrl[url]?.let { return it }
        val list = allCovers
        if (list.isEmpty()) return null
        return list[((fallbackIndex % list.size) + list.size) % list.size]
    }

    companion object {
        suspend fun fromMooziacDatabase(
            context: Context,
            db: app.mooziac.core.data.MooziacDatabase,
            streamResolver: app.mooziac.core.stream.StreamResolver? = null,
        ): RealListeningStats {
            val cal = java.util.Calendar.getInstance()
            val year = cal.get(java.util.Calendar.YEAR)
            val yearStart = java.util.Calendar.getInstance().apply {
                set(year, java.util.Calendar.JANUARY, 1, 0, 0, 0)
                set(java.util.Calendar.MILLISECOND, 0)
            }.timeInMillis

            val dayFmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
            val labelFmt = java.text.SimpleDateFormat("MMM d", java.util.Locale.US)
            val ymFmt = java.text.SimpleDateFormat("yyyy-MM", java.util.Locale.US)
            val mLabelFmt = java.text.SimpleDateFormat("MMM", java.util.Locale.US)

            val hours = IntArray(24)
            val dayPlays = HashMap<String, Int>()
            val dayTop = HashMap<String, Triple<String, String, String>>()
            val trackMap = HashMap<String, Triple<String, String, Pair<String, Int>>>()
            val artistMap = HashMap<String, Triple<String, MutableSet<String>, Pair<String, Int>>>()
            val artistVid = HashMap<String, Pair<String, String>>()
            val monthPlays = HashMap<String, Int>()
            val monthTop = HashMap<String, Triple<String, String, Pair<String, String>>>()
            var totalPlays = 0
            var totalSec = 0L

            fun query(sql: String, args: Array<String>?) {
                db.readableDatabase.rawQuery(sql, args).use { c ->
                    while (c.moveToNext()) {
                        val id = c.getString(0).orEmpty()
                        val title = c.getString(1).orEmpty().ifBlank { continue }
                        val rawArtist = c.getString(2).orEmpty().ifBlank { "Unknown Artist" }
                        val art = c.getString(3).orEmpty()
                        val dur = c.getInt(4).coerceAtLeast(0).let { if (it == 0) 210 else it }
                        val ts = c.getLong(5).takeIf { it > 0L } ?: System.currentTimeMillis()
                        val d = java.util.Date(ts)

                        totalPlays++
                        totalSec += dur.toLong()
                        cal.time = d
                        hours[cal.get(java.util.Calendar.HOUR_OF_DAY).coerceIn(0, 23)]++

                        val dayKey = dayFmt.format(d)
                        dayPlays[dayKey] = (dayPlays[dayKey] ?: 0) + 1
                        if (dayKey !in dayTop) dayTop[dayKey] = Triple(title, art, id)

                        val ym = ymFmt.format(d)
                        monthPlays[ym] = (monthPlays[ym] ?: 0) + 1
                        if (ym !in monthTop) monthTop[ym] = Triple(title, rawArtist, art to id)

                        val prevT = trackMap[id]
                        if (prevT == null) trackMap[id] = Triple(title, rawArtist, art to 1)
                        else trackMap[id] = Triple(prevT.first, prevT.second, prevT.third.first.ifBlank { art } to (prevT.third.second + 1))

                        val primary = rawArtist.split(",", "&", "feat.", "ft.", " x ", ignoreCase = true)
                            .firstOrNull()?.trim().orEmpty().ifBlank { rawArtist }
                        val prevA = artistMap[primary]
                        if (prevA == null) {
                            artistMap[primary] = Triple(art, mutableSetOf(id), title to 1)
                            artistVid[primary] = id to title
                        } else {
                            prevA.second.add(id)
                            artistMap[primary] = Triple(prevA.first.ifBlank { art }, prevA.second, prevA.third.first to (prevA.third.second + 1))
                        }
                    }
                }
            }

            query(
                """
                SELECT t.id, t.title, t.artist, t.artwork_url, t.duration_sec, h.played_at
                FROM history h JOIN tracks t ON t.id = h.track_id
                WHERE h.is_video = 0 AND h.played_at >= ?
                ORDER BY h.played_at DESC LIMIT 3000
                """.trimIndent(),
                arrayOf(yearStart.toString()),
            )
            if (totalPlays == 0) {
                query(
                    """
                    SELECT t.id, t.title, t.artist, t.artwork_url, t.duration_sec, COALESCE(h.played_at, t.updated_at)
                    FROM tracks t LEFT JOIN history h ON h.track_id = t.id AND h.is_video = 0
                    WHERE h.track_id IS NOT NULL OR (t.is_liked = 1 AND t.is_video = 0)
                    LIMIT 1200
                    """.trimIndent(),
                    null,
                )
            }

            val artByUrl = LinkedHashMap<String, ImageBitmap>()
            val uniqueUrls = LinkedHashSet<String>()
            val topTracks = trackMap.entries.sortedByDescending { it.value.third.second }.take(10).mapIndexed { i, e ->
                if (e.value.third.first.isNotBlank()) uniqueUrls.add(e.value.third.first)
                RealTrack(i + 1, e.value.first, e.value.second, e.value.third.second, e.value.third.first, e.key)
            }
            val topArtists = artistMap.entries.sortedByDescending { it.value.third.second }.take(8).mapIndexed { i, e ->
                if (e.value.first.isNotBlank()) uniqueUrls.add(e.value.first)
                val plays = e.value.third.second
                val share = if (totalPlays > 0) (plays * 100f / totalPlays) else 0f
                RealArtist(i + 1, e.key, plays, e.value.first, artistVid[e.key]?.first.orEmpty(), null, e.value.second.size, share, e.value.third.first)
            }
            val months = monthPlays.entries.sortedBy { it.key }.map { (ym, plays) ->
                val d = runCatching { ymFmt.parse(ym) }.getOrNull() ?: java.util.Date()
                val mt = monthTop[ym]
                if (!mt?.third?.first.isNullOrBlank()) uniqueUrls.add(mt!!.third.first)
                RealMonth(ym, mLabelFmt.format(d), plays, mt?.first.orEmpty(), mt?.second.orEmpty(), mt?.third?.first.orEmpty(), mt?.third?.second.orEmpty())
            }

            // Decode cached covers from disk if present; fetch missing ones cleanly
            val artDir = java.io.File(context.applicationContext.filesDir, "replay2026/art").apply { mkdirs() }
            uniqueUrls.take(18).forEach { url ->
                val key = url.hashCode().toUInt().toString(16)
                val file = java.io.File(artDir, "$key.jpg")
                if (!file.exists()) {
                    runCatching {
                        java.net.URL(url).openStream().use { inp ->
                            val bmp = BitmapFactory.decodeStream(inp)
                            if (bmp != null) {
                                java.io.FileOutputStream(file).use { out -> bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, out) }
                                artByUrl[url] = bmp.asImageBitmap()
                            }
                        }
                    }
                } else {
                    runCatching { BitmapFactory.decodeFile(file.absolutePath)?.asImageBitmap() }?.getOrNull()?.let { artByUrl[url] = it }
                }
            }

            val busiestEntry = dayPlays.entries.maxByOrNull { it.value }
            val busiestKey = busiestEntry?.key ?: dayFmt.format(java.util.Date())
            val busiestDate = runCatching { dayFmt.parse(busiestKey) }.getOrNull() ?: java.util.Date()
            val bTop = dayTop[busiestKey]

            var peakHour = 0
            for (h in 1..23) if (hours[h] > hours[peakHour]) peakHour = h
            val hSum = hours.sum().coerceAtLeast(1)
            val aftPct = ((12..17).sumOf { hours[it] } * 100) / hSum
            val nightPct = ((22..23).sumOf { hours[it] } + (0..3).sumOf { hours[it] }) * 100 / hSum
            val mornPct = ((5..11).sumOf { hours[it] } * 100) / hSum

            // Resolve real playable YouTube audio URLs in parallel via native InnerTube StreamResolver (ZERO local server needed!)
            val liveBundle = ArrayList<BundleTrack>()
            val resolvedMap = LinkedHashMap<String, String>()
            val headersMap = HashMap<String, Map<String, String>>()
            val available = HashSet<String>()

            if (streamResolver != null) {
                val candidateIds = LinkedHashSet<String>()
                topTracks.forEach { if (it.ytVideoId.length == 11) candidateIds.add(it.ytVideoId) }
                bTop?.third?.let { if (it.length == 11) candidateIds.add(it) }
                topArtists.forEach { if (it.ytVideoId.length == 11) candidateIds.add(it.ytVideoId) }
                months.forEach { if (it.ytVideoId.length == 11) candidateIds.add(it.ytVideoId) }
                val targets = candidateIds.take(8)
                android.util.Log.i("MooziacReplay", "resolving ${targets.size} tracks: $targets")

                val results = kotlinx.coroutines.coroutineScope {
                    targets.map { vid ->
                        async {
                            vid to runCatching {
                                kotlinx.coroutines.withTimeoutOrNull(12_000L) {
                                    streamResolver.resolve(vid, preferVideo = false)
                                }
                            }.onFailure { err ->
                                android.util.Log.w("MooziacReplay", "resolve failed vid=$vid err=${err.message}")
                            }.getOrNull()
                        }
                    }.map { it.await() }
                }

                results.forEachIndexed { idx, (vid, resolved) ->
                    val streamUrl = resolved?.url?.takeIf { it.isNotBlank() } ?: run {
                        android.util.Log.w("MooziacReplay", "resolve empty vid=$vid")
                        return@forEachIndexed
                    }
                    resolvedMap[vid] = streamUrl
                    headersMap[streamUrl] = resolved.headers
                    available.add(vid)
                    val matchTrack = topTracks.firstOrNull { it.ytVideoId == vid }
                    liveBundle.add(
                        BundleTrack(
                            id = idx,
                            title = matchTrack?.title ?: vid,
                            artist = matchTrack?.artist.orEmpty(),
                            audioAsset = streamUrl,
                            coverBitmap = artByUrl[matchTrack?.artworkUrl] ?: artByUrl.values.elementAtOrNull(idx % artByUrl.size.coerceAtLeast(1)),
                        ),
                    )
                }
                android.util.Log.i("MooziacReplay", "resolved ${resolvedMap.size}/${targets.size} playable streams")
            }

            return RealListeningStats(
                spanLabel = "$year REPLAY",
                totalPlays = totalPlays,
                totalMinutes = (totalSec / 60L).toInt().coerceAtLeast(if (totalPlays > 0) 1 else 0),
                totalHours = (totalSec / 3600L).toInt(),
                activeDays = dayPlays.size.coerceAtLeast(if (totalPlays > 0) 1 else 0),
                streakDays = minOf(dayPlays.size, 14).coerceAtLeast(if (totalPlays > 0) 1 else 0),
                uniqueTracks = trackMap.size,
                uniqueArtists = artistMap.size,
                discoveryPct = if (totalPlays > 0) ((trackMap.size * 100) / totalPlays).coerceIn(10, 95) else 0,
                hourlyPlays = hours.toList(),
                peakHour = peakHour,
                peakHourPlays = hours[peakHour],
                afternoonPct = aftPct,
                lateNightPct = nightPct,
                morningPct = mornPct,
                busiestDayRaw = busiestKey,
                busiestDayLabel = labelFmt.format(busiestDate),
                busiestDayPlays = busiestEntry?.value ?: 0,
                busiestDayTopLine = bTop?.first.orEmpty(),
                busiestDayArtworkUrl = bTop?.second.orEmpty(),
                busiestDayVideoId = bTop?.third.orEmpty(),
                busiestDaySongTitle = bTop?.first.orEmpty(),
                topArtistVideoId = topArtists.firstOrNull()?.ytVideoId.orEmpty(),
                topArtistSongTitle = topArtists.firstOrNull()?.topSong.orEmpty(),
                topArtistAltVideoId = topTracks.getOrNull(1)?.ytVideoId.orEmpty(),
                topArtistAltSongTitle = topTracks.getOrNull(1)?.title.orEmpty(),
                dayPlays = dayPlays,
                topArtists = topArtists,
                topTracks = topTracks,
                months = months,
                artByUrl = artByUrl,
                availableClips = available,
                bundleTracks = liveBundle,
                resolvedStreamUrls = resolvedMap,
                streamHeadersByUrl = headersMap,
            )
        }

        fun loadFromAssets(context: Context): RealListeningStats {
            val raw = context.assets.open("real_stats.json").bufferedReader().use { it.readText() }
            val j = JSONObject(raw)

            val hoursArr = j.getJSONArray("hourlyPlays")
            val hours = List(hoursArr.length()) { hoursArr.getInt(it) }

            val dayObj = j.getJSONObject("dayPlays")
            val dayMap = HashMap<String, Int>(dayObj.length())
            dayObj.keys().forEach { k -> dayMap[k] = dayObj.getInt(k) }

            val artistsArr = j.getJSONArray("topArtists")
            val artists = List(artistsArr.length()) { i ->
                val o = artistsArr.getJSONObject(i)
                val photoFile = o.optString("artistPhotoFile", "")
                val photoBmp = if (photoFile.isNotEmpty()) {
                    runCatching { context.assets.open(photoFile).use { BitmapFactory.decodeStream(it)?.asImageBitmap() } }.getOrNull()
                } else null
                val uniqRaw = o.optInt("uniqueSongs", 0)
                val playsVal = o.getInt("plays")
                RealArtist(
                    rank = o.getInt("rank"),
                    name = o.getString("name"),
                    plays = playsVal,
                    artworkUrl = o.optString("artworkUrl", ""),
                    ytVideoId = o.optString("ytVideoId", ""),
                    photoBitmap = photoBmp,
                    uniqueSongs = if (uniqRaw > playsVal) playsVal else uniqRaw,
                    sharePct = o.optDouble("sharePct", 0.0).toFloat(),
                    topSong = o.optString("topSong", ""),
                )
            }

            val tracksArr = j.getJSONArray("topTracks")
            val tracks = List(tracksArr.length()) { i ->
                val o = tracksArr.getJSONObject(i)
                RealTrack(o.getInt("rank"), o.getString("title"), o.optString("artist", ""), o.getInt("plays"), o.optString("artworkUrl", ""), o.optString("ytVideoId", ""))
            }

            val monthsArr = j.getJSONArray("months")
            val months = List(monthsArr.length()) { i ->
                val o = monthsArr.getJSONObject(i)
                RealMonth(o.getString("ym"), o.getString("label"), o.getInt("plays"), o.optString("topTrack", ""), o.optString("topArtist", ""), o.optString("artworkUrl", ""), o.optString("ytVideoId", ""))
            }

            val artMapObj = j.optJSONObject("artMap")
            val artByUrl = LinkedHashMap<String, ImageBitmap>()
            val decoded = HashMap<String, ImageBitmap>()
            if (artMapObj != null) {
                artMapObj.keys().forEach { url ->
                    val fname = artMapObj.getString(url)
                    val bmp = decoded.getOrPut(fname) {
                        context.assets.open(fname).use { BitmapFactory.decodeStream(it).asImageBitmap() }
                    }
                    artByUrl[url] = bmp
                }
            }

            val clipArr = j.optJSONArray("availableClips")
            val availableClips = HashSet<String>()
            if (clipArr != null) {
                for (i in 0 until clipArr.length()) availableClips.add(clipArr.getString(i))
            }

            val bundleArr = j.optJSONArray("bundleTracks")
            val bundleTracks = if (bundleArr != null) {
                List(bundleArr.length()) { i ->
                    val o = bundleArr.getJSONObject(i)
                    val coverName = o.optString("cover", "")
                    val bmp = if (coverName.isNotEmpty()) {
                        runCatching { context.assets.open(coverName).use { BitmapFactory.decodeStream(it).asImageBitmap() } }.getOrNull()
                    } else null
                    BundleTrack(o.getInt("id"), o.getString("title"), o.getString("artist"), o.getString("audio"), bmp)
                }
            } else emptyList()

            return RealListeningStats(
                spanLabel = j.getString("spanLabel"),
                totalPlays = j.getInt("totalPlays"),
                totalMinutes = j.getInt("totalMinutes"),
                totalHours = j.getInt("totalHours"),
                activeDays = j.getInt("activeDays"),
                streakDays = j.getInt("streakDays"),
                uniqueTracks = j.getInt("uniqueTracks"),
                uniqueArtists = j.getInt("uniqueArtists"),
                discoveryPct = j.getInt("discoveryPct"),
                hourlyPlays = hours,
                peakHour = j.getInt("peakHour"),
                peakHourPlays = j.getInt("peakHourPlays"),
                afternoonPct = j.getInt("afternoonPct"),
                lateNightPct = j.getInt("lateNightPct"),
                morningPct = j.getInt("morningPct"),
                busiestDayRaw = j.getString("busiestDayRaw"),
                busiestDayLabel = j.getString("busiestDayLabel"),
                busiestDayPlays = j.getInt("busiestDayPlays"),
                busiestDayTopLine = j.getString("busiestDayTopLine"),
                busiestDayArtworkUrl = j.optString("busiestDayArtworkUrl", ""),
                busiestDayVideoId = j.optString("busiestDayVideoId", ""),
                busiestDaySongTitle = j.optString("busiestDaySongTitle", ""),
                topArtistVideoId = j.optString("topArtistVideoId", ""),
                topArtistSongTitle = j.optString("topArtistSongTitle", ""),
                topArtistAltVideoId = j.optString("topArtistAltVideoId", ""),
                topArtistAltSongTitle = j.optString("topArtistAltSongTitle", ""),
                dayPlays = dayMap,
                topArtists = artists,
                topTracks = tracks,
                months = months,
                artByUrl = artByUrl,
                availableClips = availableClips,
                bundleTracks = bundleTracks,
            )
        }
    }
}
