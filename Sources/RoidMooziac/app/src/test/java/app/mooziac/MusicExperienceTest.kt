package app.mooziac

import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.ThemeSettings
import app.mooziac.core.lyrics.SyncedLyricLine
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.core.jam.reactionFrom
import app.mooziac.ui.screens.listenerPoint
import app.mooziac.ui.screens.reactionSymbol
import app.mooziac.ui.screens.runLoungeClock
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.youtube.matchingVideo
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.youtube.inlineVideoId
import app.mooziac.ui.screens.pictureSpeed
import app.mooziac.ui.screens.pictureSeekPosition
import kotlinx.coroutines.runBlocking
import app.mooziac.ui.screens.homePlayerDocked
import app.mooziac.ui.screens.showLounge
import app.mooziac.ui.screens.shouldSyncVideo
import app.mooziac.ui.screens.upcomingIndices
import app.mooziac.core.playback.withoutRadio
import app.mooziac.core.youtube.YouTubeTasteStore
import app.mooziac.core.youtube.resumePoint
import app.mooziac.core.youtube.selectHomeVideos
import app.mooziac.core.youtube.uniqueMusicRows
import app.mooziac.innertube.YtVideoItem
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.pages.HomePage
import app.mooziac.ui.chrome.TabDrag
import app.mooziac.ui.chrome.visualIndex
import app.mooziac.ui.player.PlayerDismissal
import app.mooziac.ui.player.dismissPlayer
import app.mooziac.ui.player.playerDismissal
import app.mooziac.ui.screens.CoverOrigin
import app.mooziac.ui.screens.SearchCategory
import app.mooziac.ui.screens.SettingsPage
import app.mooziac.ui.screens.coverItemIndex
import app.mooziac.ui.screens.coverOffset
import app.mooziac.ui.screens.coverScale
import app.mooziac.ui.screens.coverTilt
import app.mooziac.ui.screens.exploreSections
import app.mooziac.ui.screens.exploreRows
import app.mooziac.ui.screens.freshPickIndex
import app.mooziac.ui.screens.groupSearchResults
import app.mooziac.ui.screens.homeHeading
import app.mooziac.ui.screens.lyricIndex
import app.mooziac.ui.screens.matchingPages
import app.mooziac.ui.screens.musicPicks
import app.mooziac.ui.screens.recenteredSlot
import java.time.LocalDateTime
import org.junit.Assert.*
import org.junit.Test

class MusicExperienceTest {
    @Test fun appThemeDefaultsAndStoredChoices() {
        assertEquals(setOf("OLED", "Adaptive", "Crystal Glass"), MooziacThemeMode.entries.map { it.title }.toSet())
        assertEquals(MooziacThemeMode.ADAPTIVE, ThemeSettings().themeMode)
        assertEquals(MooziacThemeMode.ADAPTIVE, MooziacThemeMode.fromId(null))
        assertEquals(MooziacThemeMode.ADAPTIVE, MooziacThemeMode.fromId("liquid_fluid"))
        assertEquals(MooziacThemeMode.OLED_DARK, MooziacThemeMode.fromId("oled"))
        assertEquals(MooziacThemeMode.CRYSTAL_GLASS, MooziacThemeMode.fromId("glass"))
        assertEquals(SettingsPage.APPEARANCE, matchingPages("app theme").single().first)
        assertEquals(SettingsPage.APPEARANCE, matchingPages("button animation").single().first)
        assertEquals(SettingsPage.APPEARANCE, matchingPages("bounce").single().first)
        assertTrue(matchingPages("ambient player").isEmpty())
        assertEquals(SettingsPage.SOCIAL, matchingPages("Lounge").single().first)
    }

