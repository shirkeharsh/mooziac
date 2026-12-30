package app.mooziac.ui.player

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter2
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.BluetoothAudio
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.connect.MooziacConnectClient
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.ui.theme.LocalMooziacTokens

private fun showOutputSwitcher(context: Context): Boolean =
    Build.VERSION.SDK_INT >= 34 && runCatching {
        MediaRouter2.getInstance(context).showSystemOutputSwitcher()
    }.getOrDefault(false)

private fun AudioDeviceInfo.outputLabel(): String? = when (type) {
    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "This phone"
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_BLE_SPEAKER, AudioDeviceInfo.TYPE_HEARING_AID -> productName.toString().ifBlank { "Bluetooth" }
    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Wired headphones"
    AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE,
    AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC -> productName.toString().ifBlank { "External audio" }
    else -> null
}

private fun isLikelySpeaker(name: String, type: Int): Boolean {
    if (type == AudioDeviceInfo.TYPE_BLE_SPEAKER) return true
    val n = name.lowercase()
    return listOf("speaker", "soundbar", "jbl", "boombox", "partybox", "flip", "charge", "srs-", "marshall", "homepod", "echo", "bose soundlink", "ue boom", "megaboom", "roam", "pill")
        .any { n.contains(it) }
}

private fun isLikelyOverEar(name: String, type: Int): Boolean {
    if (type == AudioDeviceInfo.TYPE_WIRED_HEADSET || type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES) return true
    val n = name.lowercase()
    return listOf("headphone", "wh-", "quietcomfort", "airpods max", "momentum", "crusher", "over-ear", "studio", "solo")
        .any { n.contains(it) }
}

private fun isLikelyEarbuds(name: String, type: Int): Boolean {
    if (type != AudioDeviceInfo.TYPE_BLUETOOTH_A2DP &&
        type != AudioDeviceInfo.TYPE_BLE_HEADSET &&
        type != AudioDeviceInfo.TYPE_HEARING_AID
    ) return false
    if (isLikelySpeaker(name, type) || isLikelyOverEar(name, type)) return false
    return true
}

private fun AudioDeviceInfo.outputIcon(): ImageVector {
    val name = productName.toString()
    return when {
        type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> Icons.Rounded.PhoneAndroid
        type == AudioDeviceInfo.TYPE_USB_HEADSET || type == AudioDeviceInfo.TYPE_USB_DEVICE -> Icons.Rounded.Usb
        isLikelySpeaker(name, type) -> Icons.Rounded.Speaker
        isLikelyOverEar(name, type) -> Icons.Rounded.Headphones
        type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
            type == AudioDeviceInfo.TYPE_HEARING_AID -> Icons.Rounded.BluetoothAudio
        else -> Icons.Rounded.Speaker
    }
}

@Composable
internal fun AudioOutputRow(player: MooziacPlayerCoordinator, dismissMenu: () -> Unit) {
    var showSheet by remember { mutableStateOf(false) }
    PlayerOptionRow(Icons.Rounded.Speaker, "Audio Output", onClick = { showSheet = true })
    if (showSheet) {
        AudioOutputSheet(
            player = player,
            onDismiss = {
                showSheet = false
                dismissMenu()
            },
        )
    }
}

