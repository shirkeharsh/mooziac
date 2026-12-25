package app.mooziac.ui.player

import android.content.Context
import android.content.Intent
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.playback.mooziacAudioSessionId
import app.mooziac.ui.theme.LocalMooziacTokens

private var equalizer: Equalizer? = null
private var equalizerSessionId: Int = 0
private var booster: LoudnessEnhancer? = null
private var boosterSessionId: Int = 0

/** Releases Android AudioEffect handles when the ExoPlayer audio session changes or ends. */
fun releasePlayerAudioEffects() {
    runCatching { equalizer?.release() }
    equalizer = null
    equalizerSessionId = 0
    runCatching { booster?.release() }
    booster = null
    boosterSessionId = 0
}

/** Releases only the app-attached Android Equalizer so OEM/system EQ panels or 10-Band software EQ have full control. */
fun releaseSystemEqualizer() {
    runCatching {
        equalizer?.enabled = false
        equalizer?.release()
    }
    equalizer = null
    equalizerSessionId = 0
}

private fun obtainBooster(): LoudnessEnhancer? {
    val sid = mooziacAudioSessionId
    if (sid == 0 || sid == androidx.media3.common.C.AUDIO_SESSION_ID_UNSET) return null
    if (booster == null || boosterSessionId != sid) {
        runCatching { booster?.release() }
        booster = runCatching { LoudnessEnhancer(sid) }.getOrNull()
        boosterSessionId = if (booster != null) sid else 0
    }
    return booster
}

/** Lazily attaches Android's hardware/system Equalizer to the current valid ExoPlayer audio session. */
fun obtainSystemEqualizer(): Equalizer? {
    val sid = mooziacAudioSessionId
    if (sid == 0 || sid == androidx.media3.common.C.AUDIO_SESSION_ID_UNSET) return null
    if (equalizer == null || equalizerSessionId != sid) {
        runCatching { equalizer?.release() }
        equalizer = runCatching { Equalizer(0, sid) }.getOrNull()
        equalizerSessionId = if (equalizer != null) sid else 0
    }
    return equalizer
}

fun saveSystemEqPrefs(context: Context, enabled: Boolean, presetName: String?, bandLevelsMb: List<Short>) {
    val editor = context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE).edit()
    editor.putBoolean("sys_on", enabled)
    editor.putString("sys_preset", presetName)
    editor.putInt("sys_count", bandLevelsMb.size)
    bandLevelsMb.forEachIndexed { idx, mb -> editor.putInt("sys_b$idx", mb.toInt()) }
    editor.apply()
}

fun loadSystemEqEnabled(context: Context): Boolean =
    context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE).getBoolean("sys_on", false)

fun loadSystemEqPreset(context: Context): String? =
    context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE).getString("sys_preset", null)

fun loadSystemEqBands(context: Context, expectedCount: Int): List<Short>? {
    val p = context.applicationContext.getSharedPreferences("equalizer", Context.MODE_PRIVATE)
    if (p.getInt("sys_count", -1) != expectedCount) return null
    return List(expectedCount) { idx -> p.getInt("sys_b$idx", 0).toShort() }
}

/** Restores the saved System Equalizer state after ExoPlayer binds a new audio session ID. */
fun reapplySystemEqualizerIfEnabled(context: Context) {
    app.mooziac.core.playback.EqSettings.load(context)
    if (!app.mooziac.core.playback.EqSettings.useSystemEq) return
    if (!loadSystemEqEnabled(context)) return
    runCatching {
        val eq = obtainSystemEqualizer() ?: return
        val count = eq.numberOfBands.toInt()
        val saved = loadSystemEqBands(context, count)
        val range = eq.bandLevelRange
        if (saved != null && range != null && range.size >= 2) {
            for (i in 0 until count) {
                eq.setBandLevel(i.toShort(), saved[i].coerceIn(range[0], range[1]))
            }
        }
        eq.enabled = true
    }
}

@Composable
fun VolumeBoostRow(switchColors: SwitchColors) {
    var on by remember(mooziacAudioSessionId) { mutableStateOf(boosterSessionId == mooziacAudioSessionId && booster?.enabled == true) }
    PlayerOptionRow(
        icon = Icons.AutoMirrored.Rounded.VolumeUp,
        label = "Volume Boost (+6 dB)",
        subtitle = "Increase maximum loudness",
    ) {
        Switch(
            checked = on,
            onCheckedChange = { enable ->
                runCatching {
                    val b = obtainBooster() ?: return@runCatching
                    b.setTargetGain(600)
                    b.enabled = enable
                    on = enable
                }
            },
            colors = switchColors,
        )
    }
}

