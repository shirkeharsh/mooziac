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
 * Multi-provider word & line synced lyrics engine (clean-room implementation).
 * Default priority: Cache -> BetterLyrics (TTML word sync) -> LyricsPlus -> SimpMusic ->
 * LRCLIB -> KuGou -> NetEase -> YouTube Transcript -> lyrics.ovh (plain fallback).
 */
object LyricsSettings {
    val ALL_PROVIDERS = listOf(
        "BetterLyrics",
        "LyricsPlus",
        "SimpMusic",
        "LRCLIB",
        "KuGou",
        "NetEase",
        "YouTube",
        "lyrics.ovh",
    )

    @Volatile var preferWordSync: Boolean = true
    @Volatile var disabledProviders: Set<String> = emptySet()
    @Volatile var lyricsLanguage: String = "" // "" = original song language (completely separate from App Language)
    @Volatile private var loaded = false

    val LYRICS_LANGUAGES = listOf(
        "" to "Original (Song Language)",
        "en" to "English",
        "hi" to "हिन्दी (Hindi)",
        "es" to "Español",
        "pt" to "Português",
        "fr" to "Français",
        "de" to "Deutsch",
        "ja" to "日本語",
        "ko" to "한국어",
        "ar" to "العربية",
        "zh-CN" to "中文 (简体)",
        "ru" to "Русский",
        "id" to "Bahasa Indonesia",
    )

    @Synchronized
    fun load(context: android.content.Context) {
        if (loaded) return
        loaded = true
        val p = context.applicationContext.getSharedPreferences("lyrics_prefs", android.content.Context.MODE_PRIVATE)
        preferWordSync = p.getBoolean("prefer_word_sync", true)
        disabledProviders = p.getStringSet("disabled_providers", emptySet())?.toSet() ?: emptySet()
        lyricsLanguage = p.getString("lyrics_language", "").orEmpty()
    }

    fun setPreferWordSync(context: android.content.Context, value: Boolean) {
        preferWordSync = value
        context.applicationContext.getSharedPreferences("lyrics_prefs", android.content.Context.MODE_PRIVATE)
            .edit().putBoolean("prefer_word_sync", value).apply()
    }

    fun setLyricsLanguage(context: android.content.Context, tag: String) {
        lyricsLanguage = tag
        context.applicationContext.getSharedPreferences("lyrics_prefs", android.content.Context.MODE_PRIVATE)
            .edit().putString("lyrics_language", tag).apply()
    }

    fun setProviderEnabled(context: android.content.Context, provider: String, enabled: Boolean) {
        val next = disabledProviders.toMutableSet().apply {
            if (enabled) remove(provider) else add(provider)
        }
        disabledProviders = next
        context.applicationContext.getSharedPreferences("lyrics_prefs", android.content.Context.MODE_PRIVATE)
            .edit().putStringSet("disabled_providers", next).apply()
    }
}

class UnifiedLyricsEngine(private val db: MooziacDatabase) {

    companion object {
        private val TIMESTAMP_REGEX = Regex("""^\[(\d{1,2}):(\d{2})(?:[.:](\d{2,3}))?\](.*)$""")
        private val AGENT_PREFIX_REGEX = Regex("""^\{agent:[^}]+\}""")
        private val INLINE_STRIP_REGEX = Regex("""<\d{1,2}:\d{2}(?:[.:]\d{2,3})?>""")
        private val INLINE_TAG_REGEX = Regex("""<(\d{1,2}):(\d{2})(?:[.:](\d{2,3}))?>([^<]+)""")
        private val BRACKET_TAG_REGEX = Regex("""\s*[\(\[][^)\]]*[\)\]]""")
        private val TITLE_NOISE_REGEX = Regex("""(?i)\b(official\s*(music\s*)?video|official\s*audio|lyric(s)?\s*video|hd|4k|remaster(ed)?|slowed(\s*\+\s*reverb)?|reverb|lofi|remix|mashup|cover|live|full\s*song|audio|video)\b""")
        private val FEAT_SPLIT_REGEX = Regex("""(?i)\s+(feat\.?|ft\.?|featuring)\s+.*$""")
        private val PLAY_COUNT_REGEX = Regex("""(?i),?\s*[\d.,]+\s*(k|m|b|lakh|lakhs|crore|crores|cr)?\s*(plays?|views?|listeners?)\b.*$""")
        private val ARTIST_SPLIT_REGEX = Regex("""(?i)\s*(,|&| x |\bfeat\.?\b|\bft\.?\b|\|)\s*""")

        /** Strips brackets, feat., Remix/Official Video/Lofi noise for fallback lyrics queries. */
        fun sanitizeTitle(raw: String): String {
            var s = raw.replace(BRACKET_TAG_REGEX, " ")
            s = s.replace(FEAT_SPLIT_REGEX, "")
            s = s.substringBefore(" | ").substringBefore(" - ")
            s = s.replace(TITLE_NOISE_REGEX, " ")
            return s.replace(Regex("""\s+"""), " ").trim().ifBlank { raw.trim() }
        }

        /** Strips play counts ("4.2 lakh plays", "12M views") and returns the primary artist. */
        fun sanitizeArtist(raw: String): String {
            val noCounts = raw.replace(PLAY_COUNT_REGEX, "").trim()
            val primary = noCounts.split(ARTIST_SPLIT_REGEX).firstOrNull()?.trim().orEmpty()
            return primary.ifBlank { noCounts.ifBlank { raw.trim() } }
        }
    }

