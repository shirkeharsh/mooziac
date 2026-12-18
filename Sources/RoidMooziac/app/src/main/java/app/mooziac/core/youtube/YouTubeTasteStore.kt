package app.mooziac.core.youtube

import android.content.Context
import app.mooziac.core.data.MooziacTrack
import app.mooziac.innertube.YtVideoItem
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * On-device "learn what I watch" profile for the YouTube feed.
 *
 * Every video watched is remembered (most recent first). A watch counts as "engaged" once the user has
 * actually watched a good part of it, and a Like boosts it further. From that history we derive:
 *  - seed videos whose "Up next" lists are used to build the For You feed,
 *  - channel and title-keyword affinity used to rank candidates,
 *  - the set of already-watched ids, so the feed does not keep serving the same videos.
 */
class YouTubeTasteStore(context: Context, val recording: () -> Boolean = { true }) {

    data class Watch(
        val id: String,
        val title: String,
        val channel: String,
        val durationSec: Int,
        val timestampMs: Long,
        val engaged: Boolean = false,
        val liked: Boolean = false,
        val disliked: Boolean = false,
        val hidden: Boolean = false,
        val positionMs: Long = 0L,
    )

    private class Profile(val channels: Map<String, Double>, val keywords: Map<String, Double>)

    private val file = File(context.applicationContext.filesDir, "yt_taste.json")
    private val lock = Any()
    private val entries = ArrayList<Watch>()
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var saveJob: Job? = null

    @Volatile
    var revision: Int = 0
        private set

    private var cachedProfile: Profile? = null
    private var cachedProfileRevision = -1

    init {
        load()
    }

    val hasHistory: Boolean get() = synchronized(lock) { entries.any { !it.hidden } }

    fun recordWatch(track: MooziacTrack) {
        if (!recording() || track.isLocal || track.id.isBlank()) return
        synchronized(lock) {
            val existing = entries.firstOrNull { it.id == track.id }
            entries.removeAll { it.id == track.id }
            entries.add(
                0,
                Watch(
                    id = track.id,
                    title = track.title,
                    channel = track.artist,
                    durationSec = track.durationSec,
                    timestampMs = System.currentTimeMillis(),
                    engaged = existing?.engaged ?: false,
                    liked = existing?.liked ?: track.isLiked,
                    disliked = existing?.disliked ?: false,
                    positionMs = existing?.takeUnless { it.hidden }?.positionMs ?: 0L,
                ),
            )
            while (entries.size > MAX_ENTRIES) entries.removeAt(entries.lastIndex)
            revision++
        }
        scheduleSave()
    }

    // Checkpoint in playback time, independent from likes and recommendation weights.
    fun checkpoint(id: String, positionMs: Long, durationMs: Long, force: Boolean = false) {
        if (!recording() || durationMs <= 0L) return
        val resume = resumePoint(positionMs, durationMs)
        synchronized(lock) {
            val index = entries.indexOfFirst { it.id == id && !it.hidden }
            if (index < 0) return
            val watch = entries[index]
            if (resume == watch.positionMs) return
            if (!force && resume > 0 && resume / 5000 == watch.positionMs / 5000) return
            entries[index] = watch.copy(positionMs = resume, durationSec = (durationMs / 1000).toInt())
        }
        scheduleSave()
    }

    internal fun unfinished() = synchronized(lock) {
        entries.filter { !it.hidden && !it.disliked && it.positionMs > 0 }
    }

    fun markEngaged(id: String) {
        if (recording()) update(id) { it.copy(engaged = true) }
    }

    fun resetPreferences() {
        synchronized(lock) {
            entries.replaceAll { it.copy(liked = false, disliked = false, engaged = false) }
            revision++
        }
        scheduleSave()
    }

    fun markLiked(id: String, liked: Boolean) = update(id) {
        it.copy(liked = liked, disliked = if (liked) false else it.disliked, engaged = it.engaged || liked)
    }

    fun markDisliked(id: String, disliked: Boolean) = update(id) {
        it.copy(disliked = disliked, liked = if (disliked) false else it.liked)
    }

    private fun update(id: String, transform: (Watch) -> Watch) {
        var changed = false
        synchronized(lock) {
            val i = entries.indexOfFirst { it.id == id }
            if (i >= 0) {
                val next = transform(entries[i])
                if (next != entries[i]) {
                    entries[i] = next
                    revision++
                    changed = true
                }
            }
        }
        if (changed) scheduleSave()
    }

    fun removeHistory(id: String?) {
        synchronized(lock) {
            // Keep explicit feedback independent from the list of recent plays.
            for (i in entries.indices.reversed()) {
                val watch = entries[i]
                if (id != null && watch.id != id) continue
                if (watch.liked || watch.disliked) entries[i] = watch.copy(hidden = true, engaged = false)
                else entries.removeAt(i)
            }
            revision++
        }
        scheduleSave()
    }

    fun recentWatches(limit: Int): List<Watch> = synchronized(lock) { entries.filterNot { it.hidden }.take(limit) }

    fun watchedIds(): Set<String> = synchronized(lock) { entries.filterNot { it.hidden }.mapTo(HashSet()) { it.id } }

