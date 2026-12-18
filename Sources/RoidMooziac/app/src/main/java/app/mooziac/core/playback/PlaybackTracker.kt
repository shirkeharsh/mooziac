package app.mooziac.core.playback

/** One tracker per queue entry. Switching between music and video parks it with its queue. */
internal class PlaybackTracker(val startedAtSec: Long = System.currentTimeMillis() / 1000L) {
    private var engaged = false
    private var scrobbled = false

    fun takeEngagement(position: Long, duration: Long): Boolean {
        val threshold = minOf(20_000L, duration * 3 / 10).coerceAtLeast(5_000L)
        if (engaged || position < threshold) return false
        engaged = true
        return true
    }

    fun takeScrobble(position: Long, duration: Long): Boolean {
        if (scrobbled || duration <= 30_000L || position < minOf(duration / 2, 240_000L)) return false
        scrobbled = true
        return true
    }
}
