package app.mooziac.core.spotify

import java.text.Normalizer
import kotlin.math.abs

/** Pure scoring of a YouTube Music search result against a Spotify track. */
object SpotifyMatcher {
    data class Candidate(val title: String, val artists: String, val durationSec: Int)

    private val noiseBrackets = Regex("""[(\[][^)\]]*\b(from|feat\.?|ft\.?|with|remaster(ed)?|official)\b[^)\]]*[)\]]""")
    private val noiseSuffix = Regex("""\s[-–]\s.*\b(from|remaster(ed)?|feat\.?)\b.*$""")
    private val accents = Regex("[\\u0300-\\u036f]")
    private val separators = Regex("""[^\p{L}\p{M}\p{N}]+""")
    private val versions = listOf("remix", "live", "acoustic", "karaoke", "instrumental", "slowed", "reverb", "lofi", "cover", "sped")

    private fun words(value: String): List<String> =
        Normalizer.normalize(value.lowercase(), Normalizer.Form.NFD)
            .replace(accents, "")
            .split(separators)
            .filter { it.isNotEmpty() }

    private fun titleWords(value: String): Set<String> =
        words(value.lowercase().replace(noiseBrackets, " ").replace(noiseSuffix, "")).toSet()

    /** Returns null when the candidate is not convincingly the same song. */
    fun score(title: String, artists: List<String>, durationSec: Int, candidate: Candidate): Double? {
        val wanted = titleWords(title)
        val found = titleWords(candidate.title)
        if (wanted.isEmpty() || found.isEmpty()) return null
        val titleScore = wanted.intersect(found).size.toDouble() / maxOf(wanted.size, found.size)
        if (titleScore < 0.5) return null

        val haystack = " " + words(candidate.artists).joinToString(" ") + " "
        val artistScore = if (artists.any { name ->
                val needle = words(name).joinToString(" ")
                needle.isNotEmpty() && haystack.contains(" $needle ")
            }) 1.0 else 0.0

        val durationScore = if (durationSec <= 0 || candidate.durationSec <= 0) 0.5 else {
            val diff = abs(durationSec - candidate.durationSec)
            when {
                diff <= 3 -> 1.0
                diff <= 10 -> 0.6
                diff <= 30 -> 0.2
                else -> 0.0
            }
        }

        val wantedAll = words(title).toSet()
        val foundAll = words(candidate.title).toSet()
        val wrongVersion = versions.any { (it in wantedAll) != (it in foundAll) }

        val total = 0.55 * titleScore + 0.30 * artistScore + 0.15 * durationScore - if (wrongVersion) 0.25 else 0.0
        return total.takeIf { it >= 0.6 }
    }
}
