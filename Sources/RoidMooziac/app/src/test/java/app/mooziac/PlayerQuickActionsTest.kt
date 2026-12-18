package app.mooziac

import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.download.DownloadState
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.playback.canSkipNext
import app.mooziac.core.playback.loadingTrack
import app.mooziac.core.playback.moved
import app.mooziac.core.playback.movingQueueItem
import app.mooziac.ui.player.DownloadAction
import app.mooziac.ui.player.downloadAction
import org.junit.Assert.*
import org.junit.Test

class PlayerQuickActionsTest {
    private val first = MooziacTrack("a", "First", "Artist")
    private val last = MooziacTrack("b", "Last", "Artist")
    private val queue = PlayerUiState(currentTrack = first, queue = listOf(first, last), queueIndex = 0)

    @Test fun nextDoesNotCarryOverPlaybackWhileWaitingForTheNewStream() {
        val playing = queue.copy(isPlaying = true, positionMs = 52_000, durationMs = 80_000)
        for (previous in listOf(playing, playing.copy(isPlaying = false, isBuffering = true))) {
            val pending = previous.loadingTrack(
                queue.queue, 1, startMs = 0L, playWhenReady = true, videoMode = false,
                isYouTubePlayback = false, miniPlayerDocked = true, videoQualityHeight = 1080,
            )
            assertEquals(last, pending.currentTrack)
            assertEquals(1, pending.queueIndex)
            assertEquals(0L, pending.positionMs)
            assertFalse(pending.isPlaying)
            assertFalse(pending.isBuffering)
            assertTrue(pending.isMiniPlayerDocked)
            assertTrue(pending.isLoading)
            assertTrue(pending.showsPause)
            assertTrue(pending.showsLoadingRing)
            assertFalse(pending.copy(isLoading = false, error = "Stream unavailable").showsPause)
        }
    }

    @Test fun loadingRingFollowsTheStreamAndLeavesThePlayPauseIconIndependent() {
        val loading = queue.copy(isLoading = true, playWhenReady = true)
        val buffering = loading.copy(isLoading = false, isBuffering = true)
        assertTrue(buffering.showsPause)
        assertTrue(buffering.showsLoadingRing)
        assertTrue(loading.copy(playWhenReady = false).showsLoadingRing)
        assertFalse(queue.showsLoadingRing)
        assertFalse(buffering.copy(isPlaying = true).showsLoadingRing)
        assertFalse(buffering.copy(error = "Network error").showsLoadingRing)
        assertFalse(loading.copy(currentTrack = null).showsLoadingRing)
    }

    @Test fun nextFollowsTheQueueAndRepeatMode() {
        assertFalse(PlayerUiState().canSkipNext)
        assertTrue(queue.copy(autoplayEnabled = false).canSkipNext)
        val end = queue.copy(currentTrack = last, queueIndex = 1, autoplayEnabled = false)
        assertFalse(end.canSkipNext)
        assertFalse(end.copy(repeatMode = MooziacRepeatMode.ONE).canSkipNext)
        assertTrue(end.copy(repeatMode = MooziacRepeatMode.ALL).canSkipNext)
    }

    @Test fun draggingAcrossThePlayingSongPreservesPlaybackAndDuplicatePositions() {
        val songs = listOf(first, last, first, MooziacTrack("c", "Third", "Artist"))
        for (active in songs.indices) {
            val playing = PlayerUiState(currentTrack = songs[active], queue = songs, queueIndex = active,
                isPlaying = true, positionMs = 15_000)
            for (from in songs.indices) for (to in songs.indices) {
                val keys = songs.indices.toList().moved(from, to)
                val changed = playing.movingQueueItem(from, to)
                assertEquals(from, keys[to])
                assertEquals(keys.map(songs::get), changed.queue)
                assertEquals(active, keys[changed.queueIndex])
                assertEquals(playing.currentTrack, changed.currentTrack)
                assertTrue(changed.isPlaying)
                assertEquals(15_000L, changed.positionMs)
            }
        }
    }

    @Test fun staleQueuePositionsAreIgnored() {
        assertSame(queue, queue.movingQueueItem(-1, 0))
        assertSame(queue, queue.movingQueueItem(0, 2))
        assertSame(queue, queue.movingQueueItem(1, 1))
    }

    @Test fun nextAllowsRadioAndOnlineAutoplay() {
        val end = queue.copy(currentTrack = last, queueIndex = 1)
        assertTrue(end.canSkipNext)
        assertTrue(end.copy(autoplayEnabled = false, isRadioActive = true).canSkipNext)
        val local = last.copy(isLocal = true)
        assertFalse(end.copy(currentTrack = local, queue = listOf(first, local)).canSkipNext)
    }

    @Test fun localAndActiveDownloadsCannotBeQueuedAgain() {
        assertEquals(DownloadAction.LOCAL, downloadAction(true, null))
        assertFalse(downloadAction(true, null).enabled)
        assertEquals(DownloadAction.QUEUED, downloadAction(false, DownloadState.QUEUED))
        assertEquals(DownloadAction.RUNNING, downloadAction(false, DownloadState.RUNNING))
        assertEquals(DownloadAction.SAVED, downloadAction(false, DownloadState.DONE))
        for (state in listOf(DownloadState.QUEUED, DownloadState.RUNNING, DownloadState.DONE)) {
            assertFalse(downloadAction(false, state).enabled)
        }
    }

    @Test fun failedAndCancelledJobsCanBeStartedAgain() {
        assertEquals(DownloadAction.RETRY, downloadAction(false, DownloadState.FAILED))
        for (state in listOf(null, DownloadState.FAILED, DownloadState.CANCELLED)) {
            assertTrue(downloadAction(false, state).enabled)
        }
    }
}
