package app.mooziac.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.core.sync.SyncGroup
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacAppBackdrop
import app.mooziac.ui.theme.liquidGlass
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

data class Detail(
    val title: String,
    val id: String,
    val isAlbum: Boolean,
    val isArtist: Boolean = false,
    val artworkUrl: String? = null,
    val albumHint: AlbumItem? = null,
)

internal fun AlbumItem.albumDetail() = Detail(title, browseId, isAlbum = true, artworkUrl = thumbnail, albumHint = this)

internal fun MooziacTrack.artistForNavigation(): Artist? {
    primaryArtist?.let { return it }
    val name = artist.trim()
    return when (name.lowercase()) {
        "", "<unknown>", "unknown artist", "youtube", "youtube music" -> null
        else -> Artist(name, null)
    }
}

internal suspend fun Artist.artistDetail(
    search: suspend (String) -> List<ArtistItem> = { searchArtists(it).filterIsInstance<ArtistItem>() },
): Detail? {
    val artistId = id
    if (!artistId.isNullOrBlank()) return Detail(name, artistId, isAlbum = false, isArtist = true)
    // Older library rows store a single display credit. Try the full name first
    // because an artist's own name can contain a comma.
    return withContext(Dispatchers.IO) {
        for (query in listOf(name, name.substringBefore(", ")).distinct()) {
            val match = search(query).firstOrNull { it.id.isNotBlank() && it.title.trim().equals(query, ignoreCase = true) }
            if (match != null) return@withContext Detail(
                match.title, match.id, isAlbum = false, isArtist = true, artworkUrl = match.thumbnail,
            )
        }
        null
    }
}

private data class DetailContent(
    val tracks: List<MooziacTrack>,
    val artwork: String? = null,
    val albums: List<AlbumItem> = emptyList(),
)

private suspend fun loadDetail(graph: AppGraph, detail: Detail, retry: Boolean): DetailContent {
    if (detail.id == "HISTORY") {
        val local = graph.db.fetchRecentTracks(100)
        val remote = graph.accountSync.read(SyncGroup.MUSIC_HISTORY)
        return DetailContent((local + remote).distinctBy { it.id })
    }
    if (detail.isArtist) {
        val page = YouTube.artist(detail.id).getOrThrow()
        val items = page.sections.flatMap { it.items }
        return DetailContent(
            items.filterIsInstance<SongItem>().map { it.toMooziacTrack() },
            page.artist.thumbnail,
            items.filterIsInstance<AlbumItem>().distinctBy { it.browseId },
        )
    }
    if (detail.isAlbum) {
        val album = detail.albumHint
        val privateRelease = detail.id.startsWith("FEmusic_library_privately_owned")
        val playlistId = album?.playlistId?.takeIf { it.isNotBlank() && it != detail.id }
        if (retry && !privateRelease && YouTube.cookie.isNullOrBlank()) {
            // Renew stale guest context without clearing account data or restarting the app.
            withTimeoutOrNull(2_500L) { YouTube.refreshVisitorData() }
        }
        if (retry && playlistId != null && !privateRelease) {
            // Home cards can supply a working playlist even when album metadata failed.
            val rows = YouTube.albumSongs(playlistId, album, setLogin = false).getOrNull()
            if (!rows.isNullOrEmpty()) return DetailContent(rows.map { it.toMooziacTrack() }, detail.artworkUrl)
            currentCoroutineContext().ensureActive()
        }
        val page = YouTube.album(detail.id, hint = album, setLogin = !retry || privateRelease).getOrThrow()
        check(page.songs.isNotEmpty()) { "Album response did not include playable tracks" }
        return DetailContent(page.songs.map { it.toMooziacTrack() }, page.album.thumbnail)
    }
    if (!retry) {
        val cached = if (detail.id == "LM") graph.accountSync.read(SyncGroup.LIKES)
            else graph.accountSync.read(SyncGroup.PLAYLISTS, detail.id)
        if (cached.isNotEmpty()) return DetailContent(cached, detail.artworkUrl)
    }
    if (retry) {
        val tracks = YouTube.albumSongs(detail.id).getOrThrow()
        return DetailContent(tracks.map { it.toMooziacTrack() })
    }
    val page = YouTube.playlist(detail.id.removePrefix("VL")).getOrThrow()
    return DetailContent(page.songs.map { it.toMooziacTrack() }, page.playlist.thumbnail)
}

