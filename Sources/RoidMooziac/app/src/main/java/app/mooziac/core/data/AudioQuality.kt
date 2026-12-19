package app.mooziac.core.data

enum class AudioQuality(val label: String, val targetKbps: Int? = null) {
    AUTOMATIC("Automatic"),
    SAVER("Data Saver (48 kbps)", 48),
    LOW("Low (72 kbps)", 72),
    NORMAL("Normal (128 kbps)", 128),
    HIGH("High (160 kbps)", 160),
    BEST("Best (up to 256 kbps)"),
    LOSSLESS("Highest (256+ kbps / FLAC if available)");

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
