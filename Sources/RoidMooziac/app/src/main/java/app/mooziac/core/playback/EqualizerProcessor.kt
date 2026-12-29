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
    @Volatile var bassBoostDb = 0f // 0f..12f low-shelf @ 60 Hz
    @Volatile var reverbMix = 0f // 0f..1f stereo comb ambience
    @Volatile var muffleAmount = 0f // 0f..1f low-pass filter (18kHz -> 420Hz)
    @Volatile var eightDEnabled = false // smooth stereo orbit panner
    @Volatile var eightDSpeed = 0.35f // Hz (cycles per second, 0.1..1.2)
    @Volatile var playbackSpeed = 1f // 0.5f..2.0f
    @Volatile var pitchShiftSemitones = 0f // -12..+12 semitones (when linkPitchToSpeed == false)
    @Volatile var linkPitchToSpeed = false // true = Slowed+Reverb / Nightcore vinyl pitch shift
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
        bassBoostDb = p.getFloat("bass_boost_db", 0f).coerceIn(0f, 12f)
        reverbMix = p.getFloat("reverb_mix", 0f).coerceIn(0f, 1f)
        muffleAmount = p.getFloat("muffle_amount", 0f).coerceIn(0f, 1f)
        eightDEnabled = p.getBoolean("eight_d_on", false)
        eightDSpeed = p.getFloat("eight_d_speed", 0.35f).coerceIn(0.1f, 1.2f)
        playbackSpeed = p.getFloat("playback_speed", 1f).coerceIn(0.5f, 2f)
        pitchShiftSemitones = p.getFloat("pitch_semitones", 0f).coerceIn(-12f, 12f)
        linkPitchToSpeed = p.getBoolean("link_pitch", false)
        preampDb = p.getFloat("pre", 0f)
        for (i in 0 until BANDS) gains[i] = p.getFloat("g$i", 0f)
    }

    fun save(context: Context) {
        val e = context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE).edit()
        e.putBoolean("on", enabled)
            .putBoolean("sys_mode", useSystemEq)
            .putBoolean("spatial_on", spatialEnabled)
            .putFloat("spatial_width", spatialWidth)
            .putFloat("bass_boost_db", bassBoostDb)
            .putFloat("reverb_mix", reverbMix)
            .putFloat("muffle_amount", muffleAmount)
            .putBoolean("eight_d_on", eightDEnabled)
            .putFloat("eight_d_speed", eightDSpeed)
            .putFloat("playback_speed", playbackSpeed)
            .putFloat("pitch_semitones", pitchShiftSemitones)
            .putBoolean("link_pitch", linkPitchToSpeed)
            .putFloat("pre", preampDb)
        for (i in 0 until BANDS) e.putFloat("g$i", gains[i])
        e.apply()
    }

    fun activeDspSummary(): String {
        val parts = mutableListOf<String>()
        if (enabled && !useSystemEq) parts.add("10-Band EQ")
        else if (useSystemEq) parts.add("System EQ")
        if (bassBoostDb > 0.2f) parts.add("Bass +${String.format("%.1f", bassBoostDb)}dB")
        if (spatialEnabled) parts.add("Spatial ${(spatialWidth * 100).toInt()}%")
        if (reverbMix > 0.02f) parts.add("Reverb ${(reverbMix * 100).toInt()}%")
        if (muffleAmount > 0.02f) parts.add("Muffle ${(muffleAmount * 100).toInt()}%")
        if (eightDEnabled) parts.add("8D Orbit")
        if (abs(playbackSpeed - 1f) > 0.01f) parts.add("Speed ${String.format("%.2f", playbackSpeed)}×")
        if (linkPitchToSpeed && abs(playbackSpeed - 1f) > 0.01f) parts.add("Pitch Linked")
        else if (!linkPitchToSpeed && abs(pitchShiftSemitones) > 0.1f) {
            val s = if (pitchShiftSemitones > 0) "+" else ""
            parts.add("Pitch $s${String.format("%.1f", pitchShiftSemitones)}st")
        }
        return if (parts.isEmpty()) "Bit-transparent (Bypass)" else parts.joinToString(" · ")
    }

    val QUICK_PRESETS = listOf(
        "Normal",
        "Slowed + Reverb",
        "8D Audio",
        "Nightcore",
        "Bass Boost",
        "Lo-Fi Muffle",
    )

    fun detectActivePreset(): String = when {
        abs(playbackSpeed - 0.85f) < 0.03f && linkPitchToSpeed && reverbMix >= 0.25f -> "Slowed + Reverb"
        eightDEnabled -> "8D Audio"
        abs(playbackSpeed - 1.22f) < 0.03f && linkPitchToSpeed -> "Nightcore"
        muffleAmount >= 0.45f -> "Lo-Fi Muffle"
        bassBoostDb >= 5f && abs(playbackSpeed - 1f) < 0.02f && !eightDEnabled && reverbMix < 0.1f -> "Bass Boost"
        abs(playbackSpeed - 1f) < 0.02f && !linkPitchToSpeed && abs(pitchShiftSemitones) < 0.1f &&
            reverbMix < 0.05f && muffleAmount < 0.05f && !eightDEnabled && bassBoostDb < 0.5f && !spatialEnabled -> "Normal"
        else -> "Custom"
    }

    fun applyQuickPreset(context: Context, name: String): Triple<Float, Boolean, Float> {
        when (name) {
            "Slowed + Reverb" -> {
                playbackSpeed = 0.85f; linkPitchToSpeed = true; pitchShiftSemitones = 0f
                reverbMix = 0.38f; muffleAmount = 0.12f; eightDEnabled = false
                spatialEnabled = true; spatialWidth = 0.65f; bassBoostDb = 2f
            }
            "Nightcore" -> {
                playbackSpeed = 1.22f; linkPitchToSpeed = true; pitchShiftSemitones = 0f
                reverbMix = 0.08f; muffleAmount = 0f; eightDEnabled = false
                spatialEnabled = false; bassBoostDb = 0f
            }
            "Lo-Fi Muffle" -> {
                playbackSpeed = 0.94f; linkPitchToSpeed = true; pitchShiftSemitones = 0f
                reverbMix = 0.28f; muffleAmount = 0.62f; eightDEnabled = false
                spatialEnabled = false; bassBoostDb = 3f
            }
            "8D Audio" -> {
                playbackSpeed = 1f; linkPitchToSpeed = false; pitchShiftSemitones = 0f
                reverbMix = 0.26f; muffleAmount = 0f; eightDEnabled = true; eightDSpeed = 0.35f
                spatialEnabled = true; spatialWidth = 0.8f; bassBoostDb = 1.5f
            }
            "Bass Boost" -> {
                playbackSpeed = 1f; linkPitchToSpeed = false; pitchShiftSemitones = 0f
                reverbMix = 0f; muffleAmount = 0f; eightDEnabled = false
                spatialEnabled = false; bassBoostDb = 6.5f
            }
            else -> {
                playbackSpeed = 1f; linkPitchToSpeed = false; pitchShiftSemitones = 0f
                reverbMix = 0f; muffleAmount = 0f; eightDEnabled = false
                spatialEnabled = false; spatialWidth = 0.45f; bassBoostDb = 0f
            }
        }
        save(context)
        return Triple(playbackSpeed, linkPitchToSpeed, pitchShiftSemitones)
    }
}

