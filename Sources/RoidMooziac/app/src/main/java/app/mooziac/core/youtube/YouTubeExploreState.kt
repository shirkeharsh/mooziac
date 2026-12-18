package app.mooziac.core.youtube

import androidx.compose.runtime.mutableStateOf
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.pages.ChartsPage
import app.mooziac.innertube.pages.HomePage
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.pages.ExplorePage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.security.MessageDigest

/** Shared, cached Explore and Charts data; keeps existing sections visible while refreshing. */
class YouTubeExploreState internal constructor(internal val previews: PreviewHistory) {
    private val rotationStart = System.currentTimeMillis() / CACHE_TTL_MS
    internal val generation = mutableStateOf(0)
    internal val extraVideos = mutableStateOf<List<SongItem>>(emptyList())
    private var videosForGeneration = -1
    internal val podcastEpisodes = mutableStateOf<List<SongItem>>(emptyList())
    private var podcastsForGeneration = -1

    internal suspend fun refreshPodcasts() {
        val version = generation.value
        val key = activeCacheKey ?: return
        if (version == 0 || version == podcastsForGeneration) return
        val episodes = withContext(Dispatchers.IO) {
            YouTube.ytSearch("podcast episode").getOrNull()?.videos.orEmpty()
                .filter { it.id.isNotBlank() && it.title.isNotBlank() }
                .take(10).map { video ->
                    SongItem(
                        id = video.id, title = video.title,
                        artists = listOf(Artist(video.channelName, video.channelId)),
                        duration = video.durationSec, thumbnail = video.thumbnailUrl,
                    )
                }
        }
        if (key != activeCacheKey || version != generation.value) return
        podcastsForGeneration = version
        if (episodes.isNotEmpty()) podcastEpisodes.value = episodes
    }

