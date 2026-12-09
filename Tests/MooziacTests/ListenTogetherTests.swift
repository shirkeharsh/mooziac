import XCTest
@testable import Mooziac

final class ListenTogetherTests: XCTestCase {

    func testJamRoomStateCodableRoundTrip() throws {
        let track = JamTrackInfo(
            videoId: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up",
            artist: "Rick Astley",
            artworkUrl: "https://example.com/art.jpg",
            duration: 213.0,
            addedBy: "Harsh"
        )
        let queued = JamTrackInfo(
            videoId: "9bZkp7q19f0",
            title: "Gangnam Style",
            artist: "PSY",
            artworkUrl: "https://example.com/psy.jpg",
            duration: 252.0,
            addedBy: "Alex"
        )
        let original = JamRoomState(
            code: "7K4M9P",
            version: 14,
            isPlaying: true,
            anchorPositionSec: 42.5,
            anchorServerMs: 1_765_000_000_000,
            playbackRate: 1.0,
            currentTrack: track,
            queue: [queued],
            participants: [
                JamParticipant(clientId: "c1", displayName: "Harsh", isHost: true),
                JamParticipant(clientId: "c2", displayName: "Alex", isHost: false)
            ]
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(JamRoomState.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    func testExpectedPlaybackPositionAcrossStatesAndRates() {
        let paused = JamRoomState(
            code: "7K4M9P",
            version: 1,
            isPlaying: false,
            anchorPositionSec: 31.25,
            anchorServerMs: 1_000_000,
            playbackRate: 1.0
        )
        XCTAssertEqual(
            ListenTogetherManager.expectedPlaybackPosition(for: paused, nowMs: 1_045_000),
            31.25,
            accuracy: 0.0001
        )

        let playing = JamRoomState(
            code: "7K4M9P",
            version: 2,
            isPlaying: true,
            anchorPositionSec: 10.0,
            anchorServerMs: 1_000_000,
            playbackRate: 1.0
        )
        XCTAssertEqual(
            ListenTogetherManager.expectedPlaybackPosition(for: playing, nowMs: 1_008_500),
            18.5,
            accuracy: 0.0001
        )

        let spedUp = JamRoomState(
            code: "7K4M9P",
            version: 3,
            isPlaying: true,
            anchorPositionSec: 5.0,
            anchorServerMs: 1_000_000,
            playbackRate: 1.5
        )
        XCTAssertEqual(
            ListenTogetherManager.expectedPlaybackPosition(for: spedUp, nowMs: 1_004_000),
            11.0,
            accuracy: 0.0001
        )

        // Past/negative clock skewed delta clamps cleanly to >= anchorPositionSec
        XCTAssertEqual(
            ListenTogetherManager.expectedPlaybackPosition(for: playing, nowMs: 999_000),
            10.0,
            accuracy: 0.0001
        )
    }

    func testMonotonicVersionOrderingAndEchoGuard() {
        let v5 = JamRoomState(
            code: "7K4M9P",
            version: 5,
            isPlaying: true,
            anchorPositionSec: 20,
            anchorServerMs: 1_000_000,
            participants: [JamParticipant(clientId: "a", displayName: "A", isHost: true)]
        )
        let staleV4 = JamRoomState(
            code: "7K4M9P",
            version: 4,
            isPlaying: false,
            anchorPositionSec: 0,
            anchorServerMs: 999_000,
            participants: v5.participants
        )
        let equalV5SameParticipants = v5
        let equalV5NewParticipant = JamRoomState(
            code: "7K4M9P",
            version: 5,
            isPlaying: true,
            anchorPositionSec: 20,
            anchorServerMs: 1_000_000,
            participants: [
                JamParticipant(clientId: "a", displayName: "A", isHost: true),
                JamParticipant(clientId: "b", displayName: "B", isHost: false)
            ]
        )
        let newerV6 = JamRoomState(
            code: "7K4M9P",
            version: 6,
            isPlaying: false,
            anchorPositionSec: 24,
            anchorServerMs: 1_004_000
        )

        XCTAssertTrue(ListenTogetherManager.shouldAcceptSnapshot(v5, current: nil))
        XCTAssertFalse(ListenTogetherManager.shouldAcceptSnapshot(staleV4, current: v5))
        XCTAssertFalse(ListenTogetherManager.shouldAcceptSnapshot(equalV5SameParticipants, current: v5))
        XCTAssertTrue(ListenTogetherManager.shouldAcceptSnapshot(equalV5NewParticipant, current: v5))
        XCTAssertTrue(ListenTogetherManager.shouldAcceptSnapshot(newerV6, current: v5))

        let manager = ListenTogetherManager.shared
        var observedDuringSuppression = false
        manager.runWithOutboundSuppression(duration: 0.5) {
            observedDuringSuppression = manager.isSuppressingOutbound
        }
        XCTAssertTrue(observedDuringSuppression)
        XCTAssertTrue(manager.isSuppressingOutbound)
    }

    func testDeepLinkAndRoomCodeParser() {
        XCTAssertEqual(ListenTogetherManager.extractRoomCode(from: "mooziac://jam/7K4M9P"), "7K4M9P")
        XCTAssertEqual(ListenTogetherManager.extractRoomCode(from: "mooziac://jam/7k4m9p/"), "7K4M9P")
        XCTAssertEqual(ListenTogetherManager.extractRoomCode(from: "https://mooziac.pages.dev/jam/7K4M9P"), "7K4M9P")
        XCTAssertEqual(ListenTogetherManager.extractRoomCode(from: "https://mooziac.pages.dev/jam/abc123?utm=test#join"), "ABC123")
        XCTAssertEqual(ListenTogetherManager.extractRoomCode(from: "  7k4m9p  "), "7K4M9P")
        XCTAssertNil(ListenTogetherManager.extractRoomCode(from: "ab"))
        XCTAssertNil(ListenTogetherManager.extractRoomCode(from: "   "))

        let withSharer = ListenTogetherManager.extractInviteLinkInfo(from: "mooziac://jam/7K4M9P?by=Harsh")
        XCTAssertEqual(withSharer?.code, "7K4M9P")
        XCTAssertEqual(withSharer?.sharedBy, "Harsh")

        let webWithSharer = ListenTogetherManager.extractInviteLinkInfo(from: "https://mooziac.pages.dev/7k4m9p?by=Alex%20M")
        XCTAssertEqual(webWithSharer?.code, "7K4M9P")
        XCTAssertEqual(webWithSharer?.sharedBy, "Alex M")

        let withoutSharer = ListenTogetherManager.extractInviteLinkInfo(from: "mooziac://jam/7K4M9P")
        XCTAssertEqual(withoutSharer?.code, "7K4M9P")
        XCTAssertNil(withoutSharer?.sharedBy)

        XCTAssertEqual(
            ListenTogetherManager.shared.inviteDeepLink(for: "7K4M9P", sharedBy: "Harsh"),
            "mooziac://jam/7K4M9P?by=Harsh"
        )
        XCTAssertEqual(
            ListenTogetherManager.shared.inviteWebURL(for: "7K4M9P", sharedBy: "Alex M"),
            "https://mooziac.pages.dev/7K4M9P?by=Alex%20M"
        )
    }
}
