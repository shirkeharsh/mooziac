package app.mooziac.core.jam

import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.jamDisplayName
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.ConnectionPool
import okhttp3.Dns
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import timber.log.Timber
import java.net.Inet4Address
import java.net.InetAddress
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.TimeUnit

data class JamParticipant(
    val clientId: String,
    val displayName: String,
    val isHost: Boolean,
)

data class JamRoomSnapshot(
    val code: String = "",
    val version: Long = 0L,
    val isConnected: Boolean = false,
    val isConnecting: Boolean = false,
    val isPendingApproval: Boolean = false,
    val isHost: Boolean = false,
    val isLocked: Boolean = false,
    val queueOnly: Boolean = false,
    val isPlaying: Boolean = false,
    val anchorPositionSec: Double = 0.0,
    val anchorServerMs: Long = 0L,
    val playbackRate: Double = 1.0,
    val currentTrack: MooziacTrack? = null,
    val queue: List<MooziacTrack> = emptyList(),
    val participants: List<JamParticipant> = emptyList(),
    val pendingRequests: List<JamParticipant> = emptyList(),
    val clockOffsetMs: Long = 0L,
    val rttMs: Long = 0L,
    val error: String? = null,
) {
    val joined get() = isConnected && !isPendingApproval && !isConnecting && code.isNotBlank()
    val canControl get() = joined && (isHost || !queueOnly)

    // Membership, lock and moderation updates must not seek an already playing device.
    internal fun playbackChangedFrom(previous: JamRoomSnapshot): Boolean =
        !previous.joined || code != previous.code || isHost != previous.isHost ||
            currentTrack != previous.currentTrack || queue != previous.queue ||
            isPlaying != previous.isPlaying || anchorPositionSec != previous.anchorPositionSec ||
            anchorServerMs != previous.anchorServerMs || playbackRate != previous.playbackRate

    fun estimatedPositionMs(): Long {
        val nowServer = System.currentTimeMillis() + clockOffsetMs
        val posSec = if (isPlaying) {
            anchorPositionSec + ((nowServer - anchorServerMs).coerceAtLeast(0L) / 1000.0) * playbackRate
        } else {
            anchorPositionSec
        }
        return (posSec.coerceAtLeast(0.0) * 1000.0).toLong()
    }
}

sealed class JamEvent {
    data class ApplyRemoteState(val snapshot: JamRoomSnapshot, val force: Boolean = false) : JamEvent()
    data class PeerSkip(val code: String, val next: Boolean) : JamEvent()
    data class ReactionReceived(
        val emoji: String, val fromName: String, val kind: String, val fromClientId: String,
    ) : JamEvent()
    data class Kicked(val reason: String) : JamEvent()
}

internal fun reactionFrom(message: JsonObject): JamEvent.ReactionReceived {
    fun field(key: String) = (message[key] as? JsonPrimitive)?.contentOrNull.orEmpty().trim()
    val kind = field("kind").takeIf { it == "like" || it == "nudge" } ?: "emoji"
    return JamEvent.ReactionReceived(
        emoji = field("emoji").takeIf { it.isNotBlank() && it.length <= 16 }
            ?: if (kind == "nudge") "👋" else "❤️",
        fromName = field("fromName").take(32).ifBlank { "Listener" },
        kind = kind,
        fromClientId = field("fromClientId"),
    )
}

/**
 * Real-time Mac <-> Windows <-> Android Listen together client
 * wired to Mooziac's Cloudflare Durable Object (`https://mooziac.pages.dev/api/jam`)
 * with Cloudflare Anycast edge IP fallback for ISPs that reset direct TLS.
 */
