package app.mooziac.ui.screens

import android.view.TextureView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.media3.common.*
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import app.mooziac.AppGraph
import app.mooziac.core.data.HomeVideoQuality
import app.mooziac.core.playback.ChunkedDataSource
import app.mooziac.core.stream.ResolvedStream
import app.mooziac.core.youtube.hasOwnVideo
import app.mooziac.core.youtube.inlineVideoId
import app.mooziac.core.youtube.isAudioOnlyType
import app.mooziac.ui.theme.LocalLowPower
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlin.math.abs

private data class PictureMatch(val id: String, val expectedDuration: Int?)

internal fun lowerVideoHeight(quality: HomeVideoQuality, height: Int): Int? = when {
    quality != HomeVideoQuality.AUTO -> null
    height > 360 -> 360
    height > 240 -> 240
    else -> null
}

private suspend fun resolveMusicVideo(graph: AppGraph, match: PictureMatch, height: Int): ResolvedStream? {
    val resolver = graph.streamResolver
    val stream = resolver.resolvePicture(match.id, height) ?: return null
    if (stream.videoUrl.isNullOrBlank() || isAudioOnlyType(resolver.musicVideoType(match.id))) return null
    if (match.expectedDuration != null && stream.durationSec > 0 && abs(stream.durationSec - match.expectedDuration) > 3) return null
    return stream
}

