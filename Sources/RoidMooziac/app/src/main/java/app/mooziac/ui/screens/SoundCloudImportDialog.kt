package app.mooziac.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.soundcloud.SoundCloudImportEngine
import app.mooziac.core.soundcloud.SoundCloudImportState
import app.mooziac.core.soundcloud.SoundCloudPlaylistSource
import app.mooziac.ui.theme.LocalMooziacTokens

@Composable
internal fun SoundCloudImportDialog(engine: SoundCloudImportEngine, close: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    val state by engine.state.collectAsState()
    var link by rememberSaveable { mutableStateOf("") }
    val valid = SoundCloudPlaylistSource.isSoundCloudLink(link)
    val running = state is SoundCloudImportState.Running
    val finished = state is SoundCloudImportState.Done

    fun leave() {
        engine.dismiss()
        close()
    }

    AlertDialog(
        onDismissRequest = ::leave,
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        textContentColor = tokens.textSecondary,
        title = { Text("Import from SoundCloud") },
        text = {
            Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState())) {
                when (val s = state) {
                    is SoundCloudImportState.Running -> {
                        Text(if (s.total == 0) "Reading SoundCloud playlist…" else s.name, color = tokens.textPrimary)
                        Spacer(Modifier.height(12.dp))
                        if (s.total == 0) LinearProgressIndicator(Modifier.fillMaxWidth(), color = tokens.accent)
                        else {
                            LinearProgressIndicator(
                                progress = { s.done.toFloat() / s.total },
                                modifier = Modifier.fillMaxWidth(),
                                color = tokens.accent,
                            )
                            Text("Matching ${s.done} of ${s.total}", fontSize = 12.sp)
                        }
                    }
                    is SoundCloudImportState.Done -> {
                        Text("Saved “${s.name}” with ${s.added} of ${s.total} songs.", color = tokens.textPrimary)
                        if (s.truncated) {
                            Spacer(Modifier.height(4.dp))
                            Text("SoundCloud only exposed the first ${s.total} public tracks on this page.", fontSize = 12.sp)
                        }
                        if (s.missed.isNotEmpty()) {
                            Spacer(Modifier.height(10.dp))
                            Text("Not found (${s.missed.size}):", color = tokens.textPrimary)
                            s.missed.forEach { Text(it, fontSize = 12.sp) }
                        }
                    }
                    else -> {
                        OutlinedTextField(
                            value = link,
                            onValueChange = { link = it },
                            label = { Text("SoundCloud playlist or track link") },
                            placeholder = { Text("https://soundcloud.com/user/sets/...") },
                            singleLine = true,
                            colors = OutlinedTextFieldDefaults.colors(
                                focusedTextColor = tokens.textPrimary,
                                unfocusedTextColor = tokens.textPrimary,
                            ),
                        )
                        if (s is SoundCloudImportState.Failed) {
                            Spacer(Modifier.height(6.dp))
                            Text(s.message, color = Destructive, fontSize = 13.sp)
                        }
                    }
                }
            }
        },
        confirmButton = {
            when {
                running -> TextButton(onClick = close) { Text("Hide", color = tokens.accent) }
                finished -> TextButton(onClick = ::leave) { Text("Done", color = tokens.accent) }
                else -> TextButton(enabled = valid, onClick = { engine.start(link.trim()) }) {
                    Text("Import", color = tokens.accent)
                }
            }
        },
        dismissButton = {
            if (!finished) {
                TextButton(onClick = { if (running) { engine.cancel(); close() } else leave() }) {
                    Text("Cancel", color = tokens.textSecondary)
                }
            }
        },
    )
}
