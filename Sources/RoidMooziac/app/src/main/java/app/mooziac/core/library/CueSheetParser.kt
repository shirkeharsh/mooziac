package app.mooziac.core.library

import app.mooziac.core.data.MooziacTrack
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction

data class CueTrack(
    val number: Int,
    val title: String,
    val performer: String,
    val fileName: String,
    val startMs: Long,
    val endMs: Long = -1L,
)

data class CueSheet(
    val albumTitle: String,
    val albumPerformer: String,
    val tracks: List<CueTrack>,
    val detectedEncoding: String,
)

data class FolderNode(
    val name: String,
    val path: String,
    val subfolders: List<FolderNode>,
    val tracks: List<MooziacTrack>,
) {
    val totalTracks: Int
        get() = tracks.size + subfolders.sumOf { it.totalTracks }

    fun allTracksRecursive(): List<MooziacTrack> =
        tracks + subfolders.flatMap { it.allTracksRecursive() }
}

object CueSheetParser {
    private val CANDIDATE_CHARSETS = listOf(
        "windows-1251",
        "GBK",
        "Shift_JIS",
        "EUC-KR",
        "windows-1252",
    )

    private val QUOTED_RE = Regex("\"([^\"]*)\"")
    private val INDEX_RE = Regex("""INDEX\s+(\d+)\s+(\d+):(\d+):(\d+)""", RegexOption.IGNORE_CASE)
    private val TRACK_RE = Regex("""TRACK\s+(\d+)\s+AUDIO""", RegexOption.IGNORE_CASE)

