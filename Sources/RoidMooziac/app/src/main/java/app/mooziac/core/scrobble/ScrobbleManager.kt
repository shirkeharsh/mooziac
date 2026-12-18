package app.mooziac.core.scrobble

import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacPreferences
import app.mooziac.core.data.MooziacTrack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.FormBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Reuses Mooziac's serverless Last.fm proxy (`https://mooziac.pages.dev/api/lastfm`)
 * and direct ListenBrainz v1 API (`https://api.listenbrainz.org/1`).
 */
class ScrobbleManager(
    private val http: OkHttpClient,
    private val json: Json,
    private val prefs: MooziacPreferences,
    private val db: MooziacDatabase,
) {
    private val lastFmProxy = "https://mooziac.pages.dev/api/lastfm"
    private val listenBrainzBase = "https://api.listenbrainz.org/1"
    private val jsonMedia = "application/json; charset=utf-8".toMediaType()
    private val ua = "Mooziac-Android/2.0.0 (https://github.com/shirkeharsh/mooziac)"

    suspend fun getLastFmAuthTokenAndUrl(): Pair<String, String>? = withContext(Dispatchers.IO) {
        val req = Request.Builder()
            .url("$lastFmProxy?method=auth.getToken&format=json")
            .header("User-Agent", ua)
            .build()
        val token = runCatching {
            http.newCall(req).execute().use { res ->
                json.parseToJsonElement(res.body?.string().orEmpty()).jsonObject["token"]?.jsonPrimitive?.content
            }
        }.getOrNull() ?: return@withContext null
        token to "$lastFmProxy?action=auth&token=$token"
    }

    suspend fun completeLastFmSession(token: String): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val req = Request.Builder()
                .url("$lastFmProxy?method=auth.getSession&token=$token&format=json")
                .header("User-Agent", ua)
                .build()
            val obj = http.newCall(req).execute().use { res ->
                json.parseToJsonElement(res.body?.string().orEmpty()).jsonObject
            }
            val session = obj["session"]?.jsonObject ?: error("Authorization pending or failed")
            val name = session["name"]?.jsonPrimitive?.content ?: error("Missing username")
            val sk = session["key"]?.jsonPrimitive?.content ?: error("Missing session key")
            prefs.lastFmSessionKey = sk
            prefs.setLastFm(enabled = true, username = name)
            name
        }
    }

    suspend fun validateListenBrainzToken(token: String): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val req = Request.Builder()
                .url("$listenBrainzBase/validate-token")
                .header("Authorization", "Token $token")
                .header("User-Agent", ua)
                .build()
            val obj = http.newCall(req).execute().use { res ->
                json.parseToJsonElement(res.body?.string().orEmpty()).jsonObject
            }
            if (obj["valid"]?.jsonPrimitive?.booleanOrNull != true) error("Invalid ListenBrainz token")
            val user = obj["user_name"]?.jsonPrimitive?.content ?: "Connected"
            prefs.listenBrainzToken = token
            prefs.setListenBrainzEnabled(true)
            user
        }
    }

    suspend fun sendNowPlaying(track: MooziacTrack, lastFmOn: Boolean, lbOn: Boolean) {
        if (lastFmOn) {
            prefs.lastFmSessionKey?.takeIf { it.isNotBlank() }?.let { sk ->
                postLastFm(
                    sk = sk,
                    method = "track.updateNowPlaying",
                    track = track,
                    startedAt = System.currentTimeMillis() / 1000L,
                )
            }
        }
        if (lbOn) {
            prefs.listenBrainzToken?.takeIf { it.isNotBlank() }?.let { token ->
                postListenBrainz(token, track, "playing_now", 0L)
            }
        }
    }

    suspend fun scrobbleTrack(track: MooziacTrack, startedAtSec: Long, lastFmOn: Boolean, lbOn: Boolean) {
        if (lastFmOn) {
            val sk = prefs.lastFmSessionKey
            if (!sk.isNullOrBlank()) {
                val ok = postLastFm(sk, "track.scrobble", track, startedAtSec)
                if (!ok) db.queuePendingScrobble("lastfm", track.artist, track.title, track.album, track.durationSec, startedAtSec)
            }
        }
        if (lbOn) {
            val token = prefs.listenBrainzToken
            if (!token.isNullOrBlank()) {
                val ok = postListenBrainz(token, track, "single", startedAtSec)
                if (!ok) db.queuePendingScrobble("listenbrainz", track.artist, track.title, track.album, track.durationSec, startedAtSec)
            }
        }
    }

    private suspend fun postLastFm(sk: String, method: String, track: MooziacTrack, startedAt: Long): Boolean =
        withContext(Dispatchers.IO) {
            val form = FormBody.Builder()
                .add("method", method)
                .add("artist", track.artist)
                .add("track", track.title)
                .add("sk", sk)
                .add("format", "json")
                .apply {
                    if (track.album.isNotBlank()) add("album", track.album)
                    if (track.durationSec > 0) add("duration", track.durationSec.toString())
                    if (method == "track.scrobble") add("timestamp", startedAt.toString())
                }
                .build()

            val req = Request.Builder().url(lastFmProxy).header("User-Agent", ua).post(form).build()
            runCatching { http.newCall(req).execute().use { it.isSuccessful } }.getOrDefault(false)
        }

    private suspend fun postListenBrainz(token: String, track: MooziacTrack, type: String, startedAt: Long): Boolean =
        withContext(Dispatchers.IO) {
            val payload = buildJsonObject {
                put("listen_type", type)
                put("payload", buildJsonArray {
                    add(buildJsonObject {
                        if (type == "single") put("listened_at", startedAt)
                        put("track_metadata", buildJsonObject {
                            put("artist_name", track.artist)
                            put("track_name", track.title)
                            if (track.album.isNotBlank()) put("release_name", track.album)
                            put("additional_info", buildJsonObject {
                                put("media_player", "Mooziac")
                                put("submission_client", "Mooziac Android")
                                if (track.durationSec > 0) put("duration_ms", track.durationSec * 1000L)
                            })
                        })
                    })
                })
            }.toString().toRequestBody(jsonMedia)

            val req = Request.Builder()
                .url("$listenBrainzBase/submit-listens")
                .header("Authorization", "Token $token")
                .header("User-Agent", ua)
                .post(payload)
                .build()
            runCatching { http.newCall(req).execute().use { it.isSuccessful } }.getOrDefault(false)
        }
}