@Composable
internal fun DockedMusicCard(
    graph: AppGraph, cover: Painter?, active: Boolean, expand: () -> Unit, openOptions: () -> Unit, allowVideo: Boolean, restore: () -> Unit,
) {
    val state by graph.player.displayState.collectAsState()
    val track = state.currentTrack ?: return
    val lowPower = LocalLowPower.current
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val visible = active && lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    val canPreview = visible && allowVideo
    val options by graph.media.options.collectAsState()
    var match by remember(track.id) { mutableStateOf<PictureMatch?>(null) }
    var noMatch by remember(track.id) { mutableStateOf(false) }
    var preferVideo by remember(track.id) { mutableStateOf(true) }
    var height by remember(track.id, canPreview, options.homeVideo, options.dataSaver, lowPower) {
        mutableIntStateOf(graph.media.homeVideoHeight(lowPower))
    }
    var stream by remember(track.id, height) { mutableStateOf<ResolvedStream?>(null) }
    var failed by remember(track.id, height) { mutableStateOf(false) }
    var rendered by remember(track.id, height) { mutableStateOf(false) }
    LaunchedEffect(track.id, canPreview, state.isLoading) {
        if (!canPreview || state.isLoading || track.isLocal || match != null || noMatch) return@LaunchedEffect
        val type = track.musicVideoType ?: graph.streamResolver.musicVideoType(track.id)
        val current = track.copy(musicVideoType = type)
        // A direct video needs no duration check. Wait for late metadata only for alternate uploads.
        val music = if (current.hasOwnVideo()) current else {
            val durationMs = withTimeoutOrNull(2_500L) {
                graph.player.state.first { it.currentTrack?.id == track.id && it.durationMs > 0L }.durationMs
            }
            durationMs?.let { current.copy(durationSec = (it / 1000L).toInt()) } ?: current
        }
        val videoId = try {
            withTimeoutOrNull(7_000L) {
                withContext(Dispatchers.IO) { inlineVideoId(music) }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null
        }
        if (videoId == null) noMatch = true
        else match = PictureMatch(videoId, music.durationSec.takeIf { videoId != track.id })
    }
    // A lower rendition reuses the same match and leaves music playback alone.
    LaunchedEffect(track.id, canPreview, preferVideo, match, height) {
        val picture = match ?: return@LaunchedEffect
        if (!canPreview || !preferVideo || stream != null || failed) return@LaunchedEffect
        stream = try {
            withTimeoutOrNull(14_000L) { resolveMusicVideo(graph, picture, height) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            null
        }
        if (stream == null) failed = true
    }
    val source = stream?.takeIf { canPreview && preferVideo && !failed }
    val showingVideo = source != null && rendered
    DockedPlayerFrame(
        player = graph.player, state = state, active = visible, expand = expand, restore = restore,
        openOptions = openOptions, videoSelected = preferVideo,
        switchMode = if (showingVideo || (!preferVideo && match != null && !failed)) {
            { preferVideo = !preferVideo }
        } else null,
    ) {
        // Keep the controls alive through a skip. Only the picture and lyrics belong to this track.
        key(track.id) {
            if (source != null) {
                DisposableEffect(source) { onDispose { rendered = false } }
                if (cover != null) Image(cover, null, Modifier.fillMaxSize().then(
                    if (lowPower) Modifier else Modifier.blur(18.dp)), contentScale = ContentScale.Crop)
                Box(Modifier.fillMaxSize().background(Color.Black.copy(0.55f)), contentAlignment = Alignment.Center) {
                    val lower = lowerVideoHeight(options.homeVideo, minOf(height, source.videoHeight))
                    SyncedVideo(graph, track.id, source, onReady = { rendered = true },
                        onFailure = { failed = true },
                        onStall = lower?.let { next -> { height = next } })
                }
            }
            // The texture is released immediately on a mode change. Cover it in the same
            // frame, then fade away the lyrics only once the next picture is in sync.
            AnimatedVisibility(!showingVideo, enter = EnterTransition.None,
                exit = fadeOut(tween(if (lowPower) 0 else 180))) {
                DockedLyrics(graph.player, state, cover, active = visible && !showingVideo)
            }
        }
    }
}

internal fun shouldSyncVideo(audioMs: Long, videoMs: Long, playing: Boolean): Boolean =
    abs(audioMs - videoMs) > if (playing) 300L else 80L

// Make small timing corrections on the picture alone so the audio clock stays steady.
internal fun pictureSpeed(speed: Float, driftMs: Long): Float = when {
    driftMs > 40L -> speed * 1.04f
    driftMs < -40L -> speed * 0.96f
    else -> speed
}

// While a seek buffers, the song keeps advancing. A paused song always needs its exact frame.
internal fun pictureSeekPosition(positionMs: Long, playing: Boolean, speed: Float, latencyMs: Long): Long =
    if (playing) positionMs + (latencyMs.coerceIn(0L, 1_500L) * speed).toLong() else positionMs

@androidx.annotation.OptIn(UnstableApi::class)
private fun pictureSource(graph: AppGraph, stream: ResolvedStream, url: String): ProgressiveMediaSource {
    val source = ChunkedDataSource.Factory(
        upstream = OkHttpDataSource.Factory(graph.httpClient).setDefaultRequestProperties(stream.headers),
        chunkBytes = 2L * 1024 * 1024, rangeLimitForUrl = graph.streamResolver::rangeBytesFor,
    )
    return ProgressiveMediaSource.Factory(source).createMediaSource(MediaItem.fromUri(url))
}

@androidx.annotation.OptIn(UnstableApi::class)
private fun silentDecoder(context: android.content.Context, preview: Boolean): ExoPlayer {
    val buffers = DefaultLoadControl.Builder()
    if (preview) buffers.setBufferDurationsMs(1200, 4000, 400, 800)
    else buffers.setBufferDurationsMs(3000, 9000, 400, 900)
    return ExoPlayer.Builder(context, DefaultRenderersFactory(context).setEnableDecoderFallback(true))
        .setLoadControl(buffers.build()).build().apply {
            volume = 0f
            trackSelectionParameters = trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
        }
}

// The thumbnail remains underneath until a frame is ready. Never create a MediaSession,
// a watch entry or an audio track for a preview.
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun SilentHomePreview(
    graph: AppGraph, id: String, startMs: Long, height: Int, onPosition: ((() -> Long)?) -> Unit,
) {
    var texture by remember(id) { mutableStateOf<TextureView?>(null) }
    var ratio by remember(id) { mutableFloatStateOf(16f / 9f) }
    var ready by remember(id) { mutableStateOf(false) }
    val opacity by androidx.compose.animation.core.animateFloatAsState(
        if (ready) 1f else 0f, tween(180), label = "Preview first frame",
    )
    AndroidView(
        factory = { TextureView(it).also { view -> texture = view } },
        modifier = Modifier.fillMaxSize().graphicsLayer {
            alpha = opacity
            if (size.height > 0 && size.width > 0) {
                val crop = ratio * size.height / size.width
                scaleX = maxOf(1f, crop)
                scaleY = maxOf(1f, 1f / crop)
            }
        },
        onRelease = { texture = null },
    )
    val view = texture ?: return
    LaunchedEffect(id, view) {
        delay(550)
        var decoder: ExoPlayer? = null
        try {
            val stream = withTimeoutOrNull(7_000L) {
                withContext(Dispatchers.IO) { graph.streamResolver.resolvePicture(id, height) }
            } ?: return@LaunchedEffect
            val url = stream.videoUrl ?: return@LaunchedEffect
            val player = silentDecoder(view.context.applicationContext, preview = true)
            decoder = player
            player.setVideoTextureView(view)
            player.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (videoSize.width > 0 && videoSize.height > 0)
                        ratio = videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height
                }
                override fun onRenderedFirstFrame() {
                    ready = true
                    onPosition { player.currentPosition.coerceAtLeast(startMs) }
                }
                override fun onPlayerError(error: PlaybackException) {
                    ready = false
                    onPosition(null)
                }
            })
            player.setMediaSource(pictureSource(graph, stream, url), startMs)
            player.prepare()
            player.play()
            awaitCancellation()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            ready = false
        } finally {
            onPosition(null)
            decoder?.release()
        }
    }
}

