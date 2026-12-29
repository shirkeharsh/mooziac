package app.mooziac.flashback

import android.content.Context
import android.database.ContentObserver
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.annotation.RequiresApi
import java.util.TreeMap
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.cbrt
import kotlin.math.floor

/**
 * Razor-crisp, <65ms haptic vocabulary:
 * uses ONLY the 3 genuinely short primitives (TICK ~8ms, LOW_TICK ~10ms, CLICK ~14ms)
 * so every hit snaps cleanly with zero muddy THUD/SPIN smear.
 */
enum class Haptic(val weight: Int) {
    Tick(1),
    Tap(2),
    Select(2),
    SkipNext(2),
    SkipPrevious(2),
    Resume(2),
    Pause(2),
    Slam(3),
}

/**
 * Per-slide TreeMap haptic timeline. Animations register their exact landing ms,
 * and the frame loop plays strongestBetween(lastMs, nowMs) — at most one hit per frame.
 */
class HapticBeats {
    private val map = TreeMap<Long, Haptic>()

    fun clear() = map.clear()

    fun add(atMs: Long, haptic: Haptic) {
        val had = map[atMs]
        if (had == null || haptic.weight > had.weight) map[atMs] = haptic
    }

    fun strongestBetween(afterMs: Float, untilMs: Float): Haptic? {
        if (untilMs <= afterMs) return null
        val from = floor(afterMs).toLong() + 1L
        val to = floor(untilMs).toLong()
        if (to < from) return null
        return map.subMap(from, true, to, true).values.maxByOrNull { it.weight }
    }

    /** Schedules 14 decelerating ticks along easeOutCubic + landing Tap. */
    fun scheduleCountUp(startMs: Long, durationMs: Long, ticks: Int = 14) {
        for (k in 1 until ticks) {
            val p = 1.0 - cbrt(1.0 - k.toDouble() / ticks)
            add(startMs + (durationMs * p).toLong(), Haptic.Tick)
        }
        add(startMs + durationMs, Haptic.Tap)
    }

    /** Schedules exact slide choreography cues directly from flashback_script.json. */
    fun populateForSlide(spec: FlashbackScript.SlideSpec, script: FlashbackScript, heroTitleLen: Int) {
        clear()
        when (spec.id) {
            "tunnel" -> {
                for (ev in script.passEvents) {
                    add(ev.peakMs.toLong(), Haptic.Tick)
                }
                add(script.meta.heroLockTimeMs.toLong(), Haptic.Slam)
            }
            "minutes" -> {
                add(190, Haptic.Tick)
                scheduleCountUp(startMs = 750L, durationMs = 1750L, ticks = 14)
                add(2500L, Haptic.Slam)
            }
            "busiest" -> {
                for (i in 1..10) {
                    add((140 + i * 165).toLong(), Haptic.Tick)
                }
                add(1850L, Haptic.Slam)
            }
            "clock" -> {
                for (i in 0 until 12) add((280 + i * 140).toLong(), Haptic.Tick)
                add(1430L, Haptic.Tap)
                add(2350L, Haptic.Slam)
            }
            "artistReveal" -> {
                for (i in 0..3) add((i * 520L + 120L), Haptic.Tap)
                add(2520L, Haptic.Slam)
            }
            "topArtists", "topSongs" -> {
                for (i in 0..4) add((220L + i * 140L + 207L), Haptic.Tap)
            }
            "songReveal" -> {
                add(1280L, Haptic.Tap)
                add(1640L, Haptic.Tap)
                add(1950L, Haptic.Slam)
                val typed = heroTitleLen.coerceAtMost(16)
                for (i in 1..typed) add(2250L + i * 60L, Haptic.Tick)
            }
            "months" -> {
                for (i in 0 until 6) add((400L + i * 1050L), Haptic.Tap)
            }
            "discovery" -> {
                for (k in 1..12) {
                    val p = k / 12.0
                    add((200 + p * p * 3300).toLong(), Haptic.Tick)
                }
                add(3500L, Haptic.Slam)
            }
            "summary" -> {
                add(350L, Haptic.Tick)
                add(700L, Haptic.Tick)
                add(1050L, Haptic.Slam)
            }
        }
    }
}

private class Beat(val kind: Kind, val scale: Float, val gapMs: Long) {
    enum class Kind(val pulseMs: Long, val amplitude: Int) {
        Tick(8, 110),
        LowTick(10, 95),
        Click(14, 210),
    }
}

