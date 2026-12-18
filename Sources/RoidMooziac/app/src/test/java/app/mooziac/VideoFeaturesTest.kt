package app.mooziac

import app.mooziac.core.youtube.*
import app.mooziac.innertube.YtVideoItem
import app.mooziac.ui.youtube.*
import org.junit.Assert.*
import org.junit.Test

class VideoFeaturesTest {
    private val v = YtVideoItem("abcdefghijk", "Song", "Artist", channelId = "channel")
    @Test fun saveAndLaterAreIndependent() {
        val lists = VideoLists().toggle(SAVED,v).toggle(LATER,v).toggle(SAVED,v)
        assertTrue(lists.lists.getValue(SAVED).isEmpty())
        assertEquals(v.id, lists.lists.getValue(LATER).single().id)
    }

    @Test fun linksRespectDomainAndTime() {
        assertEquals(VideoLink(v.id, 90), videoLink("youtu.be/abcdefghijk?t=1m30s"))
        assertNull(videoLink("https://fake.youtube.com/watch?v=abcdefghijk"))
        assertNull(videoLink("https://youtube.com/watch?v=invalid"))
    }

    @Test fun privacyAndFilters() {
        val p = VideoOptions(pauseSearch = true, hideShorts = true)
        assertTrue(p.searched("hello").searches.isEmpty())
        assertFalse("Shorts" in p.tabs())
        assertFalse(p.copy(channels = mapOf("channel" to "Artist")).allows(v))
        assertFalse(p.copy(hidden = mapOf(v.id to v.title)).allows(v))
        assertTrue(p.allows(v))
    }

    @Test fun timedTextAndStoryboards() {
        assertEquals(3723000L, chapterList("1:02:03 Last").single().ms)
        val text = transcriptCues("[00:01.100]First\n[00:04.000]Second")
        assertEquals("First", text.at(1100L))
        assertEquals("Second", text.at(4000L))
        assertEquals("", text.at(12000L))
        val board = boardFrom("https://i.ytimg.com/sb/x/\$L/\$N.jpg?x=1|80#45#50#5#5#1000#M\$M#sig")!!
        assertEquals(0, board.frame(25000).second)
        assertTrue(board.frame(25000).first.contains("M1.jpg"))
    }
}