    @Test fun headingRotationUsesLocalTimeAndOnlyLinksTheTwoActions() {
        for ((hour, greeting) in listOf(5 to "Good morning", 12 to "Good afternoon", 17 to "Good evening",
            22 to "Good night", 0 to "Good night")) {
            val start = LocalDateTime.of(2026, 12, 16, hour, 0)
            val headings = (0L..9L).map { homeHeading(start.plusSeconds(it * 30)) }
            assertEquals(setOf("For You", "Mooziac", greeting), headings.filter { it.link == null }.map { it.title }.toSet())
            assertEquals(mapOf("Buy me a coffee" to "https://buymeacoffee.com/shirkeharsh",
                "Star on GitHub" to "https://github.com/shirkeharsh/mooziac"),
                headings.filter { it.link != null }.associate { it.title to it.link })
        }
    }

    @Test fun stoppingRadioPreservesPlaybackAndManualQueueEdits() {
        fun track(id: String) = MooziacTrack(id, id, "Artist")
        val now = track("now")
        val state = PlayerUiState(
            currentTrack = now, queue = listOf(track("seed"), now, track("suggested"), track("manual")),
            queueIndex = 1, isPlaying = true, positionMs = 5600, isRadioActive = true, radioTitle = "Station",
            autoplayEnabled = false,
        )
        val stopped = state.withoutRadio(setOf("now", "suggested"), listOf(track("original")))
        assertEquals(state.copy(queue = listOf(track("seed"), now, track("manual"), track("original")),
            isRadioActive = false, radioTitle = null), stopped)
    }

    @Test fun mixedSearchKeepsRelevanceAndDeduplicatesWithinSections() {
        val song = SongItem("id", "Title", emptyList(), thumbnail = "")
        val rows = listOf(
            ArtistItem("artist", "Artist", null, shuffleEndpoint = null, radioEndpoint = null),
            song, song.copy(musicVideoType = "MUSIC_VIDEO_TYPE_OMV"), song,
            AlbumItem("album", "playlist", title = "Album", artists = null, thumbnail = ""),
            PlaylistItem("playlist", "Playlist", null, null, null, null, null, null),
        )
        val sections = groupSearchResults(rows)
        assertEquals(listOf(SearchCategory.ARTISTS, SearchCategory.SONGS, SearchCategory.VIDEOS,
            SearchCategory.ALBUMS, SearchCategory.PLAYLISTS), sections.map { it.category })
        assertTrue(sections.all { it.rows.size == 1 })
    }

    private fun video(id: String) = YtVideoItem(id, "Video $id", "Channel")

    @Test fun subscriptionsResumeAndRecommendationsInterleaveWithoutDuplicates() {
        val watch = YouTubeTasteStore.Watch("half", "Partial", "Channel", 100, 0, positionMs = 42000L)
        val result = selectHomeVideos(
            listOf(video("seen"), video("a"), video("a"), video("b")),
            listOf(video("recommended"), video("half"), video("b")),
            setOf("seen", "half"), listOf(watch),
        )
        assertEquals(listOf("a", "half", "recommended", "b"), result.map { it.video.id })
        assertTrue(result.first().subscription)
        assertEquals(42000L, result[1].resumeMs)
        assertFalse(result[2].subscription)
    }

    @Test fun homeUsesAllRecommendationsForGuestsAndCaughtUpSubscribers() {
        for (subscriptions in listOf(emptyList(), listOf(video("seen")))) {
            val result = selectHomeVideos(subscriptions,
                listOf(video("seen")) + (1..120).map { video(it.toString()) }, setOf("seen"))
            assertEquals((1..120).map { it.toString() }, result.map { it.video.id })
        }
    }

    @Test fun slidingOverTabsTicksOncePerChangeIncludingReversals() {
        var ticks = 0
        val drag = TabDrag(0f, 5, isRtl = false) { ticks++ }
        assertEquals(0, drag.moveTo(-0.15f))
        assertEquals(0, drag.moveTo(0.49f))
        assertEquals(0, ticks)
        assertEquals(1, drag.moveTo(0.5f))
        assertEquals(1, drag.moveTo(1.3f))
        assertEquals(1, ticks)
        assertEquals(2, drag.moveTo(1.6f))
        assertEquals(1, drag.moveTo(1.2f))
        assertEquals(1, drag.moveTo(1.2f)) // Release at the same position.
        assertEquals(3, ticks)
    }

