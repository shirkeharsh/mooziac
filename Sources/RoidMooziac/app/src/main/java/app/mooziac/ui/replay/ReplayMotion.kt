package app.mooziac.ui.replay

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.util.TreeMap
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.sin

enum class ReplayHapticStrength(val weight: Int) {
    TICK(1),
    TAP(2),
    SLAM(3),
}

/**
 * Sorted timeline of haptic beats scheduled directly by each slide's animations.
 * Each frame emits at most ONE strongest beat across `(afterMs, untilMs]` so the
 * motor never buzzes muddily or lags behind the visuals.
 */
class ReplayHapticBeats {
    private val timeline = TreeMap<Long, ReplayHapticStrength>()

    fun schedule(atMs: Long, strength: ReplayHapticStrength) {
        val current = timeline[atMs]
        if (current == null || strength.weight > current.weight) {
            timeline[atMs] = strength
        }
    }

    fun strongestBetween(afterMs: Float, untilMs: Float): ReplayHapticStrength? {
        if (untilMs <= afterMs) return null
        val from = floor(afterMs).toLong() + 1L
        val to = floor(untilMs).toLong()
        if (to < from) return null
        return timeline.subMap(from, true, to, true).values.maxByOrNull { it.weight }
    }
}

/**
 * Single shared monotonic clock for an entire Replay slide.
 * All layers read `elapsedMs()` strictly inside `graphicsLayer` lambdas, so zero
 * recomposition occurs per frame and press-and-hold freezes visuals + haptics together.
 */
class ReplaySlideClock(
    val elapsedMs: () -> Float,
    val reduceMotion: Boolean,
    val beats: ReplayHapticBeats? = null,
) {
    fun beat(atMs: Long, strength: ReplayHapticStrength) {
        beats?.schedule(atMs, strength)
    }
}

val LocalReplayClock = compositionLocalOf { ReplaySlideClock({ Float.MAX_VALUE }, reduceMotion = true) }

fun replayWindow(t: Float, startMs: Long, durationMs: Long): Float =
    ((t - startMs) / durationMs.coerceAtLeast(1L)).coerceIn(0f, 1f)

fun replayEaseOutCubic(x: Float): Float {
    val inv = 1f - x
    return 1f - inv * inv * inv
}

fun replayEaseOutBack(x: Float, overshoot: Float = 1.70158f): Float {
    val c3 = overshoot + 1f
    val y = x - 1f
    return 1f + c3 * y * y * y + overshoot * y * y
}

/** Smooth overshoot entrance driven exclusively inside a GPU `graphicsLayer`. */
fun Modifier.replayEnter(
    clock: ReplaySlideClock,
    startMs: Long,
    durationMs: Long = 520L,
    fromY: Dp = 32.dp,
    fromScale: Float = 0.94f,
    haptic: ReplayHapticStrength? = ReplayHapticStrength.TICK,
): Modifier {
    if (haptic != null) clock.beat(startMs + (durationMs * 45L) / 100L, haptic)
    return graphicsLayer {
        val p = replayWindow(clock.elapsedMs(), startMs, durationMs)
        alpha = replayEaseOutCubic((p * 1.6f).coerceAtMost(1f))
        if (clock.reduceMotion) return@graphicsLayer
        val e = replayEaseOutBack(p)
        translationY = fromY.toPx() * (1f - e)
        val s = fromScale + (1f - fromScale) * e
        scaleX = s
        scaleY = s
    }
}

/** Hero reveal impact: drops from oversized scale and settles with a damped sine shake. */
fun Modifier.replaySlam(
    clock: ReplaySlideClock,
    startMs: Long,
    durationMs: Long = 460L,
    fromScale: Float = 2.1f,
): Modifier {
    clock.beat(startMs + (durationMs * 60L) / 100L, ReplayHapticStrength.SLAM)
    return graphicsLayer {
        val t = clock.elapsedMs()
        val p = replayWindow(t, startMs, durationMs)
        alpha = replayEaseOutCubic((p * 2.2f).coerceAtMost(1f))
        if (clock.reduceMotion) return@graphicsLayer
        val s = fromScale + (1f - fromScale) * replayEaseOutBack(p, overshoot = 1.2f)
        scaleX = s
        scaleY = s
        val after = t - startMs - durationMs
        if (after in 0f..360f) {
            val decay = exp(-after / 90f)
            translationX = sin(after / 14f) * 12.dp.toPx() * decay
            rotationZ = sin(after / 19f) * 2.0f * decay
        } else {
            translationX = 0f
            rotationZ = 0f
        }
    }
}

class ReplayHapticPlayer(context: Context) {
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }

    fun play(strength: ReplayHapticStrength, view: View?) {
        val vib = vibrator
        if (vib != null && vib.hasVibrator() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val effect = when (strength) {
                ReplayHapticStrength.SLAM -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        VibrationEffect.createPredefined(VibrationEffect.EFFECT_HEAVY_CLICK)
                    } else {
                        VibrationEffect.createOneShot(28L, 235)
                    }
                }
                ReplayHapticStrength.TAP -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK)
                    } else {
                        VibrationEffect.createOneShot(14L, 160)
                    }
                }
                ReplayHapticStrength.TICK -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK)
                    } else {
                        VibrationEffect.createOneShot(8L, 90)
                    }
                }
            }
            runCatching { vib.vibrate(effect) }
            return
        }
        view?.performHapticFeedback(
            when (strength) {
                ReplayHapticStrength.SLAM -> HapticFeedbackConstants.LONG_PRESS
                ReplayHapticStrength.TAP -> HapticFeedbackConstants.VIRTUAL_KEY
                ReplayHapticStrength.TICK -> HapticFeedbackConstants.CLOCK_TICK
            },
        )
    }
}
