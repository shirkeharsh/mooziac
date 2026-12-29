package app.mooziac.ui.screens

import android.content.Intent
import android.media.audiofx.AudioEffect
import android.media.audiofx.Equalizer
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material.icons.rounded.SurroundSound
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.C
import app.mooziac.core.playback.EqPresetStore
import app.mooziac.core.playback.EqSettings
import app.mooziac.core.playback.LoungeLevel
import app.mooziac.core.playback.SpatialAudioSupport
import app.mooziac.core.playback.mooziacAudioSessionId
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.player.loadSystemEqBands
import app.mooziac.ui.player.loadSystemEqEnabled
import app.mooziac.ui.player.loadSystemEqPreset
import app.mooziac.ui.player.obtainSystemEqualizer
import app.mooziac.ui.player.releaseSystemEqualizer
import app.mooziac.ui.player.saveSystemEqPrefs
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.mooziacSwitchColors
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.round
import kotlin.math.sin

var showEqualizer by mutableStateOf(false)

private val PRESETS = linkedMapOf(
    "Flat" to floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f),
    "Studio Clarity" to floatArrayOf(2f, 1.5f, 0.5f, -1.5f, -0.5f, 1f, 2.5f, 3f, 3.5f, 2.5f),
    "Bass boost" to floatArrayOf(6f, 5f, 4f, 2f, 0f, 0f, 0f, 0f, 0f, 0f),
    "Treble boost" to floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f, 2f, 4f, 5f, 6f),
    "Vocal" to floatArrayOf(-2f, -2f, -1f, 1f, 3f, 4f, 3f, 1f, 0f, -1f),
    "Rock" to floatArrayOf(5f, 4f, 2f, -1f, -2f, -1f, 2f, 4f, 5f, 5f),
    "Pop" to floatArrayOf(-1f, 1f, 3f, 4f, 3f, 0f, -1f, -1f, 1f, 2f),
    "Jazz" to floatArrayOf(3f, 2f, 0f, 2f, -2f, -2f, 0f, 2f, 3f, 4f),
    "Classical" to floatArrayOf(4f, 3f, 2f, 1f, -1f, -1f, 0f, 2f, 3f, 4f),
    "Dance" to floatArrayOf(6f, 5f, 3f, 0f, 0f, -2f, -3f, -3f, 0f, 0f),
    "Electronic" to floatArrayOf(5f, 4f, 1f, 0f, -2f, 2f, 1f, 1f, 4f, 5f),
    "Hip-hop" to floatArrayOf(5f, 4f, 1f, 3f, -1f, -1f, 1f, -1f, 2f, 3f),
    "Acoustic" to floatArrayOf(4f, 4f, 3f, 1f, 2f, 2f, 3f, 3f, 3f, 2f),
)

private val LABELS = listOf("31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k")

// Use the same plot bounds for input, band nodes and the animated field.
internal class EqPlot(
    private val width: Float,
    height: Float,
    private val inset: Float,
    private val bandCount: Int = EqSettings.BANDS,
    private val maxDb: Float = EqSettings.MAX_DB,
) {
    val step = width.coerceAtLeast(1f) / bandCount.coerceAtLeast(1)
    private val span = (height - inset * 2).coerceAtLeast(1f)
    fun band(x: Float) = (x / step).toInt().coerceIn(0, (bandCount - 1).coerceAtLeast(0))
    fun y(db: Float) = inset + span * (0.5f - db / (2f * maxDb.coerceAtLeast(1f)))
    fun db(y: Float): Float {
        val fraction = ((y - inset) / span).coerceIn(0f, 1f)
        return round((1f - 2f * fraction) * maxDb * 2f) / 2f
    }

    // Fill in bands crossed between touch samples during a quick horizontal stroke.
    fun stroke(gains: MutableList<Float>, from: Int, to: Int, gain: Float) {
        if (from >= 0 && abs(to - from) > 1) {
            val start = gains[from]
            for (i in minOf(from, to) + 1 until maxOf(from, to)) {
                val fraction = (i - from).toFloat() / (to - from)
                gains[i] = round((start + (gain - start) * fraction) * 2f) / 2f
            }
        }
        gains[to] = gain
    }

    fun curveY(x: Float, gains: List<Float>): Float {
        if (gains.isEmpty()) return y(0f)
        val index = (x / step - 0.5f).coerceIn(0f, gains.lastIndex.toFloat())
        val left = index.toInt()
        val right = (left + 1).coerceAtMost(gains.lastIndex)
        val t = index - left
        return y(gains[left] + (gains[right] - gains[left]) * t * t * (3f - 2f * t))
    }
}

private fun formatFreqHz(freqHz: Float): String {
    return if (freqHz >= 1000f) {
        val khz = freqHz / 1000f
        if (abs(khz - round(khz)) < 0.05f) "${round(khz).toInt()}k"
        else "${round(khz * 10f) / 10f}k"
    } else {
        "${round(freqHz).toInt()}"
    }
}

/** Log-frequency interpolation to map any 10-band curve onto Android's system EQ bands (e.g. 5-band or 7-band). */
private fun sampleCurveDb(freqHz: Float, curve10: FloatArray): Float {
    val logF = ln(freqHz.coerceIn(EqSettings.FREQS.first(), EqSettings.FREQS.last()))
    for (i in 0 until EqSettings.FREQS.lastIndex) {
        val f0 = EqSettings.FREQS[i]
        val f1 = EqSettings.FREQS[i + 1]
        if (freqHz <= f1) {
            val l0 = ln(f0)
            val l1 = ln(f1)
            val t = ((logF - l0) / (l1 - l0).coerceAtLeast(0.0001f)).coerceIn(0f, 1f)
            return curve10[i] + (curve10[i + 1] - curve10[i]) * t
        }
    }
    return curve10.last()
}

