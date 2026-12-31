package app.mooziac.ui.theme

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.CdStyle
import app.mooziac.core.data.NowPlayingTheme
import coil3.compose.AsyncImage
import kotlin.math.cos
import kotlin.math.sin

@Immutable
data class NowPlayingThemeStyle(
    val theme: NowPlayingTheme,
    val isLightSurface: Boolean,
    val bgTop: Color,
    val bgMid: Color,
    val bgBottom: Color,
    val primaryAccent: Color,
    val secondaryAccent: Color,
    val cdRimColor: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val controlTint: Color,
    val hubInnerColor: Color,
    val previewDiscColor: Color,
)

fun nowPlayingThemeStyle(
    theme: NowPlayingTheme,
    meshColors: List<Color> = emptyList(),
    pureOledBlack: Boolean = false,
    cdStyle: CdStyle = CdStyle.ADAPTIVE,
): NowPlayingThemeStyle = when (theme) {
    NowPlayingTheme.FULL_ARTWORK, NowPlayingTheme.APPLE_MUSIC -> adaptiveStyle(theme, meshColors, pureOledBlack)

    NowPlayingTheme.SPOTIFY -> {
        val dom = meshColors.getOrElse(0) { Color(0xFF2B3A42) }
        val topTint = clampBackdropSwatch(dom, maxLuminance = 0.22f)
        val base = if (pureOledBlack) Color.Black else Color(0xFF121212)
        NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = false,
            bgTop = topTint,
            bgMid = base,
            bgBottom = base,
            primaryAccent = Color(0xFF1DB954),
            secondaryAccent = Color(0xFF1ED760),
            cdRimColor = Color.White.copy(alpha = 0.14f),
            textPrimary = Color.White,
            textSecondary = Color(0xFFB3B3B3),
            controlTint = Color.White,
            hubInnerColor = base,
            previewDiscColor = Color(0xFF282828),
        )
    }

    NowPlayingTheme.CD -> when (cdStyle) {
        CdStyle.ADAPTIVE -> adaptiveStyle(theme, meshColors, pureOledBlack)

        CdStyle.FILM_GRAIN -> NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = false,
            bgTop = Color(0xFF281B12),
            bgMid = Color(0xFF17100B),
            bgBottom = Color(0xFF0B0705),
            primaryAccent = Color(0xFFFF9345),
            secondaryAccent = Color(0xFFFFC178),
            cdRimColor = Color(0xFFFF8A3D).copy(alpha = 0.78f),
            textPrimary = Color(0xFFFDF5EC),
            textSecondary = Color(0xFFE7D3C0).copy(alpha = 0.74f),
            controlTint = Color(0xFFFDF5EC),
            hubInnerColor = Color(0xFF120C08).copy(alpha = 0.90f),
            previewDiscColor = Color(0xFF2E1E14),
        )

        CdStyle.JOURNAL_DOODLE -> NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = true,
            bgTop = Color(0xFFF8F1E3),
            bgMid = Color(0xFFF3E9D6),
            bgBottom = Color(0xFFECE0C8),
            primaryAccent = Color(0xFFD63B70),
            secondaryAccent = Color(0xFFF06292),
            cdRimColor = Color(0xFFEC407A).copy(alpha = 0.65f),
            textPrimary = Color(0xFF231E20),
            textSecondary = Color(0xFF5A4F53),
            controlTint = Color(0xFF231E20),
            hubInnerColor = Color(0xFF231E20).copy(alpha = 0.88f),
            previewDiscColor = Color(0xFFE7DCE4),
        )

        CdStyle.COLLAGE_CUTOUT -> NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = false,
            bgTop = Color(0xFF212025),
            bgMid = Color(0xFF17161B),
            bgBottom = Color(0xFF0E0E11),
            primaryAccent = Color(0xFFF28AA8),
            secondaryAccent = Color(0xFFFFB5C9),
            cdRimColor = Color(0xFFF28AA8).copy(alpha = 0.68f),
            textPrimary = Color(0xFFF7F4EE),
            textSecondary = Color(0xFFD6D0C8).copy(alpha = 0.76f),
            controlTint = Color(0xFFF7F4EE),
            hubInnerColor = Color(0xFF101013).copy(alpha = 0.90f),
            previewDiscColor = Color(0xFF2A2930),
        )

        CdStyle.CLOUDY_SKY -> NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = true,
            bgTop = Color(0xFFAEDBF8),
            bgMid = Color(0xFF83C2EE),
            bgBottom = Color(0xFF63A8DF),
            primaryAccent = Color(0xFF0A5EB8),
            secondaryAccent = Color(0xFF0284C7),
            cdRimColor = Color(0xFFE1F5FE).copy(alpha = 0.88f),
            textPrimary = Color(0xFF0E2338),
            textSecondary = Color(0xFF1F4264),
            controlTint = Color(0xFF0E2338),
            hubInnerColor = Color(0xFF102A43).copy(alpha = 0.86f),
            previewDiscColor = Color(0xFF79BCEB),
        )

        CdStyle.VINTAGE_BW -> NowPlayingThemeStyle(
            theme = theme,
            isLightSurface = false,
            bgTop = Color(0xFF383838),
            bgMid = Color(0xFF222222),
            bgBottom = Color(0xFF101010),
            primaryAccent = Color(0xFFF1F1F1),
            secondaryAccent = Color(0xFFABABAB),
            cdRimColor = Color(0xFF989898),
            textPrimary = Color(0xFFF5F5F5),
            textSecondary = Color(0xFFC0C0C0),
            controlTint = Color(0xFFEAEAEA),
            hubInnerColor = Color(0xFF171717),
            previewDiscColor = Color(0xFF535353),
        )
    }
}

