package app.mooziac.ui.replay

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.mooziac.R
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * Header logo badge that transforms into an animated **gift-wrapped Mooziac icon**
 * once Replay '26 is cached and ready (`UNOPENED_GIFT`).
 *
 * Uses pure GPU layer transforms with a calm pause between anticipation wobbles so
 * the Home header stays lively without wasting CPU/battery.
 * Long-press replays anytime even after opening!
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ReplayGiftHeaderBadge(
    state: ReplayBadgeState,
    reduceMotion: Boolean,
    onOpenReplay: () -> Unit,
    modifier: Modifier = Modifier,
    size: Dp = 32.dp,
) {
    val haptics = LocalHapticFeedback.current
    val pulse = remember { Animatable(0f) }

    val isGift = state == ReplayBadgeState.UNOPENED_GIFT
    val clickable = state != ReplayBadgeState.HIDDEN

    LaunchedEffect(state, reduceMotion) {
        if (reduceMotion) {
            pulse.snapTo(0f)
            return@LaunchedEffect
        }
        // Always gently animate the Mooziac icon on the For You page (livelier wobble when gift is ready)
        while (true) {
            pulse.snapTo(0f)
            pulse.animateTo(1f, tween(if (isGift) 920 else 1300, easing = LinearEasing))
            delay(if (isGift) 4_200L else 3_600L)
        }
    }

    Box(
        modifier = modifier
            .size(size)
            .graphicsLayer {
                if (reduceMotion) {
                    translationY = 0f
                    rotationZ = 0f
                    scaleX = 1f
                    scaleY = 1f
                    return@graphicsLayer
                }
                val t = pulse.value
                if (t > 0f && t < 1f) {
                    if (isGift) {
                        val decay = exp(-t * 4.5f)
                        rotationZ = sin(t * PI.toFloat() * 6f) * 11f * decay
                        val lift = sin(t * PI.toFloat()).coerceAtLeast(0f)
                        translationY = -lift * 3.5.dp.toPx() * decay
                        val s = 1f + lift * 0.08f * decay
                        scaleX = s
                        scaleY = s
                    } else {
                        // Calm signature breathe + micro tilt on the normal Mooziac logo
                        val wave = sin(t * PI.toFloat())
                        rotationZ = sin(t * PI.toFloat() * 2f) * 5.5f * wave
                        val s = 1f + wave * 0.075f
                        scaleX = s
                        scaleY = s
                        translationY = -wave * 1.4.dp.toPx()
                    }
                }
            }
            .then(
                if (clickable) {
                    Modifier
                        .semantics { contentDescription = if (isGift) "Open Replay 2026 gift" else "Replay 2026 (hold to open)" }
                        .combinedClickable(
                            role = Role.Button,
                            onClick = {
                                if (isGift) {
                                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                    onOpenReplay()
                                }
                            },
                            onLongClick = {
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                onOpenReplay()
                            },
                        )
                } else Modifier,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Image(
            painter = painterResource(R.drawable.mooziac_header_logo),
            contentDescription = "Mooziac",
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(8.dp)),
        )

        if (isGift) {
            Canvas(
                modifier = Modifier
                    .fillMaxSize()
                    .clip(RoundedCornerShape(8.dp)),
            ) {
                val w = this.size.width
                val h = this.size.height
                val ribbonW = w * 0.17f

                // Warm translucent satin tint to give wrapped-gift depth
                drawRoundRect(
                    brush = Brush.linearGradient(
                        listOf(
                            Color(0x38FF3B5C),
                            Color(0x18FFFFFF),
                            Color(0x2EFFC857),
                        ),
                        start = Offset.Zero,
                        end = Offset(w, h),
                    ),
                    cornerRadius = CornerRadius(w * 0.24f, w * 0.24f),
                )

                // Vertical & horizontal satin crimson-gold ribbons
                val ribbonBrush = Brush.linearGradient(
                    listOf(Color(0xFFFF385C), Color(0xFFD90429), Color(0xFFFF5C77)),
                )
                drawRect(ribbonBrush, topLeft = Offset((w - ribbonW) / 2f, 0f), size = Size(ribbonW, h))
                drawRect(ribbonBrush, topLeft = Offset(0f, (h - ribbonW) / 2f), size = Size(w, ribbonW))

                // Fine gold edge highlight along the ribbons
                val gold = Color(0xFFFDE68A).copy(alpha = 0.85f)
                val edgeW = (w * 0.025f).coerceAtLeast(1f)
                drawLine(gold, Offset((w - ribbonW) / 2f, 0f), Offset((w - ribbonW) / 2f, h), edgeW)
                drawLine(gold, Offset((w + ribbonW) / 2f, 0f), Offset((w + ribbonW) / 2f, h), edgeW)
                drawLine(gold, Offset(0f, (h - ribbonW) / 2f), Offset(w, (h - ribbonW) / 2f), edgeW)
                drawLine(gold, Offset(0f, (h + ribbonW) / 2f), Offset(w, (h + ribbonW) / 2f), edgeW)

                // Sculpted bow nestled at the center crossing
                val cx = w / 2f
                val cy = h * 0.28f
                val loopW = w * 0.24f
                val loopH = h * 0.16f
                val bowStroke = Stroke(width = (w * 0.075f).coerceAtLeast(2f), cap = StrokeCap.Round, join = StrokeJoin.Round)
                val leftLoop = Path().apply {
                    moveTo(cx, cy)
                    cubicTo(cx - loopW, cy - loopH * 1.25f, cx - loopW * 1.15f, cy + loopH * 0.7f, cx, cy)
                }
                val rightLoop = Path().apply {
                    moveTo(cx, cy)
                    cubicTo(cx + loopW, cy - loopH * 1.25f, cx + loopW * 1.15f, cy + loopH * 0.7f, cx, cy)
                }
                drawPath(leftLoop, color = Color(0xFFFFD166), style = bowStroke)
                drawPath(rightLoop, color = Color(0xFFFFD166), style = bowStroke)
                drawCircle(color = Color(0xFFFFF3B0), radius = w * 0.085f, center = Offset(cx, cy))

                // Specular diagonal ribbon sheen
                drawRect(
                    brush = Brush.linearGradient(
                        listOf(Color.Transparent, Color.White.copy(alpha = 0.28f), Color.Transparent),
                        start = Offset(w * 0.05f, 0f),
                        end = Offset(w * 0.65f, h),
                    ),
                )
            }
        }
    }
}
