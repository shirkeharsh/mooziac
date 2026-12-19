package app.mooziac.ui.screens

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
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.RestartAlt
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.mooziac.core.playback.EqPresetStore
import app.mooziac.core.playback.EqSettings
import app.mooziac.core.playback.LoungeLevel
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.mooziacSwitchColors
import kotlin.math.abs
import kotlin.math.round
import kotlin.math.sin

var showEqualizer by mutableStateOf(false)

private val PRESETS = linkedMapOf(
    "Flat" to floatArrayOf(0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f, 0f),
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
internal class EqPlot(private val width: Float, height: Float, private val inset: Float) {
    val step = width.coerceAtLeast(1f) / EqSettings.BANDS
    private val span = (height - inset * 2).coerceAtLeast(1f)
    fun band(x: Float) = (x / step).toInt().coerceIn(0, EqSettings.BANDS - 1)
    fun y(db: Float) = inset + span * (0.5f - db / (2f * EqSettings.MAX_DB))
    fun db(y: Float): Float {
        val fraction = ((y - inset) / span).coerceIn(0f, 1f)
        return round((1f - 2f * fraction) * EqSettings.MAX_DB * 2f) / 2f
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
        val index = (x / step - 0.5f).coerceIn(0f, gains.lastIndex.toFloat())
        val left = index.toInt()
        val right = (left + 1).coerceAtMost(gains.lastIndex)
        val t = index - left
        return y(gains[left] + (gains[right] - gains[left]) * t * t * (3f - 2f * t))
    }
}

@Composable
fun EqualizerHost() {
    if (!showEqualizer) return
    val tokens = LocalMooziacTokens.current
    val lowPower = LocalLowPower.current
    val context = LocalContext.current
    val haptics = rememberMooziacHaptics()
    remember { EqSettings.load(context) }
    val gains = remember { mutableStateListOf(*EqSettings.gains.toTypedArray()) }
    var enabled by remember { mutableStateOf(EqSettings.enabled) }
    var pre by remember { mutableFloatStateOf(EqSettings.preampDb) }
    var preset by remember { mutableStateOf<String?>(null) }
    var customPresets by remember { mutableStateOf(EqPresetStore.load(context)) }
    var showSave by remember { mutableStateOf(false) }
    var deletePreset by remember { mutableStateOf<String?>(null) }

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

    fun commit(persist: Boolean = true) {
        for (i in 0 until EqSettings.BANDS) EqSettings.gains[i] = gains[i]
        EqSettings.preampDb = pre
        // Publish the new band values before the audio thread reads the volatile switch.
        EqSettings.enabled = enabled
        if (persist) EqSettings.save(context)
    }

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
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                IconButton(onClick = { haptics.click(); showEqualizer = false }) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back", tint = tokens.textPrimary)
                }
                Text(
                    text = "10-band Equalizer",
                    color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily,
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                )
                IconButton(
                    onClick = {
                        haptics.click()
                        for (i in 0 until EqSettings.BANDS) gains[i] = 0f
                        pre = 0f
                        preset = "Flat"
                        commit()
                    },
                ) {
                    Icon(Icons.Rounded.RestartAlt, contentDescription = "Reset", tint = tokens.textSecondary)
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
                Icon(Icons.Rounded.GraphicEq, contentDescription = null, tint = if (enabled) tokens.accent else tokens.textSecondary)
                Column(Modifier.weight(1f)) {
                    Text(
                        text = if (enabled) "Equalizer Active" else "Equalizer Bypassed",
                        color = tokens.textPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        text = preset ?: "Custom curve",
                        color = tokens.textSecondary,
                        fontSize = 12.sp,
                    )
                }
                Switch(
                    checked = enabled,
                    onCheckedChange = { haptics.toggle(it); enabled = it; commit() },
                    colors = mooziacSwitchColors(tokens),
                )
            }

            // Presets strip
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
                    // The user's own saved presets. Tap to apply, long-press to delete.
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
                                        enabled = true
                                        commit()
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
                    PRESETS.forEach { (name, values) ->
                        val selected = preset == name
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
                                    preset = name
                                    for (i in 0 until EqSettings.BANDS) gains[i] = values[i]
                                    // Lower the overall level by the biggest boost so loud settings don't distort
                                    pre = -(values.maxOrNull() ?: 0f).coerceAtLeast(0f)
                                    enabled = true
                                    commit()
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
                if (customPresets.isNotEmpty()) {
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
                                    android.widget.Toast.makeText(
                                        context, "That name is used by a built-in preset", android.widget.Toast.LENGTH_SHORT,
                                    ).show()
                                } else {
                                    customPresets = EqPresetStore.save(context, clean, gains.toList(), pre)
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

            // Interactive Lounge-style 10-band EQ field: drag anywhere to sculpt the curve
            val fieldColor = lerp(tokens.textPrimary, tokens.accent, 0.57f)
            val glow = remember(tokens.accent) { Brush.radialGradient(listOf(tokens.accent.copy(alpha = 0.24f), Color.Transparent)) }
            var touchPos by remember { mutableStateOf<Offset?>(null) }
            var activeBand by remember { mutableIntStateOf(-1) }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(276.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(tokens.glassFill)
                    .border(0.6.dp, tokens.glassBorder, RoundedCornerShape(24.dp))
                    .pointerInput(enabled) {
                        fun applyTouch(pos: Offset) {
                            val plot = EqPlot(size.width.toFloat(), size.height.toFloat(), 30.dp.toPx())
                            val band = plot.band(pos.x)
                            val db = plot.db(pos.y)
                            touchPos = Offset(pos.x.coerceIn(0f, size.width.toFloat()), plot.y(db))
                            if (band == activeBand && gains[band] == db) return
                            plot.stroke(gains, activeBand, band, db)
                            if (band != activeBand) haptics.tab()
                            activeBand = band
                            preset = null
                            commit(persist = false)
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
                                EqSettings.save(context)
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
                    val level = if (enabled) energy.floatValue else energy.floatValue * 0.35f
                    val plot = EqPlot(size.width, size.height, 30.dp.toPx())
                    val touch = touchPos
                    val stroke = if (lowPower) 1.8.dp.toPx() else 1.5.dp.toPx()
                    val reach = size.minDimension * (0.38f + level * 0.18f)
                    // Let each column trace the actual cubic. Near a finger the field
                    // converges on the touch point, even when playback is paused.
                    for (col in 0 until cols) {
                        val x = center.x + (col - (cols - 1) / 2f) * step
                        val curveY = plot.curveY(x, gains)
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
                            drawLine(fieldColor.copy(alpha = (0.07f + intensity).coerceAtMost(0.78f)),
                                p, p + delta * (length / distance), strokeWidth = stroke, cap = StrokeCap.Round)
                        }
                    }
                    val zeroY = plot.y(0f)
                    drawLine(
                        color = tokens.textPrimary.copy(alpha = 0.20f),
                        start = Offset(12.dp.toPx(), zeroY),
                        end = Offset(size.width - 12.dp.toPx(), zeroY),
                        strokeWidth = 1.dp.toPx(),
                    )

                    // Smooth EQ curve + band nodes
                    val points = List(EqSettings.BANDS) { i ->
                        Offset(plot.step * (i + 0.5f), plot.y(gains[i]))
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
                    val curveColor = if (enabled) tokens.accent else tokens.textSecondary
                    if (!lowPower) {
                        drawPath(curve, curveColor.copy(alpha = if (touch != null) 0.20f else 0.08f + level * 0.1f),
                            style = Stroke(width = (8f + level * 5f).dp.toPx(), cap = StrokeCap.Round))
                    }
                    if (touch != null && activeBand in points.indices) {
                        val radius = 44.dp.toPx()
                        drawCircle(Brush.radialGradient(listOf(tokens.accent.copy(0.48f), Color.Transparent),
                            center = touch, radius = radius), radius, touch)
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
                        for (i in 0 until EqSettings.BANDS) {
                            Text(
                                text = (if (gains[i] > 0f) "+" else "") +
                                    (if (gains[i] % 1f == 0f) gains[i].toInt().toString() else gains[i].toString()),
                                color = if (i == activeBand || (enabled && gains[i] != 0f)) tokens.accent else tokens.textSecondary,
                                fontSize = 10.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.weight(1f),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                    Row(Modifier.fillMaxWidth()) {
                        for (i in 0 until EqSettings.BANDS) {
                            Text(
                                text = LABELS[i],
                                color = if (i == activeBand) tokens.textPrimary else tokens.textSecondary,
                                fontSize = 11.sp,
                                fontWeight = if (i == activeBand) FontWeight.Bold else FontWeight.Medium,
                                modifier = Modifier.weight(1f),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                }
            }

            // Preamp / Overall level card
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
                    onValueChange = { pre = it; commit() },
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
        }
    }
}


