import XCTest
@testable import Mooziac

final class LikedSongsStateTests: XCTestCase {
    private let videoA = "test_like_state_A"
    private let videoB = "test_like_state_B"

    private var savedState = PlaybackState()
    private var savedToggleTime: TimeInterval = 0
    private var savedToggleVideoId = ""
    private var savedDesiredLiked = false

    override func setUp() {
        super.setUp()
        savedState = NowPlayingManager.shared.currentState
        savedToggleTime = NowPlayingManager.shared.lastUserLikeToggleTime
        savedToggleVideoId = NowPlayingManager.shared.lastUserToggledVideoId
        savedDesiredLiked = NowPlayingManager.shared.lastUserDesiredLiked

        LocalDatabaseManager.shared.removeLikedSong(videoId: videoA)
        LocalDatabaseManager.shared.removeLikedSong(videoId: videoB)
        PendingUnlikes.remove(videoA)
        PendingUnlikes.remove(videoB)
        NotificationCenter.default.post(name: LikedSongsManager.likedSongsUpdatedNotification, object: nil)
    }

    override func tearDown() {
        LocalDatabaseManager.shared.removeLikedSong(videoId: videoA)
        LocalDatabaseManager.shared.removeLikedSong(videoId: videoB)
        PendingUnlikes.remove(videoA)
        PendingUnlikes.remove(videoB)
        NowPlayingManager.shared.currentState = savedState
        NowPlayingManager.shared.lastUserLikeToggleTime = savedToggleTime
        NowPlayingManager.shared.lastUserToggledVideoId = savedToggleVideoId
        NowPlayingManager.shared.lastUserDesiredLiked = savedDesiredLiked
        NotificationCenter.default.post(name: LikedSongsManager.likedSongsUpdatedNotification, object: nil)
        super.tearDown()
    }

    func testNextTrackDoesNotInheritLikedStateWhenSignedOut() {
        let npm = NowPlayingManager.shared
        npm.currentState = PlaybackState(
            title: "Song A",
            artist: "Artist A",
            videoId: videoA,
            trackID: videoA,
            isLiked: false
        )

        // Like Song A while signed out
        npm.toggleLike()
        XCTAssertTrue(npm.currentState.isLiked)
        XCTAssertTrue(LikedSongsManager.shared.isLiked(videoId: videoA))
        XCTAssertTrue(BridgePlayerEngine.shared.resolveIsLiked(for: videoA))

        // Switch to Song B (unliked)
        npm.applyOptimisticTrackChange(title: "Song B", artist: "Artist B", videoId: videoB)
        XCTAssertFalse(npm.currentState.isLiked)
        XCTAssertEqual(npm.lastUserToggledVideoId, "")
        XCTAssertEqual(npm.lastUserLikeToggleTime, 0)
        XCTAssertFalse(BridgePlayerEngine.shared.resolveIsLiked(for: videoB))

        // First like toggle on Song B must add Song B directly instead of unliking it
        npm.toggleLike()
        XCTAssertTrue(npm.currentState.isLiked)
        XCTAssertTrue(LikedSongsManager.shared.isLiked(videoId: videoB))
        XCTAssertTrue(BridgePlayerEngine.shared.resolveIsLiked(for: videoB))
    }

    func testRemoveAndEmptyVideoIdAndReturnToLikedTrack() {
        let npm = NowPlayingManager.shared
        LikedSongsManager.shared.recordOnlineLikeToggle(
            desiredLiked: true,
            videoId: videoA,
            title: "Song A",
            artist: "Artist A",
            album: "",
            artworkUrl: "",
            duration: 180
        )
        XCTAssertTrue(BridgePlayerEngine.shared.resolveIsLiked(for: videoA))
        XCTAssertFalse(BridgePlayerEngine.shared.resolveIsLiked(for: ""))

        // Switching to unliked Song B clears liked state; switching back to Song A restores it
        npm.currentState = PlaybackState(title: "Song A", artist: "Artist A", videoId: videoA, trackID: videoA, isLiked: true)
        npm.applyOptimisticTrackChange(title: "Song B", artist: "Artist B", videoId: videoB)
        XCTAssertFalse(npm.currentState.isLiked)
        npm.applyOptimisticTrackChange(title: "Song A", artist: "Artist A", videoId: videoA)
        XCTAssertTrue(npm.currentState.isLiked)

        // Removing currently playing liked song syncs currentState and invalidates cache
        var observedLike: Bool?
        npm.addObserver { state in
            observedLike = state.isLiked
        }
        XCTAssertEqual(observedLike, true)
        LikedSongsManager.shared.removeLikedSong(videoId: videoA)
        XCTAssertFalse(npm.currentState.isLiked)
        XCTAssertEqual(observedLike, false)
        XCTAssertFalse(BridgePlayerEngine.shared.resolveIsLiked(for: videoA))
    }
}
