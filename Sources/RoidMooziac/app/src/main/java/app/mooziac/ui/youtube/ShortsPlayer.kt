package app.mooziac.ui.youtube

import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Comment
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.ThumbDown
import androidx.compose.material.icons.rounded.ThumbUp
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import app.mooziac.AppGraph
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.download.DownloadFormat
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.YtVoteCounts
import app.mooziac.innertube.YtWatchInfo
import app.mooziac.innertube.models.comment.CommentThreadRenderer
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Native-style Shorts: autoplay, loop, swipe up for the next one, tap to pause, Like/Dislike/Comments/Channel/Subscribe/Download/Share. */
@OptIn(ExperimentalMaterial3Api::class)
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun ShortsPlayer(
    graph: AppGraph,
    videos: List<YtVideoItem>,
    isLoading: Boolean,
    feedGeneration: Int,
    bottomPadding: Dp,
    isRefreshing: Boolean,
    watchExpanded: Boolean,
    onNearEnd: () -> Unit,
    onRefresh: () -> Unit,
    onOpenVideo: (YtVideoItem, List<YtVideoItem>) -> Unit = { _, _ -> },
    onClose: () -> Unit,
) {
    val context = LocalContext.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val pullState = rememberPullToRefreshState()
    val mainState by graph.player.displayState.collectAsState()
    val lowPower = app.mooziac.ui.theme.LocalLowPower.current
    val playback = remember(graph, lowPower) { ShortsPlayback(context, graph, lowPower) }
    val owner = context as? LifecycleOwner
    var foreground by remember {
        mutableStateOf(owner?.lifecycle?.currentState?.isAtLeast(Lifecycle.State.RESUMED) != false)
    }

    // Per-Short native metadata (channel, like/dislike counts, subscribe, comments)
    val watchInfoMap = remember { mutableStateMapOf<String, YtWatchInfo>() }
    val votesMap = remember { mutableStateMapOf<String, YtVoteCounts>() }
    val likedMap = remember { mutableStateMapOf<String, Boolean>() }
    val options = graph.videos.options
    val counts = !options.focus && !options.hideCounts
    var more by remember { mutableStateOf(false) }
    var settings by remember { mutableStateOf(false) }
    var commentPlayer by remember { mutableStateOf<androidx.media3.common.Player?>(null) }
    val subscribedMap = remember { mutableStateMapOf<String, Boolean>() }

    var commentsVideoId by remember { mutableStateOf<String?>(null) }
    var selectedChannelId by remember { mutableStateOf<String?>(null) }

    BackHandler(enabled = selectedChannelId != null) { selectedChannelId = null }
    BackHandler(enabled = commentsVideoId != null && selectedChannelId == null) { commentsVideoId = null }
    BackHandler(enabled = commentsVideoId == null && selectedChannelId == null) { onClose() }

    // A regular video opened from a channel takes precedence until its watch sheet closes.
    LaunchedEffect(watchExpanded, mainState.isLoading) {
        if (!watchExpanded) graph.player.controller?.pause()
    }

    DisposableEffect(playback, owner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) {
                foreground = false
                playback.slots.forEach { it.setActive(false) }
            }
            if (event == Lifecycle.Event.ON_RESUME) foreground = true
        }
        owner?.lifecycle?.addObserver(observer)
        view.keepScreenOn = true
        onDispose {
            view.keepScreenOn = false
            owner?.lifecycle?.removeObserver(observer)
            playback.release()
        }
    }

    PullToRefreshBox(
        isRefreshing = isRefreshing,
        onRefresh = onRefresh,
        state = pullState,
        modifier = Modifier.fillMaxSize(),
        indicator = {
            PullToRefreshDefaults.Indicator(
                state = pullState,
                isRefreshing = isRefreshing,
                color = Color.White,
                containerColor = Color.Black,
                modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding(),
            )
        },
    ) {
        Box(Modifier.fillMaxSize().background(Color.Black).padding(bottom = bottomPadding)) {
            if (isLoading || videos.isEmpty()) {
                LaunchedEffect(playback) { playback.slots.forEach { it.clear() } }
                if (isLoading) {
                    CircularProgressIndicator(color = Color.White, modifier = Modifier.align(Alignment.Center))
                } else {
                    Text("No Shorts found", color = Color.White, modifier = Modifier.align(Alignment.Center))
                }
            } else {
                val pager = rememberPagerState(pageCount = { videos.size })
                val pageIndex = pager.currentPage
                val currentId = videos.getOrNull(pageIndex)?.id
                val settledId = videos.getOrNull(pager.settledPage)?.id
                val slots = playback.slots
                val current = slots[pageIndex % slots.size]
                val next = slots[(pageIndex + 1) % slots.size]
                val nextId = videos.getOrNull(pageIndex + 1)?.id
                val previousId = videos.getOrNull(pageIndex - 1)?.id
                val player = current.player
                val currentReady = current.id == currentId && current.ready
                val readyId = current.id?.takeIf { current.rendered && it == currentId }
                var paused by remember(currentId) { mutableStateOf(false) }
                LaunchedEffect(settledId) {
                    val short = videos.getOrNull(pager.settledPage) ?: return@LaunchedEffect
                    if (short.id !in likedMap) likedMap[short.id] = withContext(Dispatchers.IO) {
                        graph.accountSync.isLiked(short.toMooziacTrack(), true)
                    }
                }
                val canPlay = foreground && !watchExpanded && !mainState.isPlaying && !more && !settings &&
                    commentsVideoId == null && selectedChannelId == null
                var boost by remember(currentId) { mutableStateOf(false) }
                LaunchedEffect(player, currentId, options.shortSpeed, boost) {
                    player.setPlaybackSpeed(if (boost) 2f else options.shortSpeed)
                }
                DisposableEffect(player, currentId, options.autoShorts, canPlay, nextId) {
                    val listener = object : androidx.media3.common.Player.Listener {
                        override fun onPositionDiscontinuity(oldPosition: androidx.media3.common.Player.PositionInfo,
                            newPosition: androidx.media3.common.Player.PositionInfo, reason: Int) {
                            if (options.autoShorts && canPlay && nextId != null && reason == androidx.media3.common.Player.DISCONTINUITY_REASON_AUTO_TRANSITION &&
                                !pager.isScrollInProgress && pager.settledPage == pageIndex)
                                scope.launch { pager.animateScrollToPage(pageIndex + 1) }
                        }
                    }
                    player.addListener(listener)
                    onDispose { player.removeListener(listener) }
                }

                // Page modulo pool size keeps the same player and buffer when a neighbor becomes visible.
                slots.forEach { slot ->
                    key(slot) {
                        val target = when {
                            watchExpanded -> null
                            slot === current -> currentId
                            playback.singleDecoder || lowPower || !foreground -> null
                            slot === next && (slot.id == nextId || (currentReady && canPlay && !paused)) -> nextId
                            slot !== next && slot.id == previousId -> previousId
                            else -> null
                        }
                        LaunchedEffect(target, slot.retryGeneration) {
                            if (target == null) {
                                slot.clear()
                            } else {
                                // Avoid starting network work for pages crossed during a rapid fling.
                                if (slot === current && slot.id != target && pager.isScrollInProgress) delay(60)
                                slot.prepare(target, playback)
                            }
                        }
                    }
                }

                // Silence the old page before enabling the new one, including during a fast fling.
                SideEffect {
                    slots.forEach { if (it !== current) it.setActive(false) }
                    current.setActive(canPlay && !paused && currentId != null && current.id == currentId && !current.failed)
                }
                LaunchedEffect(currentId, current.failed) {
                    if (current.id != currentId || !current.failed || currentId == null) return@LaunchedEffect
                    if (current.decoderFailed) playback.singleDecoder = true
                    if (!current.retried) {
                        graph.streamResolver.invalidateShort(currentId)
                        current.retry()
                    }
                }
                val warmId = when {
                    !currentReady || !canPlay || paused || lowPower || pager.isScrollInProgress || !playback.canWarmStart() -> null
                    playback.singleDecoder -> nextId
                    next.ready && next.id == nextId -> videos.getOrNull(pageIndex + 2)?.id
                    else -> null
                }
                LaunchedEffect(warmId) {
                    if (warmId != null) {
                        delay(400)
                        playback.warmStart(warmId, playback.targetHeight())
                    }
                }
    
                // A refreshed list starts from its first item instead of silently retaining an old page index.
                LaunchedEffect(feedGeneration) {
                    if (videos.isNotEmpty()) pager.scrollToPage(0)
                }
    
                val currentWatchInfo = currentId?.let { watchInfoMap[it] }
                LaunchedEffect(settledId, readyId, currentWatchInfo, watchExpanded) {
                    val id = currentId ?: return@LaunchedEffect
                    val item = videos.firstOrNull { it.id == id } ?: return@LaunchedEffect
                    if (readyId != id || watchExpanded || settledId != id) return@LaunchedEffect
                    val track = item.toMooziacTrack().copy(
                        title = currentWatchInfo?.title?.takeIf { it.isNotBlank() } ?: item.title,
                        artist = currentWatchInfo?.channelName?.takeIf { it.isNotBlank() } ?: item.channelName,
                    )
                    graph.ytTaste.recordWatch(track)
                    while (currentId == id) {
                        if (player.isPlaying) {
                            val duration = player.duration.takeIf { it > 0L } ?: item.durationSec * 1000L
                            val threshold = minOf(20_000L, duration * 3L / 10L).coerceAtLeast(5_000L)
                            if (threshold > 0L && player.currentPosition >= threshold) {
                                graph.ytTaste.markEngaged(id)
                                break
                            }
                        }
                        kotlinx.coroutines.delay(500L)
                    }
                }
    
                LaunchedEffect(settledId, watchExpanded) {
                    if (watchExpanded) return@LaunchedEffect
                    val id = settledId ?: return@LaunchedEffect
                    // Fetch native YouTube watch metadata (channel, avatar, like count) + RYD votes concurrently
                    launch(Dispatchers.IO) {
                        if (!watchInfoMap.containsKey(id)) {
                            YouTube.ytWatch(id).getOrNull()?.let { info ->
                                withContext(Dispatchers.Main) {
                                    watchInfoMap[id] = info
                                    if (info.channelId.isNotBlank() && !subscribedMap.containsKey(info.channelId)) {
                                        subscribedMap[info.channelId] = info.isSubscribed
                                    }
                                }
                            }
                        }
                        if (counts && !votesMap.containsKey(id)) {
                            YouTube.ytVotes(id).getOrNull()?.let { votes ->
                                withContext(Dispatchers.Main) { votesMap[id] = votes }
                            }
                        }
                    }
                }

                LaunchedEffect(pager.settledPage, videos.size) {
                    if (pager.settledPage >= videos.size - 3) onNearEnd()
                }
    
                VerticalPager(
                    state = pager,
                    key = { videos[it].id },
                    beyondViewportPageCount = 1,
                    modifier = Modifier.fillMaxSize(),
                ) { page ->
                    val short = videos[page]
                    val slot = slots[page % slots.size]
                    val bound = slot.id == short.id
                    val active = short.id == currentId && bound
                    val info = watchInfoMap[short.id]
                    val votes = votesMap[short.id]
                    val isLiked = likedMap[short.id] == true
                    val isDisliked = short.id in options.disliked
                    val chId = info?.channelId ?: short.channelId.orEmpty()
                    val channelName = info?.channelName?.takeIf { it.isNotBlank() }
                        ?: short.channelName.takeIf { it.isNotBlank() && it != "YouTube Shorts" }
                        ?: "YouTube"
                    val channelAvatar = info?.channelAvatarUrl?.takeIf { it.isNotBlank() } ?: short.channelAvatarUrl
                    val isSubscribed = chId.isNotBlank() && subscribedMap[chId] == true
    
                    fun like(value: Boolean) {
                        likedMap[short.id] = value
                        graph.player.rateVideo(short.toMooziacTrack(), value, false)
                    }
                    val doubleLike by rememberUpdatedState { if (!isLiked) like(true) }
                    Box(
                        Modifier.fillMaxSize().pointerInput(active, short.id) {
                            if (active) awaitEachGesture {
                                awaitFirstDown(false, PointerEventPass.Final)
                                try {
                                    do {
                                        val e = awaitPointerEvent(PointerEventPass.Final)
                                    } while (e.changes.any { it.pressed })
                                } finally { boost = false }
                            }
                        }.pointerInput(active, short.id) {
                            if (active) detectTapGestures(
                                onTap = { paused = !paused },
                                onDoubleTap = { doubleLike() },
                                onLongPress = { boost = true },
                            )
                        },
                    ) {
                        if (bound) {
                            AndroidView(
                                factory = {
                                    PlayerView(it).apply {
                                        useController = false
                                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                                    }
                                },
                                update = { it.player = slot.player },
                                onReset = { it.player = null },
                                onRelease = { it.player = null },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        if (!bound || !slot.rendered) {
                            AsyncImage(
                                model = short.thumbnailUrl,
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        // Subtle bottom gradient scrim for native readability over bright Shorts
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .fillMaxWidth()
                                .height(260.dp)
                                .background(
                                    Brush.verticalGradient(
                                        colors = listOf(Color.Transparent, Color.Black.copy(alpha = 0.82f)),
                                    ),
                                ),
                        )
                        if (active && slot.failed && slot.retried) {
                            TextButton(onClick = {
                                graph.streamResolver.invalidateShort(short.id)
                                slot.retry()
                            }, modifier = Modifier.align(Alignment.Center)) {
                                Text("Couldn’t play. Tap to retry", color = Color.White)
                            }
                        } else if (short.id == currentId && readyId != short.id) {
                            CircularProgressIndicator(color = Color.White, modifier = Modifier.align(Alignment.Center))
                        } else if (active && paused) {
                            Icon(
                                Icons.Rounded.PlayArrow,
                                contentDescription = "Play",
                                tint = Color.White.copy(alpha = 0.85f),
                                modifier = Modifier.align(Alignment.Center).size(72.dp),
                            )
                        }
    
                        // Native Right-Side Action Column: Like, Dislike, Comments, Share, Download, Channel Thumb
                        Column(
                            Modifier.align(Alignment.BottomEnd).padding(end = 12.dp, bottom = 22.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            val likeLabel = info?.likeCountText?.takeIf { it.isNotBlank() }
                                ?: votes?.likes?.takeIf { it > 0L }?.let(::formatCompactCount)
                                ?: "Like"
                            ShortsAction(
                                icon = Icons.Rounded.ThumbUp,
                                label = if (counts) likeLabel else "Like",
                                tint = if (isLiked) YT_CRIMSON else Color.White,
                            ) {
                                like(!isLiked)
                            }

                            val dislikeLabel = votes?.dislikes?.takeIf { it > 0L }?.let(::formatCompactCount) ?: "Dislike"
                            ShortsAction(
                                icon = Icons.Rounded.ThumbDown,
                                label = if (!counts || dislikeLabel == "Dislike") "Dislike" else "≈$dislikeLabel",
                                tint = if (isDisliked) YT_CRIMSON else Color.White,
                            ) {
                                likedMap[short.id] = false
                                graph.player.rateVideo(short.toMooziacTrack(), false, !isDisliked)
                            }
                            if (!options.hideComments && !options.focus) ShortsAction(Icons.AutoMirrored.Rounded.Comment, "Comments") {
                                commentsVideoId = short.id
                                commentPlayer = player
                            }
                            ShortsAction(Icons.Rounded.Share, "Share") {
                                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                                    .putExtra(Intent.EXTRA_TEXT, "https://youtube.com/shorts/${short.id}")
                                context.startActivity(Intent.createChooser(send, "Share"))
                            }
    
                            var menu by remember { mutableStateOf(false) }
                            Box {
                                ShortsAction(Icons.Rounded.Download, "Download") { menu = true }
                                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                                    listOf(DownloadFormat.MP4_VIDEO to "Video (MP4)", DownloadFormat.M4A to "Audio (M4A)")
                                        .forEach { (format, label) ->
                                            DropdownMenuItem(
                                                text = { Text(label) },
                                                onClick = {
                                                    menu = false
                                                    graph.ytDlp.enqueueTrack(short.toMooziacTrack(), format)
                                                    Toast.makeText(context, "Downloading…", Toast.LENGTH_SHORT).show()
                                                },
                                            )
                                        }
                                }
                            }
    
                            if (channelAvatar.isNotBlank()) {
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .border(1.5.dp, Color.White.copy(alpha = 0.85f), RoundedCornerShape(10.dp))
                                        .clickable(enabled = chId.isNotBlank()) { selectedChannelId = chId },
                                ) {
                                    AsyncImage(
                                        model = channelAvatar,
                                        contentDescription = channelName,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }
                            }
                        }
    
                        if (active) {
                            Row(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(8.dp)) {
                                IconButton(onClick = { settings = true }) { Icon(Icons.Rounded.Tune, "Shorts settings", tint = Color.White) }
                                VideoMore(graph, short.copy(channelId = chId, channelName = channelName), tint = Color.White, short = true,
                                    onPlay = { onOpenVideo(short, videos) }, onShow = { more = it })
                            }
                            ShortProgress(short.id, player, options.shortCaptions, Modifier.align(Alignment.BottomCenter))
                        }
                        // Bottom-Left Native Channel + Subscribe + Short Title
                        Column(
                            modifier = Modifier
                                .align(Alignment.BottomStart)
                                .padding(start = 14.dp, end = 84.dp, bottom = 22.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Row(
                                    modifier = Modifier
                                        .weight(1f, fill = false)
                                        .clip(RoundedCornerShape(12.dp))
                                        .clickable(enabled = chId.isNotBlank()) { selectedChannelId = chId }
                                        .padding(vertical = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(34.dp)
                                            .clip(CircleShape)
                                            .background(YT_CRIMSON.copy(alpha = 0.85f)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        if (channelAvatar.isNotBlank()) {
                                            AsyncImage(
                                                model = channelAvatar,
                                                contentDescription = channelName,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                        } else {
                                            Text(
                                                text = channelName.take(1).uppercase(),
                                                color = Color.White,
                                                fontWeight = FontWeight.Bold,
                                                fontSize = 14.sp,
                                            )
                                        }
                                    }
                                    Text(
                                        text = channelName,
                                        color = Color.White,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Bold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (chId.isNotBlank()) {
                                    Box(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(if (isSubscribed) Color.White.copy(alpha = 0.22f) else Color.White)
                                            .clickable {
                                                if (YouTube.cookie.isNullOrBlank()) {
                                                    Toast.makeText(context, "Sign in with Google to subscribe", Toast.LENGTH_SHORT).show()
                                                } else {
                                                    scope.subscribe(context, chId, !isSubscribed) { subscribedMap[chId] = it }
                                                }
                                            }
                                            .padding(horizontal = 12.dp, vertical = 6.dp),
                                    ) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                            if (isSubscribed) {
                                                Icon(Icons.Rounded.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(13.dp))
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
    
                            Text(
                                text = info?.title?.takeIf { it.isNotBlank() } ?: short.title,
                                color = Color.White,
                                fontSize = 14.5.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
    
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().padding(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onClose) {
                    Icon(Icons.Rounded.Close, contentDescription = "Close Shorts", tint = Color.White)
                }
                Text("Shorts", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }
        }
    }

    if (settings) VideoSheet("Shorts settings", { settings = false }) {
        ChoiceStrip(listOf(.5f,.75f,1f,1.25f,1.5f,2f), options.shortSpeed, { "$it×" }) { value ->
            graph.videos.update { copy(shortSpeed = value) }
        }
        Action("Advance automatically", checked = options.autoShorts) { graph.videos.update { copy(autoShorts = !autoShorts) } }
        Action("Captions when available", checked = options.shortCaptions) { graph.videos.update { copy(shortCaptions = !shortCaptions) } }
    }
    commentsVideoId?.let { id -> YouTubeCommentsSheet(id, { commentPlayer?.seekTo(it) }) { commentsVideoId = null } }

    selectedChannelId?.let { chId ->
        YouTubeChannelSheet(graph = graph,
            channelId = chId,
            onDismiss = { selectedChannelId = null },
            onSelectVideo = { vid, list ->
                selectedChannelId = null
                onOpenVideo(vid, list)
            },
        )
    }
}

@Composable
private fun ShortsAction(
    icon: ImageVector,
    label: String,
    tint: Color = Color.White,
    onClick: () -> Unit,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Box(
            Modifier.size(46.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.52f)).clickable(onClick = onClick),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = label, tint = tint)
        }
        Text(label, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1)
    }
}
