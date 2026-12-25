package app.mooziac.ui.player

import app.mooziac.ui.chrome.rememberJamActions
import app.mooziac.ui.screens.onSwipe
import android.content.Intent
import android.content.res.Configuration
import android.media.audiofx.AudioEffect
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animate
import kotlinx.coroutines.Job
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AllInclusive
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.Equalizer
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Translate
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.Person
import androidx.compose.foundation.selection.toggleable
import app.mooziac.ui.chrome.RadioToggle
import app.mooziac.ui.chrome.RadioWaves
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import app.mooziac.ui.theme.mooziacSwitchColors
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material.icons.rounded.DeleteOutline
import app.mooziac.core.data.MooziacTrack
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacPlaylist
import app.mooziac.core.data.PlaybackPrefs
import app.mooziac.core.download.DownloadJob
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ProgressBarStyle
import app.mooziac.core.data.ProgressBarVisibility
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.playback.moved
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import app.mooziac.ui.chrome.SleepTimerSheet
import app.mooziac.ui.chrome.formatSleepRemaining
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.screens.Detail
import app.mooziac.ui.screens.SettingsDivider
import app.mooziac.ui.screens.artistDetail
import app.mooziac.ui.screens.artistForNavigation
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacTimecodeStyle
import app.mooziac.ui.theme.NowPlayingThemeBackdrop
import app.mooziac.ui.theme.NowPlayingThemeCdBayOverlay
import app.mooziac.ui.theme.VintageCoverFilter
import app.mooziac.ui.theme.isDeviceGlassCapable
import app.mooziac.ui.theme.liquidGlass
import app.mooziac.ui.theme.liquidBubbleHighlight
import app.mooziac.ui.theme.drawThemeDiscTreatment
import app.mooziac.ui.theme.nowPlayingThemeStyle
import coil3.compose.AsyncImage
import coil3.compose.AsyncImagePainter
import androidx.compose.runtime.key
import coil3.compose.rememberAsyncImagePainter
import coil3.request.ImageRequest
import coil3.request.crossfade
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.rememberUpdatedState
import kotlin.math.abs

internal fun dismissPlayer(distance: Float, height: Float, velocity: Float, density: Float): Boolean {
    val flick = density * 850f
    return velocity >= flick || (velocity > -flick && distance >= minOf(height * 0.24f, 152f * density))
}

internal enum class PlayerDismissal { RESTORE, CLOSE_LYRICS, COLLAPSE }

internal fun playerDismissal(dismiss: Boolean, showingLyrics: Boolean) = when {
    !dismiss -> PlayerDismissal.RESTORE
    showingLyrics -> PlayerDismissal.CLOSE_LYRICS
    else -> PlayerDismissal.COLLAPSE
}

private val SPEED_OPTIONS = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

