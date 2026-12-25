package app.mooziac.ui.screens

import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.exponentialDecay
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.snapping.SnapLayoutInfoProvider
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.snapFlingBehavior
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.foundation.shape.RoundedCornerShape
import app.mooziac.ui.chrome.RadioToggle
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.util.lerp
import androidx.compose.ui.zIndex
import androidx.compose.ui.res.stringResource
import app.mooziac.R
import app.mooziac.AppGraph
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.ThumbnailQuality
import app.mooziac.core.data.thumbnailFor
import app.mooziac.core.data.videoUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.data.toSongOrNull
import app.mooziac.core.sync.SyncGroup
import app.mooziac.core.youtube.isMoodSection
import app.mooziac.core.youtube.uniqueMusicRows
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import app.mooziac.core.youtube.PreviewHistory
import app.mooziac.core.youtube.freshMusicVideos
import app.mooziac.core.youtube.YouTubeExploreState
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.pages.HomePage
import app.mooziac.ui.chrome.ExploreCardCorner
import app.mooziac.ui.chrome.FloatingMiniPlayer
import app.mooziac.ui.chrome.MiniPlayerDock
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.liquidBubbleHighlight
import app.mooziac.ui.theme.liquidGlass
import coil3.compose.AsyncImage
import coil3.request.crossfade
import coil3.request.ImageRequest
import coil3.size.Precision
import coil3.size.Scale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.withContext

private val ExploreCardSize = 148.dp

internal fun exploreSections(personal: List<HomePage.Section>, discovery: List<HomePage.Section>) =
    (personal.take(2) + discovery + personal.drop(2)).distinctBy {
        // The two feeds can offer the same category row with different leading tiles.
        if (it.isMoodSection()) "moods-and-genres" else it.stableKey
    }

private fun HomePage.Section.isPodcastSection() =
    title.contains("podcast", ignoreCase = true) || endpoint?.browseId == "FEmusic_podcasts"

internal data class ExploreRows(
    val shelves: List<Pair<HomePage.Section, List<YTItem>>>,
    val videos: List<SongItem>,
)

internal fun exploreRows(
    sections: List<HomePage.Section>, docked: MooziacTrack?, extraVideos: List<SongItem> = emptyList(),
    podcastEpisodes: List<SongItem> = emptyList(),
): ExploreRows {
    val (podcasts, music) = sections.partition { it.isPodcastSection() }
    val episodes = podcasts.flatMap { it.items }.ifEmpty { podcastEpisodes }
    val podcastShelf = HomePage.Section("Podcasts", null, null, podcasts.firstOrNull()?.endpoint, episodes)
    val videos = music.flatMap { it.items }.filterIsInstance<SongItem>().filter { it.isVideoSong } + extraVideos
    val videoShelf = HomePage.Section("Music videos", null, null, null, videos)
    // Reserve episodes before filtering music so video podcasts stay in Podcasts.
    val rankedRows = music.map { if (!it.ranked && it.title.contains("Trending", true)) it.copy(ranked = true) else it }
    val unique = uniqueMusicRows(listOf(podcastShelf, videoShelf) + rankedRows, listOfNotNull(docked))
    val clips = unique.firstOrNull { it.first === videoShelf }?.second.orEmpty().filterIsInstance<SongItem>()
    val shelves = unique.filterTo(mutableListOf()) { it.first !== videoShelf && it.first !== podcastShelf }
    unique.firstOrNull { it.first === podcastShelf }?.let { row ->
        // Music videos is rendered separately after the second shelf. Count it toward the fifth slot.
        val index = if (clips.isEmpty()) 4 else 3
        shelves.add(minOf(index, shelves.size), row)
    }
    return ExploreRows(shelves, clips)
}