private fun adaptiveStyle(
    theme: NowPlayingTheme,
    meshColors: List<Color>,
    pureOledBlack: Boolean,
): NowPlayingThemeStyle {
    val c0 = meshColors.getOrElse(0) { Color(0xFFFF4D73) }
    val c1 = meshColors.getOrElse(1) { androidx.compose.ui.graphics.lerp(c0, Color.White, 0.25f) }
    val bgRef = if (pureOledBlack) Color.Black else clampBackdropSwatch(c0, maxLuminance = 0.24f)
    val p0 = if (pureOledBlack && meshColors.isEmpty()) Color.White else ensureContrast(c0, bgRef, minRatio = 4.6f)
    val p1 = if (pureOledBlack && meshColors.isEmpty()) Color(0xFFE5E5EA) else ensureContrast(androidx.compose.ui.graphics.lerp(c1, Color.White, 0.22f), bgRef, minRatio = 4.6f)
    return NowPlayingThemeStyle(
        theme = theme,
        isLightSurface = false,
        bgTop = bgRef,
        bgMid = Color(0xFF141118),
        bgBottom = Color(0xFF09090D),
        primaryAccent = p0,
        secondaryAccent = p1,
        cdRimColor = Color.White.copy(alpha = 0.22f),
        textPrimary = Color.White,
        textSecondary = Color.White.copy(alpha = 0.72f),
        controlTint = Color.White,
        hubInnerColor = Color(0xFF0A0A0E).copy(alpha = 0.88f),
        previewDiscColor = Color(0xFF1A1820),
    )
}

internal val VintageCoverFilter = ColorFilter.colorMatrix(
    ColorMatrix(floatArrayOf(
        0.19f, 0.62f, 0.065f, 0f, 16f,
        0.19f, 0.62f, 0.065f, 0f, 16f,
        0.19f, 0.62f, 0.065f, 0f, 16f,
        0f, 0f, 0f, 1f, 0f,
    )),
)