    internal suspend fun refreshVideos(recentArtists: () -> List<String>) {
        val version = generation.value
        val key = activeCacheKey ?: return
        if (version == 0 || version == videosForGeneration) return
        val songs = page.value?.sections.orEmpty().flatMap { it.items }.filterIsInstance<SongItem>()
        val results = withContext(Dispatchers.IO) {
            val artists = recentArtists().ifEmpty { songs.mapNotNull { it.artists.firstOrNull()?.name } }
                .map { it.substringBefore(", ").trim() }.filter { it.isNotBlank() }.distinct().take(10)
            rotatingPick(artists, rotationStart + version)?.let { findMusicVideos(it) }
        }
        if (key != activeCacheKey || version != generation.value) return
        videosForGeneration = version
        // Keep the rest of the search page to replace played cards without another request.
        if (!results.isNullOrEmpty()) extraVideos.value = results
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val cache = LinkedHashMap<String, CacheEntry>()
    private val consumedExploreTokens = mutableSetOf<String>()
    private val consumedChartTokens = mutableSetOf<String>()
    private var activeCacheKey: String? = null
    private var refreshJob: Job? = null
    private val moodCovers = LinkedHashMap<String, Pair<Long, String>>()
    private val artworkRequests = Semaphore(4)
    private var moreJob: Job? = null

    private val categories = LinkedHashMap<BrowseEndpoint, Pair<Long, List<YTItem>>>()
    val missingRows = mutableStateOf<List<String>>(emptyList())
    val page = mutableStateOf<ExplorePage?>(null)
    val charts = mutableStateOf<ChartsPage?>(null)
    val isLoading = mutableStateOf(true)
    val isRefreshing = mutableStateOf(false)
    val isLoadingMore = mutableStateOf(false)
    val hasMore = mutableStateOf(false)
    val error = mutableStateOf<String?>(null)

    private data class CacheEntry(
        val page: ExplorePage,
        val charts: ChartsPage?,
        val savedAtMs: Long,
    )

    fun invalidateAccount() {
        previews.clear()
        extraVideos.value = emptyList()
        videosForGeneration = -1
        podcastEpisodes.value = emptyList()
        podcastsForGeneration = -1
        generation.value = 0
        refreshJob?.cancel()
        moodCovers.clear()
        moreJob?.cancel()
        activeCacheKey = null
        cache.clear()
        categories.clear()
        missingRows.value = emptyList()
        page.value = null
        charts.value = null
    }

    fun ensureLoaded() {
        val key = currentCacheKey()
        if (activeCacheKey != key) {
            refreshJob?.cancel()
            moodCovers.clear()
            moreJob?.cancel()
            activeCacheKey = key
            extraVideos.value = emptyList()
            videosForGeneration = -1
            podcastEpisodes.value = emptyList()
            podcastsForGeneration = -1
            consumedExploreTokens.clear()
            consumedChartTokens.clear()
            categories.clear()
            missingRows.value = emptyList()
            val cached = cache[key]
            page.value = cached?.page
            charts.value = cached?.charts
            hasMore.value = hasContinuation(cached?.page, cached?.charts)
            isLoading.value = cached == null
            isRefreshing.value = false
            isLoadingMore.value = false
            error.value = null
        }
        if (refreshJob?.isActive == true) return
        val cachedAt = cache[key]?.savedAtMs ?: 0L
        if (page.value == null || System.currentTimeMillis() - cachedAt >= CACHE_TTL_MS) refresh()
    }

    fun refresh() {
        val key = currentCacheKey()
        if (refreshJob?.isActive == true && activeCacheKey == key) return
        activeCacheKey = key
        moreJob?.cancel()
        isLoadingMore.value = false
        isLoading.value = page.value == null && charts.value == null
        isRefreshing.value = page.value != null || charts.value != null
        error.value = null
        refreshJob = scope.launch {
            val (exploreResult, chartsResult, moods) = withContext(Dispatchers.IO) {
                coroutineScope {
                    val explore = async { YouTube.explore() }
                    val charts = async { YouTube.getChartsPage() }
                    val groups = async { YouTube.moodAndGenres().getOrNull().orEmpty() }
                    Triple(explore.await(), charts.await(), groups.await())
                }
            }
            if (activeCacheKey != key) return@launch
            val nextPage = exploreResult.getOrNull()
            val nextCharts = chartsResult.getOrNull()
            val sections = nextPage?.sections?.takeIf { it.isNotEmpty() } ?: page.value?.sections.orEmpty()
            val tiles = moods.flatMap { group ->
                group.items.map { BrowseItem(it.endpoint, it.title, thumbnail = it.thumbnail, accentColor = it.stripeColor) }
            }
            val merged = withMoodTiles(sections, tiles)
            if (merged.isNotEmpty()) {
                page.value = ExplorePage(merged, if (nextPage != null) nextPage.continuation else page.value?.continuation)
                if (nextPage != null) consumedExploreTokens.clear()
            }
            if (!nextCharts?.sections.isNullOrEmpty()) {
                charts.value = nextCharts
                consumedChartTokens.clear()
            }
            missingRows.value = buildList {
                if (merged.none { it.isMoodSection() }) add("Moods & genres")
                if (charts.value?.sections.isNullOrEmpty() && merged.none { it.title.contains("Trending", true) }) {
                    add("Charts & trending")
                }
            }
            if (page.value == null && charts.value == null) {
                error.value = "Check your connection and try again."
            } else if (!nextPage?.sections.isNullOrEmpty() || !nextCharts?.sections.isNullOrEmpty() || tiles.isNotEmpty()) {
                generation.value++
                error.value = null
                save(key, page.value ?: ExplorePage(emptyList()), charts.value)
            }
            hasMore.value = hasContinuation(page.value, charts.value)
            isLoading.value = false
            isRefreshing.value = false
        }
    }

    suspend fun moodArtwork(item: BrowseItem): String? {
        item.thumbnail?.takeIf { it.isNotBlank() }?.let { return it }
        val key = currentCacheKey()
        val cacheId = "$key/${item.id}"
        return artworkRequests.withPermit {
            moodCovers[cacheId]?.let { (time, cover) ->
                if (System.currentTimeMillis() - time < CACHE_TTL_MS) return@withPermit cover
            }
            val cover = findMoodArtwork(item.browseEndpoint) { endpoint ->
                if (key != currentCacheKey()) throw CancellationException("Account changed")
                category(endpoint)
            }
            if (key != currentCacheKey()) return@withPermit null
            if (cover != null) {
                moodCovers[cacheId] = System.currentTimeMillis() to cover
                while (moodCovers.size > 100) moodCovers.remove(moodCovers.keys.first())
            }
            cover
        }
    }

    // The category sheet can be opened repeatedly, including from Search.
    suspend fun category(endpoint: BrowseEndpoint): List<YTItem> {
        val key = currentCacheKey()
        if (activeCacheKey == key) categories[endpoint]?.let { (time, items) ->
            if (System.currentTimeMillis() - time < CACHE_TTL_MS) return items
        }
        val items = withContext(Dispatchers.IO) {
            val result = YouTube.browse(endpoint.browseId, endpoint.params)
            val rows = result.getOrNull()?.items.orEmpty().flatMap { it.items }
            if (rows.isNotEmpty() || YouTube.cookie.isNullOrBlank()) {
                result.getOrThrow()
                rows
            } else {
                YouTube.browse(endpoint.browseId, endpoint.params, setLogin = false).getOrThrow().items.flatMap { it.items }
            }
        }.distinctBy { it::class to it.id }
        if (items.isNotEmpty() && key == activeCacheKey && key == currentCacheKey()) {
            categories[endpoint] = System.currentTimeMillis() to items
            while (categories.size > 24) categories.remove(categories.keys.first())
        }
        return items
    }

    /** Loads Explore sections first, then any remaining chart shelves. */
    fun loadMore() {
        val key = activeCacheKey ?: currentCacheKey().also { activeCacheKey = it }
        if (refreshJob?.isActive == true || isLoadingMore.value || activeCacheKey != currentCacheKey()) return
        val exploreToken = page.value?.continuation
        val chartsToken = charts.value?.continuation
        if (exploreToken == null && chartsToken == null) {
            hasMore.value = false
            return
        }

        val loadExplore = exploreToken != null
        val token = if (loadExplore) exploreToken!! else chartsToken!!
        val consumed = if (loadExplore) consumedExploreTokens else consumedChartTokens
        if (!consumed.add(token)) {
            if (loadExplore) page.value = page.value?.copy(continuation = null)
            else charts.value = charts.value?.copy(continuation = null)
            hasMore.value = hasContinuation(page.value, charts.value)
            return
        }

        error.value = null
        isLoadingMore.value = true
        moreJob = scope.launch {
            if (loadExplore) {
                val result = withContext(Dispatchers.IO) { YouTube.explore(continuation = token) }
                if (activeCacheKey != key) return@launch
                result.fold(
                    onSuccess = { next ->
                        val current = page.value ?: ExplorePage(emptyList())
                        val existing = current.sections.mapTo(HashSet()) { it.stableKey }
                        val appended = next.sections.filter { existing.add(it.stableKey) }
                        val nextToken = next.continuation?.takeIf { it != token && it !in consumedExploreTokens }
                        val merged = current.copy(sections = current.sections + appended, continuation = nextToken)
                        page.value = merged
                        error.value = null
                        hasMore.value = hasContinuation(merged, charts.value)
                        cache[key] = CacheEntry(merged, charts.value, cache[key]?.savedAtMs ?: 0L)
                    },
                    onFailure = { failure ->
                        consumedExploreTokens.remove(token)
                        error.value = failure.message?.takeIf { it.isNotBlank() } ?: "Could not load more Explore sections."
                    },
                )
            } else {
                val result = withContext(Dispatchers.IO) { YouTube.getChartsPage(continuation = token) }
                if (activeCacheKey != key) return@launch
                result.fold(
                    onSuccess = { next ->
                        val current = charts.value ?: ChartsPage(emptyList(), null)
                        val existing = current.sections.mapTo(HashSet()) { chartKey(it) }
                        val appended = next.sections.filter { existing.add(chartKey(it)) }
                        val nextToken = next.continuation?.takeIf { it != token && it !in consumedChartTokens }
                        val merged = current.copy(sections = current.sections + appended, continuation = nextToken)
                        charts.value = merged
                        error.value = null
                        hasMore.value = hasContinuation(page.value, merged)
                        cache[key] = CacheEntry(page.value ?: ExplorePage(emptyList()), merged, cache[key]?.savedAtMs ?: 0L)
                    },
                    onFailure = { failure ->
                        consumedChartTokens.remove(token)
                        error.value = failure.message?.takeIf { it.isNotBlank() } ?: "Could not load more charts."
                    },
                )
            }
            isLoadingMore.value = false
        }
    }

    private fun save(key: String, page: ExplorePage, charts: ChartsPage?) {
        cache[key] = CacheEntry(page, charts, System.currentTimeMillis())
        while (cache.size > MAX_CACHED_SESSIONS) cache.remove(cache.keys.first())
    }

    private fun hasContinuation(page: ExplorePage?, charts: ChartsPage?): Boolean =
        page?.continuation != null || charts?.continuation != null

    private fun chartKey(section: ChartsPage.ChartSection): String =
        "${section.title}|${section.items.take(3).joinToString(",") { it.id }}"

    private fun currentCacheKey(): String {
        fun hash(value: String?): String = value?.takeIf { it.isNotBlank() }?.let(::sha256).orEmpty()
        return "${YouTube.locale.gl}:${YouTube.locale.hl}:${hash(YouTube.cookie)}:${hash(YouTube.visitorData)}:${hash(YouTube.dataSyncId)}"
    }

    private fun sha256(value: String): String = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray())
        .take(12)
        .joinToString("") { byte -> "%02x".format(byte) }