@Composable
internal fun BrowseScreen(
    graph: AppGraph, bottomInsetPadding: Dp, dock: MiniPlayerDock, cover: Painter?,
    onHistory: () -> Unit, onOpenLibrary: (Long) -> Unit, onExpand: () -> Unit, onOptions: () -> Unit, active: Boolean,
    onOpenSettings: () -> Unit = {},
) {
    val tokens = LocalMooziacTokens.current
    val state = graph.musicExplore
    val recommendations = graph.musicHome
    val home by recommendations.page
    val homeError by recommendations.error
    val radio by graph.player.displayState.collectAsState()
    val page by state.page
    val charts by state.charts
    val isLoading by state.isLoading
    val isLoadingMore by state.isLoadingMore
    val missing by state.missingRows
    val hasMore by state.hasMore
    val error by state.error
    val listState = rememberLazyListState()

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val generation by state.generation
    val extraVideos by state.extraVideos
    val signedIn by graph.prefs.googleSignedInFlow.collectAsState()
    val revision by graph.db.libraryRevision.collectAsState()
    var recentTracks by remember(graph, signedIn) { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    LaunchedEffect(revision, signedIn) {
        recentTracks = withContext(Dispatchers.IO) { graph.db.fetchRecentTracks(30) }
    }
    LaunchedEffect(active, lifecycle, signedIn, YouTube.locale.gl, YouTube.locale.hl) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                state.ensureLoaded()
                recommendations.ensureLoaded()
                delay(60_000L)
            }
        }
    }
    LaunchedEffect(active, lifecycle, generation, signedIn) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            state.refreshVideos {
                (graph.db.fetchRecentTracks(12) + graph.accountSync.read(SyncGroup.MUSIC_HISTORY).take(12))
                    .map { it.artist }
            }
        }
    }
    LaunchedEffect(listState, page?.continuation, charts?.continuation, home?.continuation) {
        snapshotFlow {
            listState.layoutInfo.visibleItemsInfo.any { it.key == EXPLORE_CONTINUATION_KEY }
        }.distinctUntilChanged().collect { visible ->
            if (visible && state.hasMore.value && state.error.value == null) state.loadMore()
            if (visible && recommendations.hasMore.value && recommendations.error.value == null) recommendations.loadMore()
        }
    }

    val lowPower = LocalLowPower.current
    val docked = radio.isMiniPlayerDocked && dock.explore
    val dockedTrack = radio.currentTrack.takeIf { docked }
    // Revisit the preview history on return, without reordering the row as the user scrolls.
    val seen = remember(state, generation, signedIn, active) { state.previews.snapshot() }
    val played = remember(recentTracks) { recentTracks.map { it.id } }
    val feed = remember(home, page, charts) {
        val discovery = buildList {
            addAll(page?.sections.orEmpty())
            charts?.sections.orEmpty().forEach { chart ->
                if (chart.items.isNotEmpty()) add(HomePage.Section(chart.title, null, null, chart.endpoint, chart.items, ranked = true))
            }
        }
        exploreSections(home?.sections.orEmpty(), discovery)
    }
    val needsPodcasts = feed.none { it.isPodcastSection() && it.items.isNotEmpty() }
    LaunchedEffect(active, lifecycle, generation, signedIn, needsPodcasts, recommendations.isLoading.value) {
        if (active && needsPodcasts && !recommendations.isLoading.value) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { state.refreshPodcasts() }
        }
    }
    val podcastEpisodes by state.podcastEpisodes
    val (sections, videos) = remember(feed, dockedTrack, extraVideos, podcastEpisodes, seen, played) {
        val picks = freshMusicVideos(extraVideos, seen, played).take(10)
        val results = exploreRows(feed, dockedTrack, picks, podcastEpisodes)
        results.copy(videos = freshMusicVideos(results.videos, seen, played))
    }

    // Keep History and the dock accessible while the feed loads or the network is unavailable.
    val rows = sections.ifEmpty {
        listOf(HomePage.Section("", null, null, null, emptyList()) to emptyList<YTItem>())
    }
    val collection = exploreCollection(graph, active)
    val firstRow = rememberLazyListState()
    var hadCollection by remember { mutableStateOf(collection != null) }
    val density = LocalDensity.current.density
    val rowFling = remember(density) { ExploreRowFling(density) }
    var wasDocked by remember(dock) { mutableStateOf(docked) }
    SideEffect {
        // Request the first slot in the same composition that inserts it. Otherwise the
        // lazy list can keep the old first song at the left edge and hide the player.
        if (docked && !wasDocked || !hadCollection && collection != null && !firstRow.canScrollBackward) {
            firstRow.requestScrollToItem(0)
        }
        hadCollection = collection != null
        wasDocked = docked
    }
    DisposableEffect(dock) {
        onDispose {
            dock.exploreRequested = false
            dock.exploreTile = null
        }
    }
    LaunchedEffect(dock.exploreRequested) {
        if (!dock.exploreRequested) return@LaunchedEffect
        try {
            // Reveal the destination before measuring the flight from the floating bar.
            if (listState.canScrollBackward || firstRow.canScrollBackward) {
                if (lowPower) {
                    listState.scrollToItem(0)
                    firstRow.scrollToItem(0)
                } else {
                    if (listState.canScrollBackward) listState.animateScrollToItem(0)
                    if (firstRow.canScrollBackward) firstRow.animateScrollToItem(0)
                }
                withFrameNanos { }
            }
            dock.start(true, animate = !lowPower, inExplore = true)
        } finally {
            dock.exploreRequested = false
        }
    }

    val playerCard: @Composable () -> Unit = {
        Column(Modifier.width(ExploreCardSize)) {
            Box(Modifier.size(ExploreCardSize).onGloballyPositioned {
                dock.exploreTile = Rect(it.positionInRoot(), Size(it.size.width.toFloat(), it.size.height.toFloat()))
            }) {
                if (dock.move == null) FloatingMiniPlayer(
                    radio, graph.player, cover, true, onExpand, onOptions,
                    { dock.start(false, animate = !lowPower) }, Modifier.fillMaxSize(),
                )
            }
            radio.currentTrack?.let { track ->
                ExploreCaption(track.title, track.artist, Modifier.fillMaxWidth().clickable(onClick = onExpand))
            }
        }
    }
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp).height(48.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(stringResource(R.string.nav_home), color = tokens.textPrimary, fontFamily = AppDisplayFontFamily,
                fontSize = 29.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.6).sp)
            Spacer(Modifier.weight(1f))
            RadioToggle(radio.isRadioActive, graph.player::toggleTasteMix, animate = active)
            val haptics = rememberMooziacHaptics()
            Box(
                Modifier.size(40.dp).liquidGlass(LocalLayerBackdrop.current, CircleShape, interactive = true)
                    .clickable { haptics.click(); onOpenSettings() },
                contentAlignment = Alignment.Center,
            ) {
                app.mooziac.ui.chrome.AccountAvatarIcon(graph = graph, tint = tokens.textPrimary, iconSize = 21.dp, avatarSize = 32.dp)
            }
        }
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 12.dp, bottom = bottomInsetPadding),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            rows.forEachIndexed { sectionIndex, (section, cards) ->
                val first = sectionIndex == 0
                item(key = if (first) "explore-first" else "explore-section-${section.stableKey}") {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (section.title.isNotBlank()) Text(
                            section.title,
                            color = tokens.textPrimary,
                            fontFamily = AppDisplayFontFamily,
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            letterSpacing = (-0.3).sp,
                            modifier = Modifier.padding(horizontal = 20.dp)
                                .clickable(enabled = section.endpoint != null || section.ranked) {
                                    val endpoint = section.endpoint
                                    openMood = Mood(section.title, endpoint?.browseId.orEmpty(), endpoint?.params, cards)
                                },
                        )
                        if (sectionIndex == 1 && !section.title.contains("community", ignoreCase = true)) {
                            ExploreCoverFlow(cards, state) { handleExploreClick(graph, it, cards) }
                        } else LazyRow(
                            state = if (first) firstRow else rememberLazyListState(),
                            flingBehavior = rowFling,
                            contentPadding = PaddingValues(horizontal = 20.dp),
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            if (first) {
                                if (docked) item(key = "explore-player") { playerCard() }
                                if (collection != null) item(key = "explore-collection") {
                                    ExploreShortcut(dock, !docked, collection.title, collection.subtitle,
                                        collection.covers, placement(!lowPower), collection.liked) {
                                        val id = collection.key.substringAfter('/')
                                        if (collection.key.startsWith("local/")) onOpenLibrary(id.toLong())
                                        else openDetail = Detail(collection.title, id, false, artworkUrl = collection.covers.firstOrNull())
                                    }
                                }
                                item(key = "explore-history") {
                                    ExploreHistoryCard(graph, recentTracks, dock, docked || collection != null, onHistory, placement(!lowPower))
                                }
                            }
                            itemsIndexed(cards, key = { _, item -> "${item::class.simpleName}:${item.id}" }) { _, item ->
                                Box(placement(first && !lowPower)) {
                                    if (item is BrowseItem) {
                                        ExploreCategoryCard(item, state) {
                                            openMood = Mood(item.title, item.browseEndpoint.browseId, item.browseEndpoint.params)
                                        }
                                    } else {
                                        MediaCard(
                                            title = item.title,
                                            subtitle = item.exploreSubtitle(),
                                            artworkUrl = ArtworkUrl.highRes(item.thumbnail, item.id, 600),
                                            onClick = { handleExploreClick(graph, item, cards) },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                if (sectionIndex == minOf(1, rows.lastIndex) && videos.isNotEmpty()) {
                    item(key = "explore-music-videos") {
                        val media by graph.media.options.collectAsState()
                        val network by graph.media.networkChanges.collectAsState(initial = remember { graph.media.homeNetwork() })
                        MusicVideoRow(videos, rowFling, generation, state.previews, active, media.thumbnailFor(network, lowPower)) {
                            handleExploreClick(graph, it, videos)
                        }
                    }
                }
            }

            if ((isLoading || recommendations.isLoading.value) && sections.isEmpty() && videos.isEmpty()) {
                item(key = "explore-loading") {
                    Box(Modifier.fillMaxWidth().padding(36.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = tokens.accent)
                    }
                }
            }
            if (page == null && !isLoading && error != null) {
                item(key = "explore-error") {
                    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.couldnt_load_home), color = tokens.textPrimary, fontWeight = FontWeight.SemiBold)
                        Text(error.orEmpty(), color = tokens.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
                        TextButton(onClick = state::refresh) { Text(stringResource(R.string.try_again), color = tokens.accent) }
                    }
                }
            }

            if (missing.isNotEmpty() && !isLoading && !state.isRefreshing.value && error == null) {
                item(key = "retry-discovery") {
                    TextButton(onClick = state::refresh, modifier = Modifier.padding(horizontal = 12.dp)) {
                        Text("Retry " + missing.joinToString(" · "), color = tokens.accent)
                    }
                }
            }
            if (home == null && homeError != null) {
                item { TextButton(onClick = recommendations::refresh, modifier = Modifier.padding(horizontal = 12.dp)) {
                    Text(stringResource(R.string.retry_recommendations))
                } }
            }
            if (hasMore || recommendations.hasMore.value) {
                item(key = EXPLORE_CONTINUATION_KEY) {
                    Box(Modifier.fillMaxWidth().padding(vertical = 20.dp), contentAlignment = Alignment.Center) {
                        when {
                            isLoadingMore || recommendations.isLoadingMore.value -> CircularProgressIndicator(color = tokens.accent, modifier = Modifier.size(22.dp))
                            error != null || homeError != null -> TextButton(onClick = {
                                if (error != null) state.loadMore()
                                if (homeError != null) recommendations.loadMore()
                            }) {
                                Text(stringResource(R.string.couldnt_load_more), color = tokens.accent)
                            }
                            else -> Spacer(Modifier.height(1.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MusicVideoRow(
    videos: List<SongItem>, fling: FlingBehavior, generation: Int, history: PreviewHistory,
    active: Boolean, quality: ThumbnailQuality, play: (SongItem) -> Unit,
) {
    val row = rememberLazyListState()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val lowPower = LocalLowPower.current
    var shownGeneration by remember { mutableStateOf(generation) }
    var leadingVideo by remember { mutableStateOf(videos.first().id) }
    SideEffect {
        // A later artist search may add unseen videos ahead of the original shelf.
        // Keep an idle row at its start while preserving deliberate horizontal scrolling.
        val changed = generation != shownGeneration || leadingVideo != videos.first().id
        if (changed && !row.isScrollInProgress && !row.canScrollBackward) row.requestScrollToItem(0)
        shownGeneration = generation
        leadingVideo = videos.first().id
    }
    LaunchedEffect(row, active, history, lifecycle) {
        if (active) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            snapshotFlow {
                if (row.isScrollInProgress) emptyList() else row.layoutInfo.visibleItemsInfo.mapNotNull {
                    it.key as? String
                }
            }.collect { ids -> ids.forEach(history::record) }
        }
    }
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(ExploreCardCorner)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.music_videos), color = tokens.textPrimary, fontFamily = AppDisplayFontFamily,
            fontSize = 20.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp,
            modifier = Modifier.padding(horizontal = 20.dp))
        LazyRow(state = row, flingBehavior = fling, contentPadding = PaddingValues(horizontal = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            itemsIndexed(videos, key = { _, video -> video.id }) { _, video ->
                Column((if (lowPower) Modifier else Modifier.animateItem()).width(256.dp).clickable(onClickLabel = "Play song") { play(video) }) {
                    Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(shape)
                        .background(tokens.glassStrongFill).border(1.dp, tokens.glassBorder, shape)) {
                        AsyncImage(quality.videoUrl(video.id), null,
                            Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        Icon(Icons.Rounded.PlayArrow, null, tint = Color.White,
                            modifier = Modifier.align(Alignment.BottomStart).padding(10.dp)
                                .size(32.dp).background(Color.Black.copy(0.54f), CircleShape).padding(5.dp))
                    }
                    ExploreCaption(video.title, video.exploreSubtitle())
                }
            }
        }
    }
}

private fun LazyItemScope.placement(enabled: Boolean): Modifier =
    if (enabled) Modifier.animateItem(
        fadeInSpec = null, fadeOutSpec = null, placementSpec = spring(dampingRatio = 1f, stiffness = 230f),
    ) else Modifier

// Preserve free scrolling on the flat shelves and pass unused velocity to the parent at an edge.
private class ExploreRowFling(density: Float) : FlingBehavior {
    private val stopSpeed = 8f * density
    private val decay = exponentialDecay<Float>(frictionMultiplier = 1.3f, absVelocityThreshold = stopSpeed)

    override suspend fun ScrollScope.performFling(initialVelocity: Float): Float {
        if (abs(initialVelocity) <= stopSpeed) return 0f
        var last = 0f
        var remaining = 0f
        AnimationState(initialValue = 0f, initialVelocity = initialVelocity).animateDecay(decay) {
            val delta = value - last
            last = value
            if (abs(delta - scrollBy(delta)) > 0.5f) {
                remaining = velocity
                cancelAnimation()
            }
        }
        return remaining
    }
}

@Composable
private fun ExploreHistoryCard(
    graph: AppGraph, recentTracks: List<MooziacTrack>, dock: MiniPlayerDock, docked: Boolean,
    onHistory: () -> Unit, modifier: Modifier,
) {
    val revision by graph.db.libraryRevision.collectAsState()
    var covers by remember { mutableStateOf<List<String>>(emptyList()) }
    LaunchedEffect(revision, recentTracks) {
        covers = withContext(Dispatchers.IO) {
            val artwork = linkedSetOf<String>()
            fun addCovers(tracks: List<MooziacTrack>) {
                for (track in tracks) {
                    val url = ArtworkUrl.highRes(track.artworkUrl, track.id, 360)
                    if (url.isNotBlank()) artwork.add(url)
                    if (artwork.size == 4) break
                }
            }
            addCovers(recentTracks.take(8))
            if (artwork.size < 4) addCovers(graph.accountSync.read(SyncGroup.MUSIC_HISTORY))
            if (artwork.size < 4) graph.ytTaste.recentWatches(4).mapTo(artwork) {
                "https://i.ytimg.com/vi/${it.id}/hqdefault.jpg"
            }
            artwork.take(4)
        }
    }
    ExploreShortcut(dock, !docked, "History", "Music & videos", covers, modifier, null, onHistory)
}

@Composable
private fun ShortcutCover(original: String, tile: Boolean, modifier: Modifier) {
    val context = LocalContext.current
    val size = with(LocalDensity.current) { (if (tile) ExploreCardSize / 2 else ExploreCardSize).roundToPx() }
    val full = remember(original, tile) { ArtworkUrl.playlistCover(original, tile) }
    var fallback by remember(original, full) { mutableStateOf(false) }
    val url = if (fallback) original else full
    val request = remember(context, url, size) {
        ImageRequest.Builder(context).data(url).size(size, size).scale(Scale.FILL)
            .precision(Precision.EXACT).crossfade(false).build()
    }
    AsyncImage(
        model = request, contentDescription = null, modifier = modifier,
        contentScale = ContentScale.Crop, filterQuality = FilterQuality.High,
        onError = { if (url != original) fallback = true },
    )
}

@Composable
private fun ExploreShortcut(
    dock: MiniPlayerDock, first: Boolean, title: String, subtitle: String,
    covers: List<String>, modifier: Modifier, liked: Boolean?, onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(ExploreCardCorner)
    Column(modifier.width(ExploreCardSize).clickable(onClick = onClick)) {
        // The first shortcut is the landing slot until the player takes its place.
        val anchor = if (!first) Modifier else Modifier.onGloballyPositioned {
            dock.exploreTile = Rect(it.positionInRoot(), Size(it.size.width.toFloat(), it.size.height.toFloat()))
        }
        Box(
            Modifier.size(ExploreCardSize).then(anchor).clip(shape)
                .background(Brush.linearGradient(listOf(tokens.accent.copy(0.48f), tokens.cardBg)))
                .border(1.dp, tokens.glassBorder, shape),
            contentAlignment = Alignment.Center,
        ) {
            if (covers.size == 4) {
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    repeat(2) { row ->
                        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(1.dp)) {
                            repeat(2) { col ->
                                ShortcutCover(covers[row * 2 + col], tile = true, Modifier.weight(1f).fillMaxSize())
                            }
                        }
                    }
                }
            } else if (covers.isNotEmpty()) {
                ShortcutCover(covers.first(), tile = false, Modifier.fillMaxSize())
            }
            val icon = when (liked) {
                null -> Icons.Rounded.History
                true -> Icons.Rounded.Favorite
                false -> Icons.AutoMirrored.Rounded.QueueMusic
            }
            val badge = covers.isNotEmpty()
            val position = if (badge) Modifier.align(Alignment.BottomStart).padding(9.dp).size(32.dp)
                else Modifier.size(54.dp)
            Icon(icon, null, tint = Color.White,
                modifier = position.background(Color.Black.copy(alpha = 0.60f), CircleShape)
                    .border(1.dp, Color.White.copy(alpha = 0.35f), CircleShape)
                    .padding(if (badge) 6.dp else 10.dp))
        }
        ExploreCaption(title, subtitle)
    }
}

private fun YTItem.exploreSubtitle(): String = when (this) {
    is SongItem -> artists.joinToString(", ") { it.name }
    is AlbumItem -> artists?.joinToString(", ") { it.name }.orEmpty()
    is PlaylistItem -> author?.name.orEmpty()
    is ArtistItem -> "Artist"
    is BrowseItem -> ""
}

private const val CoverOverlap = 0.48f
internal const val CoverOrigin = 1_000_000

// Only the UI repeats. Playback always receives the original, finite YouTube shelf.
internal fun coverItemIndex(slot: Int, size: Int): Int =
    (slot - CoverOrigin + size / 2).mod(size)

internal fun recenteredSlot(slot: Int, size: Int): Int =
    CoverOrigin + (slot - CoverOrigin) % size

// Subtract integer indices before adding sub-pixel motion. Large absolute Float positions stutter.
internal fun coverOffset(slot: Int, first: Int, offsetPx: Int, stridePx: Int): Float =
    (slot - first) - offsetPx.toFloat() / stridePx

internal fun coverScale(offset: Float): Float = lerp(1f, 0.62f, abs(offset).coerceAtMost(3f) / 3f)
internal fun coverTilt(offset: Float): Float = offset.coerceIn(-3f, 3f) * 4f

@Composable
private fun ExploreCoverFlow(cards: List<YTItem>, explore: YouTubeExploreState, onClick: (YTItem) -> Unit) {
    if (cards.isEmpty()) return
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val looping = cards.size > 1
    val state = key(looping) { rememberLazyListState(initialFirstVisibleItemIndex = if (looping) CoverOrigin else 0) }
    val fling = remember(state) {
        snapFlingBehavior(
            snapLayoutInfoProvider = SnapLayoutInfoProvider(state, SnapPosition.Center),
            decayAnimationSpec = exponentialDecay(frictionMultiplier = 1.25f),
            snapAnimationSpec = spring(dampingRatio = 1f, stiffness = 240f),
        )
    }
    LaunchedEffect(state, cards.size) {
        if (!looping) return@LaunchedEffect
        snapshotFlow { if (state.isScrollInProgress) null else state.firstVisibleItemIndex }.collect { slot ->
            if (slot != null && abs(slot - CoverOrigin) > CoverOrigin / 2) {
                state.scrollToItem(recenteredSlot(slot, cards.size), state.firstVisibleItemScrollOffset)
            }
        }
    }
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1f else 1f
    val shape = RoundedCornerShape(ExploreCardCorner)
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val side = minOf(176.dp, maxWidth * 0.56f)
        val edgePadding = (maxWidth - side) / 2
        val overlap = side * CoverOverlap
        val stride = with(LocalDensity.current) { (side.roundToPx() - overlap.roundToPx()).coerceAtLeast(1) }
        val center by remember(state, stride) {
            derivedStateOf {
                state.firstVisibleItemIndex + (state.firstVisibleItemScrollOffset.toFloat() / stride).roundToInt()
            }
        }
        val current = cards[coverItemIndex(center, cards.size)]
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            LazyRow(
                state = state,
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = edgePadding, vertical = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(-overlap),
                flingBehavior = fling,
            ) {
                items(count = if (looping) CoverOrigin * 2 + 1 else 1) { index ->
                    val item = cards[coverItemIndex(index, cards.size)]
                    val focused = index == center
                    val accent = (item as? BrowseItem)?.accentColor?.let { Color(it.toInt()) } ?: tokens.accent
                    val url = if (item is BrowseItem) rememberMoodArtwork(explore, item)
                        else remember(item) { ArtworkUrl.highRes(item.thumbnail, item.id, 720) }
                    Box(
                        modifier = Modifier.size(side)
                            .zIndex(-abs(index - center).toFloat())
                            .graphicsLayer {
                                val offset = coverOffset(index, state.firstVisibleItemIndex,
                                    state.firstVisibleItemScrollOffset, stride) * direction
                                val angle = offset.coerceIn(-3f, 3f)
                                scaleX = coverScale(offset)
                                scaleY = scaleX
                                rotationZ = coverTilt(offset)
                                if (!lowPower) {
                                    cameraDistance = 12f * density
                                    rotationY = -angle * 9f
                                    translationY = size.height * 0.022f * angle * angle
                                }
                            }
                            .clip(shape)
                            .background(tokens.cardBg)
                            .border(if (focused) 1.5.dp else 1.dp, tokens.glassBorder, shape)
                            .then(if (lowPower) Modifier else Modifier.liquidBubbleHighlight(
                                isDark = !tokens.isLightSurface, cornerFraction = ExploreCardCorner / side,
                            ) { if (focused) 0.85f else 0.45f })
                            .clickable(onClickLabel = item.title) { onClick(item) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.fillMaxSize().background(accent.copy(alpha = 0.18f)))
                        if (item is BrowseItem && url.isNullOrBlank()) {
                            Text(item.title, color = tokens.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(14.dp), maxLines = 3, overflow = TextOverflow.Ellipsis)
                        } else Icon(Icons.Rounded.MusicNote, null, tint = accent, modifier = Modifier.size(36.dp))
                        if (!url.isNullOrBlank()) {
                            AsyncImage(url, item.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        }
                    }
                }
            }
            ExploreCaption(
                current.title, current.exploreSubtitle(),
                Modifier.padding(horizontal = 20.dp).fillMaxWidth().graphicsLayer {
                    val offset = coverOffset(center, state.firstVisibleItemIndex, state.firstVisibleItemScrollOffset, stride)
                    alpha = 1f - abs(offset).coerceAtMost(0.5f) * 0.8f
                    translationX = direction * offset * 16.dp.toPx()
                }.clickable { onClick(current) },
                centered = true,
            )
        }
    }
}

@Composable
internal fun rememberMoodArtwork(explore: YouTubeExploreState, item: BrowseItem): String? {
    if (!item.thumbnail.isNullOrBlank()) return item.thumbnail
    var cover by remember(explore, item.id) { mutableStateOf<String?>(null) }
    LaunchedEffect(explore, item.id) { cover = explore.moodArtwork(item) }
    return cover
}

@Composable
private fun ExploreCategoryCard(item: BrowseItem, explore: YouTubeExploreState, onClick: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val accent = item.accentColor?.let { Color(it.toInt()) } ?: tokens.accent
    Column(
        modifier = Modifier.width(ExploreCardSize).clickable { haptics.tab(); onClick() },
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier.size(ExploreCardSize).clip(RoundedCornerShape(ExploreCardCorner)).background(accent.copy(alpha = 0.22f)),
            contentAlignment = Alignment.Center,
        ) {
            val cover = rememberMoodArtwork(explore, item)
            if (cover.isNullOrBlank()) {
                Text(item.title.take(1).uppercase(), color = tokens.textPrimary, fontWeight = FontWeight.Bold, fontSize = 44.sp)
            } else AsyncImage(cover, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        Text(item.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

internal fun handleExploreClick(graph: AppGraph, item: YTItem, sectionItems: List<YTItem>) {
    when (item) {
        is SongItem -> {
            val queue = sectionItems.mapNotNull { it.toSongOrNull() }.ifEmpty { listOf(item.toMooziacTrack()) }
            graph.player.playTrack(item.toMooziacTrack(), queue)
        }
        is AlbumItem -> openDetail = item.albumDetail()
        is PlaylistItem -> openDetail = Detail(item.title, item.id, isAlbum = false, artworkUrl = item.thumbnail)
        is ArtistItem -> openDetail = Detail(item.title, item.id, isAlbum = false, isArtist = true, artworkUrl = item.thumbnail)
        is BrowseItem -> openMood = Mood(item.title, item.browseEndpoint.browseId, item.browseEndpoint.params)
    }
}

private const val EXPLORE_CONTINUATION_KEY = "music-explore-continuation"

@Composable
private fun MediaCard(
    title: String,
    subtitle: String,
    artworkUrl: String = "",
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    Column(
        modifier = Modifier
            .width(ExploreCardSize)
            .clickable { haptics.click(); onClick() },
    ) {
        Box(
            modifier = Modifier
                .size(ExploreCardSize)
                .clip(RoundedCornerShape(ExploreCardCorner))
                .background(tokens.glassStrongFill),
            contentAlignment = Alignment.Center,
        ) {
            if (artworkUrl.isNotBlank()) {
                AsyncImage(
                    model = artworkUrl,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = tokens.textTertiary, modifier = Modifier.size(36.dp))
            }
        }
        ExploreCaption(title, subtitle)
    }
}

@Composable
private fun ExploreCaption(
    title: String, subtitle: String, modifier: Modifier = Modifier, centered: Boolean = false,
) {
    val tokens = LocalMooziacTokens.current
    Column(modifier, horizontalAlignment = if (centered) Alignment.CenterHorizontally else Alignment.Start) {
        Spacer(Modifier.height(8.dp))
        Text(
            text = title,
            color = tokens.textPrimary,
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = (-0.1).sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (centered || subtitle.isNotBlank()) {
            Text(
                text = subtitle,
                color = tokens.textSecondary,
                fontSize = 12.sp,
                fontWeight = FontWeight.Normal,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
