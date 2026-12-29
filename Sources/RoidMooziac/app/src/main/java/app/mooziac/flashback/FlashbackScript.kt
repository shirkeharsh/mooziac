package app.mooziac.flashback

import android.content.Context
import androidx.compose.ui.graphics.Color
import org.json.JSONObject
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * 1:1 Kotlin port of ~/Desktop/FlashbackEngine/ScriptModel.swift.
 * Single source of truth: assets/flashback_script.json (v5.0.0).
 */
data class FlashbackScript(
    val meta: Meta,
    val palette: Palette,
    val slides: List<SlideSpec>,
    val passEvents: List<PassEvent>,
    val sfxCues: List<SfxCue>,
) {
    data class Meta(
        val version: String,
        val id: String,
        val title: String,
        val edition: String,
        val tunnelDurationMs: Double,
        val breathDurationMs: Double,
        val heroLockTimeMs: Double,
        val masterDurationMs: Double,
        val fpsHint: Int,
        val defaultAspect: String,
        val sampleRate: Double,
    )

    data class Palette(
        val voidColor: Color,
        val inkColor: Color,
        val goldColor: Color,
        val accentColor: Color,
        val iceColor: Color,
        val flashColor: Color,
    )

    data class SlideSpec(
        val id: String,
        val label: String,
        val kicker: String,
        val durationMs: Double,
        val washCenter: Color,
        val washMid: Color,
        val washEdge: Color,
        val washX: Float,
        val washY: Float,
        val trackIndex: Int,
    )

    data class PassEvent(
        val id: String,
        val slotIndex: Int,
        val deck: String,
        val startMs: Double,
        val peakMs: Double,
        val endMs: Double,
        val panFrom: Float,
        val panTo: Float,
        val minCutoffHz: Float,
        val peakCutoffHz: Float,
        val endCutoffHz: Float,
        val peakGain: Float,
        val dopplerSemitones: Float,
        val tx: Float,
        val ty: Float,
        val rotYDeg: Float,
        val rotZDeg: Float,
    )

    data class SfxCue(
        val id: String,
        val type: String,
        val startMs: Double,
        val endMs: Double,
        val gain: Float,
    )

    data class PassSample(
        val event: PassEvent,
        val progress: Float,
        val phase: Float, // -1 (far) -> 0 (front) -> +1 (behind camera)
        val gain: Float,
        val pan: Float,
        val cutoffHz: Float,
        val dopplerRate: Float,
    )

    fun isSilenceGap(ms: Double): Boolean =
        sfxCues.any { it.type == "silence_gate" && ms >= it.startMs && ms < it.endMs }

    fun evaluatePass(e: PassEvent, ms: Double): PassSample? {
        if (ms < e.startMs || ms > e.endMs) return null
        val isApproaching = ms <= e.peakMs
        val progress = ((ms - e.startMs) / max(1.0, e.endMs - e.startMs)).toFloat()
        val norm: Float
        val gain: Float
        val cutoffHz: Float
        val pan: Float
        val dopplerSemi: Float

        if (isApproaching) {
            val u = ((ms - e.startMs) / max(1.0, e.peakMs - e.startMs)).toFloat()
            norm = -1f + u
            gain = e.peakGain * u.pow(1.55f)
            cutoffHz = expMix(e.minCutoffHz, e.peakCutoffHz, u.pow(1.2f))
            pan = lerp(e.panFrom, 0f, u.pow(1.15f))
            dopplerSemi = e.dopplerSemitones * (1f - u.pow(2f) * 0.65f)
        } else {
            val u = ((ms - e.peakMs) / max(1.0, e.endMs - e.peakMs)).toFloat()
            norm = u
            gain = e.peakGain * (1f - u).pow(1.35f)
            cutoffHz = expMix(e.peakCutoffHz, e.endCutoffHz, u.pow(0.85f))
            pan = lerp(0f, e.panTo, u.pow(0.85f))
            dopplerSemi = -e.dopplerSemitones * (0.35f + u * 0.65f)
        }

        val finalPan = if (kotlin.math.abs(e.panTo) < 0.05f && !isApproaching) {
            val u = ((ms - e.peakMs) / max(1.0, e.endMs - e.peakMs)).toFloat()
            lerp(e.panFrom * 0.25f, 0f, u)
        } else {
            pan
        }

        return PassSample(
            event = e,
            progress = progress,
            phase = norm,
            gain = gain,
            pan = finalPan.coerceIn(-1f, 1f),
            cutoffHz = cutoffHz.coerceIn(300f, 20000f),
            dopplerRate = 2f.pow(dopplerSemi / 12f),
        )
    }

    companion object {
        fun loadFromAssets(context: Context, name: String = "flashback_script.json"): FlashbackScript {
            val raw = context.assets.open(name).bufferedReader().use { it.readText() }
            val root = JSONObject(raw)
            val m = root.getJSONObject("meta")
            val p = root.getJSONObject("palette")

            val slidesArr = root.getJSONArray("slides")
            val slides = List(slidesArr.length()) { i ->
                val o = slidesArr.getJSONObject(i)
                SlideSpec(
                    id = o.getString("id"),
                    label = o.getString("label"),
                    kicker = o.getString("kicker"),
                    durationMs = o.getDouble("durationMs"),
                    washCenter = parseHexColor(o.getString("washCenterHex")),
                    washMid = parseHexColor(o.getString("washMidHex")),
                    washEdge = parseHexColor(o.getString("washEdgeHex")),
                    washX = o.getDouble("washX").toFloat(),
                    washY = o.getDouble("washY").toFloat(),
                    trackIndex = o.getInt("trackIndex"),
                )
            }

            val passArr = root.getJSONArray("passEvents")
            val passEvents = List(passArr.length()) { i ->
                val o = passArr.getJSONObject(i)
                PassEvent(
                    id = o.getString("id"),
                    slotIndex = o.getInt("slotIndex"),
                    deck = o.getString("deck"),
                    startMs = o.getDouble("startMs"),
                    peakMs = o.getDouble("peakMs"),
                    endMs = o.getDouble("endMs"),
                    panFrom = o.getDouble("panFrom").toFloat(),
                    panTo = o.getDouble("panTo").toFloat(),
                    minCutoffHz = o.getDouble("minCutoffHz").toFloat(),
                    peakCutoffHz = o.getDouble("peakCutoffHz").toFloat(),
                    endCutoffHz = o.getDouble("endCutoffHz").toFloat(),
                    peakGain = o.getDouble("peakGain").toFloat(),
                    dopplerSemitones = o.getDouble("dopplerSemitones").toFloat(),
                    tx = o.getDouble("tx").toFloat(),
                    ty = o.getDouble("ty").toFloat(),
                    rotYDeg = o.getDouble("rotYDeg").toFloat(),
                    rotZDeg = o.getDouble("rotZDeg").toFloat(),
                )
            }

            val sfxArr = root.getJSONArray("sfxCues")
            val sfxCues = List(sfxArr.length()) { i ->
                val o = sfxArr.getJSONObject(i)
                SfxCue(
                    id = o.getString("id"),
                    type = o.getString("type"),
                    startMs = o.getDouble("startMs"),
                    endMs = o.getDouble("endMs"),
                    gain = o.getDouble("gain").toFloat(),
                )
            }

            return FlashbackScript(
                meta = Meta(
                    version = m.getString("version"),
                    id = m.getString("id"),
                    title = m.getString("title"),
                    edition = m.getString("edition"),
                    tunnelDurationMs = m.getDouble("tunnelDurationMs"),
                    breathDurationMs = m.getDouble("breathDurationMs"),
                    heroLockTimeMs = m.getDouble("heroLockTimeMs"),
                    masterDurationMs = m.getDouble("masterDurationMs"),
                    fpsHint = m.getInt("fpsHint"),
                    defaultAspect = m.getString("defaultAspect"),
                    sampleRate = m.getDouble("sampleRate"),
                ),
                palette = Palette(
                    voidColor = parseHexColor(p.getString("voidHex")),
                    inkColor = parseHexColor(p.getString("inkHex")),
                    goldColor = parseHexColor(p.getString("goldHex")),
                    accentColor = parseHexColor(p.getString("accentHex")),
                    iceColor = parseHexColor(p.getString("iceHex")),
                    flashColor = parseHexColor(p.getString("flashHex")),
                ),
                slides = slides,
                passEvents = passEvents,
                sfxCues = sfxCues,
            )
        }
    }
}

fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

fun expMix(a: Float, b: Float, t: Float): Float {
    val la = ln(max(20f, a))
    val lb = ln(max(20f, b))
    return exp(la + (lb - la) * t)
}

fun parseHexColor(hex: String): Color {
    val clean = hex.trim().removePrefix("#")
    val rgb = clean.toLongOrNull(16) ?: return Color.White
    return Color((0xFF000000L or rgb).toInt())
}

fun easeOutBack(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    val c1 = 1.70158f
    val c3 = c1 + 1f
    return 1f + c3 * (x - 1f).pow(3) + c1 * (x - 1f).pow(2)
}

fun easeOutCubic(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    return 1f - (1f - x).pow(3)
}

fun easeInOutCubic(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    return if (x < 0.5f) 4f * x * x * x else 1f - (-2f * x + 2f).pow(3) / 2f
}
