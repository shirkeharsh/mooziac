package app.mooziac.ui.chrome

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CardGiftcard
import androidx.compose.material.icons.rounded.Star
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
            AlertDialog(
                onDismissRequest = { graph.updater.dismissDialog() },
                containerColor = tokens.dialogSurface,
                titleContentColor = tokens.textPrimary,
                textContentColor = tokens.textSecondary,
                title = { UpdateDialogHeader(versionLabel = state.release.versionName) },
                text = {
                    UpdateNotesBody(
                        subtitle = "You are currently running Mooziac ${BuildConfig.VERSION_NAME}.",
                        rawNotes = state.release.notes,
                    )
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
            AlertDialog(
                onDismissRequest = { graph.updater.dismissDialog() },
                containerColor = tokens.dialogSurface,
                titleContentColor = tokens.textPrimary,
                textContentColor = tokens.textSecondary,
                title = { Text("Update Ready (${state.release.versionName})") },
                text = {
                    UpdateNotesBody(
                        subtitle = "Mooziac ${state.release.versionName} has finished downloading.",
                        rawNotes = state.release.notes,
                    )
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

@Composable
fun PreviewUpdateDialog(onDismiss: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        textContentColor = tokens.textSecondary,
        title = { UpdateDialogHeader(versionLabel = "v1.0.4") },
        text = {
            UpdateNotesBody(
                subtitle = "You are currently running Mooziac ${BuildConfig.VERSION_NAME}.",
                rawNotes = """
                    ### Android (v1.0.4)
                    - **Mooziac Connect**: LAN remote control with Mac and Windows.
                    - **Lossless Addons**: External lossless audio addon support with API key auth.
                    - **SoundCloud Import**: Import public SoundCloud playlists.
                    - **Bug Fixes**: Smoother playback, sharper artwork, and YouTube fixes.
                """.trimIndent(),
            )
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Download & Install", color = tokens.accent)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Later", color = tokens.textSecondary)
            }
        },
    )
}

@Composable
private fun UpdateDialogHeader(versionLabel: String) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val infinite = rememberInfiniteTransition(label = "updateHeaderAnim")
    val starScale by infinite.animateFloat(
        initialValue = 1f,
        targetValue = 1.18f,
        animationSpec = infiniteRepeatable(
            animation = tween(1000, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "starPulse",
    )
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = "New Update ($versionLabel)",
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.weight(1f),
        )
        IconButton(
            onClick = {
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://github.com/shirkeharsh/mooziac")))
                }
            },
            modifier = Modifier.size(32.dp),
        ) {
            Icon(
                Icons.Rounded.Star,
                contentDescription = "Star on GitHub",
                tint = tokens.accent,
                modifier = Modifier.size(18.dp).graphicsLayer {
                    scaleX = starScale
                    scaleY = starScale
                },
            )
        }
    }
}

@Composable
fun ChristmasGiftDialog() {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val prefs = remember { context.applicationContext.getSharedPreferences("mooziac_prefs", android.content.Context.MODE_PRIVATE) }
    val key = "shown_christmas_gift_1_0_4"
    var visible by remember { mutableStateOf(!prefs.getBoolean(key, false)) }
    if (!visible) return

    val infinite = rememberInfiniteTransition(label = "xmasGiftAnim")
    val giftTilt by infinite.animateFloat(
        initialValue = -10f,
        targetValue = 10f,
        animationSpec = infiniteRepeatable(
            animation = tween(900, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "giftWobble",
    )

    fun dismiss() {
        prefs.edit().putBoolean(key, true).apply()
        visible = false
    }

    AlertDialog(
        onDismissRequest = ::dismiss,
        containerColor = tokens.dialogSurface,
        titleContentColor = tokens.textPrimary,
        textContentColor = tokens.textSecondary,
        title = {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(
                    Icons.Rounded.CardGiftcard,
                    contentDescription = "Gift",
                    tint = tokens.accent,
                    modifier = Modifier.size(26.dp).graphicsLayer { rotationZ = giftTilt },
                )
                Text("Merry Christmas!", fontSize = 19.sp, fontWeight = FontWeight.Bold)
            }
        },
        text = {
            Text(
                text = "Thanks for updating to Mooziac ${BuildConfig.VERSION_NAME}! Wishing you a cozy holiday full of great music. If you enjoy Mooziac, feel free to send a holiday gift.",
                fontSize = 13.5.sp,
                lineHeight = 20.sp,
            )
        },
        confirmButton = {
            TextButton(onClick = {
                dismiss()
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://buymeacoffee.com/shirkeharsh")))
                }
            }) {
                Text("Send a Gift", color = tokens.accent, fontWeight = FontWeight.Bold)
            }
        },
        dismissButton = {
            TextButton(onClick = ::dismiss) {
                Text("Maybe Later", color = tokens.textSecondary)
            }
        },
    )
}

