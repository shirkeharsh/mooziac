package app.mooziac.ui.youtube

import android.app.Activity
import android.content.Intent
import android.content.pm.ActivityInfo
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.snapshotFlow
import coil3.request.ImageRequest
import coil3.request.crossfade
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filter
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Comment
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.HighQuality
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PictureInPictureAlt
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.ThumbDown
import androidx.compose.material.icons.rounded.ThumbUp
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.download.DownloadFormat
import app.mooziac.ui.voice.VoiceSearchButton
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.stream.ResolvedStream
import app.mooziac.core.youtube.*
import app.mooziac.innertube.WebKind
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.TextButton
import androidx.compose.material3.OutlinedTextField
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.YtChannelInfo
import app.mooziac.innertube.YtFeedChip
import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.YtVoteCounts
import app.mooziac.innertube.YtWatchInfo
import app.mooziac.innertube.models.comment.CommentThreadRenderer
import app.mooziac.ui.chrome.YouTubeModeCapsule
import app.mooziac.ui.chrome.YouTubePlayLogo
import app.mooziac.ui.player.VideoPlayerStage
import app.mooziac.ui.theme.ArtworkMeshBackdrop
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacTimecodeStyle
import app.mooziac.ui.theme.liquidGlass
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal val YT_CRIMSON = Color(0xFFFF0033)
private val SPEED_STEPS = listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

/**
 * Lightweight, zero-ad, no-login-required Liquid Glass YouTube Home & Search feed.
 */
