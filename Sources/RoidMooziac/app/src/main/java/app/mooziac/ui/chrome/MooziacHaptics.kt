package app.mooziac.ui.chrome

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalView

/**
 * Lightweight Android haptic feedback helper following platform guidance:
 * - [tab] for light tab / filter / chip switches
 * - [click] for standard buttons and list items
 * - [confirm] for completed actions (e.g., search submit, save)
 * - [longPress] for long-press / context-menu triggers
 */
class MooziacHaptics(private val view: View) {
    fun navigationTab(sliding: Boolean = false) {
        if (sliding && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            view.performHapticFeedback(HapticFeedbackConstants.SEGMENT_TICK)
        ) return
        view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
    }

    fun tab() {
        view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
    }

    fun click() {
        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
    }

    fun confirm() {
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            HapticFeedbackConstants.CONFIRM
        } else {
            HapticFeedbackConstants.CONTEXT_CLICK
        }
        view.performHapticFeedback(code)
    }

    fun longPress() {
        view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
    }

    fun toggle(checked: Boolean) {
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            if (checked) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.TOGGLE_OFF
        } else {
            HapticFeedbackConstants.CLOCK_TICK
        }
        view.performHapticFeedback(code)
    }
}

@Composable
fun rememberMooziacHaptics(): MooziacHaptics {
    val view = LocalView.current
    return remember(view) { MooziacHaptics(view) }
}
