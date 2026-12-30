package app.mooziac.ui.screens

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.LocalCafe
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import app.mooziac.R
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.lifecycle.repeatOnLifecycle
import androidx.palette.graphics.Palette
import app.mooziac.AppGraph
import app.mooziac.core.data.*
import app.mooziac.core.sync.SyncGroup
import app.mooziac.core.youtube.PreviewHistory
import app.mooziac.core.youtube.freshFirst
import app.mooziac.core.youtube.nextUnseenVideo
import app.mooziac.core.youtube.rotatingPick
import app.mooziac.core.youtube.uniqueMusicRows
import app.mooziac.core.youtube.YouTubeFeedState
import app.mooziac.core.youtube.HomeVideo
import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.pages.HomePage
import app.mooziac.ui.chrome.MiniPlayerDock
import app.mooziac.ui.chrome.WidgetCorner
import app.mooziac.ui.chrome.YouTubePlayLogo
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.isDeviceGlassCapable
import app.mooziac.ui.theme.liquidGlass
import coil3.SingletonImageLoader
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import java.time.LocalDateTime
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal data class HomeHeading(val title: String, val link: String? = null)

internal fun homeHeading(time: LocalDateTime, context: android.content.Context? = null): HomeHeading {
    val greeting = when (time.hour) {
        in 5..11 -> context?.getString(R.string.good_morning) ?: "Good morning"
        in 12..16 -> context?.getString(R.string.good_afternoon) ?: "Good afternoon"
        in 17..21 -> context?.getString(R.string.good_evening) ?: "Good evening"
        else -> context?.getString(R.string.good_night) ?: "Good night"
    }
    // A date-based rotation keeps the title stable across recompositions and tab changes.
    val slot = time.dayOfYear + time.toLocalTime().toSecondOfDay() / 30
    return when (slot % 2) {
        0 -> HomeHeading("Mooziac")
        else -> HomeHeading(greeting)
    }
}

