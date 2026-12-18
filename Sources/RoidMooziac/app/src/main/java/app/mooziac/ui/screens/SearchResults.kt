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
    // One mixed search preserves the service's relevance ordering.
    val sections = groupSearchResults(YouTube.searchSummary(query).getOrNull()?.summaries.orEmpty().flatMap { it.items })
    if (sections.isNotEmpty()) return@withContext sections
    // Some accounts only return results for filtered queries.
    SearchCategory.entries.mapNotNull { category ->
        val filter = category.ytFilter ?: return@mapNotNull null
        async {
            val page = YouTube.search(query, filter).getOrNull() ?: return@async null
            if (page.items.isEmpty()) return@async null
            SearchSection(category, page.items.distinctBy { it.id }, page.continuation, page.continuation != null)
        }
    }.awaitAll().filterNotNull()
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
