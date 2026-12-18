package app.mooziac.core.youtube

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.mutableStateOf
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.sync.AccountSync
import app.mooziac.core.sync.SyncGroup
import app.mooziac.innertube.WebKind
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.YtFeedChip
import app.mooziac.innertube.YtVideoFeed
import app.mooziac.innertube.YtVideoItem
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Lives in AppGraph (not in the composable), so the YouTube feed, the scroll position, the open tab and the
 * search survive leaving the screen (Settings, switching Music <-> YouTube, rotating) instead of reloading
 * from scratch every time. Loads run in their own scope so they finish even if the screen is gone.
 *
 * The For You tab is personalised on-device from [YouTubeTasteStore]: "Up next" lists of what was watched
 * recently + YouTube's own feed, ranked by channel/keyword affinity, with already-watched videos removed.
 */
class YouTubeFeedState internal constructor(
    private val taste: YouTubeTasteStore,
    private val db: MooziacDatabase,
    internal val previews: PreviewHistory,
    private val library: VideoLibrary,
    private val account: AccountSync,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    // ---- UI state (read from the composable) ----
    internal val focusSearch = mutableStateOf(false)

    internal fun requestSearch() {
        if (activeTab.value == TAB_SHORTS) loadTab(TAB_FOR_YOU)
        focusSearch.value = true
    }

    internal val filter = mutableStateOf(VideoFilter())
    internal val problem = mutableStateOf<String?>(null)
    internal fun localTab(label: String) = label in setOf(RESUME, LIKED, LATER, TAB_HISTORY, SAVED) || label.startsWith("List · ")
    val query = mutableStateOf("")
    val activeSearch = mutableStateOf<String?>(null)
    val activeTab = mutableStateOf(TAB_FOR_YOU)
    val feedChips = mutableStateOf<List<YtFeedChip>>(emptyList())
    val videos = mutableStateOf<List<YtVideoItem>>(emptyList())
    val isLoading = mutableStateOf(true)
    val isRefreshing = mutableStateOf(false)
    val isLoadingMore = mutableStateOf(false)
    val hasMore = mutableStateOf(false)
    val shortsFeedGeneration = mutableStateOf(0)
    val listState = LazyListState()

    // ---- internal state ----
    private var continuation: String? = null
    private var activeBrowseId = BROWSE_HOME
    private var activeChipToken: String? = null
    private var forYouSeeds: List<YouTubeTasteStore.Watch> = emptyList()
    private var seedCursor = 0
    private var lastLoadedAtMs = 0L
    private var builtAtTasteRevision = -1
    private var fetchJob: Job? = null
    private var searchJob: Job? = null
    private var moreJob: Job? = null
    private var shortsPersonalizationJob: Job? = null

    private class Snapshot(
        val videos: List<YtVideoItem>,
        val continuation: String?,
        val seeds: List<YouTubeTasteStore.Watch>,
        val seedCursor: Int,
        val loadedAtMs: Long,
    )

    private val tabCache = HashMap<String, Snapshot>()

    // Home previews must never change the open YouTube tab, search or pagination cursor.
    internal val homePreview = mutableStateOf<List<HomeVideo>?>(null)
    internal val previewError = mutableStateOf(false)
    internal val noNewPreviews = mutableStateOf(false)
    private var retryPage = false

    internal fun retryHomePreview() {
        if (retryPage) moreHomeVideos() else loadHomePreview(force = true)
    }
    internal val previewCursor = mutableStateOf(PreviewCursor())
    private val usedTokens = mutableSetOf<String>()
    private var previewJob: Job? = null
    private var previewLoadedAt = 0L

    internal val previewRefreshing = mutableStateOf(false)
    internal val previewGeneration = mutableStateOf(0)

    internal fun loadHomePreview(force: Boolean = false, newVisit: Boolean = false) {
        val now = System.currentTimeMillis()
        val current = homePreview.value
        val cachedPreview = now - previewLoadedAt in 0 until PREVIEW_TTL_MS
        if (!force && cachedPreview && noNewPreviews.value && current.isNullOrEmpty()) return
        if (!force && !current.isNullOrEmpty()) {
            if (newVisit) {
                // Playback outside Home may have completed or advanced a resume card.
                val remaining = selectHomeVideos(
                    current.filter { it.subscription }.map { it.video },
                    current.filter { !it.subscription && it.resumeMs == 0L }.map { it.video },
                    taste.watchedIds(), taste.unfinished(), previews.snapshot(),
                )
                if (remaining.isNotEmpty()) {
                    noNewPreviews.value = false
                    homePreview.value = remaining
                    previewGeneration.value++
                    if (cachedPreview) return
                }
            } else if (cachedPreview) return
            if (cachedPreview && noNewPreviews.value) return
        }
        if (previewRefreshing.value) return
        previewJob?.cancel()
        val cached = tabCache[TAB_FOR_YOU]?.takeIf { !force && now - it.loadedAtMs < TAB_CACHE_TTL_MS }
        val signedIn = !YouTube.cookie.isNullOrBlank()
        previewError.value = false
        retryPage = false
        previewRefreshing.value = true
        previewJob = scope.launch {
            val subscriptions = async(Dispatchers.IO) {
                if (signedIn) YouTube.ytFeed("FEsubscriptions").getOrNull() else null
            }
            val feed = withContext(Dispatchers.IO) {
                cached?.let { YtVideoFeed(it.videos, continuation = it.continuation) }
                    ?: YouTube.ytFeed(BROWSE_HOME).getOrNull()
            }
            val subs = subscriptions.await()
            val tokens = mutableSetOf<String>()
            var fallbackFailed = false
            var cursor = PreviewCursor(subs?.continuation, feed?.continuation)
            var cards = selectHomeVideos(subs?.videos.orEmpty(), feed?.videos.orEmpty(),
                taste.watchedIds(), taste.unfinished(), previews.snapshot())
            // A signed-in feed often starts with exactly the same page after a restart.
            // Bound the continuation work even if the server repeats a token.
            for (attempt in 1..2) {
                if (cards.isNotEmpty() || !cursor.hasMore) break
                val (next, updated) = nextPreviews(cursor, tokens)
                if (updated == cursor) break
                cards = next
                cursor = updated
            }
            if (cards.isEmpty()) {
                val seed = rotatingPick(taste.seeds(6), now / PREVIEW_TTL_MS + previewGeneration.value)
                val related = seed?.let { withContext(Dispatchers.IO) { relatedOf(it.id) } }.orEmpty()
                cards = selectHomeVideos(emptyList(), related, taste.watchedIds(), shown = previews.snapshot())
                if (cards.isEmpty()) {
                    val topic = seed?.channel.orEmpty().ifBlank { "popular videos today" }
                    val fallback = withContext(Dispatchers.IO) { YouTube.ytSearch(topic).getOrNull() }
                    fallbackFailed = fallback == null
                    cards = selectHomeVideos(emptyList(), fallback?.videos.orEmpty(), taste.watchedIds(),
                        shown = previews.snapshot())
                    cursor = PreviewCursor(recommended = fallback?.continuation, search = topic)
                } else cursor = PreviewCursor()
            }
            // A swipe could have settled while a network request was outstanding.
            val fresh = cards.filterNot { it.video.id in previews }
            noNewPreviews.value = fresh.isEmpty() && !fallbackFailed
            if (fresh.isNotEmpty()) {
                usedTokens.clear()
                usedTokens.addAll(tokens)
                previewCursor.value = cursor
                homePreview.value = fresh
                previewGeneration.value++
                previewLoadedAt = System.currentTimeMillis()
            } else {
                previewError.value = fallbackFailed
                if (!fallbackFailed) previewLoadedAt = System.currentTimeMillis()
                if (current == null) homePreview.value = emptyList()
            }
            previewRefreshing.value = false
        }
    }

    private suspend fun nextPreviews(cursor: PreviewCursor, tokens: MutableSet<String>) = coroutineScope {
        val subs = async(Dispatchers.IO) {
            cursor.subscriptions?.let { YouTube.ytFeed(continuation = it).getOrNull() }
        }
        val feed = withContext(Dispatchers.IO) {
            cursor.recommended?.let {
                if (cursor.search != null) YouTube.ytSearch(cursor.search, continuation = it).getOrNull()
                else YouTube.ytFeed(continuation = it).getOrNull()
            }
        }
        val subscriptions = subs.await()
        fun advance(token: String?, page: YtVideoFeed?): String? {
            if (token == null || page == null) return token
            tokens.add(token)
            return page.continuation?.takeUnless { it.isBlank() || it in tokens }
        }
        val cards = selectHomeVideos(subscriptions?.videos.orEmpty(), feed?.videos.orEmpty(),
            taste.watchedIds(), shown = previews.snapshot())
        cards to cursor.copy(
            subscriptions = advance(cursor.subscriptions, subscriptions),
            recommended = advance(cursor.recommended, feed),
        )
    }

    internal fun moreHomeVideos() {
        val cursor = previewCursor.value
        if (previewJob?.isActive == true || !cursor.hasMore) return
        previewError.value = false
        previewJob = scope.launch {
            val (next, updated) = nextPreviews(cursor, usedTokens)
            val current = homePreview.value.orEmpty()
            val seen = current.mapTo(HashSet()) { it.video.id }
            homePreview.value = current + next.filter { seen.add(it.video.id) }
            retryPage = updated == cursor
            previewError.value = retryPage
            if (next.isNotEmpty()) noNewPreviews.value = false
            previewCursor.value = updated
        }
    }

    fun invalidateAccount() {
        previewJob?.cancel()
        focusSearch.value = false
        previews.clear()
        noNewPreviews.value = false
        retryPage = false
        previewRefreshing.value = false
        homePreview.value = null
        previewCursor.value = PreviewCursor()
        previewError.value = false
        usedTokens.clear()
        previewLoadedAt = 0L
        fetchJob?.cancel()
        moreJob?.cancel()
        searchJob?.cancel()
        shortsPersonalizationJob?.cancel()
        tabCache.clear()
        activeSearch.value = null
        query.value = ""
        videos.value = emptyList()
        feedChips.value = emptyList()
        activeTab.value = TAB_FOR_YOU
        activeBrowseId = BROWSE_HOME
        activeChipToken = null
        continuation = null
        hasMore.value = false
        isLoadingMore.value = false
        isRefreshing.value = false
        forYouSeeds = emptyList()
        seedCursor = 0
    }

    /** Called when the YouTube screen appears. Only loads if there is nothing to show or the feed is old. */
    fun ensureLoaded() {
        if (activeSearch.value != null) return
        val now = System.currentTimeMillis()
        val busy = fetchJob?.isActive == true
        if (videos.value.isEmpty()) {
            if (!busy) loadTab(activeTab.value, activeBrowseId, activeChipToken, force = true)
        } else if (!busy && now - lastLoadedAtMs > STALE_AFTER_MS) {
            loadTab(activeTab.value, activeBrowseId, activeChipToken, force = true)
        }
    }

    /** Called when the player sheet closes: if the user watched something new, refresh For You so it reflects it. */
    fun onWatchSheetClosed() {
        if (activeSearch.value == null &&
            activeTab.value == TAB_FOR_YOU &&
            taste.revision != builtAtTasteRevision
        ) {
            loadTab(TAB_FOR_YOU, BROWSE_HOME, null, force = true)
        }
    }

    /** Explicit refresh (pull-to-refresh, tapping selected tab, or clicking the YouTube logo). */
    fun refresh() {
        val q = activeSearch.value
        if (q != null) search(q, userRefresh = true) else loadTab(activeTab.value, activeBrowseId, activeChipToken, force = true, userRefresh = true)
    }

    /** Refreshes the YouTube Home ("For You") feed & personalized recommendations. */
    fun refreshHome() {
        query.value = ""
        loadTab(TAB_FOR_YOU, BROWSE_HOME, null, force = true, userRefresh = true)
    }

    fun loadTab(
        label: String,
        browseId: String = BROWSE_HOME,
        chipToken: String? = null,
        force: Boolean = false,
        userRefresh: Boolean = false,
    ) {
        shortsPersonalizationJob?.cancel()
        val changedTab = activeTab.value != label || activeSearch.value != null
        searchJob?.cancel()
        activeSearch.value = null
        activeTab.value = label
        activeBrowseId = browseId
        activeChipToken = chipToken
        moreJob?.cancel()
        isLoadingMore.value = false

        problem.value = null
        if (changedTab) videos.value = emptyList()
        if (!force && !localTab(label)) {
            val snap = tabCache[label]
            if (snap != null && System.currentTimeMillis() - snap.loadedAtMs < TAB_CACHE_TTL_MS) {
                fetchJob?.cancel()
                videos.value = snap.videos
                continuation = snap.continuation
                forYouSeeds = snap.seeds
                seedCursor = snap.seedCursor
                lastLoadedAtMs = snap.loadedAtMs
                isLoading.value = false
                isRefreshing.value = false
                updateHasMore()
                if (changedTab) scope.launch { listState.scrollToItem(0) }
                return
            }
        }

        fetchJob?.cancel()
        if (userRefresh && videos.value.isNotEmpty() && !changedTab) {
            isRefreshing.value = true
        } else {
            isLoading.value = true
        }
        fetchJob = scope.launch {
            val feed = withContext(Dispatchers.IO) {
                fetchTab(label, browseId, chipToken, shuffleOnRefresh = userRefresh, userRefresh = userRefresh)
            }
            if (feed == null) problem.value = if (label == SUBS && YouTube.cookie.isNullOrBlank())
                "Sign in to see your subscriptions" else "Couldn’t load videos"
            if (feed != null) {
                videos.value = feed.videos
                continuation = feed.continuation
                if (label == TAB_SHORTS) shortsFeedGeneration.value++
                if (label == TAB_FOR_YOU && chipToken == null && feed.chips.isNotEmpty()) {
                    feedChips.value = feed.chips.take(8)
                }
                lastLoadedAtMs = System.currentTimeMillis()
                saveSnapshot()
                if (label == TAB_SHORTS) {
                    val generation = shortsFeedGeneration.value
                    val baselineIds = feed.videos.mapTo(HashSet()) { it.id }
                    shortsPersonalizationJob = scope.launch {
                        val additions = withContext(Dispatchers.IO) {
                            fetchShortRecommendations(baselineIds)
                        }
                        if (activeTab.value == TAB_SHORTS &&
                            activeSearch.value == null &&
                            shortsFeedGeneration.value == generation
                        ) {
                            val existing = videos.value.mapTo(HashSet()) { it.id }
                            val fresh = additions.filter { it.id !in existing }
                            if (fresh.isNotEmpty()) {
                                videos.value = videos.value + fresh
                                saveSnapshot()
                                updateHasMore()
                            }
                        }
                    }
                }
                if (changedTab || force) listState.scrollToItem(0)
            } else if (changedTab) {
                videos.value = emptyList()
                continuation = null
            }
            isLoading.value = false
            isRefreshing.value = false
            updateHasMore()
        }
    }

    fun search(q: String, userRefresh: Boolean = false) {
        shortsPersonalizationJob?.cancel()
        val trimmed = q.trim()
        if (trimmed.isBlank()) {
            clearSearch()
            return
        }
        moreJob?.cancel()
        isLoadingMore.value = false
        fetchJob?.cancel()
        problem.value = null
        val options = filter.value
        if (activeSearch.value != trimmed || !userRefresh) videos.value = emptyList()
        activeSearch.value = trimmed
        if (userRefresh && videos.value.isNotEmpty()) {
            isRefreshing.value = true
        } else {
            isLoading.value = videos.value.isEmpty()
        }
        searchJob?.cancel()
        searchJob = scope.launch {
            val res = withContext(Dispatchers.IO) {
                YouTube.ytSearch(trimmed, params = options.params(), kind = options.kind).getOrNull()
            }
            if (res == null) problem.value = "Search unavailable"
            if (activeSearch.value == trimmed) {
                videos.value = res?.videos.orEmpty()
                continuation = res?.continuation
                isLoading.value = false
                isRefreshing.value = false
                updateHasMore()
                listState.scrollToItem(0)
            }
        }
    }

    /** Leaves search and goes back to the tab that was open before (from cache when possible: no reload). */
    fun clearSearch() {
        query.value = ""
        if (activeSearch.value != null) {
            loadTab(activeTab.value, activeBrowseId, activeChipToken, force = false)
        }
    }

    fun loadMore() {
        if (isLoadingMore.value || isLoading.value) return
        val searchQuery = activeSearch.value
        val forYou = searchQuery == null && activeTab.value == TAB_FOR_YOU && activeChipToken == null
        if (continuation == null && !(forYou && seedCursor < forYouSeeds.size)) return

        isLoadingMore.value = true
        val tab = activeTab.value
        moreJob?.cancel()
        moreJob = scope.launch {
            val added = withContext(Dispatchers.IO) {
                val existing = videos.value.mapTo(HashSet()) { it.id }
                var result: List<YtVideoItem> = emptyList()
                var guard = 0
                // Personalised pages first: expand the next seeds' "Up next" lists. If one comes back empty, try the next.
                while (forYou && result.isEmpty() && seedCursor < forYouSeeds.size && guard < 3) {
                    guard++
                    val batch = forYouSeeds.drop(seedCursor).take(2)
                    seedCursor += batch.size
                    val groups = coroutineScope {
                        batch.map { w -> async { w to relatedOf(w.id) } }.awaitAll()
                    }
                    result = rank(emptyList(), groups, taste.watchedIds(), existing)
                }
                if (result.isEmpty()) {
                    val token = continuation
                    if (token != null) {
                        val res = if (searchQuery != null) {
                            YouTube.ytSearch(searchQuery, continuation = token, kind = filter.value.kind).getOrNull()
                        } else if (tab == TAB_SHORTS) {
                            YouTube.ytShorts(continuation = token).getOrNull()
                        } else {
                            YouTube.ytFeed(continuation = token).getOrNull()
                        }
                        if (res != null) {
                            continuation = res.continuation
                            val watched = if (searchQuery == null && tab != TAB_HISTORY && tab != TAB_SAVED) {
                                taste.watchedIds()
                            } else {
                                emptySet()
                            }
                            result = res.videos.filter { it.id !in existing && it.id !in watched }
                        } else {
                            continuation = null
                        }
                    }
                }
                result
            }
            // Ignore the result if the user changed tab/search while this was loading.
            if (activeSearch.value == searchQuery && activeTab.value == tab) {
                if (added.isNotEmpty()) videos.value = (videos.value + added).distinctBy { it.id }
                saveSnapshot()
            }
            isLoadingMore.value = false
            updateHasMore()
        }
    }

    // ---------------------------------------------------------------------------------------------

    private fun updateHasMore() {
        val forYou = activeSearch.value == null && activeTab.value == TAB_FOR_YOU && activeChipToken == null
        hasMore.value = continuation != null || (forYou && seedCursor < forYouSeeds.size)
    }

    private fun saveSnapshot() {
        if (activeSearch.value != null) return
        tabCache[activeTab.value] = Snapshot(
            videos = videos.value,
            continuation = continuation,
            seeds = forYouSeeds,
            seedCursor = seedCursor,
            loadedAtMs = lastLoadedAtMs,
        )
    }

    private suspend fun fetchTab(
        label: String,
        browseId: String,
        chipToken: String?,
        shuffleOnRefresh: Boolean = false,
        userRefresh: Boolean = false,
    ): YtVideoFeed? = when {
        label == SUBS -> if (YouTube.cookie.isNullOrBlank()) null else YouTube.ytFeed("FEsubscriptions").getOrNull()
        label == "Live" -> YouTube.ytSearch("live", params = VideoFilter(WebKind.LIVE).params(), kind = WebKind.LIVE).getOrNull()
        label == RESUME -> YtVideoFeed(taste.unfinished().map { w ->
            YtVideoItem(w.id, w.title, w.channel, durationSec = w.durationSec, thumbnailUrl = ArtworkUrl.highRes("", w.id, 720))
        })
        label == LIKED -> YtVideoFeed((db.fetchLikedVideos() + account.read(SyncGroup.VIDEOS))
            .distinctBy { it.id }.filterNot { it.id in library.options.disliked }.map { it.videoItem() })
        label == TAB_SAVED || label == LATER || label.startsWith("List · ") -> {
            val local = library.library.lists[label.removePrefix("List · ")].orEmpty().map { it.video() }
            val synced = if (label == LATER) account.read(SyncGroup.LATER).map { it.videoItem() } else emptyList()
            YtVideoFeed((local + synced).distinctBy { it.id })
        }
        label == TAB_HISTORY -> historyFeed()
        label == TAB_SHORTS -> buildShorts(userRefresh)
        label == TAB_FOR_YOU && chipToken == null && browseId == BROWSE_HOME -> buildForYou(shuffleOnRefresh)
        else -> {
            var res = when (label) {
                "Tech" -> YouTube.ytSearch("latest tech reviews").getOrNull()
                "Gaming" -> YouTube.ytSearch("gaming highlights").getOrNull()
                "Podcasts" -> YouTube.ytSearch("podcast episode").getOrNull()
                "Music" -> YouTube.ytSearch("official music video").getOrNull()
                else -> YouTube.ytFeed(browseId = browseId, continuation = chipToken).getOrNull()
            }
            if ((res == null || res.videos.isEmpty()) && chipToken == null) {
                val fallback = if (label == "Trending") "trending videos today" else "popular videos today"
                res = YouTube.ytSearch(fallback).getOrNull()
            }
            res
        }
    }

    /**
     * Ranks Shorts with the same persisted taste profile as For You. Previously Shorts bypassed both
     * watch tracking and ranking, so returning to the first card always started from YouTube's raw list.
     */
    private suspend fun buildShorts(userRefresh: Boolean): YtVideoFeed? = coroutineScope {
        val base = YouTube.ytShorts().getOrNull() ?: return@coroutineScope null
        val previousShorts = tabCache[TAB_SHORTS]?.videos
            ?: videos.value.takeIf { activeTab.value == TAB_SHORTS }
            ?: emptyList()
        val oldIds = if (userRefresh) previousShorts.mapTo(HashSet()) { it.id } else emptySet()
        val watched = taste.watchedIds()
        val fresh = rank(
            base = base.videos,
            groups = emptyList(),
            watched = watched,
            exclude = oldIds,
            jitter = if (userRefresh) SHORTS_REFRESH_JITTER else 0.05,
        ).filter { it.id !in watched && it.id !in oldIds }

        // If YouTube returned only videos already shown in this batch, use unseen results before cycling.
        val unseenFallback = rank(
            base = base.videos,
            groups = emptyList(),
            watched = watched,
            exclude = emptySet(),
            jitter = SHORTS_REFRESH_JITTER,
        ).filter { it.id !in watched }
        val output = when {
            fresh.isNotEmpty() -> fresh
            unseenFallback.isNotEmpty() -> unseenFallback
            else -> base.videos.shuffled()
        }
        YtVideoFeed(videos = output, continuation = base.continuation)
    }

    /** Load history-based related Shorts after the base feed is already visible. */
    private suspend fun fetchShortRecommendations(exclude: Set<String>): List<YtVideoItem> = coroutineScope {
        val seeds = taste.seeds(MAX_SEEDS).take(INITIAL_SEEDS)
        val groups = seeds.map { seed -> async(Dispatchers.IO) { seed to relatedOf(seed.id) } }.awaitAll()
            .map { (seed, items) ->
                seed to items.filter { it.durationSec <= SHORT_MAX_DURATION_SEC || it.durationSec == 0 }
            }
        rank(
            base = emptyList(),
            groups = groups,
            watched = taste.watchedIds(),
            exclude = exclude,
            jitter = SHORTS_REFRESH_JITTER,
        ).filter { it.id !in exclude && it.id !in taste.watchedIds() }
    }

    private suspend fun buildForYou(shuffleOnRefresh: Boolean = false): YtVideoFeed? = coroutineScope {
        val revision = taste.revision
        val rawSeeds = taste.seeds(MAX_SEEDS)
        val seeds = if (shuffleOnRefresh && rawSeeds.size > 1) {
            listOf(rawSeeds.first()) + rawSeeds.drop(1).shuffled()
        } else {
            rawSeeds
        }
        val baseJob = async(Dispatchers.IO) { YouTube.ytFeed(BROWSE_HOME).getOrNull() }
        val relatedJobs = seeds.take(INITIAL_SEEDS).map { w ->
            async(Dispatchers.IO) { w to relatedOf(w.id) }
        }
        val base = baseJob.await()
        val groups = relatedJobs.awaitAll()

        forYouSeeds = seeds
        seedCursor = minOf(INITIAL_SEEDS, seeds.size)
        builtAtTasteRevision = revision

        var list = rank(base?.videos.orEmpty(), groups, taste.watchedIds(), emptySet(), jitter = if (shuffleOnRefresh) 0.16 else 0.0)
        if (list.isEmpty()) {
            val q = seeds.firstOrNull()?.channel?.takeIf { it.isNotBlank() } ?: "popular videos today"
            list = YouTube.ytSearch(q).getOrNull()?.videos.orEmpty()
        }
        if (list.isEmpty() && base == null) {
            null
        } else {
            YtVideoFeed(videos = list, chips = base?.chips.orEmpty(), continuation = base?.continuation)
        }
    }

    private suspend fun relatedOf(videoId: String): List<YtVideoItem> =
        YouTube.ytWatch(videoId).getOrNull()?.related.orEmpty()

    private class Candidate(val item: YtVideoItem, var score: Double)

    /**
     * Scores candidates from (a) the "Up next" lists of recently watched videos (newest = strongest),
     * (b) YouTube's own feed, plus channel/keyword affinity. Already watched videos are dropped (or heavily
     * demoted when there is not enough fresh material), and the result is shuffled just enough that the same
     * channel does not take over three slots in a row.
     */
    private fun rank(
        base: List<YtVideoItem>,
        groups: List<Pair<YouTubeTasteStore.Watch, List<YtVideoItem>>>,
        watched: Set<String>,
        exclude: Set<String>,
        jitter: Double = 0.0,
    ): List<YtVideoItem> {
        val map = LinkedHashMap<String, Candidate>()
        fun add(item: YtVideoItem, weight: Double) {
            if (item.id in exclude) return
            val c = map[item.id]
            if (c == null) map[item.id] = Candidate(item, weight) else c.score += weight * 0.5
        }
        groups.forEachIndexed { gi, (watch, items) ->
            val seedWeight = (if (watch.liked) 1.4 else if (watch.engaged) 1.0 else 0.6) / (1.0 + gi * 0.35)
            items.take(16).forEachIndexed { i, item -> add(item, seedWeight * (1.0 - i * 0.045)) }
        }
        base.forEachIndexed { i, item -> add(item, 0.55 * (1.0 - i * 0.012)) }
        for (c in map.values) {
            c.score += taste.affinity(c.item)
            if (jitter > 0.0) c.score += Math.random() * jitter
        }

        val freshCount = map.values.count { it.item.id !in watched }
        val pool = map.values.filter { freshCount < MIN_FRESH_TO_HIDE_WATCHED || it.item.id !in watched }
        pool.forEach { if (it.item.id in watched) it.score -= 1.0 }
        return diversify(pool.sortedByDescending { it.score }.map { it.item }).take(MAX_FEED_SIZE)
    }

    private fun diversify(items: List<YtVideoItem>): List<YtVideoItem> {
        val remaining = items.toMutableList()
        val out = ArrayList<YtVideoItem>(items.size)
        while (remaining.isNotEmpty()) {
            val last = out.lastOrNull()?.channelName
            val prev = out.getOrNull(out.size - 2)?.channelName
            val idx = remaining.indexOfFirst {
                it.channelName.isBlank() || !(it.channelName == last && it.channelName == prev)
            }
            out += remaining.removeAt(if (idx >= 0) idx else 0)
        }
        return out
    }

    private suspend fun historyFeed(): YtVideoFeed {
        val local = taste.recentWatches(100).map { w ->
            YtVideoItem(
                id = w.id,
                title = w.title,
                channelName = w.channel,
                durationSec = w.durationSec,
                durationText = formatSec(w.durationSec),
                thumbnailUrl = "https://i.ytimg.com/vi/${w.id}/hqdefault.jpg",
            )
        }
        val remote = if (!YouTube.cookie.isNullOrBlank()) {
            YouTube.ytFeed(browseId = "FEhistory").getOrNull()?.videos.orEmpty()
        } else emptyList()
        return YtVideoFeed(videos = (local + remote).distinctBy { it.id })
    }

    private fun formatSec(sec: Int): String {
        if (sec <= 0) return ""
        val h = sec / 3600
        val m = (sec % 3600) / 60
        val s = sec % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
    }

    companion object {
        const val TAB_FOR_YOU = "For You"
        const val TAB_SHORTS = "Shorts"
        const val TAB_HISTORY = "History"
        const val TAB_SAVED = "Saved"
        const val BROWSE_HOME = "FEwhat_to_watch"
        internal const val PREVIEW_TTL_MS = 10L * 60_000L
        private const val STALE_AFTER_MS = 45L * 60_000L
        private const val TAB_CACHE_TTL_MS = 20L * 60_000L
        private const val MAX_SEEDS = 8
        private const val INITIAL_SEEDS = 3
        private const val MIN_FRESH_TO_HIDE_WATCHED = 8
        private const val MAX_FEED_SIZE = 60
        private const val SHORT_MAX_DURATION_SEC = 180
        private const val SHORTS_REFRESH_JITTER = 0.22
    }
}


