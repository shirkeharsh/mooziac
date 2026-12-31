package app.mooziac.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import app.mooziac.R
import app.mooziac.core.data.AccentMode
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.CdStyle
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.data.ThemeSettings
import com.kyant.backdrop.backdrops.LayerBackdrop
import io.github.fletchmckee.liquid.LiquidState

internal val InterTextFontFamily = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold),
    Font(R.font.inter_extrabold, FontWeight.ExtraBold),
)

internal val InterDisplayFontFamily = FontFamily(
    Font(R.font.inter_display_semibold, FontWeight.SemiBold),
    Font(R.font.inter_display_bold, FontWeight.Bold),
    Font(R.font.inter_display_extrabold, FontWeight.ExtraBold),
)

val AppDisplayFontFamily: FontFamily
    @Composable get() = MaterialTheme.typography.titleLarge.fontFamily ?: FontFamily.Default

val AppTextFontFamily: FontFamily
    @Composable get() = MaterialTheme.typography.bodyMedium.fontFamily ?: FontFamily.Default

private val standard = Typography()

private fun appTypography(body: FontFamily, display: FontFamily) = Typography(
    displayMedium = standard.displayMedium.copy(fontFamily = display),
    displaySmall = standard.displaySmall.copy(fontFamily = display),
    headlineSmall = standard.headlineSmall.copy(fontFamily = display),
    titleSmall = standard.titleSmall.copy(fontFamily = display),
    displayLarge = TextStyle(
        fontFamily = display,
        fontWeight = FontWeight.Bold,
        fontSize = 36.sp,
        lineHeight = 42.sp,
        letterSpacing = (-0.6).sp,
    ),
    headlineLarge = TextStyle(
        fontFamily = display,
        fontWeight = FontWeight.Bold,
        fontSize = 32.sp,
        lineHeight = 38.sp,
        letterSpacing = (-0.5).sp,
    ),
    headlineMedium = TextStyle(
        fontFamily = display,
        fontWeight = FontWeight.Bold,
        fontSize = 24.sp,
        lineHeight = 30.sp,
        letterSpacing = (-0.35).sp,
    ),
    titleLarge = TextStyle(
        fontFamily = display,
        fontWeight = FontWeight.Bold,
        fontSize = 20.sp,
        lineHeight = 26.sp,
        letterSpacing = (-0.25).sp,
    ),
    titleMedium = TextStyle(
        fontFamily = display,
        fontWeight = FontWeight.SemiBold,
        fontSize = 17.sp,
        lineHeight = 22.sp,
        letterSpacing = (-0.15).sp,
    ),
    bodyLarge = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.Medium,
        fontSize = 15.sp,
        lineHeight = 21.sp,
        letterSpacing = (-0.1).sp,
    ),
    bodyMedium = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.Normal,
        fontSize = 13.5.sp,
        lineHeight = 19.sp,
        letterSpacing = (-0.05).sp,
    ),
    bodySmall = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.Normal,
        fontSize = 12.sp,
        lineHeight = 16.sp,
        letterSpacing = 0.sp,
    ),
    labelLarge = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.SemiBold,
        fontSize = 14.sp,
        lineHeight = 18.sp,
        letterSpacing = (-0.1).sp,
    ),
    labelMedium = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.SemiBold,
        fontSize = 12.sp,
        lineHeight = 16.sp,
        letterSpacing = 0.sp,
    ),
    labelSmall = TextStyle(
        fontFamily = body,
        fontWeight = FontWeight.SemiBold,
        fontSize = 10.sp,
        lineHeight = 13.sp,
        letterSpacing = 0.1.sp,
    ),
)

private val timecode = TextStyle(
    fontWeight = FontWeight.Medium,
    fontSize = 11.5.sp,
    fontFeatureSettings = "tnum",
    letterSpacing = 0.2.sp,
)

val MooziacTimecodeStyle: TextStyle
    @Composable get() {
        val font = AppTextFontFamily
        return remember(font) { timecode.copy(fontFamily = font) }
    }