/**
 * Clean Audio Output & Handoff sheet:
 * shows ONLY actually connected outputs (phone speaker, connected BT/wired/USB, and reachable Mac/PC).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AudioOutputSheet(
    player: MooziacPlayerCoordinator?,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val manager = remember(context) { context.getSystemService(AudioManager::class.java) }
    var devices by remember { mutableStateOf<List<AudioDeviceInfo>>(emptyList()) }
    val selected = player?.preferredOutput?.collectAsState()?.value
    val casting = player?.casting?.collectAsState()?.value == true
    val remoteState by MooziacConnectClient.state.collectAsState()
    val discovered by MooziacConnectClient.discovered.collectAsState()

    LaunchedEffect(context) { MooziacConnectClient.startDiscovery(context) }

    DisposableEffect(manager) {
        fun refresh() {
            devices = manager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
                .filter { it.outputLabel() != null }
                .distinctBy { "${it.type}|${it.productName}" }
        }
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = refresh()
            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = refresh()
        }
        refresh()
        manager?.registerAudioDeviceCallback(callback, null)
        onDispose { manager?.unregisterAudioDeviceCallback(callback) }
    }

    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = Color(0xFF141418),
        scrimColor = Color.Black.copy(alpha = 0.55f),
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 16.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = "Audio Output",
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                modifier = Modifier.padding(start = 6.dp, bottom = 6.dp),
            )

            // Connected local devices (Phone speaker, BT earbuds/speaker, Wired, USB)
            devices.forEach { device ->
                val isActive = !casting && (selected?.id == device.id ||
                    (selected == null && (
                        device.type != AudioDeviceInfo.TYPE_BUILTIN_SPEAKER ||
                            devices.none { it.type != AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                        )))
                OutputSheetRow(
                    icon = device.outputIcon(),
                    useEarbudsIcon = isLikelyEarbuds(device.productName.toString(), device.type),
                    title = device.outputLabel() ?: "Speaker",
                    active = isActive,
                    accent = tokens.accent,
                    onClick = {
                        if (casting) player?.stopCasting()
                        player?.preferredOutput?.value = device
                        onDismiss()
                    },
                )
            }

            // Connected desktop (Mac / Windows) — one-tap handoff
            if (remoteState.connected) {
                OutputSheetRow(
                    icon = Icons.Rounded.Laptop,
                    title = remoteState.deviceName.ifBlank { "Desktop" },
                    active = casting,
                    accent = tokens.accent,
                    onClick = {
                        if (!casting) player?.startCasting()
                        onDismiss()
                    },
                )
            }

            // Other reachable desktops on LAN (only shown if not already the connected one)
            discovered
                .filterNot { remoteState.connected && it.host == remoteState.host && it.port == remoteState.port }
                .forEach { dev ->
                    OutputSheetRow(
                        icon = Icons.Rounded.Laptop,
                        title = dev.name.ifBlank { dev.host },
                        active = false,
                        accent = tokens.accent,
                        onClick = {
                            if (dev.pin.length == 6) {
                                MooziacConnectClient.connect(context, dev.host, dev.port, dev.pin)
                            }
                            onDismiss()
                        },
                    )
                }

            Spacer(Modifier.height(4.dp))
        }
    }
}

@Composable
private fun OutputSheetRow(
    icon: ImageVector,
    title: String,
    active: Boolean,
    accent: Color,
    useEarbudsIcon: Boolean = false,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(Color.White.copy(alpha = if (active) 0.12f else 0.05f))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(38.dp)
                .clip(CircleShape)
                .background(if (active) accent.copy(alpha = 0.22f) else Color.White.copy(alpha = 0.08f)),
            contentAlignment = Alignment.Center,
        ) {
            val iconTint = if (active) accent else Color.White.copy(alpha = 0.78f)
            if (useEarbudsIcon) {
                EarbudsPairIcon(tint = iconTint, modifier = Modifier.size(19.dp))
            } else {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = iconTint,
                    modifier = Modifier.size(19.dp),
                )
            }
        }
        Spacer(Modifier.width(12.dp))
        Text(
            text = title,
            fontSize = 14.5.sp,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
            color = Color.White,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (active) {
            Icon(
                imageVector = Icons.Rounded.Check,
                contentDescription = null,
                tint = accent,
                modifier = Modifier.size(19.dp),
            )
        }
    }
}

@Composable
internal fun AudioOutputIconButton(
    tint: Color,
    onFallback: () -> Unit,
) {
    val context = LocalContext.current
    val audio = remember(context) { context.getSystemService(AudioManager::class.java) }
    var activeType by remember { mutableStateOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) }
    var activeName by remember { mutableStateOf("") }
    var activeLabel by remember { mutableStateOf("This phone") }
    val player = remember { (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.player }
    val preferred = player?.preferredOutput?.collectAsState()?.value

    fun refresh() {
        val outs = audio?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
        val picked = preferred?.let { pref -> outs.firstOrNull { it.id == pref.id } }
            ?: outs.firstOrNull {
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
            activeName = picked.productName.toString()
            activeLabel = picked.outputLabel() ?: "Audio output"
        }
    }

    DisposableEffect(audio, preferred) {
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

    val remoteState by MooziacConnectClient.state.collectAsState()
    LaunchedEffect(context) { MooziacConnectClient.startDiscovery(context) }
    val tokens = LocalMooziacTokens.current
    var showSheet by remember { mutableStateOf(false) }

    val casting = player?.casting?.collectAsState()?.value == true
    val isActiveCasting = casting && remoteState.connected
    val hasActiveExternal = isExternalDevice && activeType != AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
    if (!isActiveCasting && !hasActiveExternal && !remoteState.connected) return

    val showLaptopIcon = isActiveCasting
    val isBluetoothEarbuds = !showLaptopIcon && hasActiveExternal && isLikelyEarbuds(activeName, activeType)
    val iconTint = if (isActiveCasting) tokens.accent else tint
    val icon = when {
        showLaptopIcon -> Icons.Rounded.Laptop
        !hasActiveExternal -> Icons.Rounded.PhoneAndroid
        activeType == AudioDeviceInfo.TYPE_USB_HEADSET || activeType == AudioDeviceInfo.TYPE_USB_DEVICE -> Icons.Rounded.Usb
        isLikelySpeaker(activeName, activeType) -> Icons.Rounded.Speaker
        isLikelyOverEar(activeName, activeType) -> Icons.Rounded.Headphones
        else -> Icons.Rounded.Headphones
    }

    Box(
        modifier = Modifier
            .size(36.dp)
            .clip(CircleShape)
            .clickable { showSheet = true },
        contentAlignment = Alignment.Center,
    ) {
        if (isBluetoothEarbuds) {
            EarbudsPairIcon(tint = iconTint, modifier = Modifier.size(19.dp))
        } else {
            Icon(
                imageVector = icon,
                contentDescription = if (isActiveCasting) remoteState.deviceName else if (hasActiveExternal) activeLabel else "This phone",
                tint = iconTint,
                modifier = Modifier.size(19.dp),
            )
        }
    }

    if (showSheet) {
        AudioOutputSheet(
            player = player,
            onDismiss = { showSheet = false },
        )
    }
}

@Composable
private fun EarbudsPairIcon(tint: Color, modifier: Modifier = Modifier) {
    androidx.compose.foundation.Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height

        fun drawPod(mirror: Boolean) {
            fun px(x: Float) = if (mirror) w * (1f - x) else w * x
            val head = androidx.compose.ui.graphics.Path().apply {
                moveTo(px(0.32f), h * 0.14f)
                cubicTo(px(0.45f), h * 0.14f, px(0.48f), h * 0.25f, px(0.45f), h * 0.36f)
                cubicTo(px(0.42f), h * 0.45f, px(0.33f), h * 0.48f, px(0.24f), h * 0.45f)
                lineTo(px(0.20f), h * 0.80f)
                cubicTo(px(0.19f), h * 0.86f, px(0.15f), h * 0.88f, px(0.12f), h * 0.87f)
                cubicTo(px(0.085f), h * 0.86f, px(0.075f), h * 0.82f, px(0.085f), h * 0.77f)
                lineTo(px(0.12f), h * 0.40f)
                cubicTo(px(0.09f), h * 0.30f, px(0.12f), h * 0.14f, px(0.32f), h * 0.14f)
                close()
            }
            drawPath(path = head, color = tint)

            drawOval(
                color = Color.Black.copy(alpha = 0.28f),
                topLeft = androidx.compose.ui.geometry.Offset(
                    x = if (mirror) w * (1f - 0.39f) else w * 0.30f,
                    y = h * 0.24f,
                ),
                size = androidx.compose.ui.geometry.Size(w * 0.09f, h * 0.13f),
            )
        }

        drawPod(mirror = false)
        drawPod(mirror = true)
    }
}
