package app.mooziac.core.touch

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.Canvas
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Radio
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.MainActivity
import app.mooziac.MooziacApp
import app.mooziac.core.playback.EqPresetStore
import app.mooziac.core.playback.EqSettings
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.SongItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.roundToInt

private val Accent = Color(0xFF8E5CFF)
private val PanelBg = Color(0xF21C1C1E)

private val LocalTouchDark = androidx.compose.runtime.staticCompositionLocalOf { true }

@Composable
private fun touchFg(): Color = if (LocalTouchDark.current) Color.White else Color(0xFF111114)

@Composable
private fun touchCardBg(): Color = if (LocalTouchDark.current) Color(0xEB1C1B1E) else Color(0xF0F5F5F7)

@Composable
private fun touchBorder(): Color = if (LocalTouchDark.current) Color.White.copy(0.16f) else Color.Black.copy(0.12f)

@Composable
internal fun MooziTouchRoot(host: MooziTouchHost) {
    val isDark = androidx.compose.foundation.isSystemInDarkTheme()
    androidx.compose.runtime.CompositionLocalProvider(LocalTouchDark provides isDark) {
        MaterialTheme(
            colorScheme = if (isDark) darkColorScheme() else androidx.compose.material3.lightColorScheme(),
        ) {
            if (host.expanded) TouchPanel(host) else TouchBubble(host)
        }
    }
}

/** Collapsed MooziTouch: transparent circle showing song timer (or flush edge bar), drag to bin to close. */
@Composable
private fun TouchBubble(host: MooziTouchHost) {
    val ctx = LocalContext.current
    val player = remember { (ctx.applicationContext as MooziacApp).graph.player }
    val state by player.state.collectAsState()
    val alpha = remember(ctx) { MooziTouch.edgeOpacity(ctx) }
    val liveAlpha = MooziTouch.edgeAlpha.coerceIn(0.10f, 1f)
    val isEdge = MooziTouch.edgeMode
    var dragAccumX by remember { mutableFloatStateOf(0f) }

    if (isEdge) {
        val onLeft = host.isOnLeftEdge
        val edgeShape = if (onLeft) {
            RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp)
        } else {
            RoundedCornerShape(topStart = 4.dp, bottomStart = 4.dp)
        }
        Box(
            Modifier
                .width(18.dp)
                .height(84.dp)
                .pointerInput(Unit) { detectTapGestures(onTap = { host.expand() }) }
                .pointerInput(Unit) {
                    detectDragGestures(
                        onDragStart = { dragAccumX = 0f; host.startDrag() },
                        onDragEnd = {
                            if (abs(dragAccumX) > 36f && !host.isOverTrash) host.expand()
                            host.snapToEdge()
                        },
                        onDragCancel = { host.snapToEdge() },
                    ) { change, drag ->
                        change.consume()
                        dragAccumX += drag.x
                        host.moveBy(drag.x, drag.y)
                    }
                },
            contentAlignment = if (onLeft) Alignment.CenterStart else Alignment.CenterEnd,
        ) {
            Box(
                Modifier
                    .width(4.dp)
                    .height(64.dp)
                    .clip(edgeShape)
                    .background(Color.White.copy(alpha = liveAlpha.coerceAtLeast(if (alpha > 0f) 0.10f else 0.10f))),
            )
        }
    } else {
        val posSec = (state.positionMs / 1000L).coerceAtLeast(0L)
        val timerText = if (state.currentTrack != null) {
            String.format("%d:%02d", posSec / 60L, posSec % 60L)
        } else "--:--"
        Box(
            Modifier
                .size(52.dp)
                .clip(androidx.compose.foundation.shape.CircleShape)
                .background(Color.Black.copy(alpha = (0.34f * liveAlpha).coerceIn(0.08f, 0.72f)))
                .border(0.8.dp, Color.White.copy(alpha = (0.36f * liveAlpha).coerceIn(0.10f, 0.70f)), androidx.compose.foundation.shape.CircleShape)
                .pointerInput(Unit) { detectTapGestures(onTap = { host.expand() }) }
                .pointerInput(Unit) {
                    detectDragGestures(
                        onDragStart = { host.startDrag() },
                        onDragEnd = { host.snapToEdge() },
                        onDragCancel = { host.snapToEdge() },
                    ) { change, drag ->
                        change.consume()
                        host.moveBy(drag.x, drag.y)
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = timerText,
                color = Color.White.copy(alpha = (0.55f + 0.45f * liveAlpha).coerceIn(0.55f, 1f)),
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }
    }
}

@Composable
internal fun TouchTrashTarget(over: Boolean) {
    Box(
        Modifier
            .fillMaxSize()
            .padding(6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(if (over) 60.dp else 52.dp)
                .clip(androidx.compose.foundation.shape.CircleShape)
                .background(if (over) Color(0xCCFF453A) else Color(0xB8141317))
                .border(1.dp, if (over) Color(0xFFFF453A) else Color.White.copy(0.35f), androidx.compose.foundation.shape.CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.Close, "Remove MooziTouch", tint = Color.White, modifier = Modifier.size(24.dp))
        }
    }
}

private enum class TouchPage { PLAYER, MORE, SEARCH, LOUNGE, HERO }

private enum class MoreTile { VOLUME, LOUNGE }

/** Hero controls fade out after this much idle time (same idea as the Mac hero stage). */
private const val HERO_IDLE_MS = 5000L

private val LikeColor = Color(0xFFFF4D6D)

/** Marks a control (slider, scrolling list) so a finger on it scrubs/scrolls instead of moving the whole card. */
private fun Modifier.blockWindowDrag(): Modifier = pointerInput(Unit) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
        MooziTouch.dragBlocked = true
        try {
            do {
                val e = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial)
            } while (e.changes.any { it.pressed })
        } finally {
            MooziTouch.dragBlocked = false
        }
    }
}