@Composable
fun NowPlayingThemeBackdrop(
    theme: NowPlayingTheme,
    style: NowPlayingThemeStyle,
    meshColors: List<Color>,
    pureOledBlack: Boolean,
    modifier: Modifier = Modifier,
    cdStyle: CdStyle = CdStyle.ADAPTIVE,
) {
    if (theme == NowPlayingTheme.SPOTIFY) {
        Box(
            modifier = modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(listOf(style.bgTop, style.bgMid, style.bgBottom))),
        )
        return
    }
    if (theme != NowPlayingTheme.CD || cdStyle == CdStyle.ADAPTIVE) {
        ArtworkMeshBackdrop(
            colors = meshColors,
            pureOledBlack = pureOledBlack,
            modifier = modifier,
        )
        return
    }

    val bgBrush = remember(cdStyle, style) {
        Brush.verticalGradient(listOf(style.bgTop, style.bgMid, style.bgBottom))
    }
    val grainOffsets = remember(cdStyle) {
        if (cdStyle == CdStyle.FILM_GRAIN ||
            cdStyle == CdStyle.COLLAGE_CUTOUT ||
            cdStyle == CdStyle.VINTAGE_BW
        ) {
            val random = kotlin.random.Random(31)
            List(if (cdStyle == CdStyle.VINTAGE_BW) 1100 else 110) {
                val x = random.nextFloat()
                val y = random.nextFloat()
                val a = 0.025f + random.nextFloat() * 0.075f
                Triple(x, y, a)
            }
        } else {
            emptyList()
        }
    }

    Canvas(
        modifier = modifier
            .fillMaxSize()
            .background(bgBrush),
    ) {
        val w = size.width
        val h = size.height

        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(style.primaryAccent.copy(alpha = 0.16f), Color.Transparent),
                center = Offset(w * 0.5f, h * 0.36f),
                radius = w * 0.72f,
            ),
            radius = w * 0.72f,
            center = Offset(w * 0.5f, h * 0.36f),
        )

        for ((gx, gy, ga) in grainOffsets) {
            drawCircle(
                color = Color.White.copy(alpha = ga),
                radius = if (cdStyle == CdStyle.VINTAGE_BW) 0.45.dp.toPx() else 1.dp.toPx(),
                center = Offset(w * gx, h * gy),
            )
        }

        when (cdStyle) {
            CdStyle.JOURNAL_DOODLE -> {
                val gridColor = Color(0xFF7B8FA1).copy(alpha = 0.15f)
                val step = 22.dp.toPx()
                var x = step
                while (x < w) {
                    drawLine(gridColor, Offset(x, 0f), Offset(x, h), strokeWidth = 0.8.dp.toPx())
                    x += step
                }
                var y = step
                while (y < h) {
                    drawLine(gridColor, Offset(0f, y), Offset(w, y), strokeWidth = 0.8.dp.toPx())
                    y += step
                }
                val topTape = Path().apply {
                    moveTo(w * 0.62f, 0f)
                    lineTo(w, 0f)
                    lineTo(w, h * 0.09f)
                    lineTo(w * 0.72f, h * 0.07f)
                    lineTo(w * 0.66f, h * 0.03f)
                    close()
                }
                drawPath(topTape, Color(0xFFF6A8C1).copy(alpha = 0.72f))
                val bottomCorner = Path().apply {
                    moveTo(0f, h * 0.90f)
                    lineTo(w * 0.18f, h)
                    lineTo(0f, h)
                    close()
                }
                drawPath(bottomCorner, Color(0xFFF6A8C1).copy(alpha = 0.58f))
                drawDoodleStar(Offset(w * 0.13f, h * 0.15f), 8.dp.toPx(), Color(0xFF423A3E).copy(alpha = 0.55f))
                drawDoodleStar(Offset(w * 0.88f, h * 0.21f), 6.dp.toPx(), Color(0xFFD63B70).copy(alpha = 0.65f))
                drawDoodleHeart(Offset(w * 0.11f, h * 0.52f), 9.dp.toPx(), Color(0xFFD63B70).copy(alpha = 0.60f))
                drawDoodleHeadphones(Offset(w * 0.88f, h * 0.50f), 13.dp.toPx(), Color(0xFF3E3639).copy(alpha = 0.55f))
            }

            CdStyle.COLLAGE_CUTOUT -> {
                drawRoundRect(
                    color = Color(0xFFFF8338).copy(alpha = 0.78f),
                    topLeft = Offset(w * 0.06f, h * 0.11f),
                    size = Size(54.dp.toPx(), 14.dp.toPx()),
                    cornerRadius = CornerRadius(2.dp.toPx()),
                )
                drawRoundRect(
                    color = Color(0xFFF2ECE1).copy(alpha = 0.88f),
                    topLeft = Offset(w * 0.74f, h * 0.10f),
                    size = Size(64.dp.toPx(), 22.dp.toPx()),
                    cornerRadius = CornerRadius(2.dp.toPx()),
                )
                for (b in 0 until 9) {
                    val bw = if (b % 3 == 0) 3.dp.toPx() else 1.5.dp.toPx()
                    drawRect(
                        color = Color(0xFF1A191D),
                        topLeft = Offset(w * 0.74f + 7.dp.toPx() + b * 5.5.dp.toPx(), h * 0.10f + 4.dp.toPx()),
                        size = Size(bw, 14.dp.toPx()),
                    )
                }
                drawDoodleStar(Offset(w * 0.88f, h * 0.52f), 8.dp.toPx(), Color(0xFFF2ECE1).copy(alpha = 0.45f))
                drawDoodleStar(Offset(w * 0.12f, h * 0.53f), 6.dp.toPx(), Color(0xFFF28AA8).copy(alpha = 0.55f))
            }

            CdStyle.CLOUDY_SKY -> {
                drawCloudPuff(Offset(w * 0.18f, h * 0.15f), 46.dp.toPx(), Color.White.copy(alpha = 0.45f))
                drawCloudPuff(Offset(w * 0.82f, h * 0.22f), 54.dp.toPx(), Color.White.copy(alpha = 0.40f))
                drawCloudPuff(Offset(w * 0.24f, h * 0.88f), 64.dp.toPx(), Color.White.copy(alpha = 0.28f))
            }

            CdStyle.VINTAGE_BW -> {
                drawRect(Brush.radialGradient(
                    0f to Color.Transparent,
                    0.64f to Color.Transparent,
                    1f to Color.Black.copy(alpha = 0.32f),
                    center = Offset(w * 0.43f, h * 0.32f),
                    radius = maxOf(w, h) * 0.75f,
                ))
            }
            else -> Unit
        }
    }
}

