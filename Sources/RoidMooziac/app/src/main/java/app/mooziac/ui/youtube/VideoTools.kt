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

import androidx.media3.common.C
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import kotlinx.serialization.json.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.graphics.asImageBitmap
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap

internal data class Cue(val ms: Long, val text: String, val end: Long = ms + 6000L)
internal data class Caption(val language: String, val url: String)
internal data class Board(val pattern: String, val columns: Int, val rows: Int, val period: Long, val count: Int) {
    fun frame(ms: Long): Pair<String, Int> {
        val index = (ms / period).coerceIn(0, (count - 1).toLong()).toInt()
        return pattern.replace("\$M", (index / (columns * rows)).toString()) to index % (columns * rows)
    }
}

internal fun boardFrom(spec: String): Board? {
    val parts = spec.split('|')
    val url = parts.first()
    if (!url.startsWith("https://i.ytimg.com/")) return null
    for ((level, entry) in parts.drop(1).withIndex()) {
        val fields = entry.split('#')
        if (fields.size < 8) continue
        val count = fields[2].toIntOrNull()?.takeIf { it > 0 } ?: continue
        val columns = fields[3].toIntOrNull()?.takeIf { it in 1..50 } ?: continue
        val rows = fields[4].toIntOrNull()?.takeIf { it in 1..50 } ?: continue
        val period = fields[5].toLongOrNull()?.takeIf { it > 0 } ?: continue
        val pattern = url.replace("\$L", level.toString()).replace("\$N", fields[6]) +
            (if ('?' in url) "&" else "?") + "sigh=" + fields[7]
        return Board(pattern, columns, rows, period, count)
    }
    return null
}

internal fun chapterList(description: String) = description.lineSequence().mapNotNull { line ->
    val stamp = timecode.find(line) ?: return@mapNotNull null
    if (stamp.range.first > 8) return@mapNotNull null
    val title = line.substringAfter(stamp.value).trim(' ', '-', '–', '—', '|')
    if (title.isBlank()) null else Cue(stamp.timeMs(), title)
}.distinctBy { it.ms }.sortedBy { it.ms }.toList()

internal fun transcriptCues(raw: String): List<Cue> {
    val pattern = Regex("""\[(\d+):(\d+)\.(\d+)\](.+)""")
    return raw.lines().mapNotNull {
        val match = pattern.matchEntire(it) ?: return@mapNotNull null
        val (minutes, seconds, millis, text) = match.destructured
        Cue((minutes.toLong() * 60 + seconds.toLong()) * 1000 + millis.toLong(), text)
    }.sortedBy { it.ms }
}

internal fun List<Cue>.at(ms: Long): String {
    val pos = binarySearchBy(ms) { it.ms }
    val cue = getOrNull(if (pos < 0) -pos - 2 else pos)
    return cue?.takeIf { ms < it.end }?.text.orEmpty()
}