@Composable
fun EqualizerHost() {
    if (!showEqualizer) return
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val context = LocalContext.current
    val haptics = rememberMooziacHaptics()
    remember { EqSettings.load(context) }

    // Shared mode: false = 10-Band software EQ, true = Android System Equalizer
    var useSystemEq by remember { mutableStateOf(EqSettings.useSystemEq) }

    // 10-Band software EQ state
    val gains = remember { mutableStateListOf(*EqSettings.gains.toTypedArray()) }
    var enabled by remember { mutableStateOf(EqSettings.enabled) }
    var spatialEnabled by remember { mutableStateOf(EqSettings.spatialEnabled) }
    var spatialWidth by remember { mutableFloatStateOf(EqSettings.spatialWidth) }
    var bassBoostDb by remember { mutableFloatStateOf(EqSettings.bassBoostDb) }
    var reverbMix by remember { mutableFloatStateOf(EqSettings.reverbMix) }
    var muffleAmount by remember { mutableFloatStateOf(EqSettings.muffleAmount) }
    var eightDEnabled by remember { mutableStateOf(EqSettings.eightDEnabled) }
    var eightDSpeed by remember { mutableFloatStateOf(EqSettings.eightDSpeed) }
    var playbackSpeed by remember { mutableFloatStateOf(EqSettings.playbackSpeed) }
    var pitchSemitones by remember { mutableFloatStateOf(EqSettings.pitchShiftSemitones) }
    var linkPitch by remember { mutableStateOf(EqSettings.linkPitchToSpeed) }
    val playerCoord = remember { (context.applicationContext as? app.mooziac.MooziacApp)?.graph?.player }
    val spatialStatus = remember { SpatialAudioSupport.query(context) }
    var pre by remember { mutableFloatStateOf(EqSettings.preampDb) }
    var preset by remember { mutableStateOf<String?>(null) }
    var customPresets by remember { mutableStateOf(EqPresetStore.load(context)) }
    var showSave by remember { mutableStateOf(false) }
    var deletePreset by remember { mutableStateOf<String?>(null) }

    // System Equalizer state
    var sysAttachTick by remember { mutableIntStateOf(0) }
    var sysEq by remember { mutableStateOf<Equalizer?>(null) }
    var sysEnabled by remember { mutableStateOf(loadSystemEqEnabled(context)) }
    var sysPreset by remember { mutableStateOf(loadSystemEqPreset(context)) }
    var sysMinDb by remember { mutableFloatStateOf(-15f) }
    var sysMaxDb by remember { mutableFloatStateOf(15f) }
    var sysBandFreqs by remember { mutableStateOf<List<Float>>(emptyList()) }
    var sysBandLabels by remember { mutableStateOf<List<String>>(emptyList()) }
    var sysPresetNames by remember { mutableStateOf<List<Pair<Int, String>>>(emptyList()) }
    val sysGains = remember { mutableStateListOf<Float>() }

    fun attachSystemEq() {
        val eq = obtainSystemEqualizer()
        sysEq = eq
        if (eq == null) return
        runCatching {
            val count = eq.numberOfBands.toInt()
            val range = eq.bandLevelRange
            sysMinDb = (range?.getOrNull(0)?.toFloat() ?: -1500f) / 100f
            sysMaxDb = (range?.getOrNull(1)?.toFloat() ?: 1500f) / 100f
            val freqs = List(count) { i -> eq.getCenterFreq(i.toShort()) / 1000f }
            sysBandFreqs = freqs
            sysBandLabels = freqs.map(::formatFreqHz)
            sysPresetNames = (0 until eq.numberOfPresets).map { idx -> idx to eq.getPresetName(idx.toShort()) }
            val saved = loadSystemEqBands(context, count)
            val savedOn = loadSystemEqEnabled(context)
            sysGains.clear()
            for (i in 0 until count) {
                val mb = saved?.getOrNull(i)?.coerceIn(range[0], range[1]) ?: eq.getBandLevel(i.toShort())
                eq.setBandLevel(i.toShort(), mb)
                sysGains.add(round((mb / 100f) * 2f) / 2f)
            }
            eq.enabled = savedOn
            sysEnabled = savedOn
        }
    }

    LaunchedEffect(useSystemEq, sysAttachTick) {
        if (useSystemEq) {
            attachSystemEq()
        }
    }

    val meter = remember { LoungeLevel() }
    DisposableEffect(Unit) {
        val previous = LoungeLevel.listener
        LoungeLevel.listener = meter
        onDispose {
            if (LoungeLevel.listener === meter) LoungeLevel.listener = previous
        }
    }
    val phase = remember { mutableFloatStateOf(0f) }
    val energy = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(lowPower) {
        var previous = withFrameNanos { it }
        while (true) {
            val now = withFrameNanos { it }
            val elapsed = (now - previous) / 1_000_000_000f
            if (elapsed < if (lowPower) 0.063f else 0.031f) continue
            previous = now
            phase.floatValue += elapsed.coerceAtMost(0.1f)
            val next = meter.read()
            energy.floatValue += (next - energy.floatValue) * if (next > energy.floatValue) 0.62f else 0.18f
        }
    }

    fun commitSoftware(persist: Boolean = true) {
        for (i in 0 until EqSettings.BANDS) EqSettings.gains[i] = gains[i]
        EqSettings.preampDb = pre
        EqSettings.useSystemEq = useSystemEq
        // Publish the new band values before the audio thread reads the volatile switch.
        EqSettings.enabled = enabled
        if (persist) EqSettings.save(context)
    }

    fun commitSystem(persist: Boolean = true) {
        val eq = sysEq ?: obtainSystemEqualizer()?.also { sysEq = it } ?: return
        runCatching {
            val range = eq.bandLevelRange
            val minMb = range?.getOrNull(0) ?: -1500
            val maxMb = range?.getOrNull(1) ?: 1500
            val mbs = ArrayList<Short>(sysGains.size)
            for (i in 0 until minOf(sysGains.size, eq.numberOfBands.toInt())) {
                val mb = (sysGains[i] * 100f).toInt().coerceIn(minMb.toInt(), maxMb.toInt()).toShort()
                eq.setBandLevel(i.toShort(), mb)
                mbs.add(mb)
            }
            eq.enabled = sysEnabled
            if (persist) saveSystemEqPrefs(context, sysEnabled, sysPreset, mbs)
        }
    }

    fun switchMode(toSystem: Boolean) {
        if (useSystemEq == toSystem) return
        haptics.tab()
        useSystemEq = toSystem
        EqSettings.useSystemEq = toSystem
        EqSettings.save(context)
        if (toSystem) {
            // Software EQ is automatically bypassed in EqualizerProcessor.glide()
            attachSystemEq()
        } else {
            // Release system Equalizer handle cleanly so there is zero double-EQ
            releaseSystemEqualizer()
            sysEq = null
            commitSoftware()
        }
    }

    val activeGains: MutableList<Float> = if (useSystemEq) sysGains else gains
    val activeLabels: List<String> = if (useSystemEq) sysBandLabels else LABELS
    val activeEnabled: Boolean = if (useSystemEq) sysEnabled else enabled
    val activePreset: String? = if (useSystemEq) sysPreset else preset
    val activeMaxDb: Float = if (useSystemEq) maxOf(abs(sysMinDb), abs(sysMaxDb), 6f) else EqSettings.MAX_DB

    Dialog(
        onDismissRequest = { showEqualizer = false },
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(tokens.canvasBg)
                .statusBarsPadding()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Header
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                IconButton(onClick = { haptics.click(); showEqualizer = false }) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back", tint = tokens.textPrimary)
                }
                Text(
                    text = "Audio Effects & EQ",
                    color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                )
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(tokens.fieldFill)
                        .border(0.6.dp, tokens.glassBorder, CircleShape)
                        .clickable {
                            haptics.confirm()
                            // Reset EVERY EQ band, System EQ, Spatial, and Audio Effect at once!
                            for (i in 0 until EqSettings.BANDS) gains[i] = 0f
                            pre = 0f
                            enabled = false
                            preset = "Flat"
                            if (useSystemEq) {
                                for (i in sysGains.indices) sysGains[i] = 0f
                                sysPreset = "Flat"
                                sysEnabled = false
                                commitSystem()
                            }
                            spatialEnabled = false
                            spatialWidth = 0.45f
                            bassBoostDb = 0f
                            reverbMix = 0f
                            muffleAmount = 0f
                            eightDEnabled = false
                            eightDSpeed = 0.35f
                            playbackSpeed = 1f
                            pitchSemitones = 0f
                            linkPitch = false
                            EqSettings.enabled = false
                            EqSettings.preampDb = 0f
                            for (i in 0 until EqSettings.BANDS) EqSettings.gains[i] = 0f
                            EqSettings.spatialEnabled = false
                            EqSettings.spatialWidth = 0.45f
                            EqSettings.bassBoostDb = 0f
                            EqSettings.reverbMix = 0f
                            EqSettings.muffleAmount = 0f
                            EqSettings.eightDEnabled = false
                            EqSettings.eightDSpeed = 0.35f
                            EqSettings.playbackSpeed = 1f
                            EqSettings.pitchShiftSemitones = 0f
                            EqSettings.linkPitchToSpeed = false
                            EqSettings.save(context)
                            playerCoord?.setSpeedAndPitch(1f, false, 0f)
                            Toast.makeText(context, "All audio effects reset", Toast.LENGTH_SHORT).show()
                        }
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Icon(Icons.Rounded.RestartAlt, contentDescription = null, tint = tokens.textPrimary, modifier = Modifier.size(16.dp))
                    Text("Reset All", color = tokens.textPrimary, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
            }

            // Live plain-English status banner showing exactly what is ON right now
            val liveSummary = buildList {
                if (activeEnabled) add(if (useSystemEq) "System EQ" else "10-Band EQ")
                if (spatialEnabled) add("Spatial")
                if (bassBoostDb > 0.2f) add("Bass +${String.format("%.1f", bassBoostDb)}dB")
                if (reverbMix > 0.02f) add("Reverb ${round(reverbMix * 100f).toInt()}%")
                if (muffleAmount > 0.02f) add("Muffle ${round(muffleAmount * 100f).toInt()}%")
                if (eightDEnabled) add("8D Orbit")
                if (abs(playbackSpeed - 1f) > 0.01f) add("Speed ${String.format("%.2f", playbackSpeed)}×")
                if (!linkPitch && abs(pitchSemitones) > 0.1f) add("Pitch ${if (pitchSemitones > 0) "+" else ""}${String.format("%.1f", pitchSemitones)}st")
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(if (liveSummary.isEmpty()) tokens.fieldFill else tokens.accent.copy(alpha = 0.14f))
                    .border(0.6.dp, if (liveSummary.isEmpty()) tokens.glassBorder else tokens.accent.copy(alpha = 0.40f), RoundedCornerShape(14.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(if (liveSummary.isEmpty()) tokens.textTertiary else tokens.accent),
                )
                Text(
                    text = if (liveSummary.isEmpty()) "All effects OFF — original unmodified sound" else "ON: ${liveSummary.joinToString(" · ")}",
                    color = if (liveSummary.isEmpty()) tokens.textSecondary else tokens.textPrimary,
                    fontSize = 12.sp,
                    fontWeight = if (liveSummary.isEmpty()) FontWeight.Normal else FontWeight.SemiBold,
                )
            }

            // Engine Toggle: 10-Band vs System Equalizer
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(CircleShape)
                    .background(tokens.glassFill)
                    .border(0.6.dp, tokens.glassBorder, CircleShape)
                    .padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                listOf(false to "10-Band", true to "System").forEach { (isSys, label) ->
                    val selected = useSystemEq == isSys
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(CircleShape)
                            .background(if (selected) tokens.accent else Color.Transparent)
                            .clickable { switchMode(isSys) }
                            .padding(vertical = 10.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = label,
                            color = if (selected) tokens.onAccent else tokens.textSecondary,
                            fontSize = 14.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                        )
                    }
                }
            }

            // Master toggle card
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(tokens.glassFill)
                    .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(18.dp))
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    if (useSystemEq) Icons.Rounded.Tune else Icons.Rounded.GraphicEq,
                    contentDescription = null,
                    tint = if (activeEnabled) tokens.accent else tokens.textSecondary,
                )
                Column(Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = if (useSystemEq) "System EQ" else "10-Band EQ",
                            color = tokens.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        EffectStatePill(active = activeEnabled, tokens = tokens)
                    }
                    Text(
                        text = if (activeEnabled) (activePreset ?: "Custom frequency curve") else "Turn ON to apply frequency sliders below",
                        color = tokens.textSecondary,
                        fontSize = 11.5.sp,
                    )
                }
                Switch(
                    checked = activeEnabled,
                    onCheckedChange = {
                        haptics.toggle(it)
                        if (useSystemEq) {
                            sysEnabled = it
                            if (!it) {
                                saveSystemEqPrefs(context, false, sysPreset, sysGains.map { db -> (db * 100f).toInt().toShort() })
                                releaseSystemEqualizer()
                                sysEq = null
                            } else {
                                if (sysEq == null) attachSystemEq()
                                sysEnabled = true
                                commitSystem()
                            }
                        } else {
                            enabled = it
                            commitSoftware()
                        }
                    },
                    colors = mooziacSwitchColors(tokens),
                )
            }

            // Presets strip (same functions for both 10-Band & System!)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "PRESETS",
                    color = tokens.textTertiary,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 0.6.sp,
                    modifier = Modifier.padding(start = 6.dp),
                )
                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (!useSystemEq) {
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .border(1.dp, tokens.accent, CircleShape)
                                .clickable { haptics.click(); showSave = true }
                                .padding(horizontal = 14.dp, vertical = 8.dp),
                        ) {
                            Text(
                                text = "+ Save current",
                                color = tokens.accent,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        // User's saved presets. Tap to apply, long-press to delete.
                        customPresets.forEach { saved ->
                            val selected = preset == saved.name
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (selected) tokens.accent else tokens.fieldFill)
                                    .border(
                                        width = if (selected) 1.dp else 0.6.dp,
                                        color = if (selected) tokens.accent else tokens.glassBorder,
                                        shape = CircleShape,
                                    )
                                    .combinedClickable(
                                        onClick = {
                                            haptics.tab()
                                            preset = saved.name
                                            for (i in 0 until EqSettings.BANDS) gains[i] = saved.gains[i]
                                            pre = saved.preampDb
                                            spatialEnabled = saved.spatialEnabled
                                            spatialWidth = saved.spatialWidth
                                            bassBoostDb = saved.bassBoostDb
                                            reverbMix = saved.reverbMix
                                            muffleAmount = saved.muffleAmount
                                            eightDEnabled = saved.eightDEnabled
                                            eightDSpeed = saved.eightDSpeed
                                            playbackSpeed = saved.playbackSpeed
                                            pitchSemitones = saved.pitchShiftSemitones
                                            linkPitch = saved.linkPitchToSpeed
                                            EqSettings.spatialEnabled = spatialEnabled
                                            EqSettings.spatialWidth = spatialWidth
                                            EqSettings.bassBoostDb = bassBoostDb
                                            EqSettings.reverbMix = reverbMix
                                            EqSettings.muffleAmount = muffleAmount
                                            EqSettings.eightDEnabled = eightDEnabled
                                            EqSettings.eightDSpeed = eightDSpeed
                                            EqSettings.playbackSpeed = playbackSpeed
                                            EqSettings.pitchShiftSemitones = pitchSemitones
                                            EqSettings.linkPitchToSpeed = linkPitch
                                            enabled = true
                                            commitSoftware()
                                            playerCoord?.setSpeedAndPitch(playbackSpeed, linkPitch, pitchSemitones)
                                        },
                                        onLongClick = { haptics.click(); deletePreset = saved.name },
                                    )
                                    .padding(horizontal = 14.dp, vertical = 8.dp),
                            ) {
                                Text(
                                    text = saved.name,
                                    color = if (selected) tokens.onAccent else tokens.textPrimary,
                                    fontSize = 13.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                )
                            }
                        }
                    } else if (sysEq != null && sysPresetNames.isNotEmpty()) {
                        // Built-in Android hardware/system presets
                        sysPresetNames.forEach { (idx, name) ->
                            val selected = sysPreset == name
                            Box(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (selected) tokens.accent else tokens.fieldFill)
                                    .border(
                                        width = if (selected) 1.dp else 0.6.dp,
                                        color = if (selected) tokens.accent else tokens.glassBorder,
                                        shape = CircleShape,
                                    )
                                    .clickable {
                                        haptics.tab()
                                        val eq = sysEq ?: obtainSystemEqualizer()?.also { sysEq = it } ?: return@clickable
                                        runCatching {
                                            eq.usePreset(idx.toShort())
                                            eq.enabled = true
                                            val count = eq.numberOfBands.toInt()
                                            sysGains.clear()
                                            for (b in 0 until count) {
                                                sysGains.add(round((eq.getBandLevel(b.toShort()) / 100f) * 2f) / 2f)
                                            }
                                            sysPreset = name
                                            sysEnabled = true
                                            commitSystem()
                                        }
                                    }
                                    .padding(horizontal = 14.dp, vertical = 8.dp),
                            ) {
                                Text(
                                    text = name,
                                    color = if (selected) tokens.onAccent else tokens.textPrimary,
                                    fontSize = 13.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                )
                            }
                        }
                    }

                    // Shared Mooziac curves (interpolated by frequency onto System EQ bands when in System mode!)
                    PRESETS.forEach { (name, values) ->
                        if (useSystemEq && sysPresetNames.any { it.second.equals(name, ignoreCase = true) }) return@forEach
                        val selected = activePreset == name
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (selected) tokens.accent else tokens.fieldFill)
                                .border(
                                    width = if (selected) 1.dp else 0.6.dp,
                                    color = if (selected) tokens.accent else tokens.glassBorder,
                                    shape = CircleShape,
                                )
                                .clickable {
                                    haptics.tab()
                                    if (useSystemEq) {
                                        if (sysEq == null) attachSystemEq()
                                        if (sysBandFreqs.isEmpty()) {
                                            Toast.makeText(context, "Start playing a song first", Toast.LENGTH_SHORT).show()
                                            return@clickable
                                        }
                                        sysPreset = name
                                        for (i in sysBandFreqs.indices) {
                                            val target = sampleCurveDb(sysBandFreqs[i], values).coerceIn(sysMinDb, sysMaxDb)
                                            sysGains[i] = round(target * 2f) / 2f
                                        }
                                        sysEnabled = true
                                        commitSystem()
                                    } else {
                                        preset = name
                                        for (i in 0 until EqSettings.BANDS) gains[i] = values[i]
                                        pre = -(values.maxOrNull() ?: 0f).coerceAtLeast(0f)
                                        enabled = true
                                        commitSoftware()
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 8.dp),
                        ) {
                            Text(
                                text = name,
                                color = if (selected) tokens.onAccent else tokens.textPrimary,
                                fontSize = 13.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                            )
                        }
                    }
                }
                if (!useSystemEq && customPresets.isNotEmpty()) {
                    Text(
                        text = "Long-press a saved preset to delete it",
                        color = tokens.textTertiary,
                        fontSize = 11.sp,
                        modifier = Modifier.padding(start = 6.dp),
                    )
                }
            }

            if (showSave) {
                var name by remember { mutableStateOf("") }
                AlertDialog(
                    onDismissRequest = { showSave = false },
                    containerColor = tokens.dialogSurface,
                    titleContentColor = tokens.textPrimary,
                    textContentColor = tokens.textPrimary,
                    title = { Text("Save preset") },
                    text = {
                        OutlinedTextField(
                            value = name,
                            onValueChange = { name = it.take(24) },
                            singleLine = true,
                            label = { Text("Preset name") },
                        )
                    },
                    confirmButton = {
                        TextButton(
                            enabled = name.isNotBlank(),
                            onClick = {
                                val clean = name.trim()
                                if (PRESETS.keys.any { it.equals(clean, ignoreCase = true) }) {
                                    Toast.makeText(
                                        context, "That name is used by a built-in preset", Toast.LENGTH_SHORT,
                                    ).show()
                                } else {
                                    customPresets = EqPresetStore.save(
                                        context,
                                        app.mooziac.core.playback.EqPreset(
                                            name = clean,
                                            gains = gains.toList(),
                                            preampDb = pre,
                                            spatialEnabled = spatialEnabled,
                                            spatialWidth = spatialWidth,
                                            bassBoostDb = bassBoostDb,
                                            reverbMix = reverbMix,
                                            muffleAmount = muffleAmount,
                                            eightDEnabled = eightDEnabled,
                                            eightDSpeed = eightDSpeed,
                                            playbackSpeed = playbackSpeed,
                                            pitchShiftSemitones = pitchSemitones,
                                            linkPitchToSpeed = linkPitch,
                                        ),
                                    )
                                    preset = clean
                                    showSave = false
                                }
                            },
                        ) { Text("Save") }
                    },
                    dismissButton = { TextButton(onClick = { showSave = false }) { Text("Cancel") } },
                )
            }

            deletePreset?.let { target ->
                AlertDialog(
                    onDismissRequest = { deletePreset = null },
                    containerColor = tokens.dialogSurface,
                    titleContentColor = tokens.textPrimary,
                    textContentColor = tokens.textPrimary,
                    title = { Text("Delete preset $target?") },
                    confirmButton = {
                        TextButton(onClick = {
                            customPresets = EqPresetStore.delete(context, target)
                            if (preset == target) preset = null
                            deletePreset = null
                        }) { Text("Delete") }
                    },
                    dismissButton = { TextButton(onClick = { deletePreset = null }) { Text("Cancel") } },
                )
            }

            // Interactive Lounge-style EQ curve editor (works for both 10-Band AND System EQ!)
            if (useSystemEq && (sysEq == null || sysGains.isEmpty())) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp)
                        .clip(RoundedCornerShape(24.dp))
                        .background(tokens.glassFill)
                        .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(24.dp))
                        .padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Icon(Icons.Rounded.Tune, contentDescription = null, tint = tokens.accent, modifier = Modifier.size(32.dp))
                    Text(
                        text = if (mooziacAudioSessionId == 0 || mooziacAudioSessionId == C.AUDIO_SESSION_ID_UNSET) {
                            "Start playing a song to attach the System Equalizer"
                        } else {
                            "System Equalizer isn't available on this device"
                        },
                        color = tokens.textPrimary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Medium,
                        textAlign = TextAlign.Center,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(onClick = { haptics.click(); sysAttachTick++ }) {
                            Text("Retry")
                        }
                        Button(
                            onClick = { switchMode(false) },
                            colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                        ) {
                            Text("Use 10-Band")
                        }
                    }
                }
            } else {
                val fieldColor = lerp(tokens.textPrimary, tokens.accent, 0.57f)
                val glow = remember(tokens.accent) { Brush.radialGradient(listOf(tokens.accent.copy(alpha = 0.24f), Color.Transparent)) }
                var touchPos by remember { mutableStateOf<Offset?>(null) }
                var activeBand by remember { mutableIntStateOf(-1) }
                val bandCount = activeGains.size

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(276.dp)
                        .clip(RoundedCornerShape(24.dp))
                        .background(tokens.glassFill)
                        .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(24.dp))
                        .pointerInput(activeEnabled, useSystemEq, bandCount, activeMaxDb) {
                            fun applyTouch(pos: Offset) {
                                if (activeGains.isEmpty()) return
                                val plot = EqPlot(size.width.toFloat(), size.height.toFloat(), 30.dp.toPx(), activeGains.size, activeMaxDb)
                                val band = plot.band(pos.x)
                                val rawDb = plot.db(pos.y)
                                val db = if (useSystemEq) rawDb.coerceIn(sysMinDb, sysMaxDb) else rawDb
                                touchPos = Offset(pos.x.coerceIn(0f, size.width.toFloat()), plot.y(db))
                                if (band == activeBand && activeGains[band] == db) return
                                plot.stroke(activeGains, activeBand, band, db)
                                if (band != activeBand) haptics.tab()
                                activeBand = band
                                if (useSystemEq) {
                                    sysPreset = null
                                    commitSystem(persist = false)
                                } else {
                                    preset = null
                                    commitSoftware(persist = false)
                                }
                            }
                            awaitEachGesture {
                                val down = awaitFirstDown(requireUnconsumed = false)
                                down.consume()
                                applyTouch(down.position)
                                try {
                                    drag(down.id) { change ->
                                        change.consume()
                                        applyTouch(change.position)
                                    }
                                } finally {
                                    if (useSystemEq) {
                                        commitSystem(persist = true)
                                    } else {
                                        EqSettings.save(context)
                                    }
                                    touchPos = null
                                    activeBand = -1
                                }
                            }
                        },
                ) {
                    val spacing = if (lowPower) 22.dp else 15.dp
                    Canvas(Modifier.fillMaxSize().background(glow)) {
                        val step = spacing.toPx()
                        val cols = (size.width / step).toInt()
                        val rows = (size.height / step).toInt()
                        val time = phase.floatValue
                        val level = if (activeEnabled) energy.floatValue else energy.floatValue * 0.35f
                        val plot = EqPlot(size.width, size.height, 30.dp.toPx(), activeGains.size, activeMaxDb)
                        val touch = touchPos
                        val stroke = if (lowPower) 1.8.dp.toPx() else 1.5.dp.toPx()
                        val reach = size.minDimension * (0.38f + level * 0.18f)
                        for (col in 0 until cols) {
                            val x = center.x + (col - (cols - 1) / 2f) * step
                            val curveY = plot.curveY(x, activeGains)
                            val pull = if (touch == null) 0f else (1f - abs(x - touch.x) / reach).coerceIn(0f, 1f)
                            val pulse = (sin(time * 3.5f - x / size.width * 6.28f) + 1f) * 0.5f
                            val focus = if (touch == null) Offset(x, curveY) else Offset(
                                x + (touch.x - x) * pull, curveY + (touch.y - curveY) * pull,
                            )
                            for (row in 0 until rows) {
                                val p = Offset(x, center.y + (row - (rows - 1) / 2f) * step)
                                val delta = focus - p
                                val distance = delta.getDistance().coerceAtLeast(1f)
                                val proximity = (1f - distance / reach).coerceIn(0f, 1f)
                                val intensity = proximity * (0.14f + level * 0.2f + pull * 0.32f + pulse * 0.08f)
                                val length = minOf(distance, step * (0.06f + intensity))
                                drawLine(
                                    fieldColor.copy(alpha = (0.07f + intensity).coerceAtMost(0.78f)),
                                    p, p + delta * (length / distance), strokeWidth = stroke, cap = StrokeCap.Round,
                                )
                            }
                        }
                        val zeroY = plot.y(0f)
                        drawLine(
                            color = tokens.textPrimary.copy(alpha = 0.20f),
                            start = Offset(12.dp.toPx(), zeroY),
                            end = Offset(size.width - 12.dp.toPx(), zeroY),
                            strokeWidth = 1.dp.toPx(),
                        )

                        val points = List(activeGains.size) { i ->
                            Offset(plot.step * (i + 0.5f), plot.y(activeGains[i]))
                        }
                        val curve = Path().apply {
                            moveTo(points.first().x, points.first().y)
                            for (i in 0 until points.lastIndex) {
                                val p0 = points[i]
                                val p1 = points[i + 1]
                                val handle = plot.step / 3f
                                cubicTo(p0.x + handle, p0.y, p1.x - handle, p1.y, p1.x, p1.y)
                            }
                        }
                        val curveColor = if (activeEnabled) tokens.accent else tokens.textSecondary
                        if (!lowPower) {
                            drawPath(
                                curve, curveColor.copy(alpha = if (touch != null) 0.20f else 0.08f + level * 0.1f),
                                style = Stroke(width = (8f + level * 5f).dp.toPx(), cap = StrokeCap.Round),
                            )
                        }
                        if (touch != null && activeBand in points.indices) {
                            val radius = 44.dp.toPx()
                            drawCircle(
                                Brush.radialGradient(listOf(tokens.accent.copy(0.48f), Color.Transparent), center = touch, radius = radius),
                                radius, touch,
                            )
                            drawLine(tokens.textPrimary.copy(0.7f), points[activeBand], touch, 2.dp.toPx())
                            drawCircle(tokens.textPrimary, 11.dp.toPx(), touch, style = Stroke(1.5.dp.toPx()))
                        }
                        drawPath(
                            path = curve,
                            color = curveColor.copy(alpha = 0.88f),
                            style = Stroke(width = 2.6.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
                        )
                        points.forEachIndexed { i, pt ->
                            val isTouchBand = i == activeBand
                            drawCircle(
                                color = if (isTouchBand) tokens.textPrimary else curveColor,
                                radius = if (isTouchBand) 6.5.dp.toPx() else 4.dp.toPx(),
                                center = pt,
                            )
                        }
                    }

                    // Top dB readouts & bottom frequency labels
                    Column(
                        modifier = Modifier.fillMaxSize().padding(vertical = 10.dp),
                        verticalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(Modifier.fillMaxWidth()) {
                            for (i in activeGains.indices) {
                                Text(
                                    text = (if (activeGains[i] > 0f) "+" else "") +
                                        (if (activeGains[i] % 1f == 0f) activeGains[i].toInt().toString() else activeGains[i].toString()),
                                    color = if (i == activeBand || (activeEnabled && activeGains[i] != 0f)) tokens.accent else tokens.textSecondary,
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f),
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                        Row(Modifier.fillMaxWidth()) {
                            for (i in activeLabels.indices) {
                                Text(
                                    text = activeLabels[i],
                                    color = if (i == activeBand) tokens.textPrimary else tokens.textSecondary,
                                    fontSize = 11.sp,
                                    fontWeight = if (i == activeBand) FontWeight.Bold else FontWeight.Medium,
                                    modifier = Modifier.weight(1f),
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }
            }

            // Bottom control card
            if (!useSystemEq) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(tokens.glassFill)
                        .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(18.dp))
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Overall Level", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        Text(
                            text = "${if (pre > 0f) "+" else ""}${round(pre * 10f) / 10f} dB",
                            color = tokens.accent,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    Slider(
                        value = pre,
                        onValueChange = { pre = it; commitSoftware() },
                        valueRange = -12f..6f,
                        colors = SliderDefaults.colors(
                            thumbColor = tokens.accent,
                            activeTrackColor = tokens.accent,
                            inactiveTrackColor = tokens.fieldFill,
                        ),
                    )
                    Text(
                        text = "Lower this if loud music sounds crackly after boosting.",
                        color = tokens.textSecondary,
                        fontSize = 12.sp,
                    )
                }
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(tokens.glassFill)
                        .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(18.dp))
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("System Audio Effects", color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                            val detail = if (sysGains.isNotEmpty()) {
                                "${sysGains.size}-band hardware EQ · ±${round(activeMaxDb).toInt()} dB"
                            } else {
                                "Uses your phone's built-in audio processor"
                            }
                            Text(detail, color = tokens.textSecondary, fontSize = 12.sp)
                        }
                    }
                    Button(
                        onClick = {
                            haptics.click()
                            val sessionId = mooziacAudioSessionId
                            if (sessionId == 0 || sessionId == C.AUDIO_SESSION_ID_UNSET) {
                                Toast.makeText(context, "Start playing a song first", Toast.LENGTH_SHORT).show()
                            } else {
                                // Release our handle before opening the OEM panel so it has exclusive control
                                releaseSystemEqualizer()
                                sysEq = null
                                runCatching {
                                    context.startActivity(
                                        Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL)
                                            .putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId)
                                            .putExtra(AudioEffect.EXTRA_PACKAGE_NAME, context.packageName)
                                            .putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                                    )
                                }.onFailure {
                                    Toast.makeText(context, "No system equalizer panel on this phone", Toast.LENGTH_SHORT).show()
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = tokens.fieldFill, contentColor = tokens.textPrimary),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Open Phone's Equalizer Panel (Dolby / Wavelet)")
                    }
                }
            }

            // Spatial Audio & Dolby Atmos card (hardware capability detection + stereo widening DSP)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(tokens.glassFill)
                    .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(18.dp))
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Icon(
                        Icons.Rounded.SurroundSound,
                        contentDescription = null,
                        tint = if (spatialEnabled || spatialStatus.spatializerEnabled) tokens.accent else tokens.textSecondary,
                    )
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                text = "Spatial Audio",
                                color = tokens.textPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            EffectStatePill(active = spatialEnabled, tokens = tokens)
                        }
                        Text(
                            text = "Widens stereo soundstage · ${spatialStatus.summaryLine()}",
                            color = if (spatialEnabled) tokens.accent else tokens.textSecondary,
                            fontSize = 11.5.sp,
                        )
                    }
                    Switch(
                        checked = spatialEnabled,
                        onCheckedChange = { on ->
                            haptics.toggle(on)
                            spatialEnabled = on
                            EqSettings.spatialEnabled = on
                            EqSettings.save(context)
                        },
                        colors = mooziacSwitchColors(tokens),
                    )
                }
                if (spatialEnabled) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Stereo Widening", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("${round(spatialWidth * 100f).toInt()}%", color = tokens.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Slider(
                        value = spatialWidth,
                        onValueChange = {
                            spatialWidth = it
                            EqSettings.spatialWidth = it
                        },
                        onValueChangeFinished = { EqSettings.save(context) },
                        valueRange = 0f..1f,
                        colors = SliderDefaults.colors(
                            thumbColor = tokens.accent,
                            activeTrackColor = tokens.accent,
                            inactiveTrackColor = tokens.fieldFill,
                        ),
                    )
                }
                Text(
                    text = "Adds spatial width to stereo tracks with automatic headroom. Turn off if using your phone's built-in Dolby Atmos toggle to avoid double-processing. True Atmos (EAC3-JOC / AC-4) plays natively via Android Spatializer when a track supports it.",
                    color = tokens.textSecondary,
                    fontSize = 11.5.sp,
                )
            }

            // Audio Effects (Speed, Pitch Shift, Reverb, Muffle, 8D, Bass Boost)
            Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(tokens.glassFill)
                .border(0.8.dp, tokens.glassBorder, RoundedCornerShape(22.dp))
                .padding(16.dp),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val anyEffectActive = bassBoostDb > 0.2f || reverbMix > 0.02f || muffleAmount > 0.02f ||
                    eightDEnabled || abs(playbackSpeed - 1f) > 0.01f || (!linkPitch && abs(pitchSemitones) > 0.1f)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = "Audio Effects",
                            color = tokens.textPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        EffectStatePill(active = anyEffectActive, tokens = tokens)
                    }
                    Text(
                        text = "Reset Effects",
                        color = if (anyEffectActive) tokens.accent else tokens.textTertiary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable(enabled = anyEffectActive) {
                                haptics.confirm()
                                bassBoostDb = 0f; reverbMix = 0f; muffleAmount = 0f
                                eightDEnabled = false; eightDSpeed = 0.35f
                                playbackSpeed = 1f; pitchSemitones = 0f; linkPitch = false
                                EqSettings.bassBoostDb = 0f; EqSettings.reverbMix = 0f; EqSettings.muffleAmount = 0f
                                EqSettings.eightDEnabled = false; EqSettings.eightDSpeed = 0.35f
                                EqSettings.playbackSpeed = 1f; EqSettings.pitchShiftSemitones = 0f; EqSettings.linkPitchToSpeed = false
                                EqSettings.save(context)
                                playerCoord?.setSpeedAndPitch(1f, false, 0f)
                            }
                            .padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
                Text(
                    text = "These effects apply immediately even when the 10-Band EQ switch above is OFF.",
                    color = tokens.textTertiary,
                    fontSize = 11.sp,
                )
                // Quick one-tap presets
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    listOf("Normal", "Slowed + Reverb", "Nightcore", "Muffled Lo-Fi", "8D Concert", "Bass Boost").forEach { name ->
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(tokens.fieldFill)
                                .border(0.6.dp, tokens.glassBorder, CircleShape)
                                .clickable {
                                    when (name) {
                                        "Slowed + Reverb" -> {
                                            playbackSpeed = 0.85f; linkPitch = true; pitchSemitones = 0f; reverbMix = 0.38f; muffleAmount = 0.12f; eightDEnabled = false; spatialEnabled = true; spatialWidth = 0.65f; bassBoostDb = 2f
                                        }
                                        "Nightcore" -> {
                                            playbackSpeed = 1.22f; linkPitch = true; pitchSemitones = 0f; reverbMix = 0.08f; muffleAmount = 0f; eightDEnabled = false; spatialEnabled = false; bassBoostDb = 0f
                                        }
                                        "Muffled Lo-Fi" -> {
                                            playbackSpeed = 0.94f; linkPitch = true; pitchSemitones = 0f; reverbMix = 0.28f; muffleAmount = 0.62f; eightDEnabled = false; spatialEnabled = false; bassBoostDb = 3f
                                        }
                                        "8D Concert" -> {
                                            playbackSpeed = 1f; linkPitch = false; pitchSemitones = 0f; reverbMix = 0.26f; muffleAmount = 0f; eightDEnabled = true; eightDSpeed = 0.35f; spatialEnabled = true; spatialWidth = 0.8f; bassBoostDb = 1.5f
                                        }
                                        "Bass Boost" -> {
                                            playbackSpeed = 1f; linkPitch = false; pitchSemitones = 0f; reverbMix = 0f; muffleAmount = 0f; eightDEnabled = false; spatialEnabled = false; bassBoostDb = 6.5f
                                        }
                                        else -> {
                                            playbackSpeed = 1f; linkPitch = false; pitchSemitones = 0f; reverbMix = 0f; muffleAmount = 0f; eightDEnabled = false; spatialEnabled = false; spatialWidth = 0.45f; bassBoostDb = 0f
                                        }
                                    }
                                    EqSettings.bassBoostDb = bassBoostDb
                                    EqSettings.reverbMix = reverbMix
                                    EqSettings.muffleAmount = muffleAmount
                                    EqSettings.eightDEnabled = eightDEnabled
                                    EqSettings.eightDSpeed = eightDSpeed
                                    EqSettings.spatialEnabled = spatialEnabled
                                    EqSettings.spatialWidth = spatialWidth
                                    EqSettings.playbackSpeed = playbackSpeed
                                    EqSettings.pitchShiftSemitones = pitchSemitones
                                    EqSettings.linkPitchToSpeed = linkPitch
                                    EqSettings.save(context)
                                    playerCoord?.setSpeedAndPitch(playbackSpeed, linkPitch, pitchSemitones)
                                }
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                        ) {
                            Text(name, color = tokens.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Bass Boost", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Adds punch to low drums & bass (60 Hz)", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Text(if (bassBoostDb <= 0.1f) "OFF" else "+${String.format("%.1f", bassBoostDb)} dB", color = if (bassBoostDb <= 0.1f) tokens.textTertiary else tokens.accent, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Slider(
                    value = bassBoostDb,
                    onValueChange = { bassBoostDb = it; EqSettings.bassBoostDb = it },
                    onValueChangeFinished = { EqSettings.save(context) },
                    valueRange = 0f..12f,
                    colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Reverb / Ambience", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Adds roomy hall echo", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Text(if (reverbMix <= 0.01f) "OFF" else "${round(reverbMix * 100f).toInt()}%", color = if (reverbMix <= 0.01f) tokens.textTertiary else tokens.accent, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Slider(
                    value = reverbMix,
                    onValueChange = { reverbMix = it; EqSettings.reverbMix = it },
                    onValueChangeFinished = { EqSettings.save(context) },
                    valueRange = 0f..1f,
                    colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Muffle (Lo-Fi Filter)", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Softens highs for an underwater / lo-fi vibe", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Text(if (muffleAmount <= 0.01f) "OFF" else "${round(muffleAmount * 100f).toInt()}%", color = if (muffleAmount <= 0.01f) tokens.textTertiary else tokens.accent, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Slider(
                    value = muffleAmount,
                    onValueChange = { muffleAmount = it; EqSettings.muffleAmount = it },
                    onValueChangeFinished = { EqSettings.save(context) },
                    valueRange = 0f..1f,
                    colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                )
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("8D Orbit Audio", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                            EffectStatePill(active = eightDEnabled, tokens = tokens)
                        }
                        Text("Moves sound smoothly left & right (best on headphones)", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Switch(
                        checked = eightDEnabled,
                        onCheckedChange = { on ->
                            haptics.toggle(on)
                            eightDEnabled = on
                            EqSettings.eightDEnabled = on
                            EqSettings.save(context)
                        },
                        colors = mooziacSwitchColors(tokens),
                    )
                }
                if (eightDEnabled) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("8D Orbit Speed", color = tokens.textSecondary, fontSize = 12.sp)
                        Text("${String.format("%.2f", eightDSpeed)} Hz", color = tokens.accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Slider(
                        value = eightDSpeed,
                        onValueChange = { eightDSpeed = it; EqSettings.eightDSpeed = it },
                        onValueChangeFinished = { EqSettings.save(context) },
                        valueRange = 0.1f..1.2f,
                        colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                    )
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Playback Speed", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Changes tempo (1.00× = original speed)", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Text(if (abs(playbackSpeed - 1f) < 0.01f) "Normal" else "${String.format("%.2f", playbackSpeed)}×", color = if (abs(playbackSpeed - 1f) < 0.01f) tokens.textTertiary else tokens.accent, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Slider(
                    value = playbackSpeed,
                    onValueChange = {
                        playbackSpeed = it
                        playerCoord?.setSpeedAndPitch(it, linkPitch, pitchSemitones)
                    },
                    onValueChangeFinished = { EqSettings.save(context) },
                    valueRange = 0.5f..2f,
                    colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                )
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("Link Pitch to Speed", color = tokens.textPrimary, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
                        Text("ON = vinyl Slowed/Nightcore tone · OFF = keep voice pitch", color = tokens.textTertiary, fontSize = 11.sp)
                    }
                    Switch(
                        checked = linkPitch,
                        onCheckedChange = { on ->
                            haptics.toggle(on)
                            linkPitch = on
                            playerCoord?.setSpeedAndPitch(playbackSpeed, on, pitchSemitones)
                        },
                        colors = mooziacSwitchColors(tokens),
                    )
                }
                if (!linkPitch) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Pitch Shift", color = tokens.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        val sign = if (pitchSemitones > 0f) "+" else ""
                        Text("$sign${String.format("%.1f", pitchSemitones)} st", color = tokens.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Slider(
                        value = pitchSemitones,
                        onValueChange = {
                            pitchSemitones = it
                            playerCoord?.setSpeedAndPitch(playbackSpeed, false, it)
                        },
                        onValueChangeFinished = { EqSettings.save(context) },
                        valueRange = -12f..12f,
                        colors = SliderDefaults.colors(thumbColor = tokens.accent, activeTrackColor = tokens.accent, inactiveTrackColor = tokens.fieldFill),
                    )
                }
                Text(
                    text = "Tip: Tap \"+ Save current\" at the top to save your EQ curve and all Audio Effects together as a preset.",
                    color = tokens.textTertiary,
                    fontSize = 11.sp,
                )
            }
        }
        }
    }
}

@Composable
private fun EffectStatePill(active: Boolean, tokens: app.mooziac.ui.theme.MooziacUiTokens) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(99.dp))
            .background(if (active) tokens.accent.copy(alpha = 0.18f) else tokens.fieldFill)
            .border(0.6.dp, if (active) tokens.accent.copy(alpha = 0.55f) else tokens.glassBorder, RoundedCornerShape(99.dp))
            .padding(horizontal = 6.dp, vertical = 1.5.dp),
    ) {
        Text(
            text = if (active) "ON" else "OFF",
            color = if (active) tokens.accent else tokens.textTertiary,
            fontSize = 9.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = 0.5.sp,
        )
    }
}