@Composable
fun NowPlayingThemeCdBayOverlay(theme: NowPlayingTheme, cdStyle: CdStyle = CdStyle.ADAPTIVE) {
    if (theme != NowPlayingTheme.CD || cdStyle != CdStyle.COLLAGE_CUTOUT) return
    val paperColor = Color(0xFFF2ECE2)
    Canvas(modifier = Modifier.fillMaxSize()) {
        val r = size.minDimension / 2f
        val path = Path()
        val steps = 48
        for (i in 0..steps) {
            val angle = (i.toFloat() / steps) * 2.0 * Math.PI
            val jitter = if (i % 2 == 0) 1.015f else 0.975f
            val px = size.width / 2f + (r * jitter * cos(angle)).toFloat()
            val py = size.height / 2f + (r * jitter * sin(angle)).toFloat()
            if (i == 0) path.moveTo(px, py) else path.lineTo(px, py)
        }
        path.close()
        drawPath(path, paperColor.copy(alpha = 0.86f), style = Stroke(width = 9.dp.toPx()))
    }
}

fun DrawScope.drawThemeDiscTreatment(theme: NowPlayingTheme, cdStyle: CdStyle = CdStyle.ADAPTIVE) {
    if (theme != NowPlayingTheme.CD) return
    val r = size.minDimension / 2f
    when (cdStyle) {
        CdStyle.VINTAGE_BW -> {
            drawCircle(Brush.radialGradient(
                0f to Color.Transparent,
                0.78f to Color.Transparent,
                1f to Color.Black.copy(alpha = 0.35f),
            ))
            repeat(5) { index ->
                drawCircle(Color.White.copy(alpha = 0.13f), r * (0.94f + index * 0.01f),
                    style = Stroke(width = 0.5.dp.toPx()))
            }
        }
        CdStyle.FILM_GRAIN, CdStyle.CLOUDY_SKY -> {
            for (frac in listOf(0.95f, 0.87f, 0.79f)) {
                drawCircle(
                    color = Color.White.copy(alpha = 0.11f),
                    radius = r * frac,
                    style = Stroke(width = 0.9.dp.toPx()),
                )
            }
        }
        else -> Unit
    }
}

private fun DrawScope.drawDoodleStar(center: Offset, radius: Float, color: Color) {
    val path = Path()
    for (i in 0 until 10) {
        val r = if (i % 2 == 0) radius else radius * 0.45f
        val a = (i * 36.0 - 90.0) * Math.PI / 180.0
        val px = center.x + (r * cos(a)).toFloat()
        val py = center.y + (r * sin(a)).toFloat()
        if (i == 0) path.moveTo(px, py) else path.lineTo(px, py)
    }
    path.close()
    drawPath(path, color, style = Stroke(width = 1.4.dp.toPx(), join = StrokeJoin.Round))
}

