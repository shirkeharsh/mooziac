package app.mooziac.core.youtube

import app.mooziac.core.data.MooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.WatchEndpoint.WatchEndpointMusicSupportedConfigs.WatchEndpointMusicConfig.Companion.MUSIC_VIDEO_TYPE_ATV
import app.mooziac.innertube.models.WatchEndpoint.WatchEndpointMusicSupportedConfigs.WatchEndpointMusicConfig.Companion.MUSIC_VIDEO_TYPE_OMV
import app.mooziac.innertube.models.WatchEndpoint.WatchEndpointMusicSupportedConfigs.WatchEndpointMusicConfig.Companion.MUSIC_VIDEO_TYPE_UGC
import kotlin.math.abs

internal fun MooziacTrack.hasOwnVideo() = !isLocal && id.isNotBlank() &&
    (musicVideoType == MUSIC_VIDEO_TYPE_OMV || musicVideoType == MUSIC_VIDEO_TYPE_UGC)

internal fun isAudioOnlyType(type: String?) = type == MUSIC_VIDEO_TYPE_ATV

internal suspend fun findMusicVideos(query: String): List<SongItem> =
    YouTube.search(query, YouTube.SearchFilter.FILTER_VIDEO).getOrNull()?.items.orEmpty()
        .filterIsInstance<SongItem>().filter { it.musicVideoType != MUSIC_VIDEO_TYPE_ATV && it.id.isNotBlank() }
        .distinctBy { it.id }

// Previews only affect ordering. Actual plays leave the shelf while alternatives exist.
internal fun freshMusicVideos(
    videos: List<SongItem>, seen: Set<String>, recentlyPlayed: List<String>,
): List<SongItem> {
    val played = recentlyPlayed.toHashSet()
    val unplayed = videos.filterNot { it.id in played }
    if (unplayed.isNotEmpty()) return freshFirst(unplayed, seen) { it.id }
    // The database returns newest first. Reuse the oldest play first if the feed repeats.
    return videos.sortedByDescending { recentlyPlayed.indexOf(it.id) }
}

// An actual music video already has the right picture and timing. Only search for
// a counterpart when the playing item does not identify one itself.
internal suspend fun inlineVideoId(
    track: MooziacTrack, search: suspend (String) -> List<SongItem> = ::findMusicVideos,
): String? {
    if (track.isLocal || track.id.isBlank()) return null
    if (track.hasOwnVideo()) return track.id
    val results = search("${track.title} ${track.artist}")
    return matchingVideo(track, results)?.id
}

private val label = Regex("""\s*[(\[]\s*(?:official\s+)?(?:music video|video|audio|visualizer)\s*[)\]]\s*$""",
    RegexOption.IGNORE_CASE)
private val separators = Regex("""[^\p{L}\p{N}\p{M}]+""")
private fun String.normalized() = lowercase().replace(separators, " ").trim()

internal fun matchingVideo(track: MooziacTrack, results: List<SongItem>): SongItem? {
    if (track.isLocal) return null
    if (!isAudioOnlyType(track.musicVideoType)) {
        results.firstOrNull { it.id == track.id && !isAudioOnlyType(it.musicVideoType) }?.let { return it }
    }
    val artist = track.artist.substringBefore(", ").normalized()
    val title = track.title.replace(label, "").normalized()
    if (artist.isBlank() || title.isBlank() || track.durationSec <= 0) return null
    // Do not substitute a live performance, cover or different edit for the music clock.
    return results.filter { item ->
        val name = item.title.replace(label, "").normalized()
        item.id.isNotBlank() && item.id != track.id && !isAudioOnlyType(item.musicVideoType) &&
            (name == title || name == "$artist $title") &&
            item.artists.any { it.name.normalized().removeSuffix(" vevo") == artist || it.name.normalized() == "${artist}vevo" } &&
            item.duration?.let { abs(it - track.durationSec) <= 3 } == true
    }.minWithOrNull(compareBy<SongItem> { it.musicVideoType != MUSIC_VIDEO_TYPE_OMV }
        .thenBy { abs((it.duration ?: 0) - track.durationSec) })
}