/** Live signal-chain metadata populated by Media3 AnalyticsListener & EqualizerProcessor. */
object AudioPipelineState {
    @Volatile var decoderName: String = "System Audio Decoder"
    @Volatile var inputSampleRateHz: Int = 0
    @Volatile var inputBitDepth: Int = 0
    @Volatile var inputBitrateKbps: Int = 0
    @Volatile var inputFileSizeBytes: Long = 0L
    @Volatile var inputChannels: Int = 0
    @Volatile var inputCodec: String = ""
    @Volatile var outputSampleRateHz: Int = 0
    @Volatile var sourceHost: String = ""

    fun resetTrack() {
        inputSampleRateHz = 0
        inputBitDepth = 0
        inputBitrateKbps = 0
        inputFileSizeBytes = 0L
        inputChannels = 0
        inputCodec = ""
        sourceHost = ""
    }

    fun computedBitrateKbps(durationMs: Long): Int {
        if (inputBitrateKbps > 0) return inputBitrateKbps
        if (inputFileSizeBytes > 0L && durationMs >= 1_000L) {
            return ((inputFileSizeBytes * 8.0) / (durationMs / 1000.0) / 1000.0).toInt().coerceAtLeast(1)
        }
        return 0
    }

    fun resamplerLabel(): String {
        val inHz = inputSampleRateHz
        val outHz = outputSampleRateHz.takeIf { it > 0 } ?: inHz
        if (inHz <= 0) return "Direct / Automatic"
        val inKhz = if (inHz % 1000 == 0) "${inHz / 1000} kHz" else "%.1f kHz".format(inHz / 1000f)
        val outKhz = if (outHz % 1000 == 0) "${outHz / 1000} kHz" else "%.1f kHz".format(outHz / 1000f)
        return if (inHz == outHz) "Direct Bypass ($inKhz)" else "Resampled ($inKhz → $outKhz)"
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
    private var curBassBoost = 0f
    private var curReverb = 0f
    private var curMuffle = 0f
    private var eightDPhase = 0.0
    private var rate = 0
    private var dirty = true

    // Muffle 2-pole RBJ low-pass filter state
    private var lpfB0 = 1.0
    private var lpfB1 = 0.0
    private var lpfB2 = 0.0
    private var lpfA1 = 0.0
    private var lpfA2 = 0.0
    private var lpfLive = false
    private var lpfMem = DoubleArray(0)

    // Bass Boost 60 Hz low-shelf state
    private var bassB0 = 1.0
    private var bassB1 = 0.0
    private var bassB2 = 0.0
    private var bassA1 = 0.0
    private var bassA2 = 0.0
    private var bassLive = false
    private var bassMem = DoubleArray(0)

    // Stereo comb reverb state
    private var reverbRate = 0
    private var combL: Array<DoubleArray> = emptyArray()
    private var combR: Array<DoubleArray> = emptyArray()
    private var combIdxL = IntArray(0)
    private var combIdxR = IntArray(0)
    private var combStateL = DoubleArray(0)
    private var combStateR = DoubleArray(0)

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
        AudioPipelineState.outputSampleRateHz = rate
        dirty = true
        return inputAudioFormat
    }

