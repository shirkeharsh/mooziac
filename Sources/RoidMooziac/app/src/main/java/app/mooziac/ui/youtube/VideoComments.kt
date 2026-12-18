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

import app.mooziac.innertube.models.comment.CommentRenderer
import app.mooziac.innertube.models.comment.CommentThreadRenderer

internal fun videoTime(ms: Long): String {
    val sec = ms.coerceAtLeast(0L) / 1000
    return if (sec >= 3600) "%d:%02d:%02d".format(sec/3600, sec/60%60, sec%60)
    else "%d:%02d".format(sec/60, sec%60)
}

internal val timecode = Regex("""(?<![\d:])(?:(\d{1,3}):)?(\d{1,3}):([0-5]\d)(?![\d:])""")
internal fun MatchResult.timeMs() = ((groupValues[1].toLongOrNull() ?: 0L) * 3600 +
    groupValues[2].toLong() * 60 + groupValues[3].toLong()) * 1000L

@Composable
internal fun YouTubeCommentsSheet(id: String, seek: (Long) -> Unit, onDismiss: () -> Unit) {
    val t = LocalMooziacTokens.current
    val context = LocalContext.current
    var newest by remember(id) { mutableStateOf(false) }
    val url = "https://www.youtube.com/watch?v=$id"
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = t.dialogSurface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        key(id, newest) {
            var rows by remember { mutableStateOf<List<CommentThreadRenderer>>(emptyList()) }
            var next by remember { mutableStateOf<String?>(null) }
            var loading by remember { mutableStateOf(true) }
            var failed by remember { mutableStateOf(false) }
            val used = remember { mutableSetOf<String>() }
            val list = rememberLazyListState()
            val more by remember { derivedStateOf {
                rows.isNotEmpty() && (list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1) >= rows.size - 2
            } }
            LaunchedEffect(loading, more, next) {
                if (!loading && (!more || next == null || failed)) return@LaunchedEffect
                val token = next
                val page = withContext(Dispatchers.IO) {
                    if (token == null) YouTube.comments(id, newest) else YouTube.commentContinuation(token)
                }.getOrNull()
                failed = page == null
                if (page != null) {
                    rows = (rows + page.first).filter { it.comment?.commentRenderer != null }
                        .distinctBy { it.comment?.commentRenderer?.commentId ?: it.hashCode() }
                    next = page.second?.takeIf { used.add(it) }
                }
                loading = false
            }
            Column(Modifier.fillMaxWidth().fillMaxHeight(.82f).padding(horizontal = 16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Comments", Modifier.weight(1f), fontSize = 20.sp, color = t.textPrimary, fontWeight = FontWeight.Bold)
                    TextButton(onClick = { context.openVideoLink(url) }) { Text("Write on YouTube ↗") }
                }
                ChoiceStrip(listOf(false,true), newest, { if (it) "Newest" else "Top" }) { newest = it }
                LazyColumn(state = list, contentPadding = PaddingValues(bottom = 22.dp)) {
                    items(rows, key = { it.comment?.commentRenderer?.commentId ?: it.hashCode() }) { thread ->
                        val token = thread.replies?.commentRepliesRenderer?.contents?.firstNotNullOfOrNull {
                            it.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token
                        }
                        thread.comment?.commentRenderer?.let { c ->
                            CommentRow(c, url, token) { seek(it); onDismiss() }
                        }
                        HorizontalDivider(color = t.divider)
                    }
                    if (failed) item {
                        Action("Couldn’t load comments", "Tap to retry") { failed = false; loading = true }
                    } else if (loading || next != null) item {
                        if (rows.isEmpty() && !loading) Action("More comments") { loading = true }
                        else CircularProgressIndicator(Modifier.padding(16.dp).size(24.dp), color = t.accent)
                    } else if (rows.isEmpty()) item { Text("No comments available", color = t.textSecondary) }
                }
            }
        }
    }
}

