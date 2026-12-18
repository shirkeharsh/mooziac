package app.mooziac

import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.data.ThemeSettings
import app.mooziac.core.youtube.HomeVideo
import app.mooziac.core.youtube.PreviewHistory
import app.mooziac.core.youtube.YouTubeTasteStore
import app.mooziac.core.youtube.freshFirst
import app.mooziac.core.youtube.freshMusicVideos
import app.mooziac.core.youtube.nextUnseenVideo
import app.mooziac.core.youtube.rotatingPick
import app.mooziac.core.youtube.selectHomeVideos
import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.pages.HomePage
import app.mooziac.ui.screens.EqPlot
import app.mooziac.ui.screens.ExploreCollection
import app.mooziac.ui.screens.SearchCategory
import app.mooziac.ui.screens.SearchSection
import app.mooziac.ui.screens.SettingsPage
import app.mooziac.ui.screens.addVideoShelf
import app.mooziac.ui.screens.chooseCollection
import app.mooziac.ui.screens.exploreRows
import app.mooziac.ui.screens.matchingPages
import org.junit.Assert.*
import org.junit.Test

class HomeAndPlayerTest {
    private fun video(id: String) = YtVideoItem(id, "Video $id", "Channel")
    private fun song(id: String) = SongItem(id, "Song $id", emptyList(), thumbnail = "")
    private fun musicVideo(id: String) = song(id).copy(musicVideoType = "MUSIC_VIDEO_TYPE_OMV")

    @Test fun historyPersistsAndBoundsSeenIdsWithoutChangingTheOpenBatch() {
        var disk = ""
        val history = PreviewHistory { disk = it }
        repeat(PreviewHistory.LIMIT) { history.record("v$it") }
        val visit = history.snapshot()
        history.record("v0")
        history.record("new")
        assertTrue("v1" in visit)
        assertFalse("new" in visit)
        val restored = PreviewHistory(disk)
        assertEquals(PreviewHistory.LIMIT, restored.snapshot().size)
        assertTrue("v0" in restored)
        assertFalse("v1" in restored)
        assertTrue("new" in restored)
        history.clear()
        assertTrue(PreviewHistory(disk).snapshot().isEmpty())
    }

    @Test fun refreshSuppressesPreviewsAcrossAllSourcesAndNeverReplaysWatchedAsFallback() {
        val watched = setOf("watched", "partial")
        val partial = YouTubeTasteStore.Watch("partial", "Video", "Channel", 120, 0, positionMs = 9000L)
        val seen = setOf("partial", "seen", "sub")
        val results = selectHomeVideos(listOf(video("sub")), listOf(video("seen"), video("watched")),
            watched, listOf(partial), seen)
        assertTrue(results.isEmpty())
        val newPage = selectHomeVideos(listOf(video("seen"), video("a")),
            listOf(video("a"), video("b"), video("sub")), watched, listOf(partial), seen)
        assertEquals(listOf("a", "b"), newPage.map { it.video.id })
    }

    @Test fun automaticAdvanceSkipsRevisitedCardsWithoutWrapping() {
        val cards = listOf("a", "b", "c").map { HomeVideo(video(it)) }
        val history = PreviewHistory()
        history.record("a")
        history.record("b")
        assertEquals(2, nextUnseenVideo(cards, 0, history))
        assertNull(nextUnseenVideo(cards, 2, history))
        history.record("c")
        assertNull(nextUnseenVideo(cards, 0, history))
        assertEquals("b", cards[1].video.id)
    }

    @Test fun repeatedServerOrderPutsUnseenFirstThenLeastRecent() {
        val ids = listOf("a", "b", "c", "d")
        assertEquals(listOf("b", "d", "c", "a"), freshFirst(ids, linkedSetOf("c", "a")) { it })
        assertEquals(listOf("c", "d", "a", "b"), (2L..5L).map { rotatingPick(ids, it) })
        assertNull(rotatingPick(emptyList<String>(), 0L))
    }

    @Test fun extraExploreVideosDeduplicateAgainstAudioAndOtherVideos() {
        val section = HomePage.Section("Suggestions", null, null, null, listOf(song("a"), musicVideo("b")))
        val rows = exploreRows(listOf(section), null, listOf(musicVideo("a"), musicVideo("b"), musicVideo("c")))
        assertEquals(listOf("b", "a", "c"), rows.videos.map { it.id })
        assertTrue(rows.shelves.isEmpty())
    }

