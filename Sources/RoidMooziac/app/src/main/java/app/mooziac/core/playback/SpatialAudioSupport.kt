package app.mooziac.core.playback

import android.content.Context
import android.media.AudioManager
import android.media.MediaCodecList
import android.media.Spatializer
import android.os.Build
import java.util.concurrent.Executors

data class SpatialAudioStatus(
    val supportsEac3Joc: Boolean = false,
    val supportsAc4: Boolean = false,
    val supportsEac3: Boolean = false,
    val spatializerAvailable: Boolean = false,
    val spatializerEnabled: Boolean = false,
    val headTrackerAvailable: Boolean = false,
) {
    val supportsDolbyAtmos: Boolean
        get() = supportsEac3Joc || supportsAc4

    fun summaryLine(): String {
        val parts = mutableListOf<String>()
        if (supportsDolbyAtmos) {
            parts.add("Dolby Atmos decoder ready")
        } else if (supportsEac3) {
            parts.add("Dolby Digital+ decoder ready")
        } else {
            parts.add("No hardware Atmos decoder")
        }
        if (spatializerAvailable) {
            parts.add(if (spatializerEnabled) "Spatializer ON" else "Spatializer OFF")
            if (headTrackerAvailable) parts.add("Head tracking")
        }
        return parts.joinToString(" · ")
    }
}

/**
 * Inspects real device Dolby Atmos / AC-4 / E-AC-3 decoder support and Android 12L+ Spatializer status.
 * Decoder lookup runs once on a background thread (similar to LastWave's background Atmos lookup).
 */
object SpatialAudioSupport {
    private const val MIME_EAC3_JOC = "audio/eac3-joc"
    private const val MIME_EAC3 = "audio/eac3"
    private const val MIME_AC4 = "audio/ac4"

    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "mooziac-atmos-probe").apply { isDaemon = true }
    }

    @Volatile
    private var cachedCodecs: Triple<Boolean, Boolean, Boolean>? = null

    fun isDolbyAtmosMime(mimeType: String?): Boolean {
        val m = mimeType?.lowercase() ?: return false
        return m == MIME_EAC3_JOC || m == MIME_AC4 || m.contains("eac3-joc")
    }

    fun formatCodecLabel(mimeType: String?): String? {
        val m = mimeType?.lowercase()?.trim() ?: return null
        return when {
            m == MIME_EAC3_JOC || m.contains("eac3-joc") -> "DOLBY ATMOS"
            m == MIME_AC4 -> "DOLBY ATMOS (AC-4)"
            m == MIME_EAC3 -> "DOLBY DIGITAL+"
            m == "audio/ac3" -> "DOLBY DIGITAL"
            m.contains("flac") -> "FLAC"
            m.contains("alac") -> "ALAC"
            m.contains("wav") || m.contains("vnd.wave") -> "WAV"
            m.contains("aiff") -> "AIFF"
            m.contains("opus") || m.contains("webm") -> "Opus"
            m.contains("vorbis") || m.contains("ogg") -> "Vorbis"
            m.contains("mp4a") || m.contains("aac") || m.contains("m4a") || m == "audio/mp4" -> "AAC"
            m.contains("mpeg") || m.contains("mp3") -> "MP3"
            else -> null
        }
    }

    fun warmUp(context: Context) {
        if (cachedCodecs != null) return
        val appContext = context.applicationContext
        executor.execute {
            query(appContext)
        }
    }

    fun query(context: Context): SpatialAudioStatus {
        val (joc, ac4, eac3) = cachedCodecs ?: detectDecoders().also { cachedCodecs = it }
        var spAvail = false
        var spEnabled = false
        var headTrack = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S_V2) {
            runCatching {
                val am = context.getSystemService(AudioManager::class.java)
                val sp = am?.spatializer
                if (sp != null) {
                    spAvail = sp.isAvailable && sp.immersiveAudioLevel != Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE
                    spEnabled = sp.isEnabled
                    headTrack = sp.isHeadTrackerAvailable
                }
            }
        }

        return SpatialAudioStatus(
            supportsEac3Joc = joc,
            supportsAc4 = ac4,
            supportsEac3 = eac3,
            spatializerAvailable = spAvail,
            spatializerEnabled = spEnabled,
            headTrackerAvailable = headTrack,
        )
    }

    private fun detectDecoders(): Triple<Boolean, Boolean, Boolean> {
        var hasJoc = false
        var hasAc4 = false
        var hasEac3 = false
        runCatching {
            val list = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in list) {
                if (info.isEncoder) continue
                for (type in info.supportedTypes) {
                    when (type.lowercase()) {
                        MIME_EAC3_JOC -> hasJoc = true
                        MIME_AC4 -> hasAc4 = true
                        MIME_EAC3 -> hasEac3 = true
                    }
                }
            }
        }
        return Triple(hasJoc, hasAc4, hasEac3)
    }
}
