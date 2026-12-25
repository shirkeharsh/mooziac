@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.mooziac.ui.youtube

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.*
import app.mooziac.core.youtube.*
import app.mooziac.innertube.*
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.*

internal fun Context.notice(message: String) = Toast.makeText(this, message, Toast.LENGTH_SHORT).show()

internal fun Context.openVideoLink(url: String) {
    runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
        .onFailure { notice("No app available to open this link") }
}

internal fun Context.shareVideoText(text: String) {
    val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    runCatching { startActivity(Intent.createChooser(intent, "Share")) }.onFailure { notice("Sharing unavailable") }
}

internal fun CoroutineScope.subscribe(context: Context, channel: String, value: Boolean, done: (Boolean) -> Unit) {
    launch {
        val result = withContext(Dispatchers.IO) { YouTube.ytSubscribeChannel(channel, value) }
        if (result.isSuccess) done(value) else context.notice("Couldn’t update subscription. Check your sign-in.")
    }
}

@Composable
internal fun VideoSheet(title: String, dismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val t = LocalMooziacTokens.current
    ModalBottomSheet(onDismissRequest = dismiss, containerColor = t.dialogSurface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding()
            .padding(horizontal = 20.dp).padding(bottom = 22.dp)) {
            Text(title, fontSize = 21.sp, fontWeight = FontWeight.Bold, color = t.textPrimary, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(12.dp))
            content()
        }
    }
}

@Composable
internal fun Action(label: String, hint: String = "", checked: Boolean? = null, click: () -> Unit) {
    val t = LocalMooziacTokens.current
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(onClick = click)
        .heightIn(min = 48.dp).padding(vertical = 8.dp, horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, fontSize = 16.sp, fontWeight = FontWeight.Medium, color = t.textPrimary)
            if (hint.isNotBlank()) Text(hint, fontSize = 13.sp, color = t.textSecondary)
        }
        if (checked == null) Icon(Icons.Rounded.ChevronRight, null, tint = t.textTertiary)
        else Switch(checked, null)
    }
}

@Composable
internal fun VideoMore(graph: AppGraph, video: YtVideoItem, positionMs: Long = 0L,
    tint: Color = LocalMooziacTokens.current.textPrimary, short: Boolean = false,
    onPlay: (() -> Unit)? = null, onShow: (Boolean) -> Unit = {}) {
    var open by remember(video.id) { mutableStateOf(false) }
    IconButton(onClick = { open = true; onShow(true) }) {
        Icon(Icons.Rounded.MoreVert, "More actions for ${video.title}", tint = tint)
    }
    if (open) VideoActions(graph, video, positionMs, short, onPlay) { open = false; onShow(false) }
}