    @Test fun slidingInRtlTicksForTheSameTabThatWillBeSelected() {
        var ticks = 0
        val drag = TabDrag(3f, 5, isRtl = true) { ticks++ }
        assertEquals(1, drag.moveTo(3.4f))
        assertEquals(0, ticks)
        assertEquals(0, drag.moveTo(3.6f))
        assertEquals(0, drag.moveTo(4.15f))
        assertEquals(1, ticks)
    }

    @Test fun bottomBarIndicatorMatchesTheSelectedTabInBothDirections() {
        for (index in 0..4) {
            assertEquals(index.toFloat(), visualIndex(index, 5, false), 0f)
            assertEquals(4f - index, visualIndex(index, 5, true), 0f)
        }
        assertEquals(0f, visualIndex(-1, 5, false), 0f)
        assertEquals(4f, visualIndex(5, 5, false), 0f)
    }

    @Test fun sheetDismissalUsesDensityDistanceAndReleaseDirection() {
        for (density in listOf(1f, 2f, 3.5f)) {
            fun dismiss(dp: Float, speed: Float) = dismissPlayer(dp * density, 800 * density, speed * density, density)
            assertFalse(dismiss(60f, 75f))
            assertTrue(dismiss(180f, 0f))
            assertTrue(dismiss(28f, 1000f))
            assertFalse(dismiss(180f, -1000f))
        }
    }

    @Test fun lyricsDismissBeforeThePlayerForBothLongDragsAndFlicks() {
        for ((distance, speed) in listOf(180f to 0f, 28f to 1000f)) {
            val dismiss = dismissPlayer(distance, 800f, speed, 1f)
            assertEquals(PlayerDismissal.CLOSE_LYRICS, playerDismissal(dismiss, showingLyrics = true))
            assertEquals(PlayerDismissal.COLLAPSE, playerDismissal(dismiss, showingLyrics = false))
        }
        assertEquals(PlayerDismissal.RESTORE, playerDismissal(false, showingLyrics = true))
        assertEquals(PlayerDismissal.RESTORE, playerDismissal(false, showingLyrics = false))
    }

    @Test fun completedOrBarelyStartedVideosDoNotResume() {
        assertEquals(0L, resumePoint(0, 120000))
        assertEquals(0L, resumePoint(4500, 120000))
        assertEquals(60000L, resumePoint(60000, 120000))
        assertEquals(0L, resumePoint(119000, 120000))
        assertEquals(0L, resumePoint(60000, 0))
    }

    @Test fun lyricClockHandlesIntroSeekingAndTrackEnd() {
        val lines = listOf(SyncedLyricLine(1000, 2000, "A"), SyncedLyricLine(2000, 5000, "B"))
        assertEquals(-1, lyricIndex(emptyList(), 0))
        assertEquals(-1, lyricIndex(lines, 999))
        assertEquals(1, lyricIndex(lines, 2000))
        assertEquals(0, lyricIndex(lines, 1100))
        assertEquals(1, lyricIndex(lines, 6000))
    }

    @Test fun musicWidgetsSkipHistoryAndDeduplicateAcrossShelvesWithoutTruncation() {
        fun shelf(title: String, ids: IntRange) = HomePage.Section(title, null, null, null,
            ids.map { SongItem(it.toString(), "Track $it", emptyList(), thumbnail = "") })
        val picks = musicPicks(listOf(shelf("Recently played", 1..5), shelf("New music", 6..20),
            shelf("History", 30..50), shelf("For you", 14..70)))
        assertEquals((6..70).map { it.toString() }, picks.map { it.item.id })
    }