private fun fmtTime(ms: Long): String {
    val s = (ms / 1000L).coerceAtLeast(0L)
    return String.format("%d:%02d", s / 60L, s % 60L)
}

/** Thin progress bar: tap or drag to seek. */
@Composable
private fun TouchProgressBar(progress: Float, durMs: Long, onSeek: (Long) -> Unit, onTouch: () -> Unit = {}) {
    val seek by rememberUpdatedState(onSeek)
    val touch by rememberUpdatedState(onTouch)
    var drag by remember { mutableStateOf<Float?>(null) }
    val shown = (drag ?: progress).coerceIn(0f, 1f)
    Box(
        Modifier
            .fillMaxWidth()
            .height(12.dp)
            .blockWindowDrag()
            .pointerInput(durMs) {
                detectTapGestures { offset ->
                    touch()
                    seek((((offset.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)) * durMs).toLong())
                }
            }
            .pointerInput(durMs) {
                detectHorizontalDragGestures(
                    onDragStart = { o -> touch(); drag = (o.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f) },
                    onDragEnd = { drag?.let { seek((it * durMs).toLong()) }; drag = null },
                    onDragCancel = { drag = null },
                ) { change, _ ->
                    change.consume()
                    touch()
                    drag = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxWidth().height(3.dp)) {
            drawLine(Color.White.copy(0.24f), Offset(0f, center.y), Offset(size.width, center.y), size.height, StrokeCap.Round)
            if (shown > 0f) {
                drawLine(Color.White, Offset(0f, center.y), Offset(size.width * shown, center.y), size.height, StrokeCap.Round)
            }
        }
    }
}

/** elapsed | prev  play/pause  next | total, all on one compact row (matches the reference mini player). */
@Composable
private fun TouchTransportRow(
    player: MooziacPlayerCoordinator,
    state: PlayerUiState,
    onTouch: () -> Unit = {},
) {
    val shape = androidx.compose.foundation.shape.CircleShape
    val fg = touchFg()
    val pos = state.positionMs.coerceAtLeast(0L)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(fmtTime(pos), color = fg.copy(0.65f), fontSize = 10.5.sp, modifier = Modifier.width(38.dp))
        Row(
            Modifier.weight(1f),
            horizontalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(32.dp).clip(shape).clickable { onTouch(); player.skipPrevious() }, contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.SkipPrevious, "Previous", tint = fg, modifier = Modifier.size(20.dp))
            }
            Box(
                Modifier.size(38.dp).clip(shape).background(fg.copy(0.16f)).clickable { onTouch(); player.togglePlayPause() },
                contentAlignment = Alignment.Center,
            ) {
                if (state.isLoading) {
                    androidx.compose.material3.CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        color = fg,
                        strokeWidth = 2.dp,
                    )
                } else {
                    Icon(
                        if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        if (state.isPlaying) "Pause" else "Play",
                        tint = fg,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
            Box(Modifier.size(32.dp).clip(shape).clickable { onTouch(); player.skipNext() }, contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.SkipNext, "Next", tint = fg, modifier = Modifier.size(20.dp))
            }
        }
        Text(
            if (state.durationMs > 0L) fmtTime(state.durationMs) else "--:--",
            color = fg.copy(0.65f), fontSize = 10.5.sp, textAlign = TextAlign.End,
            modifier = Modifier.width(38.dp),
        )
    }
}