internal data class PreviewCursor(
    val subscriptions: String? = null, val recommended: String? = null, val search: String? = null,
) {
    val hasMore get() = subscriptions != null || recommended != null
}

internal data class HomeVideo(val video: YtVideoItem, val subscription: Boolean = false, val resumeMs: Long = 0L)

internal fun selectHomeVideos(
    subscriptions: List<YtVideoItem>,
    recommended: List<YtVideoItem>,
    watched: Set<String>,
    unfinished: List<YouTubeTasteStore.Watch> = emptyList(),
    shown: Set<String> = emptySet(),
): List<HomeVideo> {
    val resumes = unfinished.filter { it.id !in shown && it.positionMs > 0 && !it.hidden && !it.disliked }.map { watch ->
        HomeVideo(YtVideoItem(watch.id, watch.title, watch.channel, durationSec = watch.durationSec),
            resumeMs = watch.positionMs)
    }
    val skip = resumes.mapTo(shown.toMutableSet()) { it.video.id }
    fun fresh(items: List<YtVideoItem>) = items.filter {
        it.id.isNotBlank() && it.title.isNotBlank() && it.id !in watched && it.id !in skip
    }.distinctBy { it.id }
    val updates = fresh(subscriptions)
    skip.addAll(updates.map { it.id })
    val suggestions = fresh(recommended)
    // Interleave sources, preserving YouTube's ranking within each.
    return buildList {
        for (i in 0 until maxOf(updates.size, resumes.size, suggestions.size)) {
            updates.getOrNull(i)?.let { add(HomeVideo(it, subscription = true)) }
            resumes.getOrNull(i)?.let { add(it) }
            suggestions.getOrNull(i)?.let { add(HomeVideo(it)) }
        }
    }.distinctBy { it.video.id }
}
