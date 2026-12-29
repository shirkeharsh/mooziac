package app.mooziac.core.stream

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import timber.log.Timber
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.abs

data class AudioAddon(
    val id: String = UUID.randomUUID().toString(),
    val name: String = "Custom Addon",
    val url: String,                 // Base URL (https://host) OR manifest URL (https://host/manifest.json)
    val resolveUrl: String = "",     // Resolved from manifest.json or "<baseUrl>/resolve"
    val healthUrl: String = "",      // Resolved from manifest.json or "<baseUrl>/health"
    val token: String = "",
    val authHeader: String = "",     // Optional custom header name (e.g. "X-API-Key"); blank = "Authorization: Bearer ..."
    val authQueryParam: String = "", // Optional query parameter name (e.g. "api_key"); blank = header auth
    val enabled: Boolean = true,
    val version: String = "",
    val description: String = "",
)

data class ExternalLosslessConfig(
    val enabled: Boolean = false,
    val baseUrl: String = "",
    val token: String = "",
)

data class ExternalLosslessResult(
    val url: String,
    val mimeType: String,
    val durationSec: Int,
    val sampleRateHz: Int?,
    val bitDepth: Int?,
    val bitrateKbps: Int?,
    val headers: Map<String, String>,
    val addonName: String = "",
    val addonId: String = "",
    val latencyMs: Int = 0,
    val fallbackReason: String? = null,
) {
    val codecShort: String
        get() = when {
            mimeType.contains("flac", ignoreCase = true) -> "FLAC"
            mimeType.contains("alac", ignoreCase = true) -> "ALAC"
            mimeType.contains("wav", ignoreCase = true) || mimeType.contains("x-wav", ignoreCase = true) -> "WAV"
            mimeType.contains("aiff", ignoreCase = true) -> "AIFF"
            mimeType.contains("opus", ignoreCase = true) || mimeType.contains("webm", ignoreCase = true) -> "Opus"
            mimeType.contains("aac", ignoreCase = true) || mimeType.contains("mp4", ignoreCase = true) || mimeType.contains("m4a", ignoreCase = true) -> "AAC"
            mimeType.contains("mp3", ignoreCase = true) || mimeType.contains("mpeg", ignoreCase = true) -> "MP3"
            else -> ""
        }

    val isLossless: Boolean
        get() = mimeType.contains("flac", true) ||
            mimeType.contains("alac", true) ||
            mimeType.contains("wav", true) ||
            mimeType.contains("aiff", true)

    val qualityScore: Double
        get() {
            val base = when {
                isLossless -> 10_000.0 + (bitDepth ?: 16) * 100.0 + (sampleRateHz ?: 44_100) / 100.0
                codecShort == "Opus" -> 1_010.0
                codecShort == "MP3" -> 950.0
                else -> 1_000.0
            }
            return base + (bitrateKbps ?: 0)
        }

    fun badgeLabel(): String {
        val parts = mutableListOf<String>()
        if (isLossless) {
            val hiRes = (bitDepth ?: 0) >= 24 || (sampleRateHz ?: 0) > 48_000
            parts.add(if (hiRes) "HI-RES LOSSLESS" else "LOSSLESS")
        }
        if (bitDepth != null && bitDepth > 0 && isLossless) parts.add("${bitDepth}-bit")
        if (sampleRateHz != null && sampleRateHz > 0) {
            val khz = sampleRateHz / 1000f
            val label = if (khz % 1f == 0f) "${khz.toInt()} kHz" else "%.1f kHz".format(khz)
            parts.add(label)
        }
        if (bitrateKbps != null && bitrateKbps > 0) {
            parts.add("$bitrateKbps kbps")
        }
        if (parts.isEmpty() && codecShort.isNotEmpty()) {
            parts.add(codecShort)
        } else if (!isLossless && codecShort.isNotEmpty() && bitrateKbps == null) {
            parts.add(codecShort)
        }
        return parts.joinToString(" · ").ifBlank { if (isLossless) "LOSSLESS" else "Audio" }
    }
}

/**
 * Multi-addon external lossless audio source manager (empty & disabled by default).
 *
 * Accepts ONLY safe, declarative JSON HTTP endpoints — never executes downloaded code:
 *   1. Manifest URL (e.g. https://my-server.example.com/manifest.json):
 *      { "name": "My Navidrome", "version": "1.0", "description": "...",
 *        "endpoints": { "resolve": "/resolve", "health": "/health" } }
 *   2. Direct Base URL (e.g. https://my-server.example.com or http://127.0.0.1:8765):
 *      Uses <baseUrl>/health and <baseUrl>/resolve automatically.
 *
 * Resolve contract:
 *   GET <resolveUrl>?title=...&artist=...&duration=...&videoId=...&quality=lossless
 *     -> { "url": "https://.../track.flac", "mimeType": "audio/flac", "durationSec": 214,
 *          "sampleRateHz": 96000, "bitDepth": 24, "bitrateKbps": 2300, "headers": {} }
 */
object ExternalAudioProvider {
    private const val PREFS_NAME = "external_lossless"
    private const val SECRET_PREFS_NAME = "external_lossless_secret"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_WIFI_ONLY = "wifi_only"
    private const val KEY_URL = "base_url"
    private const val KEY_TOKEN = "token"
    private const val KEY_ADDONS = "addons_json"
    private const val KEY_TOKENS_MAP = "addon_tokens_json"
    private const val KEY_PREFERRED_ADDON = "preferred_addon_id"
    private const val KEY_STRICT_MODE = "strict_addon_only"

    private const val COOLDOWN_MS = 45L * 1000L
    private const val TRUNCATED_TTL_MS = 60L * 60L * 1000L
    private const val PROBE_OFFSET = 4L * 1024L * 1024L
    private const val MAX_MISS_CACHE = 200