/**
 * Expanded "hero" view, modelled on the Mac hero stage:
 * - video fills the stage when video mode is live, otherwise synced lyrics, otherwise artwork
 * - header + controls float over the visual and fade out after a few idle seconds
 * - tap the stage (or touch any control) to bring them back
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
private fun TouchHeroPage(
    ctx: Context,
    player: MooziacPlayerCoordinator,
    state: PlayerUiState,
    onBack: () -> Unit,
) {
    val track = state.currentTrack
    val lyricsLines = state.lyrics?.lines.orEmpty()
    val posMs = state.positionMs
    val activeIdx = remember(lyricsLines, posMs) {
        lyricsLines.indexOfLast { it.startMs <= posMs }.coerceAtLeast(0)
    }
    val controller = player.controller
    val wantsVideo = state.isVideoMode && track != null && !track.isLocal
    val hasVideo = track != null && !track.isLocal
    var showLyrics by remember { mutableStateOf(false) }
    val showVideoLayer = wantsVideo && !showLyrics
    val liveVideo = showVideoLayer && !state.isLoading && controller != null

    // If the song has a video, just play it when the hero opens; put audio mode back when leaving.
    var autoVideo by remember { mutableStateOf(false) }
    LaunchedEffect(track?.id, hasVideo) {
        if (hasVideo && !state.isVideoMode) {
            player.toggleVideoMode()
            autoVideo = true
        }
    }
    androidx.compose.runtime.DisposableEffect(Unit) {
        onDispose {
            if (autoVideo && player.state.value.isVideoMode) player.toggleVideoMode()
        }
    }

    var controlsVisible by remember { mutableStateOf(true) }
    var activity by remember { mutableIntStateOf(0) }
    val poke: () -> Unit = remember { { controlsVisible = true; activity++; Unit } }
    LaunchedEffect(activity, controlsVisible) {
        if (controlsVisible) {
            delay(HERO_IDLE_MS)
            controlsVisible = false
        }
    }
    val ctrlAlpha by animateFloatAsState(if (controlsVisible) 1f else 0f, tween(250), label = "heroControls")
    val listState = rememberLazyListState()
    LaunchedEffect(activeIdx, liveVideo, showLyrics) {
        if (!liveVideo && lyricsLines.isNotEmpty()) runCatching { listState.animateScrollToItem(activeIdx) }
    }

    Box(
        Modifier
            .fillMaxWidth()
            .height(236.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(Color.Black)
            .pointerInput(Unit) {
                detectTapGestures(onTap = { if (controlsVisible) controlsVisible = false else poke() })
            },
    ) {
        // ---- visual layer: video > lyrics > artwork
        if (liveVideo) {
            AndroidView(
                factory = { c ->
                    PlayerView(c).apply {
                        useController = false
                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                        setShutterBackgroundColor(android.graphics.Color.TRANSPARENT)
                        this.player = controller
                    }
                },
                update = { it.player = controller },
                onRelease = { it.player = null },
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            if (track != null) {
                coil3.compose.AsyncImage(
                    model = app.mooziac.core.data.ArtworkUrl.highRes(track.artworkUrl, track.id, 600),
                    contentDescription = track.title,
                    contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                    alpha = if (lyricsLines.isNotEmpty()) 0.28f else 1f,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.MusicNote, null, tint = Color.White.copy(0.6f), modifier = Modifier.size(36.dp))
                }
            }
            if (lyricsLines.isNotEmpty() && !showVideoLayer) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize().blockWindowDrag(),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 18.dp, vertical = 96.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    itemsIndexed(lyricsLines) { i, line ->
                        val current = i == activeIdx
                        Text(
                            text = line.text.ifBlank { "•••" },
                            color = if (current) Color.White else Color.White.copy(0.45f),
                            fontSize = if (current) 17.sp else 14.sp,
                            fontWeight = if (current) FontWeight.Bold else FontWeight.Medium,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            } else if (showVideoLayer) {
                Text(
                    if (state.error != null) "Video unavailable" else "Loading video…",
                    color = Color.White.copy(0.75f), fontSize = 12.sp,
                    modifier = Modifier.align(Alignment.Center),
                )
            } else if (state.isLyricsLoading) {
                Text("Loading lyrics…", color = Color.White.copy(0.6f), fontSize = 12.sp, modifier = Modifier.align(Alignment.Center))
            }
        }

        // ---- header overlay (fades with the controls)
        if (ctrlAlpha > 0.02f) {
            Row(
                Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
                    .alpha(ctrlAlpha)
                    .background(Brush.verticalGradient(listOf(Color.Black.copy(0.65f), Color.Transparent)))
                    .padding(horizontal = 8.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                RoundIcon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") { onBack() }
                Column(Modifier.weight(1f)) {
                    Text(
                        track?.title ?: "Nothing playing", color = Color.White, fontSize = 13.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        track?.artist?.ifBlank { "Mooziac" } ?: "", color = Color.White.copy(0.7f), fontSize = 11.sp,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
                // Simple lyrics <-> video switch (only when both exist).
                if (hasVideo && lyricsLines.isNotEmpty()) {
                    Box(
                        Modifier
                            .size(30.dp)
                            .clip(androidx.compose.foundation.shape.CircleShape)
                            .background(Color.White.copy(0.18f))
                            .clickable { poke(); showLyrics = !showLyrics },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            if (showLyrics) Icons.Rounded.Videocam else Icons.Rounded.Lyrics,
                            if (showLyrics) "Show video" else "Show lyrics",
                            tint = Color.White,
                            modifier = Modifier.size(17.dp),
                        )
                    }
                }
            }

            // ---- controls overlay
            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .alpha(ctrlAlpha)
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(0.75f))))
                    .padding(horizontal = 10.dp)
                    .padding(top = 18.dp, bottom = 6.dp),
            ) {
                val dur = state.durationMs.coerceAtLeast(1L)
                TouchProgressBar(
                    progress = state.positionMs.coerceIn(0L, dur).toFloat() / dur.toFloat(),
                    durMs = dur,
                    onSeek = { player.seekTo(it) },
                    onTouch = poke,
                )
                TouchTransportRow(player, state, onTouch = poke)
            }
        }
    }
}

@Composable
private fun TouchSearchPage(
    player: MooziacPlayerCoordinator,
    onBack: () -> Unit,
) {
    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<app.mooziac.core.data.MooziacTrack>>(emptyList()) }
    val focusRequester = remember { androidx.compose.ui.focus.FocusRequester() }

    LaunchedEffect(Unit) {
        delay(250)
        runCatching { focusRequester.requestFocus() }
    }

    LaunchedEffect(query) {
        val q = query.trim()
        if (q.length < 2) {
            results = emptyList()
            searching = false
            return@LaunchedEffect
        }
        delay(300)
        searching = true
        results = withContext(Dispatchers.IO) {
            YouTube.search(q, YouTube.SearchFilter.FILTER_SONG)
                .getOrNull()?.items
                .orEmpty()
                .filterIsInstance<SongItem>()
                .take(10)
                .map { it.toMooziacTrack() }
        }
        searching = false
    }

    Column(Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoundIcon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") { onBack() }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(40.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color.White.copy(alpha = 0.12f))
                    .padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(Icons.Rounded.Search, "Search songs", tint = Color.White.copy(alpha = 0.65f), modifier = Modifier.size(18.dp))
                androidx.compose.foundation.text.BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 13.5.sp),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(Accent),
                    modifier = Modifier
                        .weight(1f)
                        .focusRequester(focusRequester),
                    decorationBox = { inner ->
                        if (query.isEmpty()) {
                            Text("Search songs…", color = Color.White.copy(alpha = 0.45f), fontSize = 13.5.sp)
                        }
                        inner()
                    },
                )
                if (query.isNotEmpty()) {
                    Icon(
                        Icons.Rounded.Close,
                        "Clear",
                        tint = Color.White.copy(alpha = 0.65f),
                        modifier = Modifier.size(16.dp).clickable { query = "" },
                    )
                }
            }
        }
        if (searching) {
            Text(
                "Searching…",
                color = Color.White.copy(alpha = 0.6f),
                fontSize = 12.sp,
                modifier = Modifier.padding(top = 12.dp, start = 4.dp),
            )
        } else if (results.isNotEmpty()) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 10.dp)
                    .heightIn(max = 260.dp)
                    .blockWindowDrag()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                results.forEach { song ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(Color.White.copy(alpha = 0.08f))
                            .clickable {
                                player.playTrack(song, results)
                                onBack()
                            }
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        coil3.compose.AsyncImage(
                            model = app.mooziac.core.data.ArtworkUrl.highRes(song.artworkUrl, song.id, 120),
                            contentDescription = null,
                            contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                            modifier = Modifier.size(36.dp).clip(RoundedCornerShape(8.dp)),
                        )
                        Column(Modifier.weight(1f)) {
                            Text(song.title, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(song.artist, color = Color.White.copy(alpha = 0.6f), fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Icon(Icons.Rounded.PlayArrow, "Play", tint = Accent, modifier = Modifier.size(20.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun TouchLoungePage(
    ctx: Context,
    onBack: () -> Unit,
) {
    val graph = remember { (ctx.applicationContext as MooziacApp).graph }
    val snap by graph.jamClient.snapshot.collectAsState()
    val savedDisplayName by graph.prefs.displayNameFlow.collectAsState(initial = "")
    var joinCode by remember { mutableStateOf("") }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoundIcon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") { onBack() }
            Text(
                if (snap.isConnected) "Lounge ${snap.code}" else "Lounge",
                color = Color.White,
                fontSize = 15.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.weight(1f),
            )
            if (snap.isConnected) {
                Text("${snap.participants.size} listening", color = Accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        if (snap.isConnected) {
            snap.currentTrack?.let { t ->
                Text(
                    "Synced: ${t.title} — ${t.artist}",
                    color = Color.White.copy(0.75f),
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(
                    Modifier
                        .weight(1f)
                        .height(40.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White.copy(0.12f))
                        .clickable { graph.jamClient.syncNow() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Sync", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Box(
                    Modifier
                        .weight(1f)
                        .height(40.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White.copy(0.12f))
                        .clickable {
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, "Join my Mooziac Lounge ${snap.code}: https://mooziac.pages.dev/jam/${snap.code}")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            runCatching { ctx.startActivity(Intent.createChooser(share, "Share Lounge").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Share", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Box(
                    Modifier
                        .weight(1f)
                        .height(40.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color(0x33FF453A))
                        .clickable { graph.jamClient.disconnect() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Leave", color = Color(0xFFFF453A), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        } else {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(42.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Accent)
                    .clickable {
                        val name = savedDisplayName.ifBlank { "Listener" }
                        graph.jamClient.createRoom(name)
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text("Start a Lounge", color = Color.White, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .height(40.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White.copy(alpha = 0.12f))
                        .padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    androidx.compose.foundation.text.BasicTextField(
                        value = joinCode,
                        onValueChange = { joinCode = it.uppercase().take(8) },
                        singleLine = true,
                        textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 13.sp),
                        cursorBrush = androidx.compose.ui.graphics.SolidColor(Accent),
                        modifier = Modifier.fillMaxWidth(),
                        decorationBox = { inner ->
                            if (joinCode.isEmpty()) Text("Enter code…", color = Color.White.copy(0.45f), fontSize = 13.sp)
                            inner()
                        },
                    )
                }
                Box(
                    Modifier
                        .height(40.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(if (joinCode.trim().length >= 4) Color.White.copy(0.20f) else Color.White.copy(0.08f))
                        .clickable(enabled = joinCode.trim().length >= 4) {
                            val name = savedDisplayName.ifBlank { "Listener" }
                            graph.jamClient.joinRoom(joinCode.trim(), name)
                        }
                        .padding(horizontal = 16.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("Join", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun TouchPanel(host: MooziTouchHost) {
    val ctx = LocalContext.current
    val player = remember { (ctx.applicationContext as MooziacApp).graph.player }
    val state by player.state.collectAsState()
    var page by remember { mutableStateOf(TouchPage.PLAYER) }
    var showVolume by remember { mutableStateOf(false) }
    val circle = androidx.compose.foundation.shape.CircleShape

    val pinned = host.pinned

    // Keyboard is only possible while the window is focusable (search / lounge code box).
    LaunchedEffect(page, pinned) {
        if (pinned) host.setFocusable(page == TouchPage.SEARCH || page == TouchPage.LOUNGE)
    }

    val cardBody: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit = {
            val track = state.currentTrack
            val timerText = state.sleepTimerRemainingSec?.let {
                String.format("%d:%02d", it / 60, it % 60)
            } ?: if (state.sleepAtEndOfTrack) "End" else null

            when (page) {
                TouchPage.PLAYER -> {
                    // Artwork · title/artist · like · search · more
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            Modifier
                                .size(40.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .background(Color.White.copy(0.10f))
                                .clickable { page = TouchPage.HERO },
                            contentAlignment = Alignment.Center,
                        ) {
                            if (track != null) {
                                coil3.compose.AsyncImage(
                                    model = app.mooziac.core.data.ArtworkUrl.highRes(track.artworkUrl, track.id, 180),
                                    contentDescription = track.title,
                                    contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            } else {
                                Icon(Icons.Rounded.MusicNote, null, tint = Color.White.copy(0.7f), modifier = Modifier.size(20.dp))
                            }
                        }
                        Column(Modifier.weight(1f)) {
                            Text(
                                track?.title ?: "Nothing playing",
                                color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                                maxLines = 1, overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                track?.artist?.ifBlank { "Mooziac" } ?: "Open Mooziac to play",
                                color = Color.White.copy(0.65f), fontSize = 12.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis,
                            )
                        }
                        // Shows only while earbuds / headphones are connected; on the phone speaker it disappears.
                        app.mooziac.ui.player.AudioOutputIconButton(
                            tint = Color.White.copy(0.9f),
                            onFallback = {
                                runCatching {
                                    ctx.startActivity(
                                        Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                    )
                                }
                            },
                        )
                        Box(
                            Modifier.size(30.dp).clip(circle).background(Color.White.copy(0.12f)).clickable { page = TouchPage.SEARCH },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.Search, "Search songs", tint = Color.White, modifier = Modifier.size(16.dp))
                        }
                        Box(
                            Modifier.size(30.dp).clip(circle).background(Color.White.copy(0.12f)).clickable { page = TouchPage.MORE },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Rounded.MoreHoriz, "More controls", tint = Color.White, modifier = Modifier.size(17.dp))
                        }
                    }

                    Spacer(Modifier.height(4.dp))
                    val dur = state.durationMs.coerceAtLeast(1L)
                    TouchProgressBar(
                        progress = state.positionMs.coerceIn(0L, dur).toFloat() / dur.toFloat(),
                        durMs = dur,
                        onSeek = { player.seekTo(it) },
                    )
                    TouchTransportRow(player, state)
                }

                TouchPage.HERO -> TouchHeroPage(ctx = ctx, player = player, state = state, onBack = { page = TouchPage.PLAYER })
                TouchPage.SEARCH -> TouchSearchPage(player = player, onBack = { page = TouchPage.PLAYER })
                TouchPage.LOUNGE -> TouchLoungePage(ctx = ctx, onBack = { page = TouchPage.MORE })

                TouchPage.MORE -> {
                    Row(
                        Modifier.fillMaxWidth().padding(bottom = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        RoundIcon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") { page = TouchPage.PLAYER }
                        Text("Controls", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                        if (timerText != null) {
                            Text(timerText, color = Accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                    val menuItems: List<Any> = listOf(
                        MooziTouchAction.SHUFFLE,
                        MooziTouchAction.REPEAT,
                        MooziTouchAction.RADIO,
                        MooziTouchAction.SLEEP,
                        MooziTouchAction.EQUALIZER,
                        MoreTile.VOLUME,
                        MoreTile.LOUNGE,
                        MooziTouchAction.LIKE,
                    )
                    TileGrid(menuItems) { item, modifier ->
                        when (item) {
                            MoreTile.VOLUME -> Tile(
                                icon = Icons.Rounded.VolumeUp,
                                label = "Volume",
                                sub = null,
                                active = showVolume,
                                modifier = modifier,
                            ) { showVolume = !showVolume }
                            MoreTile.LOUNGE -> Tile(
                                icon = Icons.Rounded.Radio,
                                label = "Lounge",
                                sub = null,
                                active = false,
                                modifier = modifier,
                            ) { page = TouchPage.LOUNGE }
                            is MooziTouchAction -> Tile(
                                icon = tileIcon(item, state),
                                label = item.title,
                                sub = tileSub(item, state),
                                active = tileActive(item, state),
                                modifier = modifier,
                            ) {
                                perform(item, ctx, player, state, host) {
                                    app.mooziac.ui.screens.showEqualizer = true
                                    host.collapse()
                                    runCatching {
                                        ctx.startActivity(
                                            Intent(ctx, MainActivity::class.java)
                                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if (showVolume) {
                        Spacer(Modifier.height(2.dp))
                        ThinVolumeRow(ctx)
                    }
                }
            }
    }

    if (pinned) {
        // Pinned mini player: floats over every app, never closes on outside touches.
        // Drag the card anywhere (handled by PinnedDragFrame); drop it on the bin (bottom centre) to close.
        Column(
            Modifier
                .widthIn(max = 340.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(touchCardBg())
                .border(0.75.dp, touchBorder(), RoundedCornerShape(22.dp))
                .padding(horizontal = 12.dp, vertical = 10.dp),
            content = cardBody,
        )
    } else {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Transparent)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { host.collapse() },
            contentAlignment = Alignment.TopCenter,
        ) {
            Column(
                Modifier
                    .padding(top = 48.dp, start = 16.dp, end = 16.dp)
                    .widthIn(max = 340.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(22.dp))
                    .background(Color(0xEB1C1B1E))
                    .border(0.75.dp, Color.White.copy(0.16f), RoundedCornerShape(22.dp))
                    // Swallow taps inside the card so they don't dismiss it.
                    .pointerInput(Unit) { detectTapGestures(onTap = {}) }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                content = cardBody,
            )
        }
    }
}

@Composable
private fun RoundIcon(icon: ImageVector, description: String, onClick: () -> Unit) {
    Box(
        Modifier.size(34.dp).clip(RoundedCornerShape(17.dp)).background(Color.White.copy(0.12f)).clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, description, tint = Color.White, modifier = Modifier.size(19.dp))
    }
}

@Composable
private fun ThinVolumeRow(ctx: Context) {
    val audio = remember { ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    val max = remember { audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1) }
    var volume by remember { mutableFloatStateOf(audio.getStreamVolume(AudioManager.STREAM_MUSIC) / max.toFloat()) }
    var dragging by remember { mutableStateOf(false) }

    fun apply(frac: Float) {
        val f = frac.coerceIn(0f, 1f)
        volume = f
        runCatching { audio.setStreamVolume(AudioManager.STREAM_MUSIC, (f * max).roundToInt(), 0) }
    }

    // Follow the hardware volume keys while the slider is idle.
    LaunchedEffect(Unit) {
        while (true) {
            if (!dragging) volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC) / max.toFloat()
            delay(300)
        }
    }
    Row(
        Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(
            if (volume <= 0f) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp,
            "Volume",
            tint = Color.White.copy(0.70f),
            modifier = Modifier.size(18.dp),
        )
        Box(
            Modifier
                .weight(1f)
                .height(28.dp)
                .blockWindowDrag()
                .pointerInput(max) {
                    detectTapGestures { offset -> apply(offset.x / size.width.coerceAtLeast(1)) }
                }
                .pointerInput(max) {
                    detectHorizontalDragGestures(
                        onDragStart = { o -> dragging = true; apply(o.x / size.width.coerceAtLeast(1)) },
                        onDragEnd = { dragging = false },
                        onDragCancel = { dragging = false },
                    ) { change, _ ->
                        change.consume()
                        apply(change.position.x / size.width.coerceAtLeast(1))
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Canvas(Modifier.fillMaxWidth().height(4.dp)) {
                drawLine(Color.White.copy(0.22f), Offset(0f, center.y), Offset(size.width, center.y), size.height, StrokeCap.Round)
                if (volume > 0f) {
                    drawLine(Color.White, Offset(0f, center.y), Offset(size.width * volume, center.y), size.height, StrokeCap.Round)
                }
                drawCircle(Color.White, radius = 6.dp.toPx(), center = Offset((size.width * volume), center.y))
            }
        }
        Text("${(volume * 100).roundToInt()}", color = Color.White.copy(0.65f), fontSize = 10.5.sp, modifier = Modifier.width(24.dp), textAlign = TextAlign.End)
    }
}

@Composable
private fun VolumeRow(ctx: Context) {
    val audio = remember { ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    val max = remember { audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1) }
    var volume by remember { mutableFloatStateOf(audio.getStreamVolume(AudioManager.STREAM_MUSIC) / max.toFloat()) }
    var dragging by remember { mutableStateOf(false) }
    // Follow the hardware volume keys while the panel is open.
    LaunchedEffect(Unit) {
        while (true) {
            if (!dragging) volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC) / max.toFloat()
            delay(400)
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(
            if (volume <= 0f) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp, "Volume",
            tint = Color.White.copy(0.8f), modifier = Modifier.size(22.dp),
        )
        Slider(
            value = volume,
            onValueChange = {
                dragging = true
                volume = it
                runCatching { audio.setStreamVolume(AudioManager.STREAM_MUSIC, (it * max).roundToInt(), 0) }
            },
            onValueChangeFinished = { dragging = false },
            modifier = Modifier.weight(1f).padding(start = 10.dp),
            colors = SliderDefaults.colors(
                thumbColor = Color.White,
                activeTrackColor = Color.White,
                inactiveTrackColor = Color.White.copy(0.25f),
            ),
        )
    }
}

@Composable
private fun <T> TileGrid(items: List<T>, tile: @Composable (T, Modifier) -> Unit) {
    items.chunked(4).forEach { row ->
        Row(
            Modifier.fillMaxWidth().padding(bottom = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            row.forEach { tile(it, Modifier.weight(1f)) }
            repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun Tile(
    icon: ImageVector,
    label: String,
    sub: String?,
    active: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    Column(
        modifier
            .height(62.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(if (active) Accent else Color.White.copy(0.10f))
            .clickable { onClick() }
            .padding(vertical = 8.dp, horizontal = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(icon, label, tint = Color.White, modifier = Modifier.size(22.dp))
        Spacer(Modifier.height(3.dp))
        Text(
            label, color = Color.White, fontSize = 10.5.sp, fontWeight = FontWeight.Medium,
            maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
        )
        if (sub != null) {
            Text(
                sub, color = Color.White.copy(0.7f), fontSize = 9.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
            )
        }
    }
}

private fun tileIcon(action: MooziTouchAction, state: PlayerUiState): ImageVector = when (action) {
    MooziTouchAction.PREVIOUS -> Icons.Rounded.SkipPrevious
    MooziTouchAction.PLAY_PAUSE -> if (state.showsPause) Icons.Rounded.Pause else Icons.Rounded.PlayArrow
    MooziTouchAction.NEXT -> Icons.Rounded.SkipNext
    MooziTouchAction.SHUFFLE -> Icons.Rounded.Shuffle
    MooziTouchAction.REPEAT -> if (state.repeatMode == MooziacRepeatMode.ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat
    MooziTouchAction.LIKE -> if (state.currentTrack?.isLiked == true) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder
    MooziTouchAction.EQUALIZER -> Icons.Rounded.GraphicEq
    MooziTouchAction.SLEEP -> Icons.Rounded.Bedtime
    MooziTouchAction.SPEED -> Icons.Rounded.Speed
    MooziTouchAction.RADIO -> Icons.Rounded.Radio
    MooziTouchAction.VOL_DOWN -> Icons.Rounded.VolumeOff
    MooziTouchAction.VOL_UP -> Icons.Rounded.VolumeUp
    MooziTouchAction.MUTE -> Icons.Rounded.VolumeOff
    MooziTouchAction.OPEN_APP -> Icons.Rounded.MusicNote
}

private fun tileActive(action: MooziTouchAction, state: PlayerUiState): Boolean = when (action) {
    MooziTouchAction.SHUFFLE -> state.isShuffleEnabled
    MooziTouchAction.REPEAT -> state.repeatMode != MooziacRepeatMode.OFF
    MooziTouchAction.LIKE -> state.currentTrack?.isLiked == true
    MooziTouchAction.SLEEP -> state.sleepTimerRemainingSec != null || state.sleepAtEndOfTrack
    MooziTouchAction.SPEED -> abs(state.speed - 1f) > 0.01f
    MooziTouchAction.RADIO -> state.isRadioActive
    else -> false
}

private fun tileSub(action: MooziTouchAction, state: PlayerUiState): String? = when (action) {
    MooziTouchAction.REPEAT -> state.repeatMode.label.removePrefix("Repeat ")
    MooziTouchAction.SPEED -> "${state.speed}×"
    MooziTouchAction.SLEEP -> state.sleepTimerRemainingSec?.let { "${(it + 59) / 60} min" }
        ?: if (state.sleepAtEndOfTrack) "End of song" else "Off"
    else -> null
}

private fun perform(
    action: MooziTouchAction,
    ctx: Context,
    player: MooziacPlayerCoordinator,
    state: PlayerUiState,
    host: MooziTouchHost,
    openEqualizer: () -> Unit,
) {
    when (action) {
        MooziTouchAction.PREVIOUS -> player.skipPrevious()
        MooziTouchAction.PLAY_PAUSE -> player.togglePlayPause()
        MooziTouchAction.NEXT -> player.skipNext()
        MooziTouchAction.SHUFFLE -> player.toggleShuffle()
        MooziTouchAction.REPEAT -> player.cycleRepeatMode()
        MooziTouchAction.LIKE -> player.toggleLikeCurrent()
        MooziTouchAction.RADIO -> player.toggleRadio()
        MooziTouchAction.EQUALIZER -> openEqualizer()
        MooziTouchAction.SPEED -> {
            val steps = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)
            val index = steps.indexOfFirst { abs(it - state.speed) < 0.01f }
            player.setSpeed(steps[(index + 1).mod(steps.size)])
        }
        MooziTouchAction.SLEEP -> {
            val left = state.sleepTimerRemainingSec
            player.setSleepTimerMinutes(
                when {
                    left == null && !state.sleepAtEndOfTrack -> 15
                    left != null && left <= 15 * 60 -> 30
                    left != null && left <= 30 * 60 -> 60
                    else -> 0
                },
            )
        }
        MooziTouchAction.VOL_DOWN -> {
            val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            runCatching { audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI) }
        }
        MooziTouchAction.VOL_UP -> {
            val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            runCatching { audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI) }
        }
        MooziTouchAction.MUTE -> {
            val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            runCatching { audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, 0) }
        }
        MooziTouchAction.OPEN_APP -> {
            host.collapse()
            ctx.startActivity(
                Intent(ctx, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        }
    }
}

/** The 10-band equalizer, shown inside the panel. Uses the same settings as the in-app equalizer. */
@Composable
private fun EqPage(onBack: () -> Unit) {
    val ctx = LocalContext.current
    remember { EqSettings.load(ctx) }
    val gains = remember { mutableStateListOf(*EqSettings.gains.toTypedArray()) }
    var enabled by remember { mutableStateOf(EqSettings.enabled) }
    var pre by remember { mutableFloatStateOf(EqSettings.preampDb) }
    var saved by remember { mutableStateOf(EqPresetStore.load(ctx)) }
    var current by remember { mutableStateOf<String?>(null) }
    var pendingDelete by remember { mutableStateOf<String?>(null) }

    fun commit(persist: Boolean) {
        for (i in 0 until EqSettings.BANDS) EqSettings.gains[i] = gains[i]
        EqSettings.preampDb = pre
        EqSettings.enabled = enabled
        if (persist) EqSettings.save(ctx)
    }

    Row(verticalAlignment = Alignment.CenterVertically) {
        RoundIcon(Icons.AutoMirrored.Rounded.ArrowBack, "Back", onBack)
        Text(
            "Equalizer", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.weight(1f).padding(start = 10.dp),
        )
        Switch(checked = enabled, onCheckedChange = { enabled = it; commit(true) })
    }
    Spacer(Modifier.height(12.dp))
    // Presets saved here or in the app's equalizer. Tap to apply, long-press to delete.
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        saved.forEach { preset ->
            PresetChip(
                label = preset.name, selected = current == preset.name, filled = true,
                onClick = {
                    for (i in 0 until EqSettings.BANDS) gains[i] = preset.gains[i]
                    pre = preset.preampDb
                    enabled = true
                    current = preset.name
                    pendingDelete = null
                    commit(true)
                },
                onLongClick = { pendingDelete = preset.name },
            )
        }
        PresetChip(
            label = "+ Save current", selected = false, filled = false,
            onClick = {
                // The floating window can't open the keyboard, so presets get a numbered name.
                var n = 1
                while (saved.any { it.name.equals("Custom $n", ignoreCase = true) }) n++
                val name = "Custom $n"
                saved = EqPresetStore.save(ctx, name, gains.toList(), pre)
                current = name
            },
            onLongClick = {},
        )
    }
    pendingDelete?.let { target ->
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                "Delete $target?", color = Color.White.copy(0.8f), fontSize = 12.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            Text(
                "Delete", color = Accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.clip(RoundedCornerShape(10.dp)).clickable {
                    saved = EqPresetStore.delete(ctx, target)
                    if (current == target) current = null
                    pendingDelete = null
                }.padding(horizontal = 10.dp, vertical = 6.dp),
            )
            Text(
                "Cancel", color = Color.White.copy(0.7f), fontSize = 13.sp,
                modifier = Modifier.clip(RoundedCornerShape(10.dp)).clickable { pendingDelete = null }
                    .padding(horizontal = 10.dp, vertical = 6.dp),
            )
        }
    }
    Spacer(Modifier.height(12.dp))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        for (i in 0 until EqSettings.BANDS) {
            val f = EqSettings.FREQS[i]
            EqBand(
                label = if (f >= 1000f) "${(f / 1000f).toInt()}k" else f.toInt().toString(),
                db = gains[i],
                onChange = { gains[i] = it; current = null; commit(false) },
                onFinish = { commit(true) },
            )
        }
    }
    Spacer(Modifier.height(8.dp))
    Text("Preamp  ${if (pre > 0f) "+" else ""}${"%.1f".format(pre)} dB", color = Color.White.copy(0.8f), fontSize = 12.sp)
    Slider(
        value = pre,
        onValueChange = { pre = (it * 2f).roundToInt() / 2f; commit(false) },
        onValueChangeFinished = { commit(true) },
        valueRange = -EqSettings.MAX_DB..EqSettings.MAX_DB,
        colors = SliderDefaults.colors(
            thumbColor = Color.White,
            activeTrackColor = Accent,
            inactiveTrackColor = Color.White.copy(0.25f),
        ),
    )
    Text(
        "Reset", color = Accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable {
                for (i in 0 until EqSettings.BANDS) gains[i] = 0f
                pre = 0f
                current = null
                commit(true)
            }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    )
}

