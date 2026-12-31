package app.mooziac.ui.onboarding

import android.app.Activity
import android.app.LocaleManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.LocaleList
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Coffee
import androidx.compose.material.icons.rounded.DataSaverOn
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.util.lerp
import app.mooziac.AppGraph
import app.mooziac.R
import app.mooziac.core.data.AppIconManager
import app.mooziac.core.data.AppIconStyle
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ThemeSettings
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.screens.AppThemePreviewSwatch
import app.mooziac.ui.screens.SettingsPage
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.ThemePreviewSwatch
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** Kept for HomeScreen anchor compatibility. */
internal var tourAccountAnchor by mutableStateOf<Rect?>(null)

// Always render the welcome tutorial in Mooziac's signature OLED obsidian dark palette.
private val TourBg = Color(0xFF050507)
private val TourCard = Color(0xFF121218)
private val TourBorder = Color.White.copy(alpha = 0.10f)
private val TourText = Color(0xFFF6F6F8)
private val TourMuted = Color(0xFFA1A1B0)
private val TourDim = Color(0xFF6B6B7B)
private val TourAccent = Color(0xFFFA4059)
private val TourGold = Color(0xFFFFD166)
private val GithubUrl = "https://github.com/shirkeharsh/mooziac"
private val BuyCoffeeUrl = "https://buymeacoffee.com/shirkeharsh"

private data class WelcomeLocale(val tag: String, val label: String)

private val WELCOME_LOCALES = listOf(
    WelcomeLocale("en", "English"),
    WelcomeLocale("hi", "हिन्दी"),
    WelcomeLocale("es", "Español"),
    WelcomeLocale("pt", "Português"),
    WelcomeLocale("fr", "Français"),
    WelcomeLocale("de", "Deutsch"),
    WelcomeLocale("ja", "日本語"),
    WelcomeLocale("ko", "한국어"),
    WelcomeLocale("ar", "العربية"),
    WelcomeLocale("zh-CN", "中文"),
    WelcomeLocale("ru", "Русский"),
    WelcomeLocale("id", "Bahasa"),
)

private const val TOUR_PAGES = 5

@Composable
internal fun WelcomeTourHost(
    graph: AppGraph,
    openSettings: (SettingsPage) -> Unit = {},
) {
    val context = LocalContext.current
    val store = remember { context.getSharedPreferences("welcome_tour", Context.MODE_PRIVATE) }
    var seen by remember { mutableStateOf(store.getBoolean("seen", false)) }

    AnimatedVisibility(
        visible = !seen,
        enter = fadeIn(tween(260, easing = FastOutSlowInEasing)) +
            scaleIn(tween(300, easing = FastOutSlowInEasing), initialScale = 0.97f),
        exit = fadeOut(tween(220, easing = FastOutSlowInEasing)),
    ) {
        val finish = {
            store.edit().putBoolean("seen", true).apply()
            seen = true
        }
        AppleWelcomeFlow(
            graph = graph,
            initialPage = 0,
            onFinish = finish,
            onSignIn = {
                finish()
                openSettings(SettingsPage.ACCOUNT)
            },
        )
    }
}