private fun JsonObject.field(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()
private fun JsonObject.child(key: String) = get(key) as? JsonObject ?: JsonObject(emptyMap())
private fun JsonObject.array(key: String) = (get(key) as? JsonArray).orEmpty().filterIsInstance<JsonObject>()

internal class WatchTools {
    var board by mutableStateOf<Board?>(null)
    var captions by mutableStateOf<List<Caption>>(emptyList())
    var cues by mutableStateOf<List<Cue>>(emptyList())
    var selected by mutableStateOf<Caption?>(null)
    var show by mutableStateOf(false)
    var loading by mutableStateOf(false)
    var requested by mutableStateOf(false)
    var loaded by mutableStateOf(false)
}

@Composable
internal fun LoadVideoTools(graph: AppGraph, id: String, tools: WatchTools) {
    LaunchedEffect(id, tools) {
        val data = withContext(Dispatchers.IO) { YouTube.videoTools(id).getOrNull() } ?: return@LaunchedEffect
        tools.board = boardFrom(data.child("storyboards").child("playerStoryboardSpecRenderer").field("spec"))
        tools.captions = data.child("captions").child("playerCaptionsTracklistRenderer").array("captionTracks")
            .mapNotNull {
                val url = it.field("baseUrl")
                if (!url.startsWith("https://www.youtube.com/")) return@mapNotNull null
                val name = it.child("name").field("simpleText").ifBlank {
                    it.child("name").array("runs").joinToString("") { run -> run.field("text") }
                }.ifBlank { it.field("languageCode") }
                Caption(name, url)
            }
    }
    LaunchedEffect(id, tools.requested, tools.selected) {
        if (!tools.requested) return@LaunchedEffect
        tools.loading = true
        val caption = tools.selected
        tools.cues = withContext(Dispatchers.IO) {
            if (caption == null) transcriptCues(YouTube.transcript(id).getOrNull().orEmpty())
            else runCatching {
                val url = caption.url.toHttpUrl().newBuilder().setQueryParameter("fmt", "json3").build()
                graph.httpClient.newCall(Request.Builder().url(url).build()).execute().use { response ->
                    val text = response.body?.string().orEmpty()
                    Json.parseToJsonElement(text).jsonObject.array("events").mapNotNull { event ->
                        val start = event.field("tStartMs").toLongOrNull() ?: return@mapNotNull null
                        val line = event.array("segs").joinToString("") { it.field("utf8") }.trim()
                        line.takeIf { it.isNotBlank() }?.let {
                            Cue(start, line, start + (event.field("dDurationMs").toLongOrNull() ?: 5000))
                        }
                    }.sortedBy { it.ms }
                }
            }.getOrDefault(emptyList())
        }
        tools.loading = false
        tools.loaded = true
    }
}

@Composable
internal fun CaptionOverlay(text: String, modifier: Modifier) {
    if (text.isNotBlank()) Text(text, modifier.background(Color.Black.copy(.78f), RoundedCornerShape(5.dp))
        .padding(horizontal = 8.dp, vertical = 3.dp), maxLines = 3, color = Color.White,
        textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontSize = 15.sp, lineHeight = 19.sp)
}

@Composable
internal fun SeekFrame(board: Board?, ms: Long) {
    val context = LocalContext.current
    val frame = board?.frame(ms)
    val image by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, frame?.first) {
        value = null
        if (frame == null) return@produceState
        delay(80)
        val request = ImageRequest.Builder(context).data(frame.first).size(1600, 1000).allowHardware(false).build()
        value = SingletonImageLoader.get(context).execute(request).image?.toBitmap()?.asImageBitmap()
    }
    Column(Modifier.background(Color.Black.copy(.8f), RoundedCornerShape(10.dp)).padding(5.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        val bitmap = image
        if (bitmap != null && frame != null && board != null) Canvas(Modifier.size(132.dp, 74.dp)) {
            val w = bitmap.width / board.columns
            val h = bitmap.height / board.rows
            drawImage(bitmap, srcOffset = IntOffset(frame.second % board.columns * w, frame.second / board.columns * h),
                srcSize = IntSize(w, h), dstSize = IntSize(size.width.toInt(), size.height.toInt()))
        }
        Text(videoTime(ms), color = Color.White)
    }
}

@Composable
internal fun WatchMenu(graph: AppGraph, state: PlayerUiState, info: YtWatchInfo?, tools: WatchTools,
    collapse: () -> Unit, close: () -> Unit) {
    val track = state.currentTrack ?: return
    val t = LocalMooziacTokens.current
    val context = LocalContext.current
    val player = graph.player
    val mc = player.controller
    var page by remember { mutableStateOf("") }
    var search by remember { mutableStateOf("") }
    val chapters = remember(info) { chapterList(info?.description.orEmpty()) }
    val watch = "https://www.youtube.com/watch?v=${track.id}"
    if (page == "Transcript" || page == "Chapters") {
        val cues = if (page == "Transcript") tools.cues else chapters
        val results = remember(search, cues) { cues.filter { it.text.contains(search.trim(), true) } }
        ModalBottomSheet(onDismissRequest = { page = "" }, containerColor = t.dialogSurface,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().fillMaxHeight(.8f).padding(horizontal = 18.dp)) {
                OutlinedTextField(search, { search = it }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text("Search $page") })
                if (tools.loading && page == "Transcript") CircularProgressIndicator()
                else if (results.isEmpty()) Action("No results · Open in YouTube") { context.openVideoLink(watch) }
                LazyColumn {
                    items(results) { cue -> Action(videoTime(cue.ms), cue.text) { player.seekTo(cue.ms); close() } }
                }
            }
        }
        return
    }
    VideoSheet(page.ifBlank { "Playback tools" }, { if (page.isEmpty()) close() else page = "" }) {
        if (page.isNotEmpty()) TextButton(onClick = { page = "" }) { Text("Back") }
        when (page) {
            "Languages" -> {
                Action("Captions", if (tools.loading) "Loading…" else if (tools.loaded && tools.cues.isEmpty())
                    "No captions found for this language" else tools.selected?.language ?: "Transcript", tools.show) {
                    tools.show = !tools.show
                    tools.requested = true
                }
                (listOf<Caption?>(null) + tools.captions).forEach { caption ->
                    Action(caption?.language ?: "Default transcript", checked = tools.selected == caption && tools.show) {
                        tools.show = true; tools.requested = true; tools.selected = caption
                    }
                }
                val languages = mc?.currentTracks?.groups.orEmpty().filter { it.type == C.TRACK_TYPE_AUDIO }
                    .flatMap { group -> (0 until group.length).mapNotNull { group.getTrackFormat(it).language } }.distinct()
                languages.forEach { language ->
                    Action("Audio · $language") {
                        if (mc != null) mc.trackSelectionParameters = mc.trackSelectionParameters.buildUpon()
                            .setPreferredAudioLanguage(language).build()
                    }
                }
                Action("Other audio and subtitles on YouTube", "Only tracks present in this stream can be selected here.") {
                    context.openVideoLink(watch)
                }
            }
            "Sleep timer" -> {
                listOf(5, 10, 15, 30, 45, 60).forEach { minutes ->
                    Action("$minutes minutes") { player.setSleepTimerMinutes(minutes); close() }
                }
                Action("When this video ends") { player.setSleepAtEndOfTrack(true); close() }
                Action("Cancel timer") { player.cancelSleepTimer(); close() }
            }
            "Stats for nerds" -> {
                val size = mc?.videoSize
                Text("Video ID  ${track.id}\nResolution  ${size?.width ?: 0} × ${size?.height ?: 0}\nTarget  ${state.videoQualityHeight}p\nBuffered  ${(mc?.totalBufferedDuration ?: 0)/1000}s\nSpeed  ${state.speed}×\nDislikes are estimates from Return YouTube Dislike.",
                    color = t.textPrimary)
                Action("Report playback problem", "Review and share a diagnostic summary") {
                    context.shareVideoText("Mooziac playback issue\n$watch\nAndroid ${android.os.Build.VERSION.SDK_INT} · ${state.videoQualityHeight}p\nAt ${videoTime(state.positionMs)}")
                }
            }
            "Queue" -> {
                state.queue.forEachIndexed { index, song ->
                    Action(song.title, if (state.queueIndex == index) "Playing" else song.artist) {
                        player.playAt(state.queue, index, videoMode = true); close()
                    }
                }
            }
            else -> {
                Action("Languages", "Captions and audio") { page = "Languages" }
                Action("Transcript") { tools.requested = true; page = "Transcript" }
                Action("Chapters", "${chapters.size} timestamps in description") { page = "Chapters" }
                Action("Queue", "${state.queue.size} items") { page = "Queue" }
                Action("Autoplay", "Continue after the queue ends", state.autoplayEnabled) { player.toggleAutoplay() }
                Action("Loop video", checked = state.repeatMode == MooziacRepeatMode.ONE) { player.toggleVideoLoop() }
                Action("Sleep timer", state.sleepTimerRemainingSec?.let { videoTime(it * 1000L) }.orEmpty()) { page = "Sleep timer" }
                Action("Play in Music", "Continue with audio at the same position") {
                    val ms = state.positionMs
                    player.playAsMusic(track, ms)
                    close(); collapse()
                }
                Action("Video Lounge", "Share this video with a connected room") {
                    val room = graph.jamClient.snapshot.value
                    if (!room.joined) context.notice("Create or join a Lounge in Music first")
                    else if (!room.canControl) context.notice("Only the host can change this room’s video")
                    else {
                        player.watchInLounge(track, state.positionMs)
                        close(); collapse()
                        graph.openVideoRoom.value = true
                    }
                }
                Action("Live chat on YouTube") { context.openVideoLink(watch) }
                Action("Stats for nerds") { page = "Stats for nerds" }
            }
        }
    }
}
