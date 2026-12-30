package app.mooziac.core.connect

import android.content.Context
import android.os.Build
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

data class ConnectDevice(
    val host: String,
    val port: Int,
    val name: String,
    val os: String,
    val pin: String = "",
    val lastSeenMs: Long = System.currentTimeMillis(),
)

data class SavedConnectDevice(
    val host: String,
    val port: Int,
    val name: String,
    val os: String,
    val pin: String = "",
)

data class RemoteAddonInfo(
    val id: String,
    val name: String,
)

data class RemotePlaybackState(
    val connected: Boolean = false,
    val host: String = "",
    val port: Int = MooziacConnectClient.DEFAULT_PORT,
    val deviceName: String = "",
    val os: String = "",
    val title: String = "",
    val artist: String = "",
    val artworkUrl: String = "",
    val videoId: String = "",
    val isPlaying: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val volume: Float = 1f,
    val addons: List<RemoteAddonInfo> = emptyList(),
    val addonsEnabled: Boolean = false,
    val jioSaavnEnabled: Boolean = false,
    val routingMode: String = "auto",
    val activeSource: String = "",
    val activeSourceBadge: String = "",
    val activeAddonId: String? = null,
    val sampleRateHz: Int = 0,
    val bitDepth: Int = 0,
    val bitrateKbps: Int = 0,
    val mimeType: String = "",
    val isLossless: Boolean = false,
    val qualityLabel: String = "",
    val error: String? = null,
)

/**
 * Clean-room Mooziac Connect LAN client for Android.
 * Discovers macOS and Windows Mooziac desktops via UDP beacon (port 47829)
 * and sends/receives length-prefixed AES-256-GCM frames on TCP 47828.
 */
