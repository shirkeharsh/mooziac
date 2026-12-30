package app.mooziac.core.playback

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

/**
 * Curated AutoEQ headphone presets, ReplayGain / loudnessDb gain math,
 * equal-power crossfade curves, and Smart Shuffle (unplayed-priority) tracking.
 */
data class AutoEqPreset(
    val id: String,
    val name: String,
    val gainsDb10Band: FloatArray,
) {
    companion object {
        val builtIn: List<AutoEqPreset> = listOf(
            AutoEqPreset("flat", "Reference Flat", floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f)),
            AutoEqPreset("airpods_pro_2", "AirPods Pro 2 (Harman)", floatArrayOf(1.5f, 1.0f, 0f, -1.0f, -0.5f, 0.5f, 1.5f, 1.0f, 0f, -0.5f)),
            AutoEqPreset("sony_xm5", "Sony WH-1000XM5 (Balanced)", floatArrayOf(-2.5f, -3.0f, -2.0f, 0f, 1.0f, 1.5f, 2.0f, 1.5f, 0.5f, 0f)),
            AutoEqPreset("sony_xm4", "Sony WH-1000XM4 (Balanced)", floatArrayOf(-3.0f, -3.5f, -2.5f, 0f, 1.2f, 1.8f, 2.2f, 1.8f, 0.8f, 0f)),
            AutoEqPreset("vocal_clarity", "Vocal Clarity", floatArrayOf(-1.5f, -1.0f, -0.5f, 0.5f, 1.5f, 2.5f, 3.0f, 2.0f, 1.0f, 0.5f)),
            AutoEqPreset("late_night", "Late Night Warm", floatArrayOf(2.0f, 1.5f, 0.8f, 0.2f, 0f, -0.5f, -1.2f, -1.8f, -2.0f, -2.2f)),
        )
    }
}

object AudioDspMath {
    /** Converts InnerTube / ReplayGain loudnessDb into a safe linear gain factor in [0.25, 1.75]. */
    fun linearGainFromLoudnessDb(db: Double?, targetDb: Double = -14.0): Float {
        if (db == null || !db.isFinite()) return 1f
        val delta = (targetDb - db).coerceIn(-12.0, 5.0)
        return 10.0.pow(delta / 20.0).coerceIn(0.25, 1.75).toFloat()
    }

    /** Equal-power crossfade pair (outgoing, incoming) for normalized progress t in [0, 1]. */
    fun equalPowerFade(progress: Double): Pair<Float, Float> {
        val clamped = progress.coerceIn(0.0, 1.0)
        val angle = clamped * (PI / 2.0)
        return cos(angle).toFloat() to sin(angle).toFloat()
    }
}

/** Tracks played IDs so Shuffle plays every item in a queue before repeating any song. */
class SmartShuffleTracker {
    private val played = HashSet<String>()

    @Synchronized
    fun markPlayed(trackId: String) {
        played.add(trackId)
    }

    @Synchronized
    fun reset() {
        played.clear()
    }

    @Synchronized
    fun pickNextIndex(trackIds: List<String>, currentIndex: Int): Int? {
        if (trackIds.isEmpty()) return null
        if (trackIds.size == 1) return 0

        val unplayed = trackIds.indices.filter { it != currentIndex && trackIds[it] !in played }
        if (unplayed.isNotEmpty()) {
            val pick = unplayed[Random.nextInt(unplayed.size)]
            played.add(trackIds[pick])
            return pick
        }
        played.clear()
        if (currentIndex in trackIds.indices) played.add(trackIds[currentIndex])
        val pool = trackIds.indices.filter { it != currentIndex }
        val pick = pool[Random.nextInt(pool.size)]
        played.add(trackIds[pick])
        return pick
    }
}
