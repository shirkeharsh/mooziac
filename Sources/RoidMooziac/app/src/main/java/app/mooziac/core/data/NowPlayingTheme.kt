package app.mooziac.core.data

enum class NowPlayingTheme(val id: String, val title: String) {
    DEFAULT("default", "Adaptive"),
    FULL_ARTWORK("full_artwork", "Full Artwork"),
    JOURNAL_DOODLE("journal_doodle", "Journal Doodle"),
    COLLAGE_CUTOUT("collage_cutout", "Collage Cutout"),
    CLOUDY_SKY("cloudy_sky", "Cloudy Sky"),
    FILM_GRAIN("film_grain", "Film Grain"),
    VINTAGE_BW("vintage_bw", "Vintage B&W");

    companion object {
        fun fromId(id: String?): NowPlayingTheme = entries.firstOrNull { it.id == id } ?: FULL_ARTWORK
    }
}
