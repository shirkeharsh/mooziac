package app.mooziac.ui.screens

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.widget.Toast
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material3.Switch
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.touch.MooziTouch

/** Clean single Settings row for MooziTouch that opens its dedicated configuration dialog. */
@Composable
internal fun MooziTouchSettingsRow() {
    val context = LocalContext.current
    val tokens = app.mooziac.ui.theme.LocalMooziacTokens.current
    var on by remember { mutableStateOf(MooziTouch.isEnabled(context) && MooziTouch.canDraw(context)) }
    var hide by remember { mutableStateOf(MooziTouch.hideInApp(context)) }
    var edgeOpacity by remember { mutableStateOf(MooziTouch.edgeOpacity(context)) }
    var edgeMode by remember { mutableStateOf(MooziTouch.isEdgeMode(context)) }
    var keepMini by remember { mutableStateOf(MooziTouch.isKeepMiniPlayer(context)) }
    var showSheet by remember { mutableStateOf(false) }

    SettingsRow(
        icon = Icons.Rounded.TouchApp,
        title = "MooziTouch",
        subtitle = "Floating edge player & quick controls",
        onClick = { showSheet = true },
        trailing = {
            androidx.compose.material3.Text(
                text = if (on) "On  ›" else "Off  ›",
                color = tokens.textSecondary,
                fontSize = 14.sp,
            )
        },
    )

    if (showSheet) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { showSheet = false },
            containerColor = tokens.dialogSurface,
            title = {
                androidx.compose.material3.Text(
                    "MooziTouch",
                    color = tokens.textPrimary,
                    fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
                )
            },
            text = {
                androidx.compose.foundation.layout.Column(
                    verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(12.dp),
                ) {
                    androidx.compose.foundation.layout.Row(
                        modifier = androidx.compose.ui.Modifier.fillMaxWidth(),
                        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    ) {
                        androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.weight(1f)) {
                            androidx.compose.material3.Text("Enable MooziTouch", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                            androidx.compose.material3.Text("Edge handle over any app", color = tokens.textSecondary, fontSize = 12.sp)
                        }
                        Switch(
                            checked = on,
                            onCheckedChange = { wantOn ->
                                if (!wantOn) {
                                    MooziTouch.disable(context)
                                    on = false
                                } else if (MooziTouch.enable(context)) {
                                    on = true
                                } else {
                                    Toast.makeText(
                                        context,
                                        "Allow \"Display over other apps\" for Mooziac, then turn MooziTouch on again",
                                        Toast.LENGTH_LONG,
                                    ).show()
                                    context.startActivity(
                                        Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}"))
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                    )
                                }
                            },
                        )
                    }
                    androidx.compose.foundation.layout.Row(
                        modifier = androidx.compose.ui.Modifier.fillMaxWidth(),
                        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    ) {
                        androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.weight(1f)) {
                            androidx.compose.material3.Text("Hide inside Mooziac", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                            androidx.compose.material3.Text("Show only over other apps", color = tokens.textSecondary, fontSize = 12.sp)
                        }
                        Switch(
                            checked = hide,
                            onCheckedChange = {
                                hide = it
                                MooziTouch.setHideInApp(context, it)
                            },
                        )
                    }
                    androidx.compose.foundation.layout.Row(
                        modifier = androidx.compose.ui.Modifier.fillMaxWidth(),
                        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    ) {
                        androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.weight(1f)) {
                            androidx.compose.material3.Text("Edge handle mode", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                            androidx.compose.material3.Text("Use thin edge bar instead of timer circle", color = tokens.textSecondary, fontSize = 12.sp)
                        }
                        Switch(
                            checked = edgeMode,
                            onCheckedChange = {
                                edgeMode = it
                                MooziTouch.setEdgeMode(context, it)
                            },
                        )
                    }
                    androidx.compose.foundation.layout.Row(
                        modifier = androidx.compose.ui.Modifier.fillMaxWidth(),
                        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    ) {
                        androidx.compose.foundation.layout.Column(androidx.compose.ui.Modifier.weight(1f)) {
                            androidx.compose.material3.Text("Keep mini-player open", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                            androidx.compose.material3.Text("Stays on screen over any app. Drag it anywhere, drop on the bin to close", color = tokens.textSecondary, fontSize = 12.sp)
                        }
                        Switch(
                            checked = keepMini,
                            onCheckedChange = {
                                keepMini = it
                                MooziTouch.setKeepMiniPlayer(context, it)
                            },
                        )
                    }
                    androidx.compose.foundation.layout.Column(verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(2.dp)) {
                        androidx.compose.foundation.layout.Row(
                            modifier = androidx.compose.ui.Modifier.fillMaxWidth(),
                            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.SpaceBetween,
                            verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                        ) {
                            androidx.compose.material3.Text("Edge bar opacity", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
                            androidx.compose.material3.Text("${(edgeOpacity * 100f).toInt()}%", color = tokens.accent, fontSize = 13.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                        }
                        androidx.compose.material3.Slider(
                            value = edgeOpacity,
                            onValueChange = {
                                edgeOpacity = it
                                MooziTouch.setEdgeOpacity(context, it)
                            },
                            valueRange = 0.10f..1.0f,
                        )
                    }
                }
            },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { showSheet = false }) {
                    androidx.compose.material3.Text("Done", color = tokens.accent)
                }
            },
        )
    }
}