@Immutable
data class MooziacUiTokens(
    val themeMode: MooziacThemeMode,
    val nowPlayingTheme: NowPlayingTheme = NowPlayingTheme.FULL_ARTWORK,
    val cdStyle: CdStyle = CdStyle.ADAPTIVE,
    val isLightSurface: Boolean,
    val accent: Color,
    val onAccent: Color,
    val pureOledBlack: Boolean,
    val canvasBg: Color,
    val cardBg: Color,
    val glassFill: Color,
    val glassStrongFill: Color,
    val glassBorder: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    val controlTint: Color,
    val divider: Color,
    val dialogSurface: Color,
    val fieldFill: Color,
    val fieldBorder: Color,
)

val LocalMooziacTokens = staticCompositionLocalOf {
    buildTokens(ThemeSettings(), emptyList())
}

val LocalLayerBackdrop = compositionLocalOf<LayerBackdrop?> { null }
val LocalPageLiquidState = compositionLocalOf<LiquidState?> { null }

private fun relativeContrast(a: Color, b: Color): Float {
    val l1 = a.luminance()
    val l2 = b.luminance()
    val bright = maxOf(l1, l2)
    val dark = minOf(l1, l2)
    return (bright + 0.05f) / (dark + 0.05f)
}

/** Ensures foreground color meets contrast ratio over [background] by nudging lightness cleanly. */
fun ensureContrast(fg: Color, background: Color, minRatio: Float = 4.5f): Color {
    if (relativeContrast(fg, background) >= minRatio) return fg
    val bgLum = background.luminance()
    val target = if (bgLum < 0.45f) Color.White else Color(0xFF0A0A0C)
    var candidate = fg
    for (step in 1..10) {
        candidate = androidx.compose.ui.graphics.lerp(fg, target, step / 10f)
        if (relativeContrast(candidate, background) >= minRatio) return candidate
    }
    return target
}

/** Clamps bright artwork swatches so adaptive backdrops stay deep and keep light text legible. */
fun clampBackdropSwatch(color: Color, maxLuminance: Float = 0.24f): Color {
    val lum = color.luminance()
    if (lum <= maxLuminance) return color.copy(alpha = 1f)
    val scale = (maxLuminance / lum.coerceAtLeast(0.01f)).coerceIn(0.18f, 1f)
    return Color(
        red = (color.red * scale).coerceIn(0.04f, 0.85f),
        green = (color.green * scale).coerceIn(0.04f, 0.85f),
        blue = (color.blue * scale).coerceIn(0.06f, 0.90f),
        alpha = 1f,
    )
}

internal fun previewTokensForMode(
    mode: MooziacThemeMode,
    ambientColors: List<Color> = emptyList(),
): MooziacUiTokens = buildTokens(ThemeSettings(themeMode = mode), ambientColors)

private fun parseHexColor(hex: String, fallback: Color = Color(0xFFFA4059)): Color =
    runCatching {
        Color(android.graphics.Color.parseColor(if (hex.startsWith("#")) hex else "#$hex"))
    }.getOrDefault(fallback)

private fun applyAccentAndAmoled(tokens: MooziacUiTokens, settings: ThemeSettings): MooziacUiTokens {
    val adjustedCanvas = if (settings.amoledOverride && !tokens.isLightSurface) Color.Black else tokens.canvasBg
    val adjustedAccent = when (settings.accentMode) {
        AccentMode.DYNAMIC -> tokens.accent
        AccentMode.MONOCHROME -> if (tokens.isLightSurface) Color(0xFF141418) else Color.White
        AccentMode.MANUAL -> ensureContrast(parseHexColor(settings.customAccentHex, tokens.accent), tokens.cardBg, minRatio = 4.0f)
    }
    val adjustedOnAccent = if (relativeContrast(Color(0xFF0A0A0C), adjustedAccent) >= relativeContrast(Color.White, adjustedAccent)) {
        Color(0xFF0A0A0C)
    } else {
        Color.White
    }
    return tokens.copy(
        pureOledBlack = tokens.pureOledBlack || (settings.amoledOverride && !tokens.isLightSurface),
        canvasBg = adjustedCanvas,
        accent = adjustedAccent,
        onAccent = adjustedOnAccent,
    )
}

