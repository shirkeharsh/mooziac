package app.mooziac.ui.screens

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import app.mooziac.AppGraph
import app.mooziac.core.data.*
import app.mooziac.core.sync.SyncGroup
import app.mooziac.core.youtube.findMusicVideos
import app.mooziac.core.youtube.freshMusicVideos
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.SongItem
import app.mooziac.ui.chrome.WidgetCorner
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal fun SpaceLayout.firstSize(width: Dp, height: Dp, wide: Boolean): DpSize {
    if (split == TileSplit.AUTO && playerSlot != null) {
        val player = homeMusicSize(width, height, wide, 1f)
        if (first.player) return player
        return if (wide) DpSize(width - player.width, height) else DpSize(width, height - player.height)
    }
    return if (wide) DpSize(width * split.fraction, height) else DpSize(width, height * split.fraction)
}

@Composable
internal fun SpaceSlot(
    tile: SpaceTile, modifier: Modifier, active: Boolean, page: Int, onPage: (Int) -> Unit,
    content: @Composable (TileSource, Boolean) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    Crossfade(tile, modifier.clip(RoundedCornerShape(WidgetCorner)).background(tokens.cardBg),
        tween(if (lowPower) 0 else 280), label = "Home tile") { shown ->
        val visible = active && shown == tile
        if (shown.sources.size == 1) {
            content(shown.sources.first(), visible)
        } else {
            val pager = rememberPagerState(initialPage = page.coerceIn(shown.sources.indices)) { shown.sources.size }
            LaunchedEffect(pager.settledPage, shown == tile, page) {
                if (shown == tile) onPage(pager.settledPage)
            }
            Box(Modifier.fillMaxSize()) {
                HorizontalPager(pager, Modifier.fillMaxSize(), overscrollEffect = null) { index ->
                    content(shown.sources[index], visible && !pager.isScrollInProgress && pager.settledPage == index)
                }
                Row(Modifier.align(Alignment.BottomCenter).padding(5.dp).clip(CircleShape)
                    .background(Color.Black.copy(.55f)).padding(horizontal = 7.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    repeat(shown.sources.size) { index ->
                        Box(Modifier.size(5.dp).background(Color.White.copy(if (index == pager.currentPage) 1f else .4f), CircleShape))
                    }
                }
            }
        }
    }
}

@Composable
internal fun EmptySpace(message: String, action: () -> Unit) {
    Box(Modifier.fillMaxSize().clickable(onClick = action).padding(18.dp), contentAlignment = Alignment.Center) {
        Text(message, color = LocalMooziacTokens.current.textPrimary, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun SpaceLounge(graph: AppGraph, open: () -> Unit) {
    val room by graph.jamClient.snapshot.collectAsState()
    if (showLounge(room)) LoungeCard(room, open) else EmptySpace("Start or join a Lounge", open)
}

private suspend fun tileTracks(graph: AppGraph, source: TileSource, seen: Set<String>): List<MooziacTrack> {
    val db = graph.db
    return when (source.kind) {
        TileKind.RECENT -> db.fetchRecentTracks() + graph.accountSync.read(SyncGroup.MUSIC_HISTORY).take(30)
        TileKind.LIKES -> db.fetchLikedTracks() + graph.accountSync.read(SyncGroup.LIKES)
        TileKind.DOWNLOADS -> graph.localLibrary.downloads().map { it.track }
        TileKind.PLAYLIST -> if (source.id.startsWith("local/")) {
            db.fetchPlaylistTracks(source.id.substringAfter('/').toLong())
        } else {
            graph.accountSync.read(SyncGroup.PLAYLISTS, source.id).ifEmpty {
                YouTube.playlist(source.id.removePrefix("VL")).getOrThrow().songs.map { it.toMooziacTrack() }
            }
        }
        TileKind.ARTIST -> YouTube.artist(source.id).getOrThrow().sections.flatMap { it.items }
            .filterIsInstance<SongItem>().map { it.toMooziacTrack() }
        TileKind.PODCASTS -> YouTube.ytSearch("podcast episode").getOrThrow().videos.map { it.toMooziacTrack() }
        TileKind.MUSIC_VIDEOS -> {
            val recent = db.fetchRecentTracks()
            val artist = recent.firstOrNull { !it.isLocal && it.artist.isNotBlank() }?.artist
            val videos = findMusicVideos(artist ?: "popular music videos")
            freshMusicVideos(videos, seen, recent.map { it.id })
                .map { it.toMooziacTrack() }
        }
        TileKind.DISCOVER -> {
            val recent = db.fetchRecentTracks()
            val sections = graph.musicHome.page.value?.sections ?: YouTube.home().getOrThrow().sections
            musicPicks(sections, recent).mapNotNull { it.item.toSongOrNull() }
        }
        else -> emptyList()
    }.distinctBy { it.id }
}

@Composable
internal fun CollectionTile(
    graph: AppGraph, source: TileSource, visible: Boolean,
    autoplay: Boolean, quality: ThumbnailQuality, height: Int,
) {
    val tokens = LocalMooziacTokens.current
    val account by graph.prefs.googleSignedInFlow.collectAsState()
    val library = source.kind == TileKind.RECENT || source.kind == TileKind.LIKES || source.kind == TileKind.PLAYLIST
    val sync = if (library) graph.accountSync.state.collectAsState().value.revision else 0
    val revision = if (library) graph.db.libraryRevision.collectAsState().value else 0L
    val download = if (source.kind == TileKind.DOWNLOADS) graph.ytDlp.completedRefreshTick.collectAsState().value else 0
    var tracks by remember(source, account) { mutableStateOf<List<MooziacTrack>?>(null) }
    var retry by remember(source) { mutableIntStateOf(0) }
    var failed by remember(source) { mutableStateOf(false) }
    // Keep the last list while covered. Read new data only when this page is visible and stale.
    val version = remember(source, account, revision, sync, download, retry) { Any() }
    var loaded by remember { mutableStateOf<Any?>(null) }
    LaunchedEffect(version, visible) {
        if (!visible || loaded == version) return@LaunchedEffect
        failed = false
        try {
            val seen = if (source.kind == TileKind.MUSIC_VIDEOS) graph.musicExplore.previews.snapshot() else emptySet()
            tracks = withContext(Dispatchers.IO) { tileTracks(graph, source, seen) }
            loaded = version
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            failed = true
        }
    }
    val playing = if (source.kind == TileKind.MUSIC_VIDEOS)
        graph.player.displayState.collectAsState().value.currentTrack?.id else null
    LaunchedEffect(playing, tracks) {
        val videos = tracks ?: return@LaunchedEffect
        if (playing != null && videos.size > 1 && videos.any { it.id == playing }) {
            tracks = videos.filterNot { it.id == playing }
        }
    }
    val list = tracks
    fun play(track: MooziacTrack) {
        if (source.kind == TileKind.PLAYLIST) graph.prefs.playedCollection(
            if (source.id.startsWith("local/")) source.id else "yt/" + source.id.removePrefix("VL"))
        graph.player.playTrack(track, list.orEmpty())
    }
    when {
        failed -> EmptySpace("Couldn’t load ${source.title} · Tap to retry") { retry++ }
        list == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (visible) CircularProgressIndicator(Modifier.size(24.dp), color = tokens.accent)
        }
        list.isEmpty() -> EmptySpace("No songs in ${source.title} · Tap to refresh") { retry++ }
        source.kind == TileKind.MUSIC_VIDEOS -> {
            val pager = rememberPagerState { list.size }
            VerticalPager(pager, Modifier.fillMaxSize(), key = { list[it].id }) { index ->
                val song = list[index]
                Box(Modifier.fillMaxSize().clickable { play(song) }) {
                    AsyncImage(quality.videoUrl(song.id), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    if (autoplay && pager.settledPage == index && !pager.isScrollInProgress) {
                        key(song.id, height) { SilentHomePreview(graph, song.id, 0L, height) {} }
                    }
                    Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().background(Brush.verticalGradient(
                        listOf(Color.Transparent, Color.Black.copy(.84f)))).padding(18.dp)) {
                        Text(song.title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 18.sp,
                            maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(song.artist, color = Color.White.copy(.85f), maxLines = 1)
                    }
                }
            }
        }
        else -> Column(Modifier.fillMaxSize().padding(horizontal = 14.dp)) {
            Row(Modifier.fillMaxWidth().height(44.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(source.kind.icon, null, Modifier.size(20.dp), tint = tokens.accent)
                Text(source.title, color = tokens.textPrimary, fontWeight = FontWeight.Bold,
                    fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            LazyColumn(contentPadding = PaddingValues(bottom = 14.dp)) {
                itemsIndexed(list, key = { _, song -> song.id }) { _, song ->
                    Row(Modifier.fillMaxWidth().clickable { play(song) }.padding(vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.size(43.dp).clip(RoundedCornerShape(10.dp)).background(tokens.glassStrongFill),
                            contentAlignment = Alignment.Center) {
                            Icon(source.kind.icon, null, tint = tokens.textTertiary)
                            AsyncImage(ArtworkUrl.highRes(song.artworkUrl, song.id, 180), null,
                                Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        }
                        Column(Modifier.weight(1f)) {
                            Text(song.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(song.artist, color = tokens.textSecondary, fontSize = 12.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
}