private fun DrawScope.drawDoodleHeart(center: Offset, r: Float, color: Color) {
    val p = Path().apply {
        moveTo(center.x, center.y + r * 0.7f)
        cubicTo(center.x - r * 1.2f, center.y, center.x - r * 0.8f, center.y - r * 0.9f, center.x, center.y - r * 0.3f)
        cubicTo(center.x + r * 0.8f, center.y - r * 0.9f, center.x + r * 1.2f, center.y, center.x, center.y + r * 0.7f)
    }
    drawPath(p, color, style = Stroke(width = 1.4.dp.toPx(), cap = StrokeCap.Round))
}

private fun DrawScope.drawDoodleHeadphones(center: Offset, r: Float, color: Color) {
    drawArc(
        color = color,
        startAngle = 180f,
        sweepAngle = 180f,
        useCenter = false,
        topLeft = Offset(center.x - r, center.y - r),
        size = Size(r * 2f, r * 2f),
        style = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round),
    )
    drawRoundRect(color, Offset(center.x - r - 2.dp.toPx(), center.y - 2.dp.toPx()), Size(5.dp.toPx(), 9.dp.toPx()), CornerRadius(2.dp.toPx()))
    drawRoundRect(color, Offset(center.x + r - 3.dp.toPx(), center.y - 2.dp.toPx()), Size(5.dp.toPx(), 9.dp.toPx()), CornerRadius(2.dp.toPx()))
}

private fun DrawScope.drawCloudPuff(center: Offset, r: Float, color: Color) {
    drawCircle(color, r * 0.55f, Offset(center.x - r * 0.45f, center.y + r * 0.1f))
    drawCircle(color, r * 0.72f, Offset(center.x, center.y - r * 0.12f))
    drawCircle(color, r * 0.52f, Offset(center.x + r * 0.5f, center.y + r * 0.12f))
}

