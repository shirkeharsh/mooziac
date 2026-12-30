package app.mooziac.core.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap

/**
 * Fetches crisp 1:1 square artwork from the public iTunes Search JSON API as a fallback
 * when YouTube thumbnails are blurry or letterboxed 4:3 frames.
 */
object ITunesArtworkProvider {
    private val cache = ConcurrentHashMap<String, String>()

    suspend fun fetchArtworkUrl(title: String, artist: String, size: Int = 600): String? =
        withContext(Dispatchers.IO) {
            val query = "$title $artist".trim()
            if (query.isEmpty()) return@withContext null
            val key = "${query.lowercase()}|$size"
            cache[key]?.let { return@withContext it }

            runCatching {
                val encoded = URLEncoder.encode(query, "UTF-8")
                val conn = (URL("https://itunes.apple.com/search?media=music&entity=song&limit=5&term=$encoded")
                    .openConnection() as HttpURLConnection).apply {
                    connectTimeout = 6_000
                    readTimeout = 6_000
                    requestMethod = "GET"
                }
                try {
                    if (conn.responseCode != HttpURLConnection.HTTP_OK) return@runCatching null
                    val body = conn.inputStream.bufferedReader().use { it.readText() }
                    val results = JSONObject(body).optJSONArray("results") ?: return@runCatching null
                    val normTitle = title.trim().lowercase()
                    var fallback: String? = null
                    for (i in 0 until results.length()) {
                        val obj = results.optJSONObject(i) ?: continue
                        val raw = obj.optString("artworkUrl100").takeIf { it.isNotBlank() } ?: continue
                        if (fallback == null) fallback = raw
                        val name = obj.optString("trackName").lowercase()
                        if (name.isNotBlank() && (name.contains(normTitle) || normTitle.contains(name))) {
                            fallback = raw
                            break
                        }
                    }
                    fallback?.replace("100x100bb", "${size}x${size}bb")?.also { url ->
                        if (cache.size >= 256) cache.clear()
                        cache[key] = url
                    }
                } finally {
                    conn.disconnect()
                }
            }.getOrNull()
        }
}
