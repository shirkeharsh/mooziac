package app.mooziac.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.sync.SyncGroup
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal enum class LibraryBox { YTM_LIKED, YTM_HISTORY, YTM_PLAYLISTS, PLAYLISTS, ARTISTS, ALBUMS, LIKED, DEVICE }

private fun MooziacTrack.art(): String = when {
    artworkUrl.isNotBlank() -> ArtworkUrl.highRes(artworkUrl, sizePx = 480)
    isLocal || id.startsWith("local:") -> ""
    else -> "https://i.ytimg.com/vi/$id/hqdefault.jpg"
}

private fun List<MooziacTrack>.arts() = asSequence().map { it.art() }.filter { it.isNotBlank() }

/** One cover per box, avoiding repeats where possible. A missing entry means "draw the default tile". */
@Composable
internal fun libraryBoxArt(graph: AppGraph, active: Boolean, canRead: Boolean, tick: Any): Map<LibraryBox, String> {
    val revision by graph.db.libraryRevision.collectAsState()
    val sync by graph.accountSync.state.collectAsState()
    var art by remember(sync.signedIn, sync.groups) { mutableStateOf<Map<LibraryBox, String>>(emptyMap()) }
    LaunchedEffect(active, canRead, tick, revision, sync.revision, sync.signedIn, sync.groups) {
        if (!active) return@LaunchedEffect
        art = withContext(Dispatchers.IO) {
            val liked = graph.db.fetchLikedTracks(limit = 30)
            val device = try {
                if (canRead) graph.localLibrary.scanDeviceAudio()
                else if (android.os.Build.VERSION.SDK_INT >= 29) graph.localLibrary.downloads().map { it.track }
                else emptyList()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                emptyList()
            }
            val playlists = graph.db.fetchPlaylists()
            val playlistArt = playlists.asSequence().map { it.coverUrl }.filter { it.isNotBlank() } +
                playlists.asSequence().filter { it.trackCount > 0 }
                    .flatMap { graph.db.fetchPlaylistTracks(it.id, limit = 4).arts() }
            val songs = liked + device
            val sources = listOf(
                LibraryBox.LIKED to liked.arts(),
                LibraryBox.PLAYLISTS to playlistArt,
                LibraryBox.YTM_LIKED to graph.accountSync.read(SyncGroup.LIKES).arts(),
                LibraryBox.YTM_HISTORY to graph.accountSync.read(SyncGroup.MUSIC_HISTORY)
                    .ifEmpty { graph.db.fetchRecentTracks(10) }.arts(),
                LibraryBox.YTM_PLAYLISTS to graph.accountSync.read(SyncGroup.PLAYLISTS).arts(),
                LibraryBox.ARTISTS to songs.filter { it.artist.isNotBlank() }.arts(),
                LibraryBox.ALBUMS to songs.filter { it.album.isNotBlank() }.arts(),
                LibraryBox.DEVICE to device.arts(),
            )
            val used = mutableSetOf<String>()
            buildMap {
                for ((box, urls) in sources) {
                    val pick = urls.firstOrNull { it !in used } ?: urls.firstOrNull() ?: continue
                    used += pick
                    put(box, pick)
                }
            }
        }
    }
    return art
}

@Composable
internal fun LibraryTile(
    label: String,
    icon: ImageVector,
    artworkUrl: String?,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(18.dp)
    var loaded by remember(artworkUrl) { mutableStateOf(false) }
    Box(
        modifier.clip(shape)
            .background(Brush.linearGradient(listOf(tokens.accent.copy(0.48f), tokens.cardBg)))
            .border(1.dp, tokens.glassBorder, shape)
            .clickable(onClick = onClick),
    ) {
        if (!artworkUrl.isNullOrBlank()) {
            AsyncImage(
                model = artworkUrl,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                onSuccess = { loaded = true },
                modifier = Modifier.fillMaxSize(),
            )
        }
        if (loaded) {
            Box(Modifier.fillMaxSize().background(
                Brush.verticalGradient(listOf(Color.Black.copy(0.15f), Color.Black.copy(0.78f)))))
        }
        Icon(
            icon, null, tint = Color.White,
            modifier = Modifier.align(Alignment.TopStart).padding(10.dp).size(34.dp)
                .background(Color.Black.copy(alpha = 0.55f), CircleShape).padding(7.dp),
        )
        Text(
            label, color = if (loaded) Color.White else tokens.textPrimary,
            fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 2, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.align(Alignment.BottomStart).padding(12.dp),
        )
    }
}
