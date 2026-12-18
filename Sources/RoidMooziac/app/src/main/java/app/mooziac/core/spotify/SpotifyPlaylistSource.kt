package app.mooziac.core.spotify

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException

// Embed responses can order cover renditions either way. Keep the old last-source
// preference only when no dimensions are supplied.
internal fun largestSpotifyCover(sources: List<JsonElement>): String? =
    sources.asReversed().mapNotNull { item ->
        val fields = item as? JsonObject ?: return@mapNotNull null
        fun text(key: String) = (fields[key] as? JsonPrimitive)?.contentOrNull
        val url = text("url")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
        val width = text("width")?.toIntOrNull()
        val height = text("height")?.toIntOrNull()
        url to (minOf(width ?: height ?: 0, height ?: width ?: 0))
    }.maxByOrNull { it.second }?.first

data class SpotifyTrack(val title: String, val artists: List<String>, val durationSec: Int)

data class SpotifyPlaylistData(
    val id: String,
    val name: String,
    val coverUrl: String,
    val tracks: List<SpotifyTrack>,
    /** True when Spotify only gave us part of the list. */
    val truncated: Boolean,
) {
    val url: String get() = "https://open.spotify.com/playlist/$id"
}

/**
 * Reads a public playlist without a Spotify login: the embed page for name, cover and the
 * first 100 songs, then the web player's query (with the embed's anonymous token) for the rest.
 * These are unofficial endpoints and can change without notice.
 */
class SpotifyPlaylistSource(private val http: OkHttpClient) {

    fun fetch(link: String): SpotifyPlaylistData {
        val id = playlistId(link) ?: resolveShortLink(link)
            ?: throw IOException("That is not a Spotify playlist link.")
        val html = get("https://open.spotify.com/embed/playlist/$id")
        val raw = nextData.find(html)?.groupValues?.get(1)
            ?: throw IOException("Couldn't read this playlist. Check that it is public.")
        val props = Json.parseToJsonElement(raw).path("props", "pageProps")
        val entity = props.path("state", "data", "entity") as? JsonObject
            ?: throw IOException("This playlist is private or no longer exists.")

        val tracks = entity.array("trackList").mapNotNull { row ->
            val title = row.text("title")?.clean().orEmpty()
            if (title.isEmpty()) return@mapNotNull null
            val artists = row.text("subtitle").orEmpty().split(',').map { it.clean() }.filter { it.isNotEmpty() }
            SpotifyTrack(title, artists, ((row.text("duration")?.toLongOrNull() ?: 0L) / 1000).toInt())
        }.toMutableList()
        if (tracks.isEmpty()) throw IOException("No songs found. Check that the playlist is public.")

        var truncated = false
        if (tracks.size >= PAGE) {
            val token = props.path("state", "settings", "session").text("accessToken")
            truncated = token == null || runCatching { fetchRest(id, token, tracks) }.isFailure
        }

        val cover = largestSpotifyCover(entity.path("coverArt").array("sources"))
            ?: largestSpotifyCover(entity.path("visualIdentity").array("image"))
        return SpotifyPlaylistData(
            id = id,
            name = (entity.text("name") ?: entity.text("title"))?.clean().orEmpty().ifEmpty { "Spotify playlist" },
            coverUrl = cover.orEmpty(),
            tracks = tracks,
            truncated = truncated,
        )
    }

    /** Appends pages after the embed's first 100; throws if the list could not be completed. */
    private fun fetchRest(id: String, token: String, into: MutableList<SpotifyTrack>) {
        var offset = into.size
        while (true) {
            val url = "https://api-partner.spotify.com/pathfinder/v1/query".toHttpUrl().newBuilder()
                .addQueryParameter("operationName", "fetchPlaylist")
                .addQueryParameter("variables",
                    """{"uri":"spotify:playlist:$id","offset":$offset,"limit":$PAGE,"enableWatchFeedEntrypoint":false}""")
                .addQueryParameter("extensions", """{"persistedQuery":{"version":1,"sha256Hash":"$QUERY_HASH"}}""")
                .build()
            val body = get(url.toString(), token)
            val content = Json.parseToJsonElement(body).path("data", "playlistV2", "content") as? JsonObject
                ?: throw IOException("Unexpected Spotify reply")
            val total = content.text("totalCount")?.toIntOrNull() ?: throw IOException("Unexpected Spotify reply")
            val items = content.array("items")
            for (item in items) {
                val data = item.path("itemV2", "data") ?: continue
                val title = data.text("name")?.clean().orEmpty()
                if (title.isEmpty()) continue
                val artists = data.path("artists").array("items").mapNotNull { it.path("profile").text("name")?.clean() }
                val ms = data.path("trackDuration").text("totalMilliseconds")?.toLongOrNull() ?: 0L
                into += SpotifyTrack(title, artists, (ms / 1000).toInt())
            }
            offset += items.size
            if (offset >= total) return
            if (items.isEmpty()) throw IOException("Spotify stopped early")
        }
    }

    /** spotify.link share links redirect to the real playlist page. */
    private fun resolveShortLink(link: String): String? {
        val url = shortLink.find(link)?.value ?: return null
        http.newCall(Request.Builder().url(url).header("User-Agent", USER_AGENT).build()).execute().use { response ->
            return playlistId(response.request.url.toString())
                ?: playlistId(response.body?.string().orEmpty())
        }
    }

    private fun get(url: String, token: String? = null): String {
        val request = Request.Builder().url(url).header("User-Agent", USER_AGENT)
        if (token != null) request.header("Authorization", "Bearer $token").header("App-platform", "WebPlayer")
        http.newCall(request.build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("Spotify returned HTTP ${response.code}")
            return response.body?.string().orEmpty()
        }
    }

    private fun JsonElement?.path(vararg keys: String): JsonElement? =
        keys.fold(this) { node, key -> (node as? JsonObject)?.get(key) }

    private fun JsonElement?.text(key: String): String? = (path(key) as? JsonPrimitive)?.contentOrNull
    private fun JsonElement?.array(key: String): List<JsonElement> = (path(key) as? JsonArray).orEmpty()
    private fun String.clean() = replace('\u00a0', ' ').trim()

    companion object {
        private const val PAGE = 100
        private const val QUERY_HASH = "19ff1327c29e99c208c86d7a9d8f1929cfdf3d3202a0ff4253c821f1901aa94d"
        private const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
        private val nextData = Regex("""<script id="__NEXT_DATA__"[^>]*>(.*?)</script>""", RegexOption.DOT_MATCHES_ALL)
        private val shortLink = Regex("""https://(spotify\.link|spotify\.app\.link)/\S+""")
        private val playlistLink =
            Regex("""(?:spotify:playlist:|open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?playlist/)([A-Za-z0-9]{22})""")

        fun playlistId(input: String): String? = playlistLink.find(input)?.groupValues?.get(1)
    }
}