    private fun song(id: String, title: String, artist: String = "Ada") =
        SongItem(id, title, listOf(Artist(artist, null)), thumbnail = "")

    private fun shelf(title: String, vararg songs: SongItem) =
        HomePage.Section(title, null, null, null, songs.toList())

    @Test fun onlyMusicDockedOnHomeReplacesTheTwoFeeds() {
        val state = PlayerUiState(currentTrack = MooziacTrack("1", "Title", "Artist"), isMiniPlayerDocked = true)
        assertTrue(homePlayerDocked(state, false))
        assertFalse(homePlayerDocked(state, true))
        assertFalse(homePlayerDocked(state.copy(isMiniPlayerDocked = false), false))
        assertFalse(homePlayerDocked(state.copy(isYouTubePlayback = true), false))
        assertFalse(homePlayerDocked(state.copy(currentTrack = null), false))
    }

    @Test fun desktopReactionsKeepTheirSenderAndUseTheCorrectAnimation() {
        val reaction = reactionFrom(buildJsonObject {
            put("emoji", "👋")
            put("kind", "nudge")
            put("fromName", "Ada")
            put("fromClientId", "a")
        })
        assertEquals("Ada", reaction.fromName)
        assertEquals("a", reaction.fromClientId)
        assertEquals("👋", reactionSymbol(reaction, 0))
        assertEquals("✨", reactionSymbol(reaction, 1))
        assertEquals("❤️", reactionSymbol(reaction.copy(kind = "like"), 0))
        assertEquals("✨", reactionSymbol(reaction.copy(kind = "like"), 1))
    }

    @Test fun olderReactionMessagesAndMissingNamesAreSupported() {
        val reaction = reactionFrom(buildJsonObject { put("emoji", "🎧") })
        assertEquals("emoji", reaction.kind)
        assertEquals("Listener", reaction.fromName)
        assertEquals("🎧", reactionSymbol(reaction, 1))
        assertEquals("❤️", reactionFrom(buildJsonObject { put("emoji", " ") }).emoji)
    }

    @Test fun loungeAnimationClockSleepsWhenHiddenOrPausedInARoom() {
        for (playing in listOf(false, true)) for (connected in listOf(false, true)) {
            assertFalse(runLoungeClock(false, playing, connected, false))
            assertFalse(runLoungeClock(false, playing, connected, true))
        }
        assertFalse(runLoungeClock(true, false, true, false))
        assertFalse(runLoungeClock(true, false, false, true))
        assertTrue(runLoungeClock(true, false, false, false))
        assertTrue(runLoungeClock(true, true, true, false))
    }

    @Test fun listenerOriginsStayInsideTheStageAndDistinct() {
        for (count in 1..8) {
            val points = (0 until count).map { listenerPoint(it, count) }
            assertEquals(count, points.distinct().size)
            assertTrue(points.all { it.x in 0.1f..0.9f && it.y in 0.1f..0.9f })
        }
        assertEquals(0.5f, listenerPoint(-1, 0).x, 0.001f)
    }

    @Test fun activeLoungeTakesPriorityOnlyAfterApproval() {
        val room = JamRoomSnapshot(code = "ABC123", isConnected = true)
        assertTrue(showLounge(room))
        assertFalse(showLounge(room.copy(isPendingApproval = true)))
        assertFalse(showLounge(room.copy(isConnected = false)))
        assertFalse(showLounge(room.copy(code = "")))
    }

    @Test fun upcomingTracksKeepRealIndicesForRepeatAndDuplicateSongs() {
        val queue = listOf("A", "B", "A", "C").map { MooziacTrack(it, it, "Ada") }
        val state = PlayerUiState(queue = queue, queueIndex = 1, currentTrack = queue[1])
        assertEquals(listOf(2, 3), upcomingIndices(state))
        assertEquals(listOf(2, 3, 0), upcomingIndices(state.copy(repeatMode = MooziacRepeatMode.ALL)))
        assertTrue(upcomingIndices(state.copy(queueIndex = 3)).isEmpty())
        assertTrue(upcomingIndices(PlayerUiState()).isEmpty())
    }

