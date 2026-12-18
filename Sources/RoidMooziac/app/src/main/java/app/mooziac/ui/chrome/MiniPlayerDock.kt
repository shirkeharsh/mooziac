package app.mooziac.ui.chrome

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.playback.PlayerUiState
import kotlin.math.sin

internal val WidgetCorner = 28.dp
internal val ExploreCardCorner = 16.dp

// Both anchors use root coordinates, including the system insets and the current list offsets.
internal class MiniPlayerDock(val player: MooziacPlayerCoordinator) {
    var bar: Rect? = null
    var tile by mutableStateOf<Rect?>(null)
    var exploreTile by mutableStateOf<Rect?>(null)
    var exploreRequested by mutableStateOf(false)
    var explore by mutableStateOf(false)
        private set
    var move by mutableStateOf<MiniPlayerMove?>(null)
        private set

    fun start(toTile: Boolean, animate: Boolean = true, inExplore: Boolean = explore) {
        if (move != null || player.state.value.isMiniPlayerDocked == toTile) return
        val fromBar = bar
        explore = inExplore
        val toCard = if (explore) exploreTile else tile
        if (animate && fromBar != null && toCard != null) {
            move = MiniPlayerMove(fromBar, toCard, toTile)
        }
        // Both landing spots stay empty during the animation. Commit the destination
        // now so rotation, a tab change or a cancelled animation cannot lose the player.
        player.setMiniPlayerDocked(toTile)
    }

    fun finish(animation: MiniPlayerMove) {
        if (move == animation) move = null
    }
}

internal class MiniPlayerMove(val bar: Rect, val tile: Rect, val toTile: Boolean) {
    val progress = Animatable(if (toTile) 0f else 1f)
}

@Composable
internal fun MovingMiniPlayer(
    dock: MiniPlayerDock,
    state: PlayerUiState,
    cover: Painter?,
) {
    val motion = dock.move ?: return
    val lowPower = app.mooziac.ui.theme.LocalLowPower.current
    LaunchedEffect(motion, lowPower) {
        if (lowPower) {
            dock.finish(motion)
            return@LaunchedEffect
        }
        try {
            motion.progress.animateTo(
                if (motion.toTile) 1f else 0f,
                spring(dampingRatio = 0.79f, stiffness = 175f, visibilityThreshold = 0.001f),
            )
        } finally {
            dock.finish(motion)
        }
    }
    val t = motion.progress.value
    val p = t.coerceIn(0f, 1f)
    val bulge = sin(p * Math.PI).toFloat()
    val bar = motion.bar
    val tile = if (motion.toTile) (if (dock.explore) dock.exploreTile else dock.tile) ?: motion.tile else motion.tile
    val center = bar.center + (tile.center - bar.center) * t
    // Pull the sides inward and stretch along the direction of travel.
    val width = (bar.width + (tile.width - bar.width) * p) * (1f - 0.13f * bulge)
    val height = (bar.height + (tile.height - bar.height) * p) * (1f + 0.17f * bulge)
    val x = center.x - width / 2f
    val y = center.y - height / 2f
    val density = LocalDensity.current
    MiniPlayerSurface(
        state = state,
        player = dock.player,
        cover = cover,
        fraction = p,
        square = dock.explore,
        moving = true,
        modifier = Modifier
            .graphicsLayer {
                // Reveal the actual lyrics underneath instead of flashing a second set of controls.
                if (!dock.explore) alpha = ((1f - p) * 2f).coerceIn(0f, 1f)
                translationX = x
                translationY = y
            }
            .requiredSize(with(density) { width.toDp() }, with(density) { height.toDp() }),
    )
}
