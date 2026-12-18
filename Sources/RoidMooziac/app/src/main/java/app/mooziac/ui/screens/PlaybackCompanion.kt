package app.mooziac.ui.screens

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.ui.chrome.WidgetCorner
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage

internal fun homePlayerDocked(state: PlayerUiState, inExplore: Boolean) =
    state.currentTrack != null && state.isMiniPlayerDocked && !state.isYouTubePlayback && !inExplore

internal fun showLounge(room: JamRoomSnapshot) =
    room.isConnected && !room.isPendingApproval && room.code.isNotBlank()

internal fun upcomingIndices(state: PlayerUiState): List<Int> {
    if (state.queueIndex !in state.queue.indices) return emptyList()
    return buildList {
        addAll((state.queueIndex + 1) until state.queue.size)
        if (state.repeatMode == MooziacRepeatMode.ALL) addAll(0 until state.queueIndex)
    }
}

@Composable
internal fun PlaybackCompanion(
    graph: AppGraph, state: PlayerUiState, openLounge: () -> Unit, explore: () -> Unit,
) {
    val room by graph.jamClient.snapshot.collectAsState()
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(WidgetCorner)
    val tint = tokens.accent.copy(alpha = if (tokens.isLightSurface) 0.10f else 0.16f)
    val connected = showLounge(room)
    Crossfade(
        targetState = connected,
        modifier = Modifier.fillMaxSize().clip(shape).background(tokens.cardBg)
            .background(Brush.linearGradient(listOf(tint, tokens.glassFill)))
            .then(if (connected || tokens.pureOledBlack) Modifier.border(1.dp, tokens.glassBorder, shape) else Modifier),
        animationSpec = tween(if (LocalLowPower.current) 0 else 260),
        label = "Queue and Lounge",
    ) { showingLounge ->
        if (showingLounge) LoungeCard(room, openLounge)
        else QueueCard(graph, state, explore)
    }
}

@Composable
internal fun QueueCard(graph: AppGraph, state: PlayerUiState, explore: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    val indices = remember(state.queue, state.queueIndex, state.repeatMode) { upcomingIndices(state) }
    Column(Modifier.fillMaxSize().padding(horizontal = 15.dp)) {
        Row(Modifier.fillMaxWidth().height(46.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.AutoMirrored.Rounded.QueueMusic, null, tint = tokens.accent)
            Text("Up next", fontFamily = AppDisplayFontFamily, fontWeight = FontWeight.Bold, fontSize = 18.sp, color = tokens.textPrimary)
            if (indices.isNotEmpty()) {
                Text(
                    text = indices.size.toString(),
                    color = tokens.textSecondary,
                    fontFamily = AppDisplayFontFamily,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp,
                )
            }
        }
        if (indices.isEmpty()) {
            Row(Modifier.fillMaxWidth().weight(1f).clickable(onClick = explore),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                Text("Explore more music", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold)
                Icon(Icons.Rounded.ChevronRight, null, tint = tokens.accent)
            }
        } else key(state.currentTrack?.id, state.queueIndex) {
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 10.dp)) {
                items(indices, key = { it }) { index ->
                    val song = state.queue[index]
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                            .clickable { graph.player.selectQueuedTrack(index, song.id) }
                            .padding(vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(Modifier.size(42.dp).clip(RoundedCornerShape(10.dp)).background(tokens.glassStrongFill),
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Rounded.MusicNote, null, tint = tokens.textSecondary)
                            AsyncImage(ArtworkUrl.highRes(song.artworkUrl, song.id, 180), null,
                                Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        }
                        Column(Modifier.weight(1f)) {
                            Text(song.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(song.artist, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                        Icon(Icons.Rounded.PlayArrow, null, tint = tokens.textSecondary, modifier = Modifier.size(19.dp))
                    }
                }
            }
        }
    }
}

@Composable
internal fun LoungeCard(room: JamRoomSnapshot, openLounge: () -> Unit) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val listeners = room.participants.sortedByDescending { it.isHost }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        Row(Modifier.fillMaxWidth().height(50.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).clickable(onClickLabel = "Open Lounge", onClick = openLounge),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(8.dp).background(tokens.accent, CircleShape))
                Text("Lounge · ${room.code}", fontWeight = FontWeight.Bold, color = tokens.textPrimary,
                    fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textSecondary)
            }
            IconButton(onClick = { shareLounge(context, room.code) }, enabled = showLounge(room)) {
                Icon(Icons.Rounded.Share, "Share Lounge invite", tint = tokens.accent)
            }
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 10.dp)) {
            items(listeners, key = { it.clientId }) { person ->
                Row(Modifier.fillMaxWidth().clickable(onClick = openLounge).padding(vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(32.dp).background(tokens.glassStrongFill, CircleShape), contentAlignment = Alignment.Center) {
                        Text(person.displayName.take(1).uppercase(), color = tokens.textPrimary, fontWeight = FontWeight.Bold)
                    }
                    Text(person.displayName, color = tokens.textPrimary, modifier = Modifier.weight(1f),
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(if (person.isHost) "Host" else "Listener", color = tokens.textSecondary, fontSize = 12.sp)
                }
            }
            item {
                val count = listeners.size
                Text(if (count == 0) "Open Lounge" else "$count listening together",
                    color = tokens.textSecondary, fontSize = 13.sp,
                    modifier = Modifier.fillMaxWidth().clickable(onClick = openLounge).padding(vertical = 8.dp))
            }
        }
    }
}