@Composable
fun ThemePreviewSwatch(
    theme: NowPlayingTheme,
    modifier: Modifier = Modifier,
    artworkUrl: String? = null,
    meshColors: List<Color> = emptyList(),
    cdStyle: CdStyle = CdStyle.ADAPTIVE,
) {
    val style = remember(theme, cdStyle, meshColors) { nowPlayingThemeStyle(theme, meshColors, cdStyle = cdStyle) }
    val full = theme == NowPlayingTheme.FULL_ARTWORK
    val apple = theme == NowPlayingTheme.APPLE_MUSIC
    val spotify = theme == NowPlayingTheme.SPOTIFY
    val isCd = theme == NowPlayingTheme.CD

    Box(
        modifier = modifier.clip(RoundedCornerShape(14.dp))
            .background(Brush.verticalGradient(listOf(style.bgTop, style.bgMid, style.bgBottom))),
        contentAlignment = Alignment.Center,
    ) {
        if (isCd && cdStyle != CdStyle.ADAPTIVE) {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * 0.4f)) {
                NowPlayingThemeBackdrop(theme, style, meshColors, pureOledBlack = false, cdStyle = cdStyle)
            }
        }
        val cover = when {
            full -> Modifier.fillMaxSize()
            apple -> Modifier.fillMaxHeight(0.70f).aspectRatio(1f).clip(RoundedCornerShape(6.dp))
                .border(0.6.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(6.dp))
            spotify -> Modifier.align(Alignment.TopCenter).padding(top = 7.dp)
                .fillMaxHeight(0.56f).aspectRatio(1f).clip(RoundedCornerShape(4.dp))
            else -> Modifier.fillMaxHeight(0.78f).aspectRatio(1f).clip(CircleShape)
                .border(1.dp, style.cdRimColor, CircleShape)
        }
        Box(
            modifier = cover.background(Brush.linearGradient(listOf(style.primaryAccent, style.previewDiscColor))),
            contentAlignment = Alignment.Center,
        ) {
            if (!artworkUrl.isNullOrBlank()) {
                AsyncImage(
                    model = artworkUrl,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    colorFilter = if (isCd && cdStyle == CdStyle.VINTAGE_BW) VintageCoverFilter else null,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Canvas(Modifier.fillMaxSize()) {
                    drawCircle(style.secondaryAccent, size.minDimension * 0.18f, Offset(size.width * 0.70f, size.height * 0.32f))
                    drawCircle(style.previewDiscColor, size.width * 0.68f, Offset(size.width * 0.22f, size.height * 1.18f))
                }
            }
            if (full) {
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, style.bgBottom))))
            } else if (isCd) {
                Canvas(Modifier.fillMaxSize()) { drawThemeDiscTreatment(theme, cdStyle) }
                Box(Modifier.fillMaxHeight(0.28f).aspectRatio(1f).clip(CircleShape)
                    .background(style.hubInnerColor).border(1.dp, Color.White.copy(0.55f), CircleShape))
            }
        }
        if (spotify) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 5.dp)
                    .size(16.dp)
                    .background(Color.White, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Rounded.PlayArrow,
                    contentDescription = null,
                    tint = Color.Black,
                    modifier = Modifier.size(11.dp),
                )
            }
            Box(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(start = 10.dp, bottom = 10.dp)
                    .size(5.dp)
                    .background(Color(0xFF1DB954), CircleShape),
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerThemePicker(
    activeTheme: NowPlayingTheme,
    cdStyle: CdStyle,
    artworkUrl: String?,
    meshColors: List<Color>,
    onSelectTheme: (NowPlayingTheme) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        Text(
            "Player Themes",
            color = tokens.textPrimary,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 24.sp,
            modifier = Modifier.padding(start = 20.dp, bottom = 16.dp),
        )
        LazyVerticalGrid(
            columns = GridCells.Fixed(2),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 28.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(NowPlayingTheme.entries, key = { it.id }) { theme ->
                val selected = theme == activeTheme
                val shape = RoundedCornerShape(18.dp)
                Column(
                    Modifier.clip(shape)
                        .background(if (selected) tokens.accent.copy(alpha = 0.10f) else tokens.fieldFill)
                        .border(if (selected) 1.5.dp else 0.5.dp, if (selected) tokens.accent else tokens.divider, shape)
                        .selectable(selected, role = Role.RadioButton, onClick = {
                            onSelectTheme(theme)
                            onDismiss()
                        })
                        .padding(5.dp),
                ) {
                    Box {
                        ThemePreviewSwatch(
                            theme = theme,
                            cdStyle = cdStyle,
                            artworkUrl = artworkUrl,
                            meshColors = meshColors,
                            modifier = Modifier.fillMaxWidth().aspectRatio(1.32f),
                        )
                        if (selected) {
                            Icon(
                                Icons.Rounded.Check, contentDescription = null, tint = tokens.onAccent,
                                modifier = Modifier.align(Alignment.TopEnd).padding(7.dp)
                                    .size(22.dp).background(tokens.accent, CircleShape).padding(3.dp),
                            )
                        }
                    }
                    Text(
                        text = if (theme == NowPlayingTheme.CD) "CD · ${cdStyle.title}" else theme.title,
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 9.dp),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CdStylePicker(
    activeStyle: CdStyle,
    artworkUrl: String?,
    meshColors: List<Color>,
    onSelectStyle: (CdStyle) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        Text(
            "CD Style",
            color = tokens.textPrimary,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 24.sp,
            modifier = Modifier.padding(start = 20.dp, bottom = 16.dp),
        )
        LazyVerticalGrid(
            columns = GridCells.Fixed(2),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 28.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(CdStyle.entries, key = { it.id }) { style ->
                val selected = style == activeStyle
                val shape = RoundedCornerShape(18.dp)
                Column(
                    Modifier.clip(shape)
                        .background(if (selected) tokens.accent.copy(alpha = 0.10f) else tokens.fieldFill)
                        .border(if (selected) 1.5.dp else 0.5.dp, if (selected) tokens.accent else tokens.divider, shape)
                        .selectable(selected, role = Role.RadioButton, onClick = {
                            onSelectStyle(style)
                            onDismiss()
                        })
                        .padding(5.dp),
                ) {
                    Box {
                        ThemePreviewSwatch(
                            theme = NowPlayingTheme.CD,
                            cdStyle = style,
                            artworkUrl = artworkUrl,
                            meshColors = meshColors,
                            modifier = Modifier.fillMaxWidth().aspectRatio(1.32f),
                        )
                        if (selected) {
                            Icon(
                                Icons.Rounded.Check, contentDescription = null, tint = tokens.onAccent,
                                modifier = Modifier.align(Alignment.TopEnd).padding(7.dp)
                                    .size(22.dp).background(tokens.accent, CircleShape).padding(3.dp),
                            )
                        }
                    }
                    Text(
                        text = style.title,
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 9.dp),
                    )
                }
            }
        }
    }
}
