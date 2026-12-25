package app.mooziac.core.lyrics

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * Clean-room fallback lyrics fetcher querying NetEase Cloud Music's public search & lyric endpoints
 * and lyrics.ovh (plain text fallback). Returns standard LRC or plain lines.
 */
object FallbackLyricsProviders {
    private val http = OkHttpClient.Builder()
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .callTimeout(10, TimeUnit.SECONDS)
        .build()

    suspend fun fetchNetEase(title: String, artist: String, durationSec: Int, preferTranslated: Boolean = false): String? =
        withContext(Dispatchers.IO) {
            val query = "$title $artist".trim()
            if (query.isBlank()) return@withContext null
            val searchUrl = "https://music.163.com/api/search/get/web".toHttpUrlOrNull()?.newBuilder()
                ?.addQueryParameter("s", query)
                ?.addQueryParameter("type", "1")
                ?.addQueryParameter("limit", "5")
                ?.build() ?: return@withContext null

            val searchReq = Request.Builder()
                .url(searchUrl)
                .header("Referer", "https://music.163.com/")
                .header("User-Agent", "Mozilla/5.0")
                .get()
                .build()

            val songId = runCatching {
                http.newCall(searchReq).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val songs = JSONObject(resp.body.string())
                        .optJSONObject("result")
                        ?.optJSONArray("songs") ?: return@use null
                    var bestId: Long? = null
                    var bestScore = Int.MIN_VALUE
                    val wantTitle = title.lowercase().trim()
                    for (i in 0 until songs.length()) {
                        val s = songs.optJSONObject(i) ?: continue
                        val id = s.optLong("id", 0L)
                        if (id <= 0L) continue
                        val sName = s.optString("name").lowercase().trim()
                        val durMs = s.optLong("duration", 0L)
                        val durDiff = if (durationSec > 0 && durMs > 0L) abs((durMs / 1000L).toInt() - durationSec) else 0
                        if (durationSec > 0 && durMs > 0L && durDiff > 15) continue
                        val score = (if (sName == wantTitle) 50 else if (sName.contains(wantTitle) || wantTitle.contains(sName)) 20 else 0) - durDiff
                        if (score > bestScore) {
                            bestScore = score
                            bestId = id
                        }
                    }
                    bestId
                }
            }.getOrNull() ?: return@withContext null

            val lyricUrl = "https://music.163.com/api/song/lyric".toHttpUrlOrNull()?.newBuilder()
                ?.addQueryParameter("id", songId.toString())
                ?.addQueryParameter("lv", "1")
                ?.addQueryParameter("tv", "1")
                ?.build() ?: return@withContext null

            val lyricReq = Request.Builder()
                .url(lyricUrl)
                .header("Referer", "https://music.163.com/")
                .header("User-Agent", "Mozilla/5.0")
                .get()
                .build()

            runCatching {
                http.newCall(lyricReq).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val root = JSONObject(resp.body.string())
                    val translated = if (preferTranslated) {
                        root.optJSONObject("tlyric")?.optString("lyric")?.trim()?.takeIf { it.isNotBlank() }
                    } else null
                    translated ?: root.optJSONObject("lrc")?.optString("lyric")?.trim()?.takeIf { it.isNotBlank() }
                }
            }.getOrNull()
        }

    suspend fun fetchLyricsOvh(title: String, artist: String): String? =
        withContext(Dispatchers.IO) {
            val cleanArtist = artist.trim()
            val cleanTitle = title.trim()
            if (cleanArtist.isBlank() || cleanTitle.isBlank()) return@withContext null
            val url = "https://api.lyrics.ovh/v1/".toHttpUrlOrNull()?.newBuilder()
                ?.addPathSegment(cleanArtist)
                ?.addPathSegment(cleanTitle)
                ?.build() ?: return@withContext null

            runCatching {
                http.newCall(Request.Builder().url(url).get().build()).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val plain = JSONObject(resp.body.string()).optString("lyrics").trim()
                    if (plain.isBlank()) return@use null
                    // Format plain lines safely so UnifiedLyricsEngine displays them cleanly.
                    plain.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
                }
            }.getOrNull()
        }

    /**
     * Translates a list of lyric lines to [targetLang] (e.g. "hi", "en", "es", "ja") using
     * timestamp-preserving line alignment. Returns null if translation fails or if detected
     * source language already matches [targetLang].
     */
    suspend fun translateLines(lines: List<String>, targetLang: String): List<String>? =
        withContext(Dispatchers.IO) {
            val target = targetLang.trim().lowercase().substringBefore('-')
            if (target.isBlank() || lines.isEmpty()) return@withContext null
            val nonBlankIndices = lines.mapIndexedNotNull { idx, s -> if (s.isNotBlank()) idx else null }
            if (nonBlankIndices.isEmpty()) return@withContext null

            val out = lines.toMutableList()
            // Batch in chunks under ~1800 chars so every request stays small and fast
            var cursor = 0
            var changedAny = false
            while (cursor < nonBlankIndices.size) {
                val batchIdx = mutableListOf<Int>()
                val sb = StringBuilder()
                while (cursor < nonBlankIndices.size) {
                    val idx = nonBlankIndices[cursor]
                    val line = lines[idx].replace("\n", " ").trim()
                    if (batchIdx.isNotEmpty() && sb.length + line.length + 1 > 1800) break
                    if (batchIdx.isNotEmpty()) sb.append('\n')
                    sb.append(line)
                    batchIdx += idx
                    cursor++
                }
                val chunkText = sb.toString()
                val url = "https://translate.googleapis.com/translate_a/single".toHttpUrlOrNull()?.newBuilder()
                    ?.addQueryParameter("client", "gtx")
                    ?.addQueryParameter("sl", "auto")
                    ?.addQueryParameter("tl", targetLang.trim())
                    ?.addQueryParameter("dt", "t")
                    ?.addQueryParameter("q", chunkText)
                    ?.build() ?: return@withContext null

                val translatedChunk = runCatching {
                    http.newCall(
                        Request.Builder()
                            .url(url)
                            .header("User-Agent", "Mozilla/5.0")
                            .get()
                            .build()
                    ).execute().use { resp ->
                        if (!resp.isSuccessful) return@use null
                        val arr = org.json.JSONArray(resp.body.string())
                        val detected = arr.optString(2, "").lowercase().substringBefore('-')
                        if (cursor <= batchIdx.size && detected.isNotBlank() && detected == target) {
                            return@use "__SAME_LANG__"
                        }
                        val segs = arr.optJSONArray(0) ?: return@use null
                        val built = StringBuilder()
                        for (i in 0 until segs.length()) {
                            built.append(segs.optJSONArray(i)?.optString(0).orEmpty())
                        }
                        built.toString()
                    }
                }.getOrNull() ?: return@withContext null

                if (translatedChunk == "__SAME_LANG__") return@withContext null
                val split = translatedChunk.split('\n')
                if (split.size != batchIdx.size) return@withContext null
                batchIdx.forEachIndexed { j, origIdx ->
                    val t = split[j].trim()
                    if (t.isNotEmpty()) {
                        out[origIdx] = t
                        changedAny = true
                    }
                }
            }
            if (changedAny) out else null
        }
}
