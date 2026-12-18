package app.mooziac.ui.chrome

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource
import app.mooziac.R
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.LocalPageLiquidState
import app.mooziac.ui.theme.frostedNavigationGlass
import app.mooziac.ui.theme.isDeviceGlassCapable
import app.mooziac.ui.theme.liquidBubbleHighlight
import app.mooziac.ui.theme.liquidGlass
import io.github.fletchmckee.liquid.liquefiable
import io.github.fletchmckee.liquid.liquid
import io.github.fletchmckee.liquid.rememberLiquidState
import androidx.compose.runtime.withFrameNanos
import kotlin.math.abs
import kotlin.math.roundToInt

enum class MooziacTab(val label: String, val icon: ImageVector? = null) {
    BROWSE("Home", Icons.Rounded.Home),
    LIBRARY("Library", Icons.Rounded.LibraryMusic),
    HOME("For You"),
    JAM("Lounge", Icons.Rounded.Group),
    SEARCH("Search", Icons.Rounded.Search),
}

@Composable
fun FloatingGlassNavBar(
    selectedTab: MooziacTab,
    onSelectTab: (MooziacTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val pageLiquidState = LocalPageLiquidState.current
    val tokens = LocalMooziacTokens.current
    val glassCapable = isDeviceGlassCapable()
    val mainTabs = MooziacTab.entries
    val panelModifier = modifier.fillMaxWidth().padding(horizontal = 12.dp)

    if (glassCapable && pageLiquidState != null) {
        LastWaveSlidingNavPill(
            pageLiquidState = pageLiquidState,
            tabs = mainTabs,
            selectedIndex = mainTabs.indexOf(selectedTab),
            onSelectTab = onSelectTab,
            modifier = panelModifier,
        )
    } else {
        // Clean fallback for API 26–30 or low-RAM phones
        val haptics = rememberMooziacHaptics()
        Row(
            modifier = panelModifier
                .height(62.dp)
                .liquidGlass(backdrop = null, shape = CircleShape, elevation = 8.dp)
                .padding(horizontal = 6.dp, vertical = 5.dp)
                .selectableGroup(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceEvenly,
        ) {
            mainTabs.forEach { tab ->
                val selected = selectedTab == tab
                val tint by animateColorAsState(
                    targetValue = if (selected) tokens.accent else tokens.textSecondary.copy(alpha = 0.78f),
                    label = "tabTint",
                )
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(52.dp)
                        .clip(CircleShape)
                        .background(if (selected) tokens.glassStrongFill else Color.Transparent)
                        .selectable(
                            selected = selected,
                            role = Role.Tab,
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                        ) { haptics.navigationTab(); onSelectTab(tab) },
                    contentAlignment = Alignment.Center,
                ) {
                    TabGlyph(tab = tab, tint = tint, selected = selected)
                }
            }
        }
    }
}

@Composable
private fun LastWaveSlidingNavPill(
    pageLiquidState: io.github.fletchmckee.liquid.LiquidState,
    tabs: List<MooziacTab>,
    selectedIndex: Int,
    onSelectTab: (MooziacTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val tokens = LocalMooziacTokens.current
    val isDark = !tokens.isLightSurface
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val density = LocalDensity.current
    val count = tabs.size
    val haptics = rememberMooziacHaptics()
    val selectTab by rememberUpdatedState(onSelectTab)
    val start = visualIndex(selectedIndex, count, isRtl)
    val settledPosition = remember(count, isRtl) { Animatable(start) }
    var trailingPosition by remember(count, isRtl) { mutableFloatStateOf(start) }
    var pressed by remember { mutableStateOf(false) }
    var touchPosition by remember { mutableFloatStateOf(Float.NaN) }
    var touchY by remember { mutableFloatStateOf(0f) }
    var releaseGen by remember { mutableIntStateOf(0) }

    val lift by animateFloatAsState(
        targetValue = if (pressed) 1f else 0f,
        animationSpec = spring(dampingRatio = 0.90f, stiffness = 520f),
        label = "navLensLift",
    )

    val currentPosition = {
        if (touchPosition.isFinite()) touchPosition else settledPosition.value
    }

    LaunchedEffect(selectedIndex, pressed, releaseGen, count, isRtl) {
        if (pressed) return@LaunchedEffect
        if (touchPosition.isFinite()) {
            settledPosition.snapTo(touchPosition)
            touchPosition = Float.NaN
        }
        settledPosition.animateTo(
            visualIndex(selectedIndex, count, isRtl),
            spring(dampingRatio = 0.92f, stiffness = 680f),
        )
    }

    // Only the pressed lens stretches. Sample the drag once per frame instead of
    // cancelling and restarting a spring on every pointer event and page change.
    LaunchedEffect(pressed, count, isRtl) {
        if (!pressed) return@LaunchedEffect
        trailingPosition = currentPosition()
        var last = withFrameNanos { it }
        while (pressed) {
            val now = withFrameNanos { it }
            val fraction = ((now - last) / 65_000_000f).coerceIn(0f, 1f)
            trailingPosition += (currentPosition() - trailingPosition) * fraction
            last = now
        }
    }

    val railTint = if (isDark) Color(0xFF111319).copy(alpha = 0.34f) else Color.White.copy(alpha = 0.36f)
    val surfaceColor = if (isDark) Color(0xFF0E1015).copy(alpha = 0.62f) else Color(0xFFEFF2F0).copy(alpha = 0.72f)
    val neutralInk = tokens.textSecondary.copy(alpha = 0.85f)
    val railState = rememberLiquidState()
    val railHeight = 62.dp
    val pressedScale = railHeight.value / (railHeight.value - 8f)

    BoxWithConstraints(
        modifier = modifier
            .height(railHeight)
            .shadow(
                elevation = 8.dp,
                shape = CircleShape,
                clip = false,
                ambientColor = Color.Black.copy(alpha = 0.10f),
                spotColor = Color.Black.copy(alpha = 0.16f),
            ),
    ) {
        val tabWidth = (maxWidth - 8.dp) / count
        val lensWidth = tabWidth
        val tabPx = with(density) { tabWidth.toPx() }
        val lensPx = with(density) { lensWidth.toPx() }

        // Layer 1: Optical copy recorded into railState (sampled by the floating lens droplet)
        Box(
            modifier = Modifier
                .matchParentSize()
                .clearAndSetSemantics { }
                .clip(CircleShape)
                .captureHeadroom(20.dp)
                .liquefiable(railState)
                .background(tokens.canvasBg)
                .liquid(pageLiquidState) {
                    shape = RoundedCornerShape(0.dp)
                    frost = 0.dp
                    refraction = 0f
                    curve = 0f
                    edge = 0f
                }
                .padding(20.dp),
        ) {
            Box(
                Modifier
                    .matchParentSize()
                    .background(surfaceColor, CircleShape)
                    .frostedNavigationGlass(pageLiquidState, CircleShape, railTint, blurRadius = 1.5.dp),
            )
            NavGlyphRow(
                tabs = tabs,
                selectedIndex = selectedIndex,
                neutral = neutralInk,
                active = tokens.textPrimary,
                captured = true,
                onSelect = {},
                modifier = Modifier.fillMaxSize().padding(4.dp),
            )
        }

        // Layer 2: Frosted glass outer rail
        Box(
            modifier = Modifier
                .matchParentSize()
                .background(surfaceColor, CircleShape)
                .frostedNavigationGlass(pageLiquidState, CircleShape, railTint)
                .liquidBubbleHighlight(isDark = isDark, cornerFraction = 0.5f) { 0.45f },
        )

        // Layer 3: Touch/scrub area + sliding magnifying liquid lens capsule
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(4.dp)
                .selectableGroup()
                .pointerInput(count, isRtl, lensPx, tabPx) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                        val width = size.width
                        val height = size.height
                        val fingerStart = rawPosition(down.position.x, width.toFloat(), count)
                        val visualStart = currentPosition()
                        val drag = TabDrag(visualStart, count, isRtl) { haptics.navigationTab(sliding = true) }
                        val onExistingLens = abs(fingerStart - visualStart) <= lensPx / (2f * tabPx)
                        val grabOffset = if (onExistingLens) visualStart - fingerStart else 0f
                        touchPosition = rubberBand(fingerStart + grabOffset, count)
                        touchY = 0f
                        pressed = true
                        var dragged = false
                        try {
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                val dx = change.position.x - down.position.x
                                val dy = change.position.y - down.position.y
                                if (event.changes.count { it.pressed } > 1 ||
                                    size.width != width || size.height != height || change.isConsumed ||
                                    change.position.y < -24.dp.toPx() || change.position.y > height + 24.dp.toPx()
                                ) {
                                    event.changes.forEach { it.consume() }
                                    break
                                }
                                if (!dragged && abs(dy) > viewConfiguration.touchSlop && abs(dy) >= abs(dx)) {
                                    change.consume()
                                    break
                                }
                                touchPosition = rubberBand(rawPosition(change.position.x, width.toFloat(), count) + grabOffset, count)
                                touchY = (dy / height.coerceAtLeast(1)).coerceIn(-0.2f, 0.2f)
                                if (change.pressed && abs(dx) > viewConfiguration.touchSlop && abs(dx) > abs(dy)) {
                                    dragged = true
                                }
                                if (dragged) {
                                    change.consume()
                                    val dest = drag.moveTo(touchPosition)
                                    if (!change.pressed) selectTab(tabs[dest])
                                }
                                if (!change.pressed) break
                            }
                        } finally {
                            pressed = false
                            touchY = 0f
                            releaseGen++
                        }
                    }
                },
        ) {
            NavGlyphRow(
                tabs = tabs,
                selectedIndex = selectedIndex,
                neutral = neutralInk,
                active = if (pressed) neutralInk else tokens.accent,
                captured = false,
                onSelect = { idx ->
                    haptics.navigationTab()
                    selectTab(tabs[idx])
                },
                modifier = Modifier.fillMaxSize(),
            )

            Box(
                modifier = Modifier
                    .align(AbsoluteAlignment.TopLeft)
                    .absoluteOffset {
                        IntOffset((currentPosition() * tabPx + (tabPx - lensPx) / 2f).roundToInt(), 0)
                    }
                    .width(lensWidth)
                    .fillMaxHeight()
                    .graphicsLayer {
                        val amount = lift.coerceIn(0f, 1f)
                        val flow = if (pressed) ((currentPosition() - trailingPosition) * 2f).coerceIn(-1f, 1f) else 0f
                        scaleX = 1f + amount * (pressedScale - 1f + 0.012f * abs(flow))
                        scaleY = scaleX
                        translationY = (-1.dp.toPx() + touchY * 4.dp.toPx()) * amount
                        shape = CircleShape
                        clip = false
                        shadowElevation = 1.5.dp.toPx() + 3.5.dp.toPx() * amount
                        ambientShadowColor = Color.Black.copy(alpha = 0.08f)
                        spotShadowColor = Color.Black.copy(alpha = 0.16f)
                    }
                    .liquidBubbleHighlight(isDark = isDark) { 0.28f + 0.72f * lift.coerceIn(0f, 1f) }
                    .liquid(railState) {
                        val amount = lift.coerceIn(0f, 1f)
                        shape = CircleShape
                        frost = 0.dp
                        refraction = 0.08f + 0.37f * amount
                        curve = 0.04f + 0.16f * amount
                        edge = 0.012f + 0.023f * amount
                        dispersion = 0.14f * amount
                        saturation = 1.10f
                        tint = Color.White.copy(alpha = if (isDark) 0.016f else 0.024f)
                    },
            )
        }
    }
}