/** Styled Equalizer preset chips — attaches Android's Equalizer only when tapped so it never blocks the System Equalizer. */
@Composable
fun EqPresetPills() {
    val tokens = LocalMooziacTokens.current
    val context = androidx.compose.ui.platform.LocalContext.current
    val presets = remember(mooziacAudioSessionId) {
        val existing = if (equalizerSessionId == mooziacAudioSessionId) equalizer else null
        if (existing != null) {
            listOf(-1 to "Off") + (0 until existing.numberOfPresets).map { idx ->
                idx to existing.getPresetName(idx.toShort())
            }
        } else {
            listOf(-1 to "Off", 0 to "Normal", 1 to "Classical", 2 to "Dance", 3 to "Flat", 4 to "Folk", 5 to "Heavy Metal", 6 to "Hip Hop", 7 to "Jazz", 8 to "Pop", 9 to "Rock")
        }
    }

    var activePreset by remember(mooziacAudioSessionId) {
        mutableIntStateOf(
            if (equalizerSessionId == mooziacAudioSessionId && equalizer?.enabled == true) {
                equalizer?.currentPreset?.toInt() ?: -1
            } else -1
        )
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        presets.forEach { (idx, label) ->
            val selected = activePreset == idx
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (selected) tokens.accent else tokens.fieldFill)
                    .border(1.dp, if (selected) tokens.accent else tokens.glassBorder, CircleShape)
                    .clickable {
                        runCatching {
                            if (idx < 0) {
                                releaseSystemEqualizer()
                                saveSystemEqPrefs(context, false, null, emptyList())
                                activePreset = -1
                            } else {
                                val eq = obtainSystemEqualizer() ?: return@runCatching
                                if (idx < eq.numberOfPresets) {
                                    eq.usePreset(idx.toShort())
                                    eq.enabled = true
                                    app.mooziac.core.playback.EqSettings.useSystemEq = true
                                    app.mooziac.core.playback.EqSettings.save(context)
                                    val levels = List(eq.numberOfBands.toInt()) { b -> eq.getBandLevel(b.toShort()) }
                                    saveSystemEqPrefs(context, true, eq.getPresetName(idx.toShort()), levels)
                                    activePreset = idx
                                }
                            }
                        }
                    }
                    .padding(horizontal = 14.dp, vertical = 7.dp),
            ) {
                Text(
                    text = label,
                    color = if (selected) tokens.onAccent else tokens.textPrimary,
                    fontSize = 12.5.sp,
                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                )
            }
        }
    }
}

@Composable
fun AudioEnhancementRows(switchColors: SwitchColors) {
    var normalize by remember { mutableStateOf(app.mooziac.core.playback.normalizeLoudness) }
    var crossfade by remember { mutableStateOf(app.mooziac.core.playback.fadeBetweenSongs) }
    var crossfadeSec by remember { mutableIntStateOf(app.mooziac.core.playback.crossfadeDurationSec) }

    PlayerOptionRow(Icons.Rounded.GraphicEq, "Sound Check (Even Loudness)") {
        Switch(
            checked = normalize,
            onCheckedChange = {
                normalize = it
                app.mooziac.core.playback.normalizeLoudness = it
            },
            colors = switchColors,
        )
    }

    PlayerOptionRow(Icons.Rounded.Shuffle, if (crossfade && crossfadeSec > 0) "Crossfade Songs (${crossfadeSec}s)" else "Crossfade Songs") {
        Switch(
            checked = crossfade,
            onCheckedChange = {
                crossfade = it
                app.mooziac.core.playback.fadeBetweenSongs = it
            },
            colors = switchColors,
        )
    }

    if (crossfade) {
        androidx.compose.material3.Slider(
            value = crossfadeSec.toFloat(),
            onValueChange = {
                val sec = it.toInt().coerceIn(0, 12)
                crossfadeSec = sec
                app.mooziac.core.playback.crossfadeDurationSec = sec
            },
            valueRange = 0f..12f,
            steps = 11,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        )
    }
}

fun shareLine(context: Context, line: String, title: String, artist: String) {
    if (android.os.Build.VERSION.SDK_INT >= 29 && shareCard(context, line, "$title · $artist")) return
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "“$line”\n$title · $artist")
    context.startActivity(Intent.createChooser(send, "Share lyric"))
}

fun translateLine(context: Context, line: String) {
    val intent = Intent(Intent.ACTION_PROCESS_TEXT).setType("text/plain")
        .putExtra(Intent.EXTRA_PROCESS_TEXT, line)
        .putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
    runCatching { context.startActivity(Intent.createChooser(intent, "Translate with")) }
}

/** Draws the line on a square card, saves it to Pictures and opens the share sheet. */
@androidx.annotation.RequiresApi(29)
private fun shareCard(context: Context, line: String, credit: String): Boolean = runCatching {
    val bmp = android.graphics.Bitmap.createBitmap(1080, 1080, android.graphics.Bitmap.Config.ARGB_8888)
    val canvas = android.graphics.Canvas(bmp)
    canvas.drawColor(android.graphics.Color.rgb(32, 45, 72))
    val paint = android.text.TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; textSize = 68f; isFakeBoldText = true }
    canvas.translate(90f, 300f)
    val layout = android.text.StaticLayout.Builder.obtain(line, 0, line.length, paint, 900).build()
    layout.draw(canvas)
    paint.textSize = 36f
    canvas.drawText(credit, 0f, layout.height + 100f, paint)
    val values = android.content.ContentValues().apply {
        put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, "lyric_${System.currentTimeMillis()}.png")
        put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/png")
    }
    val uri = context.contentResolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)!!
    context.contentResolver.openOutputStream(uri)!!.use { bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
    val send = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(send, "Share lyric card"))
}.isSuccess