    @Test fun playedMusicVideosGiveWayToUnplayedCardsEvenWhenTheFeedHasNotRefreshed() {
        val page = (1..12).map { musicVideo(it.toString()) }
        val seen = linkedSetOf("1", "2")
        val before = freshMusicVideos(page, seen, emptyList()).take(10)
        val after = freshMusicVideos(page, seen, listOf("3")).take(10)
        assertEquals("3", before.first().id)
        assertEquals("4", after.first().id)
        assertFalse(after.any { it.id == "3" })
        assertEquals("1", after.last().id)
        assertEquals(12, page.size)
    }

    @Test fun exhaustedMusicVideoShelfReusesLeastRecentPlayFirst() {
        val page = listOf(musicVideo("a"), musicVideo("b"), musicVideo("c"))
        val picks = freshMusicVideos(page, emptySet(), listOf("a", "c", "b"))
        assertEquals(listOf("b", "c", "a"), picks.map { it.id })
        assertTrue(freshMusicVideos(emptyList(), emptySet(), listOf("a")).isEmpty())
    }

    @Test fun missingSearchShelfKeepsExistingRowsAndDoesNotDuplicateVideos() {
        val songs = SearchSection(SearchCategory.SONGS, listOf(song("a")), "more")
        val artists = SearchSection(SearchCategory.ARTISTS, emptyList())
        val summary = listOf(artists, songs)
        assertEquals(summary, addVideoShelf(summary, emptyList()))
        val videos = (1..8).map { musicVideo(it.toString()) }
        val filled = addVideoShelf(summary, listOf(videos.first()) + videos)
        assertEquals(summary, filled.take(2))
        assertEquals(SearchCategory.VIDEOS, filled.last().category)
        assertEquals(videos.take(4), filled.last().rows)
        assertTrue(filled.last().canExpand)
        assertEquals(filled, addVideoShelf(filled, videos))
    }

    @Test fun shortcutFollowsPlaybackAndDisappearsWithAnEmptyLibrary() {
        val list = ExploreCollection("local/1", "Mix", "My playlist", emptyList())
        val likes = ExploreCollection("local/0", "Liked Songs", "Your library", emptyList(), true)
        val remote = list.copy(key = "yt/1")
        val available = listOf(list, likes, remote)
        assertEquals(list, chooseCollection(null, available))
        assertEquals(likes, chooseCollection(likes.key, available))
        assertEquals(remote, chooseCollection(remote.key, available))
        assertEquals(likes, chooseCollection(list.key, listOf(likes)))
        assertNull(chooseCollection(likes.key, emptyList()))
    }

    @Test fun lyricsChoicesRoundTripAndCanBeFoundInSettings() {
        assertEquals(LyricsStyle.KARAOKE, ThemeSettings().lyricsStyle)
        assertEquals(LyricsStyle.KARAOKE, LyricsStyle.fromId("unknown"))
        assertEquals(5, LyricsStyle.entries.size)
        assertEquals(SettingsPage.APPEARANCE, matchingPages("lyrics style").single().first)
        for (style in LyricsStyle.entries) {
            assertEquals(style, LyricsStyle.fromId(style.id))
            assertTrue(matchingPages(style.title).any { it.first == SettingsPage.APPEARANCE })
        }
    }

    @Test fun eqTouchAndDrawCoordinatesMatchIncludingPaddedEdges() {
        val plot = EqPlot(320f, 276f, 30f)
        for (tick in -24..24) {
            val gain = tick * 0.5f
            assertEquals(gain, plot.db(plot.y(gain)), 0.0001f)
        }
        assertEquals(12f, plot.db(-50f), 0f)
        assertEquals(-12f, plot.db(300f), 0f)
        assertEquals(0, plot.band(-1f))
        assertEquals(9, plot.band(320f))
    }

    @Test fun fastEqStrokesInterpolateSkippedBandsBothWaysAndMatchCurve() {
        val plot = EqPlot(300f, 276f, 30f)
        val gains = MutableList(10) { 0f }
        plot.stroke(gains, -1, 1, -4f)
        plot.stroke(gains, 1, 5, 4f)
        assertEquals(listOf(-4f, -2f, 0f, 2f, 4f), gains.subList(1, 6))
        plot.stroke(gains, 5, 2, 10f)
        assertEquals(listOf(10f, 8f, 6f, 4f), gains.subList(2, 6))
        for (i in gains.indices) {
            assertEquals(plot.y(gains[i]), plot.curveY((i + 0.5f) * plot.step, gains), 0.0001f)
        }
        assertEquals(plot.y(9f), plot.curveY(3 * plot.step, gains), 0.0001f)
    }
}
