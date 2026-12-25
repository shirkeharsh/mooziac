package app.mooziac.core.soundcloud

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import kotlin.math.roundToInt

data class SoundCloudTrack(
    val title: String,
    val artist: String,
    val durationSec: Int,
)

data class SoundCloudPlaylistData(
    val name: String,
    val url: String,
    val coverUrl: String?,
    val tracks: List<SoundCloudTrack>,
    val truncated: Boolean,
)

/**
 * Fetches public playlist/track metadata from SoundCloud's SSR hydration JSON (with oEmbed fallback).
 * Does not require API keys, cookies, or private credentials. Matches tracks onto YouTube Music.
 */
class SoundCloudPlaylistSource(private val http: OkHttpClient) {

    fun fetch(link: String): SoundCloudPlaylistData {
        val raw = link.trim()
        require(isSoundCloudLink(raw)) { "Paste a public SoundCloud playlist or track link." }
        val normalized = raw
            .replace("://m.soundcloud.com/", "://soundcloud.com/", ignoreCase = true)

        val req = Request.Builder()
            .url(normalized)
            .header("User-Agent", BROWSER_UA)
            .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
            .header("Accept-Language", "en-US,en;q=0.9")
            .get()
            .build()

        val (finalUrl, html) = http.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("SoundCloud returned HTTP ${resp.code}.")
            resp.request.url.toString() to resp.body.string()
        }

        // Primary: parse public window.__sc_hydration JSON embedded in desktop SSR HTML.
        parseHydration(html, finalUrl)?.let { return it }

        // Secondary: resolve via SoundCloud's public API v2 /resolve using the page's public client_id.
        val clientId = extractClientId(html)
        if (!clientId.isNullOrBlank()) {
            resolveViaPublicApi(finalUrl, clientId)?.let { return it }
        }

        // Fallback: SoundCloud public oEmbed (works for single tracks and basic playlist info).
        parseOEmbed(finalUrl)?.let { return it }

