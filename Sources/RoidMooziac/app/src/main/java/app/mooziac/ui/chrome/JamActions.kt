package app.mooziac.ui.chrome

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.mooziac.AppGraph
import app.mooziac.core.data.jamDisplayName
import app.mooziac.ui.theme.LocalMooziacTokens
import java.io.IOException
import kotlinx.coroutines.launch

private enum class JamAction { CREATE, JOIN, EDIT_NAME }

internal class JamActions(
    val displayName: String,
    val create: () -> Unit,
    val join: (String) -> Unit,
    val editName: () -> Unit,
)

@Composable
internal fun rememberJamActions(graph: AppGraph, onRoomRequested: () -> Unit = {}): JamActions {
    // null means DataStore is still loading. Wait for it before prompting anyone.
    val savedName: String? by graph.prefs.displayNameFlow.collectAsState(initial = null)
    var pending by rememberSaveable { mutableStateOf<JamAction?>(null) }
    var roomCode by rememberSaveable { mutableStateOf("") }
    val action = pending
    val name = savedName

    if (action != null && name != null) {
        if (action == JamAction.EDIT_NAME || name.isEmpty()) {
            JamNameDialog(
                graph = graph,
                initialName = name,
                action = action,
                onDismiss = { pending = null },
            )
        } else {
            // A first-time user's pending request resumes after the saved name is emitted.
            LaunchedEffect(action, roomCode) {
                pending = null
                graph.player.switchMode(false)
                if (action == JamAction.CREATE) {
                    val player = graph.player.state.value
                    graph.jamClient.createRoom(
                        userName = name,
                        initialTrack = player.currentTrack?.takeUnless { it.isLocal },
                        positionSec = player.positionMs / 1000.0,
                        isPlaying = player.isPlaying,
                    )
                } else {
                    graph.jamClient.joinRoom(roomCode, name)
                }
                onRoomRequested()
            }
        }
    }

    return remember(name) {
        JamActions(
            displayName = name.orEmpty(),
            create = { pending = JamAction.CREATE },
            join = { code ->
                roomCode = code
                pending = JamAction.JOIN
            },
            editName = { pending = JamAction.EDIT_NAME },
        )
    }
}

@Composable
private fun JamNameDialog(
    graph: AppGraph,
    initialName: String,
    action: JamAction,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()
    var input by rememberSaveable { mutableStateOf(initialName) }
    var saving by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val name = jamDisplayName(input)
    val invalid = input.isNotBlank() && name.isEmpty()
    AlertDialog(
        onDismissRequest = { if (!saving) onDismiss() },
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        textContentColor = tokens.textSecondary,
        title = { Text("Your Lounge name") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Other listeners will see this name. We’ll remember it for future Lounges.")
                OutlinedTextField(
                    value = input,
                    onValueChange = {
                        input = it.take(24)
                        failed = false
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !saving,
                    singleLine = true,
                    label = { Text("Display name") },
                    isError = invalid || failed,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedTextColor = tokens.textPrimary,
                        unfocusedTextColor = tokens.textPrimary,
                        focusedLabelColor = tokens.accent,
                        unfocusedLabelColor = tokens.textSecondary,
                        cursorColor = tokens.accent,
                        focusedBorderColor = tokens.accent,
                        unfocusedBorderColor = tokens.fieldBorder,
                    ),
                )
                if (invalid) Text("Choose a name other than Android.")
                if (failed) Text("Couldn’t save your name. Try again.")
            }
        },
        confirmButton = {
            TextButton(
                enabled = !saving && name.isNotEmpty(),
                onClick = {
                    saving = true
                    scope.launch {
                        try {
                            graph.prefs.setDisplayName(name)
                            if (action == JamAction.EDIT_NAME) onDismiss()
                        } catch (_: IOException) {
                            failed = true
                            saving = false
                        }
                    }
                },
            ) {
                val label = when (action) {
                    JamAction.CREATE -> "Start a Lounge"
                    JamAction.JOIN -> "Join a Lounge"
                    JamAction.EDIT_NAME -> "Save"
                }
                Text(label, color = if (!saving && name.isNotEmpty()) tokens.accent else tokens.textSecondary)
            }
        },
        dismissButton = {
            TextButton(enabled = !saving, onClick = onDismiss) { Text("Cancel", color = tokens.textSecondary) }
        },
    )
}
