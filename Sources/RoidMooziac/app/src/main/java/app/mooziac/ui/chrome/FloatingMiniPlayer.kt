package app.mooziac.ui.chrome

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitVerticalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.verticalDrag
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.ui.player.PlayPauseButton
import app.mooziac.ui.player.SkipTrackButton
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.liquidBubbleHighlight
import app.mooziac.ui.theme.liquidGlass
import androidx.compose.runtime.key
import coil3.request.crossfade
import coil3.compose.rememberAsyncImagePainter
import coil3.request.ImageRequest
import kotlin.math.abs
import kotlin.math.sin

@Composable
internal fun rememberMiniPlayerCover(track: MooziacTrack?): Painter? {
    if (track == null || (track.isLocal && track.artworkUrl.isBlank())) return null
    val context = LocalContext.current
    val request = remember(context, track.id, track.artworkUrl) {
        ImageRequest.Builder(context)
            .data(ArtworkUrl.preview(track.artworkUrl, track.id))
            .size(ArtworkUrl.PREVIEW_PX, ArtworkUrl.PREVIEW_PX)
            .crossfade(false)
            .build()
    }
    return key(track.id, track.artworkUrl) { rememberAsyncImagePainter(request) }
}

// Leave upward swipes to the widget pager. Only claim a downward pull from the player.
internal fun Modifier.tilePull(id: String, onPull: (Float) -> Unit, onMove: () -> Unit) =
    pointerInput(id) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            val threshold = 32.dp.toPx()
            var distance = 0f
            val start = awaitVerticalTouchSlopOrCancellation(down.id) { change, over ->
                if (over > 0f) {
                    change.consume()
                    distance = over
                    onPull(distance / threshold)
                }
            } ?: return@awaitEachGesture
            try {
                val completed = verticalDrag(start.id) { change ->
                    distance = (distance + change.positionChange().y).coerceAtLeast(0f)
                    change.consume()
                    onPull(distance / threshold)
                }
                if (completed && distance >= threshold) onMove()
            } finally {
                onPull(0f)
            }
        }
    }

@Composable
internal fun FloatingMiniPlayer(
    state: PlayerUiState,
    player: MooziacPlayerCoordinator,
    cover: Painter?,
    docked: Boolean,
    onExpand: () -> Unit,
    onOpenOptions: () -> Unit,
    onMove: () -> Unit,
    modifier: Modifier = Modifier,
    canDock: Boolean = true,
) {
    val track = state.currentTrack ?: return
    val move by rememberUpdatedState(onMove)
    val expand by rememberUpdatedState(onExpand)
    var pull by remember(track.id) { mutableFloatStateOf(0f) }
    val stretch by animateFloatAsState(
        targetValue = pull.coerceIn(0f, 1f),
        animationSpec = if (pull > 0f) snap() else spring(),
        label = "Player stretch",
    )
    val gesture = if (docked) {
        Modifier.tilePull(track.id, { pull = it }, { move() })
    } else {
        Modifier.pointerInput(track.id, canDock) {
            var distance = Offset.Zero
            detectDragGestures(
                onDragStart = { distance = Offset.Zero },
                onDragEnd = {
                    pull = 0f
                    if (abs(distance.y) > abs(distance.x)) {
                        // Swipe up opens Now Playing with the same spring as a tap.
                        if (distance.y <= -size.height * 0.35f) expand()
                        else if (canDock && distance.y >= size.height * 0.5f) move()
                    } else if (distance.x < -90f) {
                        player.skipNext()
                    } else if (distance.x > 90f) {
                        player.skipPrevious()
                    }
                },
                onDragCancel = { pull = 0f },
            ) { change, delta ->
                change.consume()
                distance += delta
                pull = if (canDock && distance.y > abs(distance.x)) distance.y / (size.height * 0.5f) else 0f
            }
        }
    }
    val haptics = rememberMooziacHaptics()
    MiniPlayerSurface(
        state, player, cover, fraction = if (docked) 1f else 0f, moving = false,
        modifier = modifier.then(gesture)
            .graphicsLayer {
                translationY = stretch * 9.dp.toPx()
                scaleX = 1f - stretch * 0.055f
                scaleY = 1f + stretch * 0.08f
            }
            .semantics {
                val label = if (docked) "Restore floating player" else "Dock player"
                if (canDock) customActions = listOf(CustomAccessibilityAction(label) { move(); true })
            }
            // The glass surface already animates touch. An outer ripple would draw past its corners.
            .combinedClickable(
                interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null,
                onClick = { haptics.click(); onExpand() },
                onClickLabel = "Open Now Playing",
                onLongClickLabel = "More options",
                onLongClick = { haptics.longPress(); onOpenOptions() },
            ),
    )
}