@Composable
private fun NavGlyphRow(
    tabs: List<MooziacTab>,
    selectedIndex: Int,
    neutral: Color,
    active: Color,
    captured: Boolean,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(modifier = modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        tabs.forEachIndexed { idx, tab ->
            val selected = selectedIndex == idx
            val tint = if (selected) active else neutral
            val selMod = if (captured) {
                Modifier.clearAndSetSemantics { }
            } else {
                Modifier.selectable(
                    selected = selected,
                    onClick = { onSelect(idx) },
                    role = Role.Tab,
                    interactionSource = remember(idx) { MutableInteractionSource() },
                    indication = null,
                )
            }
            Box(
                modifier = Modifier.weight(1f).fillMaxHeight().then(selMod),
                contentAlignment = Alignment.Center,
            ) {
                TabGlyph(tab = tab, tint = tint, selected = selected)
            }
        }
    }
}

@Composable
private fun TabGlyph(tab: MooziacTab, tint: Color, selected: Boolean) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(
            painter = tab.icon?.let { rememberVectorPainter(it) } ?: painterResource(R.drawable.mooziac_menu_mark),
            contentDescription = tab.label,
            tint = tint,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = tab.label,
            color = tint,
            fontSize = 9.5.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            letterSpacing = 0.sp,
            maxLines = 1,
            softWrap = false,
        )
    }
}