    @Test fun matchingMusicVideoPrefersTheSameIdThenOfficialRecordings() {
        val audio = MooziacTrack("id", "Sunrise", "Ada", durationSec = 200)
        val official = song("official", "Ada - Sunrise (Official Music Video)")
            .copy(duration = 201, musicVideoType = "MUSIC_VIDEO_TYPE_OMV")
        val other = song("other", "Sunrise").copy(duration = 200, musicVideoType = "MUSIC_VIDEO_TYPE_UGC")
        assertEquals(official, matchingVideo(audio, listOf(other, official)))
        val same = other.copy(id = "id")
        assertEquals(same, matchingVideo(audio, listOf(official, same)))
        assertNull(matchingVideo(audio.copy(isLocal = true), listOf(same)))
    }

    @Test fun mismatchedEditsAndAudioOnlyResultsFallBackToLyrics() {
        val audio = MooziacTrack("id", "Sunrise", "Ada", durationSec = 200)
        val song = song("video", "Sunrise").copy(duration = 200)
        assertNull(matchingVideo(audio, listOf(song.copy(duration = 225), song.copy(title = "Sunrise (Live)"),
            song.copy(id = "id", musicVideoType = "MUSIC_VIDEO_TYPE_ATV"), song.copy(artists = listOf(Artist("Other", null))))))
    }

    @Test fun silentVideoCorrectsSeeksWithoutChasingSmallClockDifferences() {
        assertFalse(shouldSyncVideo(12000, 11800, true))
        assertTrue(shouldSyncVideo(12000, 11800, false))
        assertTrue(shouldSyncVideo(80000, 12000, true))
        assertTrue(shouldSyncVideo(3000, 80000, true))
    }

    @Test fun musicVideoKeepsItsOwnPictureWithoutSearchOrSwitchingModes() = runBlocking {
        for (type in listOf("MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_UGC")) {
            val track = song("original", "Song").copy(musicVideoType = type).toMooziacTrack()
            assertEquals("original", inlineVideoId(track) { error("An identified video should skip search") })
            assertTrue(homePlayerDocked(PlayerUiState(currentTrack = track, isMiniPlayerDocked = true), false))
            assertNull(inlineVideoId(track.copy(isLocal = true)) { error("Local files should skip search") })
        }
    }

    @Test fun audioOnlyTracksSkipStaticArtworkAndUseMatchingPicture() = runBlocking {
        val audio = song("art", "Sunrise").copy(duration = 200, musicVideoType = "MUSIC_VIDEO_TYPE_ATV")
        val ambiguous = audio.copy(musicVideoType = null)
        val official = audio.copy(id = "video", musicVideoType = "MUSIC_VIDEO_TYPE_OMV")
        val track = audio.toMooziacTrack()
        assertEquals("video", inlineVideoId(track) { listOf(ambiguous, official) })
        assertNull(inlineVideoId(track) { listOf(ambiguous) })
        assertNull(inlineVideoId(track) { emptyList() })
    }

    @Test fun videoSeeksAccountForAudioProgressOnlyDuringPlayback() {
        assertEquals(10_000L, pictureSeekPosition(10_000L, false, 1.5f, 400L))
        assertEquals(10_600L, pictureSeekPosition(10_000L, true, 1.5f, 400L))
        assertEquals(11_500L, pictureSeekPosition(10_000L, true, 1f, 9000L))
    }

    @Test fun smallVideoDriftAdjustsPictureSpeedRelativeToMusic() {
        assertEquals(1.5f, pictureSpeed(1.5f, 20), 0.001f)
        assertEquals(1.56f, pictureSpeed(1.5f, 120), 0.001f)
        assertEquals(1.44f, pictureSpeed(1.5f, -120), 0.001f)
    }