private fun rhythmOf(h: Haptic): List<Beat> = when (h) {
    Haptic.Tick -> listOf(Beat(Beat.Kind.Tick, 0.38f, 0))
    Haptic.Tap -> listOf(Beat(Beat.Kind.Click, 0.56f, 0))
    Haptic.Select -> listOf(Beat(Beat.Kind.Tick, 0.42f, 0), Beat(Beat.Kind.Click, 0.78f, 18))
    Haptic.SkipNext -> listOf(
        Beat(Beat.Kind.Tick, 0.42f, 0),
        Beat(Beat.Kind.Tick, 0.58f, 16),
        Beat(Beat.Kind.Click, 0.78f, 16),
    )
    Haptic.SkipPrevious -> listOf(
        Beat(Beat.Kind.Click, 0.78f, 0),
        Beat(Beat.Kind.Tick, 0.58f, 16),
        Beat(Beat.Kind.Tick, 0.42f, 16),
    )
    Haptic.Resume -> listOf(Beat(Beat.Kind.LowTick, 0.52f, 0), Beat(Beat.Kind.Click, 0.88f, 22))
    Haptic.Pause -> listOf(Beat(Beat.Kind.Click, 0.88f, 0), Beat(Beat.Kind.LowTick, 0.42f, 22))
    Haptic.Slam -> listOf(Beat(Beat.Kind.Click, 1.0f, 0), Beat(Beat.Kind.LowTick, 0.65f, 24))
}

class FlashbackHaptics(context: Context) {
    private val app = context.applicationContext
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        app.getSystemService(VibratorManager::class.java)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        app.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }
    private val hasVibrator = vibrator?.hasVibrator() == true
    private val canCompose = hasVibrator && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
        Primitives.supportedBy(vibrator!!)
    private val canScaleAmp = vibrator?.hasAmplitudeControl() == true
    private val compiled = HashMap<Haptic, VibrationEffect>()
    private val systemEnabled = watchSystemHaptics(app)

    fun play(haptic: Haptic) {
        val v = vibrator ?: return
        if (!hasVibrator || !systemEnabled()) return
        val effect = synchronized(compiled) {
            compiled.getOrPut(haptic) { compile(rhythmOf(haptic)) }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            TouchVibration.send(v, effect)
        } else {
            @Suppress("DEPRECATION")
            runCatching { v.vibrate(effect, LEGACY_ATTRS) }
        }
    }

    private fun compile(beats: List<Beat>): VibrationEffect = when {
        canCompose && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> Primitives.compose(beats)
        canScaleAmp -> waveform(beats, coarse = false)
        else -> waveform(if (beats.size > 2) listOf(beats.first(), beats.last()) else beats, coarse = true)
    }

    private fun waveform(beats: List<Beat>, coarse: Boolean): VibrationEffect {
        val timings = LongArray(beats.size * 2)
        val amps = IntArray(beats.size * 2)
        beats.forEachIndexed { i, b ->
            timings[i * 2] = if (coarse) b.gapMs.coerceAtLeast(if (i == 0) 0 else 20) else b.gapMs
            timings[i * 2 + 1] = if (coarse) (b.kind.pulseMs * 2.5f * (0.6f + 0.4f * b.scale)).toLong().coerceIn(18, 40) else b.kind.pulseMs
            amps[i * 2] = 0
            amps[i * 2 + 1] = (b.kind.amplitude * b.scale).toInt().coerceIn(1, 255)
        }
        return if (coarse) VibrationEffect.createWaveform(timings, -1)
        else VibrationEffect.createWaveform(timings, amps, -1)
    }

    fun cancel() {
        runCatching { vibrator?.cancel() }
    }

    @Suppress("DEPRECATION")
    private fun watchSystemHaptics(ctx: Context): () -> Boolean {
        val resolver = ctx.contentResolver
        val uri = Settings.System.getUriFor(Settings.System.HAPTIC_FEEDBACK_ENABLED)
        fun read() = Settings.System.getInt(resolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) != 0
        val flag = AtomicBoolean(read())
        val obs = object : ContentObserver(null) {
            override fun onChange(selfChange: Boolean) { flag.set(read()) }
        }
        runCatching { resolver.registerContentObserver(uri, false, obs) }
        return { flag.get() }
    }

    companion object {
        private val LEGACY_ATTRS by lazy {
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
        }
    }
}

@RequiresApi(Build.VERSION_CODES.R)
private object Primitives {
    fun supportedBy(vibrator: Vibrator): Boolean = runCatching {
        vibrator.areAllPrimitivesSupported(
            VibrationEffect.Composition.PRIMITIVE_TICK,
            VibrationEffect.Composition.PRIMITIVE_CLICK,
        )
    }.getOrDefault(false)

    fun compose(beats: List<Beat>): VibrationEffect {
        var c = VibrationEffect.startComposition()
        beats.forEach { b ->
            val p = when (b.kind) {
                Beat.Kind.Tick -> VibrationEffect.Composition.PRIMITIVE_TICK
                Beat.Kind.Click -> VibrationEffect.Composition.PRIMITIVE_CLICK
                Beat.Kind.LowTick -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    VibrationEffect.Composition.PRIMITIVE_LOW_TICK
                } else VibrationEffect.Composition.PRIMITIVE_TICK
            }
            c = c.addPrimitive(p, b.scale, b.gapMs.toInt())
        }
        return c.compose()
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private object TouchVibration {
    private val attrs: VibrationAttributes = VibrationAttributes.Builder()
        .setUsage(VibrationAttributes.USAGE_TOUCH)
        .build()

    fun send(vibrator: Vibrator, effect: VibrationEffect) {
        runCatching { vibrator.vibrate(effect, attrs) }
    }
}