@Composable
internal fun MiniPlayerSurface(
    state: PlayerUiState,
    player: MooziacPlayerCoordinator,
    cover: Painter?,
    fraction: Float,
    moving: Boolean,
    modifier: Modifier,
    square: Boolean = true,
) {
    val track = state.currentTrack ?: return
    val tokens = LocalMooziacTokens.current
    val lowPower = app.mooziac.ui.theme.LocalLowPower.current
    val bubble = sin(fraction * Math.PI).toFloat()
    val shape = RoundedCornerShape(lerp(26.dp, if (square) ExploreCardCorner else WidgetCorner, fraction) + (18f * bubble).dp)
    // Keep sampling the same page while the bar moves. Only the resting square is artwork alone.
    val isLight = tokens.isLightSurface
    val glass = if (moving || fraction < 1f) Modifier.liquidGlass(
        backdrop = LocalLayerBackdrop.current,
        shape = shape,
        interactive = !moving,
        pressedScale = 1.02f,
        blurScale = if (moving) 1f - 0.35f * bubble else 1f,
        tintColor = if (isLight) Color.White else null,
        tintAlpha = if (isLight) 0.86f else null,
        elevation = if (isLight) 10.dp else 8.dp,
    ) else Modifier
    val lightBorder = if (isLight && fraction < 1f) {
        Modifier.drawWithCache {
            val r = size.minDimension * 0.42f
            val stroke = androidx.compose.ui.graphics.drawscope.Stroke(width = 0.8.dp.toPx())
            onDrawWithContent {
                drawContent()
                drawRoundRect(
                    color = Color.Black.copy(alpha = 0.09f * (1f - fraction)),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(r, r),
                    style = stroke,
                )
            }
        }
    } else Modifier
    val reflection = if (moving) Modifier.drawWithCache {
        val x = size.width * (fraction * 1.8f - 0.4f)
        val glint = Brush.linearGradient(
            listOf(Color.Transparent, Color.White.copy(0.18f * bubble), Color.Transparent),
            start = Offset(x - size.width * 0.24f, 0f),
            end = Offset(x + size.width * 0.24f, size.height * 0.4f),
        )
        onDrawWithContent {
            drawContent()
            drawRect(glint)
        }
    } else Modifier
    BoxWithConstraints(
        modifier.then(glass).clip(shape).then(lightBorder).then(reflection)
            .then(if (moving || lowPower) Modifier else Modifier.liquidBubbleHighlight(
                isDark = !tokens.isLightSurface, cornerFraction = 0.42f - 0.31f * fraction,
            ) { 0.38f }),
    ) {
        val inset = lerp(10.dp, 16.dp, fraction)
        val targetSize = minOf(maxWidth * 0.36f, maxHeight - 42.dp, 172.dp).coerceAtLeast(36.dp)
        val artSize = lerp(44.dp, targetSize, fraction)
        val coverOpacity = if (square) ((fraction - 0.28f) / 0.72f).coerceIn(0f, 1f) else 0f
        if (coverOpacity > 0f) {
            Box(Modifier.fillMaxSize().alpha(coverOpacity), contentAlignment = Alignment.Center) {
                if (cover != null) {
                    Image(cover, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                } else {
                    Box(Modifier.matchParentSize().background(Brush.linearGradient(listOf(
                        state.meshColors.firstOrNull() ?: tokens.accent, tokens.cardBg,
                    ))))
                    Icon(Icons.Rounded.MusicNote, null, tint = tokens.textPrimary, modifier = Modifier.size(36.dp))
                }
            }
        }
        if (coverOpacity < 1f) Box(
            Modifier.align(Alignment.CenterStart).padding(start = inset).alpha(1f - coverOpacity)
                .size(artSize).clip(RoundedCornerShape(lerp(12.dp, 18.dp, fraction)))
                .background(tokens.glassStrongFill),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.MusicNote, null, tint = tokens.accent, modifier = Modifier.size(30.dp))
            if (cover != null) Image(cover, track.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        if (fraction < 0.45f) {
            Row(
                modifier = Modifier.fillMaxSize().alpha(1f - fraction / 0.45f)
                    .padding(start = 66.dp, end = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f)) {
                    Text(track.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.15).sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = if (lowPower) Modifier else Modifier.basicMarquee())
                    Text(track.artist.ifBlank { "Mooziac" }, color = tokens.textSecondary, fontSize = 12.sp,
                        fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                PlayPauseButton(state.showsPause, tokens.accent, player::togglePlayPause,
                    enabled = !moving && !state.isLoading, loading = state.showsLoadingRing)
                SkipTrackButton(forward = true, tokens.controlTint, player::skipNext, enabled = !moving)
            }
        }
        if (square && fraction > 0.55f) {
            val opacity = ((fraction - 0.55f) / 0.45f).coerceIn(0f, 1f)
            val panelHeight = maxHeight
            Box(Modifier.fillMaxSize().alpha(opacity)) {
                Row(
                    modifier = Modifier.align(Alignment.BottomCenter)
                        .padding(horizontal = 8.dp, vertical = 17.dp)
                        .fillMaxWidth().height(if (panelHeight < 128.dp) 34.dp else 42.dp)
                        .background(Color(0x80131720), CircleShape),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SkipTrackButton(forward = false, Color.White, player::skipPrevious,
                        Modifier.weight(1f), iconSize = 23.dp, enabled = !moving)
                    PlayPauseButton(state.showsPause, Color.White, player::togglePlayPause,
                        Modifier.weight(1f), enabled = !moving && !state.isLoading, loading = state.showsLoadingRing)
                    SkipTrackButton(forward = true, Color.White, player::skipNext,
                        Modifier.weight(1f), iconSize = 23.dp, enabled = !moving)
                }
                val clock = player.state.collectAsState()
                Canvas(Modifier.align(Alignment.BottomCenter).padding(horizontal = 15.dp, vertical = 10.dp)
                    .fillMaxWidth().height(3.dp)) {
                    val ratio = if (state.durationMs > 0L) (clock.value.positionMs.toFloat() / state.durationMs).coerceIn(0f, 1f) else 0f
                    drawLine(Color.White.copy(0.33f), Offset(0f, center.y), Offset(size.width, center.y), size.height, StrokeCap.Round)
                    if (ratio > 0f) drawLine(Color.White, Offset(0f, center.y), Offset(size.width * ratio, center.y), size.height, StrokeCap.Round)
                }
            }
        }
    }
}
