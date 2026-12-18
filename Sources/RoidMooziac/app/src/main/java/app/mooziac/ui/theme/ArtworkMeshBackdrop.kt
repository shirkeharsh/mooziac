package app.mooziac.ui.theme

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import app.mooziac.core.data.MooziacThemeMode
import kotlin.math.cos
import kotlin.math.sin

// Reflect light on the background only, before the navigation and mini player
// sample it. Both brushes are static, with no offscreen blur or animation loop.
private fun Modifier.appGlass(mode: MooziacThemeMode) = drawWithCache {
    val oled = mode == MooziacThemeMode.OLED_DARK
    val strength = when (mode) {
        MooziacThemeMode.ADAPTIVE -> 0.078f
        MooziacThemeMode.CRYSTAL_GLASS -> 0.46f
        MooziacThemeMode.OLED_DARK -> 0.045f
    }
    val depth = minOf(size.height * 0.44f, size.width * 0.84f) * if (oled) 0.48f else 1f
    val radius = (size.width * 1.38f).coerceAtLeast(1f)
    val falloff = depth / radius
    val pearl = Color(0xFFF5FAFF)
    val sheen = Brush.radialGradient(
        0f to pearl.copy(alpha = strength * 0.68f),
        1f - falloff * 0.62f to pearl.copy(alpha = strength * 0.38f),
        1f - falloff * 0.22f to pearl.copy(alpha = strength),
        1f - falloff * 0.12f to pearl.copy(alpha = strength * 0.18f),
        1f to pearl.copy(alpha = 0f),
        center = Offset(size.width * 0.06f, depth - radius), radius = radius,
    )
    val corner = (size.minDimension * if (oled) 0.38f else 0.75f).coerceAtLeast(1f)
    val reflection = Brush.radialGradient(
        listOf(Color.White.copy(alpha = strength * 0.84f), Color.White.copy(alpha = 0f)),
        center = Offset(size.width, size.height), radius = corner,
    )
    onDrawWithContent {
        drawContent()
        drawRect(sheen, size = Size(size.width, depth))
        drawRect(reflection, topLeft = Offset(size.width - corner, size.height - corner), size = Size(corner, corner))
    }
}

@Composable
fun MooziacAppBackdrop(
    themeMode: MooziacThemeMode,
    ambientColors: List<Color>,
    accent: Color,
    modifier: Modifier = Modifier,
) {
    val surface = modifier.fillMaxSize().appGlass(themeMode)
    when (themeMode) {
        MooziacThemeMode.OLED_DARK -> {
            Box(modifier = surface.background(Color.Black))
        }

        MooziacThemeMode.CRYSTAL_GLASS -> {
            Canvas(
                modifier = surface
                    .background(
                        Brush.linearGradient(
                            colors = listOf(Color(0xFFDCE8E8), Color(0xFFEFF2F0), Color(0xFFE3E6ED)),
                        ),
                    ),
            ) {
                val w = size.width
                val h = size.height
                val r = maxOf(w, h) * 0.72f
                val p0 = Offset(w * 0.85f, h * 0.22f)
                val p1 = Offset(w * 0.27f, h * 0.82f)
                drawCircle(
                    Brush.radialGradient(listOf(Color(0x458CA5BC), Color.Transparent), p0, r),
                    r,
                    p0,
                )
                drawCircle(
                    Brush.radialGradient(listOf(Color(0xFFFFFFFF).copy(alpha = 0.75f), Color.Transparent), p1, r),
                    r,
                    p1,
                )
            }
        }

        MooziacThemeMode.ADAPTIVE -> {
            val mesh = if (ambientColors.isNotEmpty()) {
                ambientColors.map { clampBackdropSwatch(it, maxLuminance = 0.22f) }
            } else {
                listOf(Color(0xFF142238), Color(0xFF1C162E), clampBackdropSwatch(accent, 0.22f), Color(0xFF0A0B10))
            }
            ArtworkMeshBackdrop(colors = mesh, pureOledBlack = false, modifier = surface)
        }
    }
}

@Composable
fun ArtworkMeshBackdrop(
    colors: List<Color>,
    pureOledBlack: Boolean,
    modifier: Modifier = Modifier,
) {
    if (pureOledBlack) {
        Box(modifier = modifier.fillMaxSize().background(Color.Black))
        return
    }

    val safe0 = clampBackdropSwatch(colors.getOrElse(0) { Color(0xFF2D142C) }, maxLuminance = 0.24f)
    val safe1 = clampBackdropSwatch(colors.getOrElse(1) { Color(0xFF510A32) }, maxLuminance = 0.22f)
    val safe2 = clampBackdropSwatch(colors.getOrElse(2) { Color(0xFF1A1428) }, maxLuminance = 0.20f)
    val safe3 = clampBackdropSwatch(colors.getOrElse(3) { Color(0xFF0A0A0E) }, maxLuminance = 0.16f)

    val lowPower = LocalLowPower.current
    val c0 = if (lowPower) safe0 else animateColorAsState(safe0, tween(900), label = "m0").value
    val c1 = if (lowPower) safe1 else animateColorAsState(safe1, tween(900), label = "m1").value
    val c2 = if (lowPower) safe2 else animateColorAsState(safe2, tween(900), label = "m2").value
    val c3 = if (lowPower) safe3 else animateColorAsState(safe3, tween(900), label = "m3").value

    val phase = 1.2f

    Canvas(modifier = modifier.fillMaxSize().background(Color(0xFF09090D))) {
        val w = size.width
        val h = size.height
        val r = maxOf(w, h) * 0.72f

        val p0 = Offset(w * (0.28f + 0.14f * cos(phase)), h * (0.24f + 0.10f * sin(phase)))
        val p1 = Offset(w * (0.76f + 0.12f * sin(phase * 0.8f)), h * (0.35f + 0.14f * cos(phase)))
        val p2 = Offset(w * (0.35f + 0.15f * sin(phase)), h * (0.74f + 0.10f * cos(phase * 1.1f)))
        val p3 = Offset(w * (0.75f + 0.10f * cos(phase)), h * (0.78f + 0.12f * sin(phase * 0.7f)))

        drawCircle(Brush.radialGradient(listOf(c0.copy(alpha = 0.78f), Color.Transparent), p0, r), r, p0)
        drawCircle(Brush.radialGradient(listOf(c1.copy(alpha = 0.72f), Color.Transparent), p1, r), r, p1)
        drawCircle(Brush.radialGradient(listOf(c2.copy(alpha = 0.68f), Color.Transparent), p2, r), r, p2)
        drawCircle(Brush.radialGradient(listOf(c3.copy(alpha = 0.65f), Color.Transparent), p3, r), r, p3)
        // Adaptive readability scrim so text, icons & lyrics stay crisp over any artwork hue
        drawRect(
            Brush.verticalGradient(
                colors = listOf(
                    Color(0xFF07080D).copy(alpha = 0.16f),
                    Color(0xFF07080D).copy(alpha = 0.24f),
                    Color(0xFF07080D).copy(alpha = 0.44f),
                ),
            ),
        )
    }
}
