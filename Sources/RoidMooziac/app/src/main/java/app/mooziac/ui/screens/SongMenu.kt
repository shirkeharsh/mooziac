package app.mooziac.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import app.mooziac.core.library.DownloadedAudio
import app.mooziac.ui.player.PlaylistPicker
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.PlaylistPlay
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Radio
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

var menuSong by mutableStateOf<MooziacTrack?>(null)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SongMenuHost(graph: AppGraph) {
    val t = menuSong ?: return
    SongActions(graph, t, dismiss = { menuSong = null })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SongActions(
    graph: AppGraph, t: MooziacTrack, dismiss: () -> Unit,
    trim: (() -> Unit)? = null, remove: (() -> Unit)? = null,
    unlike: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    var picker by remember(t.id) { mutableStateOf(false) }
    var info by remember(t.id) { mutableStateOf(false) }
    val song by produceState<DownloadedAudio?>(null, t.id) {
        value = runCatching { graph.localLibrary.downloadFor(t) }.getOrNull()
    }
    val playback by graph.player.displayState.collectAsState()
    val revision by graph.db.libraryRevision.collectAsState()
    val video = playback.isYouTubePlayback && playback.currentTrack?.id == t.id
    val liked by produceState<Boolean?>(null, t.id, revision, video) {
        value = withContext(Dispatchers.IO) { graph.accountSync.isLiked(t, video) }
    }
    if (picker) {
        PlaylistPicker(graph, t, dismiss)
        return
    }
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()

    fun act(block: suspend () -> Unit) = scope.launch {
        block()
        dismiss()
    }

    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                AsyncImage(
                    model = ArtworkUrl.highRes(t.artworkUrl, t.id, 300),
                    contentDescription = t.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.size(52.dp).clip(RoundedCornerShape(12.dp)),
                )
                Column(modifier = Modifier.weight(1f)) {
                    Text(t.title, color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(t.artist, color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }

            HorizontalDivider(color = tokens.divider)

            if (!t.isLocal && !video) SongSheetAction(Icons.AutoMirrored.Rounded.QueueMusic, "Add song to YouTube queue") {
                val ok = graph.player.addMusicToVideoQueue(t)
                android.widget.Toast.makeText(context, if (ok) "Song queued" else "Start a YouTube video first", android.widget.Toast.LENGTH_SHORT).show()
                dismiss()
            }
            if (!t.isLocal && !video) SongSheetAction(Icons.Rounded.PlayArrow, "Watch music video") {
                act {
                    val id = withContext(Dispatchers.IO) { app.mooziac.core.youtube.inlineVideoId(t) }
                    if (id == null) android.widget.Toast.makeText(context, "No matching music video found", android.widget.Toast.LENGTH_SHORT).show()
                    else graph.player.playTrack(t.copy(id = id, artworkUrl = "https://i.ytimg.com/vi/$id/hqdefault.jpg"), videoMode = true)
                }
            }
            SongSheetAction(Icons.AutoMirrored.Rounded.PlaylistPlay, "Play Next") {
                act { graph.player.playNext(t) }
            }
            SongSheetAction(Icons.AutoMirrored.Rounded.QueueMusic, "Add to Queue") {
                act { graph.player.addToQueue(t) }
            }
            SongSheetAction(Icons.AutoMirrored.Rounded.PlaylistAdd, "Add to Playlist") { picker = true }
            liked?.let { isLiked ->
                SongSheetAction(if (isLiked) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                    if (isLiked) "Remove from Liked Songs" else "Add to Liked Songs") {
                    if (isLiked && unlike != null) unlike() else graph.player.setLiked(t, !isLiked)
                    dismiss()
                }
            }
            if (t.isLocal) {
                if (trim != null) SongSheetAction(Icons.Rounded.ContentCut, "Trim Audio") { dismiss(); trim() }
                SongSheetAction(Icons.Rounded.Share, "Share Audio") { shareAudio(context, t); dismiss() }
            } else {
                val active = playback.isRadioActive && playback.currentTrack?.id == t.id
                app.mooziac.ui.chrome.RadioToggle(active, onToggle = {
                    act { graph.player.toggleRadio(t) }
                }, menu = true)
                t.artistForNavigation()?.let { artist ->
                    SongSheetAction(Icons.Rounded.Person, "Go to Artist") {
                        act {
                            val detail = artist.artistDetail()
                            if (detail != null) openDetail = detail
                            else android.widget.Toast.makeText(context, "Couldn’t find this artist", android.widget.Toast.LENGTH_SHORT).show()
                        }
                    }
                }
                SongSheetAction(Icons.Rounded.Album, "Go to Album") {
                    act {
                        val a = withContext(Dispatchers.IO) { YouTube.search("${t.album.ifBlank { t.title }} ${t.artist}", YouTube.SearchFilter.FILTER_ALBUM).getOrNull() }
                            ?.items?.filterIsInstance<AlbumItem>()?.firstOrNull()
                        if (a != null) openDetail = a.albumDetail()
                    }
                }
            }
            SongSheetAction(Icons.Rounded.Info, "Song Information") { info = !info }
            if (info) {
                val details = listOfNotNull(t.album.takeIf { it.isNotBlank() },
                    "%d:%02d".format(t.durationSec / 60, t.durationSec % 60),
                    song?.let { android.text.format.Formatter.formatFileSize(context, it.bytes) },
                    song?.filename)
                Text(details.joinToString(" · "), color = tokens.textSecondary, fontSize = 13.sp)
            }
            if (remove != null) SongSheetAction(Icons.Rounded.RemoveCircleOutline, "Remove from Playlist") {
                dismiss()
                remove()
            }
            song?.takeIf { it.track.id == t.id }?.let { saved ->
                HorizontalDivider(color = tokens.divider)
                SongSheetAction(Icons.Rounded.DeleteOutline, "Delete Download", destructive = true) {
                    dismiss()
                    graph.localLibrary.pendingDelete.value = saved
                }
            }
        }
    }
}

@Composable
private fun SongSheetAction(
    icon: ImageVector,
    label: String,
    destructive: Boolean = false,
    onClick: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .clickable { haptics.click(); onClick() }
            .padding(horizontal = 8.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Icon(icon, contentDescription = null, tint = if (destructive) Destructive else tokens.accent, modifier = Modifier.size(22.dp))
        Text(label, color = if (destructive) Destructive else tokens.textPrimary, fontSize = 15.5.sp, fontWeight = FontWeight.Medium)
    }
}

/** Swipe a row right or left. */
fun Modifier.onSwipe(key: Any, onRight: () -> Unit, onLeft: () -> Unit): Modifier = pointerInput(key) {
    var x = 0f
    detectHorizontalDragGestures(
        onDragStart = { x = 0f },
        onDragEnd = { if (x > 100.dp.toPx()) onRight() else if (x < -100.dp.toPx()) onLeft() },
    ) { change, amount -> change.consume(); x += amount }
}