object MooziacConnectClient {
    const val DEFAULT_PORT = 47828
    private const val DISCOVERY_PORT = 47829
    private const val NONCE_SIZE = 12
    private const val TAG_BITS = 128

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    // One sender at a time, so commands arrive in the order they were tapped.
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private val sendScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1))
    private val rng = SecureRandom()

    private val _discovered = MutableStateFlow<List<ConnectDevice>>(emptyList())
    val discovered: StateFlow<List<ConnectDevice>> = _discovered.asStateFlow()

    private val _savedDevices = MutableStateFlow<List<SavedConnectDevice>>(emptyList())
    val savedDevices: StateFlow<List<SavedConnectDevice>> = _savedDevices.asStateFlow()

    private val _state = MutableStateFlow(RemotePlaybackState())
    val state: StateFlow<RemotePlaybackState> = _state.asStateFlow()

    @Volatile var activePin: String = ""
        private set
    @Volatile private var lastVolumeSentMs: Long = 0L

    private var discoveryJob: Job? = null
    private var connectionJob: Job? = null
    private var appContext: Context? = null
    private var socket: Socket? = null
    private var out: DataOutputStream? = null
    private var currentKey: ByteArray? = null
    private val writeLock = Any()

    fun startDiscovery(context: Context) {
        appContext = context.applicationContext
        startDiscovery()
    }

    fun startDiscovery() {
        if (discoveryJob?.isActive == true) return
        discoveryJob = scope.launch {
            var udp: DatagramSocket? = null
            try {
                udp = DatagramSocket(null).apply {
                    reuseAddress = true
                    soTimeout = 2000
                    bind(InetSocketAddress(DISCOVERY_PORT))
                }
                val buf = ByteArray(1024)
                while (isActive) {
                    val pkt = DatagramPacket(buf, buf.size)
                    runCatching { udp.receive(pkt) }.onSuccess {
                        val text = String(pkt.data, pkt.offset, pkt.length, Charsets.UTF_8)
                        runCatching {
                            val obj = JSONObject(text)
                            if (obj.optString("app") == "mooziac-connect") {
                                val dev = ConnectDevice(
                                    host = pkt.address.hostAddress ?: return@runCatching,
                                    port = obj.optInt("port", DEFAULT_PORT),
                                    name = obj.optString("name", pkt.address.hostName),
                                    os = obj.optString("os", "Desktop"),
                                    pin = obj.optString("pin", ""),
                                )
                                val now = System.currentTimeMillis()
                                val updated = (_discovered.value.filterNot { it.host == dev.host && it.port == dev.port } + dev)
                                    .filter { now - it.lastSeenMs < 15_000L }
                                    .sortedWith(compareBy<ConnectDevice>({ it.name.lowercase() }, { it.host }, { it.port }))
                                _discovered.value = updated
                                // Zero-PIN LAN auto-connect: connect silently when a trusted home beacon advertises its pin.
                                val ctx = appContext
                                if (ctx != null && !_state.value.connected && connectionJob?.isActive != true && dev.pin.length == 6) {
                                    connect(ctx, dev.host, dev.port, dev.pin)
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            } finally {
                runCatching { udp?.close() }
            }
        }
    }

    fun stopDiscovery() {
        discoveryJob?.cancel()
        discoveryJob = null
    }

    fun connect(context: Context, host: String, port: Int, pin: String) {
        disconnect()
        val raw = host.trim()
        val cleanHost = if (raw.contains(':') && !raw.startsWith('[')) raw.substringBefore(':').trim() else raw
        val resolvedPort = if (raw.contains(':') && !raw.startsWith('[')) {
            raw.substringAfter(':').trim().toIntOrNull() ?: port
        } else port
        val cleanPin = pin.trim()
        if (cleanHost.isBlank() || cleanPin.length != 6) {
            _state.value = RemotePlaybackState(error = "Enter host IP and 6-digit PIN")
            return
        }
        context.applicationContext.getSharedPreferences("mooziac_connect", Context.MODE_PRIVATE)
            .edit().putString("last_host", cleanHost).putInt("last_port", resolvedPort).apply()

        val key = deriveKey(cleanPin)
        currentKey = key
        activePin = cleanPin
        connectionJob = scope.launch {
            try {
                val s = Socket()
                s.connect(InetSocketAddress(cleanHost, resolvedPort), 5000)
                socket = s
                val input = DataInputStream(s.getInputStream())
                val output = DataOutputStream(s.getOutputStream())
                out = output

                // Handshake frame verifies the PIN immediately via AES-GCM tag.
                sendJsonInternal(JSONObject().put("type", "cmd").put("action", "hello").put("device", Build.MODEL))
                _state.value = RemotePlaybackState(
                    connected = true,
                    host = cleanHost,
                    port = resolvedPort,
                    deviceName = cleanHost,
                )

                while (isActive) {
                    val frameLen = input.readInt()
                    if (frameLen < NONCE_SIZE + 16 || frameLen > 65536) break
                    val payload = ByteArray(frameLen)
                    input.readFully(payload)
                    val plain = decrypt(key, payload) ?: error("Wrong PIN or decryption failed")
                    val obj = JSONObject(plain)
                    if (obj.optString("type") == "state") {
                        val incomingVol = obj.optDouble("volume", 1.0).toFloat().coerceIn(0f, 1f)
                        val effectiveVol = if (System.currentTimeMillis() - lastVolumeSentMs < 1200L) {
                            _state.value.volume
                        } else {
                            incomingVol
                        }
                        val remoteAddons = buildList {
                            val arr = obj.optJSONArray("addons")
                            if (arr != null) {
                                for (i in 0 until arr.length()) {
                                    val ao = arr.optJSONObject(i) ?: continue
                                    val aid = ao.optString("id").trim()
                                    val aname = ao.optString("name").trim()
                                    if (aid.isNotEmpty() && aname.isNotEmpty()) {
                                        add(RemoteAddonInfo(id = aid, name = aname))
                                    }
                                }
                            }
                        }
                        val rawAddonId = obj.optString("activeAddonId", "").trim()
                        _state.value = RemotePlaybackState(
                            connected = true,
                            host = cleanHost,
                            port = resolvedPort,
                            deviceName = obj.optString("name", cleanHost),
                            os = obj.optString("os", ""),
                            title = obj.optString("title", ""),
                            artist = obj.optString("artist", ""),
                            artworkUrl = obj.optString("artworkUrl", ""),
                            videoId = obj.optString("videoId", ""),
                            isPlaying = obj.optBoolean("isPlaying", false),
                            positionMs = obj.optLong("positionMs", 0L),
                            durationMs = obj.optLong("durationMs", 0L),
                            volume = effectiveVol,
                            addons = remoteAddons,
                            addonsEnabled = obj.optBoolean("addonsEnabled", remoteAddons.isNotEmpty()),
                            jioSaavnEnabled = obj.optBoolean("jioSaavnEnabled", false),
                            routingMode = obj.optString("routingMode", "auto"),
                            activeSource = obj.optString("activeSource", ""),
                            activeSourceBadge = obj.optString("activeSourceBadge", ""),
                            activeAddonId = rawAddonId.ifBlank { null },
                            sampleRateHz = obj.optInt("sampleRateHz", 0),
                            bitDepth = obj.optInt("bitDepth", 0),
                            bitrateKbps = obj.optInt("bitrateKbps", 0),
                            mimeType = obj.optString("mimeType", ""),
                            isLossless = obj.optBoolean("isLossless", false),
                            qualityLabel = obj.optString("qualityLabel", ""),
                        )
                    }
                }
                if (isActive) _state.value = RemotePlaybackState(error = "Disconnected")
            } catch (e: Exception) {
                _state.value = RemotePlaybackState(error = e.message ?: "Disconnected")
            } finally {
                disconnectInternal()
            }
        }
    }

    fun disconnect() {
        connectionJob?.cancel()
        connectionJob = null
        disconnectInternal()
        _state.value = RemotePlaybackState()
    }

    private fun disconnectInternal() {
        runCatching { socket?.close() }
        socket = null
        out = null
        currentKey = null
        activePin = ""
    }

    fun sendCommand(action: String, value: Double? = null, videoId: String? = null, title: String? = null, artist: String? = null) {
        if (action == "volume" && value != null) {
            lastVolumeSentMs = System.currentTimeMillis()
            _state.value = _state.value.copy(volume = value.toFloat().coerceIn(0f, 1f))
        }
        sendScope.launch {
            val obj = JSONObject().put("type", "cmd").put("action", action)
            if (value != null) obj.put("value", value)
            if (!videoId.isNullOrBlank()) obj.put("videoId", videoId)
            if (!title.isNullOrBlank()) obj.put("title", title)
            if (!artist.isNullOrBlank()) obj.put("artist", artist)
            sendJsonInternal(obj)
        }
    }

    fun switchSource(sourceKey: String) {
        if (sourceKey.isBlank()) return
        sendScope.launch {
            sendJsonInternal(
                JSONObject()
                    .put("type", "cmd")
                    .put("action", "switch_source")
                    .put("source", sourceKey),
            )
        }
    }

    /** Sends a Spotify Connect–style playback handoff snapshot to the connected Mac/Desktop. */
    fun transferPlayback(
        videoId: String,
        title: String,
        artist: String,
        artworkUrl: String = "",
        positionMs: Long = 0L,
        isPlaying: Boolean = true,
        volume: Float? = null,
    ) {
        if (videoId.isBlank()) return
        sendScope.launch {
            val obj = JSONObject()
                .put("type", "cmd")
                .put("action", "transfer_playback")
                .put("videoId", videoId)
                .put("title", title)
                .put("artist", artist)
                .put("artworkUrl", artworkUrl)
                .put("positionMs", positionMs.coerceAtLeast(0L))
                .put("isPlaying", isPlaying)
            if (volume != null) obj.put("volume", volume.coerceIn(0f, 1f).toDouble())
            sendJsonInternal(obj)
        }
    }

    private suspend fun sendJsonInternal(obj: JSONObject) = withContext(Dispatchers.IO) {
        val key = currentKey ?: return@withContext
        val output = out ?: return@withContext
        val frame = encryptFrame(key, obj.toString())
        synchronized(writeLock) {
            runCatching {
                output.write(frame)
                output.flush()
            }
        }
    }

    private fun deriveKey(pin: String): ByteArray =
        MessageDigest.getInstance("SHA-256").digest("mooziac-connect-v1:$pin".toByteArray(Charsets.UTF_8))

    private fun encryptFrame(key: ByteArray, json: String): ByteArray {
        val nonce = ByteArray(NONCE_SIZE).also(rng::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, nonce))
        val encrypted = cipher.doFinal(json.toByteArray(Charsets.UTF_8))
        return ByteBuffer.allocate(4 + nonce.size + encrypted.size)
            .putInt(nonce.size + encrypted.size)
            .put(nonce)
            .put(encrypted)
            .array()
    }

    private fun decrypt(key: ByteArray, payload: ByteArray): String? = runCatching {
        val nonce = payload.copyOfRange(0, NONCE_SIZE)
        val encrypted = payload.copyOfRange(NONCE_SIZE, payload.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, nonce))
        String(cipher.doFinal(encrypted), Charsets.UTF_8)
    }.getOrNull()

    fun lastHost(context: Context): Pair<String, Int> {
        val p = context.applicationContext.getSharedPreferences("mooziac_connect", Context.MODE_PRIVATE)
        return p.getString("last_host", "").orEmpty() to p.getInt("last_port", DEFAULT_PORT)
    }

    fun loadSavedDevices(context: Context): List<SavedConnectDevice> {
        val raw = context.applicationContext
            .getSharedPreferences("mooziac_connect", Context.MODE_PRIVATE)
            .getString("saved_devices_json", "[]")
            .orEmpty()
        val list = runCatching {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val host = o.optString("host").trim()
                    if (host.isEmpty()) continue
                    add(
                        SavedConnectDevice(
                            host = host,
                            port = o.optInt("port", DEFAULT_PORT),
                            name = o.optString("name", host),
                            os = o.optString("os", "Desktop"),
                            pin = o.optString("pin", ""),
                        ),
                    )
                }
            }.sortedWith(compareBy<SavedConnectDevice>({ it.name.lowercase() }, { it.host }, { it.port }))
        }.getOrDefault(emptyList())
        _savedDevices.value = list
        return list
    }

    fun saveDevice(context: Context, device: SavedConnectDevice) {
        val current = loadSavedDevices(context)
        val updated = (current.filterNot { it.host == device.host && it.port == device.port } + device)
            .sortedWith(compareBy<SavedConnectDevice>({ it.name.lowercase() }, { it.host }, { it.port }))
        persistSavedDevices(context, updated)
    }

    fun removeSavedDevice(context: Context, host: String, port: Int) {
        val updated = loadSavedDevices(context).filterNot { it.host == host && it.port == port }
        persistSavedDevices(context, updated)
    }

    private fun persistSavedDevices(context: Context, list: List<SavedConnectDevice>) {
        val arr = JSONArray()
        list.forEach { d ->
            arr.put(
                JSONObject()
                    .put("host", d.host)
                    .put("port", d.port)
                    .put("name", d.name)
                    .put("os", d.os)
                    .put("pin", d.pin),
            )
        }
        context.applicationContext
            .getSharedPreferences("mooziac_connect", Context.MODE_PRIVATE)
            .edit()
            .putString("saved_devices_json", arr.toString())
            .apply()
        _savedDevices.value = list
    }
}