var openDetail by mutableStateOf<Detail?>(null)

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun DetailHost(graph: AppGraph, showMiniPlayer: Boolean, handleBack: Boolean) {
    val detail = openDetail ?: return
    fun play(track: MooziacTrack, queue: List<MooziacTrack>) {
        if (!detail.isAlbum && !detail.isArtist && detail.id != "HISTORY") {
            graph.prefs.playedCollection("yt/${detail.id.removePrefix("VL")}")
        }
        graph.player.playTrack(track, queue)
    }
    val tokens = LocalMooziacTokens.current
    val playerState by graph.player.displayState.collectAsState()

    var tracks by remember(detail) { mutableStateOf<List<MooziacTrack>?>(null) }
    var albums by remember(detail) { mutableStateOf<List<AlbumItem>>(emptyList()) }
    var resolvedHeroArt by remember(detail) { mutableStateOf(detail.artworkUrl.orEmpty()) }

    var reload by remember(detail) { mutableStateOf(0) }
    var failed by remember(detail) { mutableStateOf(false) }
    val likesRevision = if (detail.id == "LM") graph.accountSync.state.collectAsState().value.revision else 0
    LaunchedEffect(detail, reload, likesRevision) {
        tracks = null
        failed = false
        for (attempt in 0..1) {
            try {
                if (attempt > 0) delay(450L)
                val content = withContext(Dispatchers.IO) {
                    if (detail.isAlbum) {
                        withTimeoutOrNull(15_000L) { loadDetail(graph, detail, retry = attempt > 0) }
                            ?: error("Album request timed out")
                    } else loadDetail(graph, detail, retry = attempt > 0)
                }
                if (attempt == 0 && content.tracks.isEmpty() && content.albums.isEmpty() && detail.id != "HISTORY") continue
                albums = content.albums
                if (resolvedHeroArt.isBlank()) resolvedHeroArt = content.artwork.orEmpty()
                tracks = content.tracks
                break
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                timber.log.Timber.w("Detail load attempt %d failed (%s)", attempt + 1, error.javaClass.simpleName)
                if (attempt == 1) {
                    failed = true
                    tracks = emptyList()
                }
            }
        }
    }

    BackHandler(enabled = handleBack) { openDetail = null }
    Box(modifier = Modifier.fillMaxSize()) {
        MooziacAppBackdrop(
            themeMode = tokens.themeMode,
            ambientColors = playerState.meshColors,
            accent = tokens.accent,
            modifier = Modifier.fillMaxSize(),
        )

        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding(),
            contentPadding = PaddingValues(
                start = 20.dp, end = 20.dp, top = 12.dp,
                bottom = if (showMiniPlayer) 90.dp else 12.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .liquidGlass(backdrop = null, shape = CircleShape, interactive = true, pressedScale = 1.06f)
                        .clickable { openDetail = null },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back", tint = tokens.textPrimary, modifier = Modifier.size(20.dp))
                }
            }

            item {
                LibraryHeader(detail.title, resolvedHeroArt, detail.isArtist, tracks, ::play)
            }

            if (detail.isArtist && albums.isNotEmpty()) {
                item {
                    Text(
                        text = "Albums & Singles",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                }
                item {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(albums, key = { it.id }) { alb ->
                            Column(
                                modifier = Modifier
                                    .width(130.dp)
                                    .clip(RoundedCornerShape(14.dp))
                                    .clickable { openDetail = alb.albumDetail() },
                            ) {
                                AsyncImage(
                                    model = ArtworkUrl.highRes(alb.thumbnail, alb.id, 480),
                                    contentDescription = alb.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.size(130.dp).clip(RoundedCornerShape(14.dp)),
                                )
                                Spacer(Modifier.height(6.dp))
                                Text(alb.title, color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }

            val list = tracks
            when {
                list == null -> {
                    item {
                        Box(modifier = Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = tokens.accent)
                        }
                    }
                }
                list.isEmpty() -> {
                    item {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(24.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                if (failed) "Couldn’t load tracks. Please try again." else "No tracks found",
                                color = tokens.textSecondary, fontSize = 14.sp,
                            )
                            OutlinedButton(onClick = { reload++ }) { Text("Retry", color = tokens.accent) }
                        }
                    }
                }
                else -> {
                    itemsIndexed(list) { _, t ->
                        val haptics = rememberMooziacHaptics()
                        Column(Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .combinedClickable(
                                    onLongClick = { haptics.longPress(); menuSong = t },
                                    onClick = {
                                        haptics.click()
                                        play(t, list)
                                    },
                                )
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier.size(48.dp).clip(RoundedCornerShape(10.dp)),
                            ) {
                                AsyncImage(
                                    model = ArtworkUrl.highRes(t.artworkUrl, t.id, 300),
                                    contentDescription = t.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                                if (t.durationSec > 0) {
                                    val m = t.durationSec / 60
                                    val s = t.durationSec % 60
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.BottomEnd)
                                            .padding(2.dp)
                                            .clip(RoundedCornerShape(4.dp))
                                            .background(Color.Black.copy(alpha = 0.76f))
                                            .padding(horizontal = 4.dp, vertical = 1.dp),
                                    ) {
                                        Text(
                                            text = "%d:%02d".format(m, s),
                                            color = Color.White,
                                            fontSize = 9.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                }
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(t.title, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(t.artist, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            IconButton(onClick = { menuSong = t }) {
                                Icon(Icons.Rounded.MoreVert, contentDescription = "More", tint = tokens.textTertiary, modifier = Modifier.size(20.dp))
                            }
                        }
                        FadedTrackDivider(Modifier.padding(start = 70.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun LibraryHeader(
    title: String, artwork: String = "", artist: Boolean = false,
    tracks: List<MooziacTrack>? = null, play: ((MooziacTrack, List<MooziacTrack>) -> Unit)? = null,
) {
    val tokens = LocalMooziacTokens.current
    val heroUrl = artwork.ifBlank { tracks?.firstOrNull { it.artworkUrl.isNotBlank() }?.artworkUrl.orEmpty() }
    Column(
        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(196.dp)
                .clip(if (artist) CircleShape else RoundedCornerShape(22.dp))
                .background(tokens.glassStrongFill),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.MusicNote, null, tint = tokens.accent, modifier = Modifier.size(56.dp))
            if (heroUrl.isNotBlank() || tracks?.firstOrNull()?.isLocal == false) {
                AsyncImage(
                    model = ArtworkUrl.highRes(heroUrl, tracks?.firstOrNull()?.id, 1080),
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        Text(
            text = title,
            color = tokens.textPrimary,
            fontFamily = AppDisplayFontFamily,
            fontSize = 24.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )

        val list = tracks
        if (play != null && !list.isNullOrEmpty()) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Button(
                    onClick = {
                        play(list.first(), list)
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.weight(1f).height(46.dp),
                ) {
                    Icon(Icons.Rounded.PlayArrow, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Play", fontWeight = FontWeight.SemiBold)
                }
                OutlinedButton(
                    onClick = {
                        val shuffled = list.shuffled()
                        play(shuffled.first(), shuffled)
                    },
                    shape = RoundedCornerShape(16.dp),
                    border = androidx.compose.foundation.BorderStroke(1.dp, tokens.glassBorder),
                    modifier = Modifier.weight(1f).height(46.dp),
                ) {
                    Icon(Icons.Rounded.Shuffle, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("Shuffle", color = tokens.accent, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