    override fun onFlush() {
        // Media3 also flushes on reset, before a format exists (channelCount = -1).
        // Only switch sample rates here, once the previous stream has drained.
        rate = inputAudioFormat.sampleRate
        val channels = inputAudioFormat.channelCount.coerceAtLeast(0)
        mem = DoubleArray(channels * EqSettings.BANDS * 4)
        bassMem = DoubleArray(channels * 4)
        lpfMem = DoubleArray(channels * 4)
        dirty = true
    }

    override fun onReset() {
        mem = DoubleArray(0)
        bassMem = DoubleArray(0)
        lpfMem = DoubleArray(0)
    }

    private fun ensureReverbBuffers() {
        val sr = rate.coerceAtLeast(8000)
        if (sr == reverbRate && combL.isNotEmpty()) return
        reverbRate = sr
        val scale = sr / 44100.0
        val delays = intArrayOf(1116, 1188, 1277, 1356)
        combL = Array(delays.size) { DoubleArray((delays[it] * scale).toInt().coerceAtLeast(32)) }
        combR = Array(delays.size) { DoubleArray(((delays[it] + 23) * scale).toInt().coerceAtLeast(32)) }
        combIdxL = IntArray(delays.size)
        combIdxR = IntArray(delays.size)
        combStateL = DoubleArray(delays.size)
        combStateR = DoubleArray(delays.size)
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
        val bbTarget = EqSettings.bassBoostDb.coerceIn(0f, 12f)
        val bd = bbTarget - curBassBoost
        if (bd != 0f) {
            curBassBoost += bd.coerceIn(-1.5f, 1.5f)
            dirty = true
        }
        val rvTarget = EqSettings.reverbMix.coerceIn(0f, 1f)
        val rd = rvTarget - curReverb
        if (rd != 0f) {
            curReverb += rd.coerceIn(-0.08f, 0.08f)
        }
        val mfTarget = EqSettings.muffleAmount.coerceIn(0f, 1f)
        val md = mfTarget - curMuffle
        if (md != 0f) {
            curMuffle += md.coerceIn(-0.08f, 0.08f)
            dirty = true
        }
        if (!dirty) return
        dirty = false
        preGain = 10.0.pow(curPre / 20.0)
        // Exponential low-pass sweep for Muffle (18 kHz -> 420 Hz)
        if (curMuffle > 0.02f && rate > 1000) {
            lpfLive = true
            val fc = (18000.0 * (420.0 / 18000.0).pow(curMuffle.toDouble())).coerceIn(300.0, rate * 0.45)
            val w = 2.0 * PI * fc / rate
            val c = cos(w)
            val alpha = sin(w) / (2.0 * 0.707)
            val a0 = 1.0 + alpha
            lpfB0 = ((1.0 - c) * 0.5) / a0
            lpfB1 = (1.0 - c) / a0
            lpfB2 = ((1.0 - c) * 0.5) / a0
            lpfA1 = (-2.0 * c) / a0
            lpfA2 = (1.0 - alpha) / a0
        } else {
            lpfLive = false
        }
        // 60 Hz low-shelf for Bass Boost macro
        if (curBassBoost > 0.05f && rate > 400) {
            bassLive = true
            val a = 10.0.pow(curBassBoost / 40.0)
            val w = 2.0 * PI * 60.0 / rate
            val c = cos(w)
            val alpha = sin(w) / (2.0 * 0.707)
            val twoSqrtAAlpha = 2.0 * kotlin.math.sqrt(a) * alpha
            val a0 = (a + 1.0) + (a - 1.0) * c + twoSqrtAAlpha
            bassB0 = a * ((a + 1.0) - (a - 1.0) * c + twoSqrtAAlpha) / a0
            bassB1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * c) / a0
            bassB2 = a * ((a + 1.0) - (a - 1.0) * c - twoSqrtAAlpha) / a0
            bassA1 = -2.0 * ((a - 1.0) + (a + 1.0) * c) / a0
            bassA2 = ((a + 1.0) + (a - 1.0) * c - twoSqrtAAlpha) / a0
        } else {
            bassLive = false
        }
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
        val anyBand = live.any { it } || bassLive || lpfLive
        val ch = inputAudioFormat.channelCount
        val useSpatial = ch == 2 && curSpatial > 0.005f
        val useReverb = ch == 2 && curReverb > 0.005f
        val useEightD = ch == 2 && EqSettings.eightDEnabled
        if (!anyBand && curPre == 0f && !useSpatial && !useReverb && !useEightD) {
            out.put(inputBuffer)
            out.flip()
            return
        }
        if (useReverb) ensureReverbBuffers()
        val isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val frames = size / ((if (isFloat) 4 else 2) * ch)
        // Mid/Side stereo widening: expand side energy smoothly with subtle headroom trim so wide mixes never clip.
        val sideGain = 1.0 + curSpatial * 0.75
        val headroom = if (useSpatial) 1.0 / (1.0 + curSpatial * 0.22) else 1.0
        val revDry = 1.0 - curReverb * 0.35
        val revWet = curReverb * 0.42
        val eightDInc = (2.0 * PI * EqSettings.eightDSpeed.coerceIn(0.1f, 1.2f)) / rate.coerceAtLeast(8000)

