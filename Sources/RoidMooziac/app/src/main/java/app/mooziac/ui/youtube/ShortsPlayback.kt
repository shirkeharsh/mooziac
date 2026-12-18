package app.mooziac.ui.youtube

import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import app.mooziac.AppGraph
import app.mooziac.core.playback.ChunkedDataSource
import app.mooziac.core.stream.ResolvedStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

// One process-wide owner per directory, independent of the playback service's lifetime.
@androidx.annotation.OptIn(UnstableApi::class)
private object ShortsCache {
    private var cache: SimpleCache? = null

    @Synchronized
    fun get(context: Context): SimpleCache = cache ?: SimpleCache(
        File(context.cacheDir, "shorts_cache"),
        LeastRecentlyUsedCacheEvictor(96L * 1024 * 1024),
        StandaloneDatabaseProvider(context),
    ).also { cache = it }
}

/** A slot follows a video ID across page changes. Only the visible slot may play audio. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class ShortSlot(context: Context) : Player.Listener {
    val player = ExoPlayer.Builder(
        context,
        DefaultRenderersFactory(context).setEnableDecoderFallback(true),
    ).setLoadControl(
        DefaultLoadControl.Builder()
            .setBufferDurationsMs(2_500, 6_000, 350, 750)
            .setTargetBufferBytes(6 * 1024 * 1024)
            .build(),
    ).build().apply {
        repeatMode = Player.REPEAT_MODE_ONE
        playWhenReady = false
        volume = 0f
        addListener(this@ShortSlot)
    }

    var id by mutableStateOf<String?>(null)
        private set
    var ready by mutableStateOf(false)
        private set
    var rendered by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var decoderFailed by mutableStateOf(false)
        private set
    var retryGeneration by mutableIntStateOf(0)
        private set
    var retried by mutableStateOf(false)
        private set

    fun retry() {
        retried = true
        retryGeneration++
    }

    override fun onRenderedFirstFrame() {
        if (player.currentMediaItem?.mediaId == id && id != null) rendered = true
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        ready = playbackState == Player.STATE_READY
    }

    override fun onPlayerError(error: PlaybackException) {
        decoderFailed = error.errorCode == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED ||
            error.errorCode == PlaybackException.ERROR_CODE_DECODING_FAILED
        failed = true
    }

    fun setActive(active: Boolean) {
        val volume = if (active) 1f else 0f
        if (player.volume != volume) player.volume = volume
        if (player.playWhenReady != active) player.playWhenReady = active
    }

    fun clear() {
        if (id == null) return
        setActive(false)
        player.stop()
        player.clearMediaItems()
        id = null
        ready = false
        rendered = false
        failed = false
        decoderFailed = false
    }

    suspend fun prepare(videoId: String, playback: ShortsPlayback) {
        if (id != videoId) retried = false
        clear()
        id = videoId
        val stream = playback.resolve(videoId, if (retried) 640 else playback.targetHeight())
        if (stream == null) {
            failed = true
            return
        }
        val factory = ProgressiveMediaSource.Factory(playback.dataSource(stream))
        fun source(url: String) = factory.createMediaSource(
            MediaItem.Builder().setMediaId(videoId).setUri(url).build(),
        )
        val video = stream.videoUrl
        val media = if (!video.isNullOrBlank() && video != stream.url) {
            MergingMediaSource(source(video), source(stream.url))
        } else {
            source(stream.url)
        }
        player.setMediaSource(media)
        player.prepare()
    }

    fun release() {
        player.removeListener(this)
        player.release()
    }
}

@androidx.annotation.OptIn(UnstableApi::class)
internal class ShortsPlayback(
    context: Context,
    private val graph: AppGraph,
    private val lowPower: Boolean = false,
) {
    private val app = context.applicationContext
    private val bandwidth = DefaultBandwidthMeter.getSingletonInstance(app)
    private val lowRam = app.getSystemService(ActivityManager::class.java)?.isLowRamDevice == true
    val slots = List(if (lowPower) 1 else if (lowRam) 2 else 3) { ShortSlot(app) }
    var singleDecoder by mutableStateOf(false)

    // Portrait heights. Choose at clip boundaries so a running video never restarts to change quality.
    fun targetHeight(): Int = when {
        lowPower || bandwidth.bitrateEstimate < 1_200_000L -> 640
        lowRam || singleDecoder || bandwidth.bitrateEstimate < 3_000_000L -> 854
        else -> 1280
    }

    suspend fun resolve(id: String, height: Int) = graph.streamResolver.resolveShort(id, height)

    suspend fun dataSource(stream: ResolvedStream): CacheDataSource.Factory = withContext(Dispatchers.IO) {
        val upstream = ChunkedDataSource.Factory(
            upstream = OkHttpDataSource.Factory(graph.httpClient).setDefaultRequestProperties(stream.headers),
            chunkBytes = 4L * 1024 * 1024,
            rangeLimitForUrl = graph.streamResolver::rangeBytesFor,
        )
        CacheDataSource.Factory()
            .setCache(ShortsCache.get(app))
            .setUpstreamDataSourceFactory(upstream)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    }

    // Warm only the opening bytes of a further clip, without acquiring another decoder.
    fun canWarmStart() = !lowRam && bandwidth.bitrateEstimate >= 3_000_000L

    suspend fun warmStart(id: String, height: Int) {
        val stream = resolve(id, height) ?: return
        val factory = dataSource(stream)
        for (url in listOfNotNull(stream.videoUrl, stream.url).distinct()) {
            val uri = Uri.parse(url)
            val size = uri.getQueryParameter("clen")?.toLongOrNull() ?: continue
            if (size <= 0) continue
            val spec = DataSpec.Builder().setUri(uri).setLength(minOf(size, 256L * 1024)).build()
            try {
                runInterruptible(Dispatchers.IO) {
                    CacheWriter(factory.createDataSource(), spec, null, null).cache()
                }
            } catch (_: IOException) {
                // Speculation may fail without affecting playback or retry UI.
                return
            }
        }
    }

    fun release() = slots.forEach { it.release() }
}