    @Test fun returningToHomeFindsAnUnseenPickWithoutReorderingTheFeed() {
        val picks = musicPicks(listOf(shelf("Home", song("a", "A"), song("b", "B"), song("c", "C"))))
        val seen = setOf(picks.first().key, picks.last().key)
        assertEquals(1, freshPickIndex(picks, 0, seen::contains))
        assertEquals(1, freshPickIndex(picks, 2, seen::contains))
        assertEquals(0, freshPickIndex(picks, 2) { true })
        assertEquals(0, freshPickIndex(emptyList(), 0) { true })
        assertEquals(listOf("a", "b", "c"), picks.map { it.item.id })
    }

    @Test fun exploreMovesVideosOutOfSquareCardsAndPreservesFeedOrder() {
        val music = song("1", "Song").copy(musicVideoType = "MUSIC_VIDEO_TYPE_ATV")
        val video = song("2", "Song (Official Video)").copy(musicVideoType = "MUSIC_VIDEO_TYPE_OMV")
        val second = song("3", "Live").copy(musicVideoType = "MUSIC_VIDEO_TYPE_UGC")
        val feed = listOf(shelf("First", music, song("4", "Blue")), shelf("Second", video, song("5", "Gold")),
            shelf("Videos", second, video), shelf("Third", song("6", "Green")))
        val rows = exploreRows(feed, null)
        assertEquals(listOf("First", "Second", "Third"), rows.shelves.map { it.first.title })
        assertEquals(listOf("4", "5", "6"), rows.shelves.flatMap { it.second }.map { it.id })
        assertEquals(listOf(video, second), rows.videos)
        assertEquals(listOf(second), exploreRows(feed, video.toMooziacTrack()).videos)
        assertTrue(exploreRows(listOf(shelf("Music", music)), null).videos.isEmpty())
    }

    @Test fun exploreDoesNotRepeatDockedSongOrAlternateUploads() {
        val playing = MooziacTrack("a", "Blue", "Ada")
        val rows = uniqueMusicRows(listOf(
            shelf("First", song("a", "Blue"), song("b", "Blue (Official Music Video)"), song("c", "Green")),
            shelf("Second", song("c", "Green"), song("d", "GREEN [Official Audio]", "ada"),
                song("e", "Green (Live)"), song("f", "Green", "Bo")),
        ), listOf(playing))
        assertEquals(listOf(listOf("c"), listOf("e", "f")), rows.map { it.second.map { item -> item.id } })
        assertEquals(listOf("First", "Second"), rows.map { it.first.title })
    }

    @Test fun homeBlendsRelatedAndPersonalMusicWithoutReplayingRecentSongs() {
        val recent = listOf(MooziacTrack("a", "Blue", "Ada"), MooziacTrack("x", "Gold", "Ada"))
        val personal = shelf("Home", song("a", "Blue"), song("b", "Green"), song("c", "Red"))
        val similar = shelf("More like this", song("a", "Blue"), song("d", "Gold (Lyrics)"),
            song("e", "Silver"), song("f", "Green (Official Video)"), song("g", "Black"))
        val picks = musicPicks(listOf(personal), recent, similar)
        assertEquals(listOf("b", "e", "c", "g"), picks.map { it.item.id })
        assertEquals(listOf("e", "g"), picks[1].section.items.map { it.id })
        assertEquals(listOf("b", "c"), musicPicks(listOf(personal), recent).map { it.item.id })
    }

    @Test fun coverFlowWrapsBothWaysWithoutChangingOrderOrDroppingItems() {
        for (size in listOf(1, 2, 3, 12, 51)) {
            val first = CoverOrigin - size / 2
            assertEquals(size / 2, coverItemIndex(CoverOrigin, size))
            assertEquals(size - 1, coverItemIndex(first - 1, size))
            assertEquals(0, coverItemIndex(first + size, size))
            assertEquals((0 until size).toList(), (0 until size).map { coverItemIndex(first + it, size) })
            for (slot in listOf(100, CoverOrigin * 2 - 100)) {
                val reset = recenteredSlot(slot, size)
                for (delta in -3..3) {
                    assertEquals(coverItemIndex(slot + delta, size), coverItemIndex(reset + delta, size))
                }
            }
        }
    }

