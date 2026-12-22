package app.mooziac.core.library

import app.mooziac.core.data.MooziacTrack
import java.nio.charset.Charset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CueSheetParserTest {
    @Test
    fun parsesUtf8CueWithExactFrameTiming() {
        val cue = """
            PERFORMER "Artist"
            TITLE "Album"
            FILE "album.flac" WAVE
              TRACK 01 AUDIO
                TITLE "First"
                INDEX 01 00:00:00
              TRACK 02 AUDIO
                TITLE "Second"
                INDEX 01 03:20:38
        """.trimIndent()
        val sheet = CueSheetParser.parse(cue, audioDurationMs = 300_000L)
        assertEquals("UTF-8", sheet.detectedEncoding)
        assertEquals("Album", sheet.albumTitle)
        assertEquals(2, sheet.tracks.size)
        assertEquals(0L, sheet.tracks[0].startMs)
        assertEquals(200_506L, sheet.tracks[0].endMs)
        assertEquals(200_506L, sheet.tracks[1].startMs)
        assertEquals(300_000L, sheet.tracks[1].endMs)
    }

    @Test
    fun decodesCp1251CyrillicCue() {
        val text = "PERFORMER \"Кино\"\nTITLE \"Группа крови\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"Группа крови\"\nINDEX 01 00:00:00\n"
        val bytes = text.toByteArray(Charset.forName("windows-1251"))
        val sheet = CueSheetParser.parseBytes(bytes)
        assertEquals("windows-1251", sheet.detectedEncoding)
        assertEquals("Кино", sheet.albumPerformer)
        assertEquals("Группа крови", sheet.tracks[0].title)
    }

    @Test
    fun decodesShiftJisJapaneseCue() {
        val text = "PERFORMER \"宇多田ヒカル\"\nTITLE \"First Love\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"ぼくはくま\"\nINDEX 01 00:00:00\n"
        val bytes = text.toByteArray(Charset.forName("Shift_JIS"))
        val sheet = CueSheetParser.parseBytes(bytes)
        assertEquals("Shift_JIS", sheet.detectedEncoding)
        assertEquals("宇多田ヒカル", sheet.albumPerformer)
        assertEquals("ぼくはくま", sheet.tracks[0].title)
    }

    @Test
    fun decodesGbkChineseCue() {
        val text = "PERFORMER \"周杰伦\"\nTITLE \"范特西\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"爱在西元前\"\nINDEX 01 00:00:00\n"
        val bytes = text.toByteArray(Charset.forName("GBK"))
        val sheet = CueSheetParser.parseBytes(bytes)
        assertEquals("GBK", sheet.detectedEncoding)
        assertEquals("周杰伦", sheet.albumPerformer)
        assertEquals("爱在西元前", sheet.tracks[0].title)
    }

    @Test
    fun buildsRecursiveFolderTree() {
        val tracks = listOf(
            MooziacTrack("1", "01 - Opening", "Band", folderPath = "Rock/Band/(2020) Debut"),
            MooziacTrack("2", "02 - Closing", "Band", folderPath = "Rock/Band/(2020) Debut"),
            MooziacTrack("3", "01 - Intro", "Other", folderPath = "Jazz/Other/(2019) Live"),
        )
        val root = CueSheetParser.buildFolderTree(tracks)
        assertEquals(2, root.subfolders.size)
        assertTrue(root.subfolders.any { it.name == "Rock" && it.totalTracks == 2 })
        val rock = root.subfolders.first { it.name == "Rock" }
        assertEquals("Band", rock.subfolders[0].name)
        assertEquals("(2020) Debut", rock.subfolders[0].subfolders[0].name)
        assertEquals(2, rock.subfolders[0].subfolders[0].tracks.size)
    }
}
