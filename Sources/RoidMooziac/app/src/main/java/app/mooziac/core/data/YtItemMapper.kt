package app.mooziac.core.data

import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem

fun SongItem.toMooziacTrack(): MooziacTrack = MooziacTrack(
    id = id,
    title = title,
    artist = artists.joinToString(", ") { it.name }.ifBlank { "YouTube Music" },
    album = album?.name.orEmpty(),
    artworkUrl = ArtworkUrl.highRes(thumbnail, id, sizePx = 1080),
    durationSec = duration ?: 0,
    isLocal = false,
    musicVideoType = musicVideoType,
    primaryArtist = artists.firstOrNull { it.name.isNotBlank() },
)

fun YTItem.toSongOrNull(): MooziacTrack? = (this as? SongItem)?.toMooziacTrack()

fun YtVideoItem.toMooziacTrack(): MooziacTrack = MooziacTrack(
    id = id,
    title = title,
    artist = channelName.ifBlank { "YouTube" },
    album = "",
    artworkUrl = thumbnailUrl.ifBlank { "https://i.ytimg.com/vi/$id/hqdefault.jpg" },
    durationSec = durationSec,
    isLocal = false,
)
