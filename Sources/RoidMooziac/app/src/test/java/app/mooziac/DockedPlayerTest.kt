package app.mooziac

import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import app.mooziac.core.lyrics.LyricWordSpan
import app.mooziac.core.lyrics.SyncedLyricLine
import app.mooziac.ui.screens.DockSwipe
import app.mooziac.ui.screens.dockSwipe
import app.mooziac.ui.screens.homeMusicSize
import app.mooziac.ui.screens.lyricUpdateDelay
import app.mooziac.ui.screens.lyricWordOffsets
import app.mooziac.ui.screens.sungFraction
import org.junit.Assert.*
import org.junit.Test

class DockedPlayerTest {
    @Test fun dockingResizesOnlyTheMusicCardAndLeavesSpaceForTheQueue() {
        val normal = homeMusicSize(368.dp, 540.dp, false, 0f)
        val halfway = homeMusicSize(368.dp, 540.dp, false, 0.5f)
        val docked = homeMusicSize(368.dp, 540.dp, false, 1f)
        assertEquals(DpSize(368.dp, 270.dp), normal)
        assertEquals(DpSize(368.dp, 207.dp), docked)
        assertEquals((normal.height + docked.height) / 2, halfway.height)
        assertEquals(DpSize(320.dp, 200.dp), homeMusicSize(640.dp, 200.dp, true, 0f))
    }

    @Test fun dockedPictureFitsCompactLandscapeAndTabletWindows() {
        for ((width, height, wide) in listOf(
            Triple(340, 310, false), Triple(312, 248, false), Triple(704, 740, false),
            Triple(700, 180, true), Triple(950, 560, true), Triple(420, 290, true),
        )) {
            val size = homeMusicSize(width.dp, height.dp, wide, 1f)
            assertEquals(16f / 9f, size.width / size.height, 0.001f)
            assertTrue(size.width <= width.dp && size.height <= height.dp)
            if (wide) assertTrue(size.width <= width.dp - minOf(224.dp, width.dp / 2))
            else assertTrue(size.height <= height.dp - minOf(136.dp, height.dp / 2))
        }
    }

    @Test fun shortAndDiagonalGesturesDoNotSkipOrUndock() {
        assertNull(dockSwipe(29f, 1f, 32f))
        assertNull(dockSwipe(-43f, 40f, 32f))
        assertNull(dockSwipe(45f, -48f, 32f))
        assertEquals(DockSwipe.Next, dockSwipe(-48f, 10f, 32f))
        assertEquals(DockSwipe.Previous, dockSwipe(48f, -10f, 32f))
        assertEquals(DockSwipe.Expand, dockSwipe(4f, -60f, 32f))
        assertEquals(DockSwipe.Restore, dockSwipe(-8f, 32f, 32f))
    }

    @Test fun timedWordsFollowRepeatedTextAndPreserveOriginalSpacing() {
        val words = listOf(LyricWordSpan("hey", 0, 200), LyricWordSpan(" hey ", 250, 450))
        val line = SyncedLyricLine(0, 500, "Hey,  hey!", words)
        assertEquals(listOf(0, 6), lyricWordOffsets(line))
        assertTrue(lyricWordOffsets(line.copy(text = "Only one hey")).isEmpty())
        assertTrue(lyricWordOffsets(line.copy(words = emptyList())).isEmpty())
        assertTrue(lyricWordOffsets(line.copy(words = listOf(words.first().copy(endMs = 0)))).isEmpty())
    }

    @Test fun lyricClockUsesFramesOnlyDuringWordsAndStopsAfterTheFinalCue() {
        val lines = listOf(
            SyncedLyricLine(1000, 2000, "One"),
            SyncedLyricLine(2000, 3000, "Two", listOf(LyricWordSpan("Two", 2100, 2500))),
        )
        assertEquals(300L, lyricUpdateDelay(lines, -1, 700, 1f, false))
        assertEquals(100L, lyricUpdateDelay(lines, 0, 1800, 2f, false))
        assertEquals(50L, lyricUpdateDelay(lines, 1, 2050, 1f, false))
        assertEquals(0L, lyricUpdateDelay(lines, 1, 2300, 1f, false))
        assertEquals(100L, lyricUpdateDelay(lines, 1, 2300, 1f, true))
        assertNull(lyricUpdateDelay(lines, 1, 2500, 1f, false))
    }

    @Test fun wordSweepTracksThePlayheadAcrossPauseAndBackwardSeek() {
        val word = LyricWordSpan("sing", 1100, 1500)
        assertEquals(0f, word.sungFraction(500))
        assertEquals(0.5f, word.sungFraction(1300))
        assertEquals(1f, word.sungFraction(5000))
        assertEquals(0.25f, word.sungFraction(1200))
    }
}