    data class AddonRuntimeStatus(
        val ok: Boolean,
        val message: String,
        val latencyMs: Int,
        val updatedAtMs: Long,
    )

    data class ResolveOutcome(
        val result: ExternalLosslessResult?,
        val fallbackReason: String?,
        val attemptSummary: String,
    )

    @Volatile
    private var cachedEnabled: Boolean? = null

    @Volatile
    private var cachedWifiOnly: Boolean? = null

    @Volatile
    private var cachedAddons: List<AudioAddon>? = null

    @Volatile
    private var cachedPreferredAddonId: String? = null

    @Volatile
    private var cachedStrictAddonOnly: Boolean? = null

    private val cooldownUntilByAddon = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private val runtimeStatusByAddon = java.util.concurrent.ConcurrentHashMap<String, AddonRuntimeStatus>()
    private val truncatedUntilByAddonTrack = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private val missCache: MutableSet<String> = java.util.Collections.synchronizedSet(
        java.util.LinkedHashSet<String>(),
    )

    fun runtimeStatus(addonId: String): AddonRuntimeStatus? = runtimeStatusByAddon[addonId]

    fun isTrackTruncated(addonId: String, videoId: String, nowMs: Long = System.currentTimeMillis()): Boolean {
        val key = "$addonId|$videoId"
        val until = truncatedUntilByAddonTrack[key] ?: return false
        if (nowMs >= until) {
            truncatedUntilByAddonTrack.remove(key)
            return false
        }
        return true
    }

    fun markStreamTruncated(
        addonId: String?,
        videoId: String,
        host: String,
        reason: String,
    ) {
        if (!addonId.isNullOrBlank()) {
            truncatedUntilByAddonTrack["$addonId|$videoId"] = System.currentTimeMillis() + TRUNCATED_TTL_MS
            runtimeStatusByAddon[addonId] = AddonRuntimeStatus(false, reason, 0, System.currentTimeMillis())
        }
        android.util.Log.w("MooziacAudio", "mark-truncated addon=$addonId id=$videoId host=$host reason=$reason")
    }

    /**
     * Quick 2-byte pre-flight Range probe at 4 MiB for lossless streams >= 40s.
     * Catches proxies/workers that ignore Range and cap responses to the first 4 MiB
     * BEFORE playback swaps off YouTube, preventing 24-second cut-offs and loops.
     */
    private fun verifyFullStream(
        httpClient: OkHttpClient,
        result: ExternalLosslessResult,
        durationSec: Int,
    ): Pair<Boolean, String> {
        if (!result.isLossless || durationSec in 1..39) return true to ""
        val probeClient = httpClient.newBuilder()
            .connectTimeout(4, TimeUnit.SECONDS)
            .readTimeout(4, TimeUnit.SECONDS)
            .callTimeout(5, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .protocols(listOf(okhttp3.Protocol.HTTP_1_1))
            .build()
        val reqB = Request.Builder()
            .url(result.url)
            .header("Accept-Encoding", "identity")
            .header("Range", "bytes=$PROBE_OFFSET-${PROBE_OFFSET + 1L}")
            .get()
        result.headers.forEach { (k, v) ->
            if (!k.equals("Range", ignoreCase = true) && !k.equals("Accept-Encoding", ignoreCase = true)) {
                reqB.header(k, v)
            }
        }
        return runCatching {
            probeClient.newCall(reqB.build()).execute().use { resp ->
                val code = resp.code
                val crange = resp.header("Content-Range")
                val clen = resp.header("Content-Length")?.toLongOrNull() ?: -1L
                val host = resp.request.url.host
                when (code) {
                    206 -> {
                        val match = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE).find(crange.orEmpty())
                        val start = match?.groupValues?.getOrNull(1)?.toLongOrNull() ?: -1L
                        val end = match?.groupValues?.getOrNull(2)?.toLongOrNull() ?: -1L
                        val total = match?.groupValues?.getOrNull(3)?.takeIf { it != "*" }?.toLongOrNull() ?: -1L
                        if (start in 0L until PROBE_OFFSET || (end in 0L until PROBE_OFFSET)) {
                            val totalMb = if (total > 0L) " of ${total / (1024 * 1024)} MB" else ""
                            val msg = "Server capped at ${((end + 1L).coerceAtLeast(PROBE_OFFSET)) / (1024 * 1024)} MB$totalMb (Range ignored)"
                            android.util.Log.w("MooziacAudio", "probe-rejected host=$host code=206 crange=$crange")
                            false to msg
                        } else {
                            android.util.Log.i("MooziacAudio", "probe-ok host=$host code=206 crange=$crange")
                            true to ""
                        }
                    }
                    416 -> {
                        val total = Regex("""bytes\s+\*/(\d+)""", RegexOption.IGNORE_CASE)
                            .find(crange.orEmpty())?.groupValues?.getOrNull(1)?.toLongOrNull() ?: -1L
                        if (total > PROBE_OFFSET) {
                            false to "Server rejected Range past 4 MB"
                        } else {
                            true to ""
                        }
                    }
                    200 -> {
                        if (clen in 1L..PROBE_OFFSET && durationSec >= 75) {
                            android.util.Log.w("MooziacAudio", "probe-rejected host=$host code=200 clen=$clen dur=$durationSec")
                            false to "Server capped stream at ${clen / (1024 * 1024)} MB"
                        } else {
                            true to ""
                        }
                    }
                    else -> true to ""
                }
            }
        }.getOrElse {
            // Do not falsely reject healthy hosts on transient probe timeouts.
            true to ""
        }
    }