        if (ch == 2 && (useSpatial || useReverb || useEightD)) {
            for (f in 0 until frames) {
                var l = if (isFloat) inputBuffer.getFloat().toDouble() else inputBuffer.getShort() / 32768.0
                var r = if (isFloat) inputBuffer.getFloat().toDouble() else inputBuffer.getShort() / 32768.0
                l *= preGain
                r *= preGain
                if (bassLive && bassMem.size >= 8) {
                    val yl = bassB0 * l + bassB1 * bassMem[0] + bassB2 * bassMem[1] - bassA1 * bassMem[2] - bassA2 * bassMem[3]
                    bassMem[1] = bassMem[0]; bassMem[0] = l; bassMem[3] = bassMem[2]; bassMem[2] = yl; l = yl
                    val yr = bassB0 * r + bassB1 * bassMem[4] + bassB2 * bassMem[5] - bassA1 * bassMem[6] - bassA2 * bassMem[7]
                    bassMem[5] = bassMem[4]; bassMem[4] = r; bassMem[7] = bassMem[6]; bassMem[6] = yr; r = yr
                }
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
                if (useReverb && combL.isNotEmpty()) {
                    val monoIn = (l + r) * 0.16
                    var accL = 0.0
                    var accR = 0.0
                    for (ci in combL.indices) {
                        val il = combIdxL[ci]
                        val oL = combL[ci][il]
                        combStateL[ci] = oL * 0.76 + combStateL[ci] * 0.24
                        combL[ci][il] = monoIn + combStateL[ci] * 0.78
                        combIdxL[ci] = (il + 1) % combL[ci].size
                        accL += oL

                        val ir = combIdxR[ci]
                        val oR = combR[ci][ir]
                        combStateR[ci] = oR * 0.76 + combStateR[ci] * 0.24
                        combR[ci][ir] = monoIn + combStateR[ci] * 0.78
                        combIdxR[ci] = (ir + 1) % combR[ci].size
                        accR += oR
                    }
                    l = l * revDry + accL * revWet
                    r = r * revDry + accR * revWet
                }
                if (lpfLive && lpfMem.size >= 8) {
                    val yl = lpfB0 * l + lpfB1 * lpfMem[0] + lpfB2 * lpfMem[1] - lpfA1 * lpfMem[2] - lpfA2 * lpfMem[3]
                    lpfMem[1] = lpfMem[0]; lpfMem[0] = l; lpfMem[3] = lpfMem[2]; lpfMem[2] = yl; l = yl
                    val yr = lpfB0 * r + lpfB1 * lpfMem[4] + lpfB2 * lpfMem[5] - lpfA1 * lpfMem[6] - lpfA2 * lpfMem[7]
                    lpfMem[5] = lpfMem[4]; lpfMem[4] = r; lpfMem[7] = lpfMem[6]; lpfMem[6] = yr; r = yr
                }
                var outL: Double
                var outR: Double
                if (useSpatial) {
                    val mid = (l + r) * 0.5
                    val side = (l - r) * 0.5 * sideGain
                    outL = (mid + side) * headroom
                    outR = (mid - side) * headroom
                } else {
                    outL = l
                    outR = r
                }
                if (useEightD) {
                    val pan = sin(eightDPhase) // -1..+1 smooth circular orbit
                    eightDPhase += eightDInc
                    if (eightDPhase > 2.0 * PI) eightDPhase -= 2.0 * PI
                    val angle = (pan + 1.0) * (PI / 4.0) // equal-power pan law
                    val gainL = cos(angle) * 1.15
                    val gainR = sin(angle) * 1.15
                    val depth = 0.85 + 0.15 * cos(eightDPhase)
                    outL *= gainL * depth
                    outR *= gainR * depth
                }
                outL = outL.coerceIn(-0.99, 0.99)
                outR = outR.coerceIn(-0.99, 0.99)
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
                    if (bassLive && bassMem.size >= (c + 1) * 4) {
                        val bm = c * 4
                        val y = bassB0 * x + bassB1 * bassMem[bm] + bassB2 * bassMem[bm + 1] - bassA1 * bassMem[bm + 2] - bassA2 * bassMem[bm + 3]
                        bassMem[bm + 1] = bassMem[bm]; bassMem[bm] = x; bassMem[bm + 3] = bassMem[bm + 2]; bassMem[bm + 2] = y; x = y
                    }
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
                    if (lpfLive && lpfMem.size >= (c + 1) * 4) {
                        val lm = c * 4
                        val y = lpfB0 * x + lpfB1 * lpfMem[lm] + lpfB2 * lpfMem[lm + 1] - lpfA1 * lpfMem[lm + 2] - lpfA2 * lpfMem[lm + 3]
                        lpfMem[lm + 1] = lpfMem[lm]; lpfMem[lm] = x; lpfMem[lm + 3] = lpfMem[lm + 2]; lpfMem[lm + 2] = y; x = y
                    }
                    val outX = x.coerceIn(-0.99, 0.99)
                    if (isFloat) {
                        out.putFloat(outX.toFloat())
                    } else {
                        out.putShort((outX * 32768.0).toInt().coerceIn(-32768, 32767).toShort())
                    }
                }
            }
        }
        while (inputBuffer.hasRemaining()) out.put(inputBuffer.get())
        out.flip()
    }
}