private fun Modifier.captureHeadroom(padding: Dp): Modifier = layout { measurable, constraints ->
    val inset = padding.roundToPx()
    val placeable = measurable.measure(Constraints.fixed(constraints.maxWidth + inset * 2, constraints.maxHeight + inset * 2))
    layout(constraints.maxWidth, constraints.maxHeight) { placeable.place(-inset, -inset) }
}

private fun rawPosition(x: Float, width: Float, itemCount: Int): Float =
    if (itemCount <= 1 || width <= 0f || !x.isFinite()) 0f else x / (width / itemCount) - 0.5f

private fun rubberBand(position: Float, itemCount: Int): Float {
    if (itemCount <= 1 || !position.isFinite()) return 0f
    val last = (itemCount - 1).toFloat()
    val limit = 0.18f
    return when {
        position < 0f -> -limit * (1f - 1f / (1f - position / limit))
        position > last -> last + limit * (1f - 1f / (1f + (position - last) / limit))
        else -> position
    }
}

internal class TabDrag(
    startPosition: Float,
    private val count: Int,
    private val isRtl: Boolean,
    private val onTick: () -> Unit,
) {
    private var index = tabIndexFromPos(startPosition)

    fun moveTo(position: Float): Int {
        val next = tabIndexFromPos(position)
        if (next != index) {
            index = next
            onTick()
        }
        return index
    }

    private fun tabIndexFromPos(position: Float): Int {
        if (count <= 1) return 0
        val physical = if (position.isFinite()) position.roundToInt().coerceIn(0, count - 1) else 0
        return if (isRtl) count - 1 - physical else physical
    }
}

internal fun visualIndex(index: Int, count: Int, isRtl: Boolean): Float {
    if (count <= 1) return 0f
    val position = index.coerceIn(0, count - 1)
    return (if (isRtl) count - 1 - position else position).toFloat()
}
