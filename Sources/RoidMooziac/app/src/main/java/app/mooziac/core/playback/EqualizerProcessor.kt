package app.mooziac.core.playback

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/** Equalizer state shared by the player and the settings screen. */
object EqSettings {
    val FREQS = floatArrayOf(31f, 62f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
    const val BANDS = 10
    const val MAX_DB = 12f

    @Volatile var enabled = false
    @Volatile var useSystemEq = false
    @Volatile var spatialEnabled = false
    @Volatile var spatialWidth = 0.45f // 0f = normal stereo, 1f = wide spatial soundstage
    @Volatile var preampDb = 0f
    val gains = FloatArray(BANDS)

    private var loaded = false

    @Synchronized
    fun load(context: Context) {
        if (loaded) return
        loaded = true
        val p = context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE)
        enabled = p.getBoolean("on", false)
        useSystemEq = p.getBoolean("sys_mode", false)
        spatialEnabled = p.getBoolean("spatial_on", false)
        spatialWidth = p.getFloat("spatial_width", 0.45f).coerceIn(0f, 1f)
        preampDb = p.getFloat("pre", 0f)
        for (i in 0 until BANDS) gains[i] = p.getFloat("g$i", 0f)
    }

    fun save(context: Context) {
        val e = context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE).edit()
        e.putBoolean("on", enabled)
            .putBoolean("sys_mode", useSystemEq)
            .putBoolean("spatial_on", spatialEnabled)
            .putFloat("spatial_width", spatialWidth)
            .putFloat("pre", preampDb)
        for (i in 0 until BANDS) e.putFloat("g$i", gains[i])
        e.apply()
    }
}

