package app.mooziac.core.applemusic

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL

/**
 * Pure HTTP JSON-LD importer for public Apple Music playlists (zero WebView, no login).
 */
object AppleMusicPlaylistImporter {
    data class ImportedTrack(val title: String, val artist: String)
    data class ImportedPlaylist(val title: String, val tracks: List<ImportedTrack>)

    private val ogTitleRegex = Regex("<meta property=\"og:title\" content=\"([^\"]+)\"")
    private val recordingRegex = Regex(
        """"@type"\s*:\s*"MusicRecording"[^}]*?"name"\s*:\s*"([^"]+)"[^}]*?"byArtist"\s*:\s*\[\s*\{\s*"@type"\s*:\s*"MusicGroup"\s*,\s*"name"\s*:\s*"([^"]+)"""",
        setOf(RegexOption.DOT_MATCHES_ALL),
    )

    fun isAppleMusicPlaylistUrl(raw: String?): Boolean {
        if (raw.isNullOrBlank()) return false
        return runCatching {
            val uri = URI(raw.trim())
            val host = uri.host?.lowercase().orEmpty()
            host.contains("music.apple.com") && uri.path.orEmpty().contains("/playlist/", ignoreCase = true)
        }.getOrDefault(false)
    }

    suspend fun fetchPlaylist(rawUrl: String): Result<ImportedPlaylist> = withContext(Dispatchers.IO) {
        runCatching {
            require(isAppleMusicPlaylistUrl(rawUrl)) { "Invalid Apple Music playlist URL" }
            val conn = (URL(rawUrl.trim()).openConnection() as HttpURLConnection).apply {
                connectTimeout = 10_000
                readTimeout = 15_000
                setRequestProperty("User-Agent", "Mozilla/5.0")
            }
            try {
                check(conn.responseCode in 200..299) { "HTTP ${conn.responseCode}" }
                val html = conn.inputStream.bufferedReader().use { it.readText() }
                parsePlaylistHtml(html)
            } finally {
                conn.disconnect()
            }
        }
    }

    fun parsePlaylistHtml(html: String): ImportedPlaylist {
        val title = ogTitleRegex.find(html)?.groupValues?.getOrNull(1)
            ?.replace(" on Apple Music", "", ignoreCase = true)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: "Imported Apple Music Playlist"

        val tracks = recordingRegex.findAll(html).map { match ->
            ImportedTrack(
                title = match.groupValues[1].trim(),
                artist = match.groupValues[2].trim(),
            )
        }.filter { it.title.isNotEmpty() }.toList()

        return ImportedPlaylist(title, tracks)
    }
}