    private companion object {
        const val CACHE_TTL_MS = 20 * 60 * 1000L
        const val MAX_CACHED_SESSIONS = 3
    }
}

// Some categories contain only links to subcategories. Check siblings before
// descending again, and bound the work even on pages with circular navigation.
internal suspend fun findMoodArtwork(
    root: BrowseEndpoint,
    load: suspend (BrowseEndpoint) -> List<YTItem>,
): String? {
    val pending = ArrayDeque<BrowseEndpoint>()
    val seen = mutableSetOf(root.browseId to root.params)
    pending.add(root)
    repeat(12) {
        val endpoint = pending.removeFirstOrNull() ?: return null
        val items = try {
            load(endpoint)
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            return@repeat
        }
        items.firstNotNullOfOrNull { it.thumbnail?.takeIf(String::isNotBlank) }?.let { return it }
        items.filterIsInstance<SongItem>().firstOrNull { it.id.isNotBlank() }?.let {
            return "https://i.ytimg.com/vi/${it.id}/hqdefault.jpg"
        }
        for (child in items.filterIsInstance<BrowseItem>()) {
            val target = child.browseEndpoint
            if (target.browseId.isNotBlank() && seen.add(target.browseId to target.params)) pending.add(target)
        }
    }
    return null
}

internal fun HomePage.Section.isMoodSection() =
    endpoint?.browseId == "FEmusic_moods_and_genres" ||
        title.trim().equals("Moods & genres", true) || title.trim().equals("Moods and genres", true) ||
        (title.contains("mood", true) || title.contains("genre", true)) && items.any { it is BrowseItem }

internal fun withMoodTiles(sections: List<HomePage.Section>, tiles: List<BrowseItem>): List<HomePage.Section> {
    if (tiles.isEmpty()) return sections
    val existing = sections.firstOrNull { it.isMoodSection() }
    val covers = tiles.filterNot { it.thumbnail.isNullOrBlank() }.associateBy { it.id }
    val items = (existing?.items.orEmpty() + tiles).distinctBy { it.id }.map { item ->
        if (item is BrowseItem && item.thumbnail.isNullOrBlank() && item.id in covers)
            item.copy(thumbnail = covers[item.id]?.thumbnail)
        else item
    }
    if (existing != null) return sections.map { if (it === existing) it.copy(items = items) else it }
    val moods = HomePage.Section("Moods & genres", null, null, BrowseEndpoint("FEmusic_moods_and_genres"), items)
    return sections.toMutableList().apply { add(minOf(2, size), moods) }
}