@Composable
private fun HomeTitle(
    playback: app.mooziac.core.playback.PlayerUiState,
    media: app.mooziac.core.data.MediaOptions,
    onExpandPlayer: () -> Unit,
    onOpenReplay: () -> Unit,
    modifier: Modifier,
) {
    val context = LocalContext.current
    val lowPower = LocalLowPower.current
    val replayBadgeState by app.mooziac.ui.replay.ReplayCacheManager.badgeState.collectAsState()
    var heading by remember(context) { mutableStateOf(homeHeading(LocalDateTime.now(), context)) }
    val track = playback.currentTrack
    val showLive = track != null
    LaunchedEffect(showLive, context) {
        if (showLive) return@LaunchedEffect
        while (true) {
            val now = LocalDateTime.now()
            heading = homeHeading(now, context)
            delay((30L - now.second % 30) * 1000L - now.nano / 1_000_000L)
        }
    }
    val uriHandler = LocalUriHandler.current
    val tokens = LocalMooziacTokens.current
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        app.mooziac.ui.replay.ReplayGiftHeaderBadge(
            state = replayBadgeState,
            reduceMotion = lowPower,
            onOpenReplay = onOpenReplay,
            size = 32.dp,
        )
        Crossfade(
            targetState = showLive,
            modifier = Modifier.weight(1f),
            label = "Home header state",
        ) { hasTrack ->
            if (hasTrack && track != null) {
                val statusText = when {
                    playback.isLoading -> stringResource(R.string.loading)
                    playback.isPlaying -> stringResource(R.string.now_playing)
                    else -> stringResource(R.string.paused)
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .clickable { onExpandPlayer() }
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = statusText,
                            color = tokens.accent,
                            fontSize = 10.5.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                        )
                        Text(
                            text = track.title + if (track.artist.isNotBlank()) " · ${track.artist}" else "",
                            color = tokens.textPrimary,
                            fontFamily = AppDisplayFontFamily,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = heading.title,
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        autoSize = TextAutoSize.StepBased(minFontSize = 15.sp, maxFontSize = 24.sp),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.5).sp,
                        modifier = Modifier.weight(1f),
                    )
                    if (replayBadgeState != app.mooziac.ui.replay.ReplayBadgeState.HIDDEN) {
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .background(tokens.accent.copy(alpha = 0.16f))
                                .border(1.dp, tokens.accent.copy(alpha = 0.45f), RoundedCornerShape(50))
                                .clickable { onOpenReplay() }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = "Replay '${app.mooziac.ui.replay.ReplayCacheManager.currentYear().toString().takeLast(2)}",
                                color = tokens.accent,
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 1,
                            )
                        }
                    }
                    IconButton(
                        onClick = {
                            runCatching { uriHandler.openUri(CoffeeUrl) }.onFailure {
                                android.widget.Toast.makeText(context, "Couldn’t open the link", android.widget.Toast.LENGTH_SHORT).show()
                            }
                        },
                        modifier = Modifier.size(32.dp),
                    ) {
                        MinimalMugIcon(tint = tokens.textSecondary, modifier = Modifier.size(18.dp))
                    }
                    IconButton(
                        onClick = {
                            runCatching { uriHandler.openUri(ProjectUrl) }.onFailure {
                                android.widget.Toast.makeText(context, "Couldn’t open the link", android.widget.Toast.LENGTH_SHORT).show()
                            }
                        },
                        modifier = Modifier.size(32.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Star,
                            contentDescription = "Star on GitHub",
                            tint = tokens.textSecondary,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MinimalMugIcon(tint: Color, modifier: Modifier = Modifier) {
    androidx.compose.foundation.Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stroke = w * 0.11f
        // Cup body (no saucer line underneath)
        val cupLeft = w * 0.18f
        val cupTop = h * 0.24f
        val cupWidth = w * 0.50f
        val cupHeight = h * 0.56f
        val cupPath = androidx.compose.ui.graphics.Path().apply {
            moveTo(cupLeft, cupTop)
            lineTo(cupLeft, cupTop + cupHeight * 0.68f)
            quadraticTo(cupLeft, cupTop + cupHeight, cupLeft + cupWidth * 0.34f, cupTop + cupHeight)
            lineTo(cupLeft + cupWidth * 0.66f, cupTop + cupHeight)
            quadraticTo(cupLeft + cupWidth, cupTop + cupHeight, cupLeft + cupWidth, cupTop + cupHeight * 0.68f)
            lineTo(cupLeft + cupWidth, cupTop)
            close()
        }
        drawPath(
            path = cupPath,
            color = tint,
            style = androidx.compose.ui.graphics.drawscope.Stroke(
                width = stroke,
                cap = androidx.compose.ui.graphics.StrokeCap.Round,
                join = androidx.compose.ui.graphics.StrokeJoin.Round,
            ),
        )
        // Handle
        val handlePath = androidx.compose.ui.graphics.Path().apply {
            moveTo(cupLeft + cupWidth, cupTop + cupHeight * 0.18f)
            lineTo(cupLeft + cupWidth + w * 0.12f, cupTop + cupHeight * 0.18f)
            quadraticTo(
                cupLeft + cupWidth + w * 0.19f,
                cupTop + cupHeight * 0.18f,
                cupLeft + cupWidth + w * 0.19f,
                cupTop + cupHeight * 0.38f,
            )
            quadraticTo(
                cupLeft + cupWidth + w * 0.19f,
                cupTop + cupHeight * 0.58f,
                cupLeft + cupWidth,
                cupTop + cupHeight * 0.58f,
            )
        }
        drawPath(
            path = handlePath,
            color = tint,
            style = androidx.compose.ui.graphics.drawscope.Stroke(
                width = stroke,
                cap = androidx.compose.ui.graphics.StrokeCap.Round,
                join = androidx.compose.ui.graphics.StrokeJoin.Round,
            ),
        )
    }
}

// Width and height exclude the toolbar and the gap between the two cards.
internal fun homeMusicSize(width: Dp, height: Dp, wide: Boolean, dockFraction: Float): DpSize {
    val normal = if (wide) DpSize(width / 2, height) else DpSize(width, height / 2)
    // Keep the queue usable on short screens and fit the picture without stretching it.
    val maxWidth = if (wide) width - minOf(224.dp, width / 2) else width
    val maxHeight = if (wide) height else height - minOf(136.dp, height / 2)
    val pictureWidth = minOf(maxWidth, maxHeight * (16f / 9f))
    return lerp(normal, DpSize(pictureWidth, pictureWidth * (9f / 16f)), dockFraction)
}

@Composable
internal fun HomeScreen(
    graph: AppGraph,
    floating: Boolean,
    selected: Boolean,
    active: Boolean,
    onOpenSettings: () -> Unit,
    onExplore: () -> Unit,
    onOpenYouTube: () -> Unit,
    onOpenLounge: () -> Unit,
    onWatch: (YtVideoItem, List<YtVideoItem>, Long) -> Unit,
    dock: MiniPlayerDock,
    playerCover: Painter?,
    onExpandPlayer: () -> Unit,
    onOpenOptions: () -> Unit,
    onOpenReplay: () -> Unit = {},
) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val playback by graph.player.displayState.collectAsState()
    val spaces by graph.spaces.layouts.collectAsState()
    val docked = spaces.adaptive && homePlayerDocked(playback, dock.explore)
    val layout = spaces.layout(docked)
    val pages = remember(layout) { androidx.compose.runtime.mutableStateListOf(0, 0) }
    val hasYouTube = (0..1).any { layout.tile(it).sources.getOrNull(pages[it])?.kind == TileKind.YOUTUBE }
    val network by graph.media.networkChanges.collectAsState(initial = remember { graph.media.homeNetwork() })
    val media by graph.media.options.collectAsState()
    val interactive = active && LocalLifecycleOwner.current.lifecycle.currentStateAsState().value
        .isAtLeast(Lifecycle.State.RESUMED)
    val extra by animateDpAsState(if (floating) 0.dp else 24.dp, tween(if (lowPower) 0 else 280), label = "Home spacing")
    val dockFraction by animateFloatAsState(if (docked) 1f else 0f, tween(if (lowPower) 0 else 320), label = "Home widescreen")
    // Hoist fullscreen video state ABOVE `if (wide)` so rotating to landscape never disposes
    // manualFullscreen or resets requestedOrientation back to portrait when auto-rotate is off.
    val homeActivity = LocalContext.current as? android.app.Activity
    val homeContentResolver = LocalContext.current.contentResolver
    val currentTrackId = playback.currentTrack?.id
    var manualVideoFullscreen by remember(currentTrackId) { mutableStateOf(false) }
    var dismissedLandscapeVideo by remember(currentTrackId) { mutableStateOf(false) }
    var cachedVideoStream by remember(currentTrackId) { mutableStateOf<app.mooziac.core.stream.ResolvedStream?>(null) }
    val isLandscapeNow = androidx.compose.ui.platform.LocalConfiguration.current.let {
        it.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE || it.screenWidthDp > it.screenHeightDp
    }
    LaunchedEffect(isLandscapeNow) {
        if (!isLandscapeNow) dismissedLandscapeVideo = false
    }
    fun isSystemAutoRotateEnabled(): Boolean = runCatching {
        android.provider.Settings.System.getInt(
            homeContentResolver,
            android.provider.Settings.System.ACCELEROMETER_ROTATION,
            0,
        ) == 1
    }.getOrDefault(false)
    var enteredVideoFullscreen by remember { mutableStateOf(false) }
    LaunchedEffect(manualVideoFullscreen) {
        if (manualVideoFullscreen) {
            enteredVideoFullscreen = true
            homeActivity?.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else if (enteredVideoFullscreen) {
            homeActivity?.requestedOrientation = if (isSystemAutoRotateEnabled()) {
                android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            } else {
                android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            }
        }
    }
    DisposableEffect(homeActivity) {
        onDispose {
            homeActivity?.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }
    DisposableEffect(dock, spaces.playback.playerSlot) { onDispose { dock.tile = null } }
    BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 16.dp)) {
        val wide = maxWidth >= 440.dp && maxWidth + 32.dp > maxHeight
        val compact = maxHeight < 640.dp
        val sideAccount = wide && maxHeight < 384.dp
        // Move the free space into the margins without shifting the bottom navigation.
        val gap = if (compact) 8.dp else 14.dp
        val top = if (compact) 0.dp else 10.dp
        val gaps = if (wide) 1 else 2
        val margin = if (sideAccount) extra * 1.5f else extra
        val spacing = if (sideAccount) 0.dp else extra / gaps
        Column(Modifier.fillMaxSize().padding(top = top + margin, bottom = 156.dp - margin - spacing * gaps),
            verticalArrangement = Arrangement.spacedBy(gap + spacing)) {
            val actions: @Composable () -> Unit = {
                if (!hasYouTube && media.showHeaderYouTube) {
                    HomeAction(onOpenYouTube) {
                        YouTubePlayLogo(22, 16, Modifier.semantics { contentDescription = "Open YouTube" })
                    }
                }
                Box(
                    Modifier.onGloballyPositioned {
                        app.mooziac.ui.onboarding.tourAccountAnchor = Rect(
                            it.positionInRoot(),
                            Size(it.size.width.toFloat(), it.size.height.toFloat()),
                        )
                    },
                ) {
                    HomeAction(onOpenSettings) {
                        app.mooziac.ui.chrome.AccountAvatarIcon(graph = graph, tint = tokens.textPrimary, iconSize = 22.dp, avatarSize = 32.dp)
                    }
                }
            }
            if (!sideAccount) {
                Row(Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    HomeTitle(playback = playback, media = media, onExpandPlayer = onExpandPlayer, onOpenReplay = onOpenReplay, modifier = Modifier.weight(1f))
                    actions()
                }
            }
            val slot: @Composable (Int, Modifier) -> Unit = { index, modifier ->
                val anchor = if (spaces.playback.playerSlot != index) modifier else modifier.onGloballyPositioned {
                    dock.tile = Rect(it.positionInRoot(), Size(it.size.width.toFloat(), it.size.height.toFloat()))
                }
                val tile = layout.tile(index)
                SpaceSlot(tile, anchor, interactive, pages[index], { pages[index] = it }) { source, visible ->
                    val autoplay = visible && media.homeAutoplay && tile.autoplay.enabled(network.wifi, media.dataSaver, lowPower)
                    val quality = media.thumbnailFor(network, lowPower)
                    val height = media.homeVideo.targetHeight(network.metered, network.downstreamKbps, media.dataSaver, lowPower)
                    when (source.kind) {
                        TileKind.SPEED_DIAL -> MusicWidget(graph, onExplore, selected, visible)
                        TileKind.YOUTUBE -> VideoWidget(graph, selected, visible, onOpenYouTube, onWatch,
                            Modifier.fillMaxSize(), autoplay, quality, height)
                        TileKind.PLAYER -> DockedMusicCard(
                            graph = graph,
                            cover = playerCover,
                            active = visible,
                            expand = onExpandPlayer,
                            openOptions = onOpenOptions,
                            allowVideo = autoplay,
                            manualFullscreen = manualVideoFullscreen,
                            dismissedLandscape = dismissedLandscapeVideo,
                            cachedStream = cachedVideoStream,
                            onStreamResolved = { cachedVideoStream = it },
                            onEnterFullscreen = {
                                dismissedLandscapeVideo = false
                                manualVideoFullscreen = true
                            },
                            onExitFullscreen = {
                                manualVideoFullscreen = false
                                dismissedLandscapeVideo = true
                            },
                            restore = { dock.start(false, animate = !lowPower) },
                        )
                        TileKind.COMPANION -> PlaybackCompanion(graph, playback, onOpenLounge, onExplore)
                        TileKind.QUEUE -> QueueCard(graph, playback, onExplore)
                        TileKind.LOUNGE -> SpaceLounge(graph, onOpenLounge)
                        TileKind.LYRICS -> if (playback.currentTrack != null && !playback.isYouTubePlayback) {
                            Box(Modifier.fillMaxSize().clickable(onClick = onExpandPlayer)) {
                                DockedLyrics(graph.player, playback, playerCover, visible)
                            }
                        } else EmptySpace(stringResource(R.string.play_music_for_lyrics), onExplore)
                        else -> CollectionTile(graph, source, visible, autoplay, quality, height)
                    }
                }
            }
            fun firstSize(width: Dp, height: Dp, wide: Boolean): DpSize = lerp(
                spaces.normal.firstSize(width, height, wide),
                spaces.playback.firstSize(width, height, wide), dockFraction,
            )
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                if (wide) {
                    val gutter = if (sideAccount) 10.dp else 18.dp
                    val accountSpace = if (sideAccount) 42.dp + gutter else 0.dp
                    val width = (maxWidth - gutter - accountSpace).coerceAtLeast(0.dp)
                    val cardSize = firstSize(width, maxHeight, true)
                    Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(gutter)) {
                        if (sideAccount) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) { actions() }
                        }
                        slot(0, Modifier.size(cardSize))
                        slot(1, Modifier.weight(1f).fillMaxHeight())
                    }
                } else {
                    val height = (maxHeight - gap - spacing).coerceAtLeast(0.dp)
                    val cardSize = firstSize(maxWidth, height, false)
                    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(gap + spacing)) {
                        slot(0, Modifier.size(cardSize))
                        slot(1, Modifier.weight(1f).fillMaxWidth())
                    }
                }
            }
        }
    }
}

