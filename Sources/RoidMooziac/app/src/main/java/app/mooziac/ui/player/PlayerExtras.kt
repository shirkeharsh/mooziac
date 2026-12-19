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
private var booster: LoudnessEnhancer? = null

@Composable
fun VolumeBoostRow(switchColors: SwitchColors) {
    var on by remember { mutableStateOf(booster?.enabled == true) }
    PlayerOptionRow(
        icon = Icons.AutoMirrored.Rounded.VolumeUp,
        label = "Volume Boost (+6 dB)",
        subtitle = "Increase maximum loudness",
    ) {
        Switch(
            checked = on,
            onCheckedChange = { enable ->
                runCatching {
                    val b = booster ?: LoudnessEnhancer(mooziacAudioSessionId).also { booster = it }
                    b.setTargetGain(600)
                    b.enabled = enable
                    on = enable
                }
            },
            colors = switchColors,
        )
    }
}

/** Styled Equalizer preset chips wired to Android's Equalizer AudioEffect. */
@Composable
fun EqPresetPills() {
    val tokens = LocalMooziacTokens.current
    val eq = remember {
        equalizer ?: runCatching { Equalizer(0, mooziacAudioSessionId).also { equalizer = it } }.getOrNull()
    } ?: return

    var activePreset by remember {
        mutableIntStateOf(if (eq.enabled) eq.currentPreset.toInt() else -1)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        val presets = remember(eq) {
            listOf(-1 to "Off") + (0 until eq.numberOfPresets).map { idx ->
                idx to eq.getPresetName(idx.toShort())
            }
        }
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
                                eq.enabled = false
                            } else {
                                eq.usePreset(idx.toShort())
                                eq.enabled = true
                            }
                            activePreset = idx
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
