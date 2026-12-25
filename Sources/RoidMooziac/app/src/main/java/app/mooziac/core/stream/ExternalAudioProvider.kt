package app.mooziac.core.stream

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.Dispatchers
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
) {
    val codecShort: String
        get() = when {
            mimeType.contains("flac", ignoreCase = true) -> "FLAC"
            mimeType.contains("alac", ignoreCase = true) -> "ALAC"
            mimeType.contains("wav", ignoreCase = true) || mimeType.contains("x-wav", ignoreCase = true) -> "WAV"
            mimeType.contains("aiff", ignoreCase = true) -> "AIFF"
            else -> mimeType.substringAfter('/').uppercase().ifBlank { "LOSSLESS" }
        }

    val isLossless: Boolean
        get() = mimeType.contains("flac", true) ||
            mimeType.contains("alac", true) ||
            mimeType.contains("wav", true) ||
            mimeType.contains("aiff", true)

    fun badgeLabel(): String {
        val parts = mutableListOf<String>()
        if (isLossless) parts.add("LOSSLESS")
        parts.add(codecShort)
        if (bitDepth != null && bitDepth > 0) parts.add("${bitDepth}-bit")
        if (sampleRateHz != null && sampleRateHz > 0) {
            val khz = sampleRateHz / 1000f
            val label = if (khz % 1f == 0f) "${khz.toInt()} kHz" else "${khz} kHz"
            parts.add(label)
        } else if (bitrateKbps != null && bitrateKbps > 0) {
            parts.add("$bitrateKbps kbps")
        }
        return parts.joinToString(" · ")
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

    private const val COOLDOWN_MS = 2L * 60L * 1000L
    private const val MAX_MISS_CACHE = 200

    @Volatile
    private var cachedEnabled: Boolean? = null

    @Volatile
    private var cachedWifiOnly: Boolean? = null

    @Volatile
    private var cachedAddons: List<AudioAddon>? = null

    private val cooldownUntilByAddon = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private val missCache: MutableSet<String> = java.util.Collections.synchronizedSet(
        java.util.LinkedHashSet<String>(),
    )

    private fun isCoolingDown(addonId: String, nowMs: Long = System.currentTimeMillis()): Boolean {
        val until = cooldownUntilByAddon[addonId] ?: return false
        if (nowMs >= until) {
            cooldownUntilByAddon.remove(addonId)
            return false
        }
        return true
    }

    private fun markAddonUnreachable(addon: AudioAddon) {
        cooldownUntilByAddon[addon.id] = System.currentTimeMillis() + COOLDOWN_MS
        Timber.w("Addon %s unreachable; pausing checks for 2 min", addon.name)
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

    private fun extractEmbeddedAddonKey(rawUrl: String): String? {
        val match = Regex("/addon/([^/?#]+)").find(rawUrl) ?: return null
        val candidate = match.groupValues[1].trim()
        return candidate.takeIf { it.length >= 8 && !it.equals("manifest.json", ignoreCase = true) }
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
        val client = httpClient.newBuilder().callTimeout(6, TimeUnit.SECONDS).build()
        val isManifest = clean.lowercase().endsWith(".json")
        val manifestCandidate = if (isManifest) clean else "$clean/manifest.json"

        // 1. Try reading declarative JSON manifest first
        runCatching {
            val reqB = applyAuth(Request.Builder().get(), manifestCandidate, token, cleanHeader, cleanQuery)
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

    /** Queries enabled addons in priority order; returns the first valid lossless/audio match. */
    suspend fun resolve(
        context: Context,
        httpClient: OkHttpClient,
        videoId: String,
        title: String,
        artist: String,
        durationSec: Int,
    ): ExternalLosslessResult? = withContext(Dispatchers.IO) {
        if (!isEnabled(context)) return@withContext null
        if (isWifiOnly(context) && !isOnUnmeteredNetwork(context)) return@withContext null
        val activeAddons = listAddons(context).filter { it.enabled }
        if (activeAddons.isEmpty()) return@withContext null

        val client = httpClient.newBuilder().callTimeout(5, TimeUnit.SECONDS).build()

        val now = System.currentTimeMillis()
        for (addon in activeAddons) {
            if (isCoolingDown(addon.id, now)) continue
            val missKey = "${addon.id}|$videoId"
            if (missCache.contains(missKey)) continue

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

            // For /addon/<key>/ manifest addons, prefer GET /stream/{videoId} first; otherwise try /resolve then /stream/{videoId}.
            val candidates = if (addon.url.contains("/addon/", ignoreCase = true)) {
                listOfNotNull(streamEndpoint, resolveEndpoint).distinct()
            } else {
                listOfNotNull(resolveEndpoint, streamEndpoint).distinct()
            }.filter(::isAllowedUrl)
            if (candidates.isEmpty()) continue

            var sawMiss = false
            for (endpoint in candidates) {
                val reqB = applyAuth(Request.Builder().get(), endpoint, addon.token, addon.authHeader, addon.authQueryParam)
                val match = runCatching {
                    client.newCall(reqB.build()).execute().use { resp ->
                        if (resp.code == 404 || resp.code == 204) {
                            cooldownUntilByAddon.remove(addon.id)
                            sawMiss = true
                            return@use null
                        }
                        if (!resp.isSuccessful) {
                            if (resp.code >= 500 || resp.code == 530 || resp.code == 502 || resp.code == 503) {
                                markAddonUnreachable(addon)
                            }
                            return@use null
                        }
                        cooldownUntilByAddon.remove(addon.id)
                        val body = resp.body.string()
                        if (body.trimStart().startsWith("<")) return@use null
                        parseStreamResponse(body, addon, durationSec)
                    }
                }.onFailure {
                    markAddonUnreachable(addon)
                    Timber.d(it, "Addon %s resolve skipped", addon.name)
                }.getOrNull()

                if (match != null) return@withContext match
            }
            if (sawMiss) recordMiss(missKey)
        }
        null
    }
}
