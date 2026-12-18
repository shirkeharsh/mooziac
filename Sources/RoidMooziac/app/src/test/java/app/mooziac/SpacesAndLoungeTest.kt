package app.mooziac

import androidx.compose.ui.unit.dp
import app.mooziac.core.data.*
import app.mooziac.core.jam.JamEvent
import app.mooziac.core.jam.JamRoomSnapshot
import app.mooziac.core.jam.MooziacJamClient
import app.mooziac.core.jam.hostRequests
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.pages.HomePage
import app.mooziac.ui.screens.*
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class SpacesAndLoungeTest {
    @Test fun forYouKeepsSpeedDialFirstAndFillsNineUniqueSlots() {
        val spaces = HomeSpaces()
        assertEquals(TileKind.SPEED_DIAL, spaces.layout(false).first.sources.single().kind)
        assertEquals(TileKind.YOUTUBE, spaces.layout(false).second.sources.single().kind)
        val songs = (1..12).map { SongItem("id$it", "Song $it", emptyList(), thumbnail = "") }
        val shelf = HomePage.Section("Speed dial", null, null, null, listOf(songs[5], songs[5], songs[3]))
        val suggestions = HomePage.Section("Suggestions", null, null, null, songs)
        val picks = songs.map { MusicPick(it, suggestions) }
        val grid = speedDial(listOf(shelf), picks)
        assertEquals(9, grid.size)
        assertEquals(9, grid.distinctBy { it.key }.size)
        assertEquals(listOf("id6", "id4", "id1"), grid.take(3).map { it.item.id })
        assertEquals(picks.take(9), speedDial(emptyList(), picks))
    }

    @Test fun spacesPersistIndependentStacksAndLayoutOptions() {
        val stack = SpaceTile(listOf(TileSource(TileKind.PLAYLIST, "local/8", "My playlist"),
            TileSource(TileKind.ARTIST, "abc", "Artist")), PreviewMode.WIFI)
        val original = HomeSpaces()
        val updated = original.edit(false, original.normal.replace(0, stack).swap()).copy(adaptive = false)
        val decoded = readSpaces(Json, Json.encodeToString(updated))
        assertEquals(updated, decoded)
        assertEquals(stack, decoded.normal.second)
        assertEquals(original.playback, decoded.playback)
        assertEquals(original, readSpaces(Json, "broken"))
        assertEquals(SettingsPage.SPACES, matchingPages("customize home").single().first)
    }

    @Test fun playerIsStandaloneAndOnlyInDockedLayout() {
        val player = SpaceTile(TileKind.PLAYER)
        assertFalse(player.copy(sources = player.sources + TileSource(TileKind.RECENT)).valid)
        assertFalse(SpaceLayout(player, player).valid)
        assertFalse(HomeSpaces(normal = HomeSpaces().playback).valid)
        assertFalse(SpaceTile(TileKind.ARTIST).valid)
        assertTrue(SpacePreset.entries.all { it.layout().valid })
        assertNull(SpacePreset.MINIMAL.layout().playback.playerSlot)
    }

    @Test fun swappedPlayerKeepsSpaceForBothTiles() {
        val layout = HomeSpaces().playback
        val top = layout.firstSize(368.dp, 540.dp, false)
        val swapped = layout.swap().firstSize(368.dp, 540.dp, false)
        assertEquals(540.dp, top.height + swapped.height)
        assertEquals(1, layout.swap().playerSlot)
        assertEquals(300.dp, layout.copy(split = TileSplit.FIRST).firstSize(500.dp, 180.dp, true).width)
    }

    @Test fun thumbnailsAndAutoplayObeyNetworkAndPowerSettings() {
        val wifi = HomeNetwork(true, false, 10000)
        val mobile = HomeNetwork(false, true, 4000)
        val options = MediaOptions()
        assertEquals(ThumbnailQuality.MAXIMUM, options.thumbnailFor(wifi, false))
        assertEquals(ThumbnailQuality.STANDARD, options.thumbnailFor(mobile, false))
        assertEquals(ThumbnailQuality.HIGH, options.copy(mobileHd = true).thumbnailFor(mobile, false))
        assertEquals(ThumbnailQuality.STANDARD, options.copy(dataSaver = true).thumbnailFor(wifi, false))
        assertEquals(ThumbnailQuality.STANDARD, options.thumbnailFor(wifi, true))
        assertFalse(PreviewMode.WIFI.enabled(false, false, false))
        assertTrue(PreviewMode.WIFI.enabled(true, false, false))
        assertFalse(PreviewMode.ALWAYS.enabled(true, true, false))
        assertFalse(PreviewMode.ALWAYS.enabled(true, false, true))
        assertFalse(PreviewMode.OFF.enabled(true, false, false))
        assertEquals(ThumbnailQuality.HIGH.videoUrl("x"), ArtworkUrl.ytImgFallback(ThumbnailQuality.MAXIMUM.videoUrl("x")))
    }

    @Test fun artistAndAlbumListsKeepTheRightSongsAndIgnoreMissingTags() {
        val a = MooziacTrack("a", "Track A", "Zed", "Lights")
        val b = MooziacTrack("b", "Track B", " Amber ", "Lights")
        val c = MooziacTrack("c", "Track C", "Amber", "<unknown>")
        val tracks = listOf(a, b, c)
        val artists = libraryGroups(tracks, true)
        assertEquals(listOf("Amber", "Zed"), artists.keys.toList())
        assertEquals(listOf(b, c), artists["Amber"])
        assertEquals(mapOf("Lights" to listOf(a, b)), libraryGroups(tracks, false))
    }

    @Test fun lockBlocksNewJoinsWithoutTakingControlsFromApprovedGuests() {
        val guest = JamRoomSnapshot(code = "ABC123", isConnected = true, isLocked = true)
        assertTrue(guest.canControl)
        assertFalse(guest.copy(queueOnly = true).canControl)
        assertTrue(guest.copy(isHost = true, queueOnly = true).canControl)
        assertFalse(guest.copy(isPendingApproval = true).canControl)
        assertFalse(guest.copy(isConnected = false).canControl)
    }

    @Test fun moderationAloneDoesNotRestartOrSeekMusic() {
        val playing = JamRoomSnapshot(code = "ABCD", isConnected = true, isPlaying = true, anchorServerMs = 800)
        val locked = playing.copy(version = 2, queueOnly = true, isLocked = true)
        assertFalse(locked.playbackChangedFrom(playing))
        assertTrue(locked.copy(isPlaying = false).playbackChangedFrom(playing))
        assertTrue(locked.copy(anchorPositionSec = 2.5).playbackChangedFrom(playing))
        assertTrue(locked.playbackChangedFrom(playing.copy(isConnecting = true)))
    }

    @Test fun macRoomMessagesUpdateRolesRequestsAndManualSync() = runBlocking {
        val client = MooziacJamClient({ error("No network in protocol tests") }, Json)
        fun room(host: Boolean, limited: Boolean) {
            client.handleMessage("""{"type":"roomState","state":{"code":"ABC123","version":7,
              "queueOnly":$limited,"isLocked":true,"currentTrack":{"videoId":"song"},
              "anchorPositionSec":8.5,"isPlaying":false,
              "participants":[{"clientId":"${client.localClientId}","isHost":$host}],
              "pendingRequests":[{"clientId":"p","displayName":"Guest"},{"clientId":"p","displayName":"Guest"}]}}""")
        }
        room(true, true)
        val host = client.snapshot.value
        assertTrue(host.canControl && host.queueOnly && host.isLocked)
        assertEquals("Guest", host.hostRequests().single().displayName)
        room(false, true)
        assertFalse(client.snapshot.value.canControl)
        assertTrue(client.snapshot.value.hostRequests().isEmpty())
        room(false, false)
        assertTrue(client.snapshot.value.canControl)
        val next = async(start = CoroutineStart.UNDISPATCHED) { client.events.first() }
        client.syncNow()
        val sync = withTimeout(1000) { next.await() } as JamEvent.ApplyRemoteState
        assertTrue(sync.force)
        assertEquals(8500L, sync.snapshot.estimatedPositionMs())
        client.handleMessage("""{"type":"kicked","reason":"Room is locked"}""")
        assertEquals("Room is locked", client.snapshot.value.error)
        assertFalse(client.snapshot.value.canControl)
    }
}