    fun getPreferredAddonId(context: Context): String? {
        cachedPreferredAddonId?.let { return it.ifBlank { null } }
        val v = plainPrefs(context).getString(KEY_PREFERRED_ADDON, "") ?: ""
        cachedPreferredAddonId = v
        return v.ifBlank { null }
    }

    fun setPreferredAddonId(context: Context, addonId: String?) {
        val clean = addonId?.trim().orEmpty()
        plainPrefs(context).edit().putString(KEY_PREFERRED_ADDON, clean).apply()
        cachedPreferredAddonId = clean
    }

    fun isStrictAddonOnly(context: Context): Boolean {
        cachedStrictAddonOnly?.let { return it }
        val v = plainPrefs(context).getBoolean(KEY_STRICT_MODE, false)
        cachedStrictAddonOnly = v
        return v
    }

    fun setStrictAddonOnly(context: Context, strict: Boolean) {
        plainPrefs(context).edit().putBoolean(KEY_STRICT_MODE, strict).apply()
        cachedStrictAddonOnly = strict
    }

    private fun isCoolingDown(addonId: String, nowMs: Long = System.currentTimeMillis()): Boolean {
        val until = cooldownUntilByAddon[addonId] ?: return false
        if (nowMs >= until) {
            cooldownUntilByAddon.remove(addonId)
            return false
        }
        return true
    }

    private fun markAddonUnreachable(addon: AudioAddon, reason: String = "unreachable", latencyMs: Int = 0) {
        cooldownUntilByAddon[addon.id] = System.currentTimeMillis() + COOLDOWN_MS
        runtimeStatusByAddon[addon.id] = AddonRuntimeStatus(false, reason, latencyMs, System.currentTimeMillis())
        Timber.w("Addon %s unreachable (%s); pausing checks for 45s", addon.name, reason)
    }

    private fun markAddonStatus(addon: AudioAddon, ok: Boolean, message: String, latencyMs: Int) {
        if (ok) cooldownUntilByAddon.remove(addon.id)
        runtimeStatusByAddon[addon.id] = AddonRuntimeStatus(ok, message, latencyMs, System.currentTimeMillis())
    }

    private fun recordMiss(key: String) {
        synchronized(missCache) {
            if (missCache.size >= MAX_MISS_CACHE) {
                val it = missCache.iterator()
                if (it.hasNext()) { it.next(); it.remove() }
            }
            missCache.add(key)
        }
    }

    fun hasAvailableAddon(context: Context): Boolean {
        if (!isEnabled(context)) return false
        val now = System.currentTimeMillis()
        return listAddons(context).any { it.enabled && !isCoolingDown(it.id, now) }
    }