        throw IOException("Couldn't read that SoundCloud playlist. Make sure it's public.")
    }

    private fun parseHydration(html: String, canonicalUrl: String): SoundCloudPlaylistData? {
        val markerMatch = Regex("""window\.__sc_hydration\s*=""").find(html) ?: return null
        val jsonStart = html.indexOf('[', markerMatch.range.last + 1)
        if (jsonStart < 0) return null
        val scriptEnd = html.indexOf(";</script>", jsonStart).takeIf { it > jsonStart }
            ?: html.indexOf("</script>", jsonStart).takeIf { it > jsonStart }
            ?: return null
        val rawJson = html.substring(jsonStart, scriptEnd).trim().trimEnd(';')

        val entries = runCatching { JSONArray(rawJson) }.getOrNull() ?: return null
        var playlistObj: JSONObject? = null
        var soundObj: JSONObject? = null

        for (i in 0 until entries.length()) {
            val entry = entries.optJSONObject(i) ?: continue
            when (entry.optString("hydratable")) {
                "playlist" -> playlistObj = entry.optJSONObject("data")
                "sound" -> soundObj = entry.optJSONObject("data")
            }
        }

        playlistObj?.let { data ->
            val title = data.optString("title").trim().ifBlank { "SoundCloud Playlist" }
            val fallbackArtist = data.optJSONObject("user")?.optString("username")?.trim().orEmpty()
            val coverUrl = upgradeArtwork(data.optString("artwork_url"))
            val rawTracks = data.optJSONArray("tracks") ?: JSONArray()
            val expectedCount = data.optInt("track_count", rawTracks.length())
            val parsed = mutableListOf<SoundCloudTrack>()
            val stubIds = mutableListOf<Long>()
            for (i in 0 until rawTracks.length()) {
                val t = rawTracks.optJSONObject(i) ?: continue
                val tTitle = t.optString("title").trim()
                if (tTitle.isBlank()) {
                    val sid = t.optLong("id", 0L)
                    if (sid > 0L) stubIds.add(sid)
                    continue
                }
                val tArtist = t.optJSONObject("user")?.optString("username")?.trim()
                    .orEmpty()
                    .ifBlank { fallbackArtist }
                val durSec = (t.optLong("duration", 0L) / 1000.0).roundToInt().coerceAtLeast(0)
                parsed.add(SoundCloudTrack(tTitle, tArtist, durSec))
            }
            if (stubIds.isNotEmpty()) {
                val clientId = extractClientId(html)
                if (!clientId.isNullOrBlank()) {
                    parsed.addAll(fetchTracksByIds(stubIds, clientId, fallbackArtist))
                }
            }
            if (parsed.isNotEmpty()) {
                val truncated = expectedCount > parsed.size
                val bestCover = coverUrl ?: rawTracks.optJSONObject(0)?.optString("artwork_url")?.let(::upgradeArtwork)
                return SoundCloudPlaylistData(
                    name = title,
                    url = data.optString("permalink_url").ifBlank { canonicalUrl },
                    coverUrl = bestCover,
                    tracks = parsed,
                    truncated = truncated,
                )
            }
        }

        soundObj?.let { data ->
            val tTitle = data.optString("title").trim()
            if (tTitle.isNotBlank()) {
                val tArtist = data.optJSONObject("user")?.optString("username")?.trim().orEmpty()
                val durSec = (data.optLong("duration", 0L) / 1000.0).roundToInt().coerceAtLeast(0)
                return SoundCloudPlaylistData(
                    name = tTitle,
                    url = data.optString("permalink_url").ifBlank { canonicalUrl },
                    coverUrl = upgradeArtwork(data.optString("artwork_url")),
                    tracks = listOf(SoundCloudTrack(tTitle, tArtist, durSec)),
                    truncated = false,
                )
            }
        }
        return null
    }

    private fun extractClientId(html: String): String? {
        val scriptUrls = Regex("""https://a-v2\.sndcdn\.com/assets/[A-Za-z0-9._-]+\.js""")
            .findAll(html)
            .map { it.value }
            .distinct()
            .toList()
            .takeLast(4)
        for (url in scriptUrls.asReversed()) {
            val js = runCatching {
                val req = Request.Builder().url(url).header("User-Agent", BROWSER_UA).get().build()
                http.newCall(req).execute().use { if (it.isSuccessful) it.body.string() else "" }
            }.getOrDefault("")
            val cid = Regex("""client_id\s*[:=]\s*["']([A-Za-z0-9]{20,40})["']""")
                .find(js)?.groupValues?.get(1)
            if (!cid.isNullOrBlank()) return cid
        }
        return null
    }

    private fun fetchTracksByIds(ids: List<Long>, clientId: String, fallbackArtist: String): List<SoundCloudTrack> {
        val out = mutableListOf<SoundCloudTrack>()
        for (chunk in ids.chunked(50)) {
            val idsParam = chunk.joinToString(",")
            val url = "https://api-v2.soundcloud.com/tracks?ids=$idsParam&client_id=$clientId"
            runCatching {
                val req = Request.Builder().url(url).header("User-Agent", BROWSER_UA).get().build()
                http.newCall(req).execute().use { resp ->
                    if (!resp.isSuccessful) return@use
                    val arr = JSONArray(resp.body.string())
                    for (i in 0 until arr.length()) {
                        val t = arr.optJSONObject(i) ?: continue
                        val tTitle = t.optString("title").trim()
                        if (tTitle.isBlank()) continue
                        val tArtist = t.optJSONObject("user")?.optString("username")?.trim()
                            .orEmpty().ifBlank { fallbackArtist }
                        val durSec = (t.optLong("duration", 0L) / 1000.0).roundToInt().coerceAtLeast(0)
                        out.add(SoundCloudTrack(tTitle, tArtist, durSec))
                    }
                }
            }
        }
        return out
    }

    private fun resolveViaPublicApi(canonicalUrl: String, clientId: String): SoundCloudPlaylistData? {
        val encoded = URLEncoder.encode(canonicalUrl, "UTF-8")
        val url = "https://api-v2.soundcloud.com/resolve?url=$encoded&client_id=$clientId"
        return runCatching {
            val req = Request.Builder().url(url).header("User-Agent", BROWSER_UA).get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val data = JSONObject(resp.body.string())
                val kind = data.optString("kind")
                if (kind == "playlist") {
                    val title = data.optString("title").trim().ifBlank { "SoundCloud Playlist" }
                    val fallbackArtist = data.optJSONObject("user")?.optString("username")?.trim().orEmpty()
                    val rawTracks = data.optJSONArray("tracks") ?: JSONArray()
                    val parsed = mutableListOf<SoundCloudTrack>()
                    val stubIds = mutableListOf<Long>()
                    for (i in 0 until rawTracks.length()) {
                        val t = rawTracks.optJSONObject(i) ?: continue
                        val tTitle = t.optString("title").trim()
                        if (tTitle.isBlank()) {
                            val sid = t.optLong("id", 0L)
                            if (sid > 0L) stubIds.add(sid)
                            continue
                        }
                        val tArtist = t.optJSONObject("user")?.optString("username")?.trim()
                            .orEmpty().ifBlank { fallbackArtist }
                        val durSec = (t.optLong("duration", 0L) / 1000.0).roundToInt().coerceAtLeast(0)
                        parsed.add(SoundCloudTrack(tTitle, tArtist, durSec))
                    }
                    if (stubIds.isNotEmpty()) {
                        parsed.addAll(fetchTracksByIds(stubIds, clientId, fallbackArtist))
                    }
                    if (parsed.isEmpty()) return@use null
                    SoundCloudPlaylistData(
                        name = title,
                        url = data.optString("permalink_url").ifBlank { canonicalUrl },
                        coverUrl = upgradeArtwork(data.optString("artwork_url")),
                        tracks = parsed,
                        truncated = data.optInt("track_count", parsed.size) > parsed.size,
                    )
                } else if (kind == "track") {
                    val tTitle = data.optString("title").trim().ifBlank { return@use null }
                    val tArtist = data.optJSONObject("user")?.optString("username")?.trim().orEmpty()
                    val durSec = (data.optLong("duration", 0L) / 1000.0).roundToInt().coerceAtLeast(0)
                    SoundCloudPlaylistData(
                        name = tTitle,
                        url = data.optString("permalink_url").ifBlank { canonicalUrl },
                        coverUrl = upgradeArtwork(data.optString("artwork_url")),
                        tracks = listOf(SoundCloudTrack(tTitle, tArtist, durSec)),
                        truncated = false,
                    )
                } else null
            }
        }.getOrNull()
    }

    private fun parseOEmbed(canonicalUrl: String): SoundCloudPlaylistData? {
        val encoded = URLEncoder.encode(canonicalUrl, "UTF-8")
        val req = Request.Builder()
            .url("https://soundcloud.com/oembed?format=json&url=$encoded")
            .header("User-Agent", BROWSER_UA)
            .get()
            .build()
        return runCatching {
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val obj = JSONObject(resp.body.string())
                val rawTitle = obj.optString("title").trim().ifBlank { return@use null }
                val author = obj.optString("author_name").trim()
                val cleanedTitle = if (author.isNotBlank() && rawTitle.endsWith(" by $author", ignoreCase = true)) {
                    rawTitle.dropLast(" by $author".length).trim()
                } else rawTitle
                SoundCloudPlaylistData(
                    name = cleanedTitle,
                    url = canonicalUrl,
                    coverUrl = upgradeArtwork(obj.optString("thumbnail_url")),
                    tracks = listOf(SoundCloudTrack(cleanedTitle, author, 0)),
                    truncated = canonicalUrl.contains("/sets/"),
                )
            }
        }.getOrNull()
    }

    companion object {
        private const val BROWSER_UA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        fun isSoundCloudLink(raw: String): Boolean {
            val trimmed = raw.trim()
            val parsed = trimmed.toHttpUrlOrNull() ?: return false
            val host = parsed.host.lowercase()
            return host == "soundcloud.com" ||
                host == "www.soundcloud.com" ||
                host == "m.soundcloud.com" ||
                host == "on.soundcloud.com"
        }

        internal fun upgradeArtwork(raw: String?): String? {
            val url = raw?.trim()?.takeIf { it.isNotBlank() && it != "null" } ?: return null
            return url.replace("-large.", "-t500x500.")
        }
    }
}