@Composable
private fun AppleWelcomeFlow(
    graph: AppGraph,
    initialPage: Int,
    onFinish: () -> Unit,
    onSignIn: () -> Unit,
) {
    val context = LocalContext.current
    val haptics = rememberMooziacHaptics()
    val scope = rememberCoroutineScope()
    val theme by graph.prefs.themeFlow.collectAsState(initial = ThemeSettings())
    val media by graph.media.options.collectAsState()
    val playerState by graph.player.displayState.collectAsState()

    val localePrefs = remember { context.getSharedPreferences("app_locale", Context.MODE_PRIVATE) }
    val initialLocale = remember { localePrefs.getString("locale_tag", "").orEmpty() }
    var selectedLocale by remember { mutableStateOf(initialLocale) }

    val applyLocaleAndFinish = {
        val chosen = selectedLocale
        if (chosen != initialLocale) {
            localePrefs.edit().putString("locale_tag", chosen).apply()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val lm = context.getSystemService(LocaleManager::class.java)
                lm?.applicationLocales = if (chosen.isBlank()) {
                    LocaleList.getEmptyLocaleList()
                } else {
                    LocaleList.forLanguageTags(chosen)
                }
            } else {
                (context as? Activity)?.recreate()
            }
        }
        onFinish()
    }

    val pagerState = rememberPagerState(initialPage = initialPage) { TOUR_PAGES }
    val page = pagerState.currentPage

    BackHandler {
        if (page > 0) {
            scope.launch { pagerState.animateScrollToPage(page - 1, animationSpec = spring(stiffness = 360f)) }
        } else {
            applyLocaleAndFinish()
        }
    }

    val glowPrimary by animateColorAsState(
        when (page) {
            3 -> Color(0xFF8B5CF6).copy(alpha = 0.24f)
            4 -> TourGold.copy(alpha = 0.14f)
            else -> TourAccent.copy(alpha = 0.26f)
        },
        tween(460),
        label = "welcomeGlow1",
    )
    val glowSecondary by animateColorAsState(
        when (page) {
            3 -> TourAccent.copy(alpha = 0.16f)
            4 -> TourAccent.copy(alpha = 0.18f)
            else -> Color(0xFF4F46E5).copy(alpha = 0.14f)
        },
        tween(460),
        label = "welcomeGlow2",
    )

    Box(
        Modifier
            .fillMaxSize()
            .background(TourBg),
    ) {
        Canvas(Modifier.fillMaxSize()) {
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(glowPrimary, Color.Transparent),
                    center = Offset(size.width * 0.5f, size.height * 0.15f),
                    radius = size.maxDimension * 0.62f,
                ),
                center = Offset(size.width * 0.5f, size.height * 0.15f),
                radius = size.maxDimension * 0.62f,
            )
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(glowSecondary, Color.Transparent),
                    center = Offset(size.width * 0.85f, size.height * 0.86f),
                    radius = size.maxDimension * 0.48f,
                ),
                center = Offset(size.width * 0.85f, size.height * 0.86f),
                radius = size.maxDimension * 0.48f,
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .safeDrawingPadding()
                .padding(horizontal = 24.dp, vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().height(40.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.weight(1f),
                ) {
                    repeat(TOUR_PAGES) { idx ->
                        val active = idx == page
                        val pillWidth by animateDpAsState(
                            targetValue = if (active) 24.dp else 7.dp,
                            animationSpec = spring(dampingRatio = 0.8f, stiffness = 380f),
                            label = "tourPill",
                        )
                        Box(
                            Modifier
                                .height(6.dp)
                                .width(pillWidth)
                                .clip(CircleShape)
                                .background(if (active) TourAccent else Color.White.copy(alpha = 0.22f)),
                        )
                    }
                }
                TextButton(onClick = { haptics.click(); applyLocaleAndFinish() }) {
                    Text(
                        text = if (page == TOUR_PAGES - 1) "Done" else "Skip",
                        color = TourMuted,
                        fontWeight = FontWeight.Medium,
                        fontSize = 14.sp,
                    )
                }
            }

            HorizontalPager(
                state = pagerState,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) { idx ->
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState()),
                    contentAlignment = Alignment.Center,
                ) {
                    when (idx) {
                        0 -> WelcomeLanguageStep(
                            selectedLocale = selectedLocale,
                            onSelectLocale = { tag ->
                                haptics.tab()
                                // Save immediately without recreating Activity mid-tour (eliminates black-screen blink!).
                                selectedLocale = tag
                                localePrefs.edit().putString("locale_tag", tag).apply()
                            },
                        )
                        1 -> WelcomeAppearanceStep(
                            theme = theme,
                            meshColors = playerState.meshColors,
                            onSelectMode = { mode ->
                                haptics.tab()
                                scope.launch { graph.prefs.setThemeMode(mode) }
                            },
                            onSelectPlayer = { np ->
                                haptics.tab()
                                scope.launch { graph.prefs.setNowPlayingTheme(np) }
                            },
                        )
                        2 -> WelcomeIconStep(
                            activeIcon = theme.appIconStyle,
                            onSelectIcon = { style ->
                                haptics.tab()
                                AppIconManager.apply(context, style)
                                scope.launch { graph.prefs.setAppIconStyle(style) }
                            },
                        )
                        3 -> WelcomeGesturesStep()
                        else -> WelcomeFinishStep(
                            dataSaver = media.dataSaver,
                            onToggleDataSaver = { enabled ->
                                haptics.tab()
                                graph.media.update { copy(dataSaver = enabled) }
                            },
                            onSignIn = {
                                haptics.click()
                                onSignIn()
                            },
                            onBuyCoffee = {
                                haptics.click()
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(BuyCoffeeUrl))) }
                            },
                            onStarGithub = {
                                haptics.click()
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(GithubUrl))) }
                            },
                        )
                    }
                }
            }

            Spacer(Modifier.height(14.dp))

            val isLast = page == TOUR_PAGES - 1
            Box(
                modifier = Modifier
                    .widthIn(max = 420.dp)
                    .fillMaxWidth()
                    .height(54.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(TourAccent)
                    .clickable {
                        haptics.click()
                        if (isLast) {
                            applyLocaleAndFinish()
                        } else {
                            scope.launch {
                                pagerState.animateScrollToPage(
                                    page + 1,
                                    animationSpec = spring(dampingRatio = Spring.DampingRatioNoBouncy, stiffness = 340f),
                                )
                            }
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center,
                ) {
                    Text(
                        text = if (isLast) "Start Listening" else "Continue",
                        color = Color.White,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 16.sp,
                    )
                    if (!isLast) {
                        Spacer(Modifier.width(8.dp))
                        Icon(
                            imageVector = Icons.AutoMirrored.Rounded.ArrowForward,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun WelcomeLanguageStep(
    selectedLocale: String,
    onSelectLocale: (String) -> Unit,
) {
    val effective = selectedLocale.ifBlank { "en" }
    Column(
        modifier = Modifier
            .widthIn(max = 420.dp)
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(86.dp)
                .shadow(
                    elevation = 24.dp,
                    shape = RoundedCornerShape(24.dp),
                    ambientColor = TourAccent.copy(alpha = 0.45f),
                    spotColor = TourAccent.copy(alpha = 0.55f),
                )
                .clip(RoundedCornerShape(24.dp))
                .border(0.8.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(24.dp)),
        ) {
            Image(
                painter = painterResource(R.drawable.app_icon_preview_glass),
                contentDescription = "Mooziac",
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }

        Spacer(Modifier.height(22.dp))
        Text(
            text = "Welcome to Mooziac",
            color = TourText,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 29.sp,
            letterSpacing = (-0.6).sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = "Pick your language to get started.",
            color = TourMuted,
            fontSize = 15.sp,
            textAlign = TextAlign.Center,
        )

        Spacer(Modifier.height(28.dp))

        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            WELCOME_LOCALES.chunked(3).forEach { row ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    row.forEach { loc ->
                        val active = effective == loc.tag
                        val shape = RoundedCornerShape(14.dp)
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(46.dp)
                                .clip(shape)
                                .background(
                                    if (active) TourAccent.copy(alpha = 0.20f) else TourCard.copy(alpha = 0.82f),
                                )
                                .border(
                                    width = if (active) 1.5.dp else 0.7.dp,
                                    color = if (active) TourAccent else TourBorder,
                                    shape = shape,
                                )
                                .clickable { onSelectLocale(loc.tag) }
                                .padding(horizontal = 8.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = loc.label,
                                color = if (active) TourText else TourMuted,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                fontSize = 13.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WelcomeAppearanceStep(
    theme: ThemeSettings,
    meshColors: List<Color>,
    onSelectMode: (MooziacThemeMode) -> Unit,
    onSelectPlayer: (NowPlayingTheme) -> Unit,
) {
    Column(
        modifier = Modifier
            .widthIn(max = 420.dp)
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = "Make it yours",
            color = TourText,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 27.sp,
            letterSpacing = (-0.5).sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = "Choose your app theme & player style.",
            color = TourMuted,
            fontSize = 14.5.sp,
            textAlign = TextAlign.Center,
        )

        Spacer(Modifier.height(24.dp))

        Text(
            text = "APP THEME",
            color = TourDim,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 1.sp,
            modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            MooziacThemeMode.entries.chunked(2).forEach { pair ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    pair.forEach { mode ->
                        val active = mode == theme.themeMode
                        val shape = RoundedCornerShape(16.dp)
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .clip(shape)
                                .background(if (active) TourAccent.copy(alpha = 0.18f) else TourCard.copy(alpha = 0.85f))
                                .border(if (active) 1.5.dp else 0.7.dp, if (active) TourAccent else TourBorder, shape)
                                .clickable { onSelectMode(mode) }
                                .padding(horizontal = 12.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            AppThemePreviewSwatch(mode = mode, meshColors = meshColors, modifier = Modifier.size(28.dp))
                            Text(
                                text = mode.title,
                                color = TourText,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                fontSize = 13.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }

        Spacer(Modifier.height(24.dp))

        Text(
            text = "NOW PLAYING STYLE",
            color = TourDim,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 1.sp,
            modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            NowPlayingTheme.entries.chunked(2).forEach { pair ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    pair.forEach { np ->
                        val active = np == theme.nowPlayingTheme
                        val shape = RoundedCornerShape(16.dp)
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .clip(shape)
                                .background(if (active) TourAccent.copy(alpha = 0.18f) else TourCard.copy(alpha = 0.85f))
                                .border(if (active) 1.5.dp else 0.7.dp, if (active) TourAccent else TourBorder, shape)
                                .clickable { onSelectPlayer(np) }
                                .padding(horizontal = 12.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            ThemePreviewSwatch(theme = np, cdStyle = theme.cdStyle, modifier = Modifier.size(28.dp))
                            Text(
                                text = np.title,
                                color = TourText,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                fontSize = 13.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun WelcomeIconStep(
    activeIcon: AppIconStyle,
    onSelectIcon: (AppIconStyle) -> Unit,
) {
    Column(
        modifier = Modifier
            .widthIn(max = 420.dp)
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = "Choose your icon",
            color = TourText,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 27.sp,
            letterSpacing = (-0.5).sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = "Switch between 9 handcrafted icons anytime.",
            color = TourMuted,
            fontSize = 14.5.sp,
            textAlign = TextAlign.Center,
        )

        Spacer(Modifier.height(26.dp))

        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            AppIconStyle.entries.chunked(3).forEach { row ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    row.forEach { style ->
                        val active = style == activeIcon
                        val cardShape = RoundedCornerShape(18.dp)
                        val iconShape = RoundedCornerShape(18.dp)
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clip(cardShape)
                                .background(if (active) TourAccent.copy(alpha = 0.18f) else TourCard.copy(alpha = 0.72f))
                                .border(if (active) 1.5.dp else 0.6.dp, if (active) TourAccent else TourBorder, cardShape)
                                .clickable { onSelectIcon(style) }
                                .padding(horizontal = 8.dp, vertical = 12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Box {
                                Image(
                                    painter = painterResource(style.previewRes),
                                    contentDescription = style.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .size(62.dp)
                                        .clip(iconShape)
                                        .border(0.75.dp, Color.White.copy(alpha = 0.14f), iconShape),
                                )
                                if (active) {
                                    Icon(
                                        imageVector = Icons.Rounded.Check,
                                        contentDescription = null,
                                        tint = Color.White,
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .size(18.dp)
                                            .background(TourAccent, CircleShape)
                                            .padding(2.dp),
                                    )
                                }
                            }
                            Spacer(Modifier.height(8.dp))
                            Text(
                                text = style.title,
                                color = TourText,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

@Composable
private fun WelcomeGesturesStep() {
    val haptics = rememberMooziacHaptics()
    val scope = rememberCoroutineScope()

    // Interactive Sandbox 1: Real draggable Home mini player -> docks into the square Home tile box!
    var homeDocked by remember { mutableStateOf(false) }
    val dockProgress = remember { Animatable(0f) }

    // Interactive Sandbox 2: Real draggable/tappable For You mini player -> Live Lyrics <-> Video!
    var forYouVideo by remember { mutableStateOf(false) }
    val infinite = rememberInfiniteTransition(label = "forYouLive")
    val lyricProgress by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2600, easing = LinearEasing), RepeatMode.Restart),
        label = "lyricProgress",
    )
    val videoPulse by infinite.animateFloat(
        initialValue = 0.88f,
        targetValue = 1.08f,
        animationSpec = infiniteRepeatable(tween(900, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "videoPulse",
    )

    Column(
        modifier = Modifier
            .widthIn(max = 420.dp)
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(56.dp)
                .clip(CircleShape)
                .background(TourAccent.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.TouchApp, null, tint = TourAccent, modifier = Modifier.size(28.dp))
        }
        Spacer(Modifier.height(14.dp))
        Text(
            text = "Mooziac Gestures",
            color = TourText,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 27.sp,
            letterSpacing = (-0.5).sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = "Try both right here — drag the mini player yourself.",
            color = TourMuted,
            fontSize = 14.sp,
            textAlign = TextAlign.Center,
        )

        Spacer(Modifier.height(22.dp))

        // Interactive Card 1: Home Screen (drag DOWN to dock into square box; drag UP or tap to restore)
        val cardShape = RoundedCornerShape(22.dp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(cardShape)
                .background(TourCard)
                .border(0.8.dp, if (homeDocked) TourAccent.copy(alpha = 0.55f) else TourBorder, cardShape)
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "HOME SCREEN",
                    color = TourAccent,
                    fontSize = 10.5.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 1.sp,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = if (homeDocked) "Docked · Drag up or tap" else "Drag bar down ↓",
                    color = if (homeDocked) Color(0xFF34D399) else TourMuted,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Medium,
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(126.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xFF0A0A0F))
                    .border(0.8.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(16.dp))
                    .pointerInput(homeDocked) {
                        var totalDy = 0f
                        detectVerticalDragGestures(
                            onDragStart = { totalDy = 0f },
                            onDragCancel = {
                                scope.launch {
                                    dockProgress.animateTo(
                                        if (homeDocked) 1f else 0f,
                                        spring(dampingRatio = 0.78f, stiffness = 260f),
                                    )
                                }
                            },
                            onDragEnd = {
                                val nextDocked = if (!homeDocked) totalDy > 28f || dockProgress.value > 0.38f
                                else !(totalDy < -28f || dockProgress.value < 0.62f)
                                if (nextDocked != homeDocked) haptics.tab()
                                homeDocked = nextDocked
                                scope.launch {
                                    dockProgress.animateTo(
                                        if (nextDocked) 1f else 0f,
                                        spring(dampingRatio = 0.76f, stiffness = 220f),
                                    )
                                }
                            },
                        ) { change, dy ->
                            change.consume()
                            totalDy += dy
                            val base = if (homeDocked) 1f else 0f
                            val next = (base + totalDy / 140f).coerceIn(0f, 1f)
                            scope.launch { dockProgress.snapTo(next) }
                        }
                    }
                    .clickable {
                        haptics.tab()
                        homeDocked = !homeDocked
                        scope.launch {
                            dockProgress.animateTo(
                                if (homeDocked) 1f else 0f,
                                spring(dampingRatio = 0.76f, stiffness = 220f),
                            )
                        }
                    }
                    .padding(12.dp),
            ) {
                val p = dockProgress.value.coerceIn(0f, 1f)
                // Target Home square tile outline at bottom-left
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .size(60.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.White.copy(alpha = 0.04f))
                        .border(1.dp, TourAccent.copy(alpha = (0.25f + 0.55f * p).coerceIn(0f, 1f)), RoundedCornerShape(14.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (p < 0.3f) {
                        Icon(Icons.Rounded.Home, null, tint = Color.White.copy(alpha = 0.25f), modifier = Modifier.size(20.dp))
                    }
                }
                // Draggable morphing mini player bar -> Home square tile box
                val barWidth = lerp(280.dp, 60.dp, p)
                val barHeight = lerp(40.dp, 60.dp, p)
                val barCorner = lerp(20.dp, 14.dp, p)
                val barY = lerp(0f, 42f, dockProgress.value)
                Box(
                    modifier = Modifier
                        .offset { IntOffset(0, barY.dp.roundToPx()) }
                        .width(barWidth)
                        .height(barHeight)
                        .clip(RoundedCornerShape(barCorner))
                        .background(
                            Brush.linearGradient(
                                listOf(TourAccent.copy(alpha = 0.92f), Color(0xFF8B5CF6).copy(alpha = 0.88f)),
                            ),
                        )
                        .padding(horizontal = lerp(12.dp, 0.dp, p).coerceAtLeast(0.dp)),
                    contentAlignment = if (p > 0.55f) Alignment.Center else Alignment.CenterStart,
                ) {
                    if (p <= 0.55f) {
                        Row(
                            modifier = Modifier.fillMaxWidth().alpha(1f - (p / 0.55f)),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Rounded.GraphicEq, null, tint = Color.White, modifier = Modifier.size(16.dp))
                            Column(Modifier.weight(1f)) {
                                Text("Midnight Pulse", color = Color.White, fontSize = 11.5.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                                Text("Drag me down ↓", color = Color.White.copy(alpha = 0.82f), fontSize = 9.5.sp, maxLines = 1)
                            }
                            Icon(Icons.Rounded.PlayArrow, null, tint = Color.White, modifier = Modifier.size(18.dp))
                        }
                    } else {
                        Icon(
                            Icons.Rounded.Check,
                            null,
                            tint = Color.White,
                            modifier = Modifier.size(22.dp).alpha(((p - 0.55f) / 0.45f).coerceIn(0f, 1f)),
                        )
                    }
                }
            }
        }

        Spacer(Modifier.height(14.dp))

        // Interactive Card 2: For You -> Drag or tap to switch live between Lyrics & Video!
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(cardShape)
                .background(TourCard)
                .border(0.8.dp, TourBorder, cardShape)
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "FOR YOU",
                    color = Color(0xFFA78BFA),
                    fontSize = 10.5.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 1.sp,
                    modifier = Modifier.weight(1f),
                )
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.08f))
                        .padding(2.dp),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    listOf(false to "Lyrics", true to "Video").forEach { (isVid, label) ->
                        val active = forYouVideo == isVid
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (active) Color(0xFF8B5CF6) else Color.Transparent)
                                .clickable {
                                    haptics.tab()
                                    forYouVideo = isVid
                                }
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                        ) {
                            Text(
                                label,
                                color = if (active) Color.White else TourMuted,
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                }
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(126.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(
                        if (!forYouVideo) {
                            Brush.verticalGradient(listOf(Color(0xFFFA4059).copy(alpha = 0.36f), Color(0xFF1A1024)))
                        } else {
                            Brush.verticalGradient(listOf(Color(0xFF4F46E5).copy(alpha = 0.44f), Color(0xFF0A1020)))
                        },
                    )
                    .border(0.8.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(16.dp))
                    .pointerInput(Unit) {
                        var dy = 0f
                        detectVerticalDragGestures(
                            onDragStart = { dy = 0f },
                            onDragEnd = {
                                if (kotlin.math.abs(dy) > 20f) {
                                    haptics.tab()
                                    forYouVideo = !forYouVideo
                                }
                            },
                        ) { change, amount ->
                            change.consume()
                            dy += amount
                        }
                    }
                    .clickable {
                        haptics.tab()
                        forYouVideo = !forYouVideo
                    }
                    .padding(14.dp),
            ) {
                if (!forYouVideo) {
                    Column(
                        modifier = Modifier.align(Alignment.CenterStart),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        val activeLine = (lyricProgress * 3f).toInt().coerceIn(0, 2)
                        val lines = listOf(
                            "Feel the bass in the night",
                            "Every beat feels alive",
                            "Drag me to switch to video",
                        )
                        lines.forEachIndexed { idx, line ->
                            val isActive = idx == activeLine
                            Text(
                                text = line,
                                color = if (isActive) Color.White else Color.White.copy(alpha = 0.38f),
                                fontFamily = AppDisplayFontFamily,
                                fontWeight = if (isActive) FontWeight.Bold else FontWeight.Medium,
                                fontSize = if (isActive) 15.5.sp else 13.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    Icon(
                        Icons.Rounded.Lyrics,
                        null,
                        tint = Color.White.copy(alpha = 0.8f),
                        modifier = Modifier.size(16.dp).align(Alignment.TopEnd),
                    )
                } else {
                    Box(Modifier.fillMaxSize()) {
                        Box(
                            modifier = Modifier
                                .size(50.dp)
                                .align(Alignment.Center)
                                .graphicsLayer {
                                    scaleX = videoPulse
                                    scaleY = videoPulse
                                }
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.18f))
                                .border(1.dp, Color.White.copy(alpha = 0.6f), CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.PlayArrow, null, tint = Color.White, modifier = Modifier.size(28.dp))
                        }
                        Text(
                            text = "LIVE VIDEO DEMO · Tap or drag for lyrics",
                            color = Color.White.copy(alpha = 0.78f),
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.align(Alignment.TopStart),
                        )
                        // Animated scrubber bar
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomStart)
                                .fillMaxWidth()
                                .height(3.dp)
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.25f)),
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(lyricProgress.coerceIn(0.04f, 1f))
                                    .height(3.dp)
                                    .clip(CircleShape)
                                    .background(Color.White),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WelcomeFinishStep(
    dataSaver: Boolean,
    onToggleDataSaver: (Boolean) -> Unit,
    onSignIn: () -> Unit,
    onBuyCoffee: () -> Unit,
    onStarGithub: () -> Unit,
) {
    Column(
        modifier = Modifier
            .widthIn(max = 420.dp)
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(68.dp)
                .clip(CircleShape)
                .background(TourAccent.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.AutoAwesome, null, tint = TourAccent, modifier = Modifier.size(32.dp))
        }

        Spacer(Modifier.height(18.dp))
        Text(
            text = "You're all set",
            color = TourText,
            fontFamily = AppDisplayFontFamily,
            fontWeight = FontWeight.Bold,
            fontSize = 28.sp,
            letterSpacing = (-0.5).sp,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = "Sign in to sync playlists, or jump right in.",
            color = TourMuted,
            fontSize = 14.5.sp,
            textAlign = TextAlign.Center,
        )

        Spacer(Modifier.height(22.dp))

        Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
            WelcomePerkRow(Icons.Rounded.GraphicEq, "Fast, ad-free audio", "Smart progressive artwork & smooth swipe.")
            WelcomePerkRow(Icons.Rounded.Lyrics, "Live synced lyrics", "Word-by-word glow across your tracks.")
            WelcomePerkRow(Icons.Rounded.Palette, "Fluid themes & glass", "Built to stay silky even on low battery.")
        }

        Spacer(Modifier.height(20.dp))

        val cardShape = RoundedCornerShape(16.dp)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(cardShape)
                .background(TourCard)
                .border(0.7.dp, TourBorder, cardShape)
                .clickable { onToggleDataSaver(!dataSaver) }
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(Icons.Rounded.DataSaverOn, null, tint = TourAccent, modifier = Modifier.size(22.dp))
            Column(Modifier.weight(1f)) {
                Text("Data Saver", color = TourText, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Text("Uses less mobile data on slow networks", color = TourMuted, fontSize = 12.sp)
            }
            Switch(
                checked = dataSaver,
                onCheckedChange = onToggleDataSaver,
                colors = SwitchDefaults.colors(
                    checkedThumbColor = Color.White,
                    checkedTrackColor = TourAccent,
                    uncheckedThumbColor = Color.White.copy(alpha = 0.8f),
                    uncheckedTrackColor = Color.White.copy(alpha = 0.14f),
                ),
            )
        }

        Spacer(Modifier.height(12.dp))

        OutlinedButton(
            onClick = onSignIn,
            shape = RoundedCornerShape(16.dp),
            modifier = Modifier.fillMaxWidth().height(48.dp),
        ) {
            Icon(Icons.Rounded.AccountCircle, null, tint = TourText, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text("Sign in with YouTube Music", color = TourText, fontWeight = FontWeight.Medium, fontSize = 14.sp)
        }

        Spacer(Modifier.height(16.dp))

        // Clean, smooth Support Mooziac row
        Text(
            text = "LOVE MOOZIAC? SUPPORT THE PROJECT",
            color = TourDim,
            fontSize = 10.5.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 0.9.sp,
        )
        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(44.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(TourGold.copy(alpha = 0.14f))
                    .border(0.8.dp, TourGold.copy(alpha = 0.40f), RoundedCornerShape(14.dp))
                    .clickable(onClick = onBuyCoffee),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Icon(Icons.Rounded.Coffee, null, tint = TourGold, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(6.dp))
                Text("Buy Coffee", color = TourGold, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(44.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(TourCard)
                    .border(0.8.dp, TourBorder, RoundedCornerShape(14.dp))
                    .clickable(onClick = onStarGithub),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Icon(Icons.Rounded.Star, null, tint = Color.White, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(6.dp))
                Text("Star on GitHub", color = TourText, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun WelcomePerkRow(
    icon: ImageVector,
    title: String,
    subtitle: String,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(TourAccent.copy(alpha = 0.15f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = TourAccent, modifier = Modifier.size(22.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(title, color = TourText, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp)
            Text(subtitle, color = TourMuted, fontSize = 12.5.sp)
        }
    }
}
