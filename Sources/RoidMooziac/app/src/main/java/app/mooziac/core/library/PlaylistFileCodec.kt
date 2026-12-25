package app.mooziac.core.library

import app.mooziac.core.data.MooziacTrack
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

@Serializable
data class ImportedTrackEntry(
    val title: String,
    val artist: String = "",
    val videoId: String? = null,
    val durationSec: Int = 0,
)

/**
 * Imports and exports `.m3u8`/`.m3u`, `.json`, and `.csv` playlists cleanly.
 */
object PlaylistFileCodec {

    private val json = Json {
        ignoreUnknownKeys = true
        prettyPrint = true
    }

    fun exportM3u8(name: String, tracks: List<MooziacTrack>): String = buildString {
        appendLine("#EXTM3U")
        appendLine("#PLAYLIST:$name")
        tracks.forEach { t ->
            appendLine("#EXTINF:${t.durationSec},${t.artist} - ${t.title}")
            if (t.isLocal && !t.localUri.isNullOrBlank()) {
                appendLine(t.localUri)
            } else {
                appendLine("https://music.youtube.com/watch?v=${t.id}")
            }
        }
    }

    fun exportJson(tracks: List<MooziacTrack>): String {
        val entries = tracks.map {
            ImportedTrackEntry(
                title = it.title,
                artist = it.artist,
                videoId = if (it.isLocal) null else it.id,
                durationSec = it.durationSec,
            )
        }
        return json.encodeToString(entries)
    }

    fun exportCsv(tracks: List<MooziacTrack>): String = buildString {
        appendLine("Title,Artist,Album,DurationSec,VideoId")
        tracks.forEach { t ->
            val q = { s: String -> "\"${s.replace("\"", "\"\"")}\"" }
            appendLine("${q(t.title)},${q(t.artist)},${q(t.album)},${t.durationSec},${q(if (t.isLocal) "" else t.id)}")
        }
    }

    fun extractPlaylistName(content: String, extensionHint: String): String? {
        val ext = extensionHint.lowercase().trimStart('.')
        if (ext == "json" || content.trimStart().startsWith("{")) {
            val root = runCatching { json.parseToJsonElement(content).jsonObject }.getOrNull()
            val name = root?.get("name")?.jsonPrimitive?.content
                ?: root?.get("playlistName")?.jsonPrimitive?.content
                ?: root?.get("title")?.jsonPrimitive?.content
            return name?.trim()?.takeIf { it.isNotEmpty() }
        }
        for (raw in content.lines()) {
            val line = raw.trim()
            if (line.startsWith("#PLAYLIST:", ignoreCase = true)) {
                return line.substringAfter(":").trim().takeIf { it.isNotEmpty() }
            }
            if (line.isNotEmpty() && !line.startsWith("#")) break
        }
        return null
    }

    fun parse(content: String, extensionHint: String): List<ImportedTrackEntry> {
        val ext = extensionHint.lowercase().trimStart('.')
        return when {
            ext == "json" || content.trimStart().startsWith("[") || content.trimStart().startsWith("{") -> parseJson(content)
            ext == "csv" -> parseCsv(content)
            else -> parseM3u(content)
        }
    }

    private fun parseM3u(content: String): List<ImportedTrackEntry> {
        val out = mutableListOf<ImportedTrackEntry>()
        var pendingMeta: Triple<String, String, Int>? = null
        for (raw in content.lines()) {
            val line = raw.trim()
            if (line.isEmpty() || line == "#EXTM3U" || line.startsWith("#PLAYLIST:")) continue
            if (line.startsWith("#EXTINF:")) {
                val durStr = line.substringAfter("#EXTINF:").substringBefore(",").trim()
                val dur = durStr.toIntOrNull()?.coerceAtLeast(0) ?: 0
                val info = line.substringAfter(",")
                val parts = info.split(" - ", limit = 2)
                pendingMeta = if (parts.size == 2) Triple(parts[1].trim(), parts[0].trim(), dur) else Triple(info.trim(), "", dur)
            } else if (!line.startsWith("#")) {
                val ytId = Regex("""(?:v=|youtu\.be/)([A-Za-z0-9_-]{11})""").find(line)?.groupValues?.get(1)
                val meta = pendingMeta
                pendingMeta = null
                out += ImportedTrackEntry(
                    title = meta?.first ?: line.substringAfterLast('/'),
                    artist = meta?.second ?: "",
                    videoId = ytId,
                    durationSec = meta?.third ?: 0,
                )
            }
        }
        return out
    }

    private fun parseJson(content: String): List<ImportedTrackEntry> {
        val root = runCatching { json.parseToJsonElement(content) }.getOrNull() ?: return emptyList()
        val arr = runCatching { root.jsonArray }.getOrNull()
            ?: root.jsonObject["tracks"]?.jsonArray
            ?: return emptyList()

        return arr.mapNotNull { el ->
            val o = el.jsonObject
            val title = o["title"]?.jsonPrimitive?.content ?: o["name"]?.jsonPrimitive?.content ?: return@mapNotNull null
            val artist = o["artist"]?.jsonPrimitive?.content ?: o["artists"]?.jsonPrimitive?.content ?: ""
            val vid = o["videoId"]?.jsonPrimitive?.content ?: o["ytVideoId"]?.jsonPrimitive?.content
            ImportedTrackEntry(title = title, artist = artist, videoId = vid)
        }
    }

    private fun parseCsv(content: String): List<ImportedTrackEntry> {
        val lines = content.lines().filter { it.isNotBlank() }
        if (lines.size <= 1) return emptyList()
        val header = splitCsvRow(lines.first()).map { it.lowercase() }
        val titleIdx = header.indexOfFirst { "track" in it || "title" in it }.coerceAtLeast(0)
        val artistIdx = header.indexOfFirst { "artist" in it }
        val vidIdx = header.indexOfFirst { "videoid" in it || "video_id" in it }

        return lines.drop(1).mapNotNull { row ->
            val cols = splitCsvRow(row)
            val title = cols.getOrNull(titleIdx)?.trim()?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val artist = if (artistIdx >= 0) cols.getOrNull(artistIdx)?.trim().orEmpty() else ""
            val vid = if (vidIdx >= 0) cols.getOrNull(vidIdx)?.trim()?.takeIf { it.length == 11 } else null
            ImportedTrackEntry(title = title, artist = artist, videoId = vid)
        }
    }

    private fun splitCsvRow(line: String): List<String> {
        val cols = mutableListOf<String>()
        val sb = StringBuilder()
        var inQuotes = false
        for (ch in line) {
            when {
                ch == '"' -> inQuotes = !inQuotes
                ch == ',' && !inQuotes -> {
                    cols += sb.toString()
                    sb.clear()
                }
                else -> sb.append(ch)
            }
        }
        cols += sb.toString()
        return cols
    }
}
