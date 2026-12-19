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
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BluetoothAudio
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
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

@Composable
internal fun AudioOutputIconButton(
    tint: Color,
    onFallback: () -> Unit,
) {
    val context = LocalContext.current
    val audio = remember(context) { context.getSystemService(AudioManager::class.java) }
    var activeType by remember { mutableStateOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) }
    var activeLabel by remember { mutableStateOf("Device speaker") }

    fun refresh() {
        val outs = audio?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
        val picked = outs.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
        } ?: outs.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_USB_HEADSET || it.type == AudioDeviceInfo.TYPE_USB_DEVICE
        } ?: outs.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET || it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
        } ?: outs.firstOrNull {
            it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
        }
        if (picked != null) {
            activeType = picked.type
            activeLabel = picked.outputLabel() ?: "Audio output"
        }
    }

    DisposableEffect(audio) {
        refresh()
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = refresh()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = refresh()
        }
        audio?.registerAudioDeviceCallback(cb, null)
        onDispose { audio?.unregisterAudioDeviceCallback(cb) }
    }

    val isExternalDevice = activeType == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
        activeType == AudioDeviceInfo.TYPE_BLE_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
        activeType == AudioDeviceInfo.TYPE_HEARING_AID ||
        activeType == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
        activeType == AudioDeviceInfo.TYPE_USB_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_USB_DEVICE

    // Hide the output icon when playing through the built-in phone speaker.
    if (!isExternalDevice) return

    val isBluetoothEarbuds = activeType == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
        activeType == AudioDeviceInfo.TYPE_BLE_HEADSET ||
        activeType == AudioDeviceInfo.TYPE_BLE_SPEAKER ||
        activeType == AudioDeviceInfo.TYPE_HEARING_AID

    val icon = when (activeType) {
        AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> Icons.Rounded.Headphones
        AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE -> Icons.Rounded.Usb
        else -> Icons.Rounded.Headphones
    }

    Box(
        modifier = Modifier
            .size(36.dp)
            .clip(CircleShape)
            .clickable {
                if (!showOutputSwitcher(context)) onFallback()
            },
        contentAlignment = Alignment.Center,
    ) {
        if (isBluetoothEarbuds) {
            EarbudsPairIcon(tint = tint, modifier = Modifier.size(19.dp))
        } else {
            Icon(
                imageVector = icon,
                contentDescription = activeLabel,
                tint = tint,
                modifier = Modifier.size(19.dp),
            )
        }
    }
}

@Composable
private fun EarbudsPairIcon(tint: Color, modifier: Modifier = Modifier) {
    androidx.compose.foundation.Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stemW = w * 0.13f
        // Left earbud (rounded head facing right + angled/vertical stem)
        drawOval(
            color = tint,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.08f, h * 0.14f),
            size = androidx.compose.ui.geometry.Size(w * 0.34f, h * 0.32f),
        )
        drawRoundRect(
            color = tint,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.16f, h * 0.38f),
            size = androidx.compose.ui.geometry.Size(stemW, h * 0.48f),
            cornerRadius = androidx.compose.ui.geometry.CornerRadius(stemW / 2f, stemW / 2f),
        )
        // Right earbud (mirrored)
        drawOval(
            color = tint,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.58f, h * 0.14f),
            size = androidx.compose.ui.geometry.Size(w * 0.34f, h * 0.32f),
        )
        drawRoundRect(
            color = tint,
            topLeft = androidx.compose.ui.geometry.Offset(w * 0.71f, h * 0.38f),
            size = androidx.compose.ui.geometry.Size(stemW, h * 0.48f),
            cornerRadius = androidx.compose.ui.geometry.CornerRadius(stemW / 2f, stemW / 2f),
        )
    }
}