private fun buildTokens(settings: ThemeSettings, ambientColors: List<Color>): MooziacUiTokens {
    val base = when (settings.themeMode) {
        MooziacThemeMode.ADAPTIVE -> {
            val dom = ambientColors.firstOrNull { it.luminance() > 0.08f } ?: ambientColors.firstOrNull()
            // Harmonious artwork-derived accent clamped to stay vivid and readable on dark surfaces
            val rawAccent = if (dom != null && dom.luminance() > 0.14f) {
                Color(
                    red = (dom.red * 1.15f).coerceIn(0.28f, 1f),
                    green = (dom.green * 1.12f).coerceIn(0.22f, 1f),
                    blue = (dom.blue * 1.12f).coerceIn(0.22f, 1f),
                    alpha = 1f,
                )
            } else {
                Color(0xFFFA2D48)
            }
            val cardSurface = if (dom != null) {
                val c = clampBackdropSwatch(dom, 0.12f)
                Color(
                    red = (c.red * 0.45f).coerceIn(0.05f, 0.16f),
                    green = (c.green * 0.45f).coerceIn(0.05f, 0.16f),
                    blue = (c.blue * 0.50f).coerceIn(0.07f, 0.20f),
                    alpha = 1f,
                )
            } else {
                Color(0xFF14151D)
            }
            val bg = if (dom != null) {
                val c = clampBackdropSwatch(dom, 0.16f)
                Color(
                    red = (c.red * 0.35f).coerceIn(0.04f, 0.14f),
                    green = (c.green * 0.35f).coerceIn(0.04f, 0.14f),
                    blue = (c.blue * 0.40f).coerceIn(0.06f, 0.17f),
                    alpha = 1f,
                )
            } else {
                Color(0xFF0C0D12)
            }
            // Keep adaptive accent readable as icon/label tint against dark adaptive surfaces (e.g., deep navy art -> lift tint)
            val accent = ensureContrast(rawAccent, cardSurface, minRatio = 4.2f)
            val onAccent = if (relativeContrast(Color(0xFF0A0A0C), accent) >= relativeContrast(Color.White, accent)) {
                Color(0xFF0A0A0C)
            } else {
                Color.White
            }
            val border = if (dom != null) {
                val c = ensureContrast(dom, cardSurface, minRatio = 2.4f)
                c.copy(alpha = 0.32f)
            } else {
                Color.White.copy(alpha = 0.18f)
            }
            MooziacUiTokens(
                themeMode = MooziacThemeMode.ADAPTIVE,
                nowPlayingTheme = settings.nowPlayingTheme,
                cdStyle = settings.cdStyle,
                isLightSurface = false,
                accent = accent,
                onAccent = onAccent,
                pureOledBlack = false,
                canvasBg = bg,
                cardBg = cardSurface,
                glassFill = cardSurface.copy(alpha = 0.68f),
                glassStrongFill = Color.White.copy(alpha = 0.13f),
                glassBorder = border,
                textPrimary = Color.White,
                textSecondary = Color.White.copy(alpha = 0.84f),
                textTertiary = Color.White.copy(alpha = 0.66f),
                controlTint = Color.White.copy(alpha = 0.92f),
                divider = Color.White.copy(alpha = 0.12f),
                dialogSurface = Color(0xFF14151D),
                fieldFill = Color.White.copy(alpha = 0.08f),
                fieldBorder = Color.White.copy(alpha = 0.18f),
            )
        }

        MooziacThemeMode.OLED_DARK -> MooziacUiTokens(
            themeMode = MooziacThemeMode.OLED_DARK,
            nowPlayingTheme = settings.nowPlayingTheme,
            cdStyle = settings.cdStyle,
            isLightSurface = false,
            accent = Color.White,
            onAccent = Color.Black,
            pureOledBlack = true,
            canvasBg = Color.Black,
            cardBg = Color(0xFF06060A),
            glassFill = Color.Black.copy(alpha = 0.78f),
            glassStrongFill = Color.White.copy(alpha = 0.13f),
            glassBorder = Color.White.copy(alpha = 0.18f),
            textPrimary = Color.White,
            textSecondary = Color.White.copy(alpha = 0.72f),
            textTertiary = Color.White.copy(alpha = 0.52f),
            controlTint = Color.White.copy(alpha = 0.92f),
            divider = Color.White.copy(alpha = 0.12f),
            dialogSurface = Color(0xFF0B0B10),
            fieldFill = Color.White.copy(alpha = 0.08f),
            fieldBorder = Color.White.copy(alpha = 0.18f),
        )

        MooziacThemeMode.CRYSTAL_GLASS -> MooziacUiTokens(
            themeMode = MooziacThemeMode.CRYSTAL_GLASS,
            nowPlayingTheme = settings.nowPlayingTheme,
            cdStyle = settings.cdStyle,
            isLightSurface = true,
            accent = Color(0xFF111115),
            onAccent = Color.White,
            pureOledBlack = false,
            canvasBg = Color(0xFFF2F2F7),
            cardBg = Color(0xFFFFFFFF),
            glassFill = Color(0xFFFFFFFF).copy(alpha = 0.84f),
            glassStrongFill = Color(0xFF000000).copy(alpha = 0.06f),
            glassBorder = Color(0xFF000000).copy(alpha = 0.08f),
            textPrimary = Color(0xFF0A0A0E),
            textSecondary = Color(0xFF4A4A52),
            textTertiary = Color(0xFF6E6E77),
            controlTint = Color(0xFF111115).copy(alpha = 0.90f),
            divider = Color(0xFF000000).copy(alpha = 0.08f),
            dialogSurface = Color(0xFFFAFAFC),
            fieldFill = Color(0xFF000000).copy(alpha = 0.045f),
            fieldBorder = Color(0xFF000000).copy(alpha = 0.10f),
        )
    }
    return applyAccentAndAmoled(base, settings)
}

