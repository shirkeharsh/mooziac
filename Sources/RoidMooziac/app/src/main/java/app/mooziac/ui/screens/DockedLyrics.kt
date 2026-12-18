package app.mooziac.ui.screens

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import app.mooziac.core.data.LyricsStyle
import app.mooziac.ui.theme.LocalLyricsStyle
import app.mooziac.ui.player.lyricTypography
import app.mooziac.core.lyrics.LyricWordSpan
import app.mooziac.core.lyrics.SyncedLyricLine
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.math.abs

internal fun lyricIndex(lines: List<SyncedLyricLine>, timeMs: Long): Int {
    var low = 0
    var high = lines.size
    while (low < high) {
        val mid = (low + high) ushr 1
        if (lines[mid].startMs <= timeMs) low = mid + 1 else high = mid
    }
    return low - 1
}

// Keep the provider's punctuation, spacing and script. If the timed text is a different
// version of the line, use line sync instead of highlighting unrelated characters.
internal fun lyricWordOffsets(line: SyncedLyricLine): List<Int> {
    val offsets = ArrayList<Int>(line.words.size)
    var cursor = 0
    for (word in line.words) {
        val text = word.text.trim()
        if (text.isEmpty() || word.endMs <= word.startMs) return emptyList()
        val offset = line.text.indexOf(text, cursor, ignoreCase = true)
        if (offset < 0) return emptyList()
        offsets += offset
        cursor = offset + text.length
    }
    return offsets
}

internal fun LyricWordSpan.sungFraction(positionMs: Long): Float =
    ((positionMs - startMs).toFloat() / (endMs - startMs).coerceAtLeast(1L)).coerceIn(0f, 1f)

// Zero requests a frame during a sung word. After the last cue a seek or track
// change will restart the clock, so there is no reason to keep polling.
internal fun lyricUpdateDelay(
    lines: List<SyncedLyricLine>, index: Int, positionMs: Long, speed: Float, lowPower: Boolean,
): Long? {
    val word = lines.getOrNull(index)?.words?.firstOrNull { it.endMs > positionMs }
    if (word != null && word.startMs <= positionMs) return if (lowPower) 100L else 0L
    val next = minOf(word?.startMs ?: Long.MAX_VALUE, lines.getOrNull(index + 1)?.startMs ?: Long.MAX_VALUE)
    if (next == Long.MAX_VALUE) return null
    return ((next - positionMs) / speed).toLong().coerceIn(16L, 500L)
}

@Composable
internal fun DockedLyrics(
    player: MooziacPlayerCoordinator, state: PlayerUiState, cover: Painter?, active: Boolean,
) {
    val track = state.currentTrack ?: return
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val lines = remember(state.lyrics) {
        state.lyrics?.lines.orEmpty().filterNot { it.isBackground || it.text.isBlank() }.sortedBy { it.startMs }
    }
    val controller = player.controller
    fun readPosition() = controller?.takeIf { it.currentMediaItem?.mediaId == track.id }
        ?.currentPosition?.coerceAtLeast(0L) ?: player.state.value.positionMs

    val clock = remember(track.id, active) { mutableLongStateOf(readPosition()) }
    val index by remember(lines, clock) { derivedStateOf { lyricIndex(lines, clock.longValue) } }
    val playing = state.isPlaying && !state.isLoading
    var jump by remember { mutableIntStateOf(0) }
    // A paused seek can happen without another playback tick. Re-anchor the whole
    // lyric window on discontinuities, including a seek to the adjacent line.
    DisposableEffect(active, controller, track.id) {
        val listener = object : Player.Listener {
            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int,
            ) {
                if (newPosition.mediaItem?.mediaId == track.id) {
                    clock.longValue = newPosition.positionMs.coerceAtLeast(0L)
                    jump++
                }
            }
        }
        if (active) controller?.addListener(listener)
        onDispose { if (active) controller?.removeListener(listener) }
    }
    LaunchedEffect(active, controller, playing, lowPower, lines, track.id, jump, state.speed) {
        if (!active || lines.isEmpty()) return@LaunchedEffect
        clock.longValue = readPosition()
        if (!playing) return@LaunchedEffect
        // Media3 already extrapolates position at the current playback speed. Only
        // timed words need frame updates. Line-only lyrics can sleep between cues.
        while (isActive) {
            val wait = lyricUpdateDelay(lines, index, clock.longValue, state.speed, lowPower) ?: break
            if (wait == 0L) {
                withFrameMillis { clock.longValue = readPosition() }
            } else {
                delay(wait)
                clock.longValue = readPosition()
            }
        }
    }

    val ink = if (tokens.isLightSurface) Color.Black else Color.White
    val tone = if (tokens.isLightSurface) Color.White else Color.Black
    val tint = when {
        tokens.isLightSurface -> 0.76f
        tokens.pureOledBlack -> 0.78f
        else -> 0.56f
    }
    Box(Modifier.fillMaxSize().background(tokens.canvasBg), contentAlignment = Alignment.CenterStart) {
        if (cover != null) {
            Image(cover, null, Modifier.fillMaxSize().then(if (lowPower) Modifier else Modifier.blur(18.dp)),
                contentScale = ContentScale.Crop)
        }
        Box(Modifier.matchParentSize().background(Brush.linearGradient(listOf(tone.copy(tint), tone.copy(tint + 0.12f)))))
        if (index < 0) {
            Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(track.title, color = ink, fontFamily = AppDisplayFontFamily, fontWeight = FontWeight.Bold,
                    maxLines = 2, overflow = TextOverflow.Ellipsis, autoSize = TextAutoSize.StepBased(15.sp, 26.sp))
                Text(track.artist, color = ink.copy(0.68f), fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } else {
            key(jump, active, playing) {
                LyricWindow(lines, index, clock, ink, animate = active && playing && !lowPower)
            }
        }
    }
}

