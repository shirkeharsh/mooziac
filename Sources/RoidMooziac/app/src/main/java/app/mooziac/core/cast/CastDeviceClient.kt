package app.mooziac.core.cast

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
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
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

data class CastDevice(
    val id: String,
    val name: String,
    val host: String,
    val port: Int = 8009,
)

data class CastState(
    val connected: Boolean = false,
    val device: CastDevice? = null,
    val title: String = "",
    val isPlaying: Boolean = false,
    val status: String = "",
    val error: String? = null,
)

/**
 * Clean-room Cast V2 LAN client for Android (no Play Services bloat required).
 * Discovers Chromecast devices via NsdManager (_googlecast._tcp.) and sends
 * Cast V2 protobuf frames over TLS port 8009 to the Default Media Receiver (CC1AD845).
 */
object CastDeviceClient {
    private const val SERVICE_TYPE = "_googlecast._tcp."
    private const val DEFAULT_MEDIA_RECEIVER = "CC1AD845"
    private const val NS_CONN = "urn:x-cast:com.google.cast.tp.connection"
    private const val NS_HEARTBEAT = "urn:x-cast:com.google.cast.tp.heartbeat"
    private const val NS_RECEIVER = "urn:x-cast:com.google.cast.receiver"
    private const val NS_MEDIA = "urn:x-cast:com.google.cast.media"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val reqId = AtomicInteger(1)
    private val writeLock = Any()

    private val _devices = MutableStateFlow<List<CastDevice>>(emptyList())
    val devices: StateFlow<List<CastDevice>> = _devices.asStateFlow()

    private val _state = MutableStateFlow(CastState())
    val state: StateFlow<CastState> = _state.asStateFlow()

    private var nsdManager: NsdManager? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var socket: SSLSocket? = null
    private var out: DataOutputStream? = null
    private var readerJob: Job? = null
    private var pingJob: Job? = null
    private var transportId: String? = null
    private var mediaSessionId: Int? = null
    private var pendingLoad: (() -> Unit)? = null

