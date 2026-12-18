package app.mooziac.core.sync

import app.mooziac.core.data.MooziacTrack
import org.junit.Assert.*
import org.junit.Test

class RatingTest {
    private val track = MooziacTrack("video", "Song", "Artist")
    private val sync = SyncState(true, false, false, setOf(SyncGroup.LIKES, SyncGroup.VIDEOS), 0L)

    @Test fun guestsAndLocalTracksNeverWriteToYouTube() {
        assertNull(ratingGroup(track, false, sync.copy(signedIn = false)))
        assertNull(ratingGroup(track.copy(isLocal = true), false, sync))
        assertNull(ratingGroup(track.copy(id = ""), true, sync))
    }

    @Test fun explicitRatingsRespectEachCategoryIndependentlyOfPeriodicImports() {
        assertEquals(SyncGroup.LIKES, ratingGroup(track, false, sync))
        assertEquals(SyncGroup.VIDEOS, ratingGroup(track, true, sync))
        assertNull(ratingGroup(track, false, sync.copy(groups = setOf(SyncGroup.VIDEOS))))
        assertNull(ratingGroup(track, true, sync.copy(groups = setOf(SyncGroup.LIKES))))
    }
}
