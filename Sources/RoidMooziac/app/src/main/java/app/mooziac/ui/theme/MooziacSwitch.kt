package app.mooziac.ui.theme

import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import app.mooziac.core.data.MooziacThemeMode

@Composable
fun mooziacSwitchColors(tokens: MooziacUiTokens): SwitchColors =
    if (tokens.themeMode == MooziacThemeMode.OLED_DARK) {
        // OLED accent is pure white: using it as the track gave a glaring white-on-white switch.
        SwitchDefaults.colors(
            checkedThumbColor = Color(0xFFE5E5EA),
            checkedTrackColor = Color(0xFF55555C),
            checkedBorderColor = Color.Transparent,
            uncheckedThumbColor = Color(0xFF77777E),
            uncheckedTrackColor = Color(0xFF161618),
            uncheckedBorderColor = Color(0xFF38383C),
        )
    } else {
        SwitchDefaults.colors(
            checkedThumbColor = Color.White,
            checkedTrackColor = tokens.accent,
            checkedBorderColor = Color.Transparent,
            uncheckedThumbColor = if (tokens.isLightSurface) Color.White else Color.White.copy(alpha = 0.88f),
            uncheckedTrackColor = tokens.glassStrongFill,
            uncheckedBorderColor = tokens.glassBorder,
        )
    }