/** A silent video decoder follows the existing MediaSession. It never owns audio focus or the music queue. */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
private fun SyncedVideo(
    graph: AppGraph, songId: String, stream: ResolvedStream, onReady: () -> Unit, onFailure: () -> Unit,
    onStall: (() -> Unit)?,
) {
    val lowerQuality by rememberUpdatedState(onStall)
    var texture by remember { mutableStateOf<TextureView?>(null) }
    var ratio by remember { mutableFloatStateOf(16f / 9f) }
    AndroidView(
        factory = { TextureView(it).also { view -> texture = view } },
        modifier = Modifier.aspectRatio(ratio),
        onRelease = { texture = null },
    )
    val view = texture ?: return
    LaunchedEffect(view, stream) {
        val videoUrl = stream.videoUrl ?: return@LaunchedEffect
        val context = view.context.applicationContext
        var video: ExoPlayer? = null
        try {
            val media = pictureSource(graph, stream, videoUrl)
            val decoder = silentDecoder(context, preview = false)
            video = decoder
            decoder.setVideoTextureView(view)
            var started = false
            var seekLatencyMs = 150L
            var seekingSince: Long? = null
            decoder.addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) {
                    val since = seekingSince ?: return
                    if (playbackState == Player.STATE_READY) {
                        val elapsed = android.os.SystemClock.elapsedRealtime() - since
                        seekLatencyMs = (seekLatencyMs + elapsed.coerceAtMost(1_500L)) / 2
                        seekingSince = null
                    }
                }
                override fun onVideoSizeChanged(videoSize: VideoSize) {
                    if (videoSize.width > 0 && videoSize.height > 0) {
                        ratio = videoSize.width.toFloat() * videoSize.pixelWidthHeightRatio / videoSize.height
                    }
                }
                override fun onRenderedFirstFrame() {
                    started = true
                }
            })
            val initialPosition = graph.player.controller?.takeIf { it.currentMediaItem?.mediaId == songId }
                ?.currentPosition ?: graph.player.state.value.positionMs
            decoder.setMediaSource(media, initialPosition.coerceAtLeast(0L))
            decoder.prepare()
            var stalledSince = android.os.SystemClock.elapsedRealtime()
            var lastSeekAt = 0L
            var revealed = false
            while (isActive) {
                val music = graph.player.state.value
                if (music.currentTrack?.id != songId || music.isYouTubePlayback || !music.isMiniPlayerDocked) return@LaunchedEffect
                val audio = graph.player.controller?.takeIf { it.currentMediaItem?.mediaId == songId }
                val playing = audio?.isPlaying == true && !music.isLoading
                val position = (audio?.currentPosition ?: music.positionMs).coerceAtLeast(0L)
                if (decoder.playerError != null || decoder.playbackState == Player.STATE_ENDED) {
                    onFailure()
                    break
                }
                val now = android.os.SystemClock.elapsedRealtime()
                var targetSpeed = music.speed
                if (decoder.playbackState == Player.STATE_READY && started) {
                    val drift = position - decoder.currentPosition
                    val needsSeek = shouldSyncVideo(position, decoder.currentPosition, playing)
                    // Let one seek land before correcting again on a slow connection.
                    if (needsSeek && (!playing || lastSeekAt == 0L || now - lastSeekAt >= 1_500L || abs(drift) > 3_000L)) {
                        seekingSince = now
                        decoder.seekTo(pictureSeekPosition(position, playing, music.speed, seekLatencyMs))
                        lastSeekAt = now
                    } else {
                        if (playing) targetSpeed = pictureSpeed(music.speed, drift)
                        if (!revealed && !needsSeek) {
                            revealed = true
                            onReady()
                        }
                        if (revealed) stalledSince = now
                    }
                }
                val downshift = lowerQuality
                if (downshift != null && now - stalledSince > 4_000L && decoder.playbackState == Player.STATE_BUFFERING) {
                    downshift()
                    break
                }
                if (now - stalledSince > 12_000L) {
                    onFailure()
                    break
                }
                if (decoder.playWhenReady != playing) decoder.playWhenReady = playing
                if (decoder.playbackParameters.speed != targetSpeed) decoder.setPlaybackSpeed(targetSpeed)
                delay(150L)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            onFailure()
        } finally {
            video?.release()
        }
    }
}
