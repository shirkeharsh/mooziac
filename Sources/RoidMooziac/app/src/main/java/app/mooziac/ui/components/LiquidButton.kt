package app.mooziac.ui.components

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Round, raised "liquid" button. Press squishes it instead of drawing a ripple box. */
@Composable
fun LiquidButton(
    onClick: () -> Unit,
    size: Dp,
    lightSurface: Boolean,
    modifier: Modifier = Modifier,
    tint: Color = Color.White,
    content: @Composable BoxScope.() -> Unit,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val press by animateFloatAsState(
        targetValue = if (pressed) 1f else 0f,
        animationSpec = spring(dampingRatio = 0.45f, stiffness = Spring.StiffnessMedium),
        label = "liquidPress",
    )
    Box(
        modifier = modifier
            .size(size)
            .graphicsLayer {
                scaleX = 1f - 0.07f * press
                scaleY = 1f - 0.11f * press
            }
            .drawBehind {
                val w = this.size.width
                val r = this.size.minDimension / 2f
                val lift = 1f - press.coerceIn(0f, 1f)

                // Soft drop shadow, painted by hand so it stays round on every device.
                val shadowCenter = center + Offset(0f, r * 0.14f * lift)
                drawCircle(
                    Brush.radialGradient(
                        0.72f to Color.Black.copy(alpha = if (lightSurface) 0.16f else 0.34f),
                        1f to Color.Transparent,
                        center = shadowCenter,
                        radius = r * 1.2f,
                    ),
                    radius = r * 1.2f,
                    center = shadowCenter,
                )
                // Domed body, lit from the top left.
                drawCircle(
                    Brush.radialGradient(
                        0f to tint.copy(alpha = if (lightSurface) 0.70f else 0.30f),
                        0.65f to tint.copy(alpha = if (lightSurface) 0.42f else 0.13f),
                        1f to tint.copy(alpha = if (lightSurface) 0.28f else 0.20f),
                        center = Offset(w * 0.36f, w * 0.28f),
                        radius = w * 0.82f,
                    ),
                )
                // Glossy highlight.
                drawOval(
                    Brush.verticalGradient(
                        listOf(Color.White.copy(alpha = if (lightSurface) 0.75f else 0.34f), Color.Transparent),
                        startY = r * 0.14f,
                        endY = r * 0.85f,
                    ),
                    topLeft = Offset(r * 0.42f, r * 0.12f),
                    size = androidx.compose.ui.geometry.Size(r * 1.16f, r * 0.72f),
                )
                // Rim: bright on top, faint bounce light underneath.
                val rim = 1.dp.toPx()
                drawCircle(
                    Brush.verticalGradient(
                        0f to Color.White.copy(alpha = 0.72f),
                        0.5f to Color.White.copy(alpha = 0.08f),
                        1f to Color.White.copy(alpha = 0.38f),
                    ),
                    radius = r - rim / 2f,
                    style = Stroke(rim),
                )
            }
            .clickable(interactionSource = interaction, indication = null, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
        content = content,
    )
}
