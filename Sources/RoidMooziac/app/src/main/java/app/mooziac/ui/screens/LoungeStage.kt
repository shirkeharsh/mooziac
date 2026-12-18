package app.mooziac.ui.screens

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.jam.JamParticipant
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.core.playback.LoungeLevel
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.*

internal fun listenerPoint(index: Int, count: Int): Offset {
    if (index !in 0 until count) return Offset(0.5f, 0.72f)
    val angle = 2.0 * PI * index / count + if (count == 2) PI else -PI / 2
    return Offset(0.5f + 0.365f * cos(angle).toFloat(), 0.5f + 0.385f * sin(angle).toFloat())
}

@Composable
internal fun ListenerAvatar(person: JamParticipant, modifier: Modifier = Modifier) {
    val tokens = LocalMooziacTokens.current
    val color = Color.hsl((person.clientId.hashCode() and 0xffff) % 360f, 0.52f, 0.35f)
    val initials = remember(person.displayName) {
        person.displayName.trim().split(' ').filter { it.isNotEmpty() }.take(2)
            .joinToString("") { String(Character.toChars(it.codePointAt(0))) }.uppercase().ifBlank { "?" }
    }
    Box(modifier.size(38.dp).clip(CircleShape)
        .background(Brush.linearGradient(listOf(lerp(color, Color.White, 0.18f), color)))
        .border(if (person.isHost) 2.dp else 1.dp,
            if (person.isHost) tokens.accent else Color.White.copy(0.34f), CircleShape),
        contentAlignment = Alignment.Center) {
        Text(initials, fontSize = 13.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
    }
}

internal fun runLoungeClock(active: Boolean, playing: Boolean, connected: Boolean, lowPower: Boolean) =
    active && (playing || (!connected && !lowPower))

@Composable
internal fun LoungeStage(
    graph: AppGraph, room: JamRoomSnapshot, active: Boolean, bursts: List<LoungeBurst>, modifier: Modifier,
) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val playback by graph.player.displayState.collectAsState()
    val connected = showLounge(room)
    val track = if (connected) room.currentTrack else playback.currentTrack
    val playing = playback.isPlaying && track != null && track.id == playback.currentTrack?.id
    val members = remember(room.participants) { room.participants.sortedByDescending { it.isHost }.take(8) }
    val accent = if (track == null) tokens.accent else lerp(tokens.accent, playback.meshColors.first(), 0.35f)
    var covers by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    LaunchedEffect(active, connected, track?.id) {
        if (active && !connected) covers = withContext(Dispatchers.IO) {
            graph.db.fetchRecentTracks(12).filter { it.id != track?.id && it.artworkUrl.isNotBlank() }
                .distinctBy { it.id }.take(5)
        }
    }
    val meter = remember { LoungeLevel() }
    val listen = active && playing
    DisposableEffect(listen) {
        if (listen) LoungeLevel.listener = meter
        onDispose { if (LoungeLevel.listener === meter) LoungeLevel.listener = null }
    }
    // One clock for the entire field. Read it only during drawing and layer placement.
    val phase = remember { mutableFloatStateOf(0f) }
    val energy = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(active, playing, connected, lowPower) {
        energy.floatValue = 0f
        if (!runLoungeClock(active, playing, connected, lowPower)) return@LaunchedEffect
        var previous = withFrameNanos { it }
        while (true) {
            val now = withFrameNanos { it }
            val elapsed = (now - previous) / 1_000_000_000f
            if (elapsed < if (lowPower) 0.063f else 0.031f) continue
            previous = now
            phase.floatValue += elapsed.coerceAtMost(0.1f)
            val next = if (playing) meter.read() else 0f
            energy.floatValue += (next - energy.floatValue) * if (next > energy.floatValue) 0.62f else 0.18f
        }
    }

    var touch by remember(active) { mutableStateOf<Offset?>(null) }
    val influence = animateFloatAsState(if (active && touch != null) 1f else 0f, tween(240), label = "Attraction")
    var lastTouch by remember { mutableStateOf(Offset.Zero) }
    val latest = bursts.lastOrNull()
    val origin = listenerPoint(members.indexOfFirst { it.clientId == latest?.event?.fromClientId }, members.size)
    BoxWithConstraints(modifier.clip(RoundedCornerShape(30.dp)).pointerInput(active) {
        if (!active) return@pointerInput
        // Observe only. Scrolling Lounge and swiping between tabs must still work.
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            lastTouch = down.position
            touch = down.position
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed) break
                    lastTouch = change.position
                }
            } finally {
                touch = null
            }
        }
    }, contentAlignment = Alignment.Center) {
        val side = minOf(maxWidth, maxHeight)
        val coverSize = side * 0.44f
        val width = constraints.maxWidth.toFloat()
        val height = constraints.maxHeight.toFloat()
        val spacing = if (lowPower) 23.dp else 15.dp
        val fieldColor = lerp(tokens.textPrimary, accent, 0.57f)
        val glow = remember(accent) { Brush.radialGradient(listOf(accent.copy(0.32f), Color.Transparent)) }
        Canvas(Modifier.fillMaxSize().background(glow)) {
            val step = spacing.toPx()
            val cols = (size.width / step).toInt()
            val rows = (size.height / step).toInt()
            val time = phase.floatValue
            val level = energy.floatValue
            val t = influence.value
            val drift = Offset(cos(time * 0.72f), sin(time * 0.91f)) * (size.minDimension * 0.15f)
            val focus = (center + drift) * (1f - t) + lastTouch * t
            val pulse = latest?.progress?.value ?: 1f
            val source = Offset(origin.x * size.width, origin.y * size.height)
            val radius = size.minDimension * (0.64f + level * 0.16f)
            val stroke = if (lowPower) 2.dp.toPx() else 1.65.dp.toPx()
            for (row in 0 until rows) for (col in 0 until cols) {
                val p = center + Offset((col - (cols - 1) / 2f) * step, (row - (rows - 1) / 2f) * step)
                val delta = focus - p
                val distance = delta.getDistance().coerceAtLeast(1f)
                val pull = (1f - distance / radius).coerceIn(0f, 1f)
                val wave = if (pulse < 0.72f) {
                    val edge = abs((p - source).getDistance() - pulse * size.maxDimension * 1.6f)
                    (1f - edge / (step * 3.5f)).coerceIn(0f, 1f) * (1f - pulse)
                } else 0f
                val unit = delta / distance
                val bend = wave * 1.8f + level * 0.26f
                val direction = unit + Offset(-unit.y, unit.x) * bend
                val half = direction * (step * (0.17f + pull * 0.16f + level * 0.08f))
                drawLine(fieldColor, p - half, p + half, stroke, StrokeCap.Round,
                    alpha = (0.14f + pull * 0.62f + wave * 0.5f + level * 0.12f).coerceAtMost(1f))
            }
        }
        if (!connected) covers.forEachIndexed { i, art ->
            val point = listenerPoint(i, covers.size)
            AsyncImage(ArtworkUrl.highRes(art.artworkUrl, art.id, 180), null, contentScale = ContentScale.Crop,
                modifier = Modifier.size(side * 0.155f).graphicsLayer {
                    val angle = phase.floatValue * 0.50f + i * 1.9f
                    translationX = width * (point.x - 0.5f) + 5.dp.toPx() * cos(angle)
                    translationY = height * (point.y - 0.5f) + 5.dp.toPx() * sin(angle)
                    rotationZ = 8f * cos(angle)
                }.clip(RoundedCornerShape(11.dp)))
        }
        val shape = RoundedCornerShape(coverSize * 0.23f)
        Box(Modifier.size(coverSize).graphicsLayer {
            val nudge = if (latest?.event?.kind == "nudge") {
                sin(PI.toFloat() * (latest.progress.value * 7f).coerceAtMost(1f)) * 0.08f
            } else 0f
            val breath = if (playing && !lowPower) 0.014f * sin(phase.floatValue * 2f) else 0f
            scaleX = 1f + nudge + breath + energy.floatValue * 0.035f
            scaleY = scaleX
            shadowElevation = if (lowPower) 0f else 14.dp.toPx()
            this.shape = shape
            clip = true
        }.background(Brush.linearGradient(listOf(accent, tokens.cardBg)))
            .border(1.dp, tokens.glassBorder, shape), contentAlignment = Alignment.Center) {
            Crossfade(track, animationSpec = tween(if (active && !lowPower) 260 else 0), label = "Lounge sleeve") { song ->
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Headphones, null, Modifier.size(44.dp), tint = tokens.textPrimary)
                    if (song != null) AsyncImage(ArtworkUrl.highRes(song.artworkUrl, song.id, 480), null,
                        Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
            }
        }
        AnimatedContent(if (connected) members else emptyList(), transitionSpec = {
            if (!active || lowPower) EnterTransition.None togetherWith ExitTransition.None
            else (fadeIn(tween(280)) + scaleIn(initialScale = 0.92f)) togetherWith
                (fadeOut(tween(180)) + scaleOut(targetScale = 1.06f))
        }, label = "Listeners") { people ->
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                people.forEachIndexed { index, person ->
                    val point = listenerPoint(index, people.size)
                    ListenerAvatar(person, Modifier.graphicsLayer {
                        translationX = width * (point.x - 0.5f)
                        translationY = height * (point.y - 0.5f)
                    })
                }
            }
        }
        ReactionOverlay(bursts, Modifier.matchParentSize()) { event ->
            listenerPoint(members.indexOfFirst { it.clientId == event.fromClientId }, members.size)
        }
    }
}
