package app.mooziac.ui.player

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter2
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.ui.theme.LocalMooziacTokens

private fun showOutputSwitcher(context: Context): Boolean =
    Build.VERSION.SDK_INT >= 34 && runCatching {
        MediaRouter2.getInstance(context).showSystemOutputSwitcher()
    }.getOrDefault(false)

private fun AudioDeviceInfo.outputLabel(): String? = when (type) {
    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Device speaker"
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_BLE_SPEAKER, AudioDeviceInfo.TYPE_HEARING_AID -> "Bluetooth · $productName"
    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Wired headphones"
    AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE,
    AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> productName.toString()
    else -> null
}

@Composable
internal fun AudioOutputRow(player: MooziacPlayerCoordinator, dismissMenu: () -> Unit) {
    val context = LocalContext.current
    var showPicker by remember { mutableStateOf(false) }
    PlayerOptionRow(Icons.Rounded.Speaker, "Audio Output (Speaker / Bluetooth)", onClick = {
        if (showOutputSwitcher(context)) {
            player.preferredOutput.value = null
            dismissMenu()
        } else {
            showPicker = true
        }
    })
    if (!showPicker) return

    val tokens = LocalMooziacTokens.current
    val manager = remember(context) { context.getSystemService(AudioManager::class.java) }
    var devices by remember { mutableStateOf<List<AudioDeviceInfo>>(emptyList()) }
    val selected by player.preferredOutput.collectAsState()
    DisposableEffect(manager) {
        fun refresh() {
            devices = manager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
                .filter { it.outputLabel() != null }
        }
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = refresh()
            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = refresh()
        }
        refresh()
        manager?.registerAudioDeviceCallback(callback, null)
        onDispose { manager?.unregisterAudioDeviceCallback(callback) }
    }

    AlertDialog(
        onDismissRequest = { showPicker = false },
        containerColor = tokens.dialogSurface,
        title = { Text("Audio output", color = tokens.textPrimary) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                (listOf(null) + devices).forEach { device ->
                    TextButton(
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            player.preferredOutput.value = device
                            showPicker = false
                            dismissMenu()
                        },
                    ) {
                        val label = device?.outputLabel() ?: "System default"
                        Text(if (device?.id == selected?.id) "✓  $label" else label, color = tokens.textPrimary)
                    }
                }
            }
        },
        dismissButton = { TextButton(onClick = { showPicker = false }) { Text("Cancel") } },
        confirmButton = {
            TextButton(onClick = {
                runCatching { context.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS)) }
                    .onFailure { Toast.makeText(context, "Bluetooth settings unavailable", Toast.LENGTH_SHORT).show() }
            }) { Text("Bluetooth settings") }
        },
    )
}
