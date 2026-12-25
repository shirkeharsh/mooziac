package app.mooziac.core.youtube

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.mooziac.core.data.MooziacTrack
import app.mooziac.innertube.WebKind
import app.mooziac.innertube.YtVideoItem
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.net.URI
import java.util.Base64

internal const val SAVED = "Saved"
internal const val LATER = "Watch Later"
internal const val RESUME = "Continue watching"
internal const val LIKED = "Liked videos"
internal const val SUBS = "Subscriptions"
internal val videoTabs = listOf("For You", SUBS, "Shorts", RESUME, "History", SAVED, LATER, LIKED,
    "Live", "Trending", "Music", "Tech", "Gaming", "Podcasts")

@Serializable
internal data class VideoOptions(
    val pauseWatch: Boolean = false, val pauseSearch: Boolean = false,
    val hideShorts: Boolean = false, val hideComments: Boolean = false,
    val hideCounts: Boolean = false, val hideRelated: Boolean = false,
    val focus: Boolean = false, val autoShorts: Boolean = false,
    val wifi: Int = 1080, val mobile: Int = 720,
    val allowHighResCodecs: Boolean = true,
    val hiddenTabs: Set<String> = emptySet(), val searches: List<String> = emptyList(),
    val hidden: Map<String, String> = emptyMap(), val channels: Map<String, String> = emptyMap(),
    val disliked: Set<String> = emptySet(), val shortSpeed: Float = 1f, val shortCaptions: Boolean = false,
    val resume: Boolean = true,
) {
    fun allows(video: YtVideoItem) = video.id !in hidden && video.id !in disliked &&
        channelKey(video) !in channels && "name/${video.channelName.trim().lowercase()}" !in channels
    fun tabs() = videoTabs.filter { it !in hiddenTabs && !(it == "Shorts" && (focus || hideShorts)) }
    fun searched(query: String) = if (pauseSearch || query.isBlank()) this else
        copy(searches = (listOf(query.trim().take(256)) + searches).distinct().take(25))
}

internal fun channelKey(video: YtVideoItem) = video.channelId?.takeIf { it.isNotBlank() }
    ?: "name/${video.channelName.trim().lowercase()}"

@Serializable
internal data class SavedVideo(val id: String, val title: String, val channel: String, val duration: Int,
    val thumbnail: String, val channelId: String? = null) {
    fun video() = YtVideoItem(id, title, channel, channelId, durationSec = duration, thumbnailUrl = thumbnail)
}

internal fun MooziacTrack.videoItem() = YtVideoItem(id, title, artist, durationSec = durationSec, thumbnailUrl = artworkUrl)
internal fun YtVideoItem.saved() = SavedVideo(id, title, channelName, durationSec, thumbnailUrl, channelId)

@Serializable
internal data class VideoLists(val lists: Map<String, List<SavedVideo>> = mapOf(SAVED to emptyList(), LATER to emptyList())) {
    fun toggle(name: String, video: YtVideoItem): VideoLists {
        val old = lists[name].orEmpty()
        val videos = if (old.any { it.id == video.id }) old.filterNot { it.id == video.id }
            else listOf(video.saved()) + old
        return copy(lists = lists + (name to videos))
    }
}

internal class VideoLibrary(context: Context, private val json: Json) {
    private val store = context.getSharedPreferences("video_library", Context.MODE_PRIVATE)
    var options by mutableStateOf(runCatching {
        json.decodeFromString<VideoOptions>(store.getString("options", null)!!)
    }.getOrDefault(VideoOptions()))
        private set
    var library by mutableStateOf(runCatching {
        json.decodeFromString<VideoLists>(store.getString("lists", null)!!)
    }.getOrDefault(VideoLists()))
        private set
    var privateSession by mutableStateOf(false)
    val rememberWatch get() = !privateSession && !options.pauseWatch
    fun update(change: VideoOptions.() -> VideoOptions) {
        options = options.change()
        store.edit().putString("options", json.encodeToString(options)).apply()
    }
    fun edit(change: VideoLists.() -> VideoLists) {
        library = library.change()
        store.edit().putString("lists", json.encodeToString(library)).apply()
    }
    fun rememberSearch(value: String) {
        if (!privateSession && !options.pauseSearch) update { searched(value) }
    }
    fun rate(id: String, dislike: Boolean) = update {
        copy(disliked = if (dislike) disliked + id else disliked - id)
    }
}

internal data class VideoFilter(val kind: WebKind = WebKind.VIDEO, val date: Int = 0,
    val duration: Int = 0, val sort: Int = 0) {
    // WEB search encodes sort and filters as nested protobuf fields.
    fun params(): String? {
        if (this == VideoFilter() || kind == WebKind.SHORT) return null
        val filter = buildList<Int> {
            if (date > 0) addAll(listOf(8, date))
            addAll(listOf(16, when (kind) { WebKind.CHANNEL -> 2; WebKind.PLAYLIST -> 3; else -> 1 }))
            if (duration > 0 && kind == WebKind.VIDEO) addAll(listOf(24, duration))
            if (kind == WebKind.LIVE) addAll(listOf(64, 1))
        }
        val bytes = buildList {
            if (sort > 0) addAll(listOf(8, sort))
            addAll(listOf(18, filter.size))
            addAll(filter)
        }.map { it.toByte() }.toByteArray()
        return Base64.getEncoder().encodeToString(bytes).replace("=", "%3D")
    }
}

internal data class VideoLink(val id: String, val seconds: Long)
internal fun videoLink(text: String): VideoLink? {
    val input = text.trim()
    val uri = runCatching { URI(if ("://" in input) input else "https://$input") }.getOrNull() ?: return null
    if (uri.scheme !in listOf("http", "https")) return null
    val query = uri.rawQuery.orEmpty().split('&').associate { it.substringBefore('=') to it.substringAfter('=', "") }
    val path = uri.path.orEmpty().trim('/').split('/')
    val id = when (uri.host?.lowercase()) {
        "youtu.be" -> path.first()
        "www.youtube.com", "youtube.com", "m.youtube.com", "music.youtube.com" -> when (path.first()) {
            "watch" -> query["v"]
            "shorts", "embed", "live" -> path.getOrNull(1)
            else -> null
        }
        else -> null
    } ?: return null
    if (!Regex("[a-zA-Z0-9_-]{11}").matches(id)) return null
    val time = query["t"] ?: query["start"] ?: ""
    val seconds = Regex("([0-9]{1,7})([hms]?)").findAll(time).sumOf {
        it.groupValues[1].toLong() * when (it.groupValues[2]) { "h" -> 3600L; "m" -> 60L; else -> 1L }
    }
    return VideoLink(id, seconds.coerceAtMost(604800L))
}