class MooziacJamClient internal constructor(
    private val getHttp: () -> OkHttpClient,
    private val json: Json,
    private val baseUrl: String = DEFAULT_URL,
) {
    constructor(http: OkHttpClient, json: Json, baseUrl: String = DEFAULT_URL) : this({ http }, json, baseUrl)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val localClientId: String = UUID.randomUUID().toString()

    @Volatile private var socket: WebSocket? = null
    private var pingJob: Job? = null
    private var reconnectJob: Job? = null
    @Volatile private var syncPing: Long? = null
    @Volatile private var bestRttMs: Long = Long.MAX_VALUE
    private var displayName: String = ""
    private var intentionalDisconnect = false

    @Volatile
    private var winningTransportIndex: Int = 0

    private val _snapshot = MutableStateFlow(JamRoomSnapshot())
    val snapshot: StateFlow<JamRoomSnapshot> = _snapshot.asStateFlow()

    private val _events = MutableSharedFlow<JamEvent>(extraBufferCapacity = 32)
    val events: SharedFlow<JamEvent> = _events.asSharedFlow()

    private val transportClients: List<OkHttpClient> by lazy {
        val hosts = listOf(
            // 0: Direct IPv4 system DNS
            Dns { host ->
                val list = Dns.SYSTEM.lookup(host)
                val v4 = list.filterIsInstance<Inet4Address>()
                v4.ifEmpty { list }
            },
            // 1: Cloudflare Edge IP 1 (TLS SNI + Host still use mooziac.pages.dev)
            edgeDns(byteArrayOf(104, 21, 84, 76)),
            // 2: Cloudflare Edge IP 2
            edgeDns(byteArrayOf(172.toByte(), 67, 188.toByte(), 166.toByte())),
        )
        val http = getHttp()
        hosts.map { dnsImpl ->
            http.newBuilder()
                .dns(dnsImpl)
                .connectionPool(ConnectionPool(2, 30, TimeUnit.SECONDS))
                .connectTimeout(6, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .pingInterval(15, TimeUnit.SECONDS)
                .build()
        }
    }

    internal fun startNotifications(context: android.content.Context) {
        observeRequests(context.applicationContext, scope)
    }

    private fun edgeDns(ipBytes: ByteArray): Dns = Dns { hostname ->
        listOf(InetAddress.getByAddress(hostname, ipBytes))
    }

    private fun prepareDisplayName(userName: String): Boolean {
        val name = jamDisplayName(userName)
        if (name.isEmpty()) {
            _snapshot.value = _snapshot.value.copy(error = "Enter a display name to use Lounge.")
            return false
        }
        displayName = name
        return true
    }

    fun createRoom(userName: String, initialTrack: MooziacTrack? = null, positionSec: Double = 0.0, isPlaying: Boolean = false) {
        if (!prepareDisplayName(userName)) return
        intentionalDisconnect = false
        reconnectJob?.cancel()
        _snapshot.value = JamRoomSnapshot(isConnecting = true)

        scope.launch {
            var code: String? = null
            var lastErr: String? = null
            val order = transportTryOrder()

            for (idx in order) {
                val res = withContext(Dispatchers.IO) {
                    runCatching {
                        val createBody = buildJsonObject {
                            put("hostClientId", localClientId)
                            put("hostName", displayName)
                            put("isPlaying", isPlaying && initialTrack != null)
                            put("positionSec", positionSec.coerceAtLeast(0.0))
                            if (initialTrack != null) {
                                put("currentTrack", trackJson(initialTrack))
                            }
                        }.toString()
                        val req = Request.Builder()
                            .url("$baseUrl/rooms")
                            .post(createBody.toRequestBody("application/json; charset=utf-8".toMediaType()))
                            .build()
                        transportClients[idx].newCall(req).execute().use { r ->
                            if (!r.isSuccessful) error("HTTP ${r.code}")
                            json.parseToJsonElement(r.body.string())
                                .jsonObject["code"]?.jsonPrimitive?.content
                        }
                    }
                }
                val parsed = res.getOrNull()
                if (!parsed.isNullOrBlank()) {
                    winningTransportIndex = idx
                    code = parsed
                    break
                } else {
                    lastErr = res.exceptionOrNull()?.message ?: "Connection failed"
                    Timber.tag(TAG).w("Jam createRoom transport %d failed: %s", idx, lastErr)
                }
            }

            if (code.isNullOrBlank()) {
                _snapshot.value = JamRoomSnapshot(error = "Could not start a Lounge ($lastErr)")
                return@launch
            }
            connectWebSocket(code, initialTrack, positionSec, isPlaying, transportOrder = transportTryOrder(), attemptPos = 0)
        }
    }

    fun joinRoom(roomCode: String, userName: String) {
        val clean = roomCode.trim().uppercase().replace(Regex("[^A-Z0-9]"), "")
        if (clean.length < 4) {
            _snapshot.value = _snapshot.value.copy(error = "Invalid Lounge code")
            return
        }
        if (!prepareDisplayName(userName)) return
        intentionalDisconnect = false
        reconnectJob?.cancel()
        connectWebSocket(clean, initialTrack = null, positionSec = 0.0, isPlaying = false, transportOrder = transportTryOrder(), attemptPos = 0)
    }

    private fun transportTryOrder(): List<Int> {
        val primary = winningTransportIndex.coerceIn(0, transportClients.lastIndex)
        return (listOf(primary) + transportClients.indices.filter { it != primary })
    }

    private fun connectWebSocket(
        roomCode: String,
        initialTrack: MooziacTrack?,
        positionSec: Double,
        isPlaying: Boolean,
        transportOrder: List<Int>,
        attemptPos: Int,
        reconnectCount: Int = 0,
    ) {
        closeSocketOnly()
        bestRttMs = Long.MAX_VALUE
        syncPing = null
        _snapshot.value = JamRoomSnapshot(code = roomCode, isConnecting = true)

        val transportIdx = transportOrder.getOrElse(attemptPos) { 0 }
        val encodedName = URLEncoder.encode(displayName, "UTF-8")
        val encodedCid = runCatching { URLEncoder.encode(localClientId, "UTF-8") }.getOrDefault(localClientId)
        val wsUrl = baseUrl
            .replace("https://", "wss://")
            .replace("http://", "ws://")
            .trimEnd('/') + "/ws/$roomCode?clientId=$encodedCid&name=$encodedName"

        val client = transportClients[transportIdx]
        var opened = false

        lateinit var newSocket: WebSocket
        newSocket = client.newWebSocket(Request.Builder().url(wsUrl).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (socket !== webSocket) return
                opened = true
                winningTransportIndex = transportIdx
                Timber.tag(TAG).d("Jam WS connected via transport %d to room %s", transportIdx, roomCode)

                val hello = buildJsonObject {
                    put("type", "hello")
                    put("clientId", localClientId)
                    put("displayName", displayName)
                    put("positionSec", positionSec.coerceAtLeast(0.0))
                    put("isPlaying", isPlaying)
                    if (initialTrack != null) {
                        put("initialTrack", trackJson(initialTrack))
                    }
                }.toString()
                webSocket.send(hello)
                sendPing()
                startPingLoop()
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (socket !== webSocket) return
                handleMessage(text)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (socket !== webSocket) return
                pingJob?.cancel()
                if (!intentionalDisconnect && code != 1000 && reconnectCount < 4) {
                    scheduleReconnect(roomCode, reconnectCount)
                } else {
                    _snapshot.value = _snapshot.value.copy(isConnected = false, isConnecting = false)
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (socket !== webSocket) return
                pingJob?.cancel()
                if (intentionalDisconnect) return

                Timber.tag(TAG).w("Jam WS failure (transport=%d, opened=%s): %s", transportIdx, opened, t.message)
                // If handshake/TLS reset before opening, rotate immediately to the next Cloudflare Edge IP!
                if (!opened && attemptPos + 1 < transportOrder.size) {
                    connectWebSocket(
                        roomCode = roomCode,
                        initialTrack = initialTrack,
                        positionSec = positionSec,
                        isPlaying = isPlaying,
                        transportOrder = transportOrder,
                        attemptPos = attemptPos + 1,
                        reconnectCount = reconnectCount,
                    )
                    return
                }

                if (opened && reconnectCount < 5) {
                    scheduleReconnect(roomCode, reconnectCount)
                    return
                }

                _snapshot.value = _snapshot.value.copy(
                    isConnected = false,
                    isConnecting = false,
                    error = t.message ?: "Connection failed",
                )
            }
        })
        socket = newSocket
    }

    private fun scheduleReconnect(roomCode: String, currentAttempt: Int) {
        reconnectJob?.cancel()
        _snapshot.value = _snapshot.value.copy(isConnected = false, isConnecting = true, error = null)
        reconnectJob = scope.launch {
            delay(1_200L * (currentAttempt + 1))
            if (!intentionalDisconnect) {
                connectWebSocket(
                    roomCode = roomCode,
                    initialTrack = null,
                    positionSec = 0.0,
                    isPlaying = false,
                    transportOrder = transportTryOrder(),
                    attemptPos = 0,
                    reconnectCount = currentAttempt + 1,
                )
            }
        }
    }

    fun setLocked(locked: Boolean) = hostSetting("setLocked", "isLocked", locked)
    fun setQueueOnly(enabled: Boolean) = hostSetting("setQueueOnly", "queueOnly", enabled)

    private fun hostSetting(type: String, field: String, enabled: Boolean) {
        val room = snapshot.value
        if (!room.joined || !room.isHost) return
        sendJson(buildJsonObject {
            put("type", type)
            put("clientId", localClientId)
            put(field, enabled)
        }.toString())
    }

    fun skip(next: Boolean) {
        if (!snapshot.value.canControl) return
        sendJson(buildJsonObject {
            put("type", if (next) "skipNext" else "skipPrevious")
            put("clientId", localClientId)
        }.toString())
    }

    fun playQueueIndex(index: Int, id: String) {
        val room = snapshot.value
        if (!room.canControl || room.queue.getOrNull(index)?.id != id) return
        sendJson(buildJsonObject {
            put("type", "playQueueIndex")
            put("clientId", localClientId)
            put("index", index)
        }.toString())
    }

    fun syncNow() {
        val room = snapshot.value
        if (!room.joined) return
        _events.tryEmit(JamEvent.ApplyRemoteState(room, force = true))
        val now = System.currentTimeMillis()
        syncPing = now
        sendPing(now)
    }

    fun publishTrack(track: MooziacTrack, positionSec: Double = 0.0, isPlaying: Boolean = true) {
        if (!snapshot.value.canControl || track.isLocal) return
        sendJson(
            buildJsonObject {
                put("type", "setTrack")
                put("clientId", localClientId)
                put("positionSec", positionSec)
                put("isPlaying", isPlaying)
                put("track", trackJson(track))
            }.toString(),
        )
    }

    fun publishPlay(positionSec: Double) = sendControl("play", positionSec)
    fun publishPause(positionSec: Double) = sendControl("pause", positionSec)
    fun publishSeek(positionSec: Double) = sendControl("seek", positionSec)

    fun enqueue(track: MooziacTrack, playNext: Boolean = false) {
        if (!snapshot.value.joined || track.isLocal) return
        sendJson(
            buildJsonObject {
                put("type", "enqueue")
                put("clientId", localClientId)
                put("playNext", playNext && snapshot.value.canControl)
                put("track", trackJson(track))
            }.toString(),
        )
    }

    fun voteSkip() {
        sendJson(buildJsonObject { put("type", "voteSkip"); put("clientId", localClientId) }.toString())
    }

    fun sendReaction(emoji: String) {
        if (!_snapshot.value.isConnected || emoji.isBlank()) return
        // The relay also echoes to the sender. All clients animate the same event once.
        sendJson(
            buildJsonObject {
                put("type", "reaction")
                put("clientId", localClientId)
                put("displayName", displayName)
                put("emoji", emoji)
                put("kind", when (emoji) { "❤️" -> "like"; "👋" -> "nudge"; else -> "emoji" })
            }.toString(),
        )
    }

    fun approveGuest(targetClientId: String) = sendModeration("approve", targetClientId)
    fun denyGuest(targetClientId: String) = sendModeration("deny", targetClientId)
    fun kickGuest(targetClientId: String) = sendModeration("kick", targetClientId)

    private fun closeSocketOnly() {
        pingJob?.cancel()
        pingJob = null
        val prev = socket
        socket = null
        prev?.close(1000, "Reconnect")
    }

    fun disconnect(resetState: Boolean = true) {
        intentionalDisconnect = resetState
        reconnectJob?.cancel()
        reconnectJob = null
        pingJob?.cancel()
        pingJob = null
        val prev = socket
        socket = null
        prev?.close(1000, "Left room")
        if (resetState) _snapshot.value = JamRoomSnapshot()
    }

    private fun startPingLoop() {
        pingJob?.cancel()
        pingJob = scope.launch {
            while (isActive) {
                delay(15_000L)
                sendPing()
            }
        }
    }

    private fun sendPing(time: Long = System.currentTimeMillis()) {
        sendJson(buildJsonObject { put("type", "ping"); put("t0", time) }.toString())
    }

    private fun sendControl(type: String, positionSec: Double) {
        if (!snapshot.value.canControl) return
        sendJson(
            buildJsonObject {
                put("type", type)
                put("clientId", localClientId)
                put("positionSec", positionSec)
            }.toString(),
        )
    }

    private fun sendModeration(type: String, targetId: String) {
        if (!snapshot.value.joined || !snapshot.value.isHost) return
        sendJson(
            buildJsonObject {
                put("type", type)
                put("clientId", localClientId)
                put("targetClientId", targetId)
            }.toString(),
        )
    }

    private fun sendJson(payload: String) {
        socket?.send(payload)
    }

    private fun trackJson(track: MooziacTrack) = buildJsonObject {
        put("videoId", track.id)
        put("title", track.title)
        put("artist", track.artist)
        put("artworkUrl", app.mooziac.core.data.ArtworkUrl.highRes(track.artworkUrl, track.id, 1080))
        put("duration", track.durationSec.toDouble())
        put("addedBy", displayName)
    }

    internal fun handleMessage(text: String) {
        val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return
        when (obj["type"]?.jsonPrimitive?.content) {
            "pong" -> {
                val t0 = obj["t0"]?.jsonPrimitive?.longOrNull ?: return
                val serverNow = obj["serverNowMs"]?.jsonPrimitive?.longOrNull ?: return
                val now = System.currentTimeMillis()
                val rtt = (now - t0).coerceAtLeast(0L)
                val current = _snapshot.value
                val sync = syncPing == t0
                if (rtt <= bestRttMs || sync) {
                    bestRttMs = rtt
                    val offset = (serverNow + rtt / 2L) - now
                    _snapshot.value = current.copy(clockOffsetMs = offset, rttMs = rtt)
                    if (sync) {
                        syncPing = null
                        _events.tryEmit(JamEvent.ApplyRemoteState(snapshot.value))
                    }
                } else {
                    _snapshot.value = current.copy(rttMs = rtt)
                }
            }
            "peerCommand" -> {
                val room = snapshot.value
                val command = obj["command"]?.jsonPrimitive?.contentOrNull
                if (room.joined && room.isHost && (command == "next" || command == "previous")) {
                    _events.tryEmit(JamEvent.PeerSkip(room.code, command == "next"))
                }
            }
            "pending" -> {
                _snapshot.value = _snapshot.value.copy(isConnecting = false, isPendingApproval = true)
            }
            "kicked" -> {
                val reason = obj["reason"]?.jsonPrimitive?.content ?: "Removed from Lounge"
                disconnect(resetState = true)
                _snapshot.value = JamRoomSnapshot(error = reason)
                _events.tryEmit(JamEvent.Kicked(reason))
            }
            "reaction" -> _events.tryEmit(reactionFrom(obj))
            "roomState" -> {
                val s = obj["state"]?.jsonObject ?: return
                val participants = s["participants"]?.jsonArray?.mapNotNull { el ->
                    val u = el.jsonObject
                    JamParticipant(
                        clientId = u["clientId"]?.jsonPrimitive?.content ?: return@mapNotNull null,
                        displayName = u["displayName"]?.jsonPrimitive?.content ?: "Listener",
                        isHost = u["isHost"]?.jsonPrimitive?.booleanOrNull ?: false,
                    )
                }.orEmpty()

                val pending = s["pendingRequests"]?.jsonArray?.mapNotNull { el ->
                    val u = el.jsonObject
                    JamParticipant(
                        clientId = u["clientId"]?.jsonPrimitive?.content ?: return@mapNotNull null,
                        displayName = u["displayName"]?.jsonPrimitive?.content ?: "Listener",
                        isHost = false,
                    )
                }.orEmpty()

                fun parseTrack(el: kotlinx.serialization.json.JsonElement?): MooziacTrack? {
                    val t = el as? kotlinx.serialization.json.JsonObject ?: return null
                    val vid = t["videoId"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() } ?: return null
                    return MooziacTrack(
                        id = vid,
                        title = t["title"]?.jsonPrimitive?.content ?: "Untitled",
                        artist = t["artist"]?.jsonPrimitive?.content.orEmpty(),
                        artworkUrl = app.mooziac.core.data.ArtworkUrl.highRes(t["artworkUrl"]?.jsonPrimitive?.content, vid, 1080),
                        durationSec = (t["duration"]?.jsonPrimitive?.doubleOrNull ?: 0.0).toInt(),
                    )
                }

                val previous = _snapshot.value
                val snap = previous.copy(
                    code = s["code"]?.jsonPrimitive?.content ?: previous.code,
                    version = s["version"]?.jsonPrimitive?.longOrNull ?: 0L,
                    isConnected = true,
                    isConnecting = false,
                    isPendingApproval = false,
                    isLocked = s["isLocked"]?.jsonPrimitive?.booleanOrNull ?: false,
                    queueOnly = s["queueOnly"]?.jsonPrimitive?.booleanOrNull ?: false,
                    isHost = participants.any { it.clientId == localClientId && it.isHost },
                    isPlaying = s["isPlaying"]?.jsonPrimitive?.booleanOrNull ?: false,
                    anchorPositionSec = s["anchorPositionSec"]?.jsonPrimitive?.doubleOrNull ?: 0.0,
                    anchorServerMs = s["anchorServerMs"]?.jsonPrimitive?.longOrNull ?: System.currentTimeMillis(),
                    playbackRate = s["playbackRate"]?.jsonPrimitive?.doubleOrNull ?: 1.0,
                    currentTrack = parseTrack(s["currentTrack"]),
                    queue = s["queue"]?.jsonArray?.mapNotNull { parseTrack(it) }.orEmpty(),
                    participants = participants,
                    pendingRequests = pending.distinctBy { it.clientId },
                    error = null,
                )
                _snapshot.value = snap
                if (snap.playbackChangedFrom(previous)) _events.tryEmit(JamEvent.ApplyRemoteState(snap))
            }
        }
    }

    private companion object {
        const val DEFAULT_URL = "https://mooziac.pages.dev/api/jam"
        const val TAG = "MooziacJam"
    }
}
