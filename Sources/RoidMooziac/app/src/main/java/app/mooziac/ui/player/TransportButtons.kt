package app.mooziac.ui.player

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.IconButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.lerp
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.ui.theme.LocalButtonAnimation
import app.mooziac.ui.theme.LocalLowPower
import kotlin.math.abs

@Composable
private fun TransportButton(
    label: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier, icon: @Composable () -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale = animateFloatAsState(
        if (pressed && !LocalLowPower.current) 0.90f else 1f,
        tween(if (pressed) 75 else 145), label = "Transport press",
    )
    IconButton(
        onClick = {
            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            onClick()
        },
        enabled = enabled,
        interactionSource = interaction,
        modifier = modifier.semantics { contentDescription = label },
    ) {
        // Only the artwork compresses. Keep the original hit area and the parent's swipes.
        Box(Modifier.graphicsLayer { scaleX = scale.value; scaleY = scale.value }) { icon() }
    }
}

// Relative to the center in a 24-unit viewport. The third chevron enters as the
// leading one leaves, so every integer step looks identical to the resting icon.
internal fun chevronOffset(slot: Int, phase: Float, forward: Boolean): Float =
    (slot + phase - 0.5f) * if (forward) 8f else -8f

internal fun chevronWeight(offset: Float): Float =
    (1.5f - abs(offset) / 8f).coerceIn(0f, 1f)

internal data class ButtonMotion(
    val scale: Float = 1f,
    val offset: Float = 0f,
    val opacity: Float = 1f,
    val flip: Float = 0f,
    val spin: Float = 0f,
)

internal fun buttonMotion(style: ButtonAnimation, phase: Float, forward: Boolean): ButtonMotion {
    if (phase <= 0f || phase >= 1f) return ButtonMotion()
    val sign = if (forward) 1f else -1f
    // At the midpoint the outgoing icon is invisible or edge-on.
    val travel = sign * (if (phase < 0.5f) phase else phase - 1f)
    val visibility = abs(2f * phase - 1f)
    return when (style) {
        ButtonAnimation.MORPH -> ButtonMotion()
        ButtonAnimation.BOUNCE -> ButtonMotion(scale = when {
            phase < 0.4f -> lerp(1f, 0.76f, phase / 0.4f)
            phase < 0.7f -> lerp(0.76f, 1.16f, (phase - 0.4f) / 0.3f)
            else -> lerp(1.16f, 1f, (phase - 0.7f) / 0.3f)
        })
        ButtonAnimation.SLIDE -> ButtonMotion(offset = travel, opacity = visibility)
        ButtonAnimation.FLIP -> ButtonMotion(flip = travel * 180f)
        ButtonAnimation.SPIN -> ButtonMotion(spin = sign * 360f * phase, scale = 0.78f + 0.22f * visibility)
    }
}

internal fun Modifier.buttonMotion(style: ButtonAnimation, forward: Boolean, phase: () -> Float): Modifier {
    if (style == ButtonAnimation.MORPH) return this
    return graphicsLayer {
        val motion = buttonMotion(style, phase(), forward)
        scaleX = motion.scale
        scaleY = motion.scale
        translationX = size.width * motion.offset
        alpha = motion.opacity
        rotationY = motion.flip
        rotationZ = motion.spin
    }
}