    @Test fun coverFlowRetainsPixelPrecisionAndContinuityAcrossSlotChanges() {
        val slot = CoverOrigin + 12500
        assertEquals(-0.005f, coverOffset(slot, slot, 1, 200), 0.00001f)
        assertEquals(coverOffset(slot, slot, 200, 200), coverOffset(slot, slot + 1, 0, 200), 0f)
        assertEquals(0.5f, coverOffset(slot + 1, slot, 100, 200), 0.00001f)
    }

    @Test fun coverFlowFollowsFractionalSwipesAndMirrorsTheSideCards() {
        assertEquals(1f, coverScale(0f), 0.001f)
        assertEquals(0f, coverTilt(0f), 0.001f)
        assertEquals(0.93667f, coverScale(0.5f), 0.001f)
        assertEquals(coverScale(0.5f), coverScale(-0.5f), 0.001f)
        assertEquals(-2f, coverTilt(-0.5f), 0.001f)
        assertEquals(2f, coverTilt(0.5f), 0.001f)
        assertEquals(0.62f, coverScale(8f), 0.001f)
        assertEquals(-12f, coverTilt(-8f), 0.001f)
    }

    @Test fun homeKeepsTheFirstMoodRowAndCountsMusicVideosWhenPlacingPodcasts() {
        val first = shelf("Moods & genres", song("m1", "Focus"))
        val episode = song("p", "Episode").copy(musicVideoType = "MUSIC_VIDEO_TYPE_UGC")
        val personal = listOf(shelf("Mixes", song("a", "A")), shelf("For you", song("b", "B")),
            shelf("Moods and Genres", song("m2", "Sleep")), shelf("Popular podcasts", episode))
        val discovery = listOf(first, shelf("New releases", song("c", "C")), shelf("Charts", song("d", "D")))
        val rows = exploreRows(exploreSections(personal, discovery), null,
            extraVideos = listOf(episode, song("v", "Video")), podcastEpisodes = listOf(song("backup", "Backup")))
        assertEquals(listOf("Mixes", "For you", "Moods & genres", "Podcasts", "New releases", "Charts"),
            rows.shelves.map { it.first.title })
        assertEquals(first, rows.shelves[2].first)
        assertEquals(listOf(episode), rows.shelves[3].second)
        assertEquals(listOf("v"), rows.videos.map { it.id })
    }

    @Test fun podcastFallbackUsesFifthVisibleSlotWithoutVideosAndSkipsEmptyResults() {
        val music = (1..6).map { shelf("Row $it", song("$it", "Song $it")) }
        val episode = song("p", "Episode")
        val rows = exploreRows(music, null, podcastEpisodes = listOf(episode))
        assertEquals("Podcasts", rows.shelves[4].first.title)
        assertEquals(listOf(episode), rows.shelves[4].second)
        assertEquals(music, exploreRows(music, null).shelves.map { it.first })
        assertEquals("Podcasts", exploreRows(music.take(2), null, podcastEpisodes = listOf(episode))
            .shelves.last().first.title)
    }

    @Test fun exploreCombinesUniquePersonalAndDiscoverySections() {
        fun section(title: String) = HomePage.Section(title, null, null, null, emptyList())
        val personal = listOf(section("Mixes"), section("New music"), section("For you"))
        val discovery = listOf(section("Charts"), section("Mixes"), section("Moods"))
        assertEquals(listOf("Mixes", "New music", "Charts", "Moods", "For you"),
            exploreSections(personal, discovery).map { it.title })
        assertEquals(personal, exploreSections(personal, emptyList()))
        assertEquals(discovery, exploreSections(emptyList(), discovery))
    }
}
