package app.mooziac.ui.player

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import app.mooziac.core.data.ProgressBarStyle
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

private val waveBars = floatArrayOf(
    0.35f, 0.55f, 0.80f, 0.95f, 0.40f, 0.27f, 0.65f, 0.90f,
    0.70f, 0.32f, 0.48f, 0.75f, 0.60f, 0.85f, 0.45f, 0.90f,
    0.70f, 0.35f, 0.58f, 0.80f, 0.52f, 0.95f, 0.62f, 0.45f,
    0.70f, 0.35f, 0.55f, 0.90f, 0.62f, 0.77f, 0.46f, 0.32f,
)

internal fun Modifier.seekSemantics(fraction: Float, onSeek: (Float) -> Unit) = semantics {
    contentDescription = "Playback position"
    progressBarRangeInfo = ProgressBarRangeInfo(fraction.coerceIn(0f, 1f), 0f..1f)
    setProgress {
        onSeek(it.coerceIn(0f, 1f))
        true
    }
}

private fun Density.railInset(style: ProgressBarStyle, width: Float): Float = when (style) {
    ProgressBarStyle.WAVEFORM -> 0f
    else -> 6.dp.toPx()
}.coerceAtMost(width / 4f)

private fun Density.railPosition(style: ProgressBarStyle, width: Int, x: Float): Float {
    val inset = railInset(style, width.toFloat())
    return (x - inset) / (width - 2f * inset).coerceAtLeast(1f)
}

// Keep normal swipes available for track changes when the rail is hidden.
@Composable
internal fun Modifier.coverHoldSeek(
    trackId: String,
    fraction: Float,
    onScrub: (Float?) -> Unit,
    onSeek: (Float) -> Unit,
): Modifier {
    val progress = rememberUpdatedState(fraction)
    val scrub = rememberUpdatedState(onScrub)
    val seek = rememberUpdatedState(onSeek)
    return seekSemantics(fraction, onSeek).pointerInput(trackId) {
        var target = 0f
        var moved = false
        try {
            detectDragGesturesAfterLongPress(
                onDragStart = {
                    target = progress.value
                    moved = false
                    scrub.value(target)
                },
                onDragEnd = {
                    if (moved) seek.value(target)
                    scrub.value(null)
                },
                onDragCancel = { scrub.value(null) },
            ) { change, delta ->
                change.consume()
                if (delta.x != 0f) moved = true
                target = (target + delta.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                scrub.value(target)
            }
        } finally {
            scrub.value(null)
        }
    }
}

@Composable
internal fun Modifier.seekGestures(
    trackId: String,
    fraction: Float,
    onScrub: (Float?) -> Unit,
    onSeek: (Float) -> Unit,
    railStyle: ProgressBarStyle,
): Modifier {
    val scrub = rememberUpdatedState(onScrub)
    val seek = rememberUpdatedState(onSeek)
    val haptics = app.mooziac.ui.chrome.rememberMooziacHaptics()
    if (railStyle == ProgressBarStyle.VINYL) {
        // Only the visible ring around the Full Artwork clock is a seek target.
        return seekSemantics(fraction, onSeek).pointerInput(trackId, railStyle) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val center = Offset(size.width / 2f, size.height / 2f)
                val radius = minOf(center.x, center.y)
                val inner = radius - 14.dp.toPx()
                val offset = down.position - center
                if (offset.getDistance() !in inner..radius) return@awaitEachGesture
                fun position(point: Offset): Float {
                    val angle = kotlin.math.atan2(point.y.toDouble(), point.x.toDouble())
                    return ((angle / (2 * PI) + 1.25) % 1.0).toFloat()
                }
                down.consume()
                var target = position(offset)
                var lastStep = (target * 20f).toInt()
                haptics.tab()
                scrub.value(target)
                try {
                    val completed = drag(down.id) { change ->
                        change.consume()
                        val point = change.position - center
                        if (point.getDistance() >= inner) {
                            target = position(point)
                            val step = (target * 20f).toInt()
                            if (step != lastStep) {
                                lastStep = step
                                haptics.tab()
                            }
                            scrub.value(target)
                        }
                    }
                    if (completed) {
                        haptics.click()
                        seek.value(target)
                    }
                } finally {
                    scrub.value(null)
                }
            }
        }
    }
    val taps = pointerInput(trackId, railStyle) {
        detectTapGestures {
            haptics.click()
            seek.value(railPosition(railStyle, size.width, it.x).coerceIn(0f, 1f))
        }
    }
    return taps.seekSemantics(fraction, onSeek).pointerInput(trackId, railStyle) {
        var target = 0f
        var lastStep = -1
        var dragging = false
        try {
            detectHorizontalDragGestures(
                onDragStart = { start ->
                    dragging = true
                    val at = railPosition(railStyle, size.width, start.x)
                    target = at.coerceIn(0f, 1f)
                    lastStep = (target * 10f).toInt()
                    haptics.tab()
                    scrub.value(target)
                },
                onDragEnd = {
                    dragging = false
                    haptics.click()
                    seek.value(target)
                    scrub.value(null)
                },
                onDragCancel = {
                    dragging = false
                    scrub.value(null)
                },
            ) { change, _ ->
                change.consume()
                target = railPosition(railStyle, size.width, change.position.x).coerceIn(0f, 1f)
                val step = (target * 10f).toInt()
                if (step != lastStep) {
                    lastStep = step
                    haptics.tab()
                }
                scrub.value(target)
            }
        } finally {
            if (dragging) scrub.value(null)
        }
    }
}

