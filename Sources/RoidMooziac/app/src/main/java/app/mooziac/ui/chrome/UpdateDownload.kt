package app.mooziac.ui.chrome

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import app.mooziac.core.update.UpdateState
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlin.math.*

@Composable
internal fun UpdatePulse(progress: Float?, modifier: Modifier, compact: Boolean = false) {
    val tokens = LocalMooziacTokens.current
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val animate = !LocalLowPower.current && lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    val phase = if (animate) rememberInfiniteTransition(label = "Update signal").animateFloat(
        0f, 1f, infiniteRepeatable(tween(2400, easing = LinearEasing)), label = "Wave",
    ) else null
    val target = progress?.coerceIn(0f, 1f)
    val filled = animateFloatAsState(target ?: 0f, tween(if (animate) 140 else 0, easing = LinearEasing), label = "Downloaded")
    val mint = if (tokens.isLightSurface) Color(0xFF007F81) else Color(0xFF72F3E2)
    val violet = if (tokens.isLightSurface) Color(0xFF6941C8) else Color(0xFFB7A1FF)
    val count = if (compact) 24 else 84
    val spokes = remember(count) {
        List(count) { i ->
            val angle = (2.0 * PI * i / count).toFloat()
            Offset(sin(angle), -cos(angle))
        }
    }
    Canvas(modifier.semantics {
        progressBarRangeInfo = target?.let { ProgressBarRangeInfo(it, 0f..1f) } ?: ProgressBarRangeInfo.Indeterminate
    }) {
        val d = size.minDimension
        val time = phase?.value ?: 0f
        val edge = filled.value
        for (i in spokes.indices) {
            val p = i.toFloat() / count
            val wave = sin((p * 7f - time * 2f) * 2f * PI).toFloat() * 0.5f + 0.5f
            val beat = sin((p * 3f + time) * 2f * PI).toFloat() * 0.5f + 0.5f
            val glow = if (target != null) (edge * count - i).coerceIn(0f, 1f)
                else (1f - ((time - p + 1f) % 1f) * 1.6f).coerceAtLeast(0f)
            val color = lerp(tokens.textSecondary.copy(0.22f), lerp(mint, violet, p), glow)
            val length = if (compact) 0.15f else 0.04f + (0.035f + 0.09f * glow) * wave * beat
            val radius = if (compact) 0.29f else 0.32f
            drawLine(color, center + spokes[i] * (d * radius), center + spokes[i] * (d * (radius + length)),
                strokeWidth = d * if (compact) 0.055f else 0.014f, cap = StrokeCap.Round)
        }
        if (!compact) {
            val angle = (target?.let { edge } ?: time) * 2f * PI.toFloat()
            val head = center + Offset(sin(angle), -cos(angle)) * (d * 0.285f)
            drawCircle(mint.copy(0.16f), d * 0.046f, head)
            drawCircle(mint, d * 0.019f, head)
        }
    }
}

@Composable
internal fun UpdateDownloadDialog(state: UpdateState.Downloading, hide: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    Dialog(onDismissRequest = hide) {
        Surface(shape = RoundedCornerShape(32.dp), color = tokens.dialogSurface) {
            Column(Modifier.fillMaxWidth().background(Brush.linearGradient(
                listOf(Color(0x168B76FF), Color.Transparent, Color(0x1420CBCA))))
                .padding(horizontal = 18.dp, vertical = 22.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Downloading update", style = MaterialTheme.typography.titleLarge, color = tokens.textPrimary)
                Text("Mooziac ${state.release.versionName}", color = tokens.textSecondary, fontSize = 14.sp)
                Box(Modifier.size(204.dp), contentAlignment = Alignment.Center) {
                    UpdatePulse(state.progress, Modifier.fillMaxSize())
                    Text(state.progress?.let { "${(it.coerceIn(0f, 1f) * 100).toInt()}%" } ?: "↓",
                        color = tokens.textPrimary, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                }
                TextButton(onClick = hide) { Text("Continue in background", color = tokens.accent) }
            }
        }
    }
}
