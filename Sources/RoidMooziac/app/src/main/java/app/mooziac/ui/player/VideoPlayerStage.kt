package app.mooziac.ui.player

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.FullscreenExit
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import app.mooziac.ui.theme.MooziacTimecodeStyle
import app.mooziac.ui.theme.liquidGlass
import kotlinx.coroutines.delay
import kotlin.math.abs

private val STAGE_YT_CRIMSON = Color(0xFFFF0033)

/**
 * ReVanced / Native YouTube Video stage:
 * - Single tap: toggle player HUD controls (auto-hides after 3s while playing)
 * - Double tap left/right: -10s / +10s seek; center: play/pause
 * - Long-press hold: 2x playback speed while held
 * - Pinch in/out: zoom video (and ignore single-finger seek while zooming)
 * - Horizontal drag: swipe-to-seek preview across the video
 * - Vertical drag:
 *   - Portrait: swipe up -> enter fullscreen; swipe down -> drag/minimize watch sheet
 *   - Fullscreen: swipe down -> exit fullscreen; swipe up -> show controls
 */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun VideoPlayerStage(
    controller: MediaController?,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    speed: Float,
    isFullscreen: Boolean,
    onTogglePlay: () -> Unit,
    onSeekBy: (Long) -> Unit,
    onSeekTo: (Long) -> Unit,
    onSetSpeed: (Float) -> Unit,
    onToggleFullscreen: () -> Unit,
    onNext: () -> Unit = {},
    onTools: () -> Unit = {},
    subtitle: String = "",
    board: app.mooziac.ui.youtube.Board? = null,
    modifier: Modifier = Modifier,
    onDragMinimizeDelta: (Float) -> Unit = {},
    onDragMinimizeEnd: (Float) -> Unit = {},
    onDragMinimizeCancel: () -> Unit = {},
) {
    var locked by remember(isFullscreen) { mutableStateOf(false) }
    var fill by remember(isFullscreen) { mutableStateOf(false) }
    androidx.activity.compose.BackHandler(enabled = locked) { locked = false }
    var showControls by remember(isFullscreen) { mutableStateOf(false) }
    var videoZoomScale by remember(isFullscreen) { mutableFloatStateOf(1f) }
    var hudLabel by remember { mutableStateOf<String?>(null) }
    var hudIcon by remember { mutableStateOf<ImageVector?>(null) }
    var hudClearTick by remember { mutableIntStateOf(0) }
    var isSpeedBoost by remember { mutableStateOf(false) }
    var savedSpeedBeforeBoost by remember { mutableFloatStateOf(1f) }
    var localScrubbing by remember { mutableStateOf(false) }
    var localScrubFraction by remember { mutableFloatStateOf(0f) }

    val latestIsPlaying by rememberUpdatedState(isPlaying)
    val latestPositionMs by rememberUpdatedState(positionMs)
    val latestDurationMs by rememberUpdatedState(durationMs)
    val latestSpeed by rememberUpdatedState(speed)
    val latestIsFullscreen by rememberUpdatedState(isFullscreen)
    val latestTogglePlay by rememberUpdatedState(onTogglePlay)
    val latestSeekBy by rememberUpdatedState(onSeekBy)
    val latestSeekTo by rememberUpdatedState(onSeekTo)
    val latestSetSpeed by rememberUpdatedState(onSetSpeed)
    val latestToggleFullscreen by rememberUpdatedState(onToggleFullscreen)
    val latestDragDelta by rememberUpdatedState(onDragMinimizeDelta)
    val latestDragEnd by rememberUpdatedState(onDragMinimizeEnd)
    val latestDragCancel by rememberUpdatedState(onDragMinimizeCancel)

    fun showHud(label: String, icon: ImageVector? = null) {
        hudLabel = label
        hudIcon = icon
        hudClearTick++
    }

    LaunchedEffect(hudClearTick) {
        if (hudLabel != null) {
            delay(1100L)
            if (!isSpeedBoost) {
                hudLabel = null
                hudIcon = null
            }
        }
    }

    LaunchedEffect(showControls, isPlaying, localScrubbing) {
        if (showControls && isPlaying && !localScrubbing) {
            delay(3200L)
            showControls = false
        }
    }

    val dur = durationMs.coerceAtLeast(1L)

    Box(
        modifier = modifier
            .fillMaxSize()
            .clip(if (isFullscreen) RectangleShape else RoundedCornerShape(20.dp))
            .background(Color.Black),
    ) {
        if (controller != null) {
            AndroidView(
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        useController = false
                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                        player = controller
                    }
                },
                update = {
                    it.player = controller
                    it.resizeMode = if (fill) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT
                },
                onRelease = { it.player = null },
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        scaleX = videoZoomScale
                        scaleY = videoZoomScale
                    },
            )
        }

        app.mooziac.ui.youtube.CaptionOverlay(subtitle,
            Modifier.align(Alignment.BottomCenter).padding(bottom = if (showControls) 60.dp else 12.dp, start = 16.dp, end = 16.dp))
        if (locked) {
            Box(Modifier.fillMaxSize().pointerInput(Unit) {
                awaitEachGesture {
                    do {
                        val event = awaitPointerEvent()
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                }
            })
            IconButton(onClick = { locked = false }, modifier = Modifier.align(Alignment.CenterEnd)
                .padding(16.dp).background(Color.Black.copy(.55f), CircleShape)) {
                Icon(Icons.Rounded.LockOpen, "Unlock controls", tint = Color.White)
            }
            return@Box
        }
        // Gesture layer 1: Watch pointer release for 2x long-press speed boost
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    awaitEachGesture {
                        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Final)
                        try {
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Final)
                                if (event.changes.none { it.pressed }) break
                            }
                        } finally {
                            if (isSpeedBoost) {
                                isSpeedBoost = false
                                latestSetSpeed(savedSpeedBeforeBoost)
                                hudLabel = null
                                hudIcon = null
                            }
                        }
                    }
                }
                // Gesture layer 2: Tap (HUD toggle), Double-Tap (-10s / Play / +10s), Long-Press (2x Speed)
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = {
                            showControls = !showControls
                        },
                        onDoubleTap = { offset ->
                            val frac = offset.x / size.width.toFloat().coerceAtLeast(1f)
                            when {
                                frac < 0.36f -> {
                                    latestSeekBy(-10_000L)
                                    showHud("-10s", Icons.Rounded.Replay10)
                                }
                                frac > 0.64f -> {
                                    latestSeekBy(10_000L)
                                    showHud("+10s", Icons.Rounded.Forward10)
                                }
                                else -> {
                                    latestTogglePlay()
                                    showHud(
                                        if (latestIsPlaying) "Paused" else "Playing",
                                        if (latestIsPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                    )
                                }
                            }
                        },
                        onLongPress = {
                            if (!isSpeedBoost) {
                                savedSpeedBeforeBoost = latestSpeed.takeIf { it > 0f && it != 2f } ?: 1f
                                isSpeedBoost = true
                                latestSetSpeed(2f)
                                hudLabel = "2× Speed"
                                hudIcon = Icons.Rounded.FastForward
                            }
                        },
                    )
                }
                // Gesture layer 3: Pinch-to-zoom + Horizontal seek + Vertical fullscreen/minimize
                .pointerInput(Unit) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val touchSlop = viewConfiguration.touchSlop
                        var totalDx = 0f
                        var totalDy = 0f
                        // 0=undecided, 1=horizontal seek, 4=vertical (fullscreen/minimize), 5=pinch zoom
                        var mode = 0
                        var seekTargetMs = latestPositionMs
                        val startPosMs = latestPositionMs
                        val tracker = VelocityTracker()
                        var sheetDragging = false

                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val pressedCount = event.changes.count { it.pressed }

                                if (pressedCount >= 2 || mode == 5) {
                                    if (mode != 5) {
                                        mode = 5
                                        if (sheetDragging) {
                                            latestDragCancel()
                                            sheetDragging = false
                                        }
                                    }
                                    val zoom = event.calculateZoom()
                                    if (zoom != 1f && pressedCount >= 2) {
                                        val nextZoom = (videoZoomScale * zoom).coerceIn(1f, 2.8f)
                                        videoZoomScale = nextZoom
                                        val label = if (nextZoom <= 1.03f) "1.0× Fit" else "${"%.1f".format(nextZoom)}× Zoom"
                                        showHud(label, Icons.Rounded.ZoomIn)
                                    }
                                    event.changes.forEach { it.consume() }
                                    if (pressedCount == 0) {
                                        if (videoZoomScale < 1.06f) {
                                            videoZoomScale = 1f
                                            showHud("1.0× Fit", Icons.Rounded.ZoomIn)
                                        }
                                        break
                                    }
                                    continue
                                }

                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) {
                                    if (mode == 1) {
                                        latestSeekTo(seekTargetMs)
                                    } else if (mode == 4) {
                                        val velY = tracker.calculateVelocity().y
                                        val thresholdPx = 56.dp.toPx()
                                        if (!latestIsFullscreen) {
                                            if (sheetDragging) {
                                                latestDragEnd(velY)
                                                sheetDragging = false
                                            } else if (totalDy < -thresholdPx || velY < -650f) {
                                                latestToggleFullscreen()
                                            }
                                        } else {
                                            if (totalDy > thresholdPx || velY > 650f) {
                                                latestToggleFullscreen()
                                            } else if (totalDy < -thresholdPx) {
                                                showControls = true
                                            }
                                        }
                                    }
                                    break
                                }

                                if (isSpeedBoost) continue

                                val delta = change.positionChange()
                                if (delta.x == 0f && delta.y == 0f) continue
                                totalDx += delta.x
                                totalDy += delta.y

                                if (mode == 0) {
                                    if (abs(totalDx) > touchSlop || abs(totalDy) > touchSlop) {
                                        mode = if (abs(totalDx) > abs(totalDy) * 1.15f) {
                                            startPosMs.let { seekTargetMs = it }
                                            1
                                        } else {
                                            4
                                        }
                                    }
                                }

                                when (mode) {
                                    1 -> {
                                        change.consume()
                                        val spanMs = latestDurationMs.coerceIn(30_000L, 120_000L)
                                        val offsetMs = ((totalDx / size.width.toFloat().coerceAtLeast(1f)) * spanMs).toLong()
                                        seekTargetMs = (startPosMs + offsetMs).coerceIn(0L, latestDurationMs.coerceAtLeast(1L))
                                        val sign = if (offsetMs >= 0L) "+" else "-"
                                        showHud("${formatVideoSec((seekTargetMs / 1000L).toInt())}  ($sign${abs(offsetMs / 1000L)}s)")
                                    }

                                    4 -> {
                                        change.consume()
                                        tracker.addPosition(change.uptimeMillis, change.position)
                                        if (!latestIsFullscreen) {
                                            if (totalDy > 0f || sheetDragging) {
                                                sheetDragging = true
                                                latestDragDelta(delta.y)
                                            } else if (totalDy < -24.dp.toPx()) {
                                                showHud("Release for Fullscreen", Icons.Rounded.Fullscreen)
                                            }
                                        } else if (totalDy > 24.dp.toPx()) {
                                            showHud("Release to Exit Fullscreen", Icons.Rounded.FullscreenExit)
                                        }
                                    }
                                }
                            }
                        } finally {
                            if (sheetDragging) {
                                latestDragCancel()
                            }
                        }
                    }
                },
        )

        // Tap-to-show ReVanced / Native Player Overlay Controls
        AnimatedVisibility(
            visible = showControls,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.fillMaxSize(),
        ) {
            val frac = if (localScrubbing) localScrubFraction else (positionMs.toFloat() / dur.toFloat()).coerceIn(0f, 1f)

            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color.Black.copy(alpha = 0.56f),
                                Color.Black.copy(alpha = 0.22f),
                                Color.Black.copy(alpha = 0.72f),
                            ),
                        ),
                    ),
            ) {
                // Top action bar: Speed badge
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.TopCenter)
                        .then(if (isFullscreen) Modifier.statusBarsPadding() else Modifier)
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.Start,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.48f))
                            .clickable {
                                val nextSpeed = when {
                                    speed < 1f -> 1f
                                    speed < 1.25f -> 1.25f
                                    speed < 1.5f -> 1.5f
                                    speed < 2f -> 2f
                                    else -> 1f
                                }
                                onSetSpeed(nextSpeed)
                            }
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = if (speed == 1f) "1×" else "${"%.2f".format(speed).trimEnd('0').trimEnd('.')}×",
                            style = MooziacTimecodeStyle,
                            color = Color.White,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    IconButton(onClick = { fill = !fill; videoZoomScale = 1f }) {
                        Icon(Icons.Rounded.AspectRatio, if (fill) "Fit" else "Fill", tint = Color.White)
                    }
                    IconButton(onClick = onTools) { Icon(Icons.Rounded.Tune, "Playback tools", tint = Color.White) }
                    IconButton(onClick = { locked = true; showControls = false }) {
                        Icon(Icons.Rounded.Lock, "Lock controls", tint = Color.White)
                    }
                }

                // Center Transport: -10s | Play/Pause | +10s | Next
                Row(
                    modifier = Modifier.align(Alignment.Center),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        onClick = { onSeekBy(-10_000L) },
                        modifier = Modifier
                            .size(42.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.42f)),
                    ) {
                        Icon(Icons.Rounded.Replay10, contentDescription = "-10s", tint = Color.White, modifier = Modifier.size(25.dp))
                    }
                    Box(
                        modifier = Modifier
                            .size(54.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.56f))
                            .clickable { onTogglePlay() },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                            contentDescription = if (isPlaying) "Pause" else "Play",
                            tint = Color.White,
                            modifier = Modifier.size(32.dp),
                        )
                    }
                    IconButton(
                        onClick = { onSeekBy(10_000L) },
                        modifier = Modifier
                            .size(42.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.42f)),
                    ) {
                        Icon(Icons.Rounded.Forward10, contentDescription = "+10s", tint = Color.White, modifier = Modifier.size(25.dp))
                    }
                    IconButton(
                        onClick = onNext,
                        modifier = Modifier
                            .size(42.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.42f)),
                    ) {
                        Icon(Icons.Rounded.SkipNext, contentDescription = "Next", tint = Color.White, modifier = Modifier.size(24.dp))
                    }
                }

                // Bottom thin scrubber + timestamps + Fullscreen button
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.BottomCenter)
                        .then(if (isFullscreen) Modifier.navigationBarsPadding() else Modifier)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "${formatVideoSec(((if (localScrubbing) (localScrubFraction * dur).toLong() else positionMs) / 1000L).toInt())} / ${formatVideoSec((dur / 1000L).toInt())}",
                            style = MooziacTimecodeStyle,
                            color = Color.White,
                            fontSize = 11.5.sp,
                        )
                        IconButton(
                            onClick = onToggleFullscreen,
                            modifier = Modifier.size(30.dp),
                        ) {
                            Icon(
                                imageVector = if (isFullscreen) Icons.Rounded.FullscreenExit else Icons.Rounded.Fullscreen,
                                contentDescription = if (isFullscreen) "Exit Fullscreen" else "Fullscreen",
                                tint = Color.White,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                    val latestDur by rememberUpdatedState(dur)
                    // Single unified gesture handler on a generous 38dp hit target:
                    // consumes down/move immediately so Gesture Layer 3 can never steal the drag,
                    // never restarts mid-drag when duration updates, and commits seek once on release.
                    Canvas(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(38.dp)
                            .pointerInput(Unit) {
                                awaitEachGesture {
                                    val down = awaitFirstDown(requireUnconsumed = false)
                                    down.consume()
                                    val width = size.width.toFloat().coerceAtLeast(1f)
                                    localScrubbing = true
                                    localScrubFraction = (down.position.x / width).coerceIn(0f, 1f)
                                    try {
                                        while (true) {
                                            val event = awaitPointerEvent()
                                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                            change.consume()
                                            localScrubFraction = (change.position.x / width).coerceIn(0f, 1f)
                                            if (!change.pressed) {
                                                latestSeekTo((localScrubFraction * latestDur).toLong())
                                                break
                                            }
                                        }
                                    } finally {
                                        localScrubbing = false
                                    }
                                }
                            },
                    ) {
                        val trackH = (if (localScrubbing) 4.5.dp else 2.8.dp).toPx()
                        val topY = (size.height - trackH) / 2f
                        val r = CornerRadius(trackH / 2f)
                        drawRoundRect(
                            color = Color.White.copy(alpha = 0.28f),
                            topLeft = Offset(0f, topY),
                            size = Size(size.width, trackH),
                            cornerRadius = r,
                        )
                        drawRoundRect(
                            color = STAGE_YT_CRIMSON,
                            topLeft = Offset(0f, topY),
                            size = Size(size.width * frac, trackH),
                            cornerRadius = r,
                        )
                        val thumbX = (size.width * frac).coerceIn(6.dp.toPx(), size.width - 6.dp.toPx())
                        drawCircle(
                            color = STAGE_YT_CRIMSON,
                            radius = (if (localScrubbing) 9.dp else 6.dp).toPx(),
                            center = Offset(thumbX, size.height / 2f),
                        )
                    }
                }
                if (localScrubbing) Box(Modifier.align(Alignment.Center)) {
                    app.mooziac.ui.youtube.SeekFrame(board, (localScrubFraction * dur).toLong())
                }
            }
        }

        // Floating HUD pill (seek / brightness / volume / 2x speed / fullscreen hint)
        hudLabel?.let { label ->
            Box(
                modifier = Modifier
                    .align(if (isSpeedBoost) Alignment.TopCenter else Alignment.Center)
                    .then(if (isSpeedBoost) Modifier.padding(top = if (isFullscreen) 18.dp else 12.dp) else Modifier)
                    .liquidGlass(
                        backdrop = null,
                        shape = RoundedCornerShape(18.dp),
                        tintColor = Color.Black,
                        tintAlpha = 0.68f,
                        elevation = 4.dp,
                    )
                    .padding(horizontal = 14.dp, vertical = 7.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    hudIcon?.let { ic ->
                        Icon(ic, contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
                    }
                    Text(label, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

private fun formatVideoSec(sec: Int): String {
    val s = sec.coerceAtLeast(0)
    val h = s / 3600
    val m = (s % 3600) / 60
    val rem = s % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, rem) else "%d:%02d".format(m, rem)
}
