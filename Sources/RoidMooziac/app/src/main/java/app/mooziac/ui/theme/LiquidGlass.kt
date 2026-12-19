package app.mooziac.ui.theme

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.fastFirstOrNull
import androidx.compose.ui.util.lerp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.colorControls
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.shadow.Shadow
import io.github.fletchmckee.liquid.LiquidState
import io.github.fletchmckee.liquid.liquid
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlin.math.sign

/**
 * LastWave-Native GlassRecipe + universal Android compatibility (API 26–36):
 * - Clear interactive optics instead of heavy white milky frost:
 *   blur(12dp base), colorControls(brightness=0.05f, saturation=1.1f),
 *   lens(minDim/6f + 2dp*press, minDim/2f, depthEffect=false, chromaticAberration=false),
 *   localized corner highlight + touch-responsive spring scale and finger-glow bloom.
 * - Falls back safely on API 26–30 or non-HW-accelerated / low-RAM devices.
 */
object GlassRecipe {
    const val BLUR_BASE_DP = 12f
    const val BLUR_BRIGHT_DP = 20f
    const val BLUR_DARK_DP = 6f
    const val BRIGHTNESS = 0.05f
    const val CONTRAST = 1f
    const val SATURATION = 1.1f
    const val LENS_DIVISOR = 6f
    const val MIN_SCRIM = 0.16f
    const val MAX_SCRIM = 0.46f
    const val PRESS_BLUR_DP = 2f
}

/** Default transparent Liquid Glass opacity multiplier. */
var glassOpacityScale by mutableStateOf(0.55f)

@Composable
fun isDeviceGlassCapable(): Boolean {
    if (LocalLowPower.current) return false
    val view = LocalView.current
    if (view.isInEditMode) return false
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
    if (!view.isHardwareAccelerated) return false
    val context = LocalContext.current
    val am = remember(context) {
        runCatching { context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager }.getOrNull()
    }
    return am?.isLowRamDevice != true
}

@Stable
class GlassInteraction(private val animationScope: CoroutineScope) {
    private val pressSpec = spring(dampingRatio = 0.5f, stiffness = 300f, visibilityThreshold = 0.001f)
    private val pressAnimation = Animatable(0f, 0.001f)
    val pressProgress: Float get() = pressAnimation.value
    var touchPosition by mutableStateOf(Offset.Zero)
        private set

    suspend fun detectPress(pointer: PointerInputScope) =
        with(pointer) {
            inspectDragGestures(
                onDragStart = { down ->
                    touchPosition = down.position
                    animationScope.launch { pressAnimation.animateTo(1f, pressSpec) }
                },
                onDragEnd = { animationScope.launch { pressAnimation.animateTo(0f, pressSpec) } },
                onDragCancel = { animationScope.launch { pressAnimation.animateTo(0f, pressSpec) } },
            ) { change, _ ->
                touchPosition = change.position
            }
        }
}

@Composable
fun rememberGlassInteraction(): GlassInteraction {
    val scope = rememberCoroutineScope()
    return remember(scope) { GlassInteraction(scope) }
}

/**
 * LastWave-Native LiquidBubbleHighlight:
 * Localized upper-left specular reflection + subtle lower-right bounce + layered inner depth bevel.
 */
fun Modifier.liquidBubbleHighlight(
    isDark: Boolean,
    cornerFraction: Float = 0.5f,
    intensity: () -> Float = { 1f },
): Modifier = drawWithCache {
    if (size.width <= 0f || size.height <= 0f) {
        onDrawWithContent { drawContent() }
    } else {
        val radius = size.minDimension * cornerFraction.coerceIn(0f, 0.5f)
        val silhouette = Path().apply {
            addRoundRect(RoundRect(0f, 0f, size.width, size.height, CornerRadius(radius)))
        }
        val rimWidth = 0.7.dp.toPx().coerceAtMost(radius)
        val rimInset = rimWidth / 2f
        val rim = Path().apply {
            addRoundRect(
                RoundRect(
                    rimInset,
                    rimInset,
                    size.width - rimInset,
                    size.height - rimInset,
                    CornerRadius((radius - rimInset).coerceAtLeast(0f)),
                ),
            )
        }
        val rimStroke = Stroke(rimWidth)
        val oppositeStroke = Stroke(0.45.dp.toPx().coerceAtMost(radius))
        val broadShade = Stroke(6.dp.toPx().coerceAtMost(radius))
        val middleShade = Stroke(3.5.dp.toPx().coerceAtMost(radius))
        val narrowShade = Stroke(1.5.dp.toPx().coerceAtMost(radius))

        val upperReflection = Brush.linearGradient(
            0f to Color.White.copy(alpha = if (isDark) 0.68f else 0.80f),
            0.24f to Color.White.copy(alpha = 0.30f),
            0.52f to Color.Transparent,
            1f to Color.Transparent,
            start = Offset.Zero,
            end = Offset(size.width * 0.78f, size.height),
        )
        val oppositeReflection = Brush.linearGradient(
            0f to Color.Transparent,
            0.62f to Color.Transparent,
            0.84f to Color.White.copy(alpha = 0.06f),
            1f to Color.White.copy(alpha = if (isDark) 0.28f else 0.34f),
            start = Offset.Zero,
            end = Offset(size.width, size.height),
        )
        val lowerShade = Brush.verticalGradient(
            0f to Color.Transparent,
            0.50f to Color.Transparent,
            0.74f to Color.Black.copy(alpha = 0.025f),
            1f to Color.Black.copy(alpha = if (isDark) 0.13f else 0.09f),
            endY = size.height,
        )
        val surfaceReflection = Brush.verticalGradient(
            0f to Color.White.copy(alpha = if (isDark) 0.055f else 0.045f),
            0.38f to Color.White.copy(alpha = 0.006f),
            0.64f to Color.Transparent,
            1f to Color.White.copy(alpha = 0.012f),
            endY = size.height,
        )

        onDrawWithContent {
            drawContent()
            val strength = intensity().coerceIn(0f, 1f)
            if (strength > 0f) {
                clipPath(silhouette) {
                    drawRect(surfaceReflection, alpha = strength)
                    drawPath(silhouette, lowerShade, alpha = strength * 0.40f, style = broadShade)
                    drawPath(silhouette, lowerShade, alpha = strength * 0.50f, style = middleShade)
                    drawPath(silhouette, lowerShade, alpha = strength * 0.65f, style = narrowShade)
                    drawPath(rim, upperReflection, alpha = strength, style = rimStroke)
                    drawPath(rim, oppositeReflection, alpha = strength, style = oppositeStroke)
                }
            }
        }
    }
}