internal fun DrawScope.drawVinylProgress(fraction: Float, color: Color, track: Color) {
    val stroke = (size.minDimension * 0.018f).coerceIn(2.dp.toPx(), 4.dp.toPx())
    val radius = (size.minDimension - stroke) / 2f
    if (radius <= 0f) return
    val progress = fraction.coerceIn(0f, 1f)
    val angle = (progress * 2 - 0.5) * PI
    drawCircle(track, radius, style = Stroke(stroke))
    drawArc(
        color, -90f, progress * 360f, false,
        topLeft = center - Offset(radius, radius),
        size = androidx.compose.ui.geometry.Size(radius * 2, radius * 2),
        style = Stroke(stroke, cap = StrokeCap.Round),
    )
    drawCircle(color, stroke * 1.15f, center + Offset(cos(angle).toFloat(), sin(angle).toFloat()) * radius)
}

@Composable
internal fun ProgressTrack(
    style: ProgressBarStyle,
    fraction: Float,
    ink: Color,
    primary: Color,
    secondary: Color,
    modifier: Modifier,
    playing: Boolean = false,
    scrubbing: Boolean = false,
    upgrading: Boolean = false,
) {
    val phase = if (style == ProgressBarStyle.WAVEFORM && playing && !app.mooziac.ui.theme.LocalLowPower.current) {
        rememberInfiniteTransition(label = "Waveform").animateFloat(
            initialValue = 0f, targetValue = (PI * 2).toFloat(),
            animationSpec = infiniteRepeatable(tween(4200, easing = LinearEasing)), label = "Wave phase",
        )
    } else null
    val upgradeSweep = if (upgrading && style != ProgressBarStyle.VINYL) {
        rememberInfiniteTransition(label = "UpgradeSweep").animateFloat(
            initialValue = -0.32f,
            targetValue = 1.32f,
            animationSpec = infiniteRepeatable(tween(1150, easing = FastOutSlowInEasing)),
            label = "UpgradeSweepPos",
        )
    } else null
    Canvas(modifier) {
        if (size.minDimension <= 0f) return@Canvas
        val progress = fraction.coerceIn(0f, 1f)
        val rail = ink.copy(alpha = 0.24f)
        val y = center.y
        val inset = railInset(style, size.width)
        val start = Offset(inset, y)
        val end = Offset(size.width - inset, y)
        val thumb = Offset(inset + (end.x - inset) * progress, y)
        val gradient = Brush.horizontalGradient(listOf(primary, secondary))
        when (style) {
            ProgressBarStyle.VINYL -> drawVinylProgress(progress, primary, rail)
            ProgressBarStyle.WAVEFORM -> {
                val step = size.width / waveBars.size
                val width = minOf(step * 0.48f, 3.2.dp.toPx())
                waveBars.forEachIndexed { index, amplitude ->
                    val x = step * (index + 0.5f)
                    val oscillation = phase?.let { sin(it.value + index * 0.4f) * 0.11f } ?: 0f
                    val h = (amplitude + oscillation).coerceIn(0.16f, 1f) * minOf(11.dp.toPx(), y * 0.8f)
                    val a = Offset(x, y - h)
                    val b = Offset(x, y + h)
                    if (x <= size.width * progress) drawLine(gradient, a, b, width, StrokeCap.Round)
                    else drawLine(rail, a, b, width, StrokeCap.Round)
                }
                if (scrubbing) drawCircle(ink, 5.dp.toPx(), Offset(progress * size.width, y))
            }
            ProgressBarStyle.DOTTED -> {
                val count = ((end.x - start.x) / 7.dp.toPx()).toInt().coerceAtLeast(2)
                repeat(count) { i ->
                    val p = i.toFloat() / (count - 1)
                    drawCircle(if (p <= progress) primary else rail, 1.9.dp.toPx(), start + (end - start) * p)
                }
            }
            else -> {
                val thickness = when (style) {
                    ProgressBarStyle.MINIMAL -> 1.5.dp
                    ProgressBarStyle.SPOTIFY -> 3.dp
                    else -> 4.dp
                }.toPx()
                drawLine(rail, start, end, thickness, StrokeCap.Round)
                if (style == ProgressBarStyle.GRADIENT) {
                    drawLine(gradient, start, thumb, thickness, StrokeCap.Round)
                } else {
                    drawLine(ink, start, thumb, thickness, StrokeCap.Round)
                }
                when (style) {
                    ProgressBarStyle.CLASSIC -> drawCircle(ink, (if (scrubbing) 6.dp else 4.dp).toPx(), thumb)
                    ProgressBarStyle.SPOTIFY -> drawCircle(ink, (if (scrubbing) 8.dp else 6.dp).toPx(), thumb)
                    else -> Unit
                }
            }
        }
        // Sleek left-to-right liquid glass sweep along the bar while upgrading stream quality.
        upgradeSweep?.let { sweepState ->
            val span = end.x - start.x
            if (span > 1f) {
                val band = span * 0.30f
                val headX = start.x + span * sweepState.value
                val segStart = (headX - band).coerceIn(start.x, end.x)
                val segEnd = headX.coerceIn(start.x, end.x)
                if (segEnd > segStart + 1f) {
                    val shimmerBrush = Brush.horizontalGradient(
                        colorStops = arrayOf(
                            0f to Color.Transparent,
                            0.5f to ink.copy(alpha = 0.88f),
                            1f to Color.Transparent,
                        ),
                        startX = segStart,
                        endX = segEnd,
                    )
                    val sweepStroke = when (style) {
                        ProgressBarStyle.MINIMAL -> 2.2.dp
                        ProgressBarStyle.WAVEFORM -> 3.5.dp
                        else -> 4.4.dp
                    }.toPx()
                    drawLine(shimmerBrush, Offset(segStart, y), Offset(segEnd, y), sweepStroke, StrokeCap.Round)
                }
            }
        }
    }
}
