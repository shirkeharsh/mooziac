package app.mooziac.core.data

enum class NowPlayingTheme(val id: String, val title: String) {
    FULL_ARTWORK("full_artwork", "Full Artwork"),
    APPLE_MUSIC("apple_music", "Apple Music"),
    SPOTIFY("spotify", "Spotify"),
    CD("cd", "CD");

    companion object {
        fun fromId(id: String?): NowPlayingTheme = when (id) {
            "full_artwork" -> FULL_ARTWORK
            "apple_music" -> APPLE_MUSIC
            "spotify" -> SPOTIFY
            "cd", "default", "journal_doodle", "collage_cutout",
            "cloudy_sky", "film_grain", "vintage_bw" -> CD
            else -> FULL_ARTWORK
        }
    }
}

enum class CdStyle(val id: String, val title: String) {
    ADAPTIVE("default", "Adaptive"),
    JOURNAL_DOODLE("journal_doodle", "Journal Doodle"),
    COLLAGE_CUTOUT("collage_cutout", "Collage Cutout"),
    CLOUDY_SKY("cloudy_sky", "Cloudy Sky"),
    FILM_GRAIN("film_grain", "Film Grain"),
    VINTAGE_BW("vintage_bw", "Vintage B&W");

    companion object {
        fun fromId(id: String?): CdStyle = entries.firstOrNull { it.id == id } ?: ADAPTIVE
    }
}
