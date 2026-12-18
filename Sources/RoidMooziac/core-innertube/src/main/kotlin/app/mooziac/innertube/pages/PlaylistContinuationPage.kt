package app.mooziac.innertube.pages

import app.mooziac.innertube.models.SongItem

data class PlaylistContinuationPage(
    val songs: List<SongItem>,
    val continuation: String?,
)
