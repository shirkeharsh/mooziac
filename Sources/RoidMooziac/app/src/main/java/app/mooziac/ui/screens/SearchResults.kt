package app.mooziac.ui.screens

import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.withContext

internal enum class SearchCategory(
    val label: String,
    val ytFilter: YouTube.SearchFilter?,
) {
    SONGS("Songs", YouTube.SearchFilter.FILTER_SONG),
    VIDEOS("Music videos", YouTube.SearchFilter.FILTER_VIDEO),
    ALBUMS("Albums", YouTube.SearchFilter.FILTER_ALBUM),
    ARTISTS("Artists", YouTube.SearchFilter.FILTER_ARTIST),
    PLAYLISTS("Playlists", YouTube.SearchFilter.FILTER_COMMUNITY_PLAYLIST),
    EXPLORE("Explore", null),
}

private fun YTItem.category() = when (this) {
    is SongItem -> if (isVideoSong) SearchCategory.VIDEOS else SearchCategory.SONGS
    is AlbumItem -> SearchCategory.ALBUMS
    is ArtistItem -> SearchCategory.ARTISTS
    is PlaylistItem -> SearchCategory.PLAYLISTS
    is BrowseItem -> SearchCategory.EXPLORE
}

internal data class SearchSection(
    val category: SearchCategory,
    val rows: List<YTItem>,
    val continuation: String? = null,
    val canExpand: Boolean = category.ytFilter != null,
    val loading: Boolean = false,
)

internal fun groupSearchResults(items: List<YTItem>) = items.groupBy { it.category() }
    .map { (kind, rows) -> SearchSection(kind, rows.distinctBy { it.id }) }

internal suspend fun searchSections(query: String): List<SearchSection> = withContext(Dispatchers.IO) {
    // Mirror LastWave's song search: run unfiltered summary and dedicated FILTER_SONG in parallel
    // so Songs is never incomplete when mixed search only returns an Artist card or video-only top hit.
    val summaryDeferred = async { YouTube.searchSummary(query).getOrNull()?.summaries.orEmpty().flatMap { it.items } }
    val songsDeferred = async { YouTube.search(query, YouTube.SearchFilter.FILTER_SONG).getOrNull() }

    val summarySections = groupSearchResults(summaryDeferred.await())
    val songsPage = songsDeferred.await()

    if (summarySections.isNotEmpty()) {
        val songRows = songsPage?.items.orEmpty()
        if (songRows.isEmpty()) return@withContext summarySections

        val existingIdx = summarySections.indexOfFirst { it.category == SearchCategory.SONGS }
        if (existingIdx >= 0) {
            val existing = summarySections[existingIdx]
            val mergedRows = (existing.rows + songRows).distinctBy { it.id }
            return@withContext summarySections.toMutableList().apply {
                set(
                    existingIdx,
                    existing.copy(
                        rows = mergedRows,
                        continuation = songsPage?.continuation ?: existing.continuation,
                        canExpand = songsPage?.continuation != null || existing.canExpand,
                    ),
                )
            }
        }
        return@withContext listOf(
            SearchSection(
                SearchCategory.SONGS,
                songRows.distinctBy { it.id },
                songsPage?.continuation,
                songsPage?.continuation != null,
            ),
        ) + summarySections
    }

    // Some accounts only return results for filtered queries.
    val filtered = SearchCategory.entries.mapNotNull { category ->
        if (category == SearchCategory.SONGS && songsPage != null && songsPage.items.isNotEmpty()) {
            return@mapNotNull async {
                SearchSection(
                    category,
                    songsPage.items.distinctBy { it.id },
                    songsPage.continuation,
                    songsPage.continuation != null,
                )
            }
        }
        val filter = category.ytFilter ?: return@mapNotNull null
        async {
            val page = YouTube.search(query, filter).getOrNull() ?: return@async null
            if (page.items.isEmpty()) return@async null
            SearchSection(category, page.items.distinctBy { it.id }, page.continuation, page.continuation != null)
        }
    }.awaitAll().filterNotNull()

    if (filtered.isNotEmpty()) return@withContext filtered

    // Final backup: plain HTTP JSON query to standard YouTube (WEB client) when WEB_REMIX is empty.
    val fallbackSongs = YouTube.searchWebFallback(query).getOrNull().orEmpty().distinctBy { it.id }
    if (fallbackSongs.isNotEmpty()) {
        listOf(SearchSection(SearchCategory.SONGS, fallbackSongs, continuation = null, canExpand = false))
    } else {
        emptyList()
    }
}

// Mixed search sometimes returns artists and audio alone. Publish those immediately
// and fill the missing shelf from the dedicated video filter without losing loaded pages.
internal fun addVideoShelf(sections: List<SearchSection>, videos: List<SongItem>): List<SearchSection> {
    if (sections.any { it.category == SearchCategory.VIDEOS }) return sections
    val results = videos.distinctBy { it.id }.take(4)
    if (results.isEmpty()) return sections
    val afterSongs = sections.indexOfFirst { it.category == SearchCategory.SONGS } + 1
    return sections.toMutableList().apply {
        add(if (afterSongs > 0) afterSongs else minOf(1, size), SearchSection(SearchCategory.VIDEOS, results))
    }
}

private val MATCH_BRACKETS = Regex("""\s*[\(\[][^)\]]*[\)\]]""")
private val MATCH_NOISE = Regex("""(?i)\b(official\s*(music\s*)?video|official\s*audio|lyric(s)?\s*video|hd|4k|full\s*song|video|audio)\b""")

private fun normalizedMatchTitle(raw: String): String =
    raw.replace(MATCH_BRACKETS, " ")
        .replace(MATCH_NOISE, " ")
        .lowercase()
        .filter { it.isLetterOrDigit() || it == ' ' }
        .replace(Regex("""\s+"""), " ")
        .trim()

/** Matches a song row to its corresponding music video in [videos] so Search shows one unified row. */
internal fun matchVideoForSong(song: SongItem, videos: List<SongItem>): SongItem? {
    val songTitle = normalizedMatchTitle(song.title)
    if (songTitle.isBlank()) return null
    val songArtist = song.artists.firstOrNull()?.name?.lowercase()?.trim().orEmpty()
    val songDur = song.duration ?: 0
    return videos.firstOrNull { vid ->
        if (vid.id == song.id) return@firstOrNull true
        val vidTitle = normalizedMatchTitle(vid.title)
        if (vidTitle.isBlank()) return@firstOrNull false
        val titleMatches = vidTitle == songTitle || vidTitle.contains(songTitle) || songTitle.contains(vidTitle)
        if (!titleMatches) return@firstOrNull false
        val vidArtist = vid.artists.firstOrNull()?.name?.lowercase()?.trim().orEmpty()
        val artistMatches = songArtist.isNotBlank() && vidArtist.isNotBlank() &&
            (vidArtist.contains(songArtist) || songArtist.contains(vidArtist))
        val durMatches = songDur > 0 && (vid.duration ?: 0) > 0 && kotlin.math.abs((vid.duration ?: 0) - songDur) <= 10
        artistMatches || durMatches
    }
}