    /** Decodes raw bytes with BOM -> strict UTF-8 -> scored legacy charset fallback (cp1251/GBK/Shift-JIS). */
    fun decodeWithEncodingFallback(bytes: ByteArray): Pair<String, String> {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) {
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8) to "UTF-8"
        }
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE) to "UTF-16LE"
        }
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE) to "UTF-16BE"
        }
        strictDecode(bytes, Charsets.UTF_8)?.let { return it to "UTF-8" }

        var bestText: String? = null
        var bestName = "windows-1252"
        var bestScore = Int.MIN_VALUE

        for (name in CANDIDATE_CHARSETS) {
            val charset = runCatching { Charset.forName(name) }.getOrNull() ?: continue
            val decoded = strictDecode(bytes, charset) ?: continue
            val score = scoreDecodedText(decoded, name)
            if (score > bestScore) {
                bestScore = score
                bestText = decoded
                bestName = name
            }
        }
        return (bestText ?: String(bytes, Charsets.UTF_8)) to bestName
    }

    private fun strictDecode(bytes: ByteArray, charset: Charset): String? = runCatching {
        val decoder = charset.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        decoder.decode(ByteBuffer.wrap(bytes)).toString()
    }.getOrNull()

    private fun scoreDecodedText(text: String, charsetName: String): Int {
        var score = 0
        var cjk = 0
        var kana = 0
        var hangul = 0
        var cyrillic = 0
        var cyrillicLower = 0
        var cyrillicUpper = 0
        var highLatin = 0
        for (ch in text) {
            when {
                ch == '\uFFFD' -> score -= 50
                ch.code < 0x20 && ch != '\n' && ch != '\r' && ch != '\t' -> score -= 30
                ch in '\u0400'..'\u04FF' -> {
                    cyrillic++
                    if (ch in '\u0430'..'\u044F' || ch == '\u0451') cyrillicLower++
                    else if (ch in '\u0410'..'\u042F' || ch == '\u0401') cyrillicUpper++
                    score += 3
                }
                ch in '\u3040'..'\u30FF' -> {
                    kana++
                    score += 11
                }
                ch in '\uAC00'..'\uD7AF' -> {
                    hangul++
                    score += 9
                }
                ch in '\u4E00'..'\u9FFF' -> {
                    cjk++
                    score += 8
                }
                ch in '\u00C0'..'\u00FF' -> {
                    highLatin++
                    score += 1
                }
                ch in '\uFF61'..'\uFF9F' -> score -= 2 // half-width katakana rarely appears in real CUE headers
                ch.code in 0x0080..0x00BF -> score -= 2
            }
        }
        // Tie-breakers so script matches prefer the canonical charset.
        when (charsetName) {
            "windows-1251" -> if (cyrillic > 0) {
                score += if (cyrillicLower >= cyrillicUpper) 25 else -25
            }
            "Shift_JIS" -> if (kana > 0 && hangul == 0) score += 45
            "GBK" -> if (cjk > 0 && kana == 0 && hangul == 0) score += 30
            "EUC-KR" -> if (hangul > 0 && hangul >= cjk * 2) score += 35
            "windows-1252" -> if (highLatin > 0 && cjk == 0 && cyrillic == 0 && kana == 0) score += 5
        }
        return score
    }

    fun parseFile(file: File, audioDurationMs: Long = -1L): CueSheet =
        parseBytes(file.readBytes(), audioDurationMs)

    fun parseBytes(bytes: ByteArray, audioDurationMs: Long = -1L): CueSheet {
        val (text, encoding) = decodeWithEncodingFallback(bytes)
        return parse(text, audioDurationMs, encoding)
    }

    fun parse(content: String, audioDurationMs: Long = -1L, encoding: String = "UTF-8"): CueSheet {
        var albumTitle = ""
        var albumPerformer = ""
        var currentFile = ""
        var inTrack = false
        var trackNum = 0
        var trackTitle = ""
        var trackPerformer = ""
        var trackStartMs = -1L
        val rawTracks = mutableListOf<CueTrack>()

        fun flushTrack() {
            if (inTrack && trackStartMs >= 0L) {
                rawTracks += CueTrack(
                    number = trackNum,
                    title = trackTitle.ifBlank { "Track %02d".format(trackNum) },
                    performer = trackPerformer.ifBlank { albumPerformer },
                    fileName = currentFile,
                    startMs = trackStartMs,
                )
            }
            trackTitle = ""
            trackPerformer = ""
            trackStartMs = -1L
        }

        content.lineSequence().forEach { rawLine ->
            val line = rawLine.trim()
            if (line.isEmpty()) return@forEach
            val upper = line.uppercase()
            when {
                upper.startsWith("FILE ") -> {
                    flushTrack()
                    inTrack = false
                    currentFile = QUOTED_RE.find(line)?.groupValues?.get(1)
                        ?: line.substringAfter(' ').substringBeforeLast(' ').trim()
                }
                TRACK_RE.matches(line) -> {
                    flushTrack()
                    inTrack = true
                    trackNum = TRACK_RE.find(line)?.groupValues?.get(1)?.toIntOrNull() ?: (rawTracks.size + 1)
                }
                upper.startsWith("TITLE ") -> {
                    val v = extractValue(line)
                    if (inTrack) trackTitle = v else albumTitle = v
                }
                upper.startsWith("PERFORMER ") -> {
                    val v = extractValue(line)
                    if (inTrack) trackPerformer = v else albumPerformer = v
                }
                inTrack && upper.startsWith("INDEX ") -> {
                    val m = INDEX_RE.find(line) ?: return@forEach
                    val idx = m.groupValues[1].toIntOrNull() ?: return@forEach
                    if (idx == 1 || (idx == 0 && trackStartMs < 0L)) {
                        val mm = m.groupValues[2].toLong()
                        val ss = m.groupValues[3].toLong()
                        val ff = m.groupValues[4].toLong()
                        val ms = ((mm * 60L + ss) * 75L + ff) * 1000L / 75L
                        if (idx == 1 || trackStartMs < 0L) trackStartMs = ms
                    }
                }
            }
        }
        flushTrack()

        val resolved = rawTracks.mapIndexed { i, track ->
            val nextSameFile = rawTracks.getOrNull(i + 1)?.takeIf {
                it.fileName.equals(track.fileName, ignoreCase = true)
            }
            val endMs = when {
                nextSameFile != null -> nextSameFile.startMs
                audioDurationMs > track.startMs -> audioDurationMs
                else -> -1L
            }
            track.copy(endMs = endMs)
        }
        return CueSheet(
            albumTitle = albumTitle,
            albumPerformer = albumPerformer,
            tracks = resolved,
            detectedEncoding = encoding,
        )
    }

    private fun extractValue(line: String): String =
        QUOTED_RE.find(line)?.groupValues?.get(1)?.trim()
            ?: line.substringAfter(' ').trim()

    /** Builds a recursive folder tree preserving the exact directory hierarchy of local tracks. */
    fun buildFolderTree(tracks: List<MooziacTrack>): FolderNode {
        class MutableNode(val name: String, val path: String) {
            val dirs = sortedMapOf<String, MutableNode>(String.CASE_INSENSITIVE_ORDER)
            val songs = mutableListOf<MooziacTrack>()
            fun freeze(): FolderNode = FolderNode(
                name = name,
                path = path,
                subfolders = dirs.values.map { it.freeze() },
                tracks = songs.sortedWith(compareBy({ it.cueStartMs }, { it.title.lowercase() })),
            )
        }

        val root = MutableNode("Folders", "")
        for (track in tracks) {
            val parts = track.folderPath
                .replace('\\', '/')
                .split('/')
                .map { it.trim() }
                .filter { it.isNotEmpty() }
            var cursor = root
            var builtPath = ""
            for (part in parts) {
                builtPath = if (builtPath.isEmpty()) part else "$builtPath/$part"
                cursor = cursor.dirs.getOrPut(part) { MutableNode(part, builtPath) }
            }
            cursor.songs += track
        }
        return root.freeze()
    }
}
