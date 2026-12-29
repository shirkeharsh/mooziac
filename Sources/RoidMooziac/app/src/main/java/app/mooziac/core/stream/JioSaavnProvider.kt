package app.mooziac.core.stream

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import timber.log.Timber
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec
import kotlin.math.abs

/**
 * Direct JioSaavn 320 kbps audio resolver ported from Mooziac Mac's `JioSaavnProvider.swift`
 * (strict matching, geo/explicit headers, safe regex rendition rewrite, and local DES-ECB decryption).
 */
object JioSaavnProvider {
    private const val PREFS_NAME = "mooziac_jiosaavn"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_ID_CACHE = "id_cache_json"
    private const val DES_KEY = "38346591"
    private const val USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"

    private val VARIANT_KEYWORDS = setOf(
        "remix", "slowed", "reverb", "lofi", "lo-fi", "live", "cover",
        "karaoke", "instrumental", "sped", "nightcore", "8d", "mashup",
        "unplugged", "acoustic", "flip", "extended", "piano", "reprise",
    )

    private val STREAM_REGEX = Regex("_(48|96|160|320)\\.(mp4|aac|mp3)(?=[?#]|$)", RegexOption.IGNORE_CASE)

    @Volatile private var cachedEnabled: Boolean? = null
    @Volatile private var cooldownUntilMs: Long = 0L
    @Volatile private var consecutiveFailures: Int = 0
    private val idCache = ConcurrentHashMap<String, String>()
    @Volatile private var cacheLoaded = false