@Composable
internal fun SaveVideo(graph: AppGraph, video: YtVideoItem, close: () -> Unit) {
    val library = graph.videos
    val context = LocalContext.current
    var name by remember { mutableStateOf("") }
    VideoSheet("Save on this device", close) {
        library.library.lists.forEach { (key, items) ->
            Action(key, checked = items.any { it.id == video.id }) {
                library.edit { toggle(key, video) }
                if (graph.ytFeed.localTab(graph.ytFeed.activeTab.value)) graph.ytFeed.refresh()
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(name, { name = it.take(60) }, Modifier.weight(1f), singleLine = true,
                label = { Text("New video playlist") })
            TextButton(enabled = name.isNotBlank() && name.trim() !in library.library.lists,
                onClick = { library.edit { toggle(name.trim(), video) }; name = "" }) { Text("Create") }
        }
        Action("Save to your YouTube account", "Opens the original video in YouTube") {
            context.openVideoLink("https://www.youtube.com/watch?v=${video.id}")
        }
        Button(onClick = close, modifier = Modifier.fillMaxWidth()) { Text("Done") }
    }
}

@Composable
private fun VideoActions(graph: AppGraph, video: YtVideoItem, positionMs: Long, short: Boolean,
    onPlay: (() -> Unit)?, close: () -> Unit) {
    val context = LocalContext.current
    val library = graph.videos
    val url = if (short) "https://www.youtube.com/shorts/${video.id}" else "https://www.youtube.com/watch?v=${video.id}"
    val scope = rememberCoroutineScope()
    var saving by remember { mutableStateOf(false) }
    if (saving) {
        SaveVideo(graph, video, close)
        return
    }
    val later = library.library.lists[LATER].orEmpty().any { it.id == video.id }
    fun finish(message: String) { context.notice(message); close() }
    fun hide(reason: String) {
        library.update { copy(hidden = hidden + (video.id to "$reason · ${video.title}")) }
        finish("Hidden from Mooziac recommendations")
    }
    VideoSheet(video.title, close) {
        if (onPlay != null) Action("Open in full player") { close(); onPlay() }
        Action(if (later) "Remove from Watch Later" else "Watch Later", "On this device") {
            library.edit { toggle(LATER, video) }
            if (graph.ytFeed.activeTab.value == LATER) graph.ytFeed.refresh()
            close()
        }
        Action("Save to playlist") { saving = true }
        if (!short) {
            if (graph.player.youtubeMode.value) {
                Action("Play next") { graph.player.playNext(video.toMooziacTrack()); close() }
                Action("Add to queue") { graph.player.addToQueue(video.toMooziacTrack()); close() }
            }
        }
        Action("Share") { context.shareVideoText(url); close() }
        if (positionMs >= 1000) Action("Share from ${videoTime(positionMs)}") {
            context.shareVideoText("https://youtu.be/${video.id}?t=${positionMs / 1000}"); close()
        }
        HorizontalDivider()
        if (graph.ytFeed.activeTab.value == "History") Action("Remove from device history") {
            scope.launch {
                withContext(Dispatchers.IO) { graph.db.removeHistory(true, video.id); graph.ytTaste.removeHistory(video.id) }
                graph.ytFeed.refresh()
                finish("Device history updated. Account history is separate.")
            }
        }
        Action("Not interested") { hide("Not interested") }
        Action("Already watched") { hide("Watched") }
        if (video.channelName.isNotBlank() || !video.channelId.isNullOrBlank()) {
            Action("Don’t recommend this channel", video.channelName) {
                library.update { copy(channels = channels + (channelKey(video) to video.channelName)) }
                finish("Channel hidden from Mooziac recommendations")
            }
        }
        HorizontalDivider()
        Action(if (short) "Report Short on YouTube" else "Report video on YouTube", "Choose More → Report in YouTube") {
            context.openVideoLink(url); close()
        }
        video.channelId?.takeIf { it.isNotBlank() }?.let { id ->
            Action("Report channel on YouTube", "Opens the channel page") {
                context.openVideoLink("https://www.youtube.com/channel/$id/about"); close()
            }
        }
        if (short) Action("Original sound on YouTube", "Tap the sound on the Short") { context.openVideoLink(url); close() }
        Action("Open in YouTube") { context.openVideoLink(url); close() }
    }
}

@Composable
internal fun VideoPreferences(graph: AppGraph, close: () -> Unit) {
    val store = graph.videos
    val options = store.options
    val context = LocalContext.current
    val feed = graph.ytFeed
    val scope = rememberCoroutineScope()
    var section by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    val t = LocalMooziacTokens.current
    VideoSheet(section.ifBlank { "YouTube settings" }, { if (section.isBlank()) close() else section = "" }) {
        if (section.isNotBlank()) TextButton(onClick = { section = "" }) { Text("Back to settings") }
        when (section) {
            "Customize Home" -> videoTabs.drop(1).forEach { tab ->
                Action(tab, checked = tab !in options.hiddenTabs) {
                    store.update { copy(hiddenTabs = if (tab in hiddenTabs) hiddenTabs - tab else hiddenTabs + tab) }
                    if (feed.activeTab.value == tab) feed.refreshHome()
                }
            }
            "Video playlists" -> {
                store.library.lists.forEach { (name, videos) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) {
                            Action(name, "${videos.size} saved on this device") {
                                feed.query.value = ""
                                feed.loadTab(if (name == LATER || name == SAVED) name else "List · $name", force = true)
                                close()
                            }
                        }
                        if (name != SAVED && name != LATER) IconButton(onClick = { confirm = "Delete playlist · $name" }) {
                            Icon(Icons.Rounded.Delete, "Delete $name", tint = t.textSecondary)
                        }
                    }
                }
                Text("Use Save on a video or Short to create a playlist.", color = t.textSecondary)
            }
            "Manage recommendations" -> {
                options.channels.forEach { (key, title) ->
                    Action(title, "Show this channel again") { store.update { copy(channels = channels - key) } }
                }
                options.hidden.forEach { (id, title) ->
                    Action(title, "Show this video again") { store.update { copy(hidden = hidden - id) } }
                }
                Action("Reset local recommendations", "Clears device watch history, hidden items and learned preferences. Your YouTube account stays unchanged.") {
                    confirm = "Reset local recommendations"
                }
            }
            "Search history" -> {
                options.searches.forEach { q ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) { Action(q) { feed.query.value = q; feed.search(q); close() } }
                        IconButton(onClick = { store.update { copy(searches = searches - q) } }) {
                            Icon(Icons.Rounded.Close, "Remove search", tint = t.textSecondary)
                        }
                    }
                }
                Action("Clear search history") { store.update { copy(searches = emptyList()) } }
            }
            else -> {
                Action("Customize Home") { section = "Customize Home" }
                Action("Video playlists") { section = "Video playlists" }
                Action("Focus mode", "Hide recommendations, counts, comments and Shorts", options.focus) {
                    store.update { copy(focus = !focus) }
                }
                Action("Hide Shorts", checked = options.hideShorts) { store.update { copy(hideShorts = !hideShorts) } }
                Action("Hide comments", checked = options.hideComments) { store.update { copy(hideComments = !hideComments) } }
                Action("Hide engagement counts", checked = options.hideCounts) { store.update { copy(hideCounts = !hideCounts) } }
                Action("Hide related videos", checked = options.hideRelated) { store.update { copy(hideRelated = !hideRelated) } }
                Action("Advance Shorts automatically", checked = options.autoShorts) { store.update { copy(autoShorts = !autoShorts) } }
                Action("Resume unfinished videos", checked = options.resume) { store.update { copy(resume = !resume) } }
                Action(
                    "High-res codecs (VP9 / AV1 · 1440p–4K)",
                    "Unlocks 1440p, 4K, and HDR when your phone has a hardware decoder. Turn off to force H.264.",
                    checked = options.allowHighResCodecs,
                ) {
                    store.update { copy(allowHighResCodecs = !allowHighResCodecs) }
                    (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.streamResolver?.allowHighResCodecs = !options.allowHighResCodecs
                }
                listOf(true, false).forEach { wifi ->
                    Text(if (wifi) "Wi-Fi video quality" else "Mobile video quality", color = t.textPrimary)
                    ChoiceStrip(
                        listOf(0, 360, 480, 720, 1080, 1440, 2160),
                        if (wifi) options.wifi else options.mobile,
                        { if (it == 0) "Auto" else "${it}p" },
                    ) { height ->
                        store.update { if (wifi) copy(wifi = height) else copy(mobile = height) }
                    }
                }
                HorizontalDivider()
                Action("Private session", "Pauses local watch and search history, Discord and scrobbling for videos. YouTube still receives requests.", store.privateSession) {
                    store.privateSession = !store.privateSession
                    feed.refreshHome()
                }
                Action("Pause device watch history", checked = options.pauseWatch) { store.update { copy(pauseWatch = !pauseWatch) } }
                Action("Pause search history", checked = options.pauseSearch) { store.update { copy(pauseSearch = !pauseSearch) } }
                Action("Search history") { section = "Search history" }
                Action("Manage recommendations") { section = "Manage recommendations" }
                Action("YouTube Restricted Mode", "Opens YouTube guidance. This setting does not filter Mooziac.") {
                    context.openVideoLink("https://support.google.com/youtube/answer/174084")
                }
            }
        }
    }
    if (confirm.isNotBlank()) AlertDialog(onDismissRequest = { confirm = "" }, title = { Text("$confirm?") },
        dismissButton = { TextButton(onClick = { confirm = "" }) { Text("Cancel") } },
        confirmButton = { TextButton(onClick = {
            if (confirm.startsWith("Delete playlist")) {
                val name = confirm.substringAfter(" · ")
                store.edit { copy(lists = lists - name) }
                if (feed.activeTab.value == "List · $name") feed.refreshHome()
                confirm = ""
            } else scope.launch {
                withContext(Dispatchers.IO) {
                    graph.db.removeHistory(true, null)
                    graph.ytTaste.resetPreferences()
                    graph.ytTaste.removeHistory(null)
                }
                store.update { copy(hidden = emptyMap(), channels = emptyMap()) }
                feed.invalidateAccount()
                feed.refreshHome()
                confirm = ""
            }
        }) { Text("Confirm") } })
}