    /**
     * Seeds for recommendations: newest first, engaged/liked watches preferred, and at most two seeds per channel
     * so one binge does not make the whole feed a single channel.
     */
    fun seeds(max: Int): List<Watch> {
        val recent = recentWatches(40)
        val perChannel = HashMap<String, Int>()
        val picked = ArrayList<Watch>()
        // First pass: engaged or liked watches, then fill with the rest so brand-new users still get a seed.
        for (pass in 0..1) {
            for (w in recent) {
                if (picked.size >= max) break
                if (w.disliked) continue
                if (picked.any { it.id == w.id }) continue
                if (pass == 0 && !(w.engaged || w.liked) && picked.isNotEmpty()) continue
                val key = w.channel.lowercase()
                if ((perChannel[key] ?: 0) >= 2) continue
                perChannel[key] = (perChannel[key] ?: 0) + 1
                picked += w
            }
        }
        // Keep newest-first ordering so the most recent watch has the most influence.
        return picked.sortedByDescending { it.timestampMs }
    }

    /** Positive and negative preference affinity for a candidate. */
    fun affinity(item: YtVideoItem): Double {
        val profile = profile()
        var score = 0.0
        profile.channels[item.channelName.lowercase()]?.let { score += it.coerceIn(-1.5, 1.5) * 0.6 }
        val tokens = tokenize(item.title)
        if (tokens.isNotEmpty()) {
            var hit = 0.0
            for (t in tokens) profile.keywords[t]?.let { hit += it }
            score += (hit / 3.0).coerceIn(-1.0, 1.0) * 0.5
        }
        return score
    }

    private fun profile(): Profile {
        synchronized(lock) {
            cachedProfile?.let { if (cachedProfileRevision == revision) return it }
            val channels = HashMap<String, Double>()
            val keywords = HashMap<String, Double>()
            entries.take(PROFILE_WINDOW).forEachIndexed { index, w ->
                val base = when {
                    w.disliked -> -1.6
                    w.liked -> 1.6
                    w.engaged -> 1.0
                    else -> 0.35
                }
                val weight = base * Math.pow(0.93, index.toDouble())
                if (w.channel.isNotBlank()) {
                    val key = w.channel.lowercase()
                    channels[key] = (channels[key] ?: 0.0) + weight
                }
                for (t in tokenize(w.title).distinct()) {
                    keywords[t] = (keywords[t] ?: 0.0) + weight
                }
            }
            return Profile(channels, keywords).also {
                cachedProfile = it
                cachedProfileRevision = revision
            }
        }
    }

    private fun tokenize(text: String): List<String> =
        text.lowercase()
            .split(SPLIT)
            .filter { it.length >= 3 && it !in STOPWORDS && !it.all { c -> c.isDigit() } }

    private fun scheduleSave() {
        saveJob?.cancel()
        saveJob = ioScope.launch {
            delay(800L)
            val snapshot = synchronized(lock) { entries.toList() }
            runCatching {
                val arr = JSONArray()
                snapshot.forEach { w ->
                    arr.put(
                        JSONObject()
                            .put("id", w.id)
                            .put("title", w.title)
                            .put("channel", w.channel)
                            .put("dur", w.durationSec)
                            .put("positionMs", w.positionMs)
                            .put("ts", w.timestampMs)
                            .put("engaged", w.engaged)
                            .put("liked", w.liked)
                            .put("disliked", w.disliked)
                            .put("hidden", w.hidden),
                    )
                }
                file.writeText(arr.toString())
            }
        }
    }

    private fun load() {
        runCatching {
            if (!file.exists()) return
            val arr = JSONArray(file.readText())
            synchronized(lock) {
                for (i in 0 until arr.length()) {
                    val o = arr.getJSONObject(i)
                    entries += Watch(
                        id = o.getString("id"),
                        title = o.optString("title"),
                        channel = o.optString("channel"),
                        durationSec = o.optInt("dur"),
                        positionMs = o.optLong("positionMs"),
                        timestampMs = o.optLong("ts"),
                        engaged = o.optBoolean("engaged"),
                        liked = o.optBoolean("liked"),
                        disliked = o.optBoolean("disliked"),
                        hidden = o.optBoolean("hidden"),
                    )
                }
                revision++
            }
        }
    }

    private companion object {
        const val MAX_ENTRIES = 300
        const val PROFILE_WINDOW = 60
        val SPLIT = Regex("[^\\p{L}\\p{N}]+")
        val STOPWORDS = setOf(
            "the", "and", "for", "with", "from", "this", "that", "you", "your", "official", "video", "videos",
            "music", "full", "new", "how", "what", "why", "are", "was", "have", "has", "not", "but", "all", "can",
            "will", "about", "into", "out", "get", "its", "our", "their", "more", "most", "best", "top", "part",
            "episode", "feat", "live", "lyrics", "audio", "trailer", "review", "hindi", "english",
        )
    }
}

internal fun resumePoint(positionMs: Long, durationMs: Long): Long =
    if (positionMs >= 5000 && positionMs < durationMs * 0.95 && durationMs - positionMs > 5000) positionMs else 0L
