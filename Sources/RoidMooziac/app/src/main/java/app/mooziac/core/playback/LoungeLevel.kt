package app.mooziac.core.playback

import java.nio.ByteBuffer
import kotlin.math.sqrt

/** Read-only tap on decoded music. No microphone, allocations or changes to the playback buffer. */
internal class LoungeLevel {
    companion object {
        @Volatile var listener: LoungeLevel? = null
    }

    @Volatile private var rms = 0f
    @Volatile private var lastSample = 0L

    fun sample(pcm: ByteBuffer, floating: Boolean) {
        val width = if (floating) 4 else 2
        val samples = pcm.remaining() / width
        if (samples == 0) return
        val count = minOf(samples, 96)
        val step = (samples / count) or 1
        var squares = 0f
        var i = 0
        var n = 0
        while (i < samples && n < count) {
            val offset = pcm.position() + i * width
            val value = if (floating) pcm.getFloat(offset) else pcm.getShort(offset) / 32768f
            if (value.isFinite()) squares += value * value
            i += step
            n++
        }
        val level = (sqrt(squares / n) * 3.2f).coerceIn(0f, 1f)
        rms = maxOf(level, rms * 0.87f)
        lastSample = System.nanoTime()
    }

    fun read(): Float = if (System.nanoTime() - lastSample > 300_000_000L) 0f else rms
}
