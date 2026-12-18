package app.mooziac.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.material3.TextButton
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.sync.SyncGroup
import androidx.compose.runtime.collectAsState
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacTimecodeStyle
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Combined music and YouTube history opened from Home.
 * Reads local playback/watch history (works even when logged out) and merges account history when signed in.
 */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun HistoryScreen(
    graph: AppGraph,
    bottomInsetPadding: Dp,
    onBack: () -> Unit,
    onWatchYouTubeVideo: (MooziacTrack, List<MooziacTrack>) -> Unit,
) {
    val tokens = LocalMooziacTokens.current

    var selectedSource by remember { mutableIntStateOf(0) } // 0 = YT Music, 1 = YouTube
    var refreshTick by remember { mutableIntStateOf(0) }
    var isLoading by remember { mutableStateOf(true) }
    var musicHistory by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    var youtubeHistory by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }

    val scope = rememberCoroutineScope()
    val revision by graph.db.libraryRevision.collectAsState()
    var musicIds by remember { mutableStateOf(emptySet<String>()) }
    var videoIds by remember { mutableStateOf(emptySet<String>()) }
    var removal by remember { mutableStateOf<MooziacTrack?>(null) }
    var clear by remember { mutableStateOf(false) }
    val local = if (selectedSource == 0) musicIds else videoIds
    if (clear || removal != null) {
        val target = removal
        val video = selectedSource == 1
        val type = if (video) "watch" else "music"
        ConfirmRemoval(
            if (target == null) "Clear local $type history?" else "Remove from local history?",
            (target?.let { "Remove all local plays of “${it.title}”?" } ?: "Remove all $type history on this device?") +
                " Synced entries will remain visible. Saved files will stay.",
            if (target == null) "Clear" else "Remove",
            { clear = false; removal = null },
        ) {
            clear = false
            removal = null
            scope.launch {
                withContext(Dispatchers.IO) {
                    if (video) graph.ytTaste.removeHistory(target?.id)
                    graph.db.removeHistory(video, target?.id)
                }
                refreshTick++
            }
        }
    }
    val sync by graph.accountSync.state.collectAsState()
    LaunchedEffect(refreshTick, revision, graph.ytTaste.revision, sync.revision, sync.groups) {
        isLoading = true
        val (music, videos) = withContext(Dispatchers.IO) {
            val localMusic = graph.db.fetchRecentTracks(100)
            val remoteMusic = graph.accountSync.read(SyncGroup.MUSIC_HISTORY)
            val localVideos = graph.ytTaste.recentWatches(100).map { w ->
                MooziacTrack(
                    id = w.id,
                    title = w.title,
                    artist = w.channel,
                    album = "",
                    durationSec = w.durationSec,
                    artworkUrl = "https://i.ytimg.com/vi/${w.id}/hqdefault.jpg",
                    isLiked = w.liked,
                )
            }
            val remoteVideos = graph.accountSync.read(SyncGroup.VIDEO_HISTORY)
            (localMusic to remoteMusic) to (localVideos to remoteVideos)
        }
        musicIds = music.first.mapTo(mutableSetOf()) { it.id }
        videoIds = videos.first.mapTo(mutableSetOf()) { it.id }
        musicHistory = (music.first + music.second).distinctBy { it.id }
        youtubeHistory = (videos.first + videos.second).distinctBy { it.id }
        isLoading = false
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = 12.dp,
            end = 12.dp,
            top = 10.dp,
            bottom = bottomInsetPadding,
        ),
        verticalArrangement = Arrangement.spacedBy(0.dp),
    ) {
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back to Home", tint = tokens.textPrimary)
                    }
                    Text(
                        text = "History",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.5).sp,
                    )
                }
                Box(modifier = Modifier.size(36.dp).clickable { refreshTick++; graph.accountSync.syncNow() }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Refresh, contentDescription = "Refresh history", tint = tokens.textPrimary, modifier = Modifier.size(18.dp))
                }
            }
        }

        // Toggle between YT Music and YouTube History
        item {
            val haptics = rememberMooziacHaptics()
            Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                listOf("YT Music (${musicHistory.size})", "YouTube (${youtubeHistory.size})").forEachIndexed { idx, label ->
                    val active = selectedSource == idx
                    Column(modifier = Modifier.weight(1f).clickable { haptics.tab(); selectedSource = idx }, horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(label, color = if (active) tokens.textPrimary else tokens.textSecondary, fontSize = 13.5.sp, fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1, modifier = Modifier.padding(vertical = 11.dp))
                        Box(Modifier.fillMaxWidth().height(if (active) 2.dp else 0.5.dp).background(if (active) tokens.accent else tokens.divider.copy(alpha = 0.62f)))
                    }
                }
            }
        }

        if (local.isNotEmpty()) item {
            TextButton(onClick = { clear = true }) { Text("Clear local history", color = Destructive) }
        }

        val currentList = if (selectedSource == 0) musicHistory else youtubeHistory

        when {
            isLoading && currentList.isEmpty() -> {
                item {
                    Box(modifier = Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = tokens.accent)
                    }
                }
            }
            currentList.isEmpty() -> {
                item {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 30.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = if (selectedSource == 0) Icons.Rounded.MusicNote else Icons.Rounded.PlayArrow,
                            contentDescription = null,
                            tint = tokens.accent,
                            modifier = Modifier.size(36.dp),
                        )
                        Text(
                            text = if (selectedSource == 0) "No YT Music history yet" else "No YouTube watch history yet",
                            color = tokens.textPrimary,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            text = "Everything you play is saved here automatically, even without signing in.",
                            color = tokens.textSecondary,
                            fontSize = 13.sp,
                        )
                    }
                }
            }
            selectedSource == 0 -> {
                items(musicHistory, key = { "music_${it.id}" }) { track ->
                    val haptics = rememberMooziacHaptics()
                    Column(Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth()
                                .combinedClickable(onLongClick = if (track.id in local) ({ haptics.longPress(); removal = track }) else null) { haptics.click(); graph.player.playTrack(track, musicHistory, videoMode = false) }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                        Box(
                            modifier = Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)),
                        ) {
                            AsyncImage(
                                model = ArtworkUrl.highRes(track.artworkUrl, track.id, 300),
                                contentDescription = track.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                            if (track.durationSec > 0) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .padding(3.dp)
                                        .clip(RoundedCornerShape(4.dp))
                                        .background(Color.Black.copy(alpha = 0.76f))
                                        .padding(horizontal = 4.dp, vertical = 1.dp),
                                ) {
                                    Text(formatHistorySec(track.durationSec), style = MooziacTimecodeStyle, color = Color.White, fontSize = 9.sp)
                                }
                            }
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(track.title, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(track.artist, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        if (track.id in local) MoreActions(track.title) { removal = track }
                        else Text("Synced", color = tokens.textTertiary, fontSize = 11.sp)
                        }
                        FadedTrackDivider(Modifier.padding(start = 76.dp))
                    }
                }
            }
            else -> {
                items(youtubeHistory, key = { "yt_${it.id}" }) { video ->
                    val haptics = rememberMooziacHaptics()
                    Column(Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth()
                                .combinedClickable(onLongClick = if (video.id in local) ({ haptics.longPress(); removal = video }) else null) { haptics.click(); onWatchYouTubeVideo(video, youtubeHistory) }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                        Box(
                            modifier = Modifier
                                .width(116.dp)
                                .aspectRatio(16f / 9f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(Color.Black),
                        ) {
                            AsyncImage(
                                model = video.artworkUrl,
                                contentDescription = video.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                            if (video.durationSec > 0) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .padding(4.dp)
                                        .clip(RoundedCornerShape(5.dp))
                                        .background(Color.Black.copy(alpha = 0.72f))
                                        .padding(horizontal = 5.dp, vertical = 2.dp),
                                ) {
                                    Text(formatHistorySec(video.durationSec), style = MooziacTimecodeStyle, color = Color.White, fontSize = 10.sp)
                                }
                            }
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(video.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (video.artist.isNotBlank()) {
                                Text(video.artist, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        if (video.id in local) MoreActions(video.title) { removal = video }
                        else Text("Synced", color = tokens.textTertiary, fontSize = 11.sp)
                        }
                        FadedTrackDivider(Modifier.padding(start = 140.dp))
                    }
                }
            }
        }
    }
}

private fun formatHistorySec(sec: Int): String {
    if (sec <= 0) return ""
    val h = sec / 3600
    val m = (sec % 3600) / 60
    val s = sec % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}
