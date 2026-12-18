package app.mooziac

import app.mooziac.core.data.AudioQuality
import app.mooziac.core.data.HomeVideoQuality
import app.mooziac.core.data.MediaOptions
import app.mooziac.ui.screens.lowerVideoHeight
import app.mooziac.core.data.isLosslessCodec
import app.mooziac.core.data.sourceSelector
import app.mooziac.core.playback.PlaybackTracker
import org.junit.Assert.*
import org.junit.Test
import app.mooziac.ui.screens.SettingsPage
import app.mooziac.ui.screens.matchingPages

class MediaSettingsTest {
    @Test fun automaticAdjustsToTheConnection() {
        val auto = AudioQuality.AUTOMATIC
        assertEquals(AudioQuality.SAVER, auto.resolve(false, 120))
        assertEquals(AudioQuality.LOW, auto.resolve(true, 400))
        assertEquals(AudioQuality.NORMAL, auto.resolve(true, 0))
        assertEquals(AudioQuality.BEST, auto.resolve(false, 10000))
        assertEquals(AudioQuality.HIGH, AudioQuality.HIGH.resolve(true, 100))
    }

    @Test fun homeVideosStartSmallAndRespectConnectionAndBatteryLimits() {
        val auto = MediaOptions().homeVideo
        assertEquals(HomeVideoQuality.AUTO, auto)
        assertEquals(240, auto.targetHeight(false, 500, false, false))
        assertEquals(360, auto.targetHeight(false, 0, false, false))
        assertEquals(360, auto.targetHeight(true, 18000, false, false))
        assertEquals(480, auto.targetHeight(false, 18000, false, false))
        assertEquals(720, HomeVideoQuality.P720.targetHeight(true, 500, false, false))
        assertEquals(360, HomeVideoQuality.P720.targetHeight(false, 18000, false, true))
        assertEquals(240, HomeVideoQuality.P720.targetHeight(false, 18000, true, true))
        assertEquals(SettingsPage.AUDIO, matchingPages("video quality").single().first)
    }

    @Test fun stalledAutoVideoStepsDownWithoutRetryingTheSameQuality() {
        assertEquals(360, lowerVideoHeight(HomeVideoQuality.AUTO, 480))
        assertEquals(240, lowerVideoHeight(HomeVideoQuality.AUTO, 360))
        assertNull(lowerVideoHeight(HomeVideoQuality.AUTO, 240))
        assertNull(lowerVideoHeight(HomeVideoQuality.AUTO, 144))
        assertNull(lowerVideoHeight(HomeVideoQuality.P480, 480))
    }

    @Test fun eachQualityOrdersTheActualRates() {
        val rates = listOf(0, 251, 159, 129, 70, 50)
        fun pick(q: AudioQuality) = rates.minBy(q::rank)
        assertEquals(50, pick(AudioQuality.SAVER))
        assertEquals(70, pick(AudioQuality.LOW))
        assertEquals(129, pick(AudioQuality.NORMAL))
        assertEquals(159, pick(AudioQuality.HIGH))
        assertEquals(251, pick(AudioQuality.BEST))
        assertEquals(251, pick(AudioQuality.LOSSLESS))
    }

    @Test fun unavailableRateFallsBackToNearestHigherRate() {
        assertEquals(128, listOf(160, 128, 0).minBy(AudioQuality.LOW::rank))
    }

    @Test fun losslessRequiresCodecEvidence() {
        assertTrue(isLosslessCodec("audio/FLAC"))
        assertTrue(isLosslessCodec("audio/mp4; codecs=\"alac\""))
        assertFalse(isLosslessCodec("audio/mp4"))
        assertFalse(isLosslessCodec("audio/webm; codecs=\"opus\""))
    }

    @Test fun downloadsUseSeparateSourceLimits() {
        assertEquals("ba", AudioQuality.BEST.sourceSelector())
        assertEquals("ba[abr<=52]/wa", AudioQuality.SAVER.sourceSelector())
    }

    @Test fun scrobbleOncePerTrackAcrossSeeks() {
        val tracker = PlaybackTracker()
        assertFalse(tracker.takeScrobble(30_000, 30_000))
        assertFalse(tracker.takeScrobble(49_999, 100_000))
        assertTrue(tracker.takeScrobble(50_000, 100_000))
        assertFalse(tracker.takeScrobble(0, 100_000))
        assertFalse(tracker.takeScrobble(51_000, 100_000))
        assertTrue(PlaybackTracker().takeScrobble(240_000, 800_000))
    }

    @Test fun videoEngagementIsSeparateFromScrobbling() {
        val tracker = PlaybackTracker()
        assertFalse(tracker.takeEngagement(4_999, 10_000))
        assertTrue(tracker.takeEngagement(5_000, 10_000))
        assertFalse(tracker.takeEngagement(6_000, 10_000))
        assertTrue(tracker.takeScrobble(50_000, 100_000))
    }

    @Test fun settingsHomeHasEightDistinctDestinations() {
        val home = matchingPages("   ")
        assertEquals(8, home.map { it.first }.distinct().size)
        assertTrue(home.all { it.second == null })
    }

    @Test fun searchFindsNestedPreferencesAndIgnoresPunctuation() {
        assertEquals(SettingsPage.APPEARANCE, matchingPages("waveform").single().first)
        assertEquals(SettingsPage.SOCIAL, matchingPages("lastfm").single().first)
        assertEquals(SettingsPage.ACCOUNT, matchingPages("liked music").single().first)
        assertEquals(SettingsPage.PERFORMANCE, matchingPages("low power").single().first)
        assertEquals(SettingsPage.AUDIO, matchingPages("skip silence").single().first)
        assertEquals(SettingsPage.AUDIO, matchingPages("EQ").single().first)
        assertEquals(SettingsPage.AUDIO, matchingPages("10 band equalizer").single().first)
        assertEquals(SettingsPage.UPDATES, matchingPages("version").single().first)
        assertEquals(SettingsPage.STORAGE, matchingPages("CACHE LIMIT").single().first)
        assertTrue(matchingPages("nonexistent option").isEmpty())
    }

    @Test fun wifiOnlyShowsBothIndependentControls() {
        assertEquals(listOf(SettingsPage.ACCOUNT, SettingsPage.STORAGE), matchingPages("wifi only").map { it.first })
    }
}