    fun startDiscovery(context: Context) {
        if (discoveryListener != null) return
        val mgr = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        nsdManager = mgr
        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) { stopDiscovery() }
            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onDiscoveryStarted(serviceType: String?) {}
            override fun onDiscoveryStopped(serviceType: String?) {}
            override fun onServiceLost(serviceInfo: NsdServiceInfo?) {
                val n = serviceInfo?.serviceName ?: return
                _devices.value = _devices.value.filterNot { it.id == n }
            }
            override fun onServiceFound(serviceInfo: NsdServiceInfo?) {
                val info = serviceInfo ?: return
                runCatching {
                    @Suppress("DEPRECATION")
                    mgr.resolveService(info, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(si: NsdServiceInfo?, err: Int) {}
                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            @Suppress("DEPRECATION")
                            val host = resolved.host?.hostAddress ?: return
                            val friendly = resolved.attributes["fn"]?.let { String(it, Charsets.UTF_8) }
                                ?.takeIf { it.isNotBlank() } ?: resolved.serviceName
                            val dev = CastDevice(
                                id = resolved.serviceName,
                                name = friendly,
                                host = host,
                                port = if (resolved.port > 0) resolved.port else 8009,
                            )
                            _devices.value = (_devices.value.filterNot { it.host == dev.host } + dev)
                        }
                    })
                }
            }
        }
        discoveryListener = listener
        runCatching { mgr.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener) }
    }

    fun stopDiscovery() {
        val l = discoveryListener ?: return
        discoveryListener = null
        runCatching { nsdManager?.stopServiceDiscovery(l) }
    }

    fun castMedia(
        device: CastDevice,
        mediaUrl: String,
        mimeType: String,
        title: String,
        artist: String,
        artworkUrl: String,
    ) {
        scope.launch {
            if (_state.value.connected && _state.value.device?.host == device.host && transportId != null) {
                sendLoad(mediaUrl, mimeType, title, artist, artworkUrl)
                return@launch
            }
            disconnectInternal()
            _state.value = CastState(device = device, title = title, status = "Connecting to ${device.name}…")
            try {
                val trustAll = arrayOf<TrustManager>(object : X509TrustManager {
                    override fun checkClientTrusted(c: Array<X509Certificate>?, a: String?) {}
                    override fun checkServerTrusted(c: Array<X509Certificate>?, a: String?) {}
                    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
                })
                val ctx = SSLContext.getInstance("TLS").apply { init(null, trustAll, SecureRandom()) }
                val ss = ctx.socketFactory.createSocket() as SSLSocket
                ss.connect(InetSocketAddress(device.host, device.port), 6000)
                ss.startHandshake()
                socket = ss
                out = DataOutputStream(ss.outputStream)
                _state.value = CastState(connected = true, device = device, title = title, status = "Launching receiver…")

                pendingLoad = { sendLoad(mediaUrl, mimeType, title, artist, artworkUrl) }
                sendMessage("sender-0", "receiver-0", NS_CONN, JSONObject().put("type", "CONNECT"))
                sendMessage(
                    "sender-0",
                    "receiver-0",
                    NS_RECEIVER,
                    JSONObject()
                        .put("type", "LAUNCH")
                        .put("appId", DEFAULT_MEDIA_RECEIVER)
                        .put("requestId", reqId.getAndIncrement()),
                )

                pingJob = scope.launch {
                    while (isActive && socket != null && !ss.isClosed) {
                        delay(5000)
                        sendMessage("sender-0", "receiver-0", NS_HEARTBEAT, JSONObject().put("type", "PING"))
                    }
                }
                readerJob = scope.launch { readLoop(DataInputStream(ss.inputStream), device) }
            } catch (e: Exception) {
                _state.value = CastState(error = e.message ?: "Failed to connect to ${device.name}")
                disconnectInternal()
            }
        }
    }

    fun togglePlayPause() {
        val tid = transportId ?: return
        val msid = mediaSessionId ?: return
        val action = if (_state.value.isPlaying) "PAUSE" else "PLAY"
        sendMessage(
            "sender-0",
            tid,
            NS_MEDIA,
            JSONObject().put("type", action).put("mediaSessionId", msid).put("requestId", reqId.getAndIncrement()),
        )
    }

    fun stopAndDisconnect() {
        scope.launch {
            transportId?.let { tid ->
                mediaSessionId?.let { msid ->
                    sendMessage(
                        "sender-0", tid, NS_MEDIA,
                        JSONObject().put("type", "STOP").put("mediaSessionId", msid).put("requestId", reqId.getAndIncrement()),
                    )
                }
            }
            disconnectInternal()
            _state.value = CastState()
        }
    }

    private fun disconnectInternal() {
        readerJob?.cancel(); readerJob = null
        pingJob?.cancel(); pingJob = null
        runCatching { socket?.close() }
        socket = null
        out = null
        transportId = null
        mediaSessionId = null
        pendingLoad = null
    }

    private fun sendLoad(mediaUrl: String, mimeType: String, title: String, artist: String, artworkUrl: String) {
        val tid = transportId ?: return
        val meta = JSONObject().put("metadataType", 3).put("title", title).put("artist", artist)
        if (artworkUrl.startsWith("http")) {
            meta.put("images", JSONArray().put(JSONObject().put("url", artworkUrl)))
        }
        val media = JSONObject()
            .put("contentId", mediaUrl)
            .put("contentType", mimeType.substringBefore(';').ifBlank { "audio/mp4" })
            .put("streamType", "BUFFERED")
            .put("metadata", meta)
        val payload = JSONObject()
            .put("type", "LOAD")
            .put("media", media)
            .put("autoplay", true)
            .put("requestId", reqId.getAndIncrement())
        sendMessage("sender-0", tid, NS_MEDIA, payload)
    }

    private fun readLoop(input: DataInputStream, device: CastDevice) {
        try {
            while (true) {
                val len = input.readInt()
                if (len <= 0 || len > 1_048_576) break
                val frame = ByteArray(len)
                input.readFully(frame)
                val (ns, jsonText) = decodeCastPayload(frame) ?: continue
                val obj = runCatching { JSONObject(jsonText) }.getOrNull() ?: continue
                val type = obj.optString("type")
                when {
                    ns == NS_HEARTBEAT && type == "PING" ->
                        sendMessage("sender-0", "receiver-0", NS_HEARTBEAT, JSONObject().put("type", "PONG"))
                    ns == NS_RECEIVER && type == "RECEIVER_STATUS" -> {
                        val apps = obj.optJSONObject("status")?.optJSONArray("applications")
                        if (apps != null && apps.length() > 0) {
                            val app = apps.optJSONObject(0)
                            if (app?.optString("appId") == DEFAULT_MEDIA_RECEIVER) {
                                val tid = app.optString("transportId")
                                if (tid.isNotBlank() && tid != transportId) {
                                    transportId = tid
                                    sendMessage("sender-0", tid, NS_CONN, JSONObject().put("type", "CONNECT"))
                                    pendingLoad?.invoke()
                                    pendingLoad = null
                                }
                            }
                        }
                    }
                    ns == NS_MEDIA && type == "MEDIA_STATUS" -> {
                        val st = obj.optJSONArray("status")?.optJSONObject(0) ?: continue
                        mediaSessionId = st.optInt("mediaSessionId", mediaSessionId ?: 0).takeIf { it > 0 }
                        val ps = st.optString("playerState")
                        _state.value = _state.value.copy(
                            connected = true,
                            device = device,
                            isPlaying = ps == "PLAYING" || ps == "BUFFERING",
                            status = ps.ifBlank { "Connected" },
                        )
                    }
                }
            }
        } catch (_: Exception) {
        } finally {
            disconnectInternal()
            _state.value = CastState()
        }
    }

    private fun sendMessage(src: String, dst: String, namespace: String, json: JSONObject) {
        val output = out ?: return
        val pb = encodeCastMessage(src, dst, namespace, json.toString())
        val frame = ByteBuffer.allocate(4 + pb.size).putInt(pb.size).put(pb).array()
        synchronized(writeLock) {
            runCatching { output.write(frame); output.flush() }
        }
    }

    // Minimal Cast V2 protobuf encoder (CastMessage)
    private fun encodeCastMessage(src: String, dst: String, ns: String, payloadUtf8: String): ByteArray {
        val b = ByteArrayOutputStream()
        writeVarintField(b, 1, 0) // protocol_version = CASTV2_1_0 (0)
        writeStringField(b, 2, src)
        writeStringField(b, 3, dst)
        writeStringField(b, 4, ns)
        writeVarintField(b, 5, 0) // payload_type = STRING (0)
        writeStringField(b, 6, payloadUtf8)
        return b.toByteArray()
    }

    private fun writeVarintField(out: ByteArrayOutputStream, field: Int, value: Int) {
        out.write(field shl 3)
        var v = value
        while (v >= 0x80) {
            out.write((v and 0x7F) or 0x80)
            v = v ushr 7
        }
        out.write(v)
    }

    private fun writeStringField(out: ByteArrayOutputStream, field: Int, s: String) {
        val bytes = s.toByteArray(Charsets.UTF_8)
        out.write((field shl 3) or 2)
        var v = bytes.size
        while (v >= 0x80) {
            out.write((v and 0x7F) or 0x80)
            v = v ushr 7
        }
        out.write(v)
        out.write(bytes)
    }

    private fun decodeCastPayload(bytes: ByteArray): Pair<String, String>? {
        var i = 0
        var ns = ""
        var payload = ""
        fun readVarint(): Int {
            var res = 0; var shift = 0
            while (i < bytes.size) {
                val b = bytes[i++].toInt() and 0xFF
                res = res or ((b and 0x7F) shl shift)
                if ((b and 0x80) == 0) break
                shift += 7
            }
            return res
        }
        while (i < bytes.size) {
            val tag = readVarint()
            val field = tag ushr 3
            val wire = tag and 7
            when (wire) {
                0 -> readVarint()
                2 -> {
                    val len = readVarint()
                    if (i + len > bytes.size) return null
                    val str = String(bytes, i, len, Charsets.UTF_8)
                    i += len
                    if (field == 4) ns = str
                    else if (field == 6) payload = str
                }
                else -> return null
            }
        }
        return if (ns.isNotEmpty() && payload.isNotEmpty()) ns to payload else null
    }
}
