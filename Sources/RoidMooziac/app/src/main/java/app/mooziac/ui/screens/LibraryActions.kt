package app.mooziac.ui.screens

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.MooziacPlaylist
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.library.DeleteResult
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal val Destructive = Color(0xFFFF453A)

@Composable
internal fun MoreActions(name: String, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(Icons.Rounded.MoreVert, "Options for $name", tint = LocalMooziacTokens.current.textSecondary)
    }
}

@Composable
internal fun ConfirmRemoval(title: String, message: String, action: String, cancel: () -> Unit, confirm: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    AlertDialog(
        onDismissRequest = cancel, containerColor = tokens.dialogSurface,
        title = { Text(title, color = tokens.textPrimary) },
        text = { Text(message, color = tokens.textSecondary) },
        confirmButton = { TextButton(onClick = confirm) { Text(action, color = Destructive) } },
        dismissButton = { TextButton(onClick = cancel) { Text("Cancel", color = tokens.textSecondary) } },
    )
}

@Composable
internal fun DownloadDeletionHost(graph: AppGraph) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val pending by graph.localLibrary.pendingDelete.collectAsState()
    var busy by rememberSaveable { mutableStateOf(false) }
    var retry by rememberSaveable { mutableStateOf(false) }
    val song = pending
    LaunchedEffect(song) {
        if (song == null) {
            busy = false
            retry = false
        }
    }
    fun finish(message: String? = null) {
        graph.localLibrary.pendingDelete.value = null
        busy = false
        if (message != null) Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
    }
    fun perform(approved: Boolean, ask: (IntentSenderRequest) -> Unit) {
        if (song == null) return
        busy = true
        // A confirmed provider deletion must finish pruning local references even on rotation.
        scope.launch {
            try {
                withContext(kotlinx.coroutines.NonCancellable) {
                    val result = if (approved && !retry) DeleteResult.Deleted else graph.localLibrary.delete(song)
                    when (result) {
                        is DeleteResult.Approval -> {
                            check(!approved)
                            retry = result.retry
                            ask(IntentSenderRequest.Builder(result.sender).build())
                        }
                        DeleteResult.Deleted -> {
                            graph.player.localFileDeleted(song.track)
                            graph.ytDlp.fileDeleted(Uri.parse(song.track.localUri!!))
                            withContext(Dispatchers.IO) { graph.db.forgetLocalFile(song.track) }
                            finish("Download deleted")
                        }
                    }
                }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                finish("Couldn’t delete this song. Refresh and check audio access.")
            }
        }
    }
    val approval = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) {
        if (it.resultCode == Activity.RESULT_OK) perform(true) {} else finish()
    }
    val storage = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) perform(false) { approval.launch(it) } else finish("Storage access is needed to delete this song")
    }
    if (song != null && !busy) {
        ConfirmRemoval("Delete download?", "Permanently delete “${song.filename}” from Music/Mooziac and remove its local library entries?",
            "Delete", { finish() }) {
            if (!app.mooziac.core.permissions.AppPermissions.canSaveFiles(context)) {
                busy = true
                storage.launch(android.Manifest.permission.WRITE_EXTERNAL_STORAGE)
            } else perform(false) { approval.launch(it) }
        }
    }
}

internal fun shareAudio(context: Context, track: MooziacTrack) {
    val uri = track.localUri?.let(Uri::parse) ?: return
    runCatching {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "audio/*"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri(track.title, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(send, "Share audio"))
    }.onFailure { Toast.makeText(context, "Unable to share this file", Toast.LENGTH_SHORT).show() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlaylistActions(
    graph: AppGraph, playlist: MooziacPlaylist, dismiss: () -> Unit,
    export: (MooziacPlaylist) -> Unit,
    refresh: (MooziacPlaylist) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    var dialog by remember(playlist.id) { mutableStateOf("") }
    fun useTracks(action: (List<MooziacTrack>) -> Unit) {
        scope.launch {
            val tracks = withContext(Dispatchers.IO) { graph.db.fetchPlaylistTracks(playlist.id) }
            action(tracks)
            dismiss()
        }
    }
    if (dialog == "delete") {
        ConfirmRemoval("Delete playlist?", "Remove “${playlist.name}” and its song list? Your music files and likes will stay.",
            "Delete", dismiss) {
            scope.launch {
                withContext(Dispatchers.IO) { graph.db.deletePlaylist(playlist.id) }
                dismiss()
            }
        }
    } else if (dialog == "rename") {
        var name by remember { mutableStateOf(playlist.name) }
        AlertDialog(onDismissRequest = dismiss, containerColor = tokens.dialogSurface,
            title = { Text("Rename playlist", color = tokens.textPrimary) },
            text = { OutlinedTextField(name, { name = it }, singleLine = true,
                colors = OutlinedTextFieldDefaults.colors(focusedTextColor = tokens.textPrimary, unfocusedTextColor = tokens.textPrimary)) },
            confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = {
                scope.launch {
                    withContext(Dispatchers.IO) {
                        graph.db.renamePlaylist(playlist.id, name)
                        graph.accountSync.onPlaylistRenamed(playlist.id, name)
                    }
                    dismiss()
                }
            }) { Text("Save", color = tokens.accent) } },
            dismissButton = { TextButton(onClick = dismiss) { Text("Cancel", color = tokens.textSecondary) } })
    } else {
        ModalBottomSheet(onDismissRequest = dismiss, containerColor = tokens.dialogSurface) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 22.dp, vertical = 12.dp)) {
                Text(playlist.name, fontSize = 20.sp, color = tokens.textPrimary, fontWeight = FontWeight.Bold)
                Text("${playlist.trackCount} songs", color = tokens.textSecondary, modifier = Modifier.padding(bottom = 10.dp))
                HorizontalDivider(color = tokens.divider)
                if (playlist.trackCount > 0) {
                    PlaylistAction("Play All") { useTracks { graph.player.playList(it) } }
                    PlaylistAction("Shuffle") { useTracks { graph.player.playList(it, true) } }
                    PlaylistAction("Add to Queue") { useTracks(graph.player::appendTracks) }
                }
                if (playlist.sourceUrl.startsWith("http")) {
                    PlaylistAction("Update from Spotify (replaces songs)") { refresh(playlist); dismiss() }
                }
                PlaylistAction("Rename Playlist") { dialog = "rename" }
                PlaylistAction("Export Playlist") { export(playlist); dismiss() }
                PlaylistAction("Delete Playlist", true) { dialog = "delete" }
            }
        }
    }
}

@Composable
private fun PlaylistAction(label: String, destructive: Boolean = false, onClick: () -> Unit) {
    Text(label, color = if (destructive) Destructive else LocalMooziacTokens.current.textPrimary,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 15.dp))
}
