package app.mooziac.ui.onboarding

import android.content.Context
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.ThemeSettings
import app.mooziac.ui.screens.AppThemePreviewSwatch
import app.mooziac.ui.screens.SettingsPage
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** Set by HomeScreen so the live spotlight points right at the real Account/Settings icon. */
internal var tourAccountAnchor by mutableStateOf<Rect?>(null)

@Composable
internal fun WelcomeTourHost(
    graph: AppGraph,
    openSettings: (SettingsPage) -> Unit = {},
) {
    val context = LocalContext.current
    val store = remember { context.getSharedPreferences("welcome_tour", Context.MODE_PRIVATE) }
    var seen by remember { mutableStateOf(store.getBoolean("seen", false)) }
    if (seen) return

    var step by remember { mutableIntStateOf(0) }
    val finish = {
        store.edit().putBoolean("seen", true).apply()
        seen = true
    }

    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val scope = rememberCoroutineScope()
    val theme by graph.prefs.themeFlow.collectAsState(initial = ThemeSettings())
    val anchor = tourAccountAnchor

    val pulse = if (lowPower) 1f else rememberInfiniteTransition(label = "TourPulse").animateFloat(
        0.92f, 1.12f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "TourPulse",
    ).value
    val swipeHint = if (lowPower) 0f else rememberInfiniteTransition(label = "GestureSweep").animateFloat(
        -1f, 1f, infiniteRepeatable(tween(1100), RepeatMode.Reverse), label = "GestureSweep",
    ).value

    val showSpotlight = step < 2 && anchor != null
    val density = LocalDensity.current

    Box(
        Modifier.fillMaxSize()
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) { /* absorb background taps except explicit controls */ },
    ) {
        // Live translucent spotlight cutout over the actual app screen
        Canvas(
            Modifier.fillMaxSize().graphicsLayer {
                compositingStrategy = CompositingStrategy.Offscreen
            },
        ) {
            drawRect(Color.Black.copy(alpha = 0.64f))
            if (showSpotlight && anchor != null) {
                val radius = (maxOf(anchor.width, anchor.height) * 0.72f)
                drawCircle(
                    color = Color.Transparent,
                    radius = radius,
                    center = anchor.center,
                    blendMode = BlendMode.Clear,
                )
                drawCircle(
                    color = tokens.accent.copy(alpha = 0.9f),
                    radius = radius * pulse,
                    center = anchor.center,
                    style = Stroke(width = 3.dp.toPx()),
                )
            }
        }

        // Let the user actually tap the spotlighted Account / Settings icon on screen!
        if (showSpotlight && anchor != null) {
            val hitPad = with(density) { 10.dp.toPx() }
            Box(
                Modifier
                    .offset {
                        IntOffset(
                            (anchor.left - hitPad).roundToInt(),
                            (anchor.top - hitPad).roundToInt(),
                        )
                    }
                    .size(with(density) { ((anchor.width + hitPad * 2)).toDp() },
                        with(density) { ((anchor.height + hitPad * 2)).toDp() })
                    .clip(CircleShape)
                    .clickable {
                        val target = if (step == 0) SettingsPage.ACCOUNT else SettingsPage.APPEARANCE
                        finish()
                        openSettings(target)
                    },
            )
        }

        // Floating native assistant card
        val cardAlignment = if (step < 2) Alignment.TopCenter else Alignment.BottomCenter
        val topOffset = if (step < 2 && anchor != null) {
            with(density) { (anchor.bottom + 18.dp.toPx()).toDp() }
        } else 96.dp

        Column(
            modifier = Modifier
                .align(cardAlignment)
                .padding(
                    start = 18.dp,
                    end = 18.dp,
                    top = if (step < 2) topOffset else 0.dp,
                    bottom = if (step >= 2) 118.dp else 0.dp,
                )
                .widthIn(max = 380.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(24.dp))
                .background(tokens.dialogSurface)
                .border(1.dp, tokens.accent.copy(alpha = 0.35f), RoundedCornerShape(24.dp))
                .padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(
                    Modifier.size(34.dp).clip(CircleShape).background(tokens.accent.copy(alpha = 0.18f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        when (step) {
                            0 -> Icons.Rounded.AccountCircle
                            1 -> Icons.Rounded.Palette
                            else -> Icons.Rounded.TouchApp
                        },
                        contentDescription = null,
                        tint = tokens.accent,
                        modifier = Modifier.size(20.dp),
                    )
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        when (step) {
                            0 -> "Account & Sign In"
                            1 -> "Themes & Settings"
                            else -> "Quick Gestures"
                        },
                        color = tokens.textPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp,
                    )
                    Text(
                        "${step + 1} of 3",
                        color = tokens.textSecondary,
                        fontSize = 11.5.sp,
                    )
                }
                TextButton(onClick = finish) {
                    Text("Skip", color = tokens.textSecondary, fontSize = 13.sp)
                }
            }

            Text(
                when (step) {
                    0 -> "Tap the highlighted icon above to open Account and sign in with YouTube Music, or jump straight in below."
                    1 -> "Tap the same icon anytime for Settings & Themes — or try a theme right now:"
                    else -> "Swipe left or right on the player to skip songs, swipe down to close the full player, and hold the mini player for options."
                },
                color = tokens.textSecondary,
                fontSize = 13.5.sp,
                lineHeight = 19.sp,
            )

            if (step == 0) {
                OutlinedButton(
                    onClick = {
                        finish()
                        openSettings(SettingsPage.ACCOUNT)
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Icon(Icons.Rounded.Person, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Open Account now", color = tokens.accent, fontWeight = FontWeight.SemiBold)
                }
            }

            if (step == 1) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    MooziacThemeMode.entries.forEach { mode ->
                        val selected = theme.themeMode == mode
                        Column(
                            Modifier.weight(1f)
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (selected) tokens.accent.copy(alpha = 0.2f) else tokens.fieldFill)
                                .clickable { scope.launch { graph.prefs.setThemeMode(mode) } }
                                .padding(vertical = 8.dp, horizontal = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            AppThemePreviewSwatch(mode, emptyList(), Modifier.size(30.dp))
                            Text(
                                mode.title.substringBefore(" "),
                                color = if (selected) tokens.accent else tokens.textPrimary,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                            )
                        }
                    }
                }
                OutlinedButton(
                    onClick = {
                        finish()
                        openSettings(SettingsPage.APPEARANCE)
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                ) {
                    Icon(Icons.Rounded.Brush, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Open Themes & Settings", color = tokens.accent, fontWeight = FontWeight.SemiBold)
                }
            }

            if (step == 2) {
                Row(
                    Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(tokens.fieldFill)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Icon(
                        Icons.Rounded.SwipeLeft,
                        contentDescription = null,
                        tint = tokens.accent,
                        modifier = Modifier.size(28.dp).graphicsLayer {
                            translationX = swipeHint * 10.dp.toPx()
                        },
                    )
                    Text(
                        "Swipe player left/right • Swipe down to close",
                        color = tokens.textPrimary,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                    )
                }
            }

            Button(
                onClick = { if (step < 2) step++ else finish() },
                colors = ButtonDefaults.buttonColors(containerColor = tokens.accent),
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier.fillMaxWidth().height(46.dp),
            ) {
                Text(if (step < 2) "Next" else "Got it", fontWeight = FontWeight.Bold)
            }
        }
    }
}