val LocalLowPower = androidx.compose.runtime.compositionLocalOf { false }
internal val LocalLyricsStyle = androidx.compose.runtime.compositionLocalOf { LyricsStyle.KARAOKE }
internal val LocalButtonAnimation = androidx.compose.runtime.compositionLocalOf { ButtonAnimation.MORPH }

@Composable
fun MooziacTheme(
    settings: ThemeSettings,
    fonts: AppFontStore,
    lowPower: Boolean = false,
    ambientColors: List<Color> = emptyList(),
    backdrop: LayerBackdrop? = null,
    liquidState: LiquidState? = null,
    content: @Composable () -> Unit,
) {
    val family by produceState(fonts.cached(settings.appFont), settings.appFont, fonts) {
        value = fonts.load(settings.appFont)
    }
    val typography = remember(family) {
        appTypography(family ?: InterTextFontFamily, family ?: InterDisplayFontFamily)
    }
    val tokens = buildTokens(settings, ambientColors)
    val scheme = if (tokens.isLightSurface) {
        lightColorScheme(
            primary = tokens.accent,
            secondary = tokens.accent,
            tertiary = Color(0xFF3A3A44),
            background = tokens.canvasBg,
            surface = tokens.cardBg,
            surfaceVariant = Color(0xFFE8E8ED),
            onPrimary = tokens.onAccent,
            onBackground = tokens.textPrimary,
            onSurface = tokens.textPrimary,
            onSurfaceVariant = tokens.textSecondary,
            outline = tokens.glassBorder,
        )
    } else {
        darkColorScheme(
            primary = tokens.accent,
            secondary = tokens.accent,
            tertiary = Color(0xFF5E5CE6),
            background = tokens.canvasBg,
            surface = tokens.cardBg,
            surfaceVariant = Color(0xFF1E1E28),
            onPrimary = tokens.onAccent,
            onBackground = tokens.textPrimary,
            onSurface = tokens.textPrimary,
            onSurfaceVariant = tokens.textSecondary,
            outline = tokens.glassBorder,
        )
    }

    CompositionLocalProvider(
        androidx.compose.material3.LocalContentColor provides tokens.textPrimary,
        LocalLowPower provides lowPower,
        LocalButtonAnimation provides settings.buttonAnimation,
        LocalLyricsStyle provides settings.lyricsStyle,
        LocalMooziacTokens provides tokens,
        LocalLayerBackdrop provides backdrop,
        LocalPageLiquidState provides liquidState,
    ) {
        MaterialTheme(
            colorScheme = scheme,
            typography = typography,
            content = content,
        )
    }
}
