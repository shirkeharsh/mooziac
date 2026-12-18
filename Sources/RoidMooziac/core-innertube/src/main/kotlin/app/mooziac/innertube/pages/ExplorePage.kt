package app.mooziac.innertube.pages

/** Dynamic sections returned by YouTube Music's FEmusic_explore browse endpoint. */
data class ExplorePage(
    val sections: List<HomePage.Section>,
    val continuation: String? = null,
)
