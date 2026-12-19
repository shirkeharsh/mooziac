package app.mooziac.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.graphics.vector.ImageVector
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A styled row opening a bottom sheet picker; choosing an item opens its detail page. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PickerLink(
    label: String,
    key: String,
    icon: ImageVector = Icons.AutoMirrored.Rounded.QueueMusic,
    iconTint: Color? = null,
    trigger: (@Composable (open: () -> Unit) -> Unit)? = null,
    load: suspend () -> List<YTItem>,
) {
    val tokens = LocalMooziacTokens.current
    var open by remember { mutableStateOf(false) }

    if (trigger != null) trigger { open = true }
    else Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { open = true }
            .padding(vertical = 9.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(icon, contentDescription = null, tint = iconTint ?: tokens.accent, modifier = Modifier.size(19.dp))
            Text(label, color = tokens.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Medium)
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = tokens.textTertiary)
    }

    if (!open) return
    var items by remember(key) { mutableStateOf<List<YTItem>?>(null) }
    LaunchedEffect(key) { items = withContext(Dispatchers.IO) { load() } }

    ModalBottomSheet(
        onDismissRequest = { open = false },
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val list = items
            val showCover = key == "ytm" && !list.isNullOrEmpty()
            if (!showCover) Text(label, color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            when {
                list == null -> Box(Modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = tokens.accent)
                }
                list.isEmpty() -> Text("Nothing found. Sign in with Google to view synced playlists.", color = tokens.textSecondary, fontSize = 13.5.sp)
                else -> LazyColumn(Modifier.heightIn(max = 420.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (showCover) item {
                        LibraryHeader(label, list.firstNotNullOfOrNull { (it as? PlaylistItem)?.thumbnail?.takeIf(String::isNotBlank) }.orEmpty())
                    }
                    items(list) { item ->
                        CollectionSheetRow(item = item) {
                            openDetail = when (item) {
                                is AlbumItem -> item.albumDetail()
                                is PlaylistItem -> Detail(item.title, item.id, isAlbum = false, artworkUrl = item.thumbnail)
                                is ArtistItem -> Detail(item.title, item.id, isAlbum = false, isArtist = true, artworkUrl = item.thumbnail)
                                is BrowseItem -> {
                                    openMood = Mood(item.title, item.browseEndpoint.browseId, item.browseEndpoint.params)
                                    null
                                }
                                else -> null
                            }
                            open = false
                        }
                    }
                }
            }
        }
    }
}

suspend fun ytmPlaylists(graph: AppGraph): List<YTItem> {
    val saved = graph.accountSync.read(app.mooziac.core.sync.SyncGroup.PLAYLISTS)
    if (saved.isNotEmpty()) return saved.map {
        PlaylistItem(id = it.id, title = it.title, author = null, songCountText = null,
            thumbnail = it.artworkUrl, playEndpoint = null, shuffleEndpoint = null, radioEndpoint = null)
    }
    if (YouTube.cookie.isNullOrBlank()) return emptyList()
    val first = YouTube.library("FEmusic_liked_playlists").getOrNull() ?: return emptyList()
    val rows = first.items.filterIsInstance<PlaylistItem>().toMutableList()
    val seen = mutableSetOf<String>()
    var next = first.continuation
    while (next != null && seen.add(next)) {
        val page = YouTube.libraryContinuation(next).getOrNull() ?: break
        rows.addAll(page.items.filterIsInstance<PlaylistItem>())
        next = page.continuation
    }
    return rows.distinctBy { it.id }
}

suspend fun searchCollections(query: String, albums: Boolean): List<YTItem> {
    val filter = if (albums) YouTube.SearchFilter.FILTER_ALBUM else YouTube.SearchFilter.FILTER_COMMUNITY_PLAYLIST
    return YouTube.search(query, filter).getOrNull()?.items.orEmpty()
}

suspend fun searchArtists(query: String): List<YTItem> =
    YouTube.search(query, YouTube.SearchFilter.FILTER_ARTIST).getOrNull()?.items.orEmpty()

data class Mood(val title: String, val browseId: String, val params: String?, val preview: List<YTItem> = emptyList())

var openMood by mutableStateOf<Mood?>(null)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MoodHost(graph: AppGraph) {
    val mood = openMood ?: return
    val tokens = LocalMooziacTokens.current
    var items by remember(mood) { mutableStateOf(mood.preview.takeIf { it.isNotEmpty() }) }
    var retry by remember(mood) { mutableStateOf(0) }
    var failed by remember(mood) { mutableStateOf(false) }
    LaunchedEffect(mood, retry) {
        if (mood.browseId.isBlank()) return@LaunchedEffect
        failed = false
        if (items.isNullOrEmpty()) items = null
        try {
            val result = graph.musicExplore.category(app.mooziac.innertube.models.BrowseEndpoint(mood.browseId, mood.params))
            items = result.ifEmpty { mood.preview }
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            items = mood.preview
            failed = true
        }
    }
    ModalBottomSheet(
        onDismissRequest = { openMood = null },
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(mood.title, color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            val list = items
            when {
                list == null -> Box(Modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = tokens.accent)
                }
                list.isEmpty() -> {
                    Text(if (failed) "Couldn’t load this category" else "No results in this category", color = tokens.textSecondary)
                    androidx.compose.material3.TextButton(onClick = { retry++ }) { Text("Try again") }
                }
                else -> LazyColumn(Modifier.heightIn(max = 420.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(list, key = { item -> "${item.id}_${item.title}" }) { item ->
                        val cover = if (item is BrowseItem) rememberMoodArtwork(graph.musicExplore, item) else item.thumbnail
                        CollectionSheetRow(item = item, thumbnail = cover) {
                            when (item) {
                                is SongItem -> {
                                    val queue = list.filterIsInstance<SongItem>().map { it.toMooziacTrack() }
                                    graph.player.playTrack(item.toMooziacTrack(), queue.ifEmpty { listOf(item.toMooziacTrack()) })
                                }
                                is AlbumItem -> openDetail = item.albumDetail()
                                is ArtistItem -> openDetail = Detail(item.title, item.id, isAlbum = false, isArtist = true, artworkUrl = item.thumbnail)
                                is PlaylistItem -> openDetail = Detail(item.title, item.id, isAlbum = false, artworkUrl = item.thumbnail)
                                is BrowseItem -> openMood = Mood(item.title, item.browseEndpoint.browseId, item.browseEndpoint.params)
                            }
                            if (item !is BrowseItem && item !is SongItem) openMood = null
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CollectionSheetRow(
    item: YTItem,
    thumbnail: String? = item.thumbnail,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val shape = if (item is ArtistItem) CircleShape else RoundedCornerShape(10.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .clickable { onClick() }
            .padding(vertical = 6.dp, horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (item is BrowseItem && thumbnail.isNullOrBlank()) {
            val tint = item.accentColor?.let { Color(it.toInt()) } ?: tokens.accent
            Box(Modifier.size(48.dp).clip(shape).background(tint.copy(alpha = 0.20f)), contentAlignment = Alignment.Center) {
                Text(item.title.take(1).uppercase(), color = tokens.textPrimary, fontWeight = FontWeight.Bold)
            }
        } else AsyncImage(
            model = ArtworkUrl.highRes(thumbnail, item.id, 300),
            contentDescription = item.title,
            contentScale = ContentScale.Crop,
            modifier = Modifier.size(48.dp).clip(shape),
        )
        Text(
            text = item.title,
            color = tokens.textPrimary,
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = tokens.textTertiary)
    }
}
