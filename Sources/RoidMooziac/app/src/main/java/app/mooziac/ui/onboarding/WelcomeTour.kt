package app.mooziac.ui.onboarding

import android.content.Context
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.mooziac.AppGraph
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.ThemeSettings
import app.mooziac.ui.screens.AppThemePreviewSwatch
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Set to true (from Settings) to show the tour again. */
internal var replayWelcomeTour by mutableStateOf(false)

private val pages = listOf(
    "Welcome to Mooziac" to "A quick look around. It takes less than a minute.",
    "Make Home yours" to "In Settings, open Mooziac Spaces. Tap a tile to edit it, and add sources to swipe between them.",
    "Pick a theme" to "Tap one to try it now. You can change it later in Settings.",
    "Sing along" to "Open a song, then open Lyrics to follow it line by line.",
    "Use gestures" to "Less tapping, faster control.",
)

private val gestures = listOf(
    Icons.Rounded.SwipeLeft to "Swipe the player left for the next song",
    Icons.Rounded.SwipeRight to "Swipe right to go back",
    Icons.Rounded.SwipeDown to "Swipe down to close the full player",
    Icons.Rounded.TouchApp to "Hold the mini player for more options",
    Icons.Rounded.Forward10 to "Double-tap a side of a video to jump 10 seconds",
)

@Composable
internal fun WelcomeTourHost(graph: AppGraph) {
    val context = LocalContext.current
    val store = remember { context.getSharedPreferences("welcome_tour", Context.MODE_PRIVATE) }
    var seen by remember { mutableStateOf(store.getBoolean("seen", false)) }
    if (seen && !replayWelcomeTour) return

    val finish = {
        store.edit().putBoolean("seen", true).apply()
        seen = true
        replayWelcomeTour = false
    }
    val tokens = LocalMooziacTokens.current
    val pager = rememberPagerState { pages.size }
    val scope = rememberCoroutineScope()
    val goTo: (Int) -> Unit = { page -> scope.launch { pager.animateScrollToPage(page) } }

    Dialog(
        onDismissRequest = { if (pager.currentPage > 0) goTo(pager.currentPage - 1) else finish() },
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false),
    ) {
        Column(Modifier.fillMaxSize().background(tokens.canvasBg).padding(24.dp)) {
            TextButton(onClick = finish, modifier = Modifier.align(Alignment.End)) {
                Text("Skip", color = tokens.textSecondary)
            }
            HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth()) { page ->
                Column(
                    Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(pages[page].first, color = tokens.textPrimary, fontFamily = AppDisplayFontFamily,
                        fontSize = 30.sp, lineHeight = 36.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    Spacer(Modifier.height(12.dp))
                    Text(pages[page].second, color = tokens.textSecondary, fontSize = 15.sp,
                        lineHeight = 22.sp, textAlign = TextAlign.Center)
                    Spacer(Modifier.height(36.dp))
                    when (page) {
                        0 -> Hero(Icons.Rounded.MusicNote)
                        1 -> Hero(Icons.Rounded.Dashboard)
                        2 -> ThemeChoices(graph)
                        3 -> LyricsPreview(active = pager.currentPage == 3)
                        else -> GestureList()
                    }
                }
            }
            Row(Modifier.align(Alignment.CenterHorizontally).padding(vertical = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                repeat(pages.size) {
                    Box(Modifier.size(if (it == pager.currentPage) 20.dp else 8.dp, 8.dp).clip(CircleShape)
                        .background(if (it == pager.currentPage) tokens.accent else tokens.textSecondary.copy(alpha = 0.35f)))
                }
            }
            val last = pager.currentPage == pages.lastIndex
            Button(
                onClick = { if (last) finish() else goTo(pager.currentPage + 1) },
                colors = ButtonDefaults.buttonColors(containerColor = tokens.accent),
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) { Text(if (last) "Start listening" else "Next", fontWeight = FontWeight.Bold) }
        }
    }
}

@Composable
private fun Hero(icon: ImageVector) {
    val tokens = LocalMooziacTokens.current
    Box(Modifier.size(160.dp).clip(CircleShape).background(tokens.accent.copy(alpha = 0.16f)),
        contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(72.dp))
    }
}

@Composable
private fun ThemeChoices(graph: AppGraph) {
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    val theme by graph.prefs.themeFlow.collectAsState(initial = ThemeSettings())
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        MooziacThemeMode.entries.forEach { mode ->
            val selected = theme.themeMode == mode
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                    .background(if (selected) tokens.accent.copy(alpha = 0.18f) else tokens.textSecondary.copy(alpha = 0.08f))
                    .clickable { scope.launch { graph.prefs.setThemeMode(mode) } }.padding(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AppThemePreviewSwatch(mode, emptyList(), Modifier.size(44.dp))
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(mode.title, color = tokens.textPrimary, fontWeight = FontWeight.Bold)
                    Text(mode.description, color = tokens.textSecondary, fontSize = 12.sp)
                }
                if (selected) Icon(Icons.Rounded.Check, "Selected", tint = tokens.accent)
            }
        }
    }
}

@Composable
private fun LyricsPreview(active: Boolean) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    var line by remember { mutableIntStateOf(0) }
    val lines = listOf("The song plays", "each line lights up", "right on time", "so you can sing")
    LaunchedEffect(active, lowPower) {
        while (active && !lowPower) {
            delay(1200)
            line = (line + 1) % lines.size
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        lines.forEachIndexed { i, text ->
            Text(text, fontSize = 22.sp, fontWeight = FontWeight.Bold,
                color = if (i == line) tokens.textPrimary else tokens.textSecondary.copy(alpha = 0.4f))
        }
    }
}

@Composable
private fun GestureList() {
    val tokens = LocalMooziacTokens.current
    val move = if (LocalLowPower.current) 0f else rememberInfiniteTransition(label = "Gesture hint").animateFloat(
        -1f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "Gesture hint",
    ).value
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        gestures.forEachIndexed { i, (icon, text) ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(30.dp).graphicsLayer {
                    if (i < 2) translationX = move * 5.dp.toPx()
                    if (i == 2) translationY = move * 5.dp.toPx()
                })
                Spacer(Modifier.width(16.dp))
                Text(text, color = tokens.textPrimary, fontSize = 15.sp, modifier = Modifier.weight(1f))
            }
        }
    }
}