internal fun Modifier.frostedNavigationGlass(
    state: LiquidState,
    shape: Shape,
    tint: Color,
    blurRadius: Dp = 12.dp,
    refraction: Float = 0.07f,
    curve: Float = 0.12f,
    edge: Float = 0.012f,
    saturation: Float = 1.1f,
    dispersion: Float = 0.01f,
    contrast: Float = 1f,
): Modifier = liquid(state) {
    this.shape = shape
    frost = blurRadius
    this.refraction = refraction
    this.curve = curve
    this.edge = edge
    this.saturation = saturation
    this.dispersion = dispersion
    this.contrast = contrast
    this.tint = tint
}

/**
 * LastWave-Native drawInteractiveGlass:
 * Clean optical refraction around the edges + crisp highlight + interactive finger bloom.
 */
fun Modifier.drawInteractiveGlass(
    isDark: Boolean,
    backdrop: LayerBackdrop,
    luminanceAnimation: Float = 0.5f,
    shape: Shape = RoundedCornerShape(26.dp),
    interaction: GlassInteraction? = null,
    pressedScale: Float = 1.04f,
    blurScale: Float = 1f,
    minScrim: Float = GlassRecipe.MIN_SCRIM,
    maxScrim: Float = GlassRecipe.MAX_SCRIM,
    chromaticAberration: Boolean = false,
    shadow: Shadow? = Shadow.Default,
): Modifier =
    this
        .drawBackdrop(
            backdrop = backdrop,
            shape = { if (shape == RectangleShape) RoundedCornerShape(0.dp) else shape },
            highlight = { Highlight.Default },
            shadow = shadow?.let { { it } },
            effects = {
                val l = (luminanceAnimation * 2f - 1f).let { sign(it) * it * it }
                val press = interaction?.pressProgress ?: 0f
                colorControls(
                    brightness = GlassRecipe.BRIGHTNESS,
                    contrast = GlassRecipe.CONTRAST,
                    saturation = GlassRecipe.SATURATION,
                )
                blur(
                    (
                        if (l > 0f) {
                            lerp(GlassRecipe.BLUR_BASE_DP.dp.toPx(), GlassRecipe.BLUR_BRIGHT_DP.dp.toPx(), l)
                        } else {
                            lerp(GlassRecipe.BLUR_BASE_DP.dp.toPx(), GlassRecipe.BLUR_DARK_DP.dp.toPx(), -l)
                        }
                    ) * blurScale + GlassRecipe.PRESS_BLUR_DP.dp.toPx() * press,
                )
                lens(
                    refractionHeight = size.minDimension / GlassRecipe.LENS_DIVISOR +
                        GlassRecipe.PRESS_BLUR_DP.dp.toPx() * press,
                    refractionAmount = size.minDimension / 2f,
                    depthEffect = false,
                    chromaticAberration = chromaticAberration,
                )
            },
            onDrawSurface = {
                val scrimAlpha = lerp(minScrim, maxScrim, ((luminanceAnimation - 0.3f) / 0.5f).coerceIn(0f, 1f))
                drawRect((if (isDark) Color.Black else Color.White).copy(alpha = scrimAlpha))
                val press = interaction?.pressProgress ?: 0f
                if (press > 0f) {
                    drawRect(
                        brush = Brush.radialGradient(
                            colors = listOf(
                                Color.White.copy(alpha = 0.18f * press),
                                Color.Transparent,
                            ),
                            center = interaction?.touchPosition ?: Offset(size.width / 2f, size.height / 2f),
                            radius = size.minDimension * 1.2f,
                        ),
                        blendMode = BlendMode.Plus,
                    )
                }
            },
            layerBlock = if (interaction != null) {
                {
                    val scale = lerp(1f, pressedScale, interaction.pressProgress)
                    scaleX = scale
                    scaleY = scale
                }
            } else {
                null
            },
        )
        .then(
            if (interaction != null) {
                Modifier.pointerInput(interaction) { interaction.detectPress(this) }
            } else {
                Modifier
            },
        )