@Composable
private fun HomeAction(onClick: () -> Unit, content: @Composable () -> Unit) {
    Box(
        Modifier.size(42.dp).liquidGlass(LocalLayerBackdrop.current, CircleShape, interactive = true)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
private fun WidgetStack(pager: PagerState, key: ((Int) -> Any)? = null, content: @Composable (Int) -> Unit) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val shape = RoundedCornerShape(WidgetCorner)
    VerticalPager(
        state = pager, key = key, overscrollEffect = null, beyondViewportPageCount = if (lowPower) 0 else 1,
        modifier = Modifier.fillMaxSize().clip(shape).background(tokens.glassFill).border(1.dp, tokens.glassBorder, shape),
    ) { page ->
        Box(Modifier.fillMaxSize().graphicsLayer {
            if (!lowPower) {
                val offset = (pager.currentPage - page + pager.currentPageOffsetFraction).coerceIn(-1f, 1f)
                val distance = kotlin.math.abs(offset)
                rotationX = offset * 12f
                cameraDistance = 24f * density
                scaleX = 1f - 0.075f * distance
                scaleY = scaleX
                alpha = 1f - 0.45f * distance
            }
        }.clip(shape)) { content(page) }
    }
}

internal data class MusicPick(val item: YTItem, val section: HomePage.Section) {
    val key: String get() = "${item::class.simpleName}:${item.id}"
}

internal fun freshPickIndex(picks: List<MusicPick>, current: Int, seen: (String) -> Boolean): Int {
    if (picks.isEmpty()) return 0
    val start = current.coerceIn(picks.indices)
    for (offset in picks.indices) {
        val index = (start + offset) % picks.size
        if (!seen(picks[index].key)) return index
    }
    return (start + 1) % picks.size
}

private val playbackShelves = setOf("recently played", "history", "listen again", "your history", "play it again")

internal fun musicPicks(
    sections: List<HomePage.Section>,
    exclude: List<MooziacTrack> = emptyList(),
    related: HomePage.Section? = null,
): List<MusicPick> {
    val shelves = sections.filterNot { it.title.trim().lowercase() in playbackShelves }
    val rows = uniqueMusicRows(shelves + listOfNotNull(related), exclude)
    val seen = HashSet<Pair<kotlin.reflect.KClass<out YTItem>, String>>()
    val personal = mutableListOf<MusicPick>()
    val similar = mutableListOf<MusicPick>()
    for ((source, items) in rows) {
        val section = source.copy(items = items)
        val destination = if (source === related) similar else personal
        for (item in items) {
            if (item is BrowseItem || item.title.isBlank() || item.id.isBlank()) continue
            if (seen.add(item::class to item.id)) destination.add(MusicPick(item, section))
        }
    }
    // Preserve YouTube's order within each list, starting with its personalized Home pick.
    return buildList {
        for (index in 0 until maxOf(personal.size, similar.size)) {
            personal.getOrNull(index)?.let { add(it) }
            similar.getOrNull(index)?.let { add(it) }
        }
    }
}

internal const val SpeedDialSize = 9

/**
 * The nine tiles for the Home grid. YouTube Music already personalises a "Speed dial" shelf on its
 * home feed, so that shelf wins when the feed has it; any missing tiles (or the whole grid, when the
 * account/region has no such shelf) are filled from [picks], which keep YouTube's own ordering.
 */
internal fun speedDial(sections: List<HomePage.Section>, picks: List<MusicPick>): List<MusicPick> {
    val shelf = sections.firstOrNull { it.title.trim().equals("speed dial", ignoreCase = true) }
    val own = shelf?.let { source ->
        source.items.filter { it !is BrowseItem && it.title.isNotBlank() && it.id.isNotBlank() }
            .distinctBy { it::class to it.id }.take(SpeedDialSize).map { MusicPick(it, source) }
    }.orEmpty()
    val taken = own.mapTo(HashSet()) { it.key }
    return (own + picks.filter { it.key !in taken }).take(SpeedDialSize)
}

// Only record the settled, laid-out page. Adjacent preloaded pages are still unseen.
@Composable
private fun RecordPreview(pager: PagerState, active: Boolean, history: PreviewHistory) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(pager, active, lifecycle, history) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            snapshotFlow {
                if (pager.isScrollInProgress) null else
                    pager.layoutInfo.visiblePagesInfo.firstOrNull { it.index == pager.settledPage }?.key as? String
            }.collect { id -> if (id != null && id != "loading") history.record(id) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MusicWidget(graph: AppGraph, explore: () -> Unit, selected: Boolean, active: Boolean) {
    val home = graph.musicHome
    val playback by graph.player.displayState.collectAsState()
    val signedIn by graph.prefs.googleSignedInFlow.collectAsState()
    val revision by graph.db.libraryRevision.collectAsState()
    val current = playback.currentTrack?.takeUnless { playback.isYouTubePlayback }
    val generation by home.generation
    val sync by graph.accountSync.state.collectAsState()
    var recent by remember(signedIn) { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    var favorites by remember(signedIn) { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    LaunchedEffect(active, revision, signedIn, sync.revision, sync.groups) {
        if (!active) return@LaunchedEffect
        val (plays, likes) = withContext(Dispatchers.IO) {
            val plays = (graph.db.fetchRecentTracks() + graph.accountSync.read(SyncGroup.MUSIC_HISTORY).take(30))
                .distinctBy { it.id }
            val likes = if (plays.none { !it.isLocal }) {
                graph.db.fetchLikedTracks(limit = 12).ifEmpty { graph.accountSync.read(SyncGroup.LIKES).take(12) }
            } else emptyList()
            plays to likes
        }
        recent = plays
        favorites = likes
    }
    val seed = remember(current, recent, favorites, generation) {
        val seeds = (listOfNotNull(current) + recent + favorites).filterNot { it.isLocal || it.id.isBlank() }
            .distinctBy { it.artist.lowercase() }.take(8)
        rotatingPick(seeds, home.rotationStart + generation)?.id
    }
    var related by remember(signedIn) { mutableStateOf<HomePage.Section?>(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(active, home, signedIn, lifecycle) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                home.ensureLoaded()
                delay(60_000L)
            }
        }
    }
    LaunchedEffect(active, seed, generation, lifecycle) {
        if (active && seed != null) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            delay(450)
            home.suggestionsFor(seed)?.let { related = it }
        }
    }
    val discovery = graph.musicExplore
    val sections = home.page.value?.sections.orEmpty()
    val personalDone = !home.isLoading.value && !home.hasMore.value
    val moreSections = if (personalDone) discovery.page.value?.sections.orEmpty() else emptyList()
    val charts = if (personalDone) discovery.charts.value?.sections.orEmpty() else emptyList()
    val shown = remember(home, selected, generation, signedIn) { home.previews.snapshot() }
    val picks = remember(sections, moreSections, charts, current, recent, related, shown) {
        val sources = sections + moreSections + charts.map { HomePage.Section(it.title, null, null, null, it.items) }
        val ranked = musicPicks(sources, recent + listOfNotNull(current), related)
        val unseen = ranked.filterNot { it.key in shown }
        if (unseen.isEmpty()) freshFirst(ranked, shown) { it.key }
        else unseen.sortedBy { it.item !is SongItem }
    }
    val dial = remember(sections, picks) { speedDial(sections, picks) }
    // Tiles that stayed on screen count as seen, so the next refresh rotates to fresh picks.
    LaunchedEffect(dial, active) {
        if (active && dial.size == SpeedDialSize) {
            delay(1500)
            dial.forEach { home.previews.record(it.key) }
        }
    }
    val nearEnd = picks.size <= 4
    val exhausted = picks.firstOrNull()?.key in shown
    val gridShort = dial.size < SpeedDialSize
    LaunchedEffect(active, nearEnd, exhausted, gridShort, generation, home.page.value?.continuation, personalDone,
        discovery.page.value?.continuation, discovery.charts.value?.continuation) {
        if (!active || (!nearEnd && !exhausted && !gridShort)) return@LaunchedEffect
        if (home.hasMore.value && home.error.value == null) home.loadMore()
        else if (personalDone) {
            discovery.ensureLoaded()
            if (discovery.hasMore.value && discovery.error.value == null) discovery.loadMore()
        }
    }
    val retry: () -> Unit = {
        when {
            home.hasMore.value -> home.loadMore()
            discovery.hasMore.value -> discovery.loadMore()
            else -> {
                home.refresh()
                discovery.refresh()
            }
        }
    }
    PullToRefreshBox(
        isRefreshing = home.isRefreshing.value,
        onRefresh = home::refresh, modifier = Modifier.fillMaxSize(),
    ) {
        if (dial.isEmpty()) {
            FeedPlaceholder(false, home.isLoading.value || home.isLoadingMore.value ||
                (personalDone && (discovery.isLoading.value || discovery.isLoadingMore.value)), explore, retry = retry)
        } else SpeedDialGrid(dial) { pick -> handleExploreClick(graph, pick.item, pick.section.items) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VideoWidget(
    graph: AppGraph, selected: Boolean, active: Boolean, openYouTube: () -> Unit,
    onWatch: (YtVideoItem, List<YtVideoItem>, Long) -> Unit, modifier: Modifier,
    autoplay: Boolean, quality: ThumbnailQuality, previewHeight: Int,
) {
    val feed = graph.ytFeed
    val signedIn by graph.prefs.googleSignedInFlow.collectAsState()
    val preview by feed.homePreview
    val options = graph.videos.options
    val cards = remember(preview, options) { preview.orEmpty().filter { options.allows(it.video) } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val lifecycleState by lifecycle.currentStateAsState()
    val media by graph.media.options.collectAsState()
    val generation by feed.previewGeneration
    val pager = key(generation, signedIn) { rememberPagerState { cards.size.coerceAtLeast(1) } }
    var pressed by remember { mutableStateOf(false) }
    val lowPower = LocalLowPower.current
    var newVisit by remember(selected, signedIn) { mutableStateOf(true) }
    LaunchedEffect(active, signedIn, feed, lifecycle) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                feed.loadHomePreview(newVisit = newVisit)
                newVisit = false
                delay(60_000L)
            }
        }
    }
    RecordPreview(pager, active && !newVisit, feed.previews)
    val cursor by feed.previewCursor
    val nearEnd by remember(pager) { derivedStateOf { pager.settledPage >= pager.pageCount - 4 } }
    LaunchedEffect(active, nearEnd, cursor, generation, feed.previewRefreshing.value) {
        if (active && nearEnd && cursor.hasMore && !feed.previewError.value) feed.moreHomeVideos()
    }
    val context = LocalContext.current
    val settled = pager.settledPage
    val allowPreview = autoplay && lifecycleState == Lifecycle.State.RESUMED && !lowPower &&
        !media.dataSaver && !pager.isScrollInProgress && !feed.previewRefreshing.value
    // Match the visible image request exactly so both disk and decoded image caches are reusable.
    LaunchedEffect(active, lifecycle, lowPower, cards, settled, quality, media.dataSaver) {
        if (!active || lowPower || media.dataSaver || cards.size < 2) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            val loader = SingletonImageLoader.get(context)
            for (ahead in 1..minOf(2, cards.lastIndex - settled)) {
                val video = cards[settled + ahead].video
                launch { loader.execute(previewRequest(context, video, quality)) }
            }
        }
    }

    // Automatic changes dissolve from the previous card. Touch always returns control to the pager.
    var outgoing by remember { mutableStateOf<HomeVideo?>(null) }
    val opacity = remember { Animatable(1f) }
    var previousGeneration by remember(active) { mutableStateOf(generation) }
    var lastVisible by remember(active) { mutableStateOf<HomeVideo?>(null) }
    LaunchedEffect(autoplay, generation, settled, cards) {
        if (!autoplay) return@LaunchedEffect
        if (previousGeneration != generation && !pressed && !lowPower && lastVisible != null) {
            opacity.snapTo(1f)
            outgoing = lastVisible
        }
        previousGeneration = generation
        lastVisible = cards.getOrNull(settled)
    }
    LaunchedEffect(autoplay, lifecycle, lowPower, pressed, settled, cards, cursor, generation) {
        if (autoplay && !pressed && cards.isNotEmpty()) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                delay(8500L)
                if (pager.isScrollInProgress) return@repeatOnLifecycle
                val previous = cards.getOrNull(pager.currentPage) ?: return@repeatOnLifecycle
                val next = nextUnseenVideo(cards, pager.currentPage, feed.previews)
                if (next == null) {
                    if (!cursor.hasMore && !feed.noNewPreviews.value) feed.loadHomePreview(force = true)
                    return@repeatOnLifecycle
                }
                opacity.snapTo(1f)
                outgoing = previous
                pager.scrollToPage(next)
            }
        }
    }
    LaunchedEffect(outgoing, active, lowPower, pressed) {
        if (outgoing == null) return@LaunchedEffect
        if (active && !lowPower && !pressed) opacity.animateTo(0f, tween(480))
        outgoing = null
    }
    val shape = RoundedCornerShape(WidgetCorner)
    Box(modifier.clip(shape).background(LocalMooziacTokens.current.cardBg).pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            pressed = true
            try {
                while (awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed }) Unit
            } finally {
                pressed = false
            }
        }
    }) {
        PullToRefreshBox(
            isRefreshing = feed.previewRefreshing.value && cards.isNotEmpty(),
            onRefresh = { feed.loadHomePreview(force = true) }, modifier = Modifier.fillMaxSize(),
        ) {
            VerticalPager(state = pager, modifier = Modifier.fillMaxSize(), overscrollEffect = null,
                key = { cards.getOrNull(it)?.video?.id ?: it }) { index ->
                val card = cards.getOrNull(index)
                if (card == null) {
                    FeedPlaceholder(true, preview == null || feed.previewRefreshing.value, openYouTube,
                        emptyMessage = if (feed.noNewPreviews.value) stringResource(R.string.no_new_videos) else stringResource(R.string.tap_to_retry)) {
                        feed.loadHomePreview(force = true)
                    }
                    return@VerticalPager
                }
                val offset = remember(pager, index) {
                    { (pager.currentPage - index + pager.currentPageOffsetFraction).coerceIn(-1f, 1f) }
                }
                Box(Modifier.fillMaxSize().graphicsLayer {
                    if (!lowPower) {
                        val depth = kotlin.math.abs(offset())
                        scaleX = 1f - 0.035f * depth
                        scaleY = scaleX
                        alpha = 1f - 0.25f * depth
                    }
                }.clip(shape)) {
                    YouTubePreviewPage(
                        card = card, offset = offset, openYouTube = openYouTube, quality = quality, previewHeight = previewHeight,
                        previewGraph = graph.takeIf { allowPreview && index == settled },
                        onSearch = {
                            feed.requestSearch()
                            openYouTube()
                        },
                        onPlay = { position -> onWatch(card.video, cards.map { it.video }, position) },
                        caughtUp = index == cards.lastIndex && feed.noNewPreviews.value && !cursor.hasMore,
                        retry = feed::retryHomePreview.takeIf { index == cards.lastIndex && feed.previewError.value },
                    )
                }
            }
        }
        outgoing?.let { previous ->
            Box(Modifier.matchParentSize().graphicsLayer { alpha = opacity.value }.clearAndSetSemantics { }) {
                YouTubePreviewPage(previous, offset = { 0f }, quality = quality, previewHeight = previewHeight)
            }
        }
    }
}

