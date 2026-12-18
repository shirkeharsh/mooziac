package app.mooziac.core.youtube

import androidx.compose.runtime.mutableStateOf
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.WatchEndpoint
import app.mooziac.innertube.pages.HomePage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.security.MessageDigest

/** Shared stale-while-refreshing state for the Music Home page and its section continuations. */
class YouTubeMusicHomeState internal constructor(internal val previews: PreviewHistory) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val cache = LinkedHashMap<String, CacheEntry>()
    private val consumedContinuations = mutableSetOf<String>()
    private var activeCacheKey: String? = null
    private var refreshJob: Job? = null
    private var moreJob: Job? = null

    val page = mutableStateOf<HomePage?>(null)
    val isLoading = mutableStateOf(true)
    val isRefreshing = mutableStateOf(false)
    val isLoadingMore = mutableStateOf(false)
    val hasMore = mutableStateOf(false)
    val error = mutableStateOf<String?>(null)

    private data class Suggestions(val key: String, val section: HomePage.Section, val loadedAt: Long)
    private var suggestions: Suggestions? = null

    internal val rotationStart = System.currentTimeMillis() / CACHE_TTL_MS
    internal val generation = mutableStateOf(0)

    // Ask Music for its track-specific picks without starting Radio or touching its queue cursor.
    internal suspend fun suggestionsFor(videoId: String): HomePage.Section? {
        val account = currentCacheKey()
        val key = "$account:$videoId"
        suggestions?.takeIf { it.key == key && System.currentTimeMillis() - it.loadedAt < CACHE_TTL_MS }
            ?.let { return it.section }
        val tracks = withContext(Dispatchers.IO) {
            YouTube.next(WatchEndpoint(videoId = videoId, playlistId = "RDAMVM$videoId"))
                .getOrNull()?.items.orEmpty().filterNot { it.id == videoId }
        }
        if (tracks.isEmpty() || account != currentCacheKey()) return null
        val section = HomePage.Section("More like this", null, null, null, tracks)
        suggestions = Suggestions(key, section, System.currentTimeMillis())
        return section
    }

    private data class CacheEntry(val page: HomePage, val savedAtMs: Long)

    /** Shows a fresh cached page immediately, then refreshes it in the background when stale. */
    fun invalidateAccount() {
        refreshJob?.cancel()
        moreJob?.cancel()
        activeCacheKey = null
        cache.clear()
        suggestions = null
        previews.clear()
        page.value = null
    }

    fun ensureLoaded() {
        val key = currentCacheKey()
        if (activeCacheKey != key) {
            refreshJob?.cancel()
            moreJob?.cancel()
            activeCacheKey = key
            consumedContinuations.clear()
            val cached = cache[key]
            page.value = cached?.page
            hasMore.value = cached?.page?.continuation != null
            isLoading.value = cached == null
            isRefreshing.value = false
            isLoadingMore.value = false
            error.value = null
        }

        if (refreshJob?.isActive == true) return
        val cachedAt = cache[key]?.savedAtMs ?: 0L
        if (page.value == null || System.currentTimeMillis() - cachedAt >= CACHE_TTL_MS) {
            refresh()
        }
    }

    fun refresh() {
        val key = currentCacheKey()
        if (refreshJob?.isActive == true && activeCacheKey == key) return
        activeCacheKey = key
        moreJob?.cancel()
        isLoadingMore.value = false
        isLoading.value = page.value == null
        isRefreshing.value = page.value != null
        error.value = null
        refreshJob = scope.launch {
            val result = withContext(Dispatchers.IO) { YouTube.home() }
            if (activeCacheKey != key) return@launch
            result.fold(
                onSuccess = { freshPage ->
                    if (freshPage.sections.isEmpty() && page.value != null) {
                        error.value = "No new music available."
                        return@fold
                    }
                    generation.value++
                    page.value = freshPage
                    hasMore.value = freshPage.continuation != null
                    consumedContinuations.clear()
                    save(key, freshPage)
                    error.value = null
                },
                onFailure = { failure ->
                    error.value = failure.message?.takeIf { it.isNotBlank() } ?: "Could not load Music Home."
                },
            )
            isLoading.value = false
            isRefreshing.value = false
        }
    }

    /** Loads the next server-provided set of homepage sections and appends unseen sections in order. */
    fun loadMore() {
        val key = activeCacheKey ?: currentCacheKey().also { activeCacheKey = it }
        if (refreshJob?.isActive == true || isLoadingMore.value || activeCacheKey != currentCacheKey()) return
        val token = page.value?.continuation ?: run {
            hasMore.value = false
            return
        }
        if (!consumedContinuations.add(token)) {
            page.value = page.value?.copy(continuation = null)
            hasMore.value = false
            return
        }

        error.value = null
        isLoadingMore.value = true
        moreJob = scope.launch {
            val result = withContext(Dispatchers.IO) { YouTube.home(continuation = token) }
            if (activeCacheKey != key) return@launch
            result.fold(
                onSuccess = { nextPage ->
                    val current = page.value
                    if (current != null) {
                        val existing = current.sections.mapTo(HashSet()) { it.stableKey }
                        val appended = nextPage.sections.filter { existing.add(it.stableKey) }
                        val nextToken = nextPage.continuation?.takeIf {
                            it != token && it !in consumedContinuations
                        }
                        val merged = current.copy(
                            sections = current.sections + appended,
                            continuation = nextToken,
                        )
                        page.value = merged
                        hasMore.value = nextToken != null
                        cache[key] = CacheEntry(merged, cache[key]?.savedAtMs ?: 0L)
                    }
                    error.value = null
                },
                onFailure = { failure ->
                    error.value = failure.message?.takeIf { it.isNotBlank() } ?: "Could not load more sections."
                    // Keep the same continuation available for the visible Retry action.
                    consumedContinuations.remove(token)
                },
            )
            isLoadingMore.value = false
        }
    }

    private fun save(key: String, value: HomePage) {
        cache[key] = CacheEntry(value, System.currentTimeMillis())
        while (cache.size > MAX_CACHED_SESSIONS) cache.remove(cache.keys.first())
    }

    private fun currentCacheKey(): String {
        val cookieHash = YouTube.cookie.orEmpty().takeIf { it.isNotBlank() }?.let(::sha256).orEmpty()
        val visitorHash = YouTube.visitorData.orEmpty().takeIf { it.isNotBlank() }?.let(::sha256).orEmpty()
        val syncHash = YouTube.dataSyncId.orEmpty().takeIf { it.isNotBlank() }?.let(::sha256).orEmpty()
        return "${YouTube.locale.gl}:${YouTube.locale.hl}:$cookieHash:$visitorHash:$syncHash"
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
