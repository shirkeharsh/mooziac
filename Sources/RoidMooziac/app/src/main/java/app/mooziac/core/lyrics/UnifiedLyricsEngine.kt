package app.mooziac.core.lyrics

import app.mooziac.core.data.MooziacDatabase
import app.mooziac.innertube.YouTube
import app.mooziac.lyrics.betterlyrics.BetterLyrics
import app.mooziac.lyrics.kugou.KuGou
import app.mooziac.lyrics.lrclib.LrcLib
import app.mooziac.lyrics.simpmusic.SimpMusicLyrics
import app.mooziac.lyrics.youlyplus.YouLyPlus
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

data class LyricWordSpan(
    val text: String,
    val startMs: Long,
    val endMs: Long,
)

data class SyncedLyricLine(
    val startMs: Long,
    val endMs: Long,
    val text: String,
    val words: List<LyricWordSpan> = emptyList(),
    val isBackground: Boolean = false,
)

data class LyricsResult(
    val lines: List<SyncedLyricLine>,
    val provider: String,
    val hasWordSync: Boolean,
)

/**
 * Multi-provider word & line synced lyrics engine for Apple Music Sing UI.
 * Priority: Cache -> BetterLyrics (TTML word sync) -> YouLyPlus -> SimpMusic -> LRCLIB -> KuGou -> YouTube Transcript.
 */
class UnifiedLyricsEngine(private val db: MooziacDatabase) {

    companion object {
        private val TIMESTAMP_REGEX = Regex("""^\[(\d{1,2}):(\d{2})(?:[.:](\d{2,3}))?\](.*)$""")
        private val AGENT_PREFIX_REGEX = Regex("""^\{agent:[^}]+\}""")
        private val INLINE_STRIP_REGEX = Regex("""<\d{1,2}:\d{2}(?:[.:]\d{2,3})?>""")
        private val INLINE_TAG_REGEX = Regex("""<(\d{1,2}):(\d{2})(?:[.:](\d{2,3}))?>([^<]+)""")
    }

    suspend fun fetchLyrics(
        videoId: String,
        title: String,
        artist: String,
        album: String,
        durationSec: Int,
    ): LyricsResult? = withContext(Dispatchers.IO) {
        val cacheKey = "$videoId|${title.lowercase()}|${artist.lowercase()}"
        db.loadLyricsCache(cacheKey)?.let { (provider, raw) ->
            val parsed = parseEnhancedLrc(raw)
            if (parsed.isNotEmpty()) {
                return@withContext LyricsResult(
                    lines = parsed,
                    provider = provider,
                    hasWordSync = parsed.any { it.words.isNotEmpty() },
                )
            }
        }

        val candidates: List<Pair<String, suspend () -> String?>> = listOf(
            "BetterLyrics" to { BetterLyrics.getLyrics(title, artist, durationSec, album.ifBlank { null }).getOrNull() },
            "LyricsPlus" to { YouLyPlus.getLyrics(title, artist, durationSec, album.ifBlank { null }, id = videoId).getOrNull() },
            "SimpMusic" to { SimpMusicLyrics.getLyrics(videoId, durationSec).getOrNull() },
            "LRCLIB" to { LrcLib.getLyrics(title, artist, durationSec, album.ifBlank { null }).getOrNull() },
            "KuGou" to { KuGou.getLyrics(title, artist, durationSec, album.ifBlank { null }).getOrNull() },
            "YouTube" to { if (videoId.length == 11) YouTube.transcript(videoId).getOrNull() else null },
        )

        for ((provider, fetcher) in candidates) {
            val raw = runCatching { fetcher() }.getOrNull()?.takeIf { it.isNotBlank() } ?: continue
            val parsed = parseEnhancedLrc(raw)
            if (parsed.isNotEmpty()) {
                db.saveLyricsCache(cacheKey, provider, raw)
                return@withContext LyricsResult(
                    lines = parsed,
                    provider = provider,
                    hasWordSync = parsed.any { it.words.isNotEmpty() },
                )
            }
        }
        null
    }