@Composable
private fun PresetChip(label: String, selected: Boolean, filled: Boolean, onClick: () -> Unit, onLongClick: () -> Unit) {
    val shape = RoundedCornerShape(50)
    Box(
        Modifier
            .clip(shape)
            .background(if (selected) Accent else if (filled) Color.White.copy(0.10f) else Color.Transparent)
            .border(1.dp, if (filled && !selected) Color.White.copy(0.18f) else Accent, shape)
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
            .padding(horizontal = 12.dp, vertical = 7.dp),
    ) {
        Text(
            label, color = if (filled) Color.White else Accent, fontSize = 12.sp,
            fontWeight = FontWeight.Medium, maxLines = 1,
        )
    }
}

@Composable
private fun EqBand(label: String, db: Float, onChange: (Float) -> Unit, onFinish: () -> Unit) {
    val change by rememberUpdatedState(onChange)
    val finish by rememberUpdatedState(onFinish)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            Modifier
                .width(26.dp)
                .height(132.dp)
                .pointerInput(Unit) {
                    fun toDb(y: Float): Float {
                        val fraction = (y / size.height).coerceIn(0f, 1f)
                        return (kotlin.math.round((1f - 2f * fraction) * EqSettings.MAX_DB * 2f) / 2f)
                    }
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        down.consume()
                        change(toDb(down.position.y))
                        do {
                            val event = awaitPointerEvent()
                            val pointer = event.changes.firstOrNull() ?: break
                            if (pointer.pressed) {
                                pointer.consume()
                                change(toDb(pointer.position.y))
                            }
                        } while (pointer.pressed)
                        finish()
                    }
                },
        ) {
            Canvas(Modifier.fillMaxSize()) {
                val cx = size.width / 2f
                val y = size.height * (0.5f - db / (2f * EqSettings.MAX_DB))
                drawLine(Color.White.copy(0.2f), Offset(cx, 0f), Offset(cx, size.height), 4.dp.toPx(), StrokeCap.Round)
                drawLine(Accent, Offset(cx, size.height / 2f), Offset(cx, y), 4.dp.toPx(), StrokeCap.Round)
                drawCircle(Color.White, 8.dp.toPx(), Offset(cx, y))
            }
        }
        Text(label, color = Color.White.copy(0.7f), fontSize = 9.sp)
    }
}
