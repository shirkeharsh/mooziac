package app.mooziac.ui.chrome

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.mooziac.AppGraph
import app.mooziac.BuildConfig
import app.mooziac.core.update.UpdateState
import app.mooziac.ui.theme.LocalMooziacTokens
import java.io.File

@Composable
fun AppUpdateDialog(graph: AppGraph) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val updateState by graph.updater.state.collectAsState()
    var pendingInstallFile by remember { mutableStateOf<File?>(null) }

    LifecycleResumeEffect(graph.updater) {
        graph.updater.promptHostResumed = true
        onPauseOrDispose { graph.updater.promptHostResumed = false }
    }

    val installPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult(),
    ) {
        val file = pendingInstallFile
        pendingInstallFile = null
        if (file != null) {
            if (graph.updater.canInstallPackages(context)) {
                graph.updater.installApk(context, file)
            } else {
                Toast.makeText(context, "Allow installing unknown apps to update Mooziac", Toast.LENGTH_LONG).show()
            }
        }
    }

    fun triggerInstall(apkFile: File) {
        if (graph.updater.canInstallPackages(context)) {
            graph.updater.installApk(context, apkFile)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            pendingInstallFile = apkFile
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            )
            installPermissionLauncher.launch(intent)
        }
    }

    when (val state = updateState) {
        is UpdateState.Available -> if (state.showDialog) {
            val formattedNotes = remember(state.release.notes) { formatCompactReleaseNotes(state.release.notes) }
            AlertDialog(
                onDismissRequest = { graph.updater.dismissDialog() },
                containerColor = tokens.dialogSurface,
                titleContentColor = tokens.textPrimary,
                textContentColor = tokens.textSecondary,
                title = { Text("New Update Available (${state.release.versionName})") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            "You are currently running Mooziac ${BuildConfig.VERSION_NAME}.\n\nHighlights:",
                            color = tokens.textPrimary,
                            fontSize = 13.5.sp,
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 260.dp)
                                .verticalScroll(rememberScrollState()),
                        ) {
                            Text(formattedNotes, fontSize = 13.sp, lineHeight = 19.sp)
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { graph.updater.startDownload(state.release, showDialog = true) }) {
                        Text("Download & Install", color = tokens.accent)
                    }
                },
                dismissButton = {
                    TextButton(onClick = { graph.updater.dismissDialog() }) {
                        Text("Later", color = tokens.textSecondary)
                    }
                },
            )
        }

        is UpdateState.Downloading -> if (state.showDialog) {
            UpdateDownloadDialog(state, graph.updater::dismissDialog)
        }

        is UpdateState.ReadyToInstall -> if (state.showDialog) {
            val formattedNotes = remember(state.release.notes) { formatCompactReleaseNotes(state.release.notes) }
            AlertDialog(
                onDismissRequest = { graph.updater.dismissDialog() },
                containerColor = tokens.dialogSurface,
                titleContentColor = tokens.textPrimary,
                textContentColor = tokens.textSecondary,
                title = { Text("Update Ready (${state.release.versionName})") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            "Mooziac ${state.release.versionName} has finished downloading.\n\nHighlights:",
                            color = tokens.textPrimary,
                            fontSize = 13.5.sp,
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 260.dp)
                                .verticalScroll(rememberScrollState()),
                        ) {
                            Text(formattedNotes, fontSize = 13.sp, lineHeight = 19.sp)
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = {
                        triggerInstall(state.apkFile)
                    }) {
                        Text("Install", color = tokens.accent)
                    }
                },
                dismissButton = {
                    TextButton(onClick = { graph.updater.dismissDialog() }) {
                        Text("Later", color = tokens.textSecondary)
                    }
                },
            )
        }

        is UpdateState.Error -> if (state.showDialog) {
            AlertDialog(
                onDismissRequest = { graph.updater.dismissDialog() },
                containerColor = tokens.dialogSurface,
                titleContentColor = tokens.textPrimary,
                textContentColor = tokens.textSecondary,
                title = { Text("Update Failed") },
                text = { Text(state.message, fontSize = 13.sp) },
                confirmButton = {
                    TextButton(onClick = { graph.updater.dismissDialog() }) {
                        Text("OK", color = tokens.accent)
                    }
                },
            )
        }

        else -> Unit
    }
}

private fun formatCompactReleaseNotes(raw: String): String {
    if (raw.isBlank()) return "• Performance improvements and bug fixes."
    val filteredLines = mutableListOf<String>()
    var skippingCreditsSection = false

    for (rawLine in raw.lines()) {
        val line = rawLine.trim()
        if (line.startsWith("#")) {
            val lower = line.lowercase()
            skippingCreditsSection = "special thanks" in lower ||
                "contributors" in lower ||
                "full changelog" in lower
            continue
        }
        if (skippingCreditsSection) continue
        if (line.isEmpty() ||
            line.startsWith("---") ||
            line.startsWith("|") ||
            "Minimum System Requirements" in line ||
            "buymeacoffee.com" in line.lowercase() ||
            line.lowercase().startsWith("versioncode:")
        ) {
            continue
        }
        filteredLines += line
    }

    if (filteredLines.isEmpty()) return "• Performance improvements and bug fixes."
    return filteredLines.joinToString("\n") { line ->
        when {
            line.startsWith("- ") -> "• ${line.drop(2)}"
            line.startsWith("* ") -> "• ${line.drop(2)}"
            line.startsWith("•") -> line
            else -> "• $line"
        }
    }
}