    private fun plainPrefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun secretPrefs(context: Context): SharedPreferences {
        return runCatching {
            val key = MasterKey.Builder(context.applicationContext)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                context.applicationContext,
                SECRET_PREFS_NAME,
                key,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
            )
        }.getOrElse { plainPrefs(context) }
    }

    fun isEnabled(context: Context): Boolean {
        cachedEnabled?.let { return it }
        val value = plainPrefs(context).getBoolean(KEY_ENABLED, false)
        cachedEnabled = value
        return value
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        plainPrefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
        cachedEnabled = enabled
    }

    fun isWifiOnly(context: Context): Boolean {
        cachedWifiOnly?.let { return it }
        val value = plainPrefs(context).getBoolean(KEY_WIFI_ONLY, false)
        cachedWifiOnly = value
        return value
    }

    fun setWifiOnly(context: Context, wifiOnly: Boolean) {
        plainPrefs(context).edit().putBoolean(KEY_WIFI_ONLY, wifiOnly).apply()
        cachedWifiOnly = wifiOnly
    }

    fun isOnUnmeteredNetwork(context: Context): Boolean {
        val cm = context.getSystemService(android.net.ConnectivityManager::class.java) ?: return true
        val net = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(net) ?: return false
        return caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    fun listAddons(context: Context): List<AudioAddon> {
        cachedAddons?.let { return it }
        val p = plainPrefs(context)
        val tokensJson = runCatching { secretPrefs(context).getString(KEY_TOKENS_MAP, null) }.getOrNull()
        val tokenMap = mutableMapOf<String, String>()
        if (!tokensJson.isNullOrBlank()) {
            runCatching {
                val obj = JSONObject(tokensJson)
                obj.keys().forEach { k -> tokenMap[k] = obj.optString(k, "") }
            }
        }

        val raw = p.getString(KEY_ADDONS, null)
        val loaded = mutableListOf<AudioAddon>()
        if (!raw.isNullOrBlank()) {
            runCatching {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val id = o.optString("id").ifBlank { UUID.randomUUID().toString() }
                    val url = o.optString("url").trim()
                    if (url.isBlank()) continue
                    loaded.add(
                        AudioAddon(
                            id = id,
                            name = o.optString("name", "Custom Addon").ifBlank { "Custom Addon" },
                            url = url,
                            resolveUrl = o.optString("resolveUrl", ""),
                            healthUrl = o.optString("healthUrl", ""),
                            token = tokenMap[id] ?: "",
                            authHeader = o.optString("authHeader", ""),
                            authQueryParam = o.optString("authQueryParam", ""),
                            enabled = o.optBoolean("enabled", true),
                            version = o.optString("version", ""),
                            description = o.optString("description", ""),
                        ),
                    )
                }
            }
        } else {
            // Migrate any previously saved single Provider URL into the addon list automatically.
            val legacyUrl = p.getString(KEY_URL, "")?.trim()?.trimEnd('/') ?: ""
            if (legacyUrl.isNotBlank()) {
                val legacyToken = runCatching { secretPrefs(context).getString(KEY_TOKEN, "") ?: "" }.getOrDefault("")
                val (resUrl, hUrl) = deriveDefaultEndpoints(legacyUrl)
                val migrated = AudioAddon(
                    name = "Local / Legacy Source",
                    url = legacyUrl,
                    resolveUrl = resUrl,
                    healthUrl = hUrl,
                    token = legacyToken,
                    enabled = true,
                )
                loaded.add(migrated)
                saveAddons(context, loaded)
            }
        }

        cachedAddons = loaded
        return loaded
    }

    fun saveAddons(context: Context, addons: List<AudioAddon>) {
        val arr = JSONArray()
        val tokens = JSONObject()
        addons.forEach { a ->
            arr.put(
                JSONObject()
                    .put("id", a.id)
                    .put("name", a.name)
                    .put("url", a.url)
                    .put("resolveUrl", a.resolveUrl)
                    .put("healthUrl", a.healthUrl)
                    .put("authHeader", a.authHeader)
                    .put("authQueryParam", a.authQueryParam)
                    .put("enabled", a.enabled)
                    .put("version", a.version)
                    .put("description", a.description),
            )
            if (a.token.isNotBlank()) tokens.put(a.id, a.token)
        }
        plainPrefs(context).edit().putString(KEY_ADDONS, arr.toString()).apply()
        runCatching { secretPrefs(context).edit().putString(KEY_TOKENS_MAP, tokens.toString()).apply() }
        cachedAddons = addons.toList()
        cooldownUntilByAddon.clear()
        synchronized(missCache) { missCache.clear() }
    }

    // Backwards-compatible helpers for existing callers
    fun load(context: Context): ExternalLosslessConfig {
        val first = listAddons(context).firstOrNull { it.enabled }
        return ExternalLosslessConfig(
            enabled = isEnabled(context),
            baseUrl = first?.url ?: "",
            token = first?.token ?: "",
        )
    }

    /** Only allow HTTPS for remote servers, plus localhost/127.0.0.1 for local adb-reverse testing. */
    fun isAllowedUrl(rawUrl: String): Boolean {
        val parsed = rawUrl.toHttpUrlOrNull() ?: return false
        if (parsed.scheme.equals("https", ignoreCase = true)) return true
        if (parsed.scheme.equals("http", ignoreCase = true)) {
            val h = parsed.host.lowercase()
            return h == "127.0.0.1" || h == "localhost"
        }
        return false
    }

    private fun deriveBaseFromUrl(rawUrl: String): String {
        val clean = rawUrl.trim().trimEnd('/')
        return if (clean.lowercase().endsWith("/manifest.json")) {
            clean.dropLast("/manifest.json".length)
        } else clean
    }

    private fun deriveDefaultEndpoints(rawUrl: String): Pair<String, String> {
        val base = deriveBaseFromUrl(rawUrl)
        return "$base/resolve" to "$base/health"
    }

    private fun isMuzo(rawUrl: String): Boolean =
        rawUrl.toHttpUrlOrNull()?.host?.equals("data.kouzu.in", ignoreCase = true) == true

    private fun extractEmbeddedAddonKey(rawUrl: String): String? {
        Regex("(muzo|mz)_live_[A-Za-z0-9_-]+").find(rawUrl)?.value?.let { return it }
        val match = Regex("/(?:addon|a)/([^/?#]+)").find(rawUrl) ?: return null
        val candidate = match.groupValues[1].trim()
        return candidate.takeIf { it.length >= 8 && !it.equals("manifest.json", ignoreCase = true) }
    }

    private fun resolveMuzo(
        addon: AudioAddon,
        client: OkHttpClient,
        videoId: String,
        durationSec: Int,
    ): Pair<ExternalLosslessResult?, String> {
        val key = addon.token.trim().ifBlank { extractEmbeddedAddonKey(addon.url).orEmpty() }
        if (key.isBlank()) return null to "missing API key (use muzo_live_… in token)"
        if (videoId.isBlank()) return null to "no YouTube ID"
        val endpoint = "https://data.kouzu.in/api/v1/stream/lossless?id=$videoId"
        val req = Request.Builder()
            .url(endpoint)
            .header("X-API-Key", key)
            .header("User-Agent", "Mooziac/1.0")
            .get()
            .build()
        val startNs = System.nanoTime()
        return runCatching {
            client.newCall(req).execute().use { resp ->
                val ms = ((System.nanoTime() - startNs) / 1_000_000L).toInt()
                val body = resp.body.string()
                if (!resp.isSuccessful) {
                    val msg = when (resp.code) {
                        401, 403 -> "key missing or wrong (HTTP ${resp.code})"
                        429 -> "daily quota hit (HTTP 429)"
                        404 -> "track not cached yet (HTTP 404)"
                        else -> "HTTP ${resp.code}"
                    }
                    if (resp.code == 429 || resp.code >= 500) markAddonUnreachable(addon, msg, ms)
                    else markAddonStatus(addon, false, msg, ms)
                    return@use null to msg
                }
                val outer = runCatching { JSONObject(body) }.getOrNull() ?: return@use null to "invalid JSON"
                val inner = outer.optJSONObject("data") ?: outer
                val directUrl = inner.optString("url", "").trim()
                    .ifBlank { inner.optString("losslessUrl", "").trim() }
                    .ifBlank { inner.optJSONArray("urls")?.optString(0, "")?.trim().orEmpty() }
                if (directUrl.isBlank() || !isAllowedUrl(directUrl)) return@use null to "no stream URL"
                val qStr = inner.optString("quality", "").lowercase()
                val fmtStr = inner.optString("format", "").lowercase()
                val isLossless = fmtStr == "flac" || fmtStr == "alac" || qStr.contains("lossless")
                val mime = if (isLossless) "audio/flac" else if (fmtStr == "mp3") "audio/mpeg" else "audio/mp4"
                val explicitKbps = inner.optInt("bitrateKbps", 0).takeIf { it > 0 } ?: inner.optInt("bitrate", 0).takeIf { it > 0 }
                val kbps = explicitKbps ?: if (!isLossless) 256 else null
                val bits = inner.optInt("bitDepth", 0).takeIf { it > 0 }
                    ?: if (qStr.contains("24")) 24 else if (isLossless) 16 else null
                val sr = inner.optInt("sampleRateHz", 0).takeIf { it > 0 } ?: inner.optInt("sampleRate", 0).takeIf { it > 0 }
                val dur = inner.optInt("durationSec", 0).takeIf { it > 0 } ?: inner.optInt("duration", durationSec)
                val result = ExternalLosslessResult(
                    url = directUrl,
                    mimeType = mime,
                    durationSec = dur,
                    sampleRateHz = sr,
                    bitDepth = bits,
                    bitrateKbps = kbps,
                    headers = mapOf("Authorization" to "Bearer $key", "User-Agent" to "Mooziac/1.0"),
                    addonName = addon.name,
                    addonId = addon.id,
                    latencyMs = ms,
                )
                markAddonStatus(addon, true, "OK · ${result.badgeLabel()}", ms)
                result to ""
            }
        }.getOrElse { err ->
            val ms = ((System.nanoTime() - startNs) / 1_000_000L).toInt()
            val msg = err.javaClass.simpleName + (err.message?.let { ": $it" } ?: "")
            markAddonUnreachable(addon, msg, ms)
            null to msg
        }
    }

    private fun parseStreamResponse(
        body: String,
        addon: AudioAddon,
        expectedDurationSec: Int,
    ): ExternalLosslessResult? {
        val json = runCatching { JSONObject(body) }.getOrNull() ?: return null
        if (json.has("available")) {
            val av = json.opt("available")
            if (av is Boolean && !av) return null
            if (av is JSONObject && av.has("lossless") && !av.optBoolean("lossless", true)) return null
        }

        val directUrl = json.optString("url", "").trim()
            .ifBlank { json.optString("losslessUrl", "").trim() }
            .ifBlank { json.optJSONArray("urls")?.optString(0, "")?.trim().orEmpty() }
            .ifBlank { json.optJSONArray("losslessUrls")?.optString(0, "")?.trim().orEmpty() }
        if (directUrl.isBlank() || !isAllowedUrl(directUrl)) return null

        val respDur = json.optInt("durationSec", 0).takeIf { it > 0 }
            ?: json.optInt("duration", 0)
        if (expectedDurationSec > 0 && respDur > 0 && abs(respDur - expectedDurationSec) > 5) {
            Timber.d("Addon %s duration mismatch: expected=%d got=%d", addon.name, expectedDurationSec, respDur)
            return null
        }

        val formatHint = json.optString("format", "").trim().lowercase()
        val mime = json.optString("mimeType", "").trim().ifBlank {
            when (formatHint) {
                "flac" -> "audio/flac"
                "alac" -> "audio/alac"
                "wav" -> "audio/wav"
                "aiff" -> "audio/aiff"
                "mp3" -> "audio/mpeg"
                "m4a", "aac" -> "audio/mp4"
                "ogg", "opus" -> "audio/ogg"
                else -> "audio/flac"
            }
        }

        val headersObj = json.optJSONObject("headers")
        val needsAuth = json.optBoolean("authRequired", false)
        val effectiveToken = addon.token.trim().ifBlank {
            if (needsAuth) extractEmbeddedAddonKey(addon.url).orEmpty() else ""
        }
        val headers = buildMap {
            headersObj?.keys()?.forEach { key ->
                val value = headersObj.optString(key, "")
                if (value.isNotBlank()) put(key, value)
            }
            if (effectiveToken.isNotBlank() && (addon.authQueryParam.isBlank() || addon.authHeader.isNotBlank())) {
                resolveHeaderPair(effectiveToken, addon.authHeader)?.let { (k, v) ->
                    if (!containsKey(k)) put(k, v)
                }
            }
        }

        val sampleRate = json.optInt("sampleRateHz", 0).takeIf { it > 0 }
            ?: json.optInt("sampleRate", 0).takeIf { it > 0 }
        val bitDepth = json.optInt("bitDepth", 0).takeIf { it > 0 }
        val bitrateKbps = json.optInt("bitrateKbps", 0).takeIf { it > 0 }
            ?: json.optInt("bitrate", 0).takeIf { it > 0 }

        return ExternalLosslessResult(
            url = directUrl,
            mimeType = mime,
            durationSec = respDur,
            sampleRateHz = sampleRate,
            bitDepth = bitDepth,
            bitrateKbps = bitrateKbps,
            headers = headers,
            addonName = addon.name,
            addonId = addon.id,
        )
    }

    private fun resolveRelative(baseUrl: String, candidate: String): String {
        if (candidate.isBlank()) return ""
        val trimmed = candidate.trim()
        if (trimmed.startsWith("https://", true) || trimmed.startsWith("http://", true)) return trimmed
        val base = baseUrl.toHttpUrlOrNull() ?: return trimmed
        return base.resolve(trimmed)?.toString() ?: trimmed
    }

    private fun resolveHeaderPair(token: String, authHeader: String): Pair<String, String>? {
        val cleanToken = token.trim()
        if (cleanToken.isBlank()) return null
        val hName = authHeader.trim().ifBlank { "Authorization" }
        val hValue = if (hName.equals("Authorization", ignoreCase = true) &&
            !cleanToken.startsWith("Bearer ", ignoreCase = true) &&
            !cleanToken.startsWith("Basic ", ignoreCase = true) &&
            !cleanToken.startsWith("Token ", ignoreCase = true)
        ) {
            "Bearer $cleanToken"
        } else {
            cleanToken
        }
        return hName to hValue
    }

    private fun applyAuth(
        reqBuilder: Request.Builder,
        baseUrl: String,
        token: String,
        authHeader: String,
        authQueryParam: String,
    ): Request.Builder {
        val cleanToken = token.trim()
        if (cleanToken.isBlank()) return reqBuilder.url(baseUrl)
        val qParam = authQueryParam.trim()
        val finalUrl = if (qParam.isNotBlank()) {
            baseUrl.toHttpUrlOrNull()?.newBuilder()?.setQueryParameter(qParam, cleanToken)?.build()?.toString() ?: baseUrl
        } else baseUrl
        reqBuilder.url(finalUrl)
        if (qParam.isBlank() || authHeader.isNotBlank()) {
            resolveHeaderPair(cleanToken, authHeader)?.let { (k, v) -> reqBuilder.header(k, v) }
        }
        return reqBuilder
    }

    /** Validates and hydrates an addon from either a manifest.json URL or a base URL (/health). */
    suspend fun inspectAddon(
        rawUrl: String,
        token: String,
        httpClient: OkHttpClient,
        authHeader: String = "",
        authQueryParam: String = "",
    ): Result<AudioAddon> = withContext(Dispatchers.IO) {
        val clean = rawUrl.trim().trimEnd('/')
        val cleanHeader = authHeader.trim()
        val cleanQuery = authQueryParam.trim()
        if (!isAllowedUrl(clean)) {
            return@withContext Result.failure(
                IllegalArgumentException("Use https:// (or http://127.0.0.1 for local ADB testing)"),
            )
        }
        if (isMuzo(clean)) {
            val effectiveKey = token.trim().ifBlank { extractEmbeddedAddonKey(clean).orEmpty() }
            if (effectiveKey.isBlank()) {
                return@withContext Result.failure(IllegalArgumentException("Muzo Data needs your muzo_live_ key in the token field"))
            }
            return@withContext Result.success(
                AudioAddon(
                    name = "Muzo Data",
                    url = clean,
                    resolveUrl = "https://data.kouzu.in/api/v1/stream/lossless",
                    healthUrl = clean,
                    token = effectiveKey,
                    authHeader = cleanHeader.ifBlank { "X-API-Key" },
                    authQueryParam = cleanQuery,
                    enabled = true,
                ),
            )
        }
        val effectiveToken = token.trim().ifBlank { extractEmbeddedAddonKey(clean).orEmpty() }
        val client = httpClient.newBuilder().callTimeout(6, TimeUnit.SECONDS).build()
        val isManifest = clean.lowercase().endsWith(".json")
        val manifestCandidate = if (isManifest) clean else "$clean/manifest.json"

        // 1. Try reading declarative JSON manifest first
        runCatching {
            val reqB = applyAuth(Request.Builder().get(), manifestCandidate, effectiveToken, cleanHeader, cleanQuery)
            client.newCall(reqB.build()).execute().use { resp ->
                if (resp.isSuccessful) {
                    val obj = JSONObject(resp.body.string())
                    val name = obj.optString("name", "").ifBlank { return@use null }
                    val version = obj.optString("version", "")
                    val desc = obj.optString("description", "")
                    val endpoints = obj.optJSONObject("endpoints")
                    val rawResolve = endpoints?.optString("resolve", "")
                        ?.ifBlank { obj.optString("resolveUrl", "") }
                        ?: obj.optString("resolveUrl", "")
                    val rawHealth = endpoints?.optString("health", "")
                        ?.ifBlank { obj.optString("healthUrl", "") }
                        ?: obj.optString("healthUrl", "")
                    val (defResolve, defHealth) = deriveDefaultEndpoints(manifestCandidate)
                    val resolveUrl = resolveRelative(manifestCandidate, rawResolve).ifBlank { defResolve }
                    val healthUrl = resolveRelative(manifestCandidate, rawHealth).ifBlank { defHealth }
                    if (!isAllowedUrl(resolveUrl)) error("Manifest resolveUrl must use HTTPS")
                    return@withContext Result.success(
                        AudioAddon(
                            name = name,
                            url = if (isManifest) clean else manifestCandidate,
                            resolveUrl = resolveUrl,
                            healthUrl = healthUrl,
                            token = token.trim(),
                            authHeader = cleanHeader,
                            authQueryParam = cleanQuery,
                            enabled = true,
                            version = version,
                            description = desc,
                        ),
                    )
                }
                null
            }
        }

        // 2. Fallback to simple base URL (/health + /resolve)
        val (defResolve, defHealth) = deriveDefaultEndpoints(clean)
        runCatching {
            val reqB = applyAuth(Request.Builder().get(), defHealth, token, cleanHeader, cleanQuery)
            client.newCall(reqB.build()).execute().use { resp ->
                if (!resp.isSuccessful) error("HTTP ${resp.code} from $defHealth")
                val obj = runCatching { JSONObject(resp.body.string()) }.getOrNull()
                val name = obj?.optString("name", "")?.ifBlank { null }
                    ?: (clean.toHttpUrlOrNull()?.host ?: "Custom Addon")
                AudioAddon(
                    name = name,
                    url = clean,
                    resolveUrl = defResolve,
                    healthUrl = defHealth,
                    token = token.trim(),
                    authHeader = cleanHeader,
                    authQueryParam = cleanQuery,
                    enabled = true,
                    version = obj?.optString("version", "") ?: "",
                )
            }
        }
    }

    suspend fun testAddon(addon: AudioAddon, httpClient: OkHttpClient): Result<Pair<Int, String>> =
        withContext(Dispatchers.IO) {
            val health = addon.healthUrl.ifBlank { deriveDefaultEndpoints(addon.url).second }
            val manifestFallback = if (addon.url.lowercase().endsWith(".json")) {
                addon.url
            } else {
                "${deriveBaseFromUrl(addon.url)}/manifest.json"
            }
            val candidates = listOf(health, manifestFallback).distinct().filter(::isAllowedUrl)
            if (candidates.isEmpty()) {
                return@withContext Result.failure(IllegalArgumentException("Only HTTPS (or 127.0.0.1) URLs allowed"))
            }
            val client = httpClient.newBuilder().callTimeout(5, TimeUnit.SECONDS).build()
            var lastError: Throwable? = null
            for (target in candidates) {
                val reqB = applyAuth(Request.Builder().get(), target, addon.token, addon.authHeader, addon.authQueryParam)
                val start = System.nanoTime()
                val res = runCatching {
                    client.newCall(reqB.build()).execute().use { resp ->
                        val ms = ((System.nanoTime() - start) / 1_000_000L).toInt()
                        if (!resp.isSuccessful) {
                            if (resp.code == 404 || resp.code == 405) return@use null
                            error("HTTP ${resp.code}")
                        }
                        val raw = resp.body.string()
                        if (raw.trimStart().startsWith("<")) return@use null
                        cooldownUntilByAddon.remove(addon.id)
                        val name = runCatching {
                            JSONObject(raw).optString("name", "").ifBlank { addon.name }
                        }.getOrDefault(addon.name)
                        ms to name
                    }
                }
                res.onSuccess { pair ->
                    if (pair != null) return@withContext Result.success(pair)
                    lastError = IllegalStateException("HTTP 404")
                }.onFailure { err ->
                    lastError = err
                }
            }
            Result.failure(lastError ?: IllegalStateException("Could not reach addon"))
        }

    /** Queries enabled addons (preferredAddonId first, then priority order) and returns detailed outcome + fallback reason. */
    suspend fun resolveWithOutcome(
        context: Context,
        httpClient: OkHttpClient,
        videoId: String,
        title: String,
        artist: String,
        durationSec: Int,
        preferredAddonId: String? = null,
    ): ResolveOutcome = withContext(Dispatchers.IO) {
        if (!isEnabled(context)) {
            return@withContext ResolveOutcome(null, "Addon sources disabled", "disabled")
        }
        if (isWifiOnly(context) && !isOnUnmeteredNetwork(context)) {
            return@withContext ResolveOutcome(null, "Wi-Fi only enabled", "wifi-only")
        }
        val enabledList = listAddons(context).filter { it.enabled }
        if (enabledList.isEmpty()) {
            return@withContext ResolveOutcome(null, "No enabled addons", "none")
        }

        val targetPref = preferredAddonId?.takeIf { it.isNotBlank() } ?: getPreferredAddonId(context)
        val orderedAddons = if (targetPref != null) {
            val preferred = enabledList.filter { it.id == targetPref }
            val rest = enabledList.filter { it.id != targetPref }
            preferred + rest
        } else {
            enabledList
        }

        val client = httpClient.newBuilder().callTimeout(6, TimeUnit.SECONDS).build()
        val now = System.currentTimeMillis()
        val usableAddons = orderedAddons.filter { addon ->
            val isExplicitTarget = (targetPref != null && addon.id == targetPref)
            val missKey = "${addon.id}|$videoId"
            when {
                isTrackTruncated(addon.id, videoId, now) -> false
                isExplicitTarget -> true
                isCoolingDown(addon.id, now) -> false
                missCache.contains(missKey) -> false
                else -> true
            }
        }
        if (usableAddons.isEmpty()) {
            val reasons = orderedAddons.map { a ->
                val msg = when {
                    isTrackTruncated(a.id, videoId, now) -> runtimeStatusByAddon[a.id]?.message ?: "4 MB cap (skipped)"
                    runtimeStatusByAddon[a.id]?.message != null -> runtimeStatusByAddon[a.id]!!.message
                    missCache.contains("${a.id}|$videoId") -> "not found (cached)"
                    else -> "cooling down"
                }
                "${a.name}: $msg"
            }.joinToString("; ")
            return@withContext ResolveOutcome(null, reasons.ifBlank { "No addon available" }, reasons)
        }

        // Query all enabled addons in parallel so we always pick the highest-quality stream fast (never sequential 8s stalls!).
        val outcomes = coroutineScope {
            usableAddons.map { addon ->
                async(Dispatchers.IO) {
                    val isExplicitTarget = (targetPref != null && addon.id == targetPref)
                    if (isMuzo(addon.url)) {
                        val (res, err) = resolveMuzo(addon, client, videoId, durationSec)
                        return@async Triple(addon, res, err.ifBlank { "no match" })
                    }

                    val base = deriveBaseFromUrl(addon.url)
                    val streamEndpoint = "$base/stream/$videoId"
                    val resBase = addon.resolveUrl.ifBlank { deriveDefaultEndpoints(addon.url).first }
                    val resolveEndpoint = resBase.toHttpUrlOrNull()?.newBuilder()
                        ?.addQueryParameter("videoId", videoId)
                        ?.addQueryParameter("title", title)
                        ?.addQueryParameter("artist", artist)
                        ?.addQueryParameter("duration", durationSec.toString())
                        ?.addQueryParameter("quality", "lossless")
                        ?.build()
                        ?.toString()

                    val candidates = if (addon.url.contains("/addon/", ignoreCase = true) || addon.url.contains("/a/", ignoreCase = true)) {
                        listOfNotNull(streamEndpoint, resolveEndpoint).distinct()
                    } else {
                        listOfNotNull(resolveEndpoint, streamEndpoint).distinct()
                    }.filter(::isAllowedUrl)
                    if (candidates.isEmpty()) {
                        return@async Triple(addon, null, "blocked non-HTTPS URL")
                    }

                    val effectiveToken = addon.token.trim().ifBlank { extractEmbeddedAddonKey(addon.url).orEmpty() }
                    var sawMiss = false
                    var lastReason = "no match"
                    var lastMs = 0

                    for (endpoint in candidates) {
                        // On 401 when no custom authHeader was configured, retry once with X-API-Key (fixes key-based addons rejecting Bearer!).
                        val headerAttempts = if (effectiveToken.isNotBlank() && addon.authHeader.isBlank() && addon.authQueryParam.isBlank()) {
                            listOf("", "X-API-Key")
                        } else {
                            listOf(addon.authHeader)
                        }
                        for (hdrAttempt in headerAttempts) {
                            val reqB = applyAuth(Request.Builder().get(), endpoint, effectiveToken, hdrAttempt, addon.authQueryParam)
                                .header("User-Agent", "Mooziac/1.0")
                            val startNs = System.nanoTime()
                            var got401 = false
                            val match = runCatching {
                                client.newCall(reqB.build()).execute().use { resp ->
                                    val ms = ((System.nanoTime() - startNs) / 1_000_000L).toInt()
                                    lastMs = ms
                                    if (resp.code == 401) {
                                        got401 = true
                                        lastReason = "HTTP 401 (check API key / addon auth)"
                                        return@use null
                                    }
                                    if (resp.code == 404 || resp.code == 204) {
                                        cooldownUntilByAddon.remove(addon.id)
                                        sawMiss = true
                                        lastReason = "track not found (${resp.code})"
                                        return@use null
                                    }
                                    if (!resp.isSuccessful) {
                                        lastReason = "HTTP ${resp.code}"
                                        if (resp.code >= 500 || resp.code == 530 || resp.code == 502 || resp.code == 503) {
                                            markAddonUnreachable(addon, lastReason, ms)
                                        } else {
                                            markAddonStatus(addon, false, lastReason, ms)
                                        }
                                        return@use null
                                    }
                                    val body = resp.body.string()
                                    if (body.trimStart().startsWith("<")) {
                                        lastReason = "HTML response (wrong endpoint)"
                                        markAddonStatus(addon, false, lastReason, ms)
                                        return@use null
                                    }
                                    val parsed = parseStreamResponse(body, addon, durationSec)
                                    if (parsed == null) {
                                        lastReason = "no usable stream in response"
                                        markAddonStatus(addon, false, lastReason, ms)
                                        return@use null
                                    }
                                    markAddonStatus(addon, true, "OK · ${parsed.badgeLabel()}", ms)
                                    parsed.copy(latencyMs = ms)
                                }
                            }.onFailure { err ->
                                val ms = ((System.nanoTime() - startNs) / 1_000_000L).toInt()
                                lastMs = ms
                                lastReason = err.javaClass.simpleName + (err.message?.let { ": $it" } ?: "")
                                markAddonUnreachable(addon, lastReason, ms)
                                Timber.d(err, "Addon %s resolve skipped", addon.name)
                            }.getOrNull()

                            if (match != null) {
                                return@async Triple(addon, match, "")
                            }
                            if (!got401) break
                        }
                    }
                    if (sawMiss && !isExplicitTarget) {
                        recordMiss("${addon.id}|$videoId")
                        markAddonStatus(addon, true, "Reachable · track not found", lastMs)
                    } else if (lastReason.startsWith("HTTP 401")) {
                        markAddonStatus(addon, false, lastReason, lastMs)
                    }
                    Triple(addon, null, lastReason)
                }
            }.awaitAll()
        }

        val successes = outcomes.mapNotNull { it.second }.sortedWith(
            compareByDescending<ExternalLosslessResult> { targetPref != null && it.addonId == targetPref }
                .thenByDescending { it.qualityScore },
        )
        val failures = outcomes.filter { it.second == null }.map { "${it.first.name}: ${it.third}" }.toMutableList()
        var chosen: ExternalLosslessResult? = null
        for (candidate in successes) {
            val (fullOk, rejectReason) = verifyFullStream(httpClient, candidate, durationSec)
            if (fullOk) {
                chosen = candidate
                break
            } else {
                val host = candidate.url.toHttpUrlOrNull()?.host.orEmpty()
                markStreamTruncated(candidate.addonId, videoId, host, rejectReason)
                failures.add("${candidate.addonName}: $rejectReason")
            }
        }

        if (chosen != null) {
            val fbReason = when {
                targetPref != null && chosen.addonId != targetPref ->
                    "Selected addon failed (${failures.joinToString("; ")}) — using ${chosen.addonName}"
                failures.isNotEmpty() ->
                    "Skipped broken addon (${failures.joinToString("; ")}) — using ${chosen.addonName}"
                else -> null
            }
            return@withContext ResolveOutcome(
                result = chosen.copy(fallbackReason = fbReason),
                fallbackReason = fbReason,
                attemptSummary = "${chosen.addonName} (${chosen.latencyMs}ms)",
            )
        }
        val notes = failures.joinToString("; ").ifBlank { "No addon matched" }
        ResolveOutcome(null, notes, notes)
    }

    /** Backwards-compatible wrapper returning only the winning stream (preferredAddonId first). */
    suspend fun resolve(
        context: Context,
        httpClient: OkHttpClient,
        videoId: String,
        title: String,
        artist: String,
        durationSec: Int,
        preferredAddonId: String? = null,
    ): ExternalLosslessResult? =
        resolveWithOutcome(context, httpClient, videoId, title, artist, durationSec, preferredAddonId).result
}