@Composable
internal fun <T> ChoiceStrip(values: List<T>, selected: T, label: (T) -> String, click: (T) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        values.forEach { item -> FilterChip(selected == item, { click(item) }, label = { Text(label(item)) }) }
    }
}

@Composable
internal fun Filters(graph: AppGraph, close: () -> Unit) {
    val feed = graph.ytFeed
    var value by remember { mutableStateOf(feed.filter.value) }
    val color = LocalMooziacTokens.current.textPrimary
    VideoSheet("Search filters", close) {
        Text("Show", color = color)
        ChoiceStrip(WebKind.entries.filter { it != WebKind.SHORT || !graph.videos.options.hideShorts && !graph.videos.options.focus },
            value.kind, { it.name.lowercase().replaceFirstChar(Char::uppercase) }) { value = value.copy(kind = it) }
        Text("Upload date", color = color)
        ChoiceStrip((0..5).toList(), value.date, { listOf("Any","Hour","Today","Week","Month","Year")[it] }) { value = value.copy(date = it) }
        if (value.kind == WebKind.VIDEO) {
            Text("Duration", color = color)
            ChoiceStrip(listOf(0,1,3,2), value.duration, { listOf("Any","Under 4 min","Over 20 min","4–20 min")[it] }) { value = value.copy(duration = it) }
        }
        Text("Sort by", color = color)
        ChoiceStrip(listOf(0,2,3), value.sort, { listOf("Relevance","","Upload date","Views")[it] }) { value = value.copy(sort = it) }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { value = VideoFilter() }) { Text("Reset") }
            Button(onClick = {
                feed.filter.value = value
                if (feed.query.value.isNotBlank()) feed.search(feed.query.value)
                close()
            }) { Text("Apply") }
        }
    }
}
