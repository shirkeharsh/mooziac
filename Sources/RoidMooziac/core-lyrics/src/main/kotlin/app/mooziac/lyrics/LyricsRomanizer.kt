package app.mooziac.lyrics

import java.text.Normalizer

/**
 * Offline lyrics romanization helper. Uses ICU Transliterator on Android 10+ (API 29+)
 * via reflection so core-lyrics stays pure JVM compatible and zero-dependency.
 */
object LyricsRomanizer {
    private val combiningMarks = Regex("\\p{InCombiningDiacriticalMarks}+")

    fun needsRomanization(text: String): Boolean {
        for (ch in text) {
            val code = ch.code
            if (code > 0x024F && code !in 0x2000..0x206F && code !in 0xFE00..0xFE0F) {
                return true
            }
        }
        return false
    }

    fun romanize(text: String): String {
        if (text.isBlank() || !needsRomanization(text)) return text
        val icuResult = runCatching {
            val cls = Class.forName("android.icu.text.Transliterator")
            val getInstance = cls.getMethod("getInstance", String::class.java)
            val transliterate = cls.getMethod("transliterate", String::class.java)
            val instance = getInstance.invoke(null, "Any-Latin; Latin-ASCII")
            transliterate.invoke(instance, text) as? String
        }.getOrNull()

        if (!icuResult.isNullOrBlank()) return icuResult.trim()
        return Normalizer.normalize(text, Normalizer.Form.NFD)
            .replace(combiningMarks, "")
            .trim()
            .ifEmpty { text }
    }
}