/** 3x3 artwork grid. Scrolls vertically only so pull-to-refresh on the parent keeps working. */
@Composable
private fun SpeedDialGrid(picks: List<MusicPick>, onClick: (MusicPick) -> Unit) {
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(WidgetCorner)
    val gap = 6.dp
    // Same frosted container the old stacked card had, so the grid sits inside it.
    BoxWithConstraints(Modifier.fillMaxSize().clip(shape).background(tokens.glassFill).border(1.dp, tokens.glassBorder, shape)) {
        val height = maxHeight
        Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            Column(Modifier.fillMaxWidth().height(height).padding(gap), verticalArrangement = Arrangement.spacedBy(gap)) {
                for (row in 0 until 3) {
                    Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                        for (column in 0 until 3) {
                            SpeedDialTile(picks.getOrNull(row * 3 + column), Modifier.weight(1f).fillMaxHeight(), onClick)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SpeedDialTile(pick: MusicPick?, modifier: Modifier, onClick: (MusicPick) -> Unit) {
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(14.dp)
    Box(modifier.clip(shape).background(tokens.glassFill)
        .then(if (pick == null) Modifier else Modifier.clickable(onClickLabel = "Open ${pick.item.title}") { onClick(pick) })) {
        if (pick == null) return@Box
        val item = pick.item
        AsyncImage(
            ArtworkUrl.highRes(item.thumbnail ?: pick.section.thumbnail, item.id, 360), null,
            Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
        )
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color.Black.copy(0.78f))))
        Text(item.title, color = Color.White, fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 2, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.align(Alignment.BottomStart).padding(horizontal = 8.dp, vertical = 7.dp))
    }
}

@Composable
private fun FeatureCard(
    title: String, subtitle: String, label: String, artwork: String,
    openSource: () -> Unit, onClick: () -> Unit,
    video: Boolean = false, playable: Boolean = true, progress: Float = 0f, retry: (() -> Unit)? = null,
) {
    val tokens = LocalMooziacTokens.current
    val accent = if (video) Color(0xFFFA384B) else tokens.accent
    BoxWithConstraints(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(accent, tokens.canvasBg)))
        .clickable(onClick = onClick)) {
        val tight = maxHeight < 164.dp
        val showSubtitle = maxHeight >= 112.dp
        val inset = if (tight) 12.dp else 18.dp
        val spacious = maxHeight > 224.dp
        Icon(if (video) Icons.Rounded.PlayArrow else Icons.Rounded.GraphicEq, null,
            Modifier.align(Alignment.CenterEnd).size(150.dp), tint = Color.White.copy(0.15f))
        AsyncImage(artwork, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
            listOf(Color.Black.copy(0.32f), Color.Transparent, Color.Black.copy(0.44f), Color.Black.copy(0.92f)))))
        Row(Modifier.align(Alignment.TopStart).padding(start = inset, top = if (tight) 6.dp else 14.dp, end = inset)
            .fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f, fill = false).clip(CircleShape).background(Color.Black.copy(0.54f))
                .clickable(onClickLabel = if (video) "Open YouTube" else "Explore music", onClick = openSource)
                .padding(horizontal = 11.dp, vertical = if (tight) 4.dp else 7.dp),
                horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                if (video) YouTubePlayLogo(21, 15)
                else Icon(Icons.Rounded.GraphicEq, null, Modifier.size(16.dp), tint = Color.White)
                Text(label, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Icon(Icons.Rounded.ChevronRight, null, Modifier.size(14.dp), tint = Color.White)
            }
            if (retry != null) Text("Retry", color = Color.White,
                modifier = Modifier.background(Color.Black.copy(0.7f), CircleShape).clickable(onClick = retry).padding(8.dp))
        }
        Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(horizontal = inset, vertical = inset),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, color = Color.White, fontFamily = AppDisplayFontFamily, fontWeight = FontWeight.Bold,
                    autoSize = TextAutoSize.StepBased(15.sp, if (spacious) 25.sp else 19.sp),
                    maxLines = if (tight) 1 else 2, overflow = TextOverflow.Ellipsis)
                if (subtitle.isNotBlank() && showSubtitle) {
                    Text(subtitle, color = Color.White.copy(0.84f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            Icon(if (playable) Icons.Rounded.PlayArrow else Icons.Rounded.ChevronRight, null,
                Modifier.size(if (tight) 34.dp else 46.dp).background(Color.White.copy(0.93f), CircleShape)
                    .padding(if (tight) 6.dp else 9.dp), tint = Color.Black)
        }
        if (progress > 0) {
            Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(4.dp).background(Color.White.copy(0.3f))) {
                Box(Modifier.fillMaxWidth(progress.coerceIn(0f, 1f)).fillMaxHeight().background(accent))
            }
        }
    }
}