    fun isEnabled(context: Context): Boolean {
        cachedEnabled?.let { return it }
        val on = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, false)
        cachedEnabled = on
        return on
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        cachedEnabled = enabled
        if (enabled) {
            cooldownUntilMs = 0L
            consecutiveFailures = 0
        }
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
    }

    fun clearCache(context: Context) {
        idCache.clear()
        cooldownUntilMs = 0L
        consecutiveFailures = 0
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_ID_CACHE)
            .apply()
    }

    private fun ensureCacheLoaded(context: Context) {
        if (cacheLoaded) return
        synchronized(this) {
            if (cacheLoaded) return
            cacheLoaded = true
            val raw = context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_ID_CACHE, null)
            if (!raw.isNullOrBlank()) {
                runCatching {
                    val obj = JSONObject(raw)
                    obj.keys().forEach { k ->
                        val v = obj.optString(k)
                        if (v.isNotBlank()) idCache[k] = v
                    }
                }
            }
        }
    }

    private fun persistCache(context: Context) {
        runCatching {
            val obj = JSONObject()
            idCache.entries.take(400).forEach { (k, v) -> obj.put(k, v) }
            context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_ID_CACHE, obj.toString())
                .apply()
        }
    }

    private data class SaavnSong(
        val id: String,
        val title: String,
        val artists: String,
        val durationSec: Double,
        val encryptedMediaUrl: String,
        val has320: Boolean,
        val isExplicit: Boolean,
        val artworkUrl: String,
    )

    suspend fun resolve(
        context: Context,
        httpClient: OkHttpClient,
        videoId: String,
        title: String,
        artist: String,
        durationSec: Int,
    ): ExternalLosslessResult? = withContext(Dispatchers.IO) {
        if (!isEnabled(context)) return@withContext null
        val now = System.currentTimeMillis()
        if (now < cooldownUntilMs) return@withContext null
        ensureCacheLoaded(context)

        val client = httpClient.newBuilder()
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(8, TimeUnit.SECONDS)
            .build()

        val cleanedTitle = cleanTitle(title)
        val primary = primaryArtist(artist)
        val searchText = listOf(cleanedTitle, primary).filter { it.isNotBlank() }.joinToString(" ")
        if (searchText.isBlank()) return@withContext null

        // 1. Fast path: cached videoId -> saavnId mapping
        val cachedId = idCache[videoId]
        if (!cachedId.isNullOrBlank()) {
            val cachedSong = fetchSongById(client, cachedId)
            if (cachedSong != null && scoreCandidate(title, artist, durationSec.toDouble(), cachedSong).first >= 0.58) {
                buildResult(cachedSong)?.let { return@withContext it }
            } else {
                idCache.remove(videoId)
            }
        }

        // 2. Live search
        val candidates = searchSongs(client, searchText, limit = 10)
        if (candidates.isEmpty()) return@withContext null

        val scored = candidates.mapNotNull { song ->
            val (score, artistMatched) = scoreCandidate(title, artist, durationSec.toDouble(), song)
            if (score >= 0.58) Triple(song, score, artistMatched) else null
        }
        if (scored.isEmpty()) return@withContext null

        val credited = scored.filter { it.third }
        val pool = if (credited.isNotEmpty()) credited else scored
        val winner = pool.sortedWith { a, b ->
            when {
                abs(a.second - b.second) > 0.01 -> b.second.compareTo(a.second)
                a.first.isExplicit != b.first.isExplicit -> if (a.first.isExplicit) -1 else 1
                else -> 0
            }
        }.first().first

        val finalSong = if (winner.encryptedMediaUrl.isBlank()) {
            fetchSongById(client, winner.id) ?: return@withContext null
        } else {
            winner
        }

        val result = buildResult(finalSong) ?: return@withContext null
        if (videoId.isNotBlank()) {
            idCache[videoId] = finalSong.id
            persistCache(context)
        }
        result
    }

    private fun buildRequest(url: String): Request = Request.Builder()
        .url(url)
        .header("Accept", "application/json")
        .header("User-Agent", USER_AGENT)
        .header("X-Forwarded-For", "49.36.0.1")
        .header("X-Real-IP", "49.36.0.1")
        .header("Accept-Language", "en-IN,en;q=0.9")
        .header("Cookie", "explicit_content=1")
        .header("Referer", "https://www.jiosaavn.com/")
        .build()

    private fun recordFailure(code: Int? = null) {
        consecutiveFailures++
        val hardBlock = code == 451 || code == 403
        if (hardBlock || consecutiveFailures >= 2) {
            val mins = if (hardBlock) 30L else 10L
            cooldownUntilMs = System.currentTimeMillis() + mins * 60_000L
            Timber.w("JioSaavn cooldown for ${mins}m (code=$code, failures=$consecutiveFailures)")
        }
    }

    private fun recordSuccess() {
        consecutiveFailures = 0
        cooldownUntilMs = 0L
    }

    private fun searchSongs(client: OkHttpClient, term: String, limit: Int): List<SaavnSong> {
        val url = "https://www.jiosaavn.com/api.php".toHttpUrlOrNull()?.newBuilder()
            ?.addQueryParameter("__call", "search.getResults")
            ?.addQueryParameter("_format", "json")
            ?.addQueryParameter("_marker", "0")
            ?.addQueryParameter("api_version", "4")
            ?.addQueryParameter("ctx", "android")
            ?.addQueryParameter("n", limit.toString())
            ?.addQueryParameter("p", "1")
            ?.addQueryParameter("q", term)
            ?.build()
            ?.toString() ?: return emptyList()

        return runCatching {
            client.newCall(buildRequest(url)).execute().use { resp ->
                if (!resp.isSuccessful) {
                    recordFailure(resp.code)
                    return@use emptyList()
                }
                val body = resp.body?.string().orEmpty()
                val arr = JSONObject(body).optJSONArray("results") ?: return@use emptyList()
                recordSuccess()
                buildList {
                    for (i in 0 until arr.length()) {
                        arr.optJSONObject(i)?.let { parseSong(it)?.let(this::add) }
                    }
                }
            }
        }.onFailure { recordFailure() }.getOrDefault(emptyList())
    }

    private fun fetchSongById(client: OkHttpClient, id: String): SaavnSong? {
        val url = "https://www.jiosaavn.com/api.php".toHttpUrlOrNull()?.newBuilder()
            ?.addQueryParameter("__call", "song.getDetails")
            ?.addQueryParameter("_format", "json")
            ?.addQueryParameter("_marker", "0")
            ?.addQueryParameter("api_version", "4")
            ?.addQueryParameter("ctx", "android")
            ?.addQueryParameter("pids", id)
            ?.build()
            ?.toString() ?: return null

        return runCatching {
            client.newCall(buildRequest(url)).execute().use { resp ->
                if (!resp.isSuccessful) {
                    recordFailure(resp.code)
                    return@use null
                }
                val json = JSONObject(resp.body?.string().orEmpty())
                recordSuccess()
                val songs = json.optJSONArray("songs")
                if (songs != null && songs.length() > 0) {
                    songs.optJSONObject(0)?.let(::parseSong)
                } else {
                    json.optJSONObject(id)?.let(::parseSong)
                }
            }
        }.onFailure { recordFailure() }.getOrNull()
    }

    private fun parseSong(obj: JSONObject): SaavnSong? {
        val id = obj.optString("id").trim()
        if (id.isEmpty()) return null
        val title = htmlUnescape(obj.optString("title").ifBlank { obj.optString("song") })
        if (title.isBlank()) return null

        val more = obj.optJSONObject("more_info") ?: JSONObject()
        val artistList = mutableListOf<String>()
        val artistMap = more.optJSONObject("artistMap")
        if (artistMap != null) {
            val primary = artistMap.optJSONArray("primary_artists")
            if (primary != null) {
                for (i in 0 until primary.length()) {
                    primary.optJSONObject(i)?.optString("name")?.takeIf { it.isNotBlank() }?.let(artistList::add)
                }
            }
            if (artistList.isEmpty()) {
                val all = artistMap.optJSONArray("artists")
                if (all != null) {
                    for (i in 0 until minOf(3, all.length())) {
                        all.optJSONObject(i)?.optString("name")?.takeIf { it.isNotBlank() }?.let(artistList::add)
                    }
                }
            }
        }
        val artists = htmlUnescape(
            when {
                artistList.isNotEmpty() -> artistList.joinToString(", ")
                more.optString("singers").isNotBlank() -> more.optString("singers")
                obj.optString("primary_artists").isNotBlank() -> obj.optString("primary_artists")
                else -> obj.optString("subtitle")
            },
        )
        val dur = more.optString("duration").toDoubleOrNull()
            ?: obj.optString("duration").toDoubleOrNull()
            ?: 0.0
        val enc = more.optString("encrypted_media_url").ifBlank { obj.optString("encrypted_media_url") }
        val kbpsFlag = more.optString("320kbps").ifBlank { obj.optString("320kbps") }.lowercase()
        val has320 = kbpsFlag == "true" || kbpsFlag == "1"
        val exp = obj.optString("explicit_content").lowercase()
        val img = obj.optString("image").replace("150x150", "500x500").replace("50x50", "500x500")

        return SaavnSong(id, title, artists, dur, enc, has320, exp == "1" || exp == "true", img)
    }

    private fun decryptMediaUrl(encryptedBase64: String): String? = runCatching {
        val cipherBytes = Base64.decode(encryptedBase64.trim(), Base64.DEFAULT)
        val key = SecretKeySpec(DES_KEY.toByteArray(Charsets.UTF_8), "DES")
        val cipher = Cipher.getInstance("DES/ECB/PKCS5Padding")
        cipher.init(Cipher.DECRYPT_MODE, key)
        String(cipher.doFinal(cipherBytes), Charsets.UTF_8).trim()
    }.getOrNull()

    private fun selectBestStream(decrypted: String, supports320: Boolean): Pair<String, Int>? {
        val https = decrypted.trim().replace("http://", "https://")
        if (https.isBlank()) return null
        val match = STREAM_REGEX.find(https) ?: return https to 0
        val offered = match.groupValues[1].toIntOrNull() ?: 96
        val ext = match.groupValues[2]
        return if (supports320) {
            https.replaceRange(match.range, "_320.$ext") to 320
        } else {
            https to offered
        }
    }

    private fun buildResult(song: SaavnSong): ExternalLosslessResult? {
        if (song.encryptedMediaUrl.isBlank()) return null
        val decrypted = decryptMediaUrl(song.encryptedMediaUrl) ?: return null
        val (url, kbps) = selectBestStream(decrypted, song.has320) ?: return null
        return ExternalLosslessResult(
            url = url,
            mimeType = "audio/mp4",
            durationSec = song.durationSec.toInt(),
            sampleRateHz = null,
            bitDepth = null,
            bitrateKbps = kbps.takeIf { it > 0 },
            headers = mapOf(
                "User-Agent" to USER_AGENT,
                "Referer" to "https://www.jiosaavn.com/",
            ),
            addonName = "JioSaavn",
        )
    }

    private fun scoreCandidate(
        queryTitle: String,
        queryArtist: String,
        queryDurationSec: Double,
        candidate: SaavnSong,
    ): Pair<Double, Boolean> {
        val qTitleTokens = tokenize(cleanTitle(queryTitle))
        val cTitleTokens = tokenize(cleanTitle(candidate.title))
        if (qTitleTokens.isEmpty() || cTitleTokens.isEmpty()) return 0.0 to false

        val qAll = qTitleTokens + tokenize(queryTitle)
        val cAll = cTitleTokens + tokenize(candidate.title)
        for (kw in VARIANT_KEYWORDS) {
            if ((kw in qAll) != (kw in cAll)) return 0.0 to false
        }

        var durationScore = 0.75
        if (queryDurationSec > 10 && candidate.durationSec > 10) {
            val diff = abs(candidate.durationSec - queryDurationSec)
            if (diff > 180.0 || candidate.durationSec < 60.0) return 0.0 to false
            durationScore = when {
                diff <= 3.0 -> 1.0
                diff <= 10.0 -> 0.88
                diff <= 35.0 -> 0.72
                else -> 0.56
            }
        }

        val tInter = qTitleTokens.intersect(cTitleTokens).size.toDouble()
        if (tInter == 0.0) return 0.0 to false
        val tRecall = tInter / qTitleTokens.size
        val tJaccard = tInter / qTitleTokens.union(cTitleTokens).size
        val titleScore = 0.65 * tRecall + 0.35 * tJaccard

        val qArtistTokens = tokenize(queryArtist)
        val cArtistTokens = tokenize(candidate.artists)
        var artistScore = 0.7
        var artistMatched = false
        if (qArtistTokens.isNotEmpty() && cArtistTokens.isNotEmpty()) {
            val aInter = qArtistTokens.intersect(cArtistTokens).size.toDouble()
            val aRecall = aInter / qArtistTokens.size
            val aJaccard = aInter / qArtistTokens.union(cArtistTokens).size
            artistScore = 0.70 * aRecall + 0.30 * aJaccard
            artistMatched = aRecall >= 0.60
            if (!artistMatched) return 0.0 to false
        } else if (qArtistTokens.isNotEmpty()) {
            return 0.0 to false
        }

        val total = 0.55 * titleScore + 0.25 * artistScore + 0.20 * durationScore
        return total to artistMatched
    }

    private fun cleanTitle(raw: String): String = raw
        .replace(Regex("\\s*\\([^)]*(official|video|audio|lyric|lyrics|4k|hd|mv|visualizer|full song|music video|hq)[^)]*\\)", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s*\\[[^\\]]*(official|video|audio|lyric|lyrics|4k|hd|mv|visualizer|full song|music video|hq)[^\\]]*\\]", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s*\\|.*$"), "")
        .trim()

    private fun primaryArtist(raw: String): String {
        var s = raw
        for (sep in listOf(",", "&", "feat.", "ft.", "x ", " - ")) {
            val idx = s.indexOf(sep, ignoreCase = true)
            if (idx > 0) s = s.substring(0, idx)
        }
        return s.trim()
    }

    private fun tokenize(text: String): Set<String> {
        val stop = setOf("the", "a", "an", "of", "in", "by", "feat", "ft", "and", "from", "song", "official")
        return text.lowercase()
            .replace(Regex("[^a-z0-9\\s-]"), " ")
            .split(Regex("\\s+"))
            .filter { it.length >= 2 && it !in stop }
            .toSet()
    }

    private fun htmlUnescape(s: String): String = s
        .replace("&quot;", "\"")
        .replace("&#039;", "'")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
}
