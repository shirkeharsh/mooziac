package app.mooziac.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.HomeVideoQuality
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.mooziac.core.data.ProgressBarStyle
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.player.PlayPauseButton
import app.mooziac.ui.player.ProgressTrack
import app.mooziac.ui.player.SkipTrackButton
import app.mooziac.ui.player.seekGestures
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.isDeviceGlassCapable
import app.mooziac.ui.theme.liquidGlass
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import kotlinx.coroutines.delay
import kotlin.math.abs

internal enum class DockSwipe { Next, Previous, Expand, Restore }

// Ignore small movements and ambiguous diagonal drags, even when released at speed.
internal fun dockSwipe(x: Float, y: Float, threshold: Float): DockSwipe? = when {
    abs(x) >= threshold && abs(x) > 1.2f * abs(y) -> if (x < 0) DockSwipe.Next else DockSwipe.Previous
    abs(y) >= threshold && abs(y) > 1.2f * abs(x) -> if (y < 0) DockSwipe.Expand else DockSwipe.Restore
    else -> null
}

@Composable
internal fun DockedPlayerFrame(
    player: MooziacPlayerCoordinator,
    state: PlayerUiState,
    active: Boolean,
    expand: () -> Unit,
    openOptions: () -> Unit,
    restore: () -> Unit,
    videoSelected: Boolean,
    videoQuality: HomeVideoQuality = HomeVideoQuality.AUTO,
    onSelectVideoQuality: ((HomeVideoQuality) -> Unit)? = null,
    onEnterFullscreen: (() -> Unit)? = null,
    switchMode: (() -> Unit)?,
    content: @Composable () -> Unit,
) {
    val track = state.currentTrack ?: return
    val lowPower = LocalLowPower.current
    val controls = remember(active) { MutableTransitionState(false) }
    var showQualityMenu by remember(active) { mutableStateOf(false) }
    val accessibility = LocalAccessibilityManager.current
    var touching by remember(active) { mutableStateOf(false) }
    LaunchedEffect(controls.targetState, touching, showQualityMenu) {
        if (controls.targetState && !touching && !showQualityMenu) {
            delay(accessibility?.calculateRecommendedTimeoutMillis(2_000L, containsControls = true) ?: 2_000L)
            controls.targetState = false
        }
    }
    val backdrop = if ((controls.currentState || controls.targetState) && isDeviceGlassCapable()) {
        rememberLayerBackdrop()
    } else null
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.matchParentSize().then(if (backdrop != null) Modifier.layerBackdrop(backdrop) else Modifier)) {
            content()
        }
        if (!active) return@Box
        // The transport and seek bar are siblings above this surface. A touch on them
        // never reaches the track or tab swipe handlers underneath.
        val haptics = rememberMooziacHaptics()
        val options by rememberUpdatedState(openOptions)
        val open by rememberUpdatedState(expand)
        val undock by rememberUpdatedState(restore)
        Box(Modifier.matchParentSize()
            .semantics {
                onClick(if (controls.targetState) "Hide controls" else "Show controls") {
                    controls.targetState = !controls.targetState
                    true
                }
                onLongClick("More options") { options(); true }
                customActions = listOf(
                    CustomAccessibilityAction(if (state.isPlaying) "Pause" else "Play") { player.togglePlayPause(); true },
                    CustomAccessibilityAction("Previous song") { player.skipToPreviousTrack() },
                    CustomAccessibilityAction("Next song") { player.skipNext(); true },
                    CustomAccessibilityAction("Open Now Playing") { open(); true },
                    CustomAccessibilityAction("Restore floating player") { undock(); true },
                )
            }
            .pointerInput(track.id) {
                detectTapGestures(
                    onTap = { controls.targetState = !controls.targetState },
                    onDoubleTap = { player.togglePlayPause() },
                    onLongPress = { haptics.longPress(); options() },
                )
            }
            .pointerInput(track.id) {
                val threshold = 32.dp.toPx()
                var travel = Offset.Zero
                detectDragGestures(
                    onDragStart = { travel = Offset.Zero },
                    onDragEnd = {
                        when (dockSwipe(travel.x, travel.y, threshold)) {
                            DockSwipe.Next -> player.skipNext()
                            DockSwipe.Previous -> player.skipToPreviousTrack()
                            DockSwipe.Expand -> open()
                            DockSwipe.Restore -> undock()
                            null -> Unit
                        }
                    },
                ) { change, delta ->
                    change.consume()
                    travel += delta
                }
            })
        if (controls.targetState) {
            val ink = LocalMooziacTokens.current.textPrimary
            Column(
                Modifier.align(Alignment.BottomCenter)
                    .padding(horizontal = 12.dp, vertical = 6.dp).widthIn(max = 304.dp)
                    .liquidGlass(backdrop, RoundedCornerShape(20.dp), tintAlpha = 0.52f, elevation = 0.dp)
                    .pointerInput(Unit) {
                        // Keep controls visible for the whole scrub, including a stationary hold.
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                            touching = true
                            try {
                                while (awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed }) Unit
                            } finally {
                                touching = false
                            }
                        }
                    }.padding(horizontal = 8.dp, vertical = 2.dp),
            ) {
                Row(Modifier.fillMaxWidth().height(38.dp), horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically) {
                    SkipTrackButton(forward = false, ink, { player.skipToPreviousTrack() }, Modifier.weight(1f), iconSize = 18.dp, animate = false)
                    PlayPauseButton(state.showsPause, ink, player::togglePlayPause, Modifier.weight(1f),
                        iconSize = 23.dp, enabled = !state.isLoading, loading = state.showsLoadingRing)
                    SkipTrackButton(forward = true, ink, player::skipNext, Modifier.weight(1f), iconSize = 18.dp, animate = false)
                    if (switchMode != null) {
                        IconButton(onClick = { haptics.tab(); switchMode() }, modifier = Modifier.weight(1f).size(34.dp)) {
                            Icon(if (videoSelected) Icons.Rounded.FormatQuote else Icons.Rounded.Videocam,
                                if (videoSelected) "Show lyrics" else "Show music video",
                                tint = ink, modifier = Modifier.size(18.dp))
                        }
                    }
                    if (onEnterFullscreen != null && videoSelected && switchMode != null) {
                        IconButton(onClick = { haptics.click(); onEnterFullscreen() }, modifier = Modifier.weight(1f).size(34.dp)) {
                            Icon(Icons.Rounded.Fullscreen, "Fullscreen video", tint = ink, modifier = Modifier.size(19.dp))
                        }
                    }
                    if (onSelectVideoQuality != null && videoSelected && switchMode != null) {
                        val tokens = LocalMooziacTokens.current
                        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.Center) {
                            androidx.compose.material3.TextButton(
                                onClick = { haptics.click(); showQualityMenu = true },
                                contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp),
                                modifier = Modifier.height(28.dp),
                            ) {
                                Text(
                                    text = videoQuality.shortLabel,
                                    color = ink,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    softWrap = false,
                                )
                            }
                            DropdownMenu(
                                expanded = showQualityMenu,
                                onDismissRequest = { showQualityMenu = false },
                                containerColor = tokens.dialogSurface,
                            ) {
                                HomeVideoQuality.entries.forEach { q ->
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                text = if (q == videoQuality) "✓ ${q.label}" else q.label,
                                                color = if (q == videoQuality) tokens.accent else tokens.textPrimary,
                                                fontWeight = if (q == videoQuality) FontWeight.Bold else FontWeight.Normal,
                                            )
                                        },
                                        onClick = {
                                            showQualityMenu = false
                                            onSelectVideoQuality(q)
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
                if (state.isLoading) {
                    Spacer(Modifier.height(24.dp))
                } else if (state.durationMs > 0) {
                    DockedSeekBar(player, track.id, state.durationMs)
                }
            }
        }
    }
}

@Composable
private fun DockedSeekBar(player: MooziacPlayerCoordinator, trackId: String, durationMs: Long) {
    val progress by player.state.collectAsState()
    val ink = LocalMooziacTokens.current.textPrimary
    val style = ProgressBarStyle.MINIMAL
    var scrub by remember(trackId) { mutableStateOf<Float?>(null) }
    val fraction = scrub ?: (progress.positionMs.toFloat() / durationMs).coerceIn(0f, 1f)
    ProgressTrack(
        style, fraction, ink, ink, ink,
        Modifier.fillMaxWidth().height(24.dp).seekGestures(
            trackId, fraction, onScrub = { scrub = it },
            onSeek = { player.seekTo((durationMs * it).toLong()) }, railStyle = style,
        ),
    )
}
