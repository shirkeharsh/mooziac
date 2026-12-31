package app.mooziac.core.stream

import android.content.Context
import android.net.Uri
import app.mooziac.core.data.AudioQuality
import app.mooziac.core.data.MediaPreferences
import app.mooziac.core.data.isLosslessCodec
import app.mooziac.core.stream.cipher.CipherDeobfuscator
import app.mooziac.core.stream.potoken.PoTokenGenerator
import app.mooziac.core.stream.potoken.PoTokenResult
import app.mooziac.core.stream.sabr.EjsNTransformSolver
import app.mooziac.innertube.NewPipeExtractor
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.YouTubeClient
import app.mooziac.innertube.models.response.PlayerResponse
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import timber.log.Timber
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

data class ResolvedStream(
    val url: String,
    val videoUrl: String? = null,
    val audioMuxUrl: String? = null,
    val mimeType: String,
    val durationSec: Int,
    val loudnessDb: Double? = null,
    val headers: Map<String, String>,
    val videoHeight: Int = 0,
    val availableHeights: List<Int> = emptyList(),
)

/**
 * Clean multi-client YouTube Music & Video stream resolver (zero WebView playback).
 * Uses BotGuard PoToken minter + signatureTimestamp + Cipher/N-Transform + range probe + client rotation.
 */