@OptIn(ExperimentalMaterial3Api::class)
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun YouTubeHomeScreen(
    graph: AppGraph,
    bottomInsetPadding: Dp,
    onOpenSettings: () -> Unit,
    watchExpanded: Boolean,
    floatingVideo: Boolean,
    onWatchVideo: (YtVideoItem, List<YtVideoItem>, Long?) -> Unit,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val backdrop = LocalLayerBackdrop.current
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current

    // Feed, tab, search text and scroll position live in graph.ytFeed so they survive leaving this screen
    // (Settings, Music <-> YouTube switch, rotation). Re-entering no longer reloads the feed.
    val feed = graph.ytFeed
    var query by feed.query
    val activeSearch by feed.activeSearch
    val activeTab by feed.activeTab
    val feedChips by feed.feedChips
    val rawVideos by feed.videos
    val options = graph.videos.options
    val counts = !options.focus && !options.hideCounts
    val videos = remember(rawVideos, options, activeTab, activeSearch) {
        if (activeSearch != null || feed.localTab(activeTab) || activeTab == SUBS) rawVideos
        else if (activeTab == "Shorts") rawVideos.filter { it.id !in options.hidden && channelKey(it) !in options.channels }
        else rawVideos.filter { options.allows(it) }
    }
    var prefs by remember { mutableStateOf(false) }
    var filters by remember { mutableStateOf(false) }
    var channel by remember { mutableStateOf<String?>(null) }
    var resolving by remember { mutableStateOf(false) }
    val problem by feed.problem
    if (prefs) VideoPreferences(graph) { prefs = false }
    if (filters) Filters(graph) { filters = false }
    channel?.let { id -> YouTubeChannelSheet(graph, id, { channel = null }) { v, list ->
        channel = null
        onWatchVideo(v, list, null)
    } }
    val isLoading by feed.isLoading
    val isRefreshing by feed.isRefreshing
    val isLoadingMore by feed.isLoadingMore
    val hasMore by feed.hasMore
    val shortsFeedGeneration by feed.shortsFeedGeneration
    val listState = feed.listState
    val focusSearch by feed.focusSearch
    val searchFocus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(focusSearch) {
        if (focusSearch) listState.scrollToItem(0)
    }
    val pullState = rememberPullToRefreshState()
    var liveSuggestions by remember { mutableStateOf<List<String>>(emptyList()) }

    fun loadHome(
        browseId: String = "FEwhat_to_watch",
        chipToken: String? = null,
        label: String,
        force: Boolean = false,
        userRefresh: Boolean = false,
    ) = feed.loadTab(
        label = label,
        browseId = browseId,
        chipToken = chipToken,
        force = force,
        userRefresh = userRefresh,
    )

    fun runSearch(q: String, clearInputFocus: Boolean = true) {
        if (q.isBlank()) {
            liveSuggestions = emptyList()
            feed.clearSearch()
            return
        }
        if (clearInputFocus) {
            focus.clearFocus()
            liveSuggestions = emptyList()
        }
        val link = videoLink(q)
        if (link != null) {
            if (!clearInputFocus || resolving) return
            resolving = true
            scope.launch {
                val info = withContext(Dispatchers.IO) { YouTube.ytWatch(link.id).getOrNull() }
                resolving = false
                val v = YtVideoItem(link.id, info?.title ?: link.id, info?.channelName.orEmpty(), info?.channelId)
                feed.query.value = ""
                feed.clearSearch()
                onWatchVideo(v, listOf(v), link.seconds * 1000)
            }
            return
        }
        if (clearInputFocus) graph.videos.rememberSearch(q)
        feed.search(q)
    }

    // Live suggestions & search results while typing (debounced for smooth typing + zero jank)
    LaunchedEffect(query) {
        val trimmed = query.trim()
        if (trimmed.length < 2) {
            liveSuggestions = emptyList()
            if (trimmed.isEmpty() && activeSearch != null) {
                feed.clearSearch()
            }
            return@LaunchedEffect
        }
        // Results for this exact text are already on screen (e.g. coming back to this screen).
        if (activeSearch == trimmed || videoLink(trimmed) != null) return@LaunchedEffect
        delay(220L)
        val sug = withContext(Dispatchers.IO) { YouTube.searchSuggestions(trimmed).getOrNull()?.queries.orEmpty() }
        liveSuggestions = sug.take(6)
        delay(160L)
        if (query.trim() == trimmed && activeSearch != trimmed) {
            runSearch(trimmed, clearInputFocus = false)
        }
    }

    // Only loads when there is nothing cached (first launch) or the feed is very old.
    LaunchedEffect(Unit) {
        feed.ensureLoaded()
    }

    // Automatic infinite scroll pagination when within 4 cards of the bottom
    LaunchedEffect(listState, hasMore, isLoading, isLoadingMore) {
        snapshotFlow {
            val total = listState.layoutInfo.totalItemsCount
            val lastVisible = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
            total > 0 && lastVisible >= total - 4
        }
            .distinctUntilChanged()
            .filter { it }
            .collect {
                if (hasMore && !isLoading && !isLoadingMore) {
                    feed.loadMore()
                }
            }
    }

    val showShortsFeed = activeTab == YouTubeFeedState.TAB_SHORTS && activeSearch == null
    val mainPlayerState by graph.player.displayState.collectAsState()

    // Optimized YouTube-style Playback-in-Feeds:
    // ONE shared low-buffer ExoPlayer for the topmost visible settled card (stops on scroll/Shorts/main playback/pause).
    val previewPlayer = remember {
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(1200, 4000, 400, 800)
            .setPrioritizeTimeOverSizeThresholds(true)
            .build()
        ExoPlayer.Builder(context)
            .setLoadControl(loadControl)
            .build()
            .apply {
                volume = 0f
                repeatMode = Player.REPEAT_MODE_ONE
                playWhenReady = true
            }
    }
    var activePreviewId by remember { mutableStateOf<String?>(null) }
    var previewReady by remember { mutableStateOf(false) }
    var previewMuted by remember { mutableStateOf(true) }
    var previewProgress by remember { mutableFloatStateOf(0f) }
    var previewCountdown by remember { mutableStateOf<String?>(null) }
    var activePreviewStream by remember { mutableStateOf<ResolvedStream?>(null) }

    fun playPreviewStream(stream: ResolvedStream, muted: Boolean, startPosMs: Long = 0L) {
        val dsFactory = DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(stream.headers)
        stream.headers["User-Agent"]?.let { dsFactory.setUserAgent(it) }
        val videoOnlyOrMuxUrl = stream.videoUrl ?: stream.url
        val source = if (!muted && !stream.videoUrl.isNullOrBlank()) {
            MergingMediaSource(
                ProgressiveMediaSource.Factory(dsFactory).createMediaSource(MediaItem.fromUri(stream.videoUrl!!)),
                ProgressiveMediaSource.Factory(dsFactory).createMediaSource(MediaItem.fromUri(stream.url)),
            )
        } else {
            ProgressiveMediaSource.Factory(dsFactory).createMediaSource(MediaItem.fromUri(videoOnlyOrMuxUrl))
        }
        previewPlayer.volume = if (muted) 0f else 0.9f
        previewPlayer.setMediaSource(source, startPosMs.coerceAtLeast(0L))
        previewPlayer.prepare()
        previewPlayer.playWhenReady = true
    }

    fun stopPreview() {
        activePreviewId = null
        previewReady = false
        previewProgress = 0f
        previewCountdown = null
        activePreviewStream = null
        previewPlayer.pause()
        previewPlayer.clearMediaItems()
    }

    val lifecycleOwner = context as? LifecycleOwner
    DisposableEffect(lifecycleOwner, previewPlayer) {
        val listener = object : Player.Listener {
            override fun onRenderedFirstFrame() {
                previewReady = true
            }
        }
        previewPlayer.addListener(listener)
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE || event == Lifecycle.Event.ON_STOP) {
                stopPreview()
            }
        }
        lifecycleOwner?.lifecycle?.addObserver(obs)
        onDispose {
            lifecycleOwner?.lifecycle?.removeObserver(obs)
            previewPlayer.removeListener(listener)
            previewPlayer.stop()
            previewPlayer.release()
        }
    }

    val previewIds = remember(videos) { videos.filter { it.kind == WebKind.VIDEO }.mapTo(HashSet()) { it.id } }
    val lowPower = app.mooziac.ui.theme.LocalLowPower.current
    val allowPreview = !lowPower && !options.focus && !prefs && !filters && channel == null && !showShortsFeed && !watchExpanded && !floatingVideo &&
        !mainPlayerState.isPlaying && !mainPlayerState.isLoading && videos.isNotEmpty()
    LaunchedEffect(listState, videos, allowPreview) {
        if (!allowPreview) {
            stopPreview()
            return@LaunchedEffect
        }
        snapshotFlow {
            val visible = listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
                val id = info.key as? String
                if (id != null && id in previewIds) Triple(id, info.offset, info.size) else null
            }
            listState.isScrollInProgress to visible
        }.collectLatest { (scrolling, visible) ->
            if (scrolling) {
                if (activePreviewId != null) {
                    previewPlayer.pause()
                    previewReady = false
                }
                return@collectLatest
            }
            val candidateId = (visible.firstOrNull { (_, offset, size) -> offset >= -size / 3 } ?: visible.firstOrNull())?.first
            if (candidateId == null) {
                stopPreview()
                return@collectLatest
            }
            if (candidateId == activePreviewId && previewPlayer.playbackState != Player.STATE_IDLE) {
                previewPlayer.play()
                return@collectLatest
            }
            delay(450L)
            val stream = withContext(Dispatchers.IO) {
                graph.streamResolver.resolve(candidateId, preferVideo = true, maxVideoHeight = 360)
            }
            if (stream != null && !showShortsFeed && !mainPlayerState.isPlaying && !listState.isScrollInProgress) {
                previewReady = false
                previewProgress = 0f
                previewCountdown = null
                activePreviewId = candidateId
                activePreviewStream = stream
                playPreviewStream(stream, previewMuted, 0L)
            }
        }
    }

    LaunchedEffect(activePreviewId, previewReady) {
        if (activePreviewId == null || !previewReady) return@LaunchedEffect
        while (activePreviewId != null && previewReady) {
            val dur = previewPlayer.duration.takeIf { it > 0L } ?: 0L
            val pos = previewPlayer.currentPosition.coerceAtLeast(0L)
            if (dur > 0L) {
                previewProgress = (pos.toFloat() / dur.toFloat()).coerceIn(0f, 1f)
                val remSec = ((dur - pos).coerceAtLeast(0L) / 1000L).toInt()
                previewCountdown = formatSec(remSec)
            }
            delay(250L)
        }
    }

    val categoryChips = options.tabs()
    LaunchedEffect(options.focus, options.hideShorts) {
        if (options.focus || options.hideShorts) {
            if (activeTab == "Shorts") feed.refreshHome()
            if (feed.filter.value.kind == WebKind.SHORT) {
                feed.filter.value = VideoFilter()
                if (activeSearch != null) feed.refresh()
            }
        }
    }

    @Composable
    fun HeaderBlock(modifier: Modifier = Modifier) {
        Row(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(12.dp))
                    .clickable {
                        focus.clearFocus()
                        liveSuggestions = emptyList()
                        feed.refreshHome()
                    }
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                YouTubePlayLogo(widthDp = 28, heightDp = 19)
                Text(
                    text = "YouTube",
                    color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.5).sp,
                    maxLines = 1,
                    softWrap = false,
                )
            }

            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { prefs = true }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Rounded.MoreVert, "YouTube settings and playlists", tint = tokens.textPrimary)
                }
                YouTubeModeCapsule(graph = graph, isYouTubeActive = true)
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .liquidGlass(
                            backdrop = backdrop,
                            shape = CircleShape,
                            interactive = true,
                            pressedScale = 1.08f,
                            elevation = 6.dp,
                        )
                        .clickable { onOpenSettings() },
                    contentAlignment = Alignment.Center,
                ) {
                    app.mooziac.ui.chrome.AccountAvatarIcon(graph = graph, tint = tokens.textPrimary, iconSize = 19.dp, avatarSize = 28.dp)
                }
            }
        }
    }

    @Composable
    fun SearchBarBlock() {
        LaunchedEffect(focusSearch) {
            if (focusSearch) {
                androidx.compose.runtime.withFrameNanos { }
                searchFocus.requestFocus()
                keyboard?.show()
                feed.focusSearch.value = false
            }
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp)
                .height(48.dp)
                .liquidGlass(
                    backdrop = backdrop,
                    shape = RoundedCornerShape(24.dp),
                    interactive = true,
                    pressedScale = 1.01f,
                    elevation = 6.dp,
                )
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(Icons.Rounded.Search, contentDescription = null, tint = tokens.textSecondary, modifier = Modifier.size(20.dp))
            Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                if (query.isEmpty()) {
                    Text(
                        text = "Search",
                        color = tokens.textTertiary,
                        fontSize = 14.5.sp,
                    )
                }
                BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = TextStyle(fontFamily = app.mooziac.ui.theme.AppTextFontFamily, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Medium),
                    cursorBrush = SolidColor(YT_CRIMSON),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { runSearch(query) }),
                    modifier = Modifier.fillMaxWidth().focusRequester(searchFocus),
                )
            }
            IconButton(onClick = { filters = true }, modifier = Modifier.size(32.dp)) {
                Icon(Icons.Rounded.Tune, "Search filters", tint = if (feed.filter.value == VideoFilter()) tokens.textPrimary else YT_CRIMSON)
            }
            VoiceSearchButton(
                tint = tokens.textPrimary,
                onPartial = { query = it },
                onResult = {
                    query = it
                    runSearch(it)
                },
            )
            if (query.isNotEmpty() || activeSearch != null) {
                Box(
                    modifier = Modifier
                        .size(26.dp)
                        .clip(CircleShape)
                        .background(tokens.glassStrongFill)
                        .clickable {
                            liveSuggestions = emptyList()
                            query = ""
                            feed.clearSearch()
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = "Clear", tint = tokens.textPrimary, modifier = Modifier.size(15.dp))
                }
            }
        }
    }

    @Composable
    fun SuggestionsBlock() {
        if (liveSuggestions.isNotEmpty()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(liveSuggestions, key = { it }) { sug ->
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(tokens.fieldFill)
                            .border(1.dp, tokens.glassBorder, CircleShape)
                            .clickable {
                                query = sug
                                runSearch(sug, clearInputFocus = true)
                            }
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Icon(Icons.Rounded.Search, contentDescription = null, tint = YT_CRIMSON, modifier = Modifier.size(14.dp))
                        Text(sug, color = tokens.textPrimary, fontSize = 12.5.sp, maxLines = 1)
                    }
                }
            }
        }
    }

    @Composable
    fun CategoryPillsBlock() {
        LazyRow(
            contentPadding = PaddingValues(horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(categoryChips, key = { it }) { label ->
                val selected = activeSearch == null && activeTab == label
                val icon = when (label) {
                    YouTubeFeedState.TAB_SHORTS -> Icons.Rounded.PlayArrow
                    YouTubeFeedState.TAB_HISTORY -> Icons.Rounded.History
                    else -> null
                }
                YtFilterChipPill(label = label, selected = selected, leadingIcon = icon) {
                    val reselect = selected && activeSearch == null
                    if (activeSearch != null) {
                        query = ""
                        liveSuggestions = emptyList()
                    }
                    when (label) {
                        "For You" -> loadHome("FEwhat_to_watch", null, "For You", force = reselect)
                        "Trending" -> loadHome("FEtrending", null, "Trending", force = reselect)
                        YouTubeFeedState.TAB_SHORTS -> feed.loadTab(
                            label = label,
                            force = true,
                            userRefresh = true,
                        )
                        else -> loadHome(label = label, force = reselect)
                    }
                }
            }
            if (activeSearch == null) {
                items(
                    feedChips.filter { it.label !in videoTabs && it.label !in setOf("All", "New to you") && !options.focus },
                    key = { it.label },
                ) { chip ->
                    val selected = activeTab == chip.label
                    YtFilterChipPill(label = chip.label, selected = selected) {
                        loadHome(chipToken = chip.continuation, label = chip.label, force = selected && activeSearch == null)
                    }
                }
            }
        }
    }

    if (showShortsFeed) {
        ShortsPlayer(
            graph = graph,
            videos = videos,
            isLoading = isLoading,
            isRefreshing = isRefreshing,
            feedGeneration = shortsFeedGeneration,
            watchExpanded = watchExpanded,
            bottomPadding = bottomInsetPadding,
            onNearEnd = { if (hasMore && !isLoading && !isLoadingMore) feed.loadMore() },
            onRefresh = { feed.refresh() },
            onOpenVideo = { vid, list -> onWatchVideo(vid, list, null) },
            onClose = { loadHome(label = "For You") },
        )
    } else {
        val density = LocalDensity.current
        var searchBarVisible by remember { mutableStateOf(true) }
        var showScrollToTop by remember { mutableStateOf(false) }
        var topChromeHeightPx by remember { mutableIntStateOf(0) }
        val keepHeaderVisible = query.isNotEmpty() || liveSuggestions.isNotEmpty() || focusSearch
        LaunchedEffect(keepHeaderVisible) {
            if (keepHeaderVisible) searchBarVisible = true
        }
        LaunchedEffect(listState) {
            snapshotFlow { listState.firstVisibleItemIndex to listState.firstVisibleItemScrollOffset }
                .collectLatest { (idx, off) ->
                    if (idx == 0 && off < 24) {
                        searchBarVisible = true
                        showScrollToTop = false
                    } else if (idx <= 1) {
                        showScrollToTop = false
                    }
                }
        }
        val searchHideConnection = remember(listState, keepHeaderVisible) {
            object : NestedScrollConnection {
                override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                    val farDown = listState.firstVisibleItemIndex >= 2
                    if (available.y < -12f && (listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > 60)) {
                        if (!keepHeaderVisible) searchBarVisible = false
                        showScrollToTop = false
                    } else if (available.y > 10f) {
                        if (!keepHeaderVisible) searchBarVisible = true
                        if (farDown) showScrollToTop = true
                    }
                    return Offset.Zero
                }
            }
        }
        val topChromeDp = with(density) { topChromeHeightPx.toDp() }.coerceAtLeast(120.dp)

        PullToRefreshBox(
            isRefreshing = isRefreshing,
            onRefresh = { feed.refresh() },
            state = pullState,
            modifier = Modifier.fillMaxSize().nestedScroll(searchHideConnection),
            indicator = {
                PullToRefreshDefaults.Indicator(
                    state = pullState,
                    isRefreshing = isRefreshing,
                    color = YT_CRIMSON,
                    containerColor = tokens.dialogSurface,
                    modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding(),
                )
            },
        ) {
            LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = topChromeDp + 6.dp, bottom = bottomInsetPadding),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (graph.videos.privateSession || activeTab.startsWith("List · ") || activeTab == LATER || activeTab == SAVED) item {
                    Text(listOfNotNull(if (graph.videos.privateSession) "Private session" else null,
                        when {
                            activeTab.startsWith("List · ") -> activeTab
                            activeTab == LATER -> "Device and synced Watch Later"
                            activeTab == SAVED -> "Saved on this device"
                            else -> null
                        }).joinToString(" · "), Modifier.padding(horizontal = 14.dp), color = tokens.textSecondary)
                }
                if (resolving) item { CircularProgressIndicator(color = YT_CRIMSON) }

                if (isLoading && videos.isEmpty()) {
                    item {
                        Box(modifier = Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = YT_CRIMSON)
                        }
                    }
                } else if (videos.isEmpty()) {
                    item {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(36.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            val emptyTitle = if (activeTab == YouTubeFeedState.TAB_HISTORY && activeSearch == null) {
                                "No watch history yet"
                            } else {
                                "No videos found"
                            }
                            val emptySub = if (activeTab == YouTubeFeedState.TAB_HISTORY && activeSearch == null) {
                                "Videos you watch will show here even without signing in."
                            } else {
                                "Try searching or switching back to For You."
                            }
                            Text(problem ?: emptyTitle, color = tokens.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                            Text(if (problem != null) "Pull down to try again" else emptySub, color = tokens.textSecondary, fontSize = 13.sp)
                        }
                    }
                } else {
                    items(videos, key = { it.id }, contentType = { "yt_video" }) { video ->
                        if (video.kind == WebKind.CHANNEL || video.kind == WebKind.PLAYLIST) {
                            Action(video.title, video.channelName) {
                                if (video.kind == WebKind.CHANNEL) channel = video.id
                                else context.openVideoLink("https://www.youtube.com/playlist?list=${video.id}")
                            }
                            return@items
                        }
                        val isPreview = activePreviewId == video.id
                        YouTubeFeedVideoCard(
                            graph = graph, counts = counts,
                            video = video,
                            loadCounts = !lowPower && !watchExpanded && !listState.isScrollInProgress,
                            previewPlayer = previewPlayer,
                            isPreviewActive = isPreview,
                            previewReady = isPreview && previewReady,
                            previewProgress = if (isPreview) previewProgress else 0f,
                            previewCountdown = if (isPreview) previewCountdown else null,
                            previewMuted = previewMuted,
                            onToggleMute = {
                                val nextMuted = !previewMuted
                                previewMuted = nextMuted
                                val curStream = activePreviewStream
                                if (isPreview && curStream != null) {
                                    if (!nextMuted && !curStream.videoUrl.isNullOrBlank()) {
                                        playPreviewStream(curStream, muted = false, startPosMs = previewPlayer.currentPosition)
                                    } else {
                                        previewPlayer.volume = if (nextMuted) 0f else 0.9f
                                    }
                                }
                            },
                            onClick = {
                                stopPreview()
                                if (activeSearch != null) graph.videos.rememberSearch(query)
                                if (video.kind == WebKind.LIVE) context.openVideoLink("https://www.youtube.com/watch?v=${video.id}")
                                else onWatchVideo(video, videos, null)
                            },
                            modifier = Modifier.padding(horizontal = 8.dp),
                        )
                    }

                    if (isLoadingMore) {
                        item(contentType = "yt_loader") {
                            Box(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 18.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = YT_CRIMSON, modifier = Modifier.size(26.dp))
                            }
                        }
                    }
                }
            }
            AnimatedVisibility(
                visible = searchBarVisible || keepHeaderVisible,
                enter = slideInVertically { -it } + fadeIn(),
                exit = slideOutVertically { -it } + fadeOut(),
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
                    .onSizeChanged { if (it.height > 0 && topChromeHeightPx == 0) topChromeHeightPx = it.height },
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background((if (tokens.pureOledBlack) Color.Black else tokens.dialogSurface).copy(alpha = 0.94f))
                        .statusBarsPadding()
                        .padding(top = 10.dp, bottom = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HeaderBlock()
                    SearchBarBlock()
                    if (liveSuggestions.isNotEmpty()) {
                        SuggestionsBlock()
                    }
                    CategoryPillsBlock()
                }
            }
            AnimatedVisibility(
                visible = showScrollToTop,
                enter = fadeIn() + slideInVertically { it / 2 },
                exit = fadeOut() + slideOutVertically { it / 2 },
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .navigationBarsPadding()
                    .padding(end = 18.dp, bottom = (if (floatingVideo) 92.dp else 22.dp)),
            ) {
                Box(
                    modifier = Modifier
                        .size(44.dp)
                        .clip(CircleShape)
                        .background(YT_CRIMSON.copy(alpha = 0.94f))
                        .clickable {
                            showScrollToTop = false
                            searchBarVisible = true
                            scope.launch { listState.animateScrollToItem(0) }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Rounded.KeyboardArrowUp,
                        contentDescription = "Scroll to top",
                        tint = Color.White,
                        modifier = Modifier.size(26.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun YtFilterChipPill(
    label: String,
    selected: Boolean,
    leadingIcon: ImageVector? = null,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) YT_CRIMSON else tokens.fieldFill)
            .border(1.dp, if (selected) YT_CRIMSON else tokens.glassBorder, CircleShape)
            .clickable { onClick() }
            .padding(horizontal = 13.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (leadingIcon != null) {
            Icon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = if (selected) Color.White else YT_CRIMSON,
                modifier = Modifier.size(15.dp),
            )
        }
        Text(
            text = label,
            color = if (selected) Color.White else tokens.textPrimary,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

private data class VideoCounts(val views: String, val likes: String)

private val thumbnailCounts = android.util.LruCache<String, VideoCounts>(160)
private val countRequests = Semaphore(2)

@Composable
private fun ThumbnailCounts(
    video: YtVideoItem,
    modifier: Modifier = Modifier,
    loadMissing: Boolean = true,
    compact: Boolean = false,
) {
    var cached by remember(video.id) { mutableStateOf<VideoCounts?>(thumbnailCounts.get(video.id)) }
    val knownLikes = video.likeCountText.takeIf { it.any(Char::isDigit) }.orEmpty()
    LaunchedEffect(video.id, loadMissing, video.viewCountText, knownLikes) {
        if (!loadMissing || cached != null || (video.viewCountText.isNotBlank() && knownLikes.isNotBlank())) {
            return@LaunchedEffect
        }
        // Let fast-scrolling cards leave composition before fetching any missing metadata.
        delay(650)
        cached = countRequests.withPermit {
            thumbnailCounts.get(video.id) ?: withContext(Dispatchers.IO) {
                val info = YouTube.ytWatch(video.id).getOrNull() ?: return@withContext null
                VideoCounts(info.viewCountText, info.likeCountText.takeIf { it.any(Char::isDigit) }.orEmpty())
            }?.also { thumbnailCounts.put(video.id, it) }
        }
    }
    val views = video.viewCountText.ifBlank { cached?.views.orEmpty() }
    val likes = knownLikes.ifBlank { cached?.likes.orEmpty() }
    if (views.isBlank() && likes.isBlank()) return

    Box(modifier) {
        Row(
            modifier = Modifier.clip(RoundedCornerShape(if (compact) 5.dp else 8.dp))
                .background(Color.Black.copy(alpha = 0.74f))
                .padding(horizontal = if (compact) 4.dp else 7.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (compact) 3.dp else 5.dp),
        ) {
            @Composable
            fun Count(icon: ImageVector, description: String, value: String) {
                Icon(icon, description, tint = Color.White, modifier = Modifier.size(if (compact) 11.dp else 14.dp))
                Text(
                    text = value,
                    color = Color.White,
                    fontSize = if (compact) 10.sp else 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
            }
            if (views.isNotBlank()) Count(Icons.Rounded.Visibility, "Views", views.removeSuffix(" views").removeSuffix(" view"))
            if (likes.isNotBlank()) Count(Icons.Rounded.ThumbUp, "Likes", likes.removeSuffix(" likes").removeSuffix(" like"))
        }
    }
}

@androidx.annotation.OptIn(UnstableApi::class)
@Composable
private fun YouTubeFeedVideoCard(
    graph: AppGraph, counts: Boolean,
    video: YtVideoItem,
    loadCounts: Boolean,
    previewPlayer: ExoPlayer,
    isPreviewActive: Boolean,
    previewReady: Boolean,
    previewProgress: Float,
    previewCountdown: String?,
    previewMuted: Boolean,
    onToggleMute: () -> Unit,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val backdrop = LocalLayerBackdrop.current
    val previewAlpha by animateFloatAsState(targetValue = if (previewReady) 1f else 0f, label = "previewFade")
    val thumbReq = remember(video.id, video.thumbnailUrl) {
        val url = video.thumbnailUrl.ifBlank { "https://i.ytimg.com/vi/${video.id}/hqdefault.jpg" }
        ImageRequest.Builder(context).data(url).size(720, 405).crossfade(160).build()
    }
    val avatarReq = remember(video.channelAvatarUrl) {
        if (video.channelAvatarUrl.isBlank()) null
        else ImageRequest.Builder(context).data(video.channelAvatarUrl).size(96, 96).crossfade(120).build()
    }
    val durationLabel = remember(video.id, video.durationText, video.durationSec) {
        video.durationText.ifBlank { formatSec(video.durationSec) }
    }
    val metaText = remember(video.id, video.channelName, video.publishedTimeText) {
        listOfNotNull(
            video.channelName.takeIf { it.isNotBlank() },
            video.publishedTimeText.takeIf { it.isNotBlank() },
        ).joinToString(" • ")
    }
    Column(
        modifier = modifier
            .fillMaxWidth()
            .liquidGlass(
                backdrop = backdrop,
                shape = RoundedCornerShape(22.dp),
                interactive = true,
                pressedScale = 0.985f,
                elevation = 8.dp,
            )
            .clickable { onClick() }
            .padding(bottom = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                .background(Color.Black.copy(alpha = 0.35f)),
        ) {
            AsyncImage(
                model = thumbReq,
                contentDescription = video.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
            if (isPreviewActive) {
                AndroidView(
                    factory = { ctx ->
                        PlayerView(ctx).apply {
                            useController = false
                            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                            player = previewPlayer
                        }
                    },
                    update = { it.player = previewPlayer },
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer { alpha = previewAlpha },
                )
            }
            if (isPreviewActive && previewReady) {
                // Mute/Unmute toggle pill in top-right corner during inline thumbnail playback
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(10.dp)
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.72f))
                        .border(1.dp, Color.White.copy(alpha = 0.22f), CircleShape)
                        .clickable { onToggleMute() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = if (previewMuted) Icons.AutoMirrored.Rounded.VolumeOff else Icons.AutoMirrored.Rounded.VolumeUp,
                        contentDescription = if (previewMuted) "Unmute preview" else "Mute preview",
                        tint = Color.White,
                        modifier = Modifier.size(16.dp),
                    )
                }
                // Slim crimson preview progress hairline along thumbnail bottom
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .fillMaxWidth()
                        .height(2.5.dp)
                        .background(Color.White.copy(alpha = 0.22f)),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(previewProgress.coerceIn(0f, 1f))
                            .height(2.5.dp)
                            .background(YT_CRIMSON),
                    )
                }
            }
            if (counts) ThumbnailCounts(
                video = video,
                loadMissing = loadCounts,
                modifier = Modifier.align(Alignment.BottomStart).padding(10.dp).fillMaxWidth(0.70f),
            )
            val shownDuration = if (isPreviewActive && previewReady && !previewCountdown.isNullOrBlank()) {
                previewCountdown
            } else {
                durationLabel
            }
            if (shownDuration.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(10.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(Color.Black.copy(alpha = 0.78f))
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                ) {
                    Text(
                        text = shownDuration,
                        style = MooziacTimecodeStyle,
                        color = Color.White,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(11.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(YT_CRIMSON.copy(alpha = 0.22f)),
                contentAlignment = Alignment.Center,
            ) {
                if (avatarReq != null) {
                    AsyncImage(
                        model = avatarReq,
                        contentDescription = video.channelName,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Text(
                        text = video.channelName.take(1).uppercase().ifBlank { "Y" },
                        color = tokens.textPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 14.sp,
                    )
                }
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(
                    text = video.title,
                    color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    lineHeight = 20.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (metaText.isNotBlank()) {
                    Text(
                        text = metaText,
                        color = tokens.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            VideoMore(graph, video, short = video.kind == WebKind.SHORT)
        }
    }
}

/** Movable in-app video window. The MediaController keeps playing through the surface change. */
@Composable
fun FloatingYouTubeVideo(
    state: PlayerUiState,
    onExpand: () -> Unit,
    onTogglePlay: () -> Unit,
    onClose: () -> Unit,
    video: @Composable () -> Unit,
) {
    val track = state.currentTrack ?: return
    BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp)) {
        val width = minOf((maxWidth * 0.5f).coerceIn(168.dp, 248.dp), maxWidth, maxHeight * (16f / 9f))
        val height = width * (9f / 16f)
        val density = LocalDensity.current
        val maxX = with(density) { (maxWidth - width).toPx().coerceAtLeast(0f) }
        val maxY = with(density) { (maxHeight - height).toPx().coerceAtLeast(0f) }
        var position by remember(maxX, maxY) { mutableStateOf(Offset(maxX, maxY)) }
        val shape = RoundedCornerShape(14.dp)
        Box(
            Modifier.absoluteOffset { IntOffset(position.x.toInt(), position.y.toInt()) }
                .size(width, height)
                .shadow(10.dp, shape)
                .clip(shape)
                .background(Color.Black)
                .pointerInput(maxX, maxY) {
                    detectDragGestures { change, delta ->
                        change.consume()
                        position = Offset(
                            (position.x + delta.x).coerceIn(0f, maxX),
                            (position.y + delta.y).coerceIn(0f, maxY),
                        )
                    }
                },
        ) {
            if (state.isVideoMode) {
                video()
            } else {
                AsyncImage(
                    model = ArtworkUrl.highRes(track.artworkUrl, track.id, 480),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(Modifier.fillMaxSize().clickable(
                interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null, onClickLabel = "Expand video", onClick = onExpand))
            if (state.isLoading) {
                CircularProgressIndicator(color = Color.White, modifier = Modifier.align(Alignment.Center).size(24.dp))
            }
            IconButton(onClick = onClose, modifier = Modifier.align(Alignment.TopEnd)) {
                Icon(Icons.Rounded.Close, "Close video", tint = Color.White,
                    modifier = Modifier.background(Color.Black.copy(alpha = 0.56f), CircleShape).padding(5.dp).size(19.dp))
            }
            IconButton(onClick = onTogglePlay, modifier = Modifier.align(Alignment.BottomStart), enabled = !state.isLoading) {
                Icon(
                    if (state.showsPause) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    if (state.showsPause) "Pause video" else "Play video",
                    tint = Color.White,
                    modifier = Modifier.background(Color.Black.copy(alpha = 0.56f), CircleShape).padding(5.dp).size(21.dp),
                )
            }
        }
    }
}

/**
 * Full-screen Liquid Glass YouTube Watch Sheet (1080p adaptive video, SponsorBlock, PiP, Comments, Related).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun YouTubeWatchSheet(
    graph: AppGraph,
    state: PlayerUiState,
    shown: Boolean = true,
    onCollapse: () -> Unit,
    onSelectRelated: (YtVideoItem, List<YtVideoItem>) -> Unit,
    onTogglePlay: () -> Unit,
    onSeekTo: (Long) -> Unit,
    onNext: () -> Unit,
    onToggleLike: () -> Unit,
    onSetQuality: (Int) -> Unit,
    onToggleAudioOnly: () -> Unit,
    onSetSpeed: (Float) -> Unit,
    onEnterPip: () -> Unit,
) {
    val track = state.currentTrack ?: return
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val activity = context as? Activity

    var isFullscreen by remember { mutableStateOf(false) }
    var showQualitySheet by remember { mutableStateOf(false) }
    var showDownloadSheet by remember { mutableStateOf(false) }
    var showCommentsSheet by remember { mutableStateOf(false) }
    var showDescription by remember { mutableStateOf(false) }
    var selectedChannelId by remember { mutableStateOf<String?>(null) }
    var watchInfo by remember(track.id) { mutableStateOf<YtWatchInfo?>(null) }
    var voteCounts by remember(track.id) { mutableStateOf<YtVoteCounts?>(null) }
    val options = graph.videos.options
    val counts = !options.hideCounts && !options.focus
    val isDisliked = track.id in options.disliked
    val video = track.videoItem().copy(channelId = watchInfo?.channelId)
    var save by remember(track.id) { mutableStateOf(false) }
    var tools by remember(track.id) { mutableStateOf(false) }
    val extra = remember(track.id) { WatchTools() }
    if (shown) LoadVideoTools(graph, track.id, extra)
    val subtitle = if (extra.show) extra.cues.at(state.positionMs) else ""
    if (save) SaveVideo(graph, video) { save = false }
    if (tools) WatchMenu(graph, state, watchInfo, extra, onCollapse) { tools = false }
    var isSubscribed by remember(track.id) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val dragOffsetY = remember { Animatable(0f) }
    var screenHeightPx by remember { mutableFloatStateOf(1000f) }
    LaunchedEffect(shown) { if (shown) dragOffsetY.snapTo(0f) }

    fun finishSheetDrag(velY: Float) {
        scope.launch {
            if (dragOffsetY.value > 180f || velY > 850f) {
                onCollapse()
            } else {
                dragOffsetY.animateTo(
                    0f,
                    spring(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow),
                )
            }
        }
    }

    fun cancelSheetDrag() {
        scope.launch {
            dragOffsetY.animateTo(
                0f,
                spring(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow),
            )
        }
    }

    val sheetNestedScroll = remember(screenHeightPx) {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (dragOffsetY.value > 0f && available.y != 0f) {
                    val next = (dragOffsetY.value + available.y).coerceAtLeast(0f)
                    val consumed = next - dragOffsetY.value
                    scope.launch { dragOffsetY.snapTo(next) }
                    return Offset(0f, consumed)
                }
                return Offset.Zero
            }

            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                if (source == NestedScrollSource.UserInput && available.y > 0f) {
                    val next = (dragOffsetY.value + available.y).coerceAtLeast(0f)
                    scope.launch { dragOffsetY.snapTo(next) }
                    return Offset(0f, available.y)
                }
                return Offset.Zero
            }

            override suspend fun onPreFling(available: Velocity): Velocity {
                if (dragOffsetY.value > 0f) {
                    finishSheetDrag(available.y)
                    return available
                }
                return Velocity.Zero
            }
        }
    }

    LaunchedEffect(track.id) {
        val loadedWatch = withContext(Dispatchers.IO) { YouTube.ytWatch(track.id).getOrNull() }
        watchInfo = loadedWatch
        if (loadedWatch != null) isSubscribed = loadedWatch.isSubscribed
        if (counts) voteCounts = withContext(Dispatchers.IO) { YouTube.ytVotes(track.id).getOrNull() }
    }

    // Native YouTube-style rotation handling (read-only system Auto-Rotate check — never writes system settings):
    // - Entering fullscreen (button, swipe up, or rotation) locks SENSOR_LANDSCAPE.
    // - Exiting fullscreen (button, Back, swipe down, or upright rotation) snaps cleanly to PORTRAIT
    //   so it never stays stuck sideways when Auto-Rotate is OFF.
    // - Once held upright (and if Auto-Rotate is ON), releases back to UNSPECIFIED.
    val latestIsFullscreen by androidx.compose.runtime.rememberUpdatedState(isFullscreen)
    var forcePortraitUntilUpright by remember { mutableStateOf(false) }

    fun systemAutoRotateOn(): Boolean = runCatching {
        android.provider.Settings.System.getInt(
            context.contentResolver,
            android.provider.Settings.System.ACCELEROMETER_ROTATION,
            0,
        ) == 1
    }.getOrDefault(false)

    DisposableEffect(context, state.isVideoMode) {
        val listener = if (state.isVideoMode) {
            object : android.view.OrientationEventListener(context) {
                private var lastAngleState = 0 // 0=unknown, 1=portrait, 2=landscape
                override fun onOrientationChanged(orientation: Int) {
                    if (orientation == ORIENTATION_UNKNOWN) return
                    val isLandscapeAngle = (orientation in 60..120) || (orientation in 240..300)
                    val isPortraitAngle = orientation <= 25 || orientation >= 335
                    val autoOn = systemAutoRotateOn()

                    if (isPortraitAngle) {
                        if (forcePortraitUntilUpright) {
                            forcePortraitUntilUpright = false
                            if (!latestIsFullscreen) {
                                activity?.requestedOrientation = if (autoOn) {
                                    ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                                } else {
                                    ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                                }
                            }
                        }
                        if (latestIsFullscreen && lastAngleState == 2 && autoOn) {
                            isFullscreen = false
                        }
                        lastAngleState = 1
                    } else if (isLandscapeAngle) {
                        if (!latestIsFullscreen && lastAngleState == 1 && autoOn && !forcePortraitUntilUpright) {
                            isFullscreen = true
                        }
                        lastAngleState = 2
                    }
                }
            }.apply { if (canDetectOrientation()) enable() }
        } else null
        onDispose { listener?.disable() }
    }

    LaunchedEffect(isFullscreen) {
        if (isFullscreen) {
            forcePortraitUntilUpright = false
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            val autoOn = systemAutoRotateOn()
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            forcePortraitUntilUpright = autoOn
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    BackHandler(enabled = selectedChannelId != null) { selectedChannelId = null }
    BackHandler(enabled = showCommentsSheet && selectedChannelId == null) { showCommentsSheet = false }
    BackHandler(enabled = showDownloadSheet && !showCommentsSheet && selectedChannelId == null) { showDownloadSheet = false }
    BackHandler(enabled = showQualitySheet && !showCommentsSheet && !showDownloadSheet && selectedChannelId == null) { showQualitySheet = false }
    BackHandler(enabled = isFullscreen && !showCommentsSheet && !showQualitySheet && !showDownloadSheet && selectedChannelId == null) { isFullscreen = false }
    BackHandler(enabled = !isFullscreen && !showCommentsSheet && !showQualitySheet && !showDownloadSheet && selectedChannelId == null) { onCollapse() }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .onSizeChanged { if (it.height > 0) screenHeightPx = it.height.toFloat() }
            .graphicsLayer {
                if (!isFullscreen) {
                    val y = dragOffsetY.value
                    translationY = y
                    val frac = (y / (screenHeightPx * 0.6f)).coerceIn(0f, 1f)
                    val s = 1f - frac * 0.08f
                    scaleX = s
                    scaleY = s
                    if (frac > 0f) {
                        shape = RoundedCornerShape((frac * 32f).dp)
                        clip = true
                    } else {
                        clip = false
                    }
                }
            },
    ) {
        ArtworkMeshBackdrop(
            colors = state.meshColors,
            pureOledBlack = tokens.pureOledBlack,
            modifier = Modifier.fillMaxSize(),
        )

        if (isFullscreen) {
            Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
                VideoPlayerStage(
                    controller = graph.player.controller,
                    onTools = { tools = true }, subtitle = subtitle, board = extra.board,
                    isPlaying = state.showsPause,
                    positionMs = state.positionMs,
                    durationMs = state.durationMs,
                    speed = state.speed,
                    isFullscreen = true,
                    onTogglePlay = onTogglePlay,
                    onSeekBy = { delta -> onSeekTo((state.positionMs + delta).coerceAtLeast(0L)) },
                    onSeekTo = onSeekTo,
                    onSetSpeed = onSetSpeed,
                    onToggleFullscreen = { isFullscreen = false },
                    onNext = onNext,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .nestedScroll(sheetNestedScroll)
                    .pointerInput(screenHeightPx) {
                        val tracker = VelocityTracker()
                        detectVerticalDragGestures(
                            onDragStart = { tracker.resetTracking() },
                            onDragEnd = { finishSheetDrag(tracker.calculateVelocity().y) },
                            onDragCancel = { cancelSheetDrag() },
                        ) { change, dragAmount ->
                            tracker.addPosition(change.uptimeMillis, change.position)
                            val next = (dragOffsetY.value + dragAmount).coerceAtLeast(0f)
                            if (dragOffsetY.value > 0f || dragAmount > 0f) {
                                change.consume()
                                scope.launch { dragOffsetY.snapTo(next) }
                            }
                        }
                    }
                    .statusBarsPadding()
                    .navigationBarsPadding(),
            ) {
                // Subtle drag handle (no top arrow header — slide down to minimize)
                Box(
                    modifier = Modifier
                        .padding(top = 6.dp, bottom = 8.dp)
                        .align(Alignment.CenterHorizontally)
                        .size(width = 38.dp, height = 4.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.34f)),
                )

                // 16:9 Native Video Stage (wide container with clean side margin, not edge-to-edge)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 6.dp)
                        .aspectRatio(16f / 9f)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.Black),
                ) {
                    if (state.isVideoMode) {
                        VideoPlayerStage(
                            controller = graph.player.controller,
                            onTools = { tools = true }, subtitle = subtitle, board = extra.board,
                            isPlaying = state.showsPause,
                            positionMs = state.positionMs,
                            durationMs = state.durationMs,
                            speed = state.speed,
                            isFullscreen = false,
                            onTogglePlay = onTogglePlay,
                            onSeekBy = { delta -> onSeekTo((state.positionMs + delta).coerceAtLeast(0L)) },
                            onSeekTo = onSeekTo,
                            onSetSpeed = onSetSpeed,
                            onToggleFullscreen = { isFullscreen = true },
                            onNext = onNext,
                            onDragMinimizeDelta = { deltaY ->
                                val next = (dragOffsetY.value + deltaY).coerceAtLeast(0f)
                                scope.launch { dragOffsetY.snapTo(next) }
                            },
                            onDragMinimizeEnd = { velY -> finishSheetDrag(velY) },
                            onDragMinimizeCancel = { cancelSheetDrag() },
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        AsyncImage(
                            model = ArtworkUrl.highRes(track.artworkUrl, track.id, 1200),
                            contentDescription = track.title,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                        Box(
                            modifier = Modifier
                                .align(Alignment.Center)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.62f))
                                .padding(horizontal = 14.dp, vertical = 7.dp),
                        ) {
                            Text("Audio-Only Background Mode", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                    if (state.isLoading) {
                        CircularProgressIndicator(
                            color = YT_CRIMSON,
                            modifier = Modifier.align(Alignment.Center).size(32.dp),
                        )
                    } else if (!state.error.isNullOrBlank()) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.Center)
                                .clip(CircleShape)
                                .background(Color.Black.copy(alpha = 0.72f))
                                .border(1.dp, Color.White.copy(alpha = 0.25f), CircleShape)
                                .clickable { graph.player.retryCurrent() }
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                        ) {
                            Text("${state.error} • Tap to retry", color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }

                // Compact symbol utility strip directly under video:
                // Audio-Only | Like & Dislike | Quality | PiP (no Fullscreen button needed)
                val info = watchInfo
                val likeText = info?.likeCountText?.takeIf { it.isNotBlank() }
                    ?: voteCounts?.likes?.takeIf { it > 0L }?.let(::formatCompactCount)
                val dislikeText = voteCounts?.dislikes?.takeIf { it > 0L }?.let { "≈" + formatCompactCount(it) }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 8.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    VideoMore(graph, video, state.positionMs, Color.White)
                    WatchSymbolPill(icon = Icons.Rounded.Tune, contentDescription = "Playback tools", active = false,
                        onClick = { tools = true })
                    // Audio-Only symbol toggle
                    WatchSymbolPill(
                        icon = Icons.Rounded.Headphones,
                        contentDescription = "Audio only",
                        active = !state.isVideoMode,
                        onClick = onToggleAudioOnly,
                    )
                    // Segmented Like | Dislike symbol + count pill
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.12f))
                            .border(1.dp, Color.White.copy(alpha = 0.22f), CircleShape),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            modifier = Modifier
                                .clickable {
                                    onToggleLike()
                                }
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.ThumbUp,
                                contentDescription = "Like",
                                tint = if (track.isLiked) YT_CRIMSON else Color.White,
                                modifier = Modifier.size(16.dp),
                            )
                            if (counts && !likeText.isNullOrBlank()) {
                                Text(likeText, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                            }
                        }
                        Box(
                            modifier = Modifier
                                .width(1.dp)
                                .height(18.dp)
                                .background(Color.White.copy(alpha = 0.22f)),
                        )
                        Row(
                            modifier = Modifier
                                .clickable {
                                    graph.player.rateVideo(track, false, !isDisliked)
                                }
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.ThumbDown,
                                contentDescription = "Dislike",
                                tint = if (isDisliked) YT_CRIMSON else Color.White,
                                modifier = Modifier.size(16.dp),
                            )
                            if (counts && !dislikeText.isNullOrBlank()) {
                                Text(dislikeText, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                            }
                        }
                    }
                    // Quality symbol + compact badge
                    WatchSymbolPill(
                        icon = Icons.Rounded.HighQuality,
                        contentDescription = "Quality",
                        badgeText = if (state.videoQualityHeight <= 0) "Auto" else "${state.videoQualityHeight}p",
                        active = false,
                        onClick = { showQualitySheet = true },
                    )
                    // PiP mode symbol
                    WatchSymbolPill(
                        icon = Icons.Rounded.PictureInPictureAlt,
                        contentDescription = "PiP mode",
                        active = false,
                        onClick = onEnterPip,
                    )
                }

                // Scrollable Details (Title + Subscribe), Secondary Action Pills (Save, Comments, Speed, Download, Share), Related Videos
                LazyColumn(
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    item {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(18.dp))
                                .background(Color.White.copy(alpha = 0.08f))
                                .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(18.dp))
                                .clickable { showDescription = !showDescription }
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = info?.title?.ifBlank { track.title } ?: track.title,
                                color = Color.White,
                                fontFamily = AppDisplayFontFamily,
                                fontSize = 17.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            val stats = listOfNotNull(
                                info?.viewCountText?.takeIf { counts && it.isNotBlank() },
                                info?.publishedText?.takeIf { it.isNotBlank() },
                            ).joinToString(" • ")
                            if (stats.isNotBlank()) {
                                Text(stats, color = Color.White.copy(0.72f), fontSize = 12.5.sp)
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                val chId = info?.channelId.orEmpty()
                                Row(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(12.dp))
                                        .clickable(enabled = chId.isNotBlank()) {
                                            selectedChannelId = chId
                                        }
                                        .padding(vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    val avatar = info?.channelAvatarUrl.orEmpty()
                                    if (avatar.isNotBlank()) {
                                        AsyncImage(
                                            model = avatar,
                                            contentDescription = info?.channelName,
                                            contentScale = ContentScale.Crop,
                                            modifier = Modifier.size(32.dp).clip(CircleShape),
                                        )
                                    }
                                    Column(modifier = Modifier.weight(1f, fill = false)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text(
                                                text = info?.channelName?.ifBlank { track.artist } ?: track.artist,
                                                color = Color.White,
                                                fontWeight = FontWeight.SemiBold,
                                                fontSize = 14.sp,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            if (chId.isNotBlank()) {
                                                Icon(
                                                    imageVector = Icons.Rounded.ChevronRight,
                                                    contentDescription = "Open channel",
                                                    tint = Color.White.copy(alpha = 0.65f),
                                                    modifier = Modifier.size(16.dp),
                                                )
                                            }
                                        }
                                        val subText = info?.subscriberCountText.orEmpty()
                                        if (subText.isNotBlank()) {
                                            Text(subText, color = Color.White.copy(0.65f), fontSize = 11.5.sp, maxLines = 1)
                                        }
                                    }
                                }
                                if (chId.isNotBlank()) {
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (isSubscribed) Color.White.copy(alpha = 0.16f) else Color.White)
                                            .border(
                                                1.dp,
                                                if (isSubscribed) Color.White.copy(alpha = 0.25f) else Color.Transparent,
                                                CircleShape,
                                            )
                                            .clickable {
                                                if (YouTube.cookie.isNullOrBlank()) {
                                                    Toast.makeText(context, "Sign in with Google to subscribe", Toast.LENGTH_SHORT).show()
                                                } else {
                                                    scope.subscribe(context, chId, !isSubscribed) { isSubscribed = it }
                                                }
                                            }
                                            .padding(horizontal = 13.dp, vertical = 7.dp),
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                            if (isSubscribed) {
                                                Icon(Icons.Rounded.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(14.dp))
                                            }
                                            Text(
                                                text = if (isSubscribed) "Subscribed" else "Subscribe",
                                                color = if (isSubscribed) Color.White else Color.Black,
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.Bold,
                                            )
                                        }
                                    }
                                }
                            }
                            AnimatedVisibility(visible = showDescription && !info?.description.isNullOrBlank()) {
                                Text(
                                    text = info?.description.orEmpty(),
                                    color = Color.White.copy(0.80f),
                                    fontSize = 12.5.sp,
                                    lineHeight = 18.sp,
                                    modifier = Modifier.padding(top = 6.dp),
                                )
                            }
                        }
                    }

                    // Secondary Action Pills Row (Save, Comments, Speed, Download, Share)
                    item {
                        Row(
                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            val saved = graph.videos.library.lists[SAVED].orEmpty().any { it.id == track.id }
                            WatchActionPill(icon = if (saved) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                label = if (saved) "Saved" else "Save", active = saved, onClick = { save = true })
                            if (!options.focus && !options.hideComments) WatchActionPill(
                                icon = Icons.AutoMirrored.Rounded.Comment, label = "Comments",
                                active = false, onClick = { showCommentsSheet = true })
                            WatchActionPill(
                                icon = Icons.Rounded.Speed,
                                label = "${if (state.speed == 1f) "1" else state.speed}×",
                                active = state.speed != 1f,
                                onClick = {
                                    val nextIdx = (SPEED_STEPS.indexOfFirst { kotlin.math.abs(it - state.speed) < 0.05f } + 1) % SPEED_STEPS.size
                                    onSetSpeed(SPEED_STEPS[nextIdx])
                                },
                            )
                            WatchActionPill(
                                icon = Icons.Rounded.Download,
                                label = "Download",
                                active = false,
                                onClick = { showDownloadSheet = true },
                            )
                            WatchActionPill(
                                icon = Icons.Rounded.Share,
                                label = "Share",
                                active = false,
                                onClick = {
                                    val share = Intent(Intent.ACTION_SEND).apply {
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_TEXT, "${track.title}\nhttps://youtube.com/watch?v=${track.id}")
                                    }
                                    context.startActivity(Intent.createChooser(share, "Share Video"))
                                },
                            )
                        }
                    }

                    val related = if (options.focus || options.hideRelated) emptyList() else
                        info?.related.orEmpty().filter { options.allows(it) }
                    if (related.isNotEmpty()) {
                        item {
                            Text(
                                text = "Up Next",
                                color = Color.White,
                                fontFamily = AppDisplayFontFamily,
                                fontSize = 18.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                        items(related, key = { it.id }) { rel ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(Color.White.copy(alpha = 0.06f))
                                    .clickable { onSelectRelated(rel, related) }
                                    .padding(8.dp),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .width(126.dp)
                                        .aspectRatio(16f / 9f)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(Color.Black),
                                ) {
                                    AsyncImage(
                                        model = rel.thumbnailUrl,
                                        contentDescription = rel.title,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                    if (counts) ThumbnailCounts(
                                        video = rel,
                                        compact = true,
                                        modifier = Modifier.align(Alignment.TopStart).padding(4.dp),
                                    )
                                    val relDur = rel.durationText.ifBlank { formatSec(rel.durationSec) }
                                    if (relDur.isNotBlank()) {
                                        Box(
                                            modifier = Modifier
                                                .align(Alignment.BottomEnd)
                                                .padding(4.dp)
                                                .clip(RoundedCornerShape(5.dp))
                                                .background(Color.Black.copy(alpha = 0.76f))
                                                .padding(horizontal = 5.dp, vertical = 2.dp),
                                        ) {
                                            Text(relDur, style = MooziacTimecodeStyle, color = Color.White, fontSize = 10.sp)
                                        }
                                    }
                                }
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(rel.title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Text(
                                        rel.channelName,
                                        color = Color.White.copy(0.68f),
                                        fontSize = 11.5.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                VideoMore(graph, rel, tint = Color.White)
                            }
                        }
                    }
                }
            }
        }
    }

    if (showQualitySheet) {
        val heights = state.availableVideoHeights.ifEmpty { listOf(1080, 720, 480, 360) }
        ModalBottomSheet(onDismissRequest = { showQualitySheet = false }, containerColor = tokens.dialogSurface) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("Video Quality", color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                val autoSelected = state.videoQualityHeight <= 0
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (autoSelected) YT_CRIMSON.copy(alpha = 0.16f) else tokens.fieldFill)
                        .clickable {
                            onSetQuality(0)
                            showQualitySheet = false
                        }
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Auto (Recommended)", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold)
                    if (autoSelected) Text("Active", color = YT_CRIMSON, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }
                heights.forEach { h ->
                    val selected = state.videoQualityHeight == h
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(if (selected) YT_CRIMSON.copy(alpha = 0.16f) else tokens.fieldFill)
                            .clickable {
                                onSetQuality(h)
                                showQualitySheet = false
                            }
                            .padding(horizontal = 16.dp, vertical = 13.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("${h}p${if (h >= 1080) " HD" else ""}", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold)
                        if (selected) Text("Active", color = YT_CRIMSON, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                    }
                }
            }
        }
    }

    if (showDownloadSheet) {
        ModalBottomSheet(onDismissRequest = { showDownloadSheet = false }, containerColor = tokens.dialogSurface) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("Download Format", color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Text("Choose video or audio-only download", color = tokens.textSecondary, fontSize = 12.5.sp)
                Spacer(Modifier.height(4.dp))
                val choices = listOf(
                    DownloadFormat.MP4_VIDEO to "Video (MP4 • up to 1080p)",
                    DownloadFormat.M4A to "Audio Only (M4A • AAC)",
                    DownloadFormat.MP3 to "Audio Only (MP3)",
                    DownloadFormat.OPUS to "Audio Only (Opus • Best Quality)",
                )
                choices.forEach { (fmt, label) ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.fieldFill)
                            .border(1.dp, tokens.glassBorder, RoundedCornerShape(14.dp))
                            .clickable {
                                showDownloadSheet = false
                                graph.ytDlp.enqueueTrack(track, fmt)
                                Toast.makeText(context, "Downloading ${fmt.label}…", Toast.LENGTH_SHORT).show()
                            }
                            .padding(horizontal = 16.dp, vertical = 13.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(label, color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        Icon(Icons.Rounded.Download, contentDescription = null, tint = YT_CRIMSON, modifier = Modifier.size(18.dp))
                    }
                }
            }
        }
    }

    if (showCommentsSheet) {
        YouTubeCommentsSheet(
            id = track.id, seek = onSeekTo,
            onDismiss = { showCommentsSheet = false },
        )
    }

    selectedChannelId?.let { chId ->
        YouTubeChannelSheet(
            graph = graph, channelId = chId,
            onDismiss = { selectedChannelId = null },
            onSelectVideo = { vid, list ->
                selectedChannelId = null
                onSelectRelated(vid, list)
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun YouTubeChannelSheet(
    graph: AppGraph,
    channelId: String,
    onDismiss: () -> Unit,
    onSelectVideo: (YtVideoItem, List<YtVideoItem>) -> Unit,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var channel by remember(channelId) { mutableStateOf<YtChannelInfo?>(null) }
    var isLoading by remember(channelId) { mutableStateOf(true) }
    var isSortLoading by remember(channelId) { mutableStateOf(false) }
    var isLoadingMore by remember(channelId) { mutableStateOf(false) }
    var isSub by remember(channelId) { mutableStateOf(false) }
    var expandAbout by remember(channelId) { mutableStateOf(false) }
    var channelSearch by remember(channelId) { mutableStateOf("") }
    var selectedSort by remember(channelId) { mutableStateOf("Latest") }
    var displayVideos by remember(channelId) { mutableStateOf<List<YtVideoItem>>(emptyList()) }
    var nextContinuation by remember(channelId) { mutableStateOf<String?>(null) }

    LaunchedEffect(channelId) {
        isLoading = true
        val loaded = withContext(Dispatchers.IO) { YouTube.ytChannel(channelId).getOrNull() }
        channel = loaded
        if (loaded != null) {
            isSub = loaded.isSubscribed
            displayVideos = loaded.videos
            nextContinuation = loaded.continuation
        }
        isLoading = false
    }

    fun applySort(sortLabel: String) {
        val ch = channel ?: return
        if (selectedSort == sortLabel && !isSortLoading) return
        selectedSort = sortLabel
        val chip = ch.sortChips.firstOrNull { it.label.equals(sortLabel, ignoreCase = true) }
        if (chip != null && chip.continuation.isNotBlank()) {
            isSortLoading = true
            scope.launch {
                val sorted = withContext(Dispatchers.IO) {
                    YouTube.ytChannel(channelId, continuation = chip.continuation).getOrNull()
                }
                if (selectedSort == sortLabel && sorted != null && sorted.videos.isNotEmpty()) {
                    displayVideos = sorted.videos
                    nextContinuation = sorted.continuation
                }
                isSortLoading = false
            }
        } else if (sortLabel == "Latest") {
            displayVideos = ch.videos
            nextContinuation = ch.continuation
        } else if (sortLabel == "Popular") {
            displayVideos = ch.videos.sortedByDescending { parseViewSortKey(it.viewCountText) }
            nextContinuation = null
        } else {
            displayVideos = ch.videos.reversed()
            nextContinuation = null
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = tokens.dialogSurface,
    ) {
        val ch = channel
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .height(620.dp),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (isLoading && ch == null) {
                item {
                    Box(modifier = Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = YT_CRIMSON)
                    }
                }
            } else if (ch == null) {
                item {
                    Text("Unable to load channel info.", color = tokens.textSecondary, modifier = Modifier.padding(24.dp))
                }
            } else {
                if (ch.bannerUrl.isNotBlank()) {
                    item {
                        AsyncImage(
                            model = ch.bannerUrl,
                            contentDescription = ch.title,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(104.dp)
                                .clip(RoundedCornerShape(16.dp)),
                        )
                    }
                }
                item {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        if (ch.avatarUrl.isNotBlank()) {
                            AsyncImage(
                                model = ch.avatarUrl,
                                contentDescription = ch.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .size(62.dp)
                                    .clip(CircleShape)
                                    .border(1.5.dp, tokens.glassBorder, CircleShape),
                            )
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = ch.title.ifBlank { "Channel" },
                                color = tokens.textPrimary,
                                fontFamily = AppDisplayFontFamily,
                                fontSize = 19.sp,
                                fontWeight = FontWeight.Bold,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val meta = listOfNotNull(
                                ch.handle.takeIf { it.isNotBlank() },
                                ch.subscriberCountText.takeIf { it.isNotBlank() },
                                ch.videoCountText.takeIf { it.isNotBlank() },
                            ).joinToString(" • ")
                            if (meta.isNotBlank()) {
                                Text(meta, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 2)
                            }
                        }
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (isSub) tokens.glassStrongFill else YT_CRIMSON)
                                .clickable {
                                    if (YouTube.cookie.isNullOrBlank()) {
                                        Toast.makeText(context, "Sign in with Google to subscribe", Toast.LENGTH_SHORT).show()
                                    } else {
                                        scope.subscribe(context, channelId, !isSub) { isSub = it }
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 8.dp),
                        ) {
                            Text(
                                text = if (isSub) "Subscribed" else "Subscribe",
                                color = if (isSub) tokens.textPrimary else Color.White,
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                }
                item {
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        listOf("Shorts" to "shorts", "Live" to "streams", "Playlists" to "playlists", "Posts" to "posts", "Report" to "about")
                            .filterNot { it.first == "Shorts" && (graph.videos.options.focus || graph.videos.options.hideShorts) }
                            .forEach { (label, path) -> TextButton(onClick = {
                                context.openVideoLink("https://www.youtube.com/channel/$channelId/$path")
                            }) { Text("$label ↗") } }
                    }
                    OutlinedTextField(channelSearch, { channelSearch = it }, Modifier.fillMaxWidth(),
                        singleLine = true, label = { Text("Search loaded videos") })
                }
                if (ch.description.isNotBlank()) {
                    item {
                        Text(
                            text = ch.description,
                            color = tokens.textSecondary,
                            fontSize = 12.5.sp,
                            lineHeight = 18.sp,
                            maxLines = if (expandAbout) Int.MAX_VALUE else 3,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(tokens.fieldFill)
                                .clickable { expandAbout = !expandAbout }
                                .padding(12.dp),
                        )
                    }
                }
                if (ch.videos.isNotEmpty() || displayVideos.isNotEmpty()) {
                    item {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = "Videos",
                                color = tokens.textPrimary,
                                fontFamily = AppDisplayFontFamily,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                listOf("Latest", "Popular", "Oldest").forEach { sortLabel ->
                                    val active = selectedSort == sortLabel
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (active) YT_CRIMSON else tokens.fieldFill)
                                            .border(1.dp, if (active) YT_CRIMSON else tokens.glassBorder, CircleShape)
                                            .clickable { applySort(sortLabel) }
                                            .padding(horizontal = 10.dp, vertical = 5.dp),
                                    ) {
                                        Text(
                                            text = sortLabel,
                                            color = if (active) Color.White else tokens.textSecondary,
                                            fontSize = 11.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if (isSortLoading) {
                        item {
                            Box(modifier = Modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(color = YT_CRIMSON, modifier = Modifier.size(26.dp))
                            }
                        }
                    } else {
                        items(displayVideos.filter { it.title.contains(channelSearch.trim(), true) }, key = { it.id }) { vid ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(tokens.fieldFill)
                                    .clickable { onSelectVideo(vid, displayVideos) }
                                    .padding(8.dp),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .width(126.dp)
                                        .aspectRatio(16f / 9f)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(Color.Black),
                                ) {
                                    AsyncImage(
                                        model = ArtworkUrl.highRes(vid.thumbnailUrl, vid.id, 480),
                                        contentDescription = vid.title,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                    if (!graph.videos.options.hideCounts && !graph.videos.options.focus) ThumbnailCounts(
                                        video = vid,
                                        compact = true,
                                        modifier = Modifier.align(Alignment.TopStart).padding(4.dp),
                                    )
                                    val vidDur = vid.durationText.ifBlank { formatSec(vid.durationSec) }
                                    if (vidDur.isNotBlank()) {
                                        Box(
                                            modifier = Modifier
                                                .align(Alignment.BottomEnd)
                                                .padding(4.dp)
                                                .clip(RoundedCornerShape(5.dp))
                                                .background(Color.Black.copy(alpha = 0.78f))
                                                .padding(horizontal = 5.dp, vertical = 1.dp),
                                        ) {
                                            Text(vidDur, style = MooziacTimecodeStyle, color = Color.White, fontSize = 10.sp)
                                        }
                                    }
                                }
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(
                                        text = vid.title,
                                        color = tokens.textPrimary,
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    val sub = vid.publishedTimeText
                                    if (sub.isNotBlank()) {
                                        Text(sub, color = tokens.textSecondary, fontSize = 11.5.sp, maxLines = 1)
                                    }
                                }
                                VideoMore(graph, vid.copy(channelId = channelId))
                            }
                        }
                        if (!nextContinuation.isNullOrBlank()) {
                            item {
                                Box(
                                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (isLoadingMore) {
                                        CircularProgressIndicator(color = YT_CRIMSON, modifier = Modifier.size(22.dp))
                                    } else {
                                        Box(
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(tokens.glassStrongFill)
                                                .border(1.dp, tokens.glassBorder, CircleShape)
                                                .clickable {
                                                    val tok = nextContinuation ?: return@clickable
                                                    isLoadingMore = true
                                                    scope.launch {
                                                        val more = withContext(Dispatchers.IO) {
                                                            YouTube.ytChannel(channelId, continuation = tok).getOrNull()
                                                        }
                                                        if (more != null) {
                                                            displayVideos = (displayVideos + more.videos).distinctBy { it.id }
                                                            nextContinuation = more.continuation
                                                        } else {
                                                            nextContinuation = null
                                                        }
                                                        isLoadingMore = false
                                                    }
                                                }
                                                .padding(horizontal = 16.dp, vertical = 7.dp),
                                        ) {
                                            Text("Load more", color = tokens.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun parseViewSortKey(viewText: String): Double {
    val clean = viewText.lowercase().replace(",", "").trim()
    val num = Regex("""[\d.]+""").find(clean)?.value?.toDoubleOrNull() ?: return 0.0
    return when {
        'b' in clean -> num * 1_000_000_000.0
        'm' in clean -> num * 1_000_000.0
        'k' in clean -> num * 1_000.0
        else -> num
    }
}

internal fun formatCompactCount(count: Long): String = when {
    count >= 1_000_000_000L -> String.format("%.1fB", count / 1_000_000_000.0).replace(".0", "")
    count >= 1_000_000L -> String.format("%.1fM", count / 1_000_000.0).replace(".0", "")
    count >= 1_000L -> String.format("%.1fK", count / 1_000.0).replace(".0", "")
    else -> count.toString()
}

@Composable
private fun WatchSymbolPill(
    icon: ImageVector,
    contentDescription: String,
    active: Boolean,
    badgeText: String? = null,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (active) YT_CRIMSON else Color.White.copy(alpha = 0.12f))
            .border(1.dp, if (active) YT_CRIMSON else Color.White.copy(alpha = 0.22f), CircleShape)
            .clickable { onClick() }
            .padding(horizontal = if (badgeText != null) 12.dp else 13.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(icon, contentDescription = contentDescription, tint = Color.White, modifier = Modifier.size(18.dp))
        if (!badgeText.isNullOrBlank()) {
            Text(badgeText, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    }
}

@Composable
private fun WatchActionPill(
    icon: ImageVector,
    label: String,
    active: Boolean,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (active) YT_CRIMSON else Color.White.copy(alpha = 0.12f))
            .border(1.dp, if (active) YT_CRIMSON else Color.White.copy(alpha = 0.22f), CircleShape)
            .clickable { onClick() }
            .padding(horizontal = 13.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(icon, contentDescription = label, tint = Color.White, modifier = Modifier.size(16.dp))
        Text(label, color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

private fun formatSec(sec: Int): String {
    if (sec <= 0) return ""
    val h = sec / 3600
    val m = (sec % 3600) / 60
    val s = sec % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}
