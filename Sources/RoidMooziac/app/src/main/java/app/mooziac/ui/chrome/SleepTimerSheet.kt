package app.mooziac.ui.chrome

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacTimecodeStyle

private val SLEEP_PRESETS = listOf(
    5 to "5 minutes",
    10 to "10 minutes",
    15 to "15 minutes",
    30 to "30 minutes",
    45 to "45 minutes",
    60 to "1 hour",
)

fun formatSleepRemaining(sec: Int): String {
    val mins = sec / 60
    val secs = sec % 60
    return if (mins >= 60) {
        "%d:%02d:%02d".format(mins / 60, mins % 60, secs)
    } else {
        "%d:%02d".format(mins, secs)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SleepTimerSheet(
    state: PlayerUiState,
    onSelectMinutes: (Int) -> Unit,
    onSelectEndOfTrack: () -> Unit,
    onCancelTimer: () -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val remaining = state.sleepTimerRemainingSec
    val activeSummary = when {
        state.sleepAtEndOfTrack -> "Stops when current song ends"
        remaining != null -> "Stopping in ${formatSleepRemaining(remaining)}"
        else -> "Pause music automatically"
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = tokens.dialogSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons.Rounded.Bedtime, contentDescription = null, tint = tokens.accent)
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "Sleep Timer",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = activeSummary,
                        style = MooziacTimecodeStyle,
                        color = if (remaining != null || state.sleepAtEndOfTrack) tokens.accent else tokens.textSecondary,
                        fontSize = 12.sp,
                    )
                }
            }

            Spacer(Modifier.height(4.dp))

            SLEEP_PRESETS.chunked(2).forEach { pair ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    pair.forEach { (mins, label) ->
                        SleepOptionTile(
                            label = label,
                            selected = false,
                            modifier = Modifier.weight(1f),
                            onClick = {
                                onSelectMinutes(mins)
                                onDismiss()
                            },
                        )
                    }
                }
            }

            SleepOptionTile(
                label = "When Current Song Ends",
                selected = state.sleepAtEndOfTrack,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    onSelectEndOfTrack()
                    onDismiss()
                },
            )

            if (remaining != null || state.sleepAtEndOfTrack) {
                SleepOptionTile(
                    label = "Turn Off Timer",
                    selected = false,
                    accentOverride = Color(0xFFFF453A),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        onCancelTimer()
                        onDismiss()
                    },
                )
            }
        }
    }
}

@Composable
private fun SleepOptionTile(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    accentOverride: Color? = null,
) {
    val tokens = LocalMooziacTokens.current
    val fg = accentOverride ?: if (selected) tokens.accent else tokens.textPrimary
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) tokens.accent.copy(alpha = 0.16f) else tokens.fieldFill)
            .border(
                width = 1.dp,
                color = if (selected) tokens.accent else tokens.glassBorder,
                shape = RoundedCornerShape(16.dp),
            )
            .clickable { onClick() }
            .padding(horizontal = 16.dp, vertical = 14.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            color = fg,
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
        )
        if (selected) {
            Icon(Icons.Rounded.Check, contentDescription = null, tint = tokens.accent)
        }
    }
}
