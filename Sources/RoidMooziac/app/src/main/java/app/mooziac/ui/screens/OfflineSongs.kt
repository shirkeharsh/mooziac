package app.mooziac.ui.screens

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.library.DownloadOrder
import app.mooziac.core.library.DownloadedAudio
import app.mooziac.core.library.sortedSongs
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
internal fun OfflineSongs(
    graph: AppGraph, downloads: List<DownloadedAudio>?, error: Boolean, active: Int,
    canRead: Boolean, accessLabel: String, access: () -> Unit, refresh: () -> Unit,
    openQueue: () -> Unit, options: (MooziacTrack) -> Unit, bottom: Dp,
) {
    val tokens = LocalMooziacTokens.current
    val context = LocalContext.current
    var search by rememberSaveable { mutableStateOf("") }
    var order by rememberSaveable { mutableStateOf(DownloadOrder.RECENT) }
    var sorting by remember { mutableStateOf(false) }
    val tracks = remember(downloads, search, order) { downloads.orEmpty().sortedSongs(search, order) }
    val bytes = remember(downloads) { downloads.orEmpty().sumOf { it.bytes } }
    LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = PaddingValues(bottom = bottom + 16.dp)) {
        if (!downloads.isNullOrEmpty() && search.isBlank()) item {
            LibraryHeader("Downloads", tracks = tracks)
        }
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(if (downloads == null) "Saved songs" else
                    "${downloads.size} songs · ${Formatter.formatFileSize(context, bytes)}",
                    fontSize = 13.sp, color = tokens.textSecondary, modifier = Modifier.weight(1f))
                TextButton(onClick = openQueue) {
                    Text(if (active > 0) "Queue · $active active" else "Queue & History", color = tokens.accent)
                }
            }
        }
        if (error) item {
            Text("Couldn’t read saved music.", color = tokens.textSecondary)
            TextButton(onClick = refresh) { Text("Retry", color = tokens.accent) }
        } else if (downloads == null) item {
            LinearProgressIndicator(Modifier.fillMaxWidth(), color = tokens.accent)
        } else if (downloads.isEmpty()) item {
            Text(if (canRead) "No saved songs found. Tap + to download music." else "No saved songs visible yet.", color = tokens.textSecondary,
                modifier = Modifier.padding(vertical = 12.dp))
        } else {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(search, { search = it }, Modifier.weight(1f), singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        placeholder = { Text("Search downloads", color = tokens.textTertiary) },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = tokens.textPrimary, unfocusedTextColor = tokens.textPrimary,
                            focusedBorderColor = tokens.accent, unfocusedBorderColor = tokens.fieldBorder,
                            focusedContainerColor = tokens.fieldFill, unfocusedContainerColor = tokens.fieldFill,
                            cursorColor = tokens.accent),
                        trailingIcon = if (search.isBlank()) null else ({
                            IconButton(onClick = { search = "" }) { Icon(Icons.Rounded.Close, "Clear search", tint = tokens.textSecondary) }
                        }))
                    Box {
                        IconButton(onClick = { sorting = true }) {
                            Icon(Icons.AutoMirrored.Rounded.Sort, "Sort by ${order.label}", tint = tokens.textPrimary)
                        }
                        DropdownMenu(expanded = sorting, onDismissRequest = { sorting = false },
                            containerColor = tokens.dialogSurface) {
                            DownloadOrder.entries.forEach { choice ->
                                DropdownMenuItem(text = { Text(choice.label,
                                    color = if (order == choice) tokens.accent else tokens.textPrimary) },
                                    onClick = { order = choice; sorting = false })
                            }
                        }
                    }
                }
                Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    listOf(false, true).forEach { shuffle ->
                        TextButton(onClick = { graph.player.playList(tracks, shuffle) },
                            modifier = Modifier.weight(1f), enabled = tracks.isNotEmpty(),
                            colors = ButtonDefaults.textButtonColors(containerColor = tokens.glassFill, contentColor = tokens.accent)) {
                            Icon(if (shuffle) Icons.Rounded.Shuffle else Icons.Rounded.PlayArrow, null, Modifier.size(19.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(if (shuffle) "Shuffle" else "Play All")
                        }
                    }
                }
            }
            if (tracks.isEmpty()) item { Text("No matching songs", color = tokens.textSecondary) }
            items(tracks, key = { it.id }) { track ->
                Row(Modifier.fillMaxWidth().combinedClickable(onLongClick = { options(track) }) {
                    graph.player.playTrack(track, tracks)
                }.padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.size(50.dp).clip(RoundedCornerShape(10.dp)).background(tokens.glassStrongFill),
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.MusicNote, null, tint = tokens.textTertiary)
                        AsyncImage(track.artworkUrl, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    }
                    Column(Modifier.weight(1f)) {
                        Text(track.title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(track.artist, color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Text("%d:%02d".format(track.durationSec / 60, track.durationSec % 60),
                        fontSize = 12.sp, color = tokens.textSecondary)
                    MoreActions(track.title) { options(track) }
                }
            }
        }
        if (!canRead) item {
            Text(if (android.os.Build.VERSION.SDK_INT < 29) "Allow audio access to show your saved songs."
                else "Missing older downloads? Allow audio access to find music from previous installations.",
                color = tokens.textSecondary, fontSize = 13.sp, modifier = Modifier.padding(top = 16.dp))
            TextButton(onClick = access) { Text(accessLabel, color = tokens.accent) }
        }
    }
}