/**
 * Unified Mooziac glass modifier powered by LastWave-Native's GlassRecipe + universal fallback
 * for all Android versions (API 26–36) and inline scrolling rows.
 */
fun Modifier.liquidGlass(
    backdrop: LayerBackdrop? = null,
    shape: Shape = RoundedCornerShape(24.dp),
    interactive: Boolean = false,
    pressedScale: Float = 1.035f,
    blurScale: Float = 1f,
    tintColor: Color? = null,
    tintAlpha: Float? = null,
    luminance: Float? = null,
    elevation: Dp = 8.dp,
): Modifier = composed {
    val tokens = LocalMooziacTokens.current
    val isDark = !tokens.isLightSurface
    val capable = isDeviceGlassCapable()

    if (backdrop != null && capable) {
        val interaction = if (interactive) rememberGlassInteraction() else null
        val lum = luminance ?: if (tokens.isLightSurface) 0.70f else 0.46f
        val minScrim = when {
            tintAlpha != null -> tintAlpha.coerceIn(0.04f, 0.55f)
            tokens.pureOledBlack -> 0.58f
            tokens.isLightSurface -> 0.42f
            else -> GlassRecipe.MIN_SCRIM
        }
        val maxScrim = when {
            tintAlpha != null -> (tintAlpha + 0.16f).coerceIn(0.08f, 0.72f)
            tokens.pureOledBlack -> 0.74f
            tokens.isLightSurface -> 0.58f
            else -> GlassRecipe.MAX_SCRIM
        }
        return@composed this.drawInteractiveGlass(
            isDark = isDark,
            backdrop = backdrop,
            luminanceAnimation = lum,
            shape = shape,
            interaction = interaction,
            pressedScale = pressedScale,
            blurScale = blurScale,
            minScrim = minScrim,
            maxScrim = maxScrim,
            chromaticAberration = false,
            shadow = if (elevation > 0.dp) Shadow(radius = elevation) else null,
        )
    }

    // Universal fallback for API 26–30 or inline LazyColumn items (no feedback capture)
    val resolvedTint = tintColor ?: tokens.glassFill
    val fallbackAlpha = tintAlpha ?: resolvedTint.alpha.coerceAtLeast(
        when {
            tokens.isLightSurface -> 0.86f
            tokens.pureOledBlack -> 0.84f
            backdrop != null -> 0.80f // API 26–30 chrome stays clean & legible
            else -> 0.54f
        },
    )
    this
        .clip(shape)
        .background(resolvedTint.copy(alpha = fallbackAlpha))
        .liquidBubbleHighlight(isDark = isDark, cornerFraction = 0.25f) { 0.55f }
        .border(width = 0.8.dp, color = tokens.glassBorder.copy(alpha = 0.55f), shape = shape)
}

internal suspend fun PointerInputScope.inspectDragGestures(
    onDragStart: (down: PointerInputChange) -> Unit = {},
    onDragEnd: (change: PointerInputChange) -> Unit = {},
    onDragCancel: () -> Unit = {},
    onDrag: (change: PointerInputChange, dragAmount: Offset) -> Unit,
) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        val down = awaitFirstDown(requireUnconsumed = false)
        onDragStart(down)
        onDrag(down, Offset.Zero)
        val upEvent = drag(pointerId = down.id) { onDrag(it, it.positionChange()) }
        if (upEvent == null) onDragCancel() else onDragEnd(upEvent)
    }
}

private suspend inline fun AwaitPointerEventScope.drag(
    pointerId: PointerId,
    onDrag: (PointerInputChange) -> Unit,
): PointerInputChange? {
    val isPointerUp = currentEvent.changes.fastFirstOrNull { it.id == pointerId }?.pressed != true
    if (isPointerUp) return null
    var pointer = pointerId
    while (true) {
        val change = awaitDragOrUp(pointer) ?: return null
        if (change.isConsumed) return null
        if (change.changedToUpIgnoreConsumed()) return change
        onDrag(change)
        pointer = change.id
    }
}

private suspend inline fun AwaitPointerEventScope.awaitDragOrUp(pointerId: PointerId): PointerInputChange? {
    var pointer = pointerId
    while (true) {
        val event = awaitPointerEvent()
        val dragEvent = event.changes.fastFirstOrNull { it.id == pointer } ?: return null
        if (dragEvent.changedToUpIgnoreConsumed()) {
            val otherDown = event.changes.fastFirstOrNull { it.pressed }
            if (otherDown == null) return dragEvent else pointer = otherDown.id
        } else if (dragEvent.previousPosition != dragEvent.position) {
            return dragEvent
        }
    }
}