    fun parseEnhancedLrc(raw: String): List<SyncedLyricLine> {
        val rawLines = raw.lines()
        val entries = mutableListOf<SyncedLyricLine>()

        var i = 0
        while (i < rawLines.size) {
            val line = rawLines[i].trim()
            val match = TIMESTAMP_REGEX.matchEntire(line)
            if (match == null) {
                i++
                continue
            }

            val min = match.groupValues[1].toLong()
            val sec = match.groupValues[2].toLong()
            val frac = match.groupValues[3]
            val ms = when (frac.length) {
                0 -> 0L
                2 -> frac.toLong() * 10L
                else -> frac.toLong()
            }
            val startMs = min * 60_000L + sec * 1_000L + ms

            var body = match.groupValues[4].trim()
            val isBg = body.startsWith("{bg}")
            if (isBg) body = body.removePrefix("{bg}").trim()
            body = body.replace(AGENT_PREFIX_REGEX, "").trim()

            // Parse inline <mm:ss.xx> enhanced LRC tags if present
            val inlineWords = parseInlineEnhancedWords(body, startMs)
            val cleanText = body.replace(INLINE_STRIP_REGEX, "").trim()

            // Check next line for TTMLParser word timing `<word:startSec:endSec|...>`
            var words = inlineWords
            val nextLine = rawLines.getOrNull(i + 1)?.trim().orEmpty()
            if (nextLine.startsWith("<") && nextLine.endsWith(">") && nextLine.contains("|")) {
                words = parseTtmlWordLine(nextLine.removeSurrounding("<", ">"))
                i++
            }

            entries += SyncedLyricLine(
                startMs = startMs,
                endMs = startMs + 4_000L,
                text = cleanText,
                words = words,
                isBackground = isBg,
            )
            i++
        }

        // If plain unsynced lyrics fallback, synthesize evenly spaced lines
        if (entries.isEmpty() && raw.isNotBlank()) {
            return raw.lines()
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .mapIndexed { idx, line ->
                    SyncedLyricLine(
                        startMs = idx * 3_500L,
                        endMs = (idx + 1) * 3_500L,
                        text = line,
                    )
                }
        }

        return entries.mapIndexed { idx, item ->
            val nextStart = entries.getOrNull(idx + 1)?.startMs ?: (item.startMs + 5_000L)
            item.copy(endMs = nextStart.coerceAtLeast(item.startMs + 500L))
        }
    }

    private fun parseTtmlWordLine(data: String): List<LyricWordSpan> =
        data.split("|").mapNotNull { chunk ->
            val lastColon = chunk.lastIndexOf(':')
            if (lastColon <= 0) return@mapNotNull null
            val secondLastColon = chunk.lastIndexOf(':', lastColon - 1)
            if (secondLastColon <= 0) return@mapNotNull null
            val wordText = chunk.substring(0, secondLastColon)
            val startSec = chunk.substring(secondLastColon + 1, lastColon).toDoubleOrNull() ?: return@mapNotNull null
            val endSec = chunk.substring(lastColon + 1).toDoubleOrNull() ?: (startSec + 0.3)
            LyricWordSpan(
                text = wordText,
                startMs = (startSec * 1000.0).toLong(),
                endMs = (endSec * 1000.0).toLong(),
            )
        }

    private fun parseInlineEnhancedWords(body: String, fallbackStartMs: Long): List<LyricWordSpan> {
        val matches = INLINE_TAG_REGEX.findAll(body).toList()
        if (matches.isEmpty()) return emptyList()

        val starts = matches.map { m ->
            val min = m.groupValues[1].toLong()
            val sec = m.groupValues[2].toLong()
            val frac = m.groupValues[3]
            val ms = if (frac.length == 2) frac.toLong() * 10 else frac.toLongOrNull() ?: 0L
            (min * 60_000L + sec * 1_000L + ms) to m.groupValues[4].trim()
        }.filter { it.second.isNotEmpty() }

        return starts.mapIndexed { idx, (sMs, text) ->
            val eMs = starts.getOrNull(idx + 1)?.first ?: (sMs + 450L)
            LyricWordSpan(text = text, startMs = sMs.coerceAtLeast(fallbackStartMs), endMs = eMs)
        }
    }
}