@Composable
private fun LyricWindow(lines: List<SyncedLyricLine>, index: Int, clock: LongState, ink: Color, animate: Boolean) {
    val focus = remember(lines) { Animatable(index.toFloat()) }
    LaunchedEffect(index, animate) {
        if (animate && index - focus.value in 0.01f..1.01f) {
            focus.animateTo(index.toFloat(), tween(260, easing = FastOutSlowInEasing))
        } else focus.snapTo(index.toFloat())
    }
    BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 20.dp, vertical = 6.dp),
        contentAlignment = Alignment.CenterStart) {
        val style = LocalLyricsStyle.current
        val dim = style.lyricTypography().dim
        val context = style != LyricsStyle.SPOTLIGHT && maxHeight >= 134.dp
        val rowHeight = if (context) maxHeight / 3 else maxHeight
        val range = if (context) (index - 2)..(index + 1) else index..index
        for (i in range) {
            val line = lines.getOrNull(i) ?: continue
            key(i) {
                Box(Modifier.fillMaxWidth().height(rowHeight).graphicsLayer {
                    val distance = if (context) i - focus.value else 0f
                    translationY = distance * size.height
                    val away = abs(distance)
                    alpha = if (away < 1f) 1f - away * (1f - dim) else (2f - away).coerceIn(0f, 1f) * dim
                }, contentAlignment = Alignment.CenterStart) {
                    LyricText(line, if (i == index) clock else null, ink)
                }
            }
        }
    }
}

@Composable
private fun LyricText(line: SyncedLyricLine, clock: LongState?, ink: Color) {
    val typography = LocalLyricsStyle.current.lyricTypography()
    val offsets = remember(line) { lyricWordOffsets(line) }
    val timed = clock != null && offsets.isNotEmpty()
    var layout by remember(line) { mutableStateOf<TextLayoutResult?>(null) }
    val wordIndex by remember(line, clock) {
        derivedStateOf {
            val now = clock?.longValue ?: return@derivedStateOf -1
            line.words.indexOfLast { it.startMs <= now }
        }
    }
    val highlight = if (clock == null || !timed) Modifier else Modifier.drawWithCache {
        val text = layout
        val i = wordIndex
        if (text == null || i < 0) {
            return@drawWithCache onDrawWithContent { drawContent() }
        }
        // Reuse two clips for the entire word, regardless of how many words came before it.
        val start = offsets[i]
        val prefix = if (start > 0) text.getPathForRange(0, start) else null
        val end = offsets.getOrNull(i + 1) ?: line.text.length
        val path = text.getPathForRange(start, end)
        val box = path.getBounds()
        val rtl = text.getBidiRunDirection(start) == ResolvedTextDirection.Rtl
        onDrawWithContent {
            drawContent()
            if (prefix != null) clipPath(prefix) { drawText(text, color = ink) }
            val fraction = line.words[i].sungFraction(clock.longValue)
            val left = if (rtl) box.right - box.width * fraction else box.left
            val right = if (rtl) box.right else box.left + box.width * fraction
            clipPath(path) {
                clipRect(left, box.top, right, box.bottom) { drawText(text, color = ink) }
            }
        }
    }
    Text(
        line.text, modifier = Modifier.fillMaxWidth().then(highlight), color = if (timed) ink.copy(0.56f) else ink,
        fontFamily = typography.family, fontWeight = typography.weight, lineHeight = 1.14.em,
        textAlign = typography.align, maxLines = 3, overflow = TextOverflow.Ellipsis,
        autoSize = TextAutoSize.StepBased(13.sp, if (clock != null) typography.activeSize else typography.otherSize),
        onTextLayout = { layout = it },
    )
}
