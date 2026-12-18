package app.mooziac.core.discord

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/**
 * Lightweight Discord Gateway v10 RPC for Android using Mooziac's official Client ID.
 */
class DiscordPresenceClient(
    private val http: OkHttpClient,
    private val json: Json,
) {
    companion object {
        const val MOOZIAC_APP_ID = "1537169013174435870"
        private const val GATEWAY_URL = "wss://gateway.discord.gg/?v=10&encoding=json"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var socket: WebSocket? = null
    private var heartbeatJob: Job? = null
    private var lastSeq: Long? = null

    fun connect(token: String) {
        if (token.isBlank()) return
        disconnect()
        socket = http.newWebSocket(Request.Builder().url(GATEWAY_URL).build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return
                obj["s"]?.jsonPrimitive?.longOrNull?.let { lastSeq = it }
                when (obj["op"]?.jsonPrimitive?.intOrNull) {
                    10 -> {
                        val interval = obj["d"]?.jsonObject?.get("heartbeat_interval")?.jsonPrimitive?.longOrNull ?: 41_250L
                        startHeartbeat(interval)
                        sendIdentify(token)
                    }
                    7, 9 -> disconnect()
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                heartbeatJob?.cancel()
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                heartbeatJob?.cancel()
            }
        })
    }

    fun updatePresence(title: String, artist: String, isPlaying: Boolean, positionMs: Long, durationMs: Long) {
        if (!isPlaying) {
            clearPresence()
            return
        }
        val now = System.currentTimeMillis()
        val start = now - positionMs.coerceAtLeast(0L)
        val end = if (durationMs > positionMs) start + durationMs else null

        val payload = buildJsonObject {
            put("op", 3)
            put("d", buildJsonObject {
                put("since", start)
                put("status", "online")
                put("afk", false)
                put("activities", buildJsonArray {
                    add(buildJsonObject {
                        put("name", "Mooziac")
                        put("type", 2) // Listening
                        put("application_id", MOOZIAC_APP_ID)
                        put("details", title)
                        put("state", artist.ifBlank { "YouTube Music" })
                        put("timestamps", buildJsonObject {
                            put("start", start)
                            if (end != null) put("end", end)
                        })
                    })
                })
            })
        }.toString()
        socket?.send(payload)
    }

    fun clearPresence() {
        val payload = buildJsonObject {
            put("op", 3)
            put("d", buildJsonObject {
                put("since", 0)
                put("status", "online")
                put("afk", false)
                put("activities", buildJsonArray { })
            })
        }.toString()
        socket?.send(payload)
    }

    fun disconnect() {
        heartbeatJob?.cancel()
        heartbeatJob = null
        socket?.close(1000, "Disconnected")
        socket = null
    }

    private fun startHeartbeat(intervalMs: Long) {
        heartbeatJob?.cancel()
        heartbeatJob = scope.launch {
            while (isActive) {
                delay(intervalMs)
                socket?.send(buildJsonObject { put("op", 1); put("d", lastSeq) }.toString())
            }
        }
    }

    private fun sendIdentify(token: String) {
        socket?.send(
            buildJsonObject {
                put("op", 2)
                put("d", buildJsonObject {
                    put("token", token)
                    put("intents", 0)
                    put("properties", buildJsonObject {
                        put("os", "android")
                        put("browser", "Mooziac")
                        put("device", "Mooziac")
                    })
                })
            }.toString(),
        )
    }
}
