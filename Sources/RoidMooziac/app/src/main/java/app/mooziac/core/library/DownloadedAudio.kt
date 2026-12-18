package app.mooziac.core.library

import app.mooziac.core.data.MooziacTrack

data class DownloadedAudio(
    val track: MooziacTrack,
    val bytes: Long,
    val added: Long,
    val filename: String,
) {
    internal fun matchesFile(other: DownloadedAudio?): Boolean =
        other != null && track.isLocal && other.track.isLocal &&
            track.id == other.track.id && track.localUri != null && track.localUri == other.track.localUri &&
            filename == other.filename && added == other.added && bytes == other.bytes
}

enum class DownloadOrder(val label: String) {
    RECENT("Newest"), TITLE("Title"), ARTIST("Artist"), DURATION("Duration")
}

fun List<DownloadedAudio>.sortedSongs(query: String, order: DownloadOrder): List<MooziacTrack> {
    val term = query.trim()
    val matches = filter { it.track.title.contains(term, true) || it.track.artist.contains(term, true) }
    return when (order) {
        DownloadOrder.RECENT -> matches.sortedByDescending { it.added }
        DownloadOrder.TITLE -> matches.sortedBy { it.track.title.lowercase() }
        DownloadOrder.ARTIST -> matches.sortedBy { it.track.artist.lowercase() }
        DownloadOrder.DURATION -> matches.sortedByDescending { it.track.durationSec }
    }.map { it.track }
}

internal fun isDownloadFolder(path: String?, legacyFolder: String?): Boolean {
    if (path == null) return false
    return if (legacyFolder == null) path == "Music/Mooziac/"
    else path.substringBeforeLast('/', "") == legacyFolder
}
