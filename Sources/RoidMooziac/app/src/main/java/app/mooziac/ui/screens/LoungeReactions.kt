package app.mooziac.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import app.mooziac.AppGraph
import app.mooziac.core.jam.JamEvent.ReactionReceived
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.sin
import kotlin.random.Random

internal class LoungeBurst(val event: ReactionReceived, val sender: String) {
    val progress = Animatable(0f)
    var animation: Job? = null
}

@Composable
internal fun loungeVisible(active: Boolean): Boolean {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    return active && lifecycle == Lifecycle.State.RESUMED && LocalWindowInfo.current.isWindowFocused
}

@Composable
internal fun rememberLoungeBursts(graph: AppGraph, code: String, enabled: Boolean): List<LoungeBurst> {
    val client = graph.jamClient
    val haptic = LocalHapticFeedback.current
    val lowPower = LocalLowPower.current
    val bursts = remember(code, enabled, lowPower) { mutableStateListOf<LoungeBurst>() }
    LaunchedEffect(bursts, code, enabled, lowPower) {
        if (!enabled || code.isBlank()) return@LaunchedEffect
        var lastBuzz = 0L
        client.events.filterIsInstance<ReactionReceived>().collect { event ->
            if (client.snapshot.value.code != code) return@collect
            val own = event.fromClientId == client.localClientId
            val now = android.os.SystemClock.uptimeMillis()
            if (!lowPower && now - lastBuzz > 650L) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                lastBuzz = now
            }
            val burst = LoungeBurst(event, if (own) "You" else event.fromName)
            val limit = if (lowPower) 1 else 3
            if (bursts.size >= limit) bursts.removeAt(0).animation?.cancel()
            bursts.add(burst)
            burst.animation = launch {
                try {
                    burst.progress.animateTo(1f, tween(if (lowPower) 1450 else 2450, easing = LinearEasing))
                } finally {
                    bursts.remove(burst)
                }
            }
        }
    }
    return bursts
}

internal fun reactionSymbol(event: ReactionReceived, index: Int): String = when (event.kind) {
    "like" -> if (index % 2 == 0) "❤️" else "✨"
    "nudge" -> if (index % 2 == 0) "👋" else "✨"
    else -> event.emoji
}

/** Coordinates are fractions of the drawing area, measured from the upper-left. */
@Composable
internal fun ReactionOverlay(
    bursts: List<LoungeBurst>, modifier: Modifier,
    origin: (ReactionReceived) -> Offset = { Offset(0.5f, 0.87f) },
) {
    if (bursts.isEmpty()) return
    val lowPower = LocalLowPower.current
    BoxWithConstraints(modifier) {
        val width = constraints.maxWidth.toFloat()
        val height = constraints.maxHeight.toFloat()
        bursts.forEach { burst ->
            key(burst) {
                val event = burst.event
                val start = origin(event)
                val count = if (lowPower) 3 else if (event.kind == "emoji") 8 else 9
                repeat(count) { i ->
                    val drift = remember { Random.nextFloat() * 2f - 1f }
                    val spread = remember { Random.nextFloat() * 2f - 1f }
                    val length = remember { 0.60f + Random.nextFloat() * 0.17f }
                    Text(reactionSymbol(event, i), fontSize = (18 + (i * 5 % 9)).sp,
                        modifier = Modifier.align(Alignment.TopStart).clearAndSetSemantics { }.graphicsLayer {
                            val t = ((burst.progress.value - i * 0.028f) / length).coerceIn(0f, 1f)
                            val rise = 1f - (1f - t) * (1f - t)
                            val x = start.x + spread * (0.035f + 0.21f * rise) +
                                drift * 0.065f * sin(t * 2f * PI.toFloat())
                            translationX = width * x.coerceIn(0.06f, 0.94f) - size.width / 2
                            translationY = height * (start.y - rise * (0.48f + drift * 0.08f)) - size.height / 2
                            alpha = minOf(t * 7f, (1f - t) * 3.5f, 1f)
                            scaleX = 0.56f + 0.68f * (t * 5).coerceAtMost(1f) - 0.36f * t
                            scaleY = scaleX
                            rotationZ = drift * 15f * rise
                        })
                }
                if (burst === bursts.last()) {
                    val message = when (event.kind) {
                        "nudge" -> "👋  ${burst.sender} nudged the room"
                        "like" -> "❤️  ${burst.sender} liked the song"
                        else -> "${event.emoji}  ${burst.sender}"
                    }
                    Text(message, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.align(Alignment.BottomCenter).padding(horizontal = 12.dp, vertical = 6.dp)
                            .graphicsLayer {
                                val t = burst.progress.value
                                alpha = minOf(1f, t * 10f, (1f - t) * 5f)
                                translationY = (1f - alpha) * 6.dp.toPx()
                            }.background(Color.Black.copy(0.77f), CircleShape).padding(horizontal = 14.dp, vertical = 7.dp))
                }
            }
        }
    }
}

@Composable
internal fun PlayerReactions(graph: AppGraph, modifier: Modifier) {
    val room by graph.jamClient.snapshot.collectAsState()
    if (!showLounge(room) || !loungeVisible(true)) return
    val bursts = rememberLoungeBursts(graph, room.code, true)
    ReactionOverlay(bursts, modifier)
}

private val quickReactions = listOf("❤️", "🔥", "😂", "🎧", "👋")
private val moreReactions = listOf(
    listOf("✨", "🥹", "😍", "🤯", "👏", "🫶"),
    listOf("💃", "🕺", "💯", "😭", "🎶", "🚀"),
)

@Composable
internal fun ReactionControls(graph: AppGraph) {
    val tokens = LocalMooziacTokens.current
    var expanded by remember { mutableStateOf(false) }
    @Composable fun RowScope.reaction(emoji: String) {
        val name = when (emoji) {
            "👋" -> "Nudge the room"
            "❤️" -> "Send a heart"
            else -> "React with $emoji"
        }
        Box(Modifier.weight(1f).height(44.dp).clip(CircleShape).background(tokens.glassStrongFill)
            .clickable(onClickLabel = name) { graph.jamClient.sendReaction(emoji) },
            contentAlignment = Alignment.Center) { Text(emoji, fontSize = 21.sp) }
    }
    Column(Modifier.fillMaxWidth()) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            quickReactions.forEach { reaction(it) }
            Box(Modifier.weight(1f).height(44.dp).clip(CircleShape).background(tokens.accent.copy(0.16f))
                .clickable { expanded = !expanded }, contentAlignment = Alignment.Center) {
                Icon(if (expanded) Icons.Rounded.Close else Icons.Rounded.Add,
                    if (expanded) "Close reactions" else "More reactions", tint = tokens.textPrimary)
            }
        }
        AnimatedVisibility(expanded) {
            Column {
                moreReactions.forEach { row ->
                    Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        row.forEach { reaction(it) }
                    }
                }
            }
        }
    }
}
