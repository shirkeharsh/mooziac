package app.mooziac.ui.chrome

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Radio
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import app.mooziac.ui.theme.LocalLowPower
import app.mooziac.ui.theme.LocalMooziacTokens

@Composable
internal fun RadioWaves(tint: Color, modifier: Modifier, animate: Boolean = true) {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val motion = animate && !LocalLowPower.current && lifecycle == Lifecycle.State.RESUMED
    val phase = if (motion) rememberInfiniteTransition(label = "Broadcast").animateFloat(
        0f, 1f, infiniteRepeatable(tween(1350, easing = LinearEasing)), label = "Signal",
    ) else null
    Canvas(modifier) {
        val d = size.minDimension
        drawCircle(tint, d * 0.105f)
        val stroke = Stroke(width = d * 0.085f, cap = StrokeCap.Round)
        for (ring in 0..1) {
            val t = ((phase?.value ?: 0.20f) + ring * 0.5f) % 1f
            val r = d * (0.17f + t * 0.31f)
            val alpha = if (phase == null) 1f else (4f * t * (1f - t)).coerceIn(0f, 1f)
            for (side in 0..1) drawArc(tint, -44f + side * 180f, 88f, false,
                topLeft = center - Offset(r, r), size = Size(r * 2, r * 2), alpha = alpha, style = stroke)
        }
    }
}

@Composable
internal fun RadioToggle(active: Boolean, onToggle: () -> Unit, animate: Boolean = true, menu: Boolean = false) {
    val tokens = LocalMooziacTokens.current
    val shape = if (menu) RoundedCornerShape(14.dp) else CircleShape
    val fill by animateColorAsState(when {
        active -> tokens.accent
        menu -> Color.Transparent
        else -> tokens.glassFill
    }, tween(180), label = "Radio tint")
    val ink = if (active) tokens.onAccent else tokens.textPrimary
    Row(Modifier.then(if (menu) Modifier.fillMaxWidth() else Modifier.size(40.dp))
        .clip(shape).background(fill)
        .then(if (!menu && !active) Modifier.border(1.dp, tokens.glassBorder, shape) else Modifier)
        .toggleable(value = active, role = Role.Switch, onValueChange = { onToggle() })
        .then(if (menu) Modifier.padding(horizontal = 9.dp, vertical = 13.dp) else Modifier),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = if (menu) Arrangement.spacedBy(14.dp) else Arrangement.Center) {
        val size = Modifier.size(if (menu) 22.dp else 20.dp)
        if (active) RadioWaves(ink, size, animate)
        else Icon(Icons.Rounded.Radio, "Radio", size, tint = tokens.accent)
        if (menu) {
            Text("Radio", color = ink, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, maxLines = 1)
        }
    }
}