private sealed interface ChangelogLine {
    data class Header(val title: String) : ChangelogLine
    data class Bullet(val text: String) : ChangelogLine
}

@Composable
private fun UpdateNotesBody(subtitle: String, rawNotes: String) {
    val tokens = LocalMooziacTokens.current
    val items = remember(rawNotes) { parseChangelogLines(rawNotes) }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(subtitle, color = tokens.textPrimary, fontSize = 13.5.sp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 320.dp)
                .clip(RoundedCornerShape(14.dp))
                .background(tokens.glassFill)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            items.forEach { entry ->
                when (entry) {
                    is ChangelogLine.Header -> Text(
                        text = entry.title,
                        color = tokens.accent,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(top = 4.dp, bottom = 2.dp),
                    )
                    is ChangelogLine.Bullet -> Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("•", color = tokens.accent, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        Text(
                            text = formatBoldSegments(entry.text, tokens.textPrimary),
                            color = tokens.textSecondary,
                            fontSize = 12.5.sp,
                            lineHeight = 18.sp,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
}

private fun formatBoldSegments(text: String, boldColor: androidx.compose.ui.graphics.Color) = buildAnnotatedString {
    var rest = text
    while (true) {
        val start = rest.indexOf("**")
        if (start < 0) {
            append(rest)
            break
        }
        val end = rest.indexOf("**", start + 2)
        if (end < 0) {
            append(rest)
            break
        }
        append(rest.substring(0, start))
        withStyle(SpanStyle(color = boldColor, fontWeight = FontWeight.SemiBold)) {
            append(rest.substring(start + 2, end))
        }
        rest = rest.substring(end + 2)
    }
}

private fun parseChangelogLines(raw: String): List<ChangelogLine> {
    if (raw.isBlank()) return listOf(ChangelogLine.Bullet("Performance improvements and bug fixes."))
    val out = mutableListOf<ChangelogLine>()
    var skippingCreditsSection = false

    for (rawLine in raw.lines()) {
        val line = rawLine.trim()
        if (line.startsWith("#")) {
            val heading = line.trimStart('#').trim()
            val lower = heading.lowercase()
            skippingCreditsSection = "special thanks" in lower ||
                "contributors" in lower ||
                "full changelog" in lower
            if (!skippingCreditsSection && heading.isNotEmpty()) {
                out += ChangelogLine.Header(heading)
            }
            continue
        }
        if (skippingCreditsSection) continue
        if (line.isEmpty() ||
            line.startsWith("---") ||
            line.startsWith("|") ||
            "Minimum System Requirements" in line ||
            "buymeacoffee.com" in line.lowercase() ||
            "full changelog" in line.lowercase() ||
            line.lowercase().startsWith("versioncode:")
        ) {
            continue
        }
        val clean = when {
            line.startsWith("- ") -> line.drop(2)
            line.startsWith("* ") -> line.drop(2)
            line.startsWith("•") -> line.drop(1).trimStart()
            else -> line
        }
        if (clean.isNotEmpty()) out += ChangelogLine.Bullet(clean)
    }
    return out.ifEmpty { listOf(ChangelogLine.Bullet("Performance improvements and bug fixes.")) }
}
