package app.mooziac.core.youtube

import app.mooziac.core.data.MooziacTrack
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.pages.HomePage

// Music often returns separate audio and music-video IDs for the same recording.
// Keep meaningful version names such as Live, Acoustic and Remix.
private val uploadLabel = Regex(
    """\s*[(\[]\s*(?:official\s+)?(?:audio|music video|video|lyric[s]? video|lyrics)\s*[)\]]\s*$""",
    RegexOption.IGNORE_CASE,
)
private val whitespace = Regex("""\s+""")

private fun recording(title: String, artist: String): Pair<String, String>? {
    if (artist.isBlank()) return null
    val name = title.replace(uploadLabel, "").trim().lowercase().replace(whitespace, " ")
    return name to artist.trim().lowercase().replace(whitespace, " ")
}

/** Keep the earliest ranked copy, and let callers retain the original shelf key while filtering. */
internal fun uniqueMusicRows(
    sections: List<HomePage.Section>,
    exclude: List<MooziacTrack> = emptyList(),
): List<Pair<HomePage.Section, List<YTItem>>> {
    val excludedIds = exclude.mapTo(HashSet()) { it.id }
    val ids = excludedIds.toMutableSet()
    val recordings = exclude.mapNotNullTo(HashSet()) { recording(it.title, it.artist) }
    return sections.mapNotNull { section ->
        val items = section.items.distinctBy { it::class to it.id }.filter { item ->
            if (item !is SongItem) return@filter true
            // A ranked row must still show the chart when its songs also occur in recommendations.
            if (section.ranked) return@filter item.id !in excludedIds
            if (!ids.add(item.id)) return@filter false
            val key = recording(item.title, item.artists.joinToString(", ") { it.name })
            key == null || recordings.add(key)
        }
        if (items.isEmpty()) null else section to items
    }
}