/**
 * Clean Apple Music Liquid Glass Full-Screen Now Playing Sheet:
 * - Centered uncropped artwork card adapting smoothly to 1:1 album sleeves & 16:9 art without side slicing
 * - Uncluttered Apple Music surface: 3 transport buttons + 3 dock buttons (Lyrics | Jam | Up Next)
 * - Unified Apple Music drop-up Options menu (`...`) for Sleep Timer, Speed, Shuffle, Repeat, Autoplay, Playlist, Download & Share
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NowPlayingSheet(
    graph: AppGraph,
    previewCover: Painter?,
    state: PlayerUiState,
    progressStyle: ProgressBarStyle,
    progressVisibility: ProgressBarVisibility,
    onCollapse: () -> Unit,
    shown: Boolean = true,
    onTogglePlay: () -> Unit,
    onSeekTo: (Long) -> Unit,
    onNext: () -> Unit,
    onPrev: () -> Unit,
    onToggleLike: () -> Unit,
    menuVisible: Boolean,
    onOpenMenu: (PlayerMenu) -> Unit,
    onOpenFullJam: () -> Unit,
    onToggleRadio: () -> Unit,
) {
    val track = state.currentTrack ?: return
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val sheetBackdrop = rememberLayerBackdrop()
    val liveGlass = app.mooziac.ui.theme.isDeviceGlassCapable()
    val haptic = LocalHapticFeedback.current
    val haptics = rememberMooziacHaptics()
    val scope = rememberCoroutineScope()

    val jamSnap by graph.jamClient.snapshot.collectAsState()
    val playingFormat by graph.media.playingFormat.collectAsState()

    var showLyrics by remember { mutableStateOf(false) }
    var showJamSheet by remember { mutableStateOf(false) }
    var showAudioPipeline by remember { mutableStateOf(false) }

    BackHandler(enabled = showJamSheet) { showJamSheet = false }
    BackHandler(enabled = showAudioPipeline) { showAudioPipeline = false }

    val artworkScale by animateFloatAsState(
        targetValue = if (state.isPlaying) 1f else 0.91f,
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow, dampingRatio = 0.74f),
        label = "artworkScale",
    )

    // Keep a lyrics swipe on its own page, even while AnimatedContent is fading it out.
    val playerOffset = remember { mutableFloatStateOf(0f) }
    val lyricsOffset = remember { mutableFloatStateOf(0f) }
    var dragOffsetY by if (showLyrics) lyricsOffset else playerOffset
    var settle by remember { mutableStateOf<Job?>(null) }
    var closing by remember { mutableStateOf(false) }
    // True while the lyrics page is sliding down after it was dismissed.
    var lyricsClosing by remember { mutableStateOf(false) }
    val collapse by rememberUpdatedState(onCollapse)
    val cdDurationMs = state.durationMs.coerceAtLeast(1L)
    val cdProgress = (state.positionMs.toFloat() / cdDurationMs.toFloat()).coerceIn(0f, 1f)
    var isCdSeeking by remember(track.id) { mutableStateOf(false) }
    var cdSeekFraction by remember(track.id) { mutableFloatStateOf(0f) }
    val smoothProgressState = remember(track.id) { mutableFloatStateOf(cdProgress) }
    var seekGraceTargetMs by remember(track.id) { mutableStateOf<Long?>(null) }
    val cdClock = remember(track.id) {
        object {
            var syncPosMs = state.positionMs.toDouble()
            var syncNanos = System.nanoTime()
            var graceUntilNanos = 0L
        }
    }

    val lowPower = app.mooziac.ui.theme.LocalLowPower.current
    val animateDisc = shown && state.isPlaying && !showLyrics && !isCdSeeking &&
        tokens.nowPlayingTheme != NowPlayingTheme.FULL_ARTWORK && !lowPower
    LaunchedEffect(state.positionMs, track.id, animateDisc, cdDurationMs) {
        val now = System.nanoTime()
        val graceTarget = seekGraceTargetMs
        if (graceTarget != null) {
            if (kotlin.math.abs(state.positionMs - graceTarget) < 500L || now >= cdClock.graceUntilNanos) {
                seekGraceTargetMs = null
            } else {
                return@LaunchedEffect
            }
        }
        val currentLiveMs = smoothProgressState.floatValue.toDouble() * cdDurationMs
        val incomingMs = state.positionMs.toDouble()
        cdClock.syncPosMs = if (state.isPlaying && !isCdSeeking && kotlin.math.abs(incomingMs - currentLiveMs) < 350.0) {
            currentLiveMs * 0.5 + incomingMs * 0.5
        } else {
            incomingMs
        }
        cdClock.syncNanos = now
        if (!animateDisc && !isCdSeeking) {
            smoothProgressState.floatValue = (state.positionMs.toFloat() / cdDurationMs.toFloat()).coerceIn(0f, 1f)
        }
    }

    LaunchedEffect(animateDisc, track.id, state.speed, cdDurationMs) {
        if (!animateDisc) return@LaunchedEffect
        if (seekGraceTargetMs == null) {
            cdClock.syncPosMs = state.positionMs.toDouble()
            cdClock.syncNanos = System.nanoTime()
        }
        while (true) {
            withFrameNanos { frameNanos ->
                val elapsedMs = ((frameNanos - cdClock.syncNanos) / 1_000_000.0).coerceIn(0.0, 350.0)
                val liveMs = (cdClock.syncPosMs + elapsedMs * state.speed).coerceIn(0.0, cdDurationMs.toDouble())
                smoothProgressState.floatValue = (liveMs / cdDurationMs.toDouble()).toFloat().coerceIn(0f, 1f)
            }
        }
    }

    var scrubFraction by remember(track.id) { mutableStateOf<Float?>(null) }
    val displayedPositionMs = when {
        scrubFraction != null -> ((scrubFraction ?: cdProgress) * cdDurationMs).toLong()
        isCdSeeking -> (cdSeekFraction * cdDurationMs).toLong()
        seekGraceTargetMs != null -> seekGraceTargetMs ?: state.positionMs
        else -> state.positionMs
    }
    val latestCdDurationMs by rememberUpdatedState(cdDurationMs)
    val latestCdSeekTo by rememberUpdatedState(onSeekTo)
    val displayedFraction = (displayedPositionMs.toFloat() / cdDurationMs).coerceIn(0f, 1f)
    var interactionTick by remember(track.id) { mutableStateOf(0) }
    var recentlyTouched by remember(track.id) { mutableStateOf(false) }
    val seeking = isCdSeeking || scrubFraction != null
    LaunchedEffect(interactionTick, seeking, track.id, progressVisibility) {
        if (progressVisibility == ProgressBarVisibility.INTERACTING && interactionTick > 0) {
            recentlyTouched = true
            if (!seeking) {
                kotlinx.coroutines.delay(2500L)
                recentlyTouched = false
            }
        }
    }
    val progressVisible = when (progressVisibility) {
        ProgressBarVisibility.ALWAYS -> true
        ProgressBarVisibility.INTERACTING -> recentlyTouched || seeking
        ProgressBarVisibility.HIDDEN -> false
    }
    val vinyl = progressStyle == ProgressBarStyle.VINYL
    // INTERACTING reveals the rail on touch, so it owns seeking for that entire gesture.
    val artworkSeeking = progressVisibility == ProgressBarVisibility.HIDDEN
    val latestNext by rememberUpdatedState(onNext)
    val vinylRingVisible by rememberUpdatedState(vinyl && progressVisible)

    fun commitCdSeek(targetMs: Long) {
        val clamped = targetMs.coerceIn(0L, latestCdDurationMs)
        val frac = (clamped.toFloat() / latestCdDurationMs.toFloat()).coerceIn(0f, 1f)
        smoothProgressState.floatValue = frac
        cdClock.syncPosMs = clamped.toDouble()
        cdClock.syncNanos = System.nanoTime()
        seekGraceTargetMs = clamped
        cdClock.graceUntilNanos = cdClock.syncNanos + 500_000_000L
        latestCdSeekTo(clamped)
    }
    val seekFraction: (Float) -> Unit = { fraction ->
        if (cdDurationMs > 1L) commitCdSeek((fraction * cdDurationMs).toLong())
    }
    val npTheme = tokens.nowPlayingTheme
    val themeStyle = remember(npTheme, state.meshColors, tokens.pureOledBlack) {
        nowPlayingThemeStyle(npTheme, state.meshColors, tokens.pureOledBlack)
    }
    val artPrimary = themeStyle.primaryAccent
    val artSecondary = themeStyle.secondaryAccent
    val jamAccent = if (npTheme == NowPlayingTheme.VINTAGE_BW) Color.White else Color(0xFF34C759)

    val config = LocalConfiguration.current
    val isLandscape = config.orientation == Configuration.ORIENTATION_LANDSCAPE || config.screenWidthDp > config.screenHeightDp

    var screenHeightPx by remember { mutableFloatStateOf(1000f) }
    fun setLyricsVisible(visible: Boolean) {
        if (closing || showLyrics == visible) return
        settle?.cancel()
        playerOffset.floatValue = 0f
        if (visible) lyricsOffset.floatValue = 0f
        showLyrics = visible
    }
    // Same spring as the Now Playing drop-down, so the lyrics page glides away instead of fading.
    fun closeLyrics(speed: Float) {
        if (closing || lyricsClosing || !showLyrics) return
        settle?.cancel()
        playerOffset.floatValue = 0f
        lyricsClosing = true
        showLyrics = false
        settle = scope.launch {
            try {
                animate(
                    initialValue = lyricsOffset.floatValue, targetValue = screenHeightPx, initialVelocity = speed,
                    animationSpec = spring(dampingRatio = 1f, stiffness = if (lowPower) 480f else 235f,
                        visibilityThreshold = 0.6f),
                ) { value, _ -> lyricsOffset.floatValue = value.coerceIn(0f, screenHeightPx) }
            } finally {
                lyricsClosing = false
                lyricsOffset.floatValue = 0f
            }
        }
    }
    fun settleSheet(dismiss: Boolean, speed: Float) {
        if (closing || lyricsClosing) return
        val action = playerDismissal(dismiss, showLyrics)
        if (action == PlayerDismissal.CLOSE_LYRICS) {
            closeLyrics(speed)
            return
        }
        settle?.cancel()
        closing = action == PlayerDismissal.COLLAPSE
        val target = if (closing) screenHeightPx else 0f
        settle = scope.launch {
            animate(
                initialValue = dragOffsetY, targetValue = target, initialVelocity = speed,
                animationSpec = spring(dampingRatio = 1f, stiffness = if (lowPower) 480f else 235f,
                    visibilityThreshold = 0.6f),
            ) { value, _ -> dragOffsetY = value.coerceIn(0f, screenHeightPx) }
            if (action == PlayerDismissal.COLLAPSE) collapse()
        }
    }
    BackHandler(enabled = shown && !menuVisible && !showJamSheet) { settleSheet(true, 0f) }
    Box(
        modifier = Modifier
            .fillMaxSize()
            .onSizeChanged { if (it.height > 0) screenHeightPx = it.height.toFloat() }
            // Track in stationary window coordinates, outside the layer following the finger.
            .pointerInput(screenHeightPx, lowPower, shown, showLyrics) {
                if (!shown) return@pointerInput
                val tracker = VelocityTracker()
                var sampleTime = 0L
                detectVerticalDragGestures(
                    onDragStart = {
                        if (!closing && !lyricsClosing) settle?.cancel()
                        tracker.resetTracking()
                    },
                    onDragEnd = {
                        // A flick followed by a hold should settle based on distance alone.
                        val elapsed = android.os.SystemClock.uptimeMillis() - sampleTime
                        val velocity = if (elapsed < 100L) tracker.calculateVelocity().y else 0f
                        settleSheet(dismissPlayer(dragOffsetY, screenHeightPx, velocity, density), velocity)
                    },
                    onDragCancel = { settleSheet(false, 0f) },
                ) { change, delta ->
                    if (!closing && !lyricsClosing) {
                        sampleTime = change.uptimeMillis
                        tracker.addPosition(sampleTime, change.position)
                        dragOffsetY = (dragOffsetY + delta).coerceIn(0f, screenHeightPx)
                    }
                }
            },
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val y = playerOffset.floatValue
                    translationY = y
                    val frac = (y / (screenHeightPx * 0.6f)).coerceIn(0f, 1f)
                    val s = 1f - frac * 0.10f
                    scaleX = s
                    scaleY = s
                    if (frac > 0f && liveGlass) {
                        shape = RoundedCornerShape((frac * 36f).dp)
                        clip = true
                    } else {
                        clip = false
                    }
                }
                .pointerInput(progressVisibility, track.id) {
                    if (progressVisibility == ProgressBarVisibility.INTERACTING) {
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                            interactionTick++
                        }
                    }
                }
                .pointerInput(track.id, showLyrics, shown) {
                    if (showLyrics || !shown) return@pointerInput
                    // The rail and disc consume their own drags before the sheet sees them.
                    var distance = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { distance = 0f },
                        onDragEnd = {
                            val threshold = (size.width * 0.18f).coerceIn(48.dp.toPx(), 88.dp.toPx())
                            when {
                                distance <= -threshold -> latestNext()
                                distance >= threshold -> graph.player.skipToPreviousTrack()
                            }
                        },
                    ) { change, amount ->
                        change.consume()
                        distance += amount
                    }
                }
        ) {
            val isFullArtworkTheme = npTheme == NowPlayingTheme.FULL_ARTWORK
            val hasArtwork = track.artworkUrl.isNotBlank() || !track.isLocal
            val coverRequest = remember(context, track.id, track.artworkUrl, isFullArtworkTheme, lowPower) {
                val pixels = if (lowPower) 1080 else if (isFullArtworkTheme) 1440 else 1200
                ImageRequest.Builder(context)
                    .data(ArtworkUrl.highRes(track.artworkUrl, track.id, pixels))
                    .size(pixels, pixels)
                    .precision(coil3.size.Precision.INEXACT)
                    .crossfade(false)
                    .build()
            }
            val fullCover = key(track.id, track.artworkUrl) { rememberAsyncImagePainter(coverRequest) }
            val coverState by fullCover.state.collectAsState()
            val coverPainter = if (coverState is AsyncImagePainter.State.Success) fullCover else previewCover ?: fullCover
            Box(Modifier.fillMaxSize().then(if (liveGlass) Modifier.layerBackdrop(sheetBackdrop) else Modifier)) {
                if (isFullArtworkTheme) {
                    FullArtworkBackdrop(
                        painter = coverPainter,
                        base = if (tokens.pureOledBlack) Color.Black else lerp(themeStyle.bgTop, Color.Black, 0.72f),
                        landscape = isLandscape,
                    )
                } else {
                    NowPlayingThemeBackdrop(
                        theme = npTheme,
                        style = themeStyle,
                        meshColors = state.meshColors,
                        pureOledBlack = tokens.pureOledBlack,
                    )
                    if (npTheme == NowPlayingTheme.DEFAULT && hasArtwork) {
                        ArtworkGlass(coverPainter, opacity = 0.25f)
                    }
                }
            }

            CompositionLocalProvider(LocalLayerBackdrop provides sheetBackdrop) {
                val playerContent: @Composable ColumnScope.() -> Unit = {
                    val sleepActive = state.sleepAtEndOfTrack || state.sleepTimerRemainingSec != null
                    if (sleepActive || state.isRadioActive || jamSnap.isConnected) {
                        Row(
                            modifier = Modifier.heightIn(min = 38.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (sleepActive) {
                                Row(
                                    modifier = Modifier
                                        .clickable { onOpenMenu(PlayerMenu.SLEEP) }
                                        .padding(horizontal = 11.dp, vertical = 5.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = artPrimary, modifier = Modifier.size(13.dp))
                                    Text(
                                        text = if (state.sleepAtEndOfTrack) "End of song" else formatSleepRemaining(state.sleepTimerRemainingSec ?: 0),
                                        style = MooziacTimecodeStyle,
                                        color = themeStyle.textPrimary,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                            if (state.isRadioActive) {
                                Row(
                                    modifier = Modifier
                                        .toggleable(value = true, role = androidx.compose.ui.semantics.Role.Switch,
                                            onValueChange = { onToggleRadio() })
                                        .padding(horizontal = 11.dp, vertical = 5.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    RadioWaves(artPrimary, Modifier.size(17.dp), animate = !menuVisible && !showJamSheet)
                                    Text(
                                        text = "Radio",
                                        style = MooziacTimecodeStyle,
                                        color = themeStyle.textPrimary,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                            if (jamSnap.isConnected) {
                                Row(
                                    modifier = Modifier
                                        .clickable { showJamSheet = true }
                                        .padding(horizontal = 11.dp, vertical = 5.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    Box(modifier = Modifier.size(7.dp).clip(CircleShape).background(jamAccent))
                                    Text(
                                        text = "LOUNGE ${jamSnap.code}",
                                        style = MooziacTimecodeStyle,
                                        color = themeStyle.textPrimary,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                }
                            }
                        }
                    }

                    val cdDiscContent: @Composable (Modifier) -> Unit = { discBoxModifier ->
                        fun touchAngleDeg(x: Float, y: Float, w: Float, h: Float): Float {
                            val rad = kotlin.math.atan2((y - h / 2f).toDouble(), (x - w / 2f).toDouble())
                            return Math.toDegrees(rad).toFloat()
                        }

                        // Outer recessed CD-player bay embedded into the glass backdrop
                        Box(
                            modifier = discBoxModifier.scale(artworkScale).then(
                                if (artworkSeeking || (vinyl && progressVisible)) {
                                    Modifier.seekSemantics(displayedFraction, seekFraction)
                                } else Modifier,
                            ),
                            contentAlignment = Alignment.Center,
                        ) {
                            NowPlayingThemeCdBayOverlay(theme = npTheme)
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .pointerInput(track.id, artworkSeeking, vinyl) {
                                        awaitEachGesture {
                                            val down = awaitFirstDown(requireUnconsumed = false)
                                            val w = size.width.toFloat()
                                            val h = size.height.toFloat()
                                            val radius = minOf(w, h) / 2f
                                            val dist = kotlin.math.hypot(down.position.x - w / 2f, down.position.y - h / 2f)
                                            if (dist > radius) return@awaitEachGesture
                                            val onProgressRing = vinylRingVisible && dist >= radius - 12.dp.toPx()
                                            if ((!artworkSeeking && !onProgressRing) || dist < radius * 0.18f) {
                                                // Swiping across the disc never skips a song. Leave vertical dismissal alone.
                                                val start = awaitHorizontalTouchSlopOrCancellation(down.id) { change, _ ->
                                                    change.consume()
                                                } ?: return@awaitEachGesture
                                                horizontalDrag(start.id) { it.consume() }
                                                return@awaitEachGesture
                                            }
                                            down.consume()
                                            var lastAngle = touchAngleDeg(down.position.x, down.position.y, w, h)
                                            val startFraction = smoothProgressState.floatValue
                                            var accumFraction = startFraction
                                            var lastHapticBucket = (startFraction * 20f).toInt()
                                            isCdSeeking = true
                                            cdSeekFraction = accumFraction
                                            try {
                                                val completed = drag(down.id) { change ->
                                                    change.consume()
                                                    val curDist = kotlin.math.hypot(change.position.x - w / 2f, change.position.y - h / 2f)
                                                    if (curDist >= radius * 0.10f) {
                                                        val newAngle = touchAngleDeg(change.position.x, change.position.y, w, h)
                                                        val deltaDeg = ((newAngle - lastAngle + 540f) % 360f) - 180f
                                                        accumFraction = (accumFraction + deltaDeg / 360f).coerceIn(0f, 1f)
                                                        cdSeekFraction = accumFraction
                                                        lastAngle = newAngle
                                                        val bucket = (accumFraction * 20f).toInt()
                                                        if (bucket != lastHapticBucket) {
                                                            lastHapticBucket = bucket
                                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                                        }
                                                    }
                                                }
                                                if (completed && accumFraction != startFraction) {
                                                    commitCdSeek((accumFraction * latestCdDurationMs).toLong())
                                                }
                                            } finally {
                                                isCdSeeking = false
                                            }
                                        }
                                    }
                                    .shadow(28.dp, CircleShape, ambientColor = Color.Black.copy(0.6f), spotColor = Color.Black.copy(0.75f))
                                    .clip(CircleShape)
                                    .background(
                                        Brush.radialGradient(
                                            colors = listOf(
                                                Color.Black.copy(alpha = 0.55f),
                                                Color.Black.copy(alpha = 0.28f),
                                            ),
                                        ),
                                    )
                                    .border(
                                        width = when {
                                            isCdSeeking -> 3.dp
                                            npTheme == NowPlayingTheme.DEFAULT -> 1.5.dp
                                            else -> 2.2.dp
                                        },
                                        color = if (isCdSeeking) artPrimary.copy(alpha = 0.92f) else themeStyle.cdRimColor,
                                        shape = CircleShape,
                                    )
                                    .padding(7.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                val discBackdrop = rememberLayerBackdrop()
                                // Optical CD disc rotating frame-by-frame according to song progress (0°..360°)
                                Box(
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .then(if (liveGlass) Modifier.layerBackdrop(discBackdrop) else Modifier)
                                        .graphicsLayer {
                                            val p = scrubFraction ?: if (isCdSeeking) cdSeekFraction else smoothProgressState.floatValue
                                            rotationZ = p * 360f
                                        }
                                        .clip(CircleShape)
                                        .background(Color(0xFF141418))
                                        .border(0.5.dp, Color.White.copy(alpha = 0.14f), CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (hasArtwork) {
                                        Image(
                                            painter = coverPainter,
                                            colorFilter = if (npTheme == NowPlayingTheme.VINTAGE_BW) VintageCoverFilter else null,
                                            contentDescription = track.title,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    } else {
                                        Icon(Icons.Rounded.MusicNote, null, tint = artPrimary, modifier = Modifier.size(72.dp))
                                    }

                                    // Subtle CD optical sheen + concentric disc rings
                                    val cdSheenBrush = remember {
                                        Brush.sweepGradient(
                                            0f to Color.Transparent,
                                            0.12f to Color.White.copy(alpha = 0.14f),
                                            0.26f to Color.Transparent,
                                            0.58f to Color.Transparent,
                                            0.68f to Color.White.copy(alpha = 0.11f),
                                            0.82f to Color.Transparent,
                                            1f to Color.Transparent,
                                        )
                                    }
                                    Canvas(modifier = Modifier.fillMaxSize()) {
                                        val r = size.minDimension / 2f
                                        if (npTheme != NowPlayingTheme.VINTAGE_BW) drawCircle(brush = cdSheenBrush)
                                        drawThemeDiscTreatment(theme = npTheme)
                                        drawCircle(
                                            color = Color.White.copy(alpha = 0.14f),
                                            radius = r * 0.985f,
                                            style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.2.dp.toPx()),
                                        )
                                        drawCircle(
                                            color = Color.White.copy(alpha = 0.08f),
                                            radius = r * 0.88f,
                                            style = androidx.compose.ui.graphics.drawscope.Stroke(width = 0.8.dp.toPx()),
                                        )
                                    }
                                }

                                // The hub samples the rotating cover but its clock stays upright.
                                Box(
                                    modifier = Modifier
                                        .size(74.dp)
                                        .liquidGlass(
                                            backdrop = discBackdrop,
                                            shape = CircleShape,
                                            blurScale = 0.72f,
                                            tintColor = themeStyle.hubInnerColor,
                                            tintAlpha = 0.32f,
                                            luminance = 0.26f,
                                            elevation = 5.dp,
                                        )
                                        .clip(CircleShape)
                                        .background(Brush.verticalGradient(
                                            0f to Color.White.copy(alpha = 0.17f),
                                            0.38f to Color.Black.copy(alpha = 0.38f),
                                            0.75f to Color.Black.copy(alpha = 0.42f),
                                            1f to Color.White.copy(alpha = 0.08f),
                                        ))
                                        .liquidBubbleHighlight(isDark = true, cornerFraction = 0.5f) { 0.95f }
                                        .border(1.dp, Brush.linearGradient(listOf(
                                            Color.White.copy(0.82f), Color.White.copy(0.09f), Color.White.copy(0.48f),
                                        )), CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (progressVisible && !vinyl) Canvas(Modifier.fillMaxSize().padding(5.dp)) {
                                        val stroke = androidx.compose.ui.graphics.drawscope.Stroke(
                                            width = 1.3.dp.toPx(),
                                            cap = androidx.compose.ui.graphics.StrokeCap.Round,
                                        )
                                        drawCircle(Color.White.copy(0.16f), style = stroke)
                                        val progress = scrubFraction ?: if (isCdSeeking) cdSeekFraction else smoothProgressState.floatValue
                                        drawArc(
                                            color = if (isCdSeeking) artPrimary else Color.White.copy(0.80f),
                                            startAngle = -90f,
                                            sweepAngle = 360f * progress.coerceIn(0f, 1f),
                                            useCenter = false,
                                            style = stroke,
                                        )
                                    }
                                    Text(
                                        text = formatTime(displayedPositionMs),
                                        style = MooziacTimecodeStyle.copy(
                                            shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(0.7f), Offset(0f, 1f), 4f),
                                        ),
                                        fontSize = if (displayedPositionMs >= 3_600_000L) 11.sp else 14.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = Color.White,
                                        maxLines = 1,
                                    )
                                }
                            }
                            if (vinyl && progressVisible) {
                                Canvas(Modifier.matchParentSize()) {
                                    drawVinylProgress(
                                        scrubFraction ?: if (isCdSeeking) cdSeekFraction else smoothProgressState.floatValue,
                                        artPrimary,
                                        themeStyle.textPrimary.copy(0.28f),
                                    )
                                }
                            }
                        }
                    }

                    val coverControls: @Composable () -> Unit = {
                        val hiddenSeek = if (artworkSeeking) {
                            Modifier.coverHoldSeek(track.id, displayedFraction, { scrubFraction = it }, seekFraction)
                        } else Modifier
                        Box(
                            modifier = Modifier.fillMaxSize().then(hiddenSeek),
                            contentAlignment = if (isLandscape) Alignment.Center else Alignment.BottomCenter,
                        ) {
                            if (vinyl && progressVisible) {
                                Box(
                                    modifier = Modifier.padding(12.dp).size(78.dp)
                                        .seekGestures(track.id, displayedFraction, { scrubFraction = it }, seekFraction, progressStyle)
                                        .liquidGlass(sheetBackdrop, CircleShape, tintColor = Color.Black, tintAlpha = 0.38f)
                                        .background(Color.Black.copy(0.28f), CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    ProgressTrack(
                                        style = progressStyle, fraction = displayedFraction, ink = Color.White,
                                        primary = artPrimary, secondary = artSecondary,
                                        modifier = Modifier.fillMaxSize().padding(3.dp),
                                    )
                                    Text(formatTime(displayedPositionMs), color = Color.White, style = MooziacTimecodeStyle)
                                }
                            } else if (scrubFraction != null && !progressVisible) {
                                Text(
                                    formatTime(displayedPositionMs), color = Color.White, style = MooziacTimecodeStyle,
                                    modifier = Modifier.padding(12.dp).background(Color.Black.copy(0.55f), CircleShape)
                                        .padding(horizontal = 14.dp, vertical = 8.dp),
                                )
                            }
                        }
                    }

                    val playerControlsContent: @Composable (Boolean) -> Unit = { compact ->
                        // Title + Artist on left | Favorite & Apple Music '...' Drop-up Pill on right
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = track.title,
                                    color = themeStyle.textPrimary,
                                    fontFamily = AppDisplayFontFamily,
                                    fontSize = if (compact) 20.sp else 22.sp,
                                    fontWeight = FontWeight.Bold,
                                    letterSpacing = (-0.4).sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = if (lowPower) Modifier else Modifier.basicMarquee(),
                                )
                                Spacer(Modifier.height(2.dp))
                                Text(
                                    text = track.artist.ifBlank { "Mooziac" },
                                    color = themeStyle.textSecondary,
                                    fontSize = if (compact) 14.5.sp else 15.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }

                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                AudioOutputIconButton(
                                    tint = themeStyle.controlTint.copy(alpha = 0.84f),
                                    onFallback = { onOpenMenu(PlayerMenu.SOUND) },
                                )
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(CircleShape)
                                        .clickable {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            onToggleLike()
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = if (track.isLiked) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                        contentDescription = if (track.isLiked) "Remove favorite" else "Favorite",
                                        tint = if (track.isLiked) artPrimary else themeStyle.controlTint.copy(alpha = 0.88f),
                                        modifier = Modifier.size(19.dp),
                                    )
                                }
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(CircleShape)
                                        .clickable { onOpenMenu(PlayerMenu.OPTIONS) },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.MoreHoriz,
                                        contentDescription = "More options",
                                        tint = themeStyle.controlTint.copy(alpha = 0.90f),
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                            }
                        }

                        androidx.compose.animation.AnimatedVisibility(
                            visible = progressVisible && !vinyl,
                            enter = fadeIn(tween(150)) + expandVertically(tween(180)),
                            exit = fadeOut(tween(240)) + shrinkVertically(tween(240)),
                        ) {
                            Column(modifier = Modifier.fillMaxWidth()) {
                                Spacer(Modifier.height(if (compact) 4.dp else 8.dp))
                                ProgressTrack(
                                    style = progressStyle,
                                    fraction = displayedFraction,
                                    playing = state.isPlaying,
                                    scrubbing = scrubFraction != null,
                                    primary = artPrimary,
                                    secondary = artSecondary,
                                    ink = themeStyle.textPrimary,
                                    modifier = Modifier.fillMaxWidth().height(40.dp).seekGestures(
                                        trackId = track.id,
                                        fraction = displayedFraction,
                                        onScrub = { scrubFraction = it },
                                        onSeek = seekFraction,
                                        railStyle = progressStyle,
                                    ),
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = formatTime(displayedPositionMs),
                                        style = MooziacTimecodeStyle,
                                        color = themeStyle.textSecondary,
                                    )
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        if (state.speed != 1f) {
                                            Text(
                                                text = "${"%.2f".format(state.speed)}×",
                                                style = MooziacTimecodeStyle,
                                                color = artPrimary,
                                                fontWeight = FontWeight.SemiBold,
                                            )
                                        }
                                        val showQualityBadge = remember(
                                            shown,
                                            track.id,
                                            state.isUpgradingQuality,
                                            state.activeQualitySource,
                                            playingFormat,
                                        ) {
                                            app.mooziac.core.stream.ExternalAudioProvider.isEnabled(context) ||
                                                state.isUpgradingQuality ||
                                                state.activeQualitySource != null
                                        }
                                        if (showQualityBadge) {
                                            AudioFormatBadge(
                                                format = playingFormat,
                                                isUpgrading = state.isUpgradingQuality,
                                                textPrimary = themeStyle.textPrimary,
                                                textSecondary = themeStyle.textSecondary,
                                                accent = artPrimary,
                                                onClick = { showAudioPipeline = true },
                                            )
                                        }
                                    }
                                    Text(
                                        text = "-${formatTime((cdDurationMs - displayedPositionMs).coerceAtLeast(0L))}",
                                        style = MooziacTimecodeStyle,
                                        color = themeStyle.textSecondary,
                                    )
                                }
                            }
                        }

                        Spacer(Modifier.height(if (compact) 12.dp else 18.dp))

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val skipSize = if (compact) 36.dp else 42.dp
                            val skipTarget = Modifier.size(if (compact) 48.dp else 56.dp)
                            SkipTrackButton(forward = false, themeStyle.controlTint, onPrev, skipTarget, skipSize)
                            PlayPauseButton(state.showsPause, themeStyle.controlTint, onTogglePlay,
                                modifier = Modifier.size(if (compact) 64.dp else 76.dp),
                                iconSize = if (compact) 38.dp else 44.dp,
                                enabled = !state.isLoading, loading = state.showsLoadingRing)
                            SkipTrackButton(forward = true, themeStyle.controlTint, onNext, skipTarget, skipSize)
                        }

                        Spacer(Modifier.height(if (compact) 12.dp else 18.dp))

                        // Minimal Apple Music 3-Button Bottom Dock: Lyrics | Listen together | Up Next
                        Row(
                            modifier = Modifier
                                .fillMaxWidth(if (compact) 0.86f else 0.76f)
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            IconButton(onClick = { haptics.tab(); setLyricsVisible(true) }) {
                                Icon(
                                    AppleLyricsIcon,
                                    contentDescription = "Lyrics",
                                    tint = themeStyle.controlTint.copy(0.84f),
                                )
                            }
                            IconButton(onClick = { haptics.tab(); showJamSheet = true }) {
                                Icon(
                                    Icons.Rounded.Group,
                                    contentDescription = "Listen together",
                                    tint = if (jamSnap.isConnected) jamAccent else themeStyle.controlTint.copy(0.84f),
                                )
                            }
                            IconButton(onClick = { haptics.tab(); onOpenMenu(PlayerMenu.QUEUE) }) {
                                Icon(Icons.AutoMirrored.Rounded.QueueMusic, contentDescription = "Playing Next", tint = themeStyle.controlTint.copy(0.84f))
                            }
                        }
                    }

                    if (isLandscape) {
                        Spacer(Modifier.height(6.dp))
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth()
                                .padding(horizontal = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(24.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .weight(1.05f)
                                    .fillMaxHeight(),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (isFullArtworkTheme) {
                                    coverControls()
                                } else {
                                    cdDiscContent(
                                        Modifier
                                            .padding(8.dp)
                                            .aspectRatio(1f, matchHeightConstraintsFirst = true),
                                    )
                                }
                            }
                            Column(
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxHeight()
                                    .verticalScroll(rememberScrollState()),
                                verticalArrangement = Arrangement.Center,
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                playerControlsContent(true)
                            }
                        }
                    } else {
                        Box(
                            modifier = Modifier.weight(1f).fillMaxWidth(),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (isFullArtworkTheme) {
                                coverControls()
                            } else {
                                Box(Modifier.fillMaxWidth(0.94f), contentAlignment = Alignment.Center) {
                                    cdDiscContent(Modifier.aspectRatio(1f))
                                }
                            }
                        }
                        Spacer(Modifier.height(12.dp))
                        playerControlsContent(false)
                    }
                }

                // Keep the outgoing lyrics at full height while the player controls return.
                val page = Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp, vertical = 10.dp)
                // Both pages stay composed during a transition: the player fades in under the lyrics
                // page while it slides down with the same spring as the Now Playing drop-down.
                val playerAlpha by animateFloatAsState(
                    targetValue = if (showLyrics) 0f else 1f,
                    animationSpec = tween(200),
                    label = "playerPageAlpha",
                )
                val lyricsFade by animateFloatAsState(
                    targetValue = if (showLyrics) 1f else 0f,
                    animationSpec = tween(200),
                    label = "lyricsPageAlpha",
                )
                Box(Modifier.fillMaxSize()) {
                    if (playerAlpha > 0f) {
                        Column(
                            page.graphicsLayer { alpha = playerAlpha },
                            horizontalAlignment = Alignment.CenterHorizontally,
                            content = playerContent,
                        )
                    }
                    if (showLyrics || lyricsClosing) {
                        // The blurred cover extends past the edges. Clip it to the moving page.
                        Box(Modifier.fillMaxSize().graphicsLayer {
                            translationY = lyricsOffset.floatValue
                            alpha = if (lyricsClosing) 1f else lyricsFade
                        }.clipToBounds()) {
                            LyricsGlassBackdrop(
                                painter = coverPainter.takeIf { hasArtwork },
                                pureBlack = tokens.pureOledBlack,
                                grayscale = npTheme == NowPlayingTheme.VINTAGE_BW,
                            )
                            Column(page, horizontalAlignment = Alignment.CenterHorizontally) {
                                val lyricCtx = LocalContext.current
                                var showLyricsLangMenu by remember { mutableStateOf(false) }
                                var activeLyricsLang by remember {
                                    mutableStateOf(app.mooziac.core.lyrics.LyricsSettings.lyricsLanguage)
                                }
                                Box(modifier = Modifier.fillMaxWidth()) {
                                    IconButton(
                                        onClick = { haptics.tab(); closeLyrics(0f) },
                                        modifier = Modifier.align(Alignment.Center),
                                    ) {
                                        Icon(
                                            Icons.Rounded.ExpandMore,
                                            contentDescription = "Close lyrics",
                                            tint = Color.White.copy(alpha = 0.85f),
                                            modifier = Modifier.size(30.dp),
                                        )
                                    }
                                    Box(modifier = Modifier.align(Alignment.CenterEnd).padding(end = 6.dp)) {
                                        IconButton(onClick = { haptics.click(); showLyricsLangMenu = true }) {
                                            Icon(
                                                Icons.Rounded.Translate,
                                                contentDescription = "Lyrics Language",
                                                tint = if (activeLyricsLang.isNotBlank()) tokens.accent else Color.White.copy(alpha = 0.82f),
                                                modifier = Modifier.size(21.dp),
                                            )
                                        }
                                        DropdownMenu(
                                            expanded = showLyricsLangMenu,
                                            onDismissRequest = { showLyricsLangMenu = false },
                                            containerColor = tokens.dialogSurface,
                                        ) {
                                            app.mooziac.core.lyrics.LyricsSettings.LYRICS_LANGUAGES.forEach { (tag, label) ->
                                                DropdownMenuItem(
                                                    text = {
                                                        Text(
                                                            text = if (tag == activeLyricsLang) "✓ $label" else label,
                                                            color = if (tag == activeLyricsLang) tokens.accent else tokens.textPrimary,
                                                            fontWeight = if (tag == activeLyricsLang) FontWeight.Bold else FontWeight.Normal,
                                                        )
                                                    },
                                                    onClick = {
                                                        showLyricsLangMenu = false
                                                        activeLyricsLang = tag
                                                        app.mooziac.core.lyrics.LyricsSettings.setLyricsLanguage(lyricCtx, tag)
                                                        graph.player.reloadCurrentLyrics()
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                                val moving by remember { derivedStateOf { lyricsOffset.floatValue > 0f } }
                                KaraokeLyricsStage(
                                    lyrics = state.lyrics,
                                    isLoading = state.isLyricsLoading,
                                    positionMs = state.positionMs,
                                    onSeekTo = onSeekTo,
                                    followPlayback = showLyrics && !moving && !closing,
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAudioPipeline) {
        val preferredOutput by graph.player.preferredOutput.collectAsState()
        AudioPipelineDialog(
            track = track,
            format = playingFormat,
            sourceLabel = state.activeQualitySource ?: if (track.isLocal) "Local File" else "YouTube Music",
            isUpgrading = state.isUpgradingQuality,
            preferredOutput = preferredOutput,
            onDismiss = { showAudioPipeline = false },
            onOpenEqualizer = {
                showAudioPipeline = false
                app.mooziac.ui.screens.showEqualizer = true
            },
        )
    }

    // Listen together Quick Sheet right inside Now Playing
    if (showJamSheet) {
        val jam = rememberJamActions(graph)
        var joinCode by remember { mutableStateOf("") }
        val fieldColors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = tokens.textPrimary,
            unfocusedTextColor = tokens.textPrimary,
            focusedLabelColor = tokens.accent,
            unfocusedLabelColor = tokens.textSecondary,
            cursorColor = tokens.accent,
            focusedBorderColor = tokens.accent,
            unfocusedBorderColor = tokens.fieldBorder,
            focusedContainerColor = tokens.fieldFill,
            unfocusedContainerColor = tokens.fieldFill,
        )
        ModalBottomSheet(
            onDismissRequest = { showJamSheet = false },
            containerColor = tokens.dialogSurface,
            sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        ) {
            Box(Modifier.fillMaxWidth()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp)
                        .padding(bottom = 28.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = if (jamSnap.isConnected) "Lounge ${jamSnap.code}" else "Listen together",
                            color = tokens.textPrimary,
                            fontFamily = AppDisplayFontFamily,
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        TextButton(onClick = {
                            showJamSheet = false
                            onOpenFullJam()
                        }) {
                            Text("Full View", color = tokens.accent, fontWeight = FontWeight.SemiBold)
                        }
                    }

                    if (jamSnap.isConnected) {
                        Text(
                            text = "${if (jamSnap.isHost) "Hosting" else "Joined"} • ${jamSnap.participants.size} listeners",
                            style = MooziacTimecodeStyle,
                            color = tokens.textSecondary,
                        )
                        app.mooziac.ui.screens.ReactionControls(graph)
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Button(
                                onClick = {
                                    val share = Intent(Intent.ACTION_SEND).apply {
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_TEXT, "Join my Mooziac Lounge ${jamSnap.code}: https://mooziac.pages.dev/jam/${jamSnap.code}")
                                    }
                                    context.startActivity(Intent.createChooser(share, "Share Lounge invite"))
                                },
                                colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.weight(1f),
                            ) { Text("Invite", fontWeight = FontWeight.SemiBold) }
                            OutlinedButton(
                                onClick = { graph.jamClient.disconnect() },
                                border = BorderStroke(1.dp, tokens.glassBorder),
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = Color(0xFFFF453A)),
                                shape = RoundedCornerShape(14.dp),
                            ) { Text("Leave", fontWeight = FontWeight.SemiBold) }
                        }
                    } else {
                        Button(
                            onClick = jam.create,
                            enabled = !jamSnap.isConnecting,
                            colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                            shape = RoundedCornerShape(14.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text("Start a Lounge with this song", fontWeight = FontWeight.SemiBold)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            OutlinedTextField(
                                value = joinCode,
                                onValueChange = { joinCode = it.uppercase().take(8) },
                                label = { Text("Lounge code") },
                                singleLine = true,
                                colors = fieldColors,
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.weight(1f),
                            )
                            OutlinedButton(
                                onClick = { jam.join(joinCode) },
                                enabled = !jamSnap.isConnecting && joinCode.trim().length >= 4,
                                border = BorderStroke(1.dp, tokens.glassBorder),
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = tokens.textPrimary),
                                shape = RoundedCornerShape(14.dp),
                            ) { Text("Join", fontWeight = FontWeight.SemiBold) }
                        }
                        if (jamSnap.isConnecting) {
                            CircularProgressIndicator(color = tokens.accent, modifier = Modifier.align(Alignment.CenterHorizontally))
                        }
                    }
                }
                if (jamSnap.isConnected) app.mooziac.ui.screens.PlayerReactions(graph,
                    Modifier.matchParentSize().padding(bottom = 78.dp))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PlayingNextSheet(graph: AppGraph, state: PlayerUiState, onDismiss: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    val player = graph.player
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 22.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column {
                    Text(
                        text = PlayerMenu.QUEUE.title,
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = 21.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    val queueSubtitle = when {
                        state.isRadioActive -> "Radio • ${state.queue.size} songs"
                        state.autoplayEnabled -> "Autoplay • ${state.queue.size} songs"
                        else -> "${state.queue.size} songs"
                    }
                    Text(
                        text = queueSubtitle,
                        color = tokens.textSecondary,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
                RadioToggle(state.isRadioActive, onToggle = { player.toggleRadio() })
            }

            Spacer(Modifier.height(12.dp))

            if (state.queueIndex + 1 < state.queue.size) {
                TextButton(onClick = player::clearUpcoming, modifier = Modifier.align(Alignment.End)) {
                    Text("Clear upcoming", color = tokens.accent)
                }
            }
            // Properly aligned equal-width Apple Music Queue mode pills on their own row
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                QueueModePill(
                    icon = Icons.Rounded.Shuffle,
                    label = "Shuffle",
                    active = state.isShuffleEnabled,
                    modifier = Modifier.weight(1f),
                    onClick = player::toggleShuffle,
                )
                QueueModePill(
                    icon = if (state.repeatMode == MooziacRepeatMode.ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                    label = when (state.repeatMode) {
                        MooziacRepeatMode.OFF -> "Repeat"
                        MooziacRepeatMode.ALL -> "Repeat All"
                        MooziacRepeatMode.ONE -> "Repeat 1"
                    },
                    active = state.repeatMode != MooziacRepeatMode.OFF,
                    modifier = Modifier.weight(1f),
                    onClick = player::cycleRepeatMode,
                )
                QueueModePill(
                    icon = Icons.Rounded.AllInclusive,
                    label = "Autoplay",
                    active = state.autoplayEnabled,
                    modifier = Modifier.weight(1f),
                    onClick = player::toggleAutoplay,
                )
            }

            Spacer(Modifier.height(14.dp))

            val list = rememberLazyListState()
            // Each occurrence gets its own key, even if the same song is queued twice.
            // Keep existing keys when autoplay appends more tracks during a drag.
            var keys by remember { mutableStateOf(emptyList<Int>()) }
            val rowKeys = remember(keys, state.queue.size) {
                if (keys.size >= state.queue.size) keys else keys + (keys.size until state.queue.size)
            }
            val reorder = rememberReorderableLazyListState(list) { from, to ->
                if (player.moveInQueue(from.index, to.index, state.queue)) {
                    keys = rowKeys.moved(from.index, to.index)
                }
            }
            LazyColumn(
                state = list, modifier = Modifier.height(350.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                itemsIndexed(state.queue, key = { index, _ -> rowKeys[index] }) { idx, qTrack ->
                    ReorderableItem(reorder, key = rowKeys[idx]) { dragging ->
                        val active = idx == state.queueIndex
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(when {
                                    dragging -> lerp(tokens.dialogSurface, tokens.accent, 0.18f)
                                    active -> tokens.accent.copy(alpha = 0.16f)
                                    else -> Color.Transparent
                                })
                                .then(
                                    Modifier.onSwipe("$idx${qTrack.id}", onRight = { player.addToQueue(qTrack) }, onLeft = { player.removeFromQueue(idx) }),
                                )
                                .clickable {
                                    player.selectQueuedTrack(idx, qTrack.id)
                                }
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            AsyncImage(
                                model = ArtworkUrl.highRes(qTrack.artworkUrl, qTrack.id, 300),
                                contentDescription = qTrack.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.size(44.dp).clip(RoundedCornerShape(10.dp)),
                            )
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    qTrack.title,
                                    color = if (active) tokens.accent else tokens.textPrimary,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    qTrack.artist.ifBlank { "Mooziac" },
                                    color = tokens.textSecondary,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Icon(
                                Icons.Rounded.DragHandle, contentDescription = "Reorder ${qTrack.title}",
                                tint = if (dragging) tokens.accent else tokens.textSecondary,
                                modifier = Modifier.size(44.dp).draggableHandle().padding(10.dp),
                            )
                            if (!active) Text("✕", color = tokens.textSecondary, fontSize = 16.sp, modifier = Modifier.clickable { player.removeFromQueue(idx) }.padding(8.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun QueueModePill(
    icon: ImageVector,
    label: String,
    active: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    Row(
        modifier = modifier
            .height(38.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(if (active) tokens.accent.copy(alpha = 0.20f) else tokens.fieldFill)
            .border(1.dp, if (active) tokens.accent else tokens.glassBorder, RoundedCornerShape(14.dp))
            .clickable { onClick() }
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(icon, contentDescription = label, tint = if (active) tokens.accent else tokens.textSecondary, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(5.dp))
        Text(
            text = label,
            color = if (active) tokens.accent else tokens.textSecondary,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// Sample the same cover as the foreground, at reduced resolution to keep the blur inexpensive.
@Composable
private fun ArtworkGlass(painter: Painter, opacity: Float) {
    val hardwareBlur = isDeviceGlassCapable()
    val scale = if (hardwareBlur) 4f else 28f
    Box(
        modifier = Modifier.fillMaxSize().clip(androidx.compose.ui.graphics.RectangleShape)
            .drawWithCache {
                val reflection = Brush.linearGradient(
                    0f to Color.White.copy(0.08f),
                    0.32f to Color.Transparent,
                    0.61f to Color.Transparent,
                    0.76f to Color.White.copy(0.035f),
                    1f to Color.Transparent,
                    end = Offset(size.width, size.height * 0.55f),
                )
                val shade = Brush.verticalGradient(
                    0f to Color.Black.copy(0.20f),
                    0.34f to Color.Transparent,
                    1f to Color.Black.copy(0.46f),
                )
                onDrawWithContent {
                    drawContent()
                    drawRect(reflection)
                    drawRect(shade)
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Image(
            painter = painter,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(1f / scale)
                .graphicsLayer {
                    scaleX = scale * 1.10f
                    scaleY = scale * 1.10f
                    alpha = opacity
                    compositingStrategy = CompositingStrategy.Offscreen
                }
                .then(if (hardwareBlur) Modifier.blur(7.dp) else Modifier),
        )
    }
}

@Composable
private fun LyricsGlassBackdrop(painter: Painter?, pureBlack: Boolean, grayscale: Boolean) {
    Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        if (pureBlack) return@Box
        val hardwareBlur = isDeviceGlassCapable()
        // Draw the cover tiny and scale it up, so no details compete with the words.
        val scale = if (hardwareBlur) 12f else 28f
        if (painter != null) {
            Image(
                painter = painter,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                colorFilter = if (grayscale) VintageCoverFilter else null,
                modifier = Modifier.fillMaxSize(1f / scale)
                    .graphicsLayer {
                        scaleX = scale * 1.25f
                        scaleY = scale * 1.25f
                        compositingStrategy = CompositingStrategy.Offscreen
                    }
                    .then(if (hardwareBlur) Modifier.blur(10.dp) else Modifier),
            )
        }
        // Frosted layer: dark enough for white text, with a soft sheen at the top.
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
            0f to Color.White.copy(alpha = 0.10f),
            0.35f to Color.White.copy(alpha = 0.02f),
            1f to Color.Black.copy(alpha = 0.25f),
        )))
    }
}

@Composable
private fun FullArtworkBackdrop(
    painter: Painter,
    base: Color,
    landscape: Boolean,
) {
    BoxWithConstraints(Modifier.fillMaxSize().background(base)) {
        ArtworkGlass(painter, opacity = 0.48f)
        val cover = if (landscape) {
            Modifier.fillMaxHeight().fillMaxWidth(0.64f)
        } else {
            Modifier
                .fillMaxWidth()
                .padding(top = 8.dp)
                .height(minOf(maxHeight * 0.78f, maxWidth * 1.28f))
        }
        Box(cover) {
            Image(
                painter = painter,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                alignment = Alignment.Center,
                modifier = Modifier.fillMaxSize()
                    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithCache {
                        val sides = Brush.horizontalGradient(
                            0f to Color.Transparent,
                            0.05f to Color.White,
                            0.95f to Color.White,
                            1f to Color.Transparent,
                        )
                        val vertical = if (landscape) {
                            Brush.horizontalGradient(
                                0.50f to Color.White,
                                0.80f to Color.White.copy(alpha = 0.45f),
                                1f to Color.Transparent,
                            )
                        } else {
                            Brush.verticalGradient(
                                0f to Color.Transparent,
                                0.06f to Color.White,
                                0.84f to Color.White,
                                0.94f to Color.White.copy(alpha = 0.35f),
                                1f to Color.Transparent,
                            )
                        }
                        onDrawWithContent {
                            drawContent()
                            drawRect(sides, blendMode = BlendMode.DstIn)
                            drawRect(vertical, blendMode = BlendMode.DstIn)
                        }
                    },
            )
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(
            0f to Color.Black.copy(0.14f),
            0.08f to Color.Transparent,
            (if (landscape) 0.68f else 0.68f) to Color.Transparent,
            (if (landscape) 0.90f else 0.84f) to base.copy(if (landscape) 0.20f else 0.44f),
            1f to base.copy(if (landscape) 0.40f else 0.68f),
        )))
    }
}

enum class PlayerMenu(val title: String) {
    OPTIONS("Player options"), QUEUE("Playing Next"), TRACK("Track"), PLAYBACK("Playback"), SOUND("Sound & Equalizer"),
    SMART("Smart Playback"), PLAYLIST("Add to Playlist"), SLEEP("Sleep Timer"),
}

// Both the mini player's long press and Now Playing use this sheet.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerOptionsSheet(
    graph: AppGraph,
    state: PlayerUiState,
    menu: PlayerMenu,
    onOpenMenu: (PlayerMenu) -> Unit,
    onOpenArtist: (Detail) -> Unit,
    onDismiss: () -> Unit,
    playbackPrefs: PlaybackPrefs,
    activeDownload: DownloadJob?,
    onDownloadTrack: () -> Unit,
) {
    val track = state.currentTrack ?: return
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    val player = graph.player

    if (menu == PlayerMenu.QUEUE) {
        PlayingNextSheet(graph, state, onDismiss)
        return
    }

    if (menu == PlayerMenu.SLEEP) {
        SleepTimerSheet(
            state = state,
            onSelectMinutes = player::setSleepTimerMinutes,
            onSelectEndOfTrack = { player.setSleepAtEndOfTrack(true) },
            onCancelTimer = player::cancelSleepTimer,
            onDismiss = onDismiss,
        )
        return
    }

    if (menu == PlayerMenu.PLAYLIST) {
        PlaylistPicker(graph, track, onDismiss)
        return
    }
    val download by androidx.compose.runtime.produceState<app.mooziac.core.library.DownloadedAudio?>(null, track.id) {
        value = runCatching { graph.localLibrary.downloadFor(track) }.getOrNull()
    }

    fun openAudioIntent(intent: Intent) {
        runCatching { context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            .onFailure { Toast.makeText(context, "Not available on this phone", Toast.LENGTH_SHORT).show() }
    }

    val switchColors = mooziacSwitchColors(tokens)
    val isDarkSheet = !tokens.isLightSurface
    val cardGlass = if (isDarkSheet) Color.White.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.42f)
    val outerGlassBorder = if (isDarkSheet) Color.White.copy(alpha = 0.22f) else Color.White.copy(alpha = 0.65f)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.Transparent,
        scrimColor = Color.Black.copy(alpha = 0.22f),
        contentColor = tokens.textPrimary,
        dragHandle = null,
        shape = RoundedCornerShape(28.dp),
    ) {
        BackHandler(enabled = menu != PlayerMenu.OPTIONS) { onOpenMenu(PlayerMenu.OPTIONS) }
        Column(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp)
                .padding(bottom = 14.dp)
                .heightIn(max = LocalConfiguration.current.screenHeightDp.dp * 0.72f)
                .clip(RoundedCornerShape(28.dp))
                .background(if (isDarkSheet) Color(0xFF141216).copy(alpha = 0.90f) else Color(0xFFF6F7FA).copy(alpha = 0.92f))
                .border(0.75.dp, Color.White.copy(alpha = if (isDarkSheet) 0.18f else 0.60f), RoundedCornerShape(28.dp))
                .padding(horizontal = 14.dp, vertical = 12.dp),
        ) {
            Box(
                Modifier
                    .align(Alignment.CenterHorizontally)
                    .padding(bottom = 10.dp)
                    .width(36.dp)
                    .height(4.dp)
                    .clip(CircleShape)
                    .background(if (isDarkSheet) Color.White.copy(alpha = 0.32f) else Color.Black.copy(alpha = 0.22f)),
            )
            if (menu == PlayerMenu.OPTIONS) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier.size(56.dp).clip(RoundedCornerShape(10.dp))
                            .background(tokens.glassStrongFill),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = optionSecondary)
                        AsyncImage(
                            model = ArtworkUrl.highRes(track.artworkUrl, track.id, 300),
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    Column(Modifier.weight(1f)) {
                        Text(track.title, color = LocalMooziacTokens.current.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(track.artist.ifBlank { "Mooziac" }, color = optionSecondary, fontSize = 14.sp,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (track.album.isNotBlank()) {
                            Text(track.album, color = optionSecondary, fontSize = 12.5.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { onOpenMenu(PlayerMenu.OPTIONS) }) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back to player options")
                    }
                    Text(menu.title, fontFamily = AppDisplayFontFamily, fontWeight = FontWeight.Bold, fontSize = 19.sp)
                }
            }
            HorizontalDivider(
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                thickness = 0.5.dp,
                color = outerGlassBorder.copy(alpha = 0.4f),
            )
            val scroll = remember(menu) { androidx.compose.foundation.ScrollState(0) }
            Column(
                Modifier
                    .fillMaxWidth()
                    .verticalScroll(scroll),
            ) {
                when (menu) {
                    PlayerMenu.OPTIONS -> {
                        PlayerQuickActions(
                            state = state,
                            download = activeDownload,
                            onQueue = { onOpenMenu(PlayerMenu.QUEUE) },
                            onShuffle = player::toggleShuffle,
                            onRepeat = player::cycleRepeatMode,
                            onPlaylist = { onOpenMenu(PlayerMenu.PLAYLIST) },
                            onDownload = onDownloadTrack,
                        )
                        SettingsDivider()
                        track.artistForNavigation()?.let { artist ->
                            var opening by remember(track.id, artist) { mutableStateOf(false) }
                            if (opening) {
                                LaunchedEffect(track.id, artist) {
                                    val detail = artist.artistDetail()
                                    opening = false
                                    if (detail != null) onOpenArtist(detail)
                                    else Toast.makeText(context, "Couldn’t find this artist", Toast.LENGTH_SHORT).show()
                                }
                            }
                            PlayerOptionRow(Icons.Rounded.Person, "Go to Artist", onClick = { opening = true }) {
                                if (opening) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = tokens.accent)
                                else Icon(Icons.Rounded.ChevronRight, null, tint = optionSecondary)
                            }
                            SettingsDivider()
                        }
                        PlayerGroupRow(PlayerMenu.TRACK, Icons.Rounded.MusicNote,
                            if (download?.track?.id == track.id) "Playlist, delete download and share"
                            else "Playlist and sharing", onOpenMenu)
                        SettingsDivider()
                        PlayerGroupRow(PlayerMenu.PLAYBACK, Icons.Rounded.Speed, "Speed, autoplay and radio", onOpenMenu)
                        SettingsDivider()
                        PlayerGroupRow(PlayerMenu.SOUND, Icons.Rounded.Equalizer, "Output, presets and effects", onOpenMenu)
                        SettingsDivider()
                        PlayerGroupRow(PlayerMenu.SMART, Icons.Rounded.FastForward, "Skip silence and SponsorBlock", onOpenMenu)
                        SettingsDivider()
                        PlayerOptionRow(Icons.Rounded.Bedtime, PlayerMenu.SLEEP.title, onClick = { onOpenMenu(PlayerMenu.SLEEP) })
                    }
                    PlayerMenu.TRACK -> {
                        PlayerOptionRow(Icons.AutoMirrored.Rounded.PlaylistAdd, "Add to Playlist",
                            onClick = { onOpenMenu(PlayerMenu.PLAYLIST) })
                        download?.takeIf { it.track.id == track.id }?.let { song ->
                            SettingsDivider()
                            PlayerOptionRow(Icons.Rounded.DeleteOutline, "Delete Download", onClick = {
                                onDismiss()
                                graph.localLibrary.pendingDelete.value = song
                            })
                        }
                        SettingsDivider()
                        PlayerOptionRow(Icons.Rounded.Share, "Share", onClick = {
                            onDismiss()
                            if (track.isLocal) {
                                app.mooziac.ui.screens.shareAudio(context, track)
                                return@PlayerOptionRow
                            }
                            val link = "${track.title} — ${track.artist}\nhttps://music.youtube.com/watch?v=${track.id}"
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, link)
                            }
                            context.startActivity(Intent.createChooser(share, "Share Song"))
                        })
                    }
                    PlayerMenu.PLAYBACK -> {
                        PlaybackSpeedRow(state.speed, player::setSpeed)
                        SettingsDivider()
                        PlayerOptionRow(Icons.Rounded.AllInclusive, "Autoplay", onClick = player::toggleAutoplay) {
                            ModeStatus(if (state.autoplayEnabled) "On" else "Off", state.autoplayEnabled)
                        }
                        SettingsDivider()
                        RadioToggle(state.isRadioActive, onToggle = {
                            onDismiss()
                            player.toggleRadio()
                        }, menu = true)
                    }
                    PlayerMenu.SOUND -> {
                        AudioOutputRow(player, onDismiss)
                        SettingsDivider()
                        PlayerOptionRow(Icons.Rounded.Equalizer, "Equalizer", subtitle = "10-Band & System", onClick = {
                            onDismiss()
                            app.mooziac.ui.screens.showEqualizer = true
                        })
                        SettingsDivider()
                        VolumeBoostRow(switchColors)
                        SettingsDivider()
                        AudioEnhancementRows(switchColors)
                    }
                    PlayerMenu.SMART -> {
                        PlayerOptionRow(Icons.Rounded.SkipNext, "Skip Silence") {
                            Switch(checked = playbackPrefs.skipSilence, onCheckedChange = { scope.launch { graph.prefs.setSkipSilence(it) } }, colors = switchColors)
                        }
                        SettingsDivider()
                        PlayerOptionRow(Icons.Rounded.FastForward, "SponsorBlock Auto-Skip") {
                            Switch(checked = playbackPrefs.sponsorBlockEnabled, onCheckedChange = { scope.launch { graph.prefs.setSponsorBlock(it) } }, colors = switchColors)
                        }
                    }
                    PlayerMenu.QUEUE, PlayerMenu.PLAYLIST, PlayerMenu.SLEEP -> Unit // Handled by their own sheets above.
                }
            }
        }
    }
}

@Composable
private fun PlayerGroupRow(menu: PlayerMenu, icon: ImageVector, hint: String, open: (PlayerMenu) -> Unit) {
    PlayerOptionRow(icon, menu.title, hint, onClick = { open(menu) }) {
        Icon(Icons.Rounded.ChevronRight, null, tint = optionSecondary)
    }
}

@Composable
private fun PlaybackSpeedRow(speed: Float, select: (Float) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    fun label(value: Float) = value.toString().removeSuffix(".0") + "×"
    PlayerOptionRow(Icons.Rounded.Speed, "Playback Speed", onClick = { expanded = true }) {
        Box {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(label(speed), color = tokens.accent, fontWeight = FontWeight.SemiBold)
                Icon(Icons.Rounded.ExpandMore, null, tint = optionSecondary)
            }
            DropdownMenu(expanded, onDismissRequest = { expanded = false }, containerColor = tokens.dialogSurface) {
                SPEED_OPTIONS.forEach { option ->
                    val active = abs(speed - option) < 0.05f
                    DropdownMenuItem(
                        text = { Text(label(option), color = if (active) tokens.accent else tokens.textPrimary) },
                        onClick = {
                            expanded = false
                            haptics.tab()
                            select(option)
                        },
                    )
                }
            }
        }
    }
}

private val optionSecondary: Color @Composable get() = LocalMooziacTokens.current.textSecondary

@Composable
private fun ModeStatus(label: String, active: Boolean) {
    Text(label, color = if (active) LocalMooziacTokens.current.accent else optionSecondary,
        fontSize = 14.sp, fontWeight = FontWeight.Medium)
}

@Composable
internal fun PlayerOptionRow(
    icon: ImageVector,
    label: String,
    subtitle: String? = null,
    onClick: (() -> Unit)? = null,
    trailing: @Composable () -> Unit = {},
) {
    val haptics = rememberMooziacHaptics()
    Row(
        modifier = Modifier.fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable { haptics.click(); onClick() } else Modifier)
            .heightIn(min = 42.dp)
            .padding(horizontal = 10.dp, vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = LocalMooziacTokens.current.textSecondary, modifier = Modifier.size(21.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(label, color = LocalMooziacTokens.current.textPrimary, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium)
            if (subtitle != null) Text(subtitle, color = optionSecondary, fontSize = 12.sp, lineHeight = 16.sp)
        }
        trailing()
    }
}

internal fun formatTime(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val min = totalSec / 60L
    val sec = totalSec % 60L
    return "%d:%02d".format(min, sec)
}


@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlaylistPicker(graph: AppGraph, track: MooziacTrack, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    var playlists by remember { mutableStateOf(emptyList<MooziacPlaylist>()) }
    var showCreatePl by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        playlists = withContext(Dispatchers.IO) { graph.db.fetchPlaylists() }
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Add to Playlist", color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                TextButton(onClick = { showCreatePl = true }) {
                    Icon(Icons.Rounded.Add, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.size(4.dp))
                    Text("New", color = tokens.accent, fontWeight = FontWeight.SemiBold)
                }
            }
            if (playlists.isEmpty()) {
                Text("No playlists yet. Tap New to create one.", color = tokens.textSecondary, fontSize = 13.sp)
            } else {
                LazyColumn(modifier = Modifier.height(220.dp)) {
                    items(playlists, key = { it.id }) { pl ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .clickable {
                                    scope.launch(Dispatchers.IO) {
                                        graph.db.addTrackToPlaylist(pl.id, track)
                                        graph.accountSync.onTrackAddedToPlaylist(pl.id, track)
                                        withContext(Dispatchers.Main) {
                                            Toast.makeText(context, "Added to ${pl.name}", Toast.LENGTH_SHORT).show()
                                            onDismiss()
                                        }
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 12.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(pl.name, color = tokens.textPrimary, fontWeight = FontWeight.SemiBold)
                                if (pl.sourceUrl.startsWith("ytmusic:")) {
                                    Text("Synced with YouTube", color = tokens.accent, fontSize = 11.sp)
                                }
                            }
                            Text("${pl.trackCount} tracks", color = tokens.textSecondary, fontSize = 12.sp)
                        }
                    }
                }
            }
        }
    }
    if (showCreatePl) {
        var name by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { showCreatePl = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            title = { Text("New Playlist") },
            text = {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Playlist Name") },
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch(Dispatchers.IO) {
                        val id = graph.db.createPlaylist(name)
                        graph.db.addTrackToPlaylist(id, track)
                        withContext(Dispatchers.Main) {
                            showCreatePl = false
                            onDismiss()
                            Toast.makeText(context, "Added to new playlist", Toast.LENGTH_SHORT).show()
                        }
                    }
                }) { Text("Create", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { showCreatePl = false }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }
}

private fun formatAudioDeviceLabel(device: android.media.AudioDeviceInfo?): String = when (device?.type) {
    android.media.AudioDeviceInfo.TYPE_USB_DEVICE,
    android.media.AudioDeviceInfo.TYPE_USB_HEADSET -> "USB DAC · ${device.productName}"
    android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    android.media.AudioDeviceInfo.TYPE_BLE_HEADSET -> "Bluetooth · ${device.productName}"
    android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
    android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Headphones"
    android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Phone Speaker"
    else -> device?.productName?.toString()?.takeIf { it.isNotBlank() } ?: "System Default"
}

@Composable
private fun AudioPipelineDialog(
    track: MooziacTrack,
    format: String?,
    sourceLabel: String,
    isUpgrading: Boolean,
    preferredOutput: android.media.AudioDeviceInfo?,
    onDismiss: () -> Unit,
    onOpenEqualizer: () -> Unit,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    var deviceTick by remember { mutableStateOf(0) }

    DisposableEffect(context) {
        val am = context.getSystemService(android.media.AudioManager::class.java)
        val callback = object : android.media.AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out android.media.AudioDeviceInfo>) { deviceTick++ }
            override fun onAudioDevicesRemoved(removedDevices: Array<out android.media.AudioDeviceInfo>) { deviceTick++ }
        }
        am?.registerAudioDeviceCallback(callback, null)
        onDispose { am?.unregisterAudioDeviceCallback(callback) }
    }

    val spatial = remember(context, deviceTick, preferredOutput?.id) {
        app.mooziac.core.playback.SpatialAudioSupport.query(context)
    }
    val outputName = remember(context, deviceTick, preferredOutput?.id) {
        if (preferredOutput != null) {
            "${formatAudioDeviceLabel(preferredOutput)} (Selected)"
        } else {
            runCatching {
                val am = context.getSystemService(android.media.AudioManager::class.java)
                val outs = am?.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
                val chosen = outs.firstOrNull {
                    it.type == android.media.AudioDeviceInfo.TYPE_USB_DEVICE ||
                        it.type == android.media.AudioDeviceInfo.TYPE_USB_HEADSET ||
                        it.type == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                        it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET ||
                        it.type == android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        it.type == android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET
                } ?: outs.firstOrNull { it.type == android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                formatAudioDeviceLabel(chosen)
            }.getOrDefault("System Default")
        }
    }
    app.mooziac.core.playback.EqSettings.load(context)
    val eqPart = when {
        app.mooziac.core.playback.EqSettings.useSystemEq -> "System Equalizer"
        app.mooziac.core.playback.EqSettings.enabled -> "10-Band EQ (Float32)"
        else -> "Bypassed (Float32)"
    }
    val eqLabel = if (app.mooziac.core.playback.EqSettings.spatialEnabled) {
        "$eqPart · Widening ${(app.mooziac.core.playback.EqSettings.spatialWidth * 100).toInt()}%"
    } else eqPart

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        textContentColor = tokens.textPrimary,
        title = { Text("Audio Pipeline", fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    "${track.title} — ${track.artist.ifBlank { "Mooziac" }}",
                    color = tokens.textSecondary,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                PipelineRow("Source", if (isUpgrading) "Checking addons…" else sourceLabel, tokens.accent)
                PipelineRow("Format", format ?: "Resolving…", tokens.textPrimary)
                PipelineRow("Spatial / Atmos", spatial.summaryLine(), tokens.textPrimary)
                PipelineRow("Processing", eqLabel, tokens.textPrimary)
                PipelineRow("Output", outputName, tokens.textPrimary)
            }
        },
        confirmButton = {
            TextButton(onClick = onOpenEqualizer) { Text("Equalizer", color = tokens.accent) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Close", color = tokens.textSecondary) }
        },
    )
}

@Composable
private fun PipelineRow(label: String, value: String, valueColor: Color) {
    val tokens = LocalMooziacTokens.current
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(tokens.fieldFill)
            .padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Text(label.uppercase(), color = tokens.textTertiary, fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.5.sp)
        Spacer(Modifier.height(2.dp))
        Text(value, color = valueColor, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun AudioFormatBadge(
    format: String?,
    isUpgrading: Boolean = false,
    textPrimary: Color,
    textSecondary: Color,
    accent: Color,
    onClick: () -> Unit,
) {
    val raw = format?.trim()?.takeIf { it.isNotEmpty() }
    if (raw == null && !isUpgrading) return
    val upper = (raw ?: "").uppercase()
    val isAtmos = upper.contains("DOLBY ATMOS")
    val isLossless = upper.contains("LOSSLESS") || upper.contains("FLAC") || upper.contains("ALAC") || upper.contains("WAV") || upper.contains("AIFF")
    val isHiRes = isLossless && (
        upper.contains("24-BIT") ||
            upper.contains("32-BIT") ||
            upper.contains("88.2 KHZ") ||
            upper.contains("96 KHZ") ||
            upper.contains("176.4 KHZ") ||
            upper.contains("192 KHZ")
        )

    val (label, tint, bgAlpha, borderAlpha) = when {
        isUpgrading -> BadgeQuad("Upgrading…", accent, 0.16f, 0.50f)
        isAtmos -> BadgeQuad("Dolby Atmos", Color(0xFF7AD7F0), 0.16f, 0.45f)
        isHiRes -> BadgeQuad("Hi-Res Lossless", Color(0xFFFFD166), 0.16f, 0.45f)
        isLossless -> BadgeQuad("Lossless", accent, 0.16f, 0.45f)
        else -> {
            val short = (raw ?: "").split("·").take(2).joinToString(" · ") { it.trim() }
            BadgeQuad(short, textSecondary.copy(alpha = 0.85f), 0.08f, 0.16f)
        }
    }

    val pulseAlpha = if (isUpgrading) {
        val transition = rememberInfiniteTransition(label = "upgradePulse")
        val a by transition.animateFloat(
            initialValue = 0.55f,
            targetValue = 1.0f,
            animationSpec = infiniteRepeatable(tween(550), RepeatMode.Reverse),
            label = "upgradeAlpha",
        )
        a
    } else 1f

    Row(
        modifier = Modifier
            .alpha(pulseAlpha)
            .clip(RoundedCornerShape(6.dp))
            .background((if (isUpgrading || isAtmos || isLossless) tint else textPrimary).copy(alpha = bgAlpha))
            .border(0.6.dp, (if (isUpgrading || isAtmos || isLossless) tint else textPrimary).copy(alpha = borderAlpha), RoundedCornerShape(6.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 7.dp, vertical = 2.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (isLossless || isUpgrading) {
            Icon(
                imageVector = Icons.Rounded.GraphicEq,
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(11.dp),
            )
        }
        Text(
            text = label,
            color = tint,
            fontSize = 9.5.sp,
            fontWeight = if (isUpgrading || isAtmos || isLossless) FontWeight.Bold else FontWeight.SemiBold,
            letterSpacing = 0.25.sp,
            maxLines = 1,
        )
    }
}

private data class BadgeQuad<A, B, C, D>(val first: A, val second: B, val third: C, val fourth: D)
