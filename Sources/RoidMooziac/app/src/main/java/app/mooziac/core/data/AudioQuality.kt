package app.mooziac.core.data

enum class AudioQuality(val label: String, val targetKbps: Int? = null, val shortLabel: String = label) {
    AUTOMATIC("Automatic", null, "Automatic"),
    SAVER("Data Saver (48 kbps)", 48, "Data Saver"),
    LOW("Low (72 kbps)", 72, "Low"),
    NORMAL("Normal (128 kbps)", 128, "Normal"),
    HIGH("High (160 kbps)", 160, "High"),
    BEST("Best (up to 256 kbps)", null, "Best"),
    LOSSLESS("Highest (256+ kbps / FLAC if available)", null, "Highest");

    fun resolve(metered: Boolean, downstreamKbps: Int): AudioQuality = when {
        this != AUTOMATIC -> this
        downstreamKbps in 1..255 -> SAVER
        downstreamKbps in 256..512 -> LOW
        metered -> NORMAL
        else -> BEST
    }

    // Allow small variations around nominal rates before falling back to a lower tier.
    fun rank(kbps: Int): Int {
        if (kbps <= 0) return Int.MAX_VALUE
        val target = targetKbps ?: return -kbps
        return if (kbps <= target + target / 10) kotlin.math.abs(target - kbps) else kbps
    }
}

fun isLosslessCodec(codec: String): Boolean =
    codec.contains("flac", true) || codec.contains("alac", true)

fun AudioQuality.sourceSelector(): String = targetKbps?.let {
    "ba[abr<=${it + it / 10}]/wa"
} ?: "ba"