private fun previewRequest(context: android.content.Context, video: YtVideoItem,
    quality: ThumbnailQuality, fallback: Boolean = false): ImageRequest {
    val width = when (quality) {
        ThumbnailQuality.MAXIMUM -> 1920
        ThumbnailQuality.HIGH -> 1280
        else -> 480
    }.coerceAtMost(context.resources.displayMetrics.widthPixels.coerceAtLeast(480))
    val url = if (fallback) video.thumbnailUrl else quality.videoUrl(video.id)
    return ImageRequest.Builder(context).data(url).size(width, width * 9 / 16).allowHardware(false).build()
}

@Composable
private fun YouTubePreviewPage(
    card: HomeVideo,
    offset: () -> Float,
    quality: ThumbnailQuality,
    previewHeight: Int,
    openYouTube: (() -> Unit)? = null,
    caughtUp: Boolean = false,
    previewGraph: AppGraph? = null,
    onSearch: (() -> Unit)? = null,
    onPlay: ((Long) -> Unit)? = null,
    retry: (() -> Unit)? = null,
) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val light = tokens.isLightSurface
    val oled = tokens.pureOledBlack
    val adaptive = !light && !oled && !lowPower
    val video = card.video
    val context = LocalContext.current
    var useFallback by remember(video.id, video.thumbnailUrl, quality) { mutableStateOf(false) }
    val request = remember(context, video.id, video.thumbnailUrl, quality, useFallback) {
        previewRequest(context, video, quality, useFallback)
    }
    var image by remember(request) { mutableStateOf<coil3.Image?>(null) }
    var tint by remember(request) { mutableStateOf(Color.Transparent) }
    LaunchedEffect(image, adaptive) {
        val loaded = image ?: return@LaunchedEffect
        if (adaptive) {
            tint = withContext(Dispatchers.Default) {
                runCatching {
                    val palette = Palette.from(loaded.toBitmap()).resizeBitmapArea(4096).maximumColorCount(8).generate()
                    val swatch = palette.darkVibrantSwatch ?: palette.vibrantSwatch ?: palette.dominantSwatch
                    swatch?.let { Color(it.rgb) } ?: Color.Transparent
                }.getOrDefault(Color.Transparent)
            }
        }
    }
    val backdrop = rememberLayerBackdrop()
    val glass = isDeviceGlassCapable()
    val duration = remember(video.durationText, video.durationSec) {
        video.durationText.ifBlank {
            val sec = video.durationSec
            when {
                sec >= 3600 -> "%d:%02d:%02d".format(sec / 3600, sec / 60 % 60, sec % 60)
                sec > 0 -> "%d:%02d".format(sec / 60, sec % 60)
                else -> ""
            }
        }
    }
    val label = when {
        caughtUp -> "No new videos"
        card.resumeMs > 0L -> "Continue Watching"
        card.subscription -> "New Upload"
        else -> "For You"
    }
    val progress = if (video.durationSec > 0) card.resumeMs / (video.durationSec * 1000f) else 0f
    val ink = if (light) Color.Black else Color.White
    val glassColor = if (light) Color.White else Color.Black
    var position by remember(video.id) { mutableStateOf<(() -> Long)?>(null) }
    val playLabel = if (card.resumeMs > 0L) "Resume video" else "Play video"
    BoxWithConstraints(Modifier.fillMaxSize().then(
        if (onPlay != null) Modifier.clickable(onClickLabel = playLabel) { onPlay(position?.invoke() ?: card.resumeMs) } else Modifier
    )) {
        val tight = maxHeight < 178.dp
        val short = maxHeight < 120.dp
        val narrow = maxWidth < 312.dp
        val inset = if (tight || narrow) 12.dp else 18.dp
        val searchSize = if (tight) 40.dp else 46.dp
        val titleSize = when {
            tight -> 18.sp
            maxHeight < 230.dp -> 21.sp
            else -> 24.sp
        }
        Box(Modifier.matchParentSize().then(if (glass) Modifier.layerBackdrop(backdrop) else Modifier)
            .background(Brush.linearGradient(listOf(tokens.accent, Color.Black)))) {
            AsyncImage(
                model = request, contentDescription = null, contentScale = ContentScale.Crop,
                onSuccess = { image = it.result.image },
                onError = { if (video.thumbnailUrl.isNotBlank()) useFallback = true },
                modifier = Modifier.fillMaxSize().graphicsLayer {
                    // Counter the vertical slide slightly. Scale only in motion to keep the crop filled.
                    val shift = if (lowPower) 0f else offset()
                    translationY = shift * size.height * 0.075f
                    scaleX = 1f + kotlin.math.abs(shift) * 0.16f
                    scaleY = scaleX
                },
            )
            if (previewGraph != null) {
                key(video.id, previewHeight) { SilentHomePreview(previewGraph, video.id, card.resumeMs, previewHeight) { position = it } }
            }
            if (adaptive && tint != Color.Transparent) {
                Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                    listOf(Color.Transparent, tint.copy(alpha = 0.32f)))))
            }
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                0f to Color.Black.copy(alpha = if (oled) 0.40f else 0.24f),
                0.28f to Color.Transparent,
                0.60f to Color.Black.copy(alpha = if (tight) 0.52f else 0.36f),
                1f to Color.Black.copy(alpha = if (oled) 0.98f else 0.88f),
            )))
        }

        Column(Modifier.fillMaxSize().padding(horizontal = inset, vertical = if (tight) 8.dp else 14.dp),
            verticalArrangement = Arrangement.SpaceBetween) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.clip(CircleShape).background(glassColor.copy(alpha = if (light) 0.84f else 0.58f))
                    .then(if (openYouTube != null) Modifier.clickable(onClickLabel = "Open YouTube",
                        onClick = openYouTube) else Modifier)
                    .padding(horizontal = 10.dp, vertical = if (tight) 5.dp else 7.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    YouTubePlayLogo(22, 16, if (narrow || retry != null) {
                        Modifier.semantics { contentDescription = "YouTube" }
                    } else Modifier)
                    if (!narrow && retry == null) Text("YouTube", color = ink, fontWeight = FontWeight.Bold,
                        fontSize = 13.sp, letterSpacing = (-0.35).sp, maxLines = 1)
                }
                if (retry != null) Text("Retry", color = Color.White, fontSize = 12.sp, maxLines = 1,
                    modifier = Modifier.clip(CircleShape).background(Color.Black.copy(0.64f))
                        .clickable(onClick = retry).padding(horizontal = 9.dp, vertical = 6.dp))
                Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                    Text(label, color = ink, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.background(glassColor.copy(alpha = if (light) 0.82f else 0.54f), CircleShape)
                            .padding(horizontal = 11.dp, vertical = if (tight) 5.dp else 7.dp))
                }
            }
            Column(Modifier.weight(1f).fillMaxWidth(), verticalArrangement = Arrangement.Bottom) {
                Row(Modifier.fillMaxWidth().weight(1f, fill = false), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(video.title, color = Color.White, fontFamily = AppDisplayFontFamily,
                            fontWeight = FontWeight.Bold, letterSpacing = (-0.35).sp,
                            autoSize = TextAutoSize.StepBased(14.sp, titleSize),
                            maxLines = if (tight) 1 else 2, overflow = TextOverflow.Ellipsis)
                        if (!short) Row(verticalAlignment = Alignment.CenterVertically) {
                            val secondary = Color.White.copy(0.88f)
                            if (video.channelName.isNotBlank()) Text(video.channelName,
                                modifier = Modifier.weight(1f, fill = false), color = secondary, fontSize = 13.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (duration.isNotBlank()) {
                                if (video.channelName.isNotBlank()) Text("  ·  ", color = secondary, fontSize = 13.sp)
                                Text(duration, color = secondary, fontSize = 13.sp, maxLines = 1)
                            }
                        }
                    }
                    Box(Modifier.size(searchSize).clip(CircleShape)
                        .then(if (onSearch != null) Modifier.clickable(onClickLabel = "Search YouTube", onClick = onSearch) else Modifier)
                        .liquidGlass(
                        backdrop = if (glass) backdrop else null, shape = CircleShape,
                        tintColor = glassColor, tintAlpha = if (light) 0.72f else 0.36f, elevation = 0.dp,
                    ), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Search, "Search YouTube", Modifier.size(searchSize * 0.53f), tint = ink)
                    }
                }
                if (progress > 0f && progress < 1f) {
                    Box(Modifier.padding(top = if (tight) 5.dp else 10.dp).fillMaxWidth().height(3.dp)
                        .clip(CircleShape).background(Color.White.copy(0.26f))) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth(progress).background(Color(0xFFFF0033)))
                    }
                }
            }
        }
    }
}

@Composable
private fun FeedPlaceholder(video: Boolean, loading: Boolean, openSource: () -> Unit,
    emptyMessage: String = "Tap to retry", retry: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(tokens.accent.copy(0.48f), tokens.cardBg)))
        .clickable(enabled = !loading, onClick = retry), contentAlignment = Alignment.Center) {
        Icon(if (video) Icons.Rounded.PlayArrow else Icons.Rounded.GraphicEq, null,
            Modifier.align(Alignment.CenterEnd).size(160.dp), tint = tokens.textPrimary.copy(0.08f))
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(if (video) "Open YouTube" else "Explore music", color = tokens.textPrimary,
                fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clickable(onClick = openSource).padding(10.dp))
            if (loading) CircularProgressIndicator(Modifier.size(20.dp), color = tokens.textPrimary, strokeWidth = 2.dp)
            else Text(emptyMessage, color = tokens.textSecondary, fontSize = 13.sp)
        }
    }
}
