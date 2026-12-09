import Foundation

public struct JamParticipant: Codable, Equatable, Sendable {
    public let clientId: String
    public let displayName: String
    public let isHost: Bool

    public init(clientId: String, displayName: String, isHost: Bool) {
        self.clientId = clientId
        self.displayName = displayName
        self.isHost = isHost
    }
}

public struct JamTrackInfo: Codable, Equatable, Sendable {
    public let videoId: String
    public let title: String
    public let artist: String
    public let artworkUrl: String
    public let duration: Double
    public let addedBy: String

    public init(
        videoId: String,
        title: String,
        artist: String,
        artworkUrl: String = "",
        duration: Double = 0,
        addedBy: String = "Listener"
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.artworkUrl = artworkUrl
        self.duration = duration
        self.addedBy = addedBy
    }
}

public struct JamRoomState: Codable, Equatable, Sendable {
    public let code: String
    public let version: Int
    public let isPlaying: Bool
    public let anchorPositionSec: Double
    public let anchorServerMs: Double
    public let playbackRate: Double
    public let currentTrack: JamTrackInfo?
    public let queue: [JamTrackInfo]
    public let participants: [JamParticipant]
    public let isLocked: Bool?
    public let pendingRequests: [JamParticipant]?
    public let queueOnly: Bool?
    public let skipVotes: [String]?

    public init(
        code: String,
        version: Int,
        isPlaying: Bool,
        anchorPositionSec: Double,
        anchorServerMs: Double,
        playbackRate: Double = 1.0,
        currentTrack: JamTrackInfo? = nil,
        queue: [JamTrackInfo] = [],
        participants: [JamParticipant] = [],
        isLocked: Bool? = nil,
        pendingRequests: [JamParticipant]? = nil,
        queueOnly: Bool? = nil,
        skipVotes: [String]? = nil
    ) {
        self.code = code
        self.version = version
        self.isPlaying = isPlaying
        self.anchorPositionSec = anchorPositionSec
        self.anchorServerMs = anchorServerMs
        self.playbackRate = playbackRate
        self.currentTrack = currentTrack
        self.queue = queue
        self.participants = participants
        self.isLocked = isLocked
        self.pendingRequests = pendingRequests
        self.queueOnly = queueOnly
        self.skipVotes = skipVotes
    }
}

extension JamRoomState {
    /// Drops tracks whose `videoId` is not a well-formed YouTube video ID.
    /// Room state is relayed from other participants, so IDs are untrusted input.
    /// An empty `videoId` on the current track is kept (it means "nothing playing").
    func sanitizingVideoIDs() -> JamRoomState {
        let safeCurrent: JamTrackInfo? = {
            guard let t = currentTrack else { return nil }
            return (t.videoId.isEmpty || t.videoId.isValidYouTubeVideoID) ? t : nil
        }()
        return JamRoomState(
            code: code,
            version: version,
            isPlaying: isPlaying,
            anchorPositionSec: anchorPositionSec,
            anchorServerMs: anchorServerMs,
            playbackRate: playbackRate,
            currentTrack: safeCurrent,
            queue: queue.filter { $0.videoId.isValidYouTubeVideoID },
            participants: participants,
            isLocked: isLocked,
            pendingRequests: pendingRequests,
            queueOnly: queueOnly,
            skipVotes: skipVotes
        )
    }
}

public enum JamConnectionState: Equatable, Sendable {
    case idle
    case connecting(code: String)
    case connected(code: String)
    case reconnecting(code: String)
    case failed(message: String)

    public var activeCode: String? {
        switch self {
        case .connecting(let code), .connected(let code), .reconnecting(let code):
            return code
        case .idle, .failed:
            return nil
        }
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

struct JamServerEnvelope: Codable {
    let type: String
    let state: JamRoomState?
    let t0: Double?
    let serverNowMs: Double?
    let command: String?
    let fromClientId: String?
    let reason: String?
    let emoji: String?
    let kind: String?
    let fromName: String?
}

struct JamCreateRoomResponse: Codable {
    let code: String
    let wsUrl: String?
    let inviteUrl: String?
    let deepLink: String?
    let state: JamRoomState?
}