@Composable
private fun CommentRow(comment: CommentRenderer, url: String, replyToken: String?, seek: (Long) -> Unit) {
    val context = LocalContext.current
    val t = LocalMooziacTokens.current
    val body = comment.contentText?.runs.orEmpty().joinToString("") { it.text }
    val author = comment.authorText?.runs.orEmpty().joinToString("") { it.text }
    val whenPosted = comment.publishedTimeText?.runs?.firstOrNull()?.text.orEmpty()
    val likes = comment.voteCount?.runs?.firstOrNull()?.text.orEmpty()
    val link = comment.commentId?.takeUnless { it.startsWith("framework-") }?.let { "$url&lc=${Uri.encode(it)}" } ?: url
    var actions by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        AsyncImage(comment.authorThumbnail?.thumbnails?.lastOrNull()?.url, author,
            Modifier.size(34.dp).clip(CircleShape).background(t.fieldFill), contentScale = ContentScale.Crop)
        Column(Modifier.weight(1f)) {
            Text(listOf(author, whenPosted).filter { it.isNotBlank() }.joinToString(" · "), color = t.textSecondary, fontSize = 12.sp)
            if (comment.pinnedCommentBadge != null) Text("Pinned", color = t.accent, fontSize = 12.sp)
            if (comment.hearted || comment.creatorHeart != null) Text("♥ by creator", color = t.accent, fontSize = 12.sp)
            Text(body, color = t.textPrimary, fontSize = 14.sp, lineHeight = 20.sp)
            val times = remember(body) { timecode.findAll(body).distinctBy { it.value }.take(12).toList() }
            if (times.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState())) {
                times.forEach { match -> TextButton(onClick = { seek(match.timeMs()) }) { Text(match.value) } }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { actions = true }) { Text("Like $likes · Reply ↗") }
                IconButton(onClick = { actions = true }) { Icon(Icons.Rounded.MoreVert, "Comment actions", tint = t.textSecondary) }
            }
            if (replyToken != null) Replies(replyToken, url, seek)
            else if ((comment.replyCount ?: 0) > 0) TextButton(onClick = { context.openVideoLink(link) }) {
                Text("View ${comment.replyCount} replies on YouTube ↗")
            }
        }
    }
    if (actions) VideoSheet("Comment actions", { actions = false }) {
        Action("Like, dislike or reply on YouTube") { context.openVideoLink(link); actions = false }
        Action("Report comment on YouTube", "Choose More → Report on the comment") { context.openVideoLink(link); actions = false }
        Action("Translate with another app", "Share this comment with a text translation app") {
            val intent = Intent(Intent.ACTION_PROCESS_TEXT).setType("text/plain")
                .putExtra(Intent.EXTRA_PROCESS_TEXT, body).putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
            runCatching { context.startActivity(Intent.createChooser(intent, "Translate text")) }
                .onFailure { context.shareVideoText(body) }
            actions = false
        }
    }
}

@Composable
private fun Replies(initial: String, url: String, seek: (Long) -> Unit) {
    val scope = rememberCoroutineScope()
    var rows by remember(initial) { mutableStateOf<List<CommentRenderer>>(emptyList()) }
    var token by remember(initial) { mutableStateOf<String?>(initial) }
    var loading by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    val context = LocalContext.current
    if (rows.isNotEmpty()) TextButton(onClick = { expanded = !expanded }) {
        Text(if (expanded) "Hide replies" else "Show replies")
    }
    if (expanded) rows.forEach { reply -> CommentRow(reply, url, null, seek) }
    if (token != null && (expanded || rows.isEmpty())) TextButton(enabled = !loading, onClick = {
        val next = token ?: return@TextButton
        loading = true
        scope.launch {
            val result = withContext(Dispatchers.IO) { YouTube.commentReplies(next).getOrNull() }
            if (result == null) context.notice("Replies unavailable")
            else {
                rows = (rows + result.first).distinctBy { it.commentId ?: it.hashCode() }
                token = result.second?.takeUnless { it == next }
                expanded = true
            }
            loading = false
        }
    }) { Text(if (loading) "Loading…" else if (rows.isEmpty()) "View replies" else "More replies") }
}