/**
 * 10-band graphic equalizer: one peaking filter per band (octave spacing), run on the raw audio
 * before it reaches the speaker. Changes glide in a little at a time so sliders never click.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class EqualizerProcessor : BaseAudioProcessor() {
    private val cur = FloatArray(EqSettings.BANDS)
    private var curPre = 0f
    private var curSpatial = 0f
    private var rate = 0
    private var dirty = true

    private val b0 = DoubleArray(EqSettings.BANDS)
    private val b1 = DoubleArray(EqSettings.BANDS)
    private val b2 = DoubleArray(EqSettings.BANDS)
    private val a1 = DoubleArray(EqSettings.BANDS)
    private val a2 = DoubleArray(EqSettings.BANDS)
    private val live = BooleanArray(EqSettings.BANDS)
    private var preGain = 1.0

    // Filter memory per channel and band: x[n-1], x[n-2], y[n-1], y[n-2]
    private var mem = DoubleArray(0)

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        val enc = inputAudioFormat.encoding
        if (inputAudioFormat.channelCount <= 0 || inputAudioFormat.sampleRate <= 0 ||
            (enc != C.ENCODING_PCM_16BIT && enc != C.ENCODING_PCM_FLOAT)
        ) {
            return AudioProcessor.AudioFormat.NOT_SET
        }
        rate = inputAudioFormat.sampleRate
        dirty = true
        return inputAudioFormat
    }

    override fun onFlush() {
        // Media3 also flushes on reset, before a format exists (channelCount = -1).
        // Only switch sample rates here, once the previous stream has drained.
        rate = inputAudioFormat.sampleRate
        val channels = inputAudioFormat.channelCount.coerceAtLeast(0)
        mem = DoubleArray(channels * EqSettings.BANDS * 4)
        dirty = true
    }

    override fun onReset() {
        mem = DoubleArray(0)
    }

    /** Move the live values towards the targets by at most 1.5 dB per block, rebuild filters if they moved. */
    private fun glide() {
        val on = EqSettings.enabled && !EqSettings.useSystemEq
        for (i in 0 until EqSettings.BANDS) {
            val target = if (on) EqSettings.gains[i] else 0f
            val d = target - cur[i]
            if (d != 0f) {
                cur[i] += d.coerceIn(-1.5f, 1.5f)
                dirty = true
            }
        }
        val preTarget = if (on) EqSettings.preampDb else 0f
        val pd = preTarget - curPre
        if (pd != 0f) {
            curPre += pd.coerceIn(-1.5f, 1.5f)
            dirty = true
        }
        val spTarget = if (EqSettings.spatialEnabled) EqSettings.spatialWidth.coerceIn(0f, 1f) else 0f
        val sd = spTarget - curSpatial
        if (sd != 0f) {
            curSpatial += sd.coerceIn(-0.08f, 0.08f)
        }
        if (!dirty) return
        dirty = false
        preGain = 10.0.pow(curPre / 20.0)
        for (i in 0 until EqSettings.BANDS) {
            val f = EqSettings.FREQS[i].toDouble()
            if (abs(cur[i]) < 0.05f || f >= rate * 0.45) { live[i] = false; continue }
            live[i] = true
            // Peaking filter, Q 1.41 (about one octave wide)
            val a = 10.0.pow(cur[i] / 40.0)
            val w = 2.0 * PI * f / rate
            val alpha = sin(w) / (2.0 * 1.41)
            val c = cos(w)
            val a0 = 1.0 + alpha / a
            b0[i] = (1.0 + alpha * a) / a0
            b1[i] = -2.0 * c / a0
            b2[i] = (1.0 - alpha * a) / a0
            a1[i] = -2.0 * c / a0
            a2[i] = (1.0 - alpha / a) / a0
        }
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        // Media3 polls with EMPTY_BUFFER before the first sample. A zero-size output
        // can be that same buffer, and ByteBuffer.put rejects a copy into itself.
        if (!inputBuffer.hasRemaining()) return

        // Only read a few absolute samples while the foreground Lounge is visible.
        LoungeLevel.listener?.sample(inputBuffer, inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT)
        val size = inputBuffer.remaining()
        val out = replaceOutputBuffer(size)
        glide()
        val anyBand = live.any { it }
        val ch = inputAudioFormat.channelCount
        val useSpatial = ch == 2 && curSpatial > 0.005f
        if (!anyBand && curPre == 0f && !useSpatial) {
            out.put(inputBuffer)
            out.flip()
            return
        }
        val isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val frames = size / ((if (isFloat) 4 else 2) * ch)
        // Mid/Side stereo widening: expand side energy smoothly with subtle headroom trim so wide mixes never clip.
        val sideGain = 1.0 + curSpatial * 0.75
        val headroom = if (useSpatial) 1.0 / (1.0 + curSpatial * 0.22) else 1.0

        if (ch == 2 && useSpatial) {
            for (f in 0 until frames) {
                var l = if (isFloat) inputBuffer.getFloat().toDouble() else inputBuffer.getShort() / 32768.0
                var r = if (isFloat) inputBuffer.getFloat().toDouble() else inputBuffer.getShort() / 32768.0
                l *= preGain
                r *= preGain
                for (i in 0 until EqSettings.BANDS) {
                    if (!live[i]) continue
                    val ml = i * 4
                    val yl = b0[i] * l + b1[i] * mem[ml] + b2[i] * mem[ml + 1] - a1[i] * mem[ml + 2] - a2[i] * mem[ml + 3]
                    mem[ml + 1] = mem[ml]; mem[ml] = l; mem[ml + 3] = mem[ml + 2]; mem[ml + 2] = yl
                    l = yl

                    val mr = (EqSettings.BANDS + i) * 4
                    val yr = b0[i] * r + b1[i] * mem[mr] + b2[i] * mem[mr + 1] - a1[i] * mem[mr + 2] - a2[i] * mem[mr + 3]
                    mem[mr + 1] = mem[mr]; mem[mr] = r; mem[mr + 3] = mem[mr + 2]; mem[mr + 2] = yr
                    r = yr
                }
                val mid = (l + r) * 0.5
                val side = (l - r) * 0.5 * sideGain
                val outL = (mid + side) * headroom
                val outR = (mid - side) * headroom
                if (isFloat) {
                    out.putFloat(outL.toFloat())
                    out.putFloat(outR.toFloat())
                } else {
                    out.putShort((outL * 32768.0).toInt().coerceIn(-32768, 32767).toShort())
                    out.putShort((outR * 32768.0).toInt().coerceIn(-32768, 32767).toShort())
                }
            }
        } else {
            for (f in 0 until frames) {
                for (c in 0 until ch) {
                    var x = if (isFloat) inputBuffer.getFloat().toDouble() else inputBuffer.getShort() / 32768.0
                    x *= preGain
                    for (i in 0 until EqSettings.BANDS) {
                        if (!live[i]) continue
                        val m = (c * EqSettings.BANDS + i) * 4
                        val y = b0[i] * x + b1[i] * mem[m] + b2[i] * mem[m + 1] - a1[i] * mem[m + 2] - a2[i] * mem[m + 3]
                        mem[m + 1] = mem[m]
                        mem[m] = x
                        mem[m + 3] = mem[m + 2]
                        mem[m + 2] = y
                        x = y
                    }
                    if (isFloat) {
                        out.putFloat(x.toFloat())
                    } else {
                        out.putShort((x * 32768.0).toInt().coerceIn(-32768, 32767).toShort())
                    }
                }
            }
        }
        while (inputBuffer.hasRemaining()) out.put(inputBuffer.get())
        out.flip()
    }
}
