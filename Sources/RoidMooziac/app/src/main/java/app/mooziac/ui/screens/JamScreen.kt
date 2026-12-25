package app.mooziac.ui.screens

import android.content.Context
import android.content.Intent
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import app.mooziac.R
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.ui.chrome.JamActions
import app.mooziac.ui.chrome.rememberJamActions
import app.mooziac.ui.player.formatTime
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLayerBackdrop
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.liquidGlass
import kotlinx.coroutines.delay

internal fun shareLounge(context: Context, code: String) {
    val share = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, "Join my Mooziac Lounge $code · https://mooziac.pages.dev/jam/$code")
    }
    context.startActivity(Intent.createChooser(share, "Share Lounge invite"))
}

@Composable
fun JamScreen(graph: AppGraph, bottomInsetPadding: Dp, active: Boolean, onOpenSettings: () -> Unit = {}) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val client = graph.jamClient
    val room by client.snapshot.collectAsState()
    val playback by graph.player.displayState.collectAsState()
    val jam = rememberJamActions(graph)
    val connected = showLounge(room)
    var info by remember(room.code) { mutableStateOf(false) }
    var expanded by remember(room.code) { mutableStateOf(false) }
    var showEmojiGrid by remember(room.code) { mutableStateOf(false) }
    val visible = loungeVisible(active && !info)
    val animateRows = visible && !LocalLowPower.current
    val bursts = rememberLoungeBursts(graph, room.code, visible && connected)
    val list = rememberLazyListState()
    val stageVisible = connected || list.firstVisibleItemIndex == 0
    val queue = remember(room.queue, room.isHost, playback.queue, playback.queueIndex, playback.repeatMode) {
        if (room.isHost && room.queue.isEmpty()) upcomingIndices(playback).map { playback.queue[it] }
        else room.queue
    }
    LaunchedEffect(connected, room.isPendingApproval) { list.scrollToItem(0) }
    BoxWithConstraints(Modifier.fillMaxSize().statusBarsPadding().padding(horizontal = 20.dp)) {
        val stageHeight = if (connected) {
            minOf(maxWidth * 0.62f, (maxHeight - bottomInsetPadding) * 0.28f).coerceIn(145.dp, 220.dp)
        } else {
            minOf(maxWidth * 0.83f, (maxHeight - bottomInsetPadding) * 0.46f).coerceIn(200.dp, 320.dp)
        }
        Column(Modifier.fillMaxSize()) {
            // Fixed header + player + controls when connected; only the lower list scrolls.
            Column(
                modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        stringResource(R.string.nav_lounge),
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = if (connected) 26.sp else 33.sp,
                        fontWeight = FontWeight.Bold,
                        letterSpacing = (-0.7).sp,
                        maxLines = 1,
                    )
                    Spacer(Modifier.weight(1f))
                    if (connected) {
                        Row(
                            Modifier
                                .clip(CircleShape)
                                .background(tokens.glassStrongFill)
                                .clickable(onClickLabel = stringResource(R.string.room_info)) { info = true }
                                .padding(horizontal = 8.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Box(Modifier.size(6.dp).background(Color(0xFF35C87A), CircleShape))
                            Text(
                                room.code,
                                color = tokens.textPrimary,
                                fontWeight = FontWeight.Bold,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                softWrap = false,
                            )
                            Icon(Icons.Rounded.Info, null, Modifier.size(13.dp), tint = tokens.textSecondary)
                        }
                        IconButton(
                            onClick = { shareLounge(context, room.code) },
                            modifier = Modifier.size(36.dp),
                        ) {
                            Icon(Icons.Rounded.Share, stringResource(R.string.invite_to_lounge), tint = tokens.textPrimary, modifier = Modifier.size(20.dp))
                        }
                        IconButton(
                            onClick = { client.disconnect() },
                            modifier = Modifier.size(36.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Close,
                                contentDescription = stringResource(R.string.leave_lounge),
                                tint = MaterialTheme.colorScheme.error,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                    val haptics = app.mooziac.ui.chrome.rememberMooziacHaptics()
                    IconButton(
                        onClick = { haptics.click(); onOpenSettings() },
                        modifier = Modifier.size(36.dp),
                    ) {
                        app.mooziac.ui.chrome.AccountAvatarIcon(graph = graph, tint = tokens.textPrimary, iconSize = 22.dp, avatarSize = 28.dp)
                    }
                }
                if (connected) {
                    val showVideo = active && playback.isVideoMode && !playback.isYouTubePlayback &&
                        playback.currentTrack?.id == room.currentTrack?.id && room.currentTrack != null
                    if (showVideo) {
                        androidx.compose.ui.viewinterop.AndroidView(
                            factory = { ctx -> androidx.media3.ui.PlayerView(ctx).apply { useController = false } },
                            update = { it.player = graph.player.controller },
                            onRelease = { it.player = null },
                            modifier = Modifier.fillMaxWidth().height(stageHeight).clip(RoundedCornerShape(18.dp)).background(Color.Black),
                        )
                    } else {
                        LoungeStage(graph, room, visible, bursts, Modifier.fillMaxWidth().height(stageHeight))
                    }
                    val song = room.currentTrack
                    Text(
                        song?.title ?: stringResource(R.string.ready_to_listen),
                        color = tokens.textPrimary,
                        maxLines = 1,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        song?.artist ?: if (room.isHost) stringResource(R.string.play_song_to_start) else stringResource(R.string.waiting_for_host),
                        color = tokens.textSecondary,
                        fontSize = 13.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (song != null && song.id == playback.currentTrack?.id && !playback.isYouTubePlayback) {
                        TextButton(
                            onClick = graph.player::toggleVideoMode,
                            enabled = !playback.isLoading,
                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 2.dp),
                        ) {
                            Text(if (playback.isVideoMode) stringResource(R.string.audio_only) else stringResource(R.string.watch_together), fontSize = 12.5.sp)
                        }
                    }
                    if (song != null) LoungeProgress(graph, room, visible)
                    Spacer(Modifier.height(8.dp))
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(tokens.glassFill)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val controls = room.canControl && room.currentTrack != null
                            IconButton(onClick = { client.skip(next = false) }, enabled = controls) {
                                Icon(Icons.Rounded.SkipPrevious, "Previous track")
                            }
                            IconButton(onClick = graph.player::togglePlayPause, enabled = controls) {
                                Icon(
                                    if (room.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                    if (room.isPlaying) "Pause Lounge" else "Play Lounge",
                                )
                            }
                            IconButton(onClick = graph.player::skipNext, enabled = controls) {
                                Icon(Icons.Rounded.SkipNext, "Next track")
                            }
                            IconButton(
                                enabled = room.currentTrack != null,
                                onClick = {
                                    graph.player.switchMode(false)
                                    client.syncNow()
                                    android.widget.Toast.makeText(context, "Syncing with Lounge…", android.widget.Toast.LENGTH_SHORT).show()
                                },
                            ) {
                                Icon(Icons.Rounded.Sync, stringResource(R.string.sync_with_lounge), modifier = Modifier.size(20.dp))
                            }
                            if (room.isHost) {
                                IconButton(
                                    onClick = {
                                        val next = !room.queueOnly
                                        client.setQueueOnly(next)
                                        android.widget.Toast.makeText(
                                            context,
                                            if (next) "Host-only controls ON" else "Everyone can control",
                                            android.widget.Toast.LENGTH_SHORT,
                                        ).show()
                                    },
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(if (room.queueOnly) tokens.accent.copy(alpha = 0.2f) else Color.Transparent),
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.Tune,
                                        contentDescription = "Host-only controls",
                                        tint = if (room.queueOnly) tokens.accent else tokens.textSecondary,
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        val next = !room.isLocked
                                        client.setLocked(next)
                                        android.widget.Toast.makeText(
                                            context,
                                            if (next) "Lobby locked" else "Lobby unlocked",
                                            android.widget.Toast.LENGTH_SHORT,
                                        ).show()
                                    },
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(if (room.isLocked) tokens.accent.copy(alpha = 0.2f) else Color.Transparent),
                                ) {
                                    Icon(
                                        imageVector = if (room.isLocked) Icons.Rounded.Lock else Icons.Rounded.LockOpen,
                                        contentDescription = if (room.isLocked) "Unlock lobby" else "Lock lobby",
                                        tint = if (room.isLocked) tokens.accent else tokens.textSecondary,
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                            }
                            Box {
                                IconButton(
                                    onClick = { showEmojiGrid = !showEmojiGrid },
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(if (showEmojiGrid) tokens.accent.copy(alpha = 0.2f) else Color.Transparent),
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.Mood,
                                        contentDescription = "Send reaction",
                                        tint = if (showEmojiGrid) tokens.accent else tokens.textSecondary,
                                        modifier = Modifier.size(20.dp),
                                    )
                                }
                                LoungeEmojiGridMenu(
                                    expanded = showEmojiGrid,
                                    onDismiss = { showEmojiGrid = false },
                                    onSelect = { emoji ->
                                        client.sendReaction(emoji)
                                        showEmojiGrid = false
                                    },
                                )
                            }
                        }
                        if (!room.isHost && (room.queueOnly || room.isLocked)) {
                            Text(
                                listOfNotNull(
                                    if (room.queueOnly) "Host-only controls" else null,
                                    if (room.isLocked) "Lobby locked" else null,
                                ).joinToString(" · "),
                                color = tokens.textSecondary,
                                fontSize = 12.sp,
                                modifier = Modifier.align(Alignment.CenterHorizontally).padding(bottom = 8.dp),
                            )
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                }
            }

            LazyColumn(
                state = list,
                modifier = Modifier.weight(1f).fillMaxWidth().imePadding(),
                contentPadding = PaddingValues(top = if (connected) 4.dp else 10.dp, bottom = bottomInsetPadding),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (!connected) {
                    item("stage-idle") {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            LoungeStage(graph, room, visible, bursts, Modifier.fillMaxWidth().height(stageHeight))
                            if (!room.isPendingApproval) {
                                Text("Music feels better together", color = tokens.textPrimary,
                                    fontFamily = AppDisplayFontFamily, fontSize = 23.sp, fontWeight = FontWeight.Bold,
                                    textAlign = TextAlign.Center)
                                Text("Listen together on Mac, Windows and Android", textAlign = TextAlign.Center,
                                    color = tokens.textSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
                if (room.isPendingApproval) {
                    item("pending") {
                        Column(Modifier.fillMaxWidth().liquidGlass(LocalLayerBackdrop.current).padding(18.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            Text("Lounge ${room.code}", fontWeight = FontWeight.Bold, color = tokens.textPrimary)
                            Text("Waiting for host approval", color = tokens.textSecondary)
                            TextButton(onClick = { client.disconnect() }) { Text("Cancel") }
                        }
                    }
                } else if (!connected) {
                    item("start") { LoungeEntry(room, jam) }
                } else {
                    if (room.isHost && room.pendingRequests.isNotEmpty()) {
                        item("requests") { LoungeSection("Join requests", room.pendingRequests.size) }
                        items(room.pendingRequests, key = { "request-${it.clientId}" }) { request ->
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(tokens.glassFill)
                                    .padding(horizontal = 10.dp, vertical = 6.dp)
                                    .then(if (animateRows) Modifier.animateItem() else Modifier),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                ListenerAvatar(request)
                                Text(request.displayName, Modifier.weight(1f).padding(start = 10.dp), color = tokens.textPrimary,
                                    maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
                                TextButton(onClick = { client.approveGuest(request.clientId) }) { Text("Approve", color = tokens.accent) }
                                TextButton(onClick = { client.denyGuest(request.clientId) }) { Text("Reject", color = MaterialTheme.colorScheme.error) }
                            }
                        }
                    }
                    item("listeners") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            LoungeSection("Listening together", room.participants.size)
                            LazyRow(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                items(room.participants, key = { "listener-${it.clientId}" }) { person ->
                                    Row(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(tokens.glassFill)
                                            .padding(start = 6.dp, end = if (room.isHost && !person.isHost) 6.dp else 12.dp, top = 6.dp, bottom = 6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                                    ) {
                                        ListenerAvatar(person)
                                        Text(
                                            text = person.displayName + if (person.clientId == client.localClientId) " (you)" else "",
                                            color = tokens.textPrimary,
                                            fontSize = 13.5.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (person.isHost) {
                                            Text(
                                                text = "Host",
                                                color = tokens.accent,
                                                fontWeight = FontWeight.SemiBold,
                                                fontSize = 11.sp,
                                                modifier = Modifier
                                                    .background(tokens.accent.copy(0.14f), CircleShape)
                                                    .padding(horizontal = 7.dp, vertical = 2.dp),
                                            )
                                        } else if (room.isHost) {
                                            Icon(
                                                imageVector = Icons.Rounded.Close,
                                                contentDescription = "Remove ${person.displayName}",
                                                tint = MaterialTheme.colorScheme.error,
                                                modifier = Modifier
                                                    .size(18.dp)
                                                    .clip(CircleShape)
                                                    .clickable { client.kickGuest(person.clientId) }
                                                    .padding(2.dp),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    item("queue") {
                        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(tokens.glassFill)
                            .clickable { expanded = !expanded }.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                            LoungeSection(stringResource(R.string.up_next), queue.size)
                            Spacer(Modifier.weight(1f))
                            Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                                if (expanded) "Collapse queue" else "Expand queue", tint = tokens.textPrimary)
                        }
                    }
                    if (expanded) {
                        if (room.isHost && room.queue.isEmpty() && queue.isNotEmpty()) item("local-queue") {
                            Text("From your player queue", color = tokens.textSecondary, fontSize = 13.sp,
                                modifier = Modifier.padding(horizontal = 12.dp))
                        }
                        if (queue.isEmpty()) item("empty") {
                            Text("No songs queued yet", color = tokens.textSecondary, modifier = Modifier.padding(horizontal = 12.dp))
                        }
                        itemsIndexed(queue) { index, song ->
                            Row(Modifier.fillMaxWidth().then(if (animateRows) Modifier.animateItem() else Modifier)
                                .clickable(enabled = room.canControl, onClickLabel = "Play in Lounge") {
                                    if (room.queue.isNotEmpty()) client.playQueueIndex(index, song.id)
                                    else upcomingIndices(playback).getOrNull(index)?.let { graph.player.selectQueuedTrack(it, song.id) }
                                }.padding(horizontal = 12.dp, vertical = 5.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Text((index + 1).toString(), color = tokens.textSecondary, modifier = Modifier.width(32.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(song.title, color = tokens.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(song.artist, color = tokens.textSecondary, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis, fontSize = 13.sp)
                                }
                            }
                        }
                    }
                    item("leave") {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            TextButton(onClick = { shareLounge(context, room.code) }) { Text("Invite friends", color = tokens.accent) }
                            TextButton(onClick = { client.disconnect() }) {
                                Text("Leave Lounge", color = MaterialTheme.colorScheme.error)
                            }
                        }
                    }
                }
            }
        }
        if (!stageVisible) ReactionOverlay(bursts, Modifier.align(Alignment.BottomCenter)
            .padding(bottom = bottomInsetPadding).fillMaxWidth().height(160.dp))
    }
    if (connected && info) {
        AlertDialog(onDismissRequest = { info = false }, containerColor = tokens.dialogSurface,
            title = { Text("Lounge ${room.code}", color = tokens.textPrimary) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (room.isHost) "Hosting" else "Joined as ${jam.displayName}", color = tokens.textPrimary)
                    Text("Round trip  ·  ${room.rttMs} ms", color = tokens.textSecondary)
                    Text("Clock offset  ·  ${room.clockOffsetMs} ms", color = tokens.textSecondary)
                }
            },
            confirmButton = { TextButton(onClick = { info = false }) { Text("Done") } },
            dismissButton = { TextButton(onClick = { shareLounge(context, room.code) }) { Text("Invite") } })
    }
}

@Composable
private fun LoungeSection(title: String, count: Int) {
    val tokens = LocalMooziacTokens.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, color = tokens.textPrimary, fontFamily = AppDisplayFontFamily, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        Text(count.toString(), color = tokens.textSecondary, fontFamily = AppDisplayFontFamily, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun LoungeEntry(room: JamRoomSnapshot, jam: JamActions) {
    val tokens = LocalMooziacTokens.current
    var code by rememberSaveable { mutableStateOf("") }
    Column(Modifier.fillMaxWidth().liquidGlass(LocalLayerBackdrop.current).animateContentSize().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Button(onClick = jam.create, enabled = !room.isConnecting, modifier = Modifier.fillMaxWidth().height(50.dp),
            colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent)) {
            Text("Start a Lounge", fontWeight = FontWeight.Bold, fontSize = 16.sp)
        }
        val entryShape = RoundedCornerShape(16.dp)
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(code, onValueChange = { code = it.uppercase().filter(Char::isLetterOrDigit).take(6) },
                placeholder = { Text("Lounge code", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                singleLine = true, enabled = !room.isConnecting,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters),
                colors = OutlinedTextFieldDefaults.colors(focusedTextColor = tokens.textPrimary,
                    unfocusedTextColor = tokens.textPrimary, focusedBorderColor = tokens.accent,
                    unfocusedBorderColor = tokens.glassBorder, unfocusedPlaceholderColor = tokens.textSecondary,
                    focusedPlaceholderColor = tokens.textSecondary),
                shape = entryShape, modifier = Modifier.weight(1f).fillMaxHeight().heightIn(min = 56.dp))
            FilledTonalButton(onClick = { jam.join(code) }, enabled = !room.isConnecting && code.length == 6,
                shape = entryShape, modifier = Modifier.fillMaxHeight().heightIn(min = 56.dp)) {
                Text("Join")
            }
        }
        if (room.isConnecting) LinearProgressIndicator(Modifier.fillMaxWidth(), color = tokens.accent)
        room.error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
        Row(Modifier.fillMaxWidth().clip(CircleShape).clickable(enabled = !room.isConnecting, onClick = jam.editName)
            .padding(horizontal = 4.dp, vertical = 6.dp), horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically) {
            Text(if (jam.displayName.isBlank()) "Choose a display name" else "Listening as ${jam.displayName}",
                color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.width(7.dp))
            Icon(Icons.Rounded.Edit, "Edit display name", Modifier.size(15.dp), tint = tokens.textSecondary)
        }
    }
}

private val loungeEmojiGrid = listOf(
    listOf("❤️", "🔥", "😂", "🎧", "👋"),
    listOf("✨", "🥹", "😍", "🤯", "👏"),
    listOf("🫶", "💃", "🕺", "💯", "🚀"),
)

@Composable
private fun LoungeEmojiGridMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    onSelect: (String) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(18.dp),
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            loungeEmojiGrid.forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { emoji ->
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .clip(CircleShape)
                                .background(tokens.glassStrongFill)
                                .clickable { onSelect(emoji) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(emoji, fontSize = 20.sp)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LoungeProgress(graph: AppGraph, room: JamRoomSnapshot, active: Boolean) {
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val track = room.currentTrack ?: return
    val playback by graph.player.displayState.collectAsState()
    val duration = if (playback.currentTrack?.id == track.id && playback.durationMs > 0L) playback.durationMs
        else track.durationSec * 1000L
    var position by remember(track.id) { mutableLongStateOf(room.estimatedPositionMs()) }
    val canSeek = room.canControl && duration > 0 && !playback.isYouTubePlayback && playback.currentTrack?.id == track.id
    var seeking by remember(track.id, canSeek) { mutableStateOf<Float?>(null) }
    var barWidthPx by remember { mutableIntStateOf(1) }

    LaunchedEffect(active, track.id, room.isHost, room.isPlaying, room.anchorServerMs, room.anchorPositionSec,
        room.clockOffsetMs, room.playbackRate, lowPower) {
        if (!active) return@LaunchedEffect
        do {
            val local = graph.player.state.value
            position = if (room.isHost && local.currentTrack?.id == track.id) local.positionMs else room.estimatedPositionMs()
            if (!room.isPlaying) break
            delay(if (lowPower) 1000L else 250L)
        } while (true)
    }

    val displayedPos = seeking?.toLong() ?: position
    val fraction = if (duration > 0L) (displayedPos.toFloat() / duration.toFloat()).coerceIn(0f, 1f) else 0f

    Row(
        Modifier.fillMaxWidth().padding(top = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(formatTime(displayedPos), color = tokens.textSecondary, fontSize = 11.5.sp)
        Box(
            modifier = Modifier
                .weight(1f)
                .height(26.dp)
                .onSizeChanged { barWidthPx = it.width.coerceAtLeast(1) }
                .then(
                    if (canSeek) {
                        Modifier
                            .pointerInput(track.id, duration) {
                                detectTapGestures { offset ->
                                    val ratio = (offset.x / barWidthPx.toFloat()).coerceIn(0f, 1f)
                                    val target = (ratio * duration).toLong()
                                    position = target
                                    graph.player.seekTo(target)
                                }
                            }
                            .pointerInput(track.id, duration) {
                                detectHorizontalDragGestures(
                                    onDragStart = { offset ->
                                        val ratio = (offset.x / barWidthPx.toFloat()).coerceIn(0f, 1f)
                                        seeking = ratio * duration.toFloat()
                                    },
                                    onHorizontalDrag = { change, _ ->
                                        change.consume()
                                        val ratio = (change.position.x / barWidthPx.toFloat()).coerceIn(0f, 1f)
                                        seeking = ratio * duration.toFloat()
                                    },
                                    onDragEnd = {
                                        seeking?.let {
                                            position = it.toLong()
                                            graph.player.seekTo(position)
                                        }
                                        seeking = null
                                    },
                                    onDragCancel = { seeking = null },
                                )
                            }
                    } else Modifier,
                ),
            contentAlignment = Alignment.CenterStart,
        ) {
            // Sleek thin track (3.5dp)
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(3.5.dp)
                    .clip(CircleShape)
                    .background(tokens.glassStrongFill),
            ) {
                Box(
                    Modifier
                        .fillMaxHeight()
                        .fillMaxWidth(fraction)
                        .background(tokens.accent, CircleShape),
                )
            }
            if (canSeek) {
                val thumbSize = if (seeking != null) 12.dp else 9.dp
                Box(
                    Modifier
                        .fillMaxWidth(fraction)
                        .wrapContentWidth(Alignment.End, unbounded = true)
                        .size(thumbSize)
                        .clip(CircleShape)
                        .background(Color.White),
                )
            }
        }
        Text(if (duration > 0) formatTime(duration) else "–:––", color = tokens.textSecondary, fontSize = 11.5.sp)
    }
}
