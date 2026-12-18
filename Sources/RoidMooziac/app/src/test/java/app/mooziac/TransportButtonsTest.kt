package app.mooziac

import app.mooziac.core.data.ButtonAnimation
import app.mooziac.core.data.ThemeSettings
import app.mooziac.ui.player.ButtonMotion
import app.mooziac.ui.player.buttonMotion
import app.mooziac.ui.player.chevronOffset
import app.mooziac.ui.player.chevronWeight
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class TransportButtonsTest {
    @Test fun buttonStylesRestoreByIdAndKeepTheExistingDefault() {
        assertEquals(5, ButtonAnimation.entries.size)
        assertEquals(ButtonAnimation.MORPH, ThemeSettings().buttonAnimation)
        assertEquals(ButtonAnimation.MORPH, ButtonAnimation.fromId(null))
        assertEquals(ButtonAnimation.MORPH, ButtonAnimation.fromId("unknown"))
        for (style in ButtonAnimation.entries) assertEquals(style, ButtonAnimation.fromId(style.id))
    }

    @Test fun everyStyleHasDistinctMotionAndReturnsToRestInBothDirections() {
        assertEquals(5, ButtonAnimation.entries.map { buttonMotion(it, 0.3f, true) }.distinct().size)
        for (style in ButtonAnimation.entries) {
            for (forward in listOf(false, true)) {
                assertEquals(ButtonMotion(), buttonMotion(style, 0f, forward))
                assertEquals(ButtonMotion(), buttonMotion(style, 1f, forward))
            }
            for (frame in 1..99) {
                val next = buttonMotion(style, frame / 100f, true)
                val prev = buttonMotion(style, frame / 100f, false)
                assertEquals(-next.offset, prev.offset, 0f)
                assertEquals(-next.flip, prev.flip, 0f)
                assertEquals(-next.spin, prev.spin, 0f)
                assertTrue(next.opacity in 0f..1f)
                assertTrue(next.scale in 0.75f..1.17f)
            }
        }
        assertEquals(0f, buttonMotion(ButtonAnimation.SLIDE, 0.5f, true).opacity, 0f)
        assertEquals(90f, abs(buttonMotion(ButtonAnimation.FLIP, 0.5f, true).flip), 0f)
    }

    @Test fun nextAndPreviousMoveInOppositeDirectionsWithoutClipping() {
        for (frame in 0..100) {
            val phase = frame / 100f
            var totalWeight = 0f
            for (slot in -1..1) {
                val x = chevronOffset(slot, phase, forward = true)
                val weight = chevronWeight(x)
                assertEquals(-x, chevronOffset(slot, phase, forward = false), 0.0001f)
                assertTrue(x >= chevronOffset(slot, 0f, forward = true))
                // Tip plus the rounded stroke must stay inside the 24-unit icon.
                assertTrue(abs(x) + 4.15f * weight <= 12.001f)
                totalWeight += weight
            }
            assertEquals(2f, totalWeight, 0.0001f)
        }
    }

    @Test fun consecutiveSkipsMeetAtTheSameRestingPair() {
        for (forward in listOf(true, false)) {
            fun visible(phase: Float) = (-1..1).map { chevronOffset(it, phase, forward) }
                .filter { chevronWeight(it) > 0f }
            assertEquals(2, visible(0f).size)
            assertEquals(visible(0f), visible(1f))
            assertEquals(3, visible(0.5f).size)
        }
    }
}