@Composable
internal fun SkipTrackButton(
    forward: Boolean, tint: Color, onClick: () -> Unit, modifier: Modifier = Modifier,
    iconSize: Dp = 24.dp, enabled: Boolean = true, animate: Boolean = true,
) {
    val lowPower = LocalLowPower.current || !animate
    val style = if (animate) LocalButtonAnimation.current else ButtonAnimation.MORPH
    var steps by remember { mutableIntStateOf(0) }
    // Retarget the same animation on rapid taps. Never wait for motion before skipping.
    val travel = animateFloatAsState(steps.toFloat(), tween(if (lowPower) 0 else 250), label = "Track arrows")
    val path = remember(forward) {
        // Apple SF Symbol-style solid rounded triangle (`forward.fill` / `backward.fill`).
        // Two triangles sit at x = ±4 in the 24×24 viewport so the leading tip kisses the next spine cleanly.
        val s = if (forward) 1f else -1f
        val back = -4.25f * s
        val tip = 4.25f * s
        val halfH = 5.15f
        Path().apply {
            // Start just below the top-back corner along the vertical spine
            moveTo(back, -halfH + 1.15f)
            // Rounded top-back corner -> angled top edge
            quadraticTo(back, -halfH, back + 1.0f * s, -halfH + 0.58f)
            lineTo(tip - 0.85f * s, -0.52f)
            // Rounded front tip -> angled bottom edge
            quadraticTo(tip + 0.05f * s, 0f, tip - 0.85f * s, 0.52f)
            lineTo(back + 1.0f * s, halfH - 0.58f)
            // Rounded bottom-back corner -> vertical spine
            quadraticTo(back, halfH, back, halfH - 1.15f)
            close()
        }
    }
    TransportButton(if (forward) "Next track" else "Previous track", enabled, {
        if (!lowPower) steps++
        onClick()
    }, modifier) {
        Canvas(Modifier.size(iconSize).buttonMotion(style, forward) { travel.value % 1f }) {
            val phase = if (style == ButtonAnimation.MORPH) travel.value % 1f else 0f
            translate(center.x, center.y) {
                scale(size.minDimension / 24f, pivot = Offset.Zero) {
                    for (slot in -1..1) {
                        val x = chevronOffset(slot, phase, forward)
                        val weight = chevronWeight(x)
                        if (weight == 0f) continue
                        translate(x, 0f) {
                            scale(weight, pivot = Offset.Zero) {
                                drawPath(path, tint, alpha = weight)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LoadingRing(tint: Color, iconSize: Dp) {
    val rotation = if (LocalLowPower.current) null else
        rememberInfiniteTransition(label = "Loading track").animateFloat(
            0f, 360f, infiniteRepeatable(tween(1050, easing = LinearEasing)), label = "Loading ring",
        )
    Canvas(Modifier.size(iconSize + 8.dp)) {
        val stroke = Stroke(2.dp.toPx(), cap = StrokeCap.Round)
        val diameter = size.minDimension - stroke.width
        if (diameter <= 0f) return@Canvas
        val radius = diameter / 2f
        drawCircle(tint, radius, alpha = 0.16f, style = stroke)
        drawArc(tint, (rotation?.value ?: 0f) - 90f, 104f, false,
            topLeft = center - Offset(radius, radius), size = Size(diameter, diameter), style = stroke)
    }
}

@Composable
internal fun PlayPauseButton(
    playing: Boolean, tint: Color, onClick: () -> Unit, modifier: Modifier = Modifier,
    iconSize: Dp = 26.dp, enabled: Boolean = true, loading: Boolean = false,
) {
    val style = LocalButtonAnimation.current
    val progress = animateFloatAsState(
        if (playing) 1f else 0f, tween(if (LocalLowPower.current) 0 else 220), label = "Play to pause",
    )
    val label = if (playing) "Pause" else "Play"
    TransportButton(label, enabled, onClick, modifier.semantics { if (loading) stateDescription = "Loading" }) {
        Box(contentAlignment = Alignment.Center) {
            if (loading) {
                LoadingRing(tint, iconSize)
            } else {
                val path = remember { Path() }
                Canvas(Modifier.size(iconSize).buttonMotion(style, true) { progress.value }) {
                    val t = when (style) {
                        ButtonAnimation.SLIDE, ButtonAnimation.FLIP -> if (progress.value < 0.5f) 0f else 1f
                        else -> progress.value
                    }
                    path.rewind()
                    // Both halves meet on the triangle's center seam and open into two bars.
                    val seamY = lerp(7.25f, 4f, t)
                    val rounding = 1.45f * t
                    path.bar(lerp(6f, 5f, t), lerp(13f, 10f, t), lerp(3.4f, 4f, t), seamY,
                        lerp(2.5f, 1.45f, t), rounding)
                    path.bar(lerp(13f, 14f, t), lerp(20f, 19f, t), seamY, lerp(11.1f, 4f, t),
                        rounding, lerp(1.8f, 1.45f, t))
                    scale(size.minDimension / 24f, pivot = Offset.Zero) { drawPath(path, tint) }
                }
            }
        }
    }
}

// Rounded trapezoid mirrored about y = 12. Preserve the slope along the play triangle.
private fun Path.bar(left: Float, right: Float, topLeft: Float, topRight: Float, rLeft: Float, rRight: Float) {
    val slope = (topRight - topLeft) / (right - left)
    val startY = topLeft + slope * rLeft
    val endY = topRight - slope * rRight
    val tipY = minOf(12f, topRight + rRight)
    moveTo(left, topLeft + rLeft)
    quadraticTo(left, topLeft, left + rLeft, startY)
    lineTo(right - rRight, endY)
    quadraticTo(right, topRight, right, tipY)
    lineTo(right, 24f - tipY)
    quadraticTo(right, 24f - topRight, right - rRight, 24f - endY)
    lineTo(left + rLeft, 24f - startY)
    quadraticTo(left, 24f - topLeft, left, 24f - topLeft - rLeft)
    close()
}