class StreamResolver(
    context: Context,
    private val httpClient: OkHttpClient,
    private val media: MediaPreferences,
) {

    private val appContext = context.applicationContext
    private val poTokenGenerator = PoTokenGenerator(appContext, httpClient)
    // The audio request already tells us when this ID is itself a music video.
    private val musicVideoTypes = android.util.LruCache<String, String>(80)
    internal fun musicVideoType(id: String): String? = musicVideoTypes.get(id)

    private val headerCache = android.util.LruCache<String, Map<String, String>>(160)
    private val warmScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val sigTimestampMutex = Mutex()

    @Volatile
    var allowHighResCodecs: Boolean = true

    private val hwDecoders: Pair<Boolean, Boolean> by lazy {
        var hasVp9 = false
        var hasAv1 = false
        runCatching {
            val list = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in list) {
                if (info.isEncoder) continue
                val hw = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) info.isHardwareAccelerated
                    else !info.name.startsWith("OMX.google.", ignoreCase = true)
                if (!hw) continue
                for (t in info.supportedTypes) {
                    if (t.equals("video/x-vnd.on2.vp9", ignoreCase = true)) hasVp9 = true
                    if (t.equals("video/av01", ignoreCase = true)) hasAv1 = true
                }
            }
        }
        hasVp9 to hasAv1
    }

    private fun isSupportedVideoCodec(mimeType: String): Boolean {
        val m = mimeType.lowercase()
        if (m.contains("avc1")) return true
        if (!allowHighResCodecs) return false
        val (hasVp9, hasAv1) = hwDecoders
        return (hasVp9 && (m.contains("vp09") || m.contains("vp9"))) ||
            (hasAv1 && m.contains("av01"))
    }

    private data class CacheKey(
        val videoId: String,
        val preferVideo: Boolean,
        val maxHeight: Int,
        val directShortPlayback: Boolean,
        val quality: AudioQuality,
        val pictureOnly: Boolean,
        val highResCodecs: Boolean,
    )

    private class CacheEntry(val stream: ResolvedStream, val expiresAtMs: Long)

    /** Resolved stream URLs stay valid for hours; re-resolving the same video was the main cause of repeat slow starts. */
    private val resolveCache = ConcurrentHashMap<CacheKey, CacheEntry>()
    private val clientExcludedUntil = ConcurrentHashMap<String, Long>()
    private val globalClientFailures = ConcurrentHashMap<String, Int>()
    private val globalClientCooldownUntil = ConcurrentHashMap<String, Long>()
    private val unplayableUntil = ConcurrentHashMap<String, Long>()
    private val inFlight = HashMap<CacheKey, Deferred<ResolvedStream?>>()

    fun clearClientExclusions() {
        clientExcludedUntil.clear()
        globalClientFailures.clear()
        globalClientCooldownUntil.clear()
        unplayableUntil.clear()
    }

    private fun isClientExcluded(videoId: String, clientName: String, nowMs: Long): Boolean {
        val key = "$videoId|$clientName"
        val until = clientExcludedUntil[key] ?: return false
        if (until > nowMs) return true
        clientExcludedUntil.remove(key)
        return false
    }

    private fun isClientCoolingDown(clientName: String, nowMs: Long): Boolean {
        val until = globalClientCooldownUntil[clientName] ?: return false
        if (until > nowMs) return true
        globalClientCooldownUntil.remove(clientName)
        return false
    }

    private fun recordClientSuccess(clientName: String) {
        globalClientFailures.remove(clientName)
        globalClientCooldownUntil.remove(clientName)
    }

    private fun recordClientFailure(clientName: String) {
        val fails = (globalClientFailures[clientName] ?: 0) + 1
        if (fails >= GLOBAL_CLIENT_FAIL_LIMIT) {
            globalClientFailures.remove(clientName)
            globalClientCooldownUntil[clientName] = System.currentTimeMillis() + GLOBAL_CLIENT_COOLDOWN_MS
            Timber.tag(TAG).d("Client %s cooled down after %d consecutive failures", clientName, fails)
        } else {
            globalClientFailures[clientName] = fails
        }
    }

    private fun excludeClient(videoId: String, clientName: String) {
        if (clientExcludedUntil.size > 128) clientExcludedUntil.clear()
        clientExcludedUntil["$videoId|$clientName"] = System.currentTimeMillis() + 10 * 60_000L
    }
    private val inFlightLock = Any()

    @Volatile
    private var cachedSignatureTimestamp: Int? = null

    private val prober by lazy {
        httpClient.newBuilder()
            .callTimeout(PROBE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .build()
    }

    init {
        CipherDeobfuscator.initialize(appContext)
    }

    private val fallbackClients = listOf(
        YouTubeClient.VISIONOS,
        YouTubeClient.WEB_REMIX,
        YouTubeClient.TVHTML5,
        YouTubeClient.TVHTML5_SIMPLY_EMBEDDED_PLAYER,
        YouTubeClient.ANDROID_VR_1_43_32,
        YouTubeClient.ANDROID_VR_1_61_48,
        YouTubeClient.IOS,
        YouTubeClient.ANDROID_CREATOR,
        YouTubeClient.ANDROID_NO_SDK,
        YouTubeClient.WEB,
    )

    // When signed out, prefer PoToken-free native clients ahead of WEB_REMIX / TVHTML5
    // so playback does not stall waiting on BotGuard or web ciphers.
    private val signedOutAudioClients = listOf(
        YouTubeClient.VISIONOS,
        YouTubeClient.ANDROID_VR_1_43_32,
        YouTubeClient.IOS,
        YouTubeClient.ANDROID_VR_1_61_48,
        YouTubeClient.WEB_REMIX,
        YouTubeClient.TVHTML5,
        YouTubeClient.TVHTML5_SIMPLY_EMBEDDED_PLAYER,
        YouTubeClient.ANDROID_CREATOR,
        YouTubeClient.ANDROID_NO_SDK,
        YouTubeClient.WEB,
    )

    // ANDROID_VR hands back direct URLs (no PoToken WebView, no cipher solving), so it is by far the fastest start.
    // The PoToken/cipher based web clients are staggered in behind it as fallbacks.
    // Same idea as ReVanced's "Spoof video streams": use the Android VR / visionOS / iOS clients, which hand back
    // direct, PoToken-free URLs. ANDROID_VR 1.43.32 never serves AV1 and is non-adaptive, so it goes first.
    private val videoFallbackClients = listOf(
        YouTubeClient.ANDROID_VR_1_43_32,
        YouTubeClient.VISIONOS,
        YouTubeClient.IOS,
        YouTubeClient.ANDROID_VR_1_61_48,
        YouTubeClient.WEB_REMIX,
        YouTubeClient.WEB,
        YouTubeClient.ANDROID_NO_SDK,
    )

    // Shorts use a separate YouTube-player-only path. It intentionally avoids extractor and yt-dlp fallbacks.
    private val shortPlaybackClients = listOf(
        YouTubeClient.ANDROID_VR_1_43_32,
        YouTubeClient.VISIONOS,
        YouTubeClient.IOS,
        YouTubeClient.ANDROID_VR_1_61_48,
        YouTubeClient.ANDROID_NO_SDK,
    )

    // Original video order (web clients first). Used for a video after the fast path failed to play it.
    private val videoSafeClients = listOf(
        YouTubeClient.WEB,
        YouTubeClient.WEB_REMIX,
        YouTubeClient.IOS,
        YouTubeClient.VISIONOS,
        YouTubeClient.ANDROID_VR_1_61_48,
        YouTubeClient.ANDROID_NO_SDK,
    )
    private val safePathVideos = ConcurrentHashMap.newKeySet<String>()

    fun warmUp() {
        warmScope.launch {
            delay(1_200L)
            runCatching {
                ensureVisitorData()
                val sessionId = currentSessionId()
                if (!sessionId.isNullOrBlank()) {
                    poTokenGenerator.getWebClientPoToken("dQw4w9WgXcQ", sessionId)
                    Timber.tag(TAG).d("Warm-up PoToken minter ready")
                }
            }.onFailure {
                Timber.tag(TAG).d("Warm-up PoToken skipped: %s", it.message)
            }
            EjsNTransformSolver.warmUp()
        }
    }

    fun rangeBytesFor(url: String): Long {
        val parsed = runCatching { Uri.parse(url) }.getOrNull() ?: return Long.MAX_VALUE
        val c = parsed.getQueryParameter("c")?.uppercase()
        if (c == null && "googlevideo.com" !in (parsed.host ?: "")) {
            return Long.MAX_VALUE
        }
        // Only web/PoToken clients need tiny 512 KiB ranges; native clients stream 4K60 smoothly in 8 MiB chunks.
        return if (c == null || c.startsWith("WEB") || c.startsWith("MWEB") || c.startsWith("TV")) {
            NARROW_RANGE_BYTES
        } else {
            NATIVE_RANGE_BYTES
        }
    }

    /** Drops cached stream URLs for [videoId] (call after a playback error so a retry re-resolves). */
    fun invalidate(videoId: String) {
        resolveCache.keys.removeAll { it.videoId == videoId }
        // The fast path produced a stream that failed: next time use the conservative client order.
        safePathVideos.add(videoId)
    }

    fun registerExternalHeaders(url: String, headers: Map<String, String>) {
        if (headers.isNotEmpty()) {
            headerCache.put(url, headers)
        }
    }

    fun headersForUrl(url: String): Map<String, String> {
        headerCache[url]?.let { return it }
        val parsed = runCatching { Uri.parse(url) }.getOrNull() ?: return emptyMap()
        val c = parsed.getQueryParameter("c")?.uppercase() ?: return emptyMap()
        val cver = parsed.getQueryParameter("cver")

        val client = when {
            c == "WEB_REMIX" -> YouTubeClient.WEB_REMIX
            c == "WEB" || c == "WEB_EMBEDDED_PLAYER" -> YouTubeClient.WEB
            c.startsWith("TVHTML5") -> YouTubeClient.TVHTML5_SIMPLY_EMBEDDED_PLAYER
            c == "ANDROID_VR" -> if (cver == "1.61.48") YouTubeClient.ANDROID_VR_1_61_48 else YouTubeClient.ANDROID_VR_1_43_32
            c == "ANDROID_CREATOR" -> YouTubeClient.ANDROID_CREATOR
            c.startsWith("ANDROID") -> YouTubeClient.ANDROID_NO_SDK
            c == "IPADOS" -> YouTubeClient.IPADOS
            c.startsWith("IOS") -> YouTubeClient.IOS
            c == "VISIONOS" -> YouTubeClient.VISIONOS
            else -> null
        } ?: return emptyMap()

        return buildHeaders(client)
    }

    suspend fun ensureVisitorData() = withContext(Dispatchers.IO) {
        if (YouTube.visitorData.isNullOrBlank()) {
            YouTube.refreshVisitorData()
        }
    }

    private fun currentSessionId(): String? =
        if (YouTube.cookie != null) {
            YouTube.dataSyncId?.takeIf { it.isNotBlank() } ?: YouTube.visitorData
        } else {
            YouTube.visitorData
        }

    private suspend fun getSignatureTimestamp(videoId: String): Int? {
        cachedSignatureTimestamp?.let { return it }
        return sigTimestampMutex.withLock {
            cachedSignatureTimestamp?.let { return@withLock it }
            runCatching { NewPipeExtractor.getSignatureTimestamp(videoId).getOrNull() }
                .getOrNull()
                ?.also { cachedSignatureTimestamp = it }
        }
    }

    suspend fun resolve(
        videoId: String,
        preferVideo: Boolean = false,
        maxVideoHeight: Int = 1080,
        quality: AudioQuality = if (preferVideo) AudioQuality.BEST else media.qualityFor(),
    ): ResolvedStream? = resolveInternal(videoId, preferVideo, maxVideoHeight, false, quality)

    // The music session already owns audio. Keep these silent URLs out of the full player's cache.
    internal suspend fun resolvePicture(videoId: String, height: Int): ResolvedStream? =
        resolveInternal(videoId, preferVideo = true, maxVideoHeight = height,
            directShortPlayback = false, pictureOnly = true)

    fun invalidateShort(videoId: String) {
        resolveCache.keys.removeAll { it.videoId == videoId && it.directShortPlayback }
    }

    suspend fun resolveShort(videoId: String, maxVideoHeight: Int = 1280): ResolvedStream? =
        resolveInternal(videoId, preferVideo = true, maxVideoHeight = maxVideoHeight, directShortPlayback = true)

    private suspend fun resolveInternal(
        videoId: String,
        preferVideo: Boolean,
        maxVideoHeight: Int,
        directShortPlayback: Boolean,
        quality: AudioQuality = AudioQuality.BEST,
        pictureOnly: Boolean = false,
    ): ResolvedStream? {
        val key = CacheKey(videoId, preferVideo, if (preferVideo) maxVideoHeight else 0, directShortPlayback, quality, pictureOnly, allowHighResCodecs)
        val now = System.currentTimeMillis()
        resolveCache[key]?.let { entry ->
            if (entry.expiresAtMs > now) return entry.stream.also(::rememberHeaders)
            resolveCache.remove(key)
        }

        // De-duplicate concurrent resolves (prefetch + tap + retry) and let them outlive a cancelled caller,
        // so the work is not thrown away when the user quickly jumps between videos.
        val deferred = synchronized(inFlightLock) {
            inFlight[key] ?: warmScope.async {
                try {
                    val timeout = if (directShortPlayback) SHORTS_RESOLVE_TIMEOUT_MS else TOTAL_RESOLVE_TIMEOUT_MS
                    withTimeoutOrNull(timeout) {
                        resolveUncached(videoId, preferVideo, maxVideoHeight, directShortPlayback, quality, pictureOnly)
                    }?.also { putCache(key, it) }
                } catch (e: CancellationException) {
                    throw e
                } catch (t: Throwable) {
                    Timber.tag(TAG).w("resolve failed for %s: %s", videoId, t.message)
                    null
                } finally {
                    synchronized(inFlightLock) { inFlight.remove(key) }
                }
            }.also { inFlight[key] = it }
        }
        return deferred.await()
    }

    private fun putCache(key: CacheKey, stream: ResolvedStream) {
        val now = System.currentTimeMillis()
        val expireSec = runCatching { Uri.parse(stream.videoUrl ?: stream.url).getQueryParameter("expire")?.toLongOrNull() }
            .getOrNull()
        val ttlEnd = if (expireSec != null) {
            minOf(expireSec * 1000L - 10 * 60_000L, now + MAX_CACHE_TTL_MS)
        } else {
            now + DEFAULT_CACHE_TTL_MS
        }
        if (ttlEnd > now) resolveCache[key] = CacheEntry(stream, ttlEnd)
        // Keep the cache small
        if (resolveCache.size > 40) {
            val cutoff = System.currentTimeMillis()
            resolveCache.entries.removeAll { it.value.expiresAtMs <= cutoff }
            resolveCache.entries.sortedBy { it.value.expiresAtMs }
                .take((resolveCache.size - 40).coerceAtLeast(0))
                .forEach { resolveCache.remove(it.key, it.value) }
        }
    }

    private suspend fun resolveUncached(
        videoId: String,
        preferVideo: Boolean,
        maxVideoHeight: Int,
        directShortPlayback: Boolean,
        quality: AudioQuality,
        pictureOnly: Boolean,
    ): ResolvedStream? = withContext(Dispatchers.IO) {
        ensureVisitorData()
        val sessionId = currentSessionId()
        val safe = preferVideo && videoId in safePathVideos
        val nowMs = System.currentTimeMillis()
        unplayableUntil[videoId]?.let { until ->
            if (until > nowMs) return@withContext null
            unplayableUntil.remove(videoId)
        }
        val baseClients = when {
            directShortPlayback -> shortPlaybackClients
            safe -> videoSafeClients
            preferVideo -> videoFallbackClients
            YouTube.cookie.isNullOrBlank() -> signedOutAudioClients
            else -> fallbackClients
        }
        val filtered = baseClients.filterNot { isClientExcluded(videoId, it.clientName, nowMs) }
            .ifEmpty { baseClients }
        val (readyClients, cooledClients) = filtered.partition { !isClientCoolingDown(it.clientName, nowMs) }
        val clients = readyClients + cooledClients
        val stagger = if (preferVideo) VIDEO_CLIENT_STAGGER_MS else AUDIO_CLIENT_STAGGER_MS

        // The BotGuard PoToken (WebView) is slow, so it is only minted if a client that needs it actually starts.
        val poToken: Deferred<PoTokenResult?> = warmScope.async(start = CoroutineStart.LAZY) {
            if (sessionId.isNullOrBlank()) {
                null
            } else {
                runCatching { poTokenGenerator.getWebClientPoToken(videoId, sessionId) }
                    .onFailure { if (it is CancellationException) throw it }
                    .getOrNull()
            }
        }

        val raced = try {
            withTimeoutOrNull(CLIENT_RACE_TIMEOUT_MS) {
                raceClients(clients, stagger) { client ->
                    val pot = if (client.useWebPoTokens) poToken.await() else null
                    val sigTs = if (client.useSignatureTimestamp) getSignatureTimestamp(videoId) else null
                    val res = tryClient(
                        videoId = videoId,
                        client = client,
                        poToken = pot,
                        signatureTimestamp = sigTs,
                        preferVideo = preferVideo,
                        maxVideoHeight = maxVideoHeight,
                        quality = quality,
                        pictureOnly = pictureOnly,
                    )
                    if (res == null) {
                        excludeClient(videoId, client.clientName)
                        recordClientFailure(client.clientName)
                    } else {
                        recordClientSuccess(client.clientName)
                    }
                    res
                }
            }
        } finally {
            poToken.cancel()
        }

        raced?.let { resolved ->
            rememberHeaders(resolved)
            return@withContext resolved
        }

        // Shorts playback must stay on this direct path and fail quickly if YouTube offers no playable URL.
        if (directShortPlayback) return@withContext null

        tryNewPipeDirect(videoId, preferVideo, maxVideoHeight, quality, pictureOnly)?.also { resolved ->
            rememberHeaders(resolved)
            return@withContext resolved
        }

        // yt-dlp is a last resort and can hang for a long time, so it is bounded.
        val viaYtDlp = withTimeoutOrNull(YTDLP_TIMEOUT_MS) {
            runInterruptible { tryYtDlpDirect(videoId, preferVideo, maxVideoHeight, quality, pictureOnly) }
        }
        viaYtDlp?.also { rememberHeaders(it) }
    }

    private fun rememberHeaders(resolved: ResolvedStream) {
        headerCache.put(resolved.url, resolved.headers)
        resolved.videoUrl?.let { headerCache.put(it, resolved.headers) }
        resolved.audioMuxUrl?.let { headerCache.put(it, resolved.headers) }
    }

    /**
     * Starts clients one after another every [staggerMs] but does NOT wait for a slow/failing one before
     * starting the next. The first client that returns a stream wins and the others are cancelled.
     * Launched in [warmScope] on purpose, so a winner is returned immediately instead of waiting for losers
     * that are stuck in blocking network calls.
     */
    private suspend fun raceClients(
        clients: List<YouTubeClient>,
        staggerMs: Long,
        block: suspend (YouTubeClient) -> ResolvedStream?,
    ): ResolvedStream? {
        if (clients.isEmpty()) return null
        val winner = CompletableDeferred<ResolvedStream?>()
        val remaining = AtomicInteger(clients.size)
        val jobs = clients.mapIndexed { index, client ->
            warmScope.launch {
                try {
                    if (index > 0) delay(staggerMs * index)
                    if (winner.isCompleted) return@launch
                    val r = block(client)
                    if (r != null) winner.complete(r)
                } catch (e: CancellationException) {
                    throw e
                } catch (t: Throwable) {
                    Timber.tag(TAG).d("Client %s failed: %s", client.clientName, t.message)
                } finally {
                    if (remaining.decrementAndGet() == 0) winner.complete(null)
                }
            }
        }
        return try {
            winner.await()
        } finally {
            jobs.forEach { it.cancel() }
        }
    }

    private suspend fun tryClient(
        videoId: String,
        client: YouTubeClient,
        poToken: PoTokenResult?,
        signatureTimestamp: Int?,
        preferVideo: Boolean,
        maxVideoHeight: Int,
        quality: AudioQuality,
        pictureOnly: Boolean,
    ): ResolvedStream? {
        val result = YouTube.player(
            videoId = videoId,
            playlistId = null,
            client = client,
            signatureTimestamp = signatureTimestamp,
            poToken = poToken?.playerRequestPoToken,
        )
        val response = result.getOrElse { e ->
            if (e is CancellationException) throw e
            Timber.tag(TAG).d("Client %s player request failed for %s: %s", client.clientName, videoId, e.message)
            return null
        }

        if (response.playabilityStatus.status != "OK") {
            Timber.tag(TAG).d(
                "Client %s unplayable for %s: %s (%s)",
                client.clientName,
                videoId,
                response.playabilityStatus.status,
                response.playabilityStatus.reason.orEmpty(),
            )
            return null
        }

        // A client can redirect to another video. Let a different client win instead of
        // caching that audio under the requested track.
        val returnedId = response.videoDetails?.videoId
        if (!returnedId.isNullOrBlank() && returnedId != videoId) {
            Timber.tag(TAG).w("Ignoring mismatched player response from %s", client.clientName)
            return null
        }
        val streamingData = response.streamingData ?: return null
        response.videoDetails?.musicVideoType?.let { musicVideoTypes.put(videoId, it) }
        val durationSec = response.videoDetails?.lengthSeconds?.toIntOrNull() ?: 0
        val loudnessDb = response.playerConfig?.audioConfig?.loudnessDb
        val streamingPot = if (client.useWebPoTokens) poToken?.streamingDataPoToken else null

        val allFormats = streamingData.adaptiveFormats + streamingData.formats.orEmpty()
        if (pictureOnly) {
            // Skip audio probes entirely. A playable video can appear as soon as its own URL is ready.
            val pictures = allFormats.filter {
                it.mimeType.startsWith("video/") && (it.height ?: 0) in 144..maxVideoHeight
            }.sortedWith(compareByDescending<PlayerResponse.StreamingData.Format> { it.mimeType.contains("avc1") }
                .thenByDescending { it.height }.thenBy { it.bitrate })
            val (format, url, headers) = firstProbed(pictures.take(4), videoId, client, streamingPot, "video/")
                ?: return null
            return ResolvedStream(url, videoUrl = url, mimeType = format.mimeType, durationSec = durationSec,
                headers = headers, videoHeight = format.height ?: maxVideoHeight)
        }
        val audioCandidates = allFormats
            .filter { it.isAudio && (!it.url.isNullOrBlank() || !it.signatureCipher.isNullOrBlank() || !it.cipher.isNullOrBlank()) }
            .sortedWith(
                compareByDescending<PlayerResponse.StreamingData.Format> { it.isOriginal }
                    .thenByDescending { quality == AudioQuality.LOSSLESS && isLosslessCodec(it.mimeType) }
                    .thenBy { quality.rank(it.bitrate / 1000) }
                    .thenByDescending { it.mimeType.startsWith("audio/webm") },
            )

        if (preferVideo) {
            val allAdaptiveVideo = streamingData.adaptiveFormats
                .filter {
                    it.mimeType.startsWith("video/") &&
                        (!it.url.isNullOrBlank() || !it.signatureCipher.isNullOrBlank() || !it.cipher.isNullOrBlank()) &&
                        (it.height ?: 0) >= 144
                }
            // Prefer hardware-accelerated VP9/AV1 (1440p, 4K, HDR) when enabled & supported; fall back safely to H.264.
            val adaptiveVideoPool = allAdaptiveVideo.filter { isSupportedVideoCodec(it.mimeType) }
                .ifEmpty { allAdaptiveVideo.filter { it.mimeType.contains("avc1") } }
                .ifEmpty { allAdaptiveVideo }
            val availableHeights = (adaptiveVideoPool + streamingData.formats.orEmpty())
                .mapNotNull { it.height }
                .filter { it in setOf(2160, 1440, 1080, 720, 480, 360) }
                .distinct()
                .sortedDescending()

            // Try high-res adaptive video + adaptive audio first (merged via ExoPlayer MergingMediaSource)
            val adaptiveVideoSorted = adaptiveVideoPool.sortedWith(
                compareByDescending<PlayerResponse.StreamingData.Format> { (it.height ?: 0) <= maxVideoHeight }
                    .thenByDescending { it.height ?: 0 }
                    .thenByDescending {
                        if (allowHighResCodecs && (it.height ?: 0) > 1080) it.mimeType.contains("av01") || it.mimeType.contains("vp09") || it.mimeType.contains("vp9")
                        else it.mimeType.contains("avc1")
                    }
                    .thenByDescending { (it.fps ?: 0) >= 50 }
                    .thenByDescending { it.mimeType.startsWith("video/mp4") }
                    .thenByDescending { it.bitrate },
            )
            // Probe the best audio and the best video candidates at the same time instead of one after another.
            val (audioPick, videoPick) = coroutineScope {
                val audioJob = async { firstProbed(audioCandidates.take(2), videoId, client, streamingPot, "audio/") }
                val videoJob = async { firstProbed(adaptiveVideoSorted.take(3), videoId, client, streamingPot, "video/") }
                audioJob.await() to videoJob.await()
            }
            if (audioPick != null && videoPick != null) {
                val (_, audUrl, audHeaders) = audioPick
                val (vidFmt, vidUrl, vidHeaders) = videoPick
                return ResolvedStream(
                    url = audUrl,
                    videoUrl = vidUrl,
                    audioMuxUrl = audUrl,
                    mimeType = vidFmt.mimeType,
                    durationSec = durationSec,
                    loudnessDb = loudnessDb,
                    headers = vidHeaders + audHeaders,
                    videoHeight = vidFmt.height ?: maxVideoHeight,
                    availableHeights = availableHeights,
                )
            }

            // Fallback to progressive muxed video formats (360p/720p)
            val videoCandidates = streamingData.formats.orEmpty()
                .filter { (!it.url.isNullOrBlank() || !it.signatureCipher.isNullOrBlank() || !it.cipher.isNullOrBlank()) && (it.height ?: 0) > 0 }
                .sortedWith(
                    compareByDescending<PlayerResponse.StreamingData.Format> { (it.height ?: 0) <= maxVideoHeight }
                        .thenByDescending { it.height ?: 0 },
                )

            for (muxed in videoCandidates.take(3)) {
                val resolved = probeFormatCandidates(muxed, videoId, client, streamingPot, "video/")
                if (resolved != null) {
                    val (finalUrl, headers) = resolved
                    return ResolvedStream(
                        url = finalUrl,
                        videoUrl = finalUrl,
                        mimeType = muxed.mimeType,
                        durationSec = durationSec,
                        loudnessDb = loudnessDb,
                        headers = headers,
                        videoHeight = muxed.height ?: 360,
                        availableHeights = availableHeights.ifEmpty { listOfNotNull(muxed.height) },
                    )
                }
            }
        }

        for (audioFmt in audioCandidates.take(3)) {
            val candidates = resolveFormatCandidates(audioFmt, videoId, client, streamingPot)
            if (candidates.isEmpty() && audioFmt.url.isNullOrBlank()) {
                // Cipher extraction failed for this player script; skip remaining ciphered formats on this client.
                break
            }
            for (url in candidates) {
                val headers = headersForUrl(url).ifEmpty { buildHeaders(client) }
                if (probe(url, headers, "audio/")) {
                    Timber.tag(TAG).d(
                        "Resolved stream for %s via %s (%s, %dkbps, pot=%s)",
                        videoId,
                        client.clientName,
                        audioFmt.mimeType,
                        audioFmt.bitrate / 1000,
                        streamingPot != null,
                    )
                    return ResolvedStream(
                        url = url,
                        mimeType = audioFmt.mimeType,
                        durationSec = durationSec,
                        loudnessDb = loudnessDb,
                        headers = headers,
                    )
                }
            }
        }

        return null
    }

    private suspend fun probeFormatCandidates(
        format: PlayerResponse.StreamingData.Format,
        videoId: String,
        client: YouTubeClient,
        streamingPot: String?,
        expectedMimePrefix: String,
    ): Pair<String, Map<String, String>>? {
        val candidates = resolveFormatCandidates(format, videoId, client, streamingPot)
        for (url in candidates) {
            val headers = headersForUrl(url).ifEmpty { buildHeaders(client) }
            if (probe(url, headers, expectedMimePrefix)) {
                return url to headers
            }
        }
        return null
    }

    private suspend fun firstProbed(
        formats: List<PlayerResponse.StreamingData.Format>,
        videoId: String,
        client: YouTubeClient,
        streamingPot: String?,
        expectedMimePrefix: String,
    ): Triple<PlayerResponse.StreamingData.Format, String, Map<String, String>>? {
        for (fmt in formats) {
            val hit = probeFormatCandidates(fmt, videoId, client, streamingPot, expectedMimePrefix)
            if (hit != null) return Triple(fmt, hit.first, hit.second)
        }
        return null
    }

    private suspend fun resolveFormatCandidates(
        format: PlayerResponse.StreamingData.Format,
        videoId: String,
        client: YouTubeClient,
        streamingPot: String?,
    ): List<String> {
        val results = mutableListOf<String>()

        fun finalizeUrl(rawUrl: String, transformN: Boolean): String {
            var u = rawUrl
            if (!streamingPot.isNullOrBlank() && !u.contains("pot=")) {
                val sep = if ('?' in u) '&' else '?'
                u = "$u${sep}pot=${Uri.encode(streamingPot)}"
            }
            return u
        }

        if (!format.url.isNullOrBlank()) {
            var direct = format.url!!
            if (client.useSignatureTimestamp && (direct.contains("&n=") || direct.contains("?n="))) {
                direct = runCatching { EjsNTransformSolver.transformNParamInUrl(direct) }.getOrDefault(direct)
            }
            results += finalizeUrl(direct, transformN = false)
            return results
        }

        val cipher = format.signatureCipher ?: format.cipher
        if (!cipher.isNullOrBlank()) {
            // 1. AST-based EJS solver (yt.solver.core.js) solves both modern sig and n-param reliably
            val ejsUrl = runCatching { EjsNTransformSolver.deobfuscateCipherUrl(cipher) }.getOrNull()
            if (!ejsUrl.isNullOrBlank()) {
                results += finalizeUrl(ejsUrl, transformN = false)
            }

            // 2. Fallback: NewPipe Rhino JS manager
            val npUrl = runCatching { NewPipeExtractor.getStreamUrl(format, videoId) }.getOrNull()
            if (!npUrl.isNullOrBlank() && npUrl !in results) {
                results += finalizeUrl(npUrl, transformN = false)
            }

            // 3. Fallback: regex-based CipherWebView
            val customUrl = runCatching { CipherDeobfuscator.deobfuscateStreamUrl(cipher, videoId) }.getOrNull()
            if (!customUrl.isNullOrBlank() && customUrl !in results) {
                val nResolved = if (customUrl.contains("&n=") || customUrl.contains("?n=")) {
                    runCatching { EjsNTransformSolver.transformNParamInUrl(customUrl) }.getOrDefault(customUrl)
                } else {
                    customUrl
                }
                results += finalizeUrl(nResolved, transformN = false)
            }
        }

        return results
    }

    private fun tryNewPipeDirect(videoId: String, preferVideo: Boolean, maxVideoHeight: Int, quality: AudioQuality, pictureOnly: Boolean): ResolvedStream? {
        val pairs = runCatching { YouTube.getNewPipeStreamUrls(videoId) }.getOrNull().orEmpty()
        if (pairs.isEmpty()) return null

        val audioItags = mapOf(251 to 160, 140 to 128, 250 to 70, 249 to 50, 139 to 48)
            .entries.sortedBy { quality.rank(it.value) }.map { it.key }
        if (preferVideo) {
            val itagHeights = mapOf(
                // H.264 (avc1) itags only; VP9 / AV1 itags were dropped on purpose.
                2160 to listOf(266),
                1440 to listOf(264),
                1080 to listOf(137, 299),
                720 to listOf(136, 298, 22),
                480 to listOf(135),
                360 to listOf(134, 18),
            )
            if (pictureOnly) {
                val heights = itagHeights + mapOf(240 to listOf(133), 144 to listOf(160))
                for ((height, tags) in heights) {
                    if (height > maxVideoHeight) continue
                    for ((_, url) in pairs.filter { it.first in tags }) {
                        val headers = headersForUrl(url)
                        if (probe(url, headers, "video/")) {
                            return ResolvedStream(url, videoUrl = url, mimeType = "video/mp4", durationSec = 0,
                                headers = headers, videoHeight = height)
                        }
                    }
                }
                return null
            }
            val availableHeights = itagHeights.entries
                .filter { (_, tags) -> pairs.any { (id, _) -> id in tags } }
                .map { it.key }
                .sortedDescending()

            val orderedAudio = pairs.filter { (id, _) -> id in audioItags }
                .sortedBy { (id, _) -> audioItags.indexOf(id) }
            var probedAudio: String? = null
            var probedAudioHeaders: Map<String, String> = emptyMap()
            for ((_, aUrl) in orderedAudio.take(3)) {
                val h = headersForUrl(aUrl)
                if (probe(aUrl, h, "audio/")) {
                    probedAudio = aUrl
                    probedAudioHeaders = h
                    break
                }
            }

            val heightOrder = listOf(2160, 1440, 1080, 720, 480, 360)
                .sortedWith(compareByDescending<Int> { it <= maxVideoHeight }.thenByDescending { it })
            val preferredVideoItags = heightOrder.flatMap { itagHeights[it].orEmpty() }
            val orderedVideo = pairs.filter { (id, _) -> id in preferredVideoItags }
                .sortedBy { (id, _) -> preferredVideoItags.indexOf(id) }

            for ((itag, vUrl) in orderedVideo.take(6)) {
                val h = headersForUrl(vUrl)
                if (probe(vUrl, h, "video/")) {
                    val isMuxed = itag == 22 || itag == 18
                    val chosenH = itagHeights.entries.firstOrNull { itag in it.value }?.key ?: maxVideoHeight
                    if (isMuxed || probedAudio != null) {
                        Timber.tag(TAG).d("Resolved video for %s via NewPipe (itag=%d, %dp)", videoId, itag, chosenH)
                        return ResolvedStream(
                            url = if (isMuxed) vUrl else probedAudio!!,
                            videoUrl = vUrl,
                            audioMuxUrl = if (isMuxed) null else probedAudio,
                            mimeType = "video/mp4",
                            durationSec = 0,
                            loudnessDb = null,
                            headers = h + probedAudioHeaders,
                            videoHeight = chosenH,
                            availableHeights = availableHeights,
                        )
                    }
                }
            }
        }

        val preferredItags = if (preferVideo) listOf(22, 18) else audioItags
        val ordered = pairs.sortedBy { (itag, _) ->
            val idx = preferredItags.indexOf(itag)
            if (idx >= 0) idx else Int.MAX_VALUE
        }
        val expectedMime = if (preferVideo) "video/" else "audio/"

        for ((itag, rawUrl) in ordered.take(6)) {
            val headers = headersForUrl(rawUrl)
            if (probe(rawUrl, headers, expectedMime)) {
                val mime = if (itag in setOf(249, 250, 251)) "audio/webm; codecs=\"opus\"" else if (preferVideo) "video/mp4" else "audio/mp4"
                Timber.tag(TAG).d("Resolved stream for %s via NewPipe fallback (itag=%d)", videoId, itag)
                return ResolvedStream(
                    url = rawUrl,
                    videoUrl = if (preferVideo) rawUrl else null,
                    mimeType = mime,
                    durationSec = 0,
                    loudnessDb = null,
                    headers = headers,
                )
            }
        }
        return null
    }

    private fun tryYtDlpDirect(videoId: String, preferVideo: Boolean, maxVideoHeight: Int, quality: AudioQuality, pictureOnly: Boolean): ResolvedStream? {
        return try {
            runCatching { YoutubeDL.getInstance().init(appContext) }
            val req = YoutubeDLRequest("https://www.youtube.com/watch?v=$videoId").apply {
                addOption("--no-playlist")
                addOption("--no-warnings")
            }
            val info = YoutubeDL.getInstance().getInfo(req)
            if (!info.id.isNullOrBlank() && info.id != videoId) return null
            val allFormats = info.formats.orEmpty().filter { !it.url.isNullOrBlank() }
            if (allFormats.isEmpty()) return null
            // Force H.264: drop VP9/AV1 video formats whenever an avc1 one exists (audio-only formats are untouched).
            val h264Video = allFormats.filter { it.vcodec.orEmpty().startsWith("avc1") }
            val formats = if (preferVideo && h264Video.isNotEmpty()) {
                allFormats.filter {
                    val vc = it.vcodec.orEmpty()
                    vc.isBlank() || vc == "none" || vc.startsWith("avc1")
                }
            } else {
                allFormats
            }

            val durationSec = info.duration.coerceAtLeast(0)
            if (pictureOnly) {
                val picture = allFormats.filter { it.height in 144..maxVideoHeight &&
                    !it.vcodec.isNullOrBlank() && it.vcodec != "none" }
                    .maxWithOrNull(compareBy<com.yausername.youtubedl_android.mapper.VideoFormat> {
                        it.vcodec.orEmpty().startsWith("avc1")
                    }.thenBy { it.height }) ?: return null
                return ResolvedStream(picture.url!!, videoUrl = picture.url, mimeType = "video/${picture.ext ?: "mp4"}",
                    durationSec = durationSec, headers = picture.httpHeaders.orEmpty(), videoHeight = picture.height)
            }
            if (preferVideo) {
                val availableHeights = formats
                    .mapNotNull { it.height.takeIf { h -> h in setOf(2160, 1440, 1080, 720, 480, 360) } }
                    .distinct()
                    .sortedDescending()

                // Prefer progressive muxed video if >= 360p and <= maxVideoHeight, or adaptive video + audio merged
                val muxed = formats.filter {
                    val vc = it.vcodec.orEmpty()
                    val ac = it.acodec.orEmpty()
                    vc.isNotBlank() && vc != "none" && ac.isNotBlank() && ac != "none"
                }.sortedWith(
                    compareByDescending<com.yausername.youtubedl_android.mapper.VideoFormat> { it.height <= maxVideoHeight }
                        .thenByDescending { it.height },
                ).firstOrNull()

                val videoOnly = formats.filter {
                    val vc = it.vcodec.orEmpty()
                    val ac = it.acodec.orEmpty()
                    vc.isNotBlank() && vc != "none" && (ac.isBlank() || ac == "none") && it.height >= 144
                }.sortedWith(
                    compareByDescending<com.yausername.youtubedl_android.mapper.VideoFormat> { it.height <= maxVideoHeight }
                        .thenByDescending { it.height }
                        .thenByDescending { it.ext == "mp4" },
                ).firstOrNull()

                val audioOnly = formats.filter {
                    val vc = it.vcodec.orEmpty()
                    val ac = it.acodec.orEmpty()
                    (vc.isBlank() || vc == "none") && ac.isNotBlank() && ac != "none"
                }.sortedByDescending { it.abr }.firstOrNull()

                if (videoOnly != null && audioOnly != null && (muxed == null || videoOnly.height > muxed.height)) {
                    val vHeaders = videoOnly.httpHeaders.orEmpty()
                    val aHeaders = audioOnly.httpHeaders.orEmpty()
                    Timber.tag(TAG).d("Resolved adaptive video for %s via yt-dlp (%dp)", videoId, videoOnly.height)
                    return ResolvedStream(
                        url = audioOnly.url!!,
                        videoUrl = videoOnly.url!!,
                        audioMuxUrl = audioOnly.url!!,
                        mimeType = "video/${videoOnly.ext ?: "mp4"}",
                        durationSec = durationSec,
                        loudnessDb = null,
                        headers = vHeaders + aHeaders,
                        videoHeight = videoOnly.height,
                        availableHeights = availableHeights,
                    )
                }
                if (muxed != null) {
                    Timber.tag(TAG).d("Resolved muxed video for %s via yt-dlp (%dp)", videoId, muxed.height)
                    return ResolvedStream(
                        url = muxed.url!!,
                        videoUrl = muxed.url!!,
                        mimeType = "video/${muxed.ext ?: "mp4"}",
                        durationSec = durationSec,
                        loudnessDb = null,
                        headers = muxed.httpHeaders.orEmpty(),
                        videoHeight = muxed.height,
                        availableHeights = availableHeights.ifEmpty { listOf(muxed.height) },
                    )
                }
            }

            val bestAudio = formats.filter {
                val vc = it.vcodec.orEmpty()
                val ac = it.acodec.orEmpty()
                (vc.isBlank() || vc == "none") && ac.isNotBlank() && ac != "none"
            }.sortedWith(
                compareByDescending<com.yausername.youtubedl_android.mapper.VideoFormat> {
                    quality == AudioQuality.LOSSLESS && isLosslessCodec(it.acodec.orEmpty())
                }.thenBy { quality.rank(it.abr) }
            ).firstOrNull() ?: return null

            Timber.tag(TAG).d("Resolved audio for %s via yt-dlp", videoId)
            ResolvedStream(
                url = bestAudio.url!!,
                mimeType = "audio/${bestAudio.ext ?: "m4a"}",
                durationSec = durationSec,
                loudnessDb = null,
                headers = bestAudio.httpHeaders.orEmpty(),
            )
        } catch (t: Throwable) {
            Timber.tag(TAG).w("yt-dlp stream resolve failed for %s: %s", videoId, t.message)
            null
        }
    }

    /**
     * CDN range probe: requests a byte window past [AUTH_BOUNDARY_BYTES] (1 MiB)
     * when the asset is larger, verifies HTTP 200/206 + media MIME type, and reads [PROBE_READ_BYTES]
     * to reject edge 403/stall traps before handing the URL to ExoPlayer.
     */
    private fun probe(url: String, headers: Map<String, String>, expectedMimePrefix: String): Boolean {
        val parsed = url.toHttpUrlOrNull() ?: return false
        val length = parsed.queryParameter("clen")?.toLongOrNull()
        val start = if (length != null && length > AUTH_BOUNDARY_BYTES + PROBE_READ_BYTES) {
            AUTH_BOUNDARY_BYTES
        } else {
            0L
        }
        val window = minOf(PROBE_WINDOW_BYTES, rangeBytesFor(url)).coerceAtLeast(1L)
        val end = when {
            length != null -> minOf(start + window, length) - 1
            else -> start + window - 1
        }
        val range = "bytes=$start-$end"
        val requiredBytes = minOf(PROBE_READ_BYTES, ((length ?: Long.MAX_VALUE) - start).coerceAtLeast(1L))

        val builder = Request.Builder()
            .url(url)
            .header("Range", range)
        headers.forEach { (k, v) -> builder.header(k, v) }

        return try {
            prober.newCall(builder.build()).execute().use { response ->
                val contentType = response.header("Content-Type").orEmpty()
                val codeOk = response.code in 200..299 || response.code == 416
                val typeOk = contentType.startsWith(expectedMimePrefix) ||
                    contentType.startsWith("application/octet-stream")
                val bodyOk = codeOk && typeOk && response.body.source().request(requiredBytes)
                if (!bodyOk) {
                    Timber.tag(TAG).w(
                        "Probe failed: HTTP %d type=%s c=%s itag=%s pot=%s range=%s",
                        response.code,
                        contentType,
                        parsed.queryParameter("c"),
                        parsed.queryParameter("itag"),
                        parsed.queryParameter("pot") != null,
                        range,
                    )
                }
                bodyOk
            }
        } catch (e: Exception) {
            Timber.tag(TAG).w("Probe error (c=%s): %s", parsed.queryParameter("c"), e.message)
            false
        }
    }

    private fun buildHeaders(client: YouTubeClient): Map<String, String> = buildMap {
        put("User-Agent", client.userAgent)
        if (client.clientName == "WEB_REMIX") {
            put("Origin", YouTubeClient.ORIGIN_YOUTUBE_MUSIC)
            put("Referer", YouTubeClient.REFERER_YOUTUBE_MUSIC)
        } else if (client.clientName == "WEB" || client.clientName.startsWith("TVHTML5")) {
            put("Origin", "https://www.youtube.com")
            put("Referer", "https://www.youtube.com/")
        }
    }

    private companion object {
        const val TAG = "StreamResolver"
        const val PROBE_TIMEOUT_SECONDS = 4L
        const val CLIENT_RACE_TIMEOUT_MS = 14_000L
        const val SHORTS_RESOLVE_TIMEOUT_MS = 14_000L
        const val YTDLP_TIMEOUT_MS = 20_000L
        const val TOTAL_RESOLVE_TIMEOUT_MS = 45_000L
        const val VIDEO_CLIENT_STAGGER_MS = 1_800L
        const val AUDIO_CLIENT_STAGGER_MS = 1_200L
        const val GLOBAL_CLIENT_FAIL_LIMIT = 3
        const val GLOBAL_CLIENT_COOLDOWN_MS = 5L * 60_000L
        const val DEFAULT_CACHE_TTL_MS = 20L * 60_000L
        const val MAX_CACHE_TTL_MS = 4L * 60L * 60_000L
        const val WIDE_RANGE_BYTES = 4L * 1024L * 1024L
        const val AUTH_BOUNDARY_BYTES = 1024L * 1024L
        const val PROBE_WINDOW_BYTES = 512L * 1024L
        const val PROBE_READ_BYTES = 16L * 1024L
        const val RANGE_BYTES = 1024L * 1024L
        const val NARROW_RANGE_BYTES = 512L * 1024L
        const val NATIVE_RANGE_BYTES = 8L * 1024L * 1024L
    }
}