    suspend fun fetchLyrics(
        videoId: String,
        title: String,
        artist: String,
        album: String,
        durationSec: Int,
    ): LyricsResult? = withContext(Dispatchers.IO) {
        val prefLang = LyricsSettings.lyricsLanguage
        val cleanTitle = sanitizeTitle(title)
        val cleanArtist = sanitizeArtist(artist)
        val cacheKey = "$videoId|${cleanTitle.lowercase()}|${cleanArtist.lowercase()}"
        val disabled = LyricsSettings.disabledProviders
        val wantWordSync = LyricsSettings.preferWordSync

        // Offline-first: check matching sidecar `.lrc` for local audio files before network lookup.
        if (videoId.startsWith("/")) {
            LocalLrcLoader.loadSidecarLrc(videoId)?.let { sidecar ->
                val parsed = parseEnhancedLrc(sidecar)
                if (parsed.isNotEmpty()) {
                    return@withContext LyricsResult(
                        lines = parsed,
                        provider = "Local LRC",
                        hasWordSync = parsed.any { it.words.isNotEmpty() },
                    )
                }
            }
        }

        // Fetch base (original) synced lyrics from cache first
        var baseResult: LyricsResult? = db.loadLyricsCache(cacheKey)?.let { (provider, raw) ->
            if (provider !in disabled) {
                val parsed = parseEnhancedLrc(raw)
                if (parsed.isNotEmpty() && (!wantWordSync || parsed.any { it.words.isNotEmpty() })) {
                    LyricsResult(lines = parsed, provider = provider, hasWordSync = parsed.any { it.words.isNotEmpty() })
                } else null
            } else null
        }

        // Helper to try a list of providers for a given (title, artist) pair
        suspend fun tryProviders(qTitle: String, qArtist: String, includeIdProviders: Boolean): LyricsResult? {
            val list = buildList<Pair<String, suspend () -> String?>> {
                add("BetterLyrics" to { BetterLyrics.getLyrics(qTitle, qArtist, durationSec, album.ifBlank { null }).getOrNull() })
                add("LyricsPlus" to { YouLyPlus.getLyrics(qTitle, qArtist, durationSec, album.ifBlank { null }, id = videoId).getOrNull() })
                if (includeIdProviders) add("SimpMusic" to { SimpMusicLyrics.getLyrics(videoId, durationSec).getOrNull() })
                add("LRCLIB" to { LrcLib.getLyrics(qTitle, qArtist, durationSec, album.ifBlank { null }).getOrNull() })
                add("KuGou" to { KuGou.getLyrics(qTitle, qArtist, durationSec, album.ifBlank { null }).getOrNull() })
                add("NetEase" to { FallbackLyricsProviders.fetchNetEase(qTitle, qArtist, durationSec, preferTranslated = false) })
                if (includeIdProviders) add("YouTube" to { if (videoId.length == 11) YouTube.transcript(videoId).getOrNull() else null })
                add("lyrics.ovh" to { FallbackLyricsProviders.fetchLyricsOvh(qTitle, qArtist) })
            }.filter { (name, _) -> name !in disabled }

            var fallbackBest: Pair<String, Pair<String, List<SyncedLyricLine>>>? = null
            for ((provider, fetcher) in list) {
                val raw = runCatching { fetcher() }.getOrNull()?.takeIf { it.isNotBlank() } ?: continue
                val parsed = parseEnhancedLrc(raw)
                if (parsed.isEmpty()) continue
                val hasWords = parsed.any { it.words.isNotEmpty() }
                if (!wantWordSync || hasWords) {
                    db.saveLyricsCache(cacheKey, provider, raw)
                    return LyricsResult(lines = parsed, provider = provider, hasWordSync = hasWords)
                }
                if (fallbackBest == null) fallbackBest = provider to (raw to parsed)
            }
            return fallbackBest?.let { (provider, pair) ->
                db.saveLyricsCache(cacheKey, provider, pair.first)
                LyricsResult(lines = pair.second, provider = provider, hasWordSync = false)
            }
        }

        if (baseResult == null) {
            val rawArtistClean = artist.replace(PLAY_COUNT_REGEX, "").trim()
            baseResult = tryProviders(title, rawArtistClean, includeIdProviders = true)
        }
        // Fallback retry with cleaned title & primary artist (fixes Remix/feat./multi-artist YT Music tracks!)
        if (baseResult == null && (cleanTitle != title || cleanArtist != artist)) {
            baseResult = tryProviders(cleanTitle, cleanArtist, includeIdProviders = false)
        }

        val resolved = baseResult ?: return@withContext null

        // Optional timestamp-preserving lyrics translation (never wipes lyrics if translation fails!)
        if (prefLang.isBlank()) return@withContext resolved
        val translatedTexts = runCatching {
            FallbackLyricsProviders.translateLines(resolved.lines.map { it.text }, prefLang)
        }.getOrNull() ?: return@withContext resolved

        val localizedLines = resolved.lines.mapIndexed { idx, line ->
            val newText = translatedTexts.getOrNull(idx)
            if (newText.isNullOrBlank()) line else line.copy(text = newText, words = emptyList())
        }
        LyricsResult(
            lines = localizedLines,
            provider = "${resolved.provider} · ${prefLang.uppercase()}",
            hasWordSync = false,
        )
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
