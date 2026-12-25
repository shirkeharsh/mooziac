import Foundation
import AppKit
import Network
import Security

/// Real-time collaborative Listen Together manager backed by a Cloudflare Durable Object WebSocket room.
public final class ListenTogetherManager {
    public static let shared = ListenTogetherManager()
    public static let stateDidChangeNotification = Notification.Name("Mooziac_ListenTogetherStateChanged")
    public static let reactionReceivedNotification = Notification.Name("Mooziac_ListenTogetherReactionReceived")
    public static let toastNotification = Notification.Name("Mooziac_ListenTogetherToast")

    public static let defaultServerBaseURL = "https://mooziac.pages.dev/api/jam"
    public static let localDevServerBaseURL = "http://127.0.0.1:8787"
    private static let publicInviteRootURL = "https://mooziac.pages.dev"
    private static let pagesPublicHost = "mooziac.pages.dev"
    private static let cloudflareEdgeIPs = ["104.21.84.76", "172.67.188.166"]
    private static let serverURLDefaultsKey = "Mooziac_JamServerURL"
    private static let displayNameDefaultsKey = "Mooziac_JamDisplayName"
    private static let clientIDDefaultsKey = "Mooziac_JamClientID"
    private static let privacyAcceptedDefaultsKey = "Mooziac_JamPrivacyAccepted"

    public private(set) var connectionState: JamConnectionState = .idle
    public private(set) var roomState: JamRoomState?
    public private(set) var clockOffsetMs: Double = 0.0
    public private(set) var isApplyingRemoteState: Bool = false

    private var suppressOutboundUntil: TimeInterval = 0.0
    private var bestPingRTTMs: Double = .greatestFiniteMagnitude
    private var webSocketTask: URLSessionWebSocketTask?
    private var nwWebSocket: NWConnection?
    private var nwEdgeReady: Bool = false
    private var pendingEdgeSends: [String] = []
    private var useEdgeIPForSession: Bool = false
    private var urlSession: URLSession = .shared
    private var pingTimer: Timer?
    private var driftTimer: Timer?
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectAttempt: Int = 0
    private var isIntentionalDisconnect: Bool = false
    private var activeRoomCode: String?
    private var resolvedSessionBaseURL: String?
    private var pendingTrackLoadVideoId: String?
    private var pendingInitialSeekTimestamp: Double?
    private var lastAppliedTrackVideoId: String?
    private var lastPublishedTrackVideoId: String?
    private var lastPublishedTrackTime: TimeInterval = 0.0
    private var lastPassiveTrackEndTime: TimeInterval = 0.0
    private var pendingTrackPublishWorkItem: DispatchWorkItem?

    private struct SavedPreJamPlayback {
        let videoId: String
        let title: String
        let artist: String
        let artworkUrl: String
        let positionSec: Double
        let wasPlaying: Bool
    }
    private var savedPreJamPlayback: SavedPreJamPlayback?
    private var roomEnteredTimestamp: TimeInterval = 0.0
    private var adBlockPreviousValueBeforeJam: Bool?
    private var wasShowingAdInRoom: Bool = false
    private var fallbackTrackVideoIds: [String: String] = [:]
    private var failedTrackFallbackAttempts: Set<String> = []
    private var unavailableRoomVideoIds: Set<String> = []

    public var isInRoom: Bool {
        connectionState.activeCode != nil
    }

    public var hasAcceptedPrivacyNotice: Bool {
        get { UserDefaults.standard.bool(forKey: Self.privacyAcceptedDefaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.privacyAcceptedDefaultsKey)
            NotificationCenter.default.post(name: ListenTogetherManager.stateDidChangeNotification, object: nil)
        }
    }

    public var isSuppressingOutbound: Bool {
        isApplyingRemoteState
            || CACurrentMediaTime() < suppressOutboundUntil
            || NowPlayingManager.shared.currentState.isAd
    }

    public var serverBaseURL: String {
        get {
            let stored = UserDefaults.standard.string(forKey: Self.serverURLDefaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return stored.isEmpty ? Self.defaultServerBaseURL : stored
        }
        set {
            let clean = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if clean.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.serverURLDefaultsKey)
            } else {
                UserDefaults.standard.set(clean, forKey: Self.serverURLDefaultsKey)
            }
        }
    }

    public var preferredDisplayName: String {
        get {
            if let custom = UserDefaults.standard.string(forKey: Self.displayNameDefaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !custom.isEmpty {
                return String(custom.prefix(24))
            }
            return ""
        }
        set {
            guard !isInRoom else { return }
            let clean = String(newValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
            if clean.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.displayNameDefaultsKey)
            } else {
                UserDefaults.standard.set(clean, forKey: Self.displayNameDefaultsKey)
            }
        }
    }

    public let clientId: String

    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.clientIDDefaultsKey), !saved.isEmpty {
            self.clientId = saved
        } else {
            let fresh = UUID().uuidString.lowercased()
            UserDefaults.standard.set(fresh, forKey: Self.clientIDDefaultsKey)
            self.clientId = fresh
        }
    }

    // MARK: - Pure Testable Helpers

    public struct JamInviteLinkInfo: Equatable, Sendable {
        public let code: String
        public let sharedBy: String?
    }

    /// Parses room codes from raw codes ("7K4M9P"), custom deep links ("mooziac://jam/7K4M9P"),
    /// or web invite links ("https://mooziac.pages.dev/7K4M9P" or "https://mooziac.pages.dev/jam/7K4M9P").
    nonisolated public static func extractRoomCode(from input: String) -> String? {
        extractInviteLinkInfo(from: input)?.code
    }

    /// Parses room code and optional sharer display name (`?by=...`, `?sharedBy=...`, or `?from=...`)
    /// from raw codes, `mooziac://` deep links, or web invite URLs.
    nonisolated public static func extractInviteLinkInfo(from input: String) -> JamInviteLinkInfo? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidate = trimmed
        var sharedBy: String?
        if let url = URL(string: trimmed), url.scheme != nil {
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "mooziac" {
                let host = (url.host ?? "").lowercased()
                let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
                if host == "jam", let first = parts.first {
                    candidate = first
                } else if host.count >= 4 && parts.isEmpty {
                    candidate = host
                } else if parts.count >= 2 && parts[0].lowercased() == "jam" {
                    candidate = parts[1]
                } else if let last = parts.last {
                    candidate = last
                }
            } else {
                let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
                if let jamIdx = parts.firstIndex(where: { $0.caseInsensitiveCompare("jam") == .orderedSame }),
                   jamIdx + 1 < parts.count {
                    candidate = parts[jamIdx + 1]
                } else if let last = parts.last {
                    candidate = last
                }
            }
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let items = comps.queryItems {
                let rawSharer = items.first(where: {
                    let key = $0.name.lowercased()
                    return key == "by" || key == "sharedby" || key == "from"
                })?.value
                sharedBy = sanitizeInviteName(rawSharer)
            }
        } else if let range = trimmed.range(of: "/jam/", options: .caseInsensitive) {
            candidate = String(trimmed[range.upperBound...])
        }

        if let qIdx = candidate.firstIndex(of: "?") {
            candidate = String(candidate[..<qIdx])
        }
        if let fIdx = candidate.firstIndex(of: "#") {
            candidate = String(candidate[..<fIdx])
        }

        let cleaned = String(
            candidate
                .uppercased()
                .unicodeScalars
                .filter { CharacterSet.alphanumerics.contains($0) }
                .prefix(12)
        )
        guard cleaned.count >= 4 else { return nil }
        return JamInviteLinkInfo(code: cleaned, sharedBy: sharedBy)
    }

    nonisolated private static func sanitizeInviteName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let trimmed = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(24))
    }

    /// Computes expected playback position in seconds from an authoritative Jam anchor snapshot.
    nonisolated public static func expectedPlaybackPosition(for state: JamRoomState, nowMs: Double) -> Double {
        let base = max(0.0, state.anchorPositionSec)
        guard state.isPlaying else { return base }
        let elapsedSec = max(0.0, (nowMs - state.anchorServerMs) / 1000.0)
        let rate = state.playbackRate > 0 ? state.playbackRate : 1.0
        return max(0.0, base + elapsedSec * rate)
    }

    /// Rejects out-of-order stale room snapshots while permitting participant-list updates at equal version.
    public var isHost: Bool {
        roomState?.participants.first(where: { $0.clientId == clientId })?.isHost ?? false
    }

    public var isQueueOnlyMode: Bool {
        roomState?.queueOnly ?? false
    }

    /// True when the local user is a guest in a Locked or Queue-Only room and playback controls are held by the room.
    public var isGuestControlLocked: Bool {
        isInRoom && roomState != nil && !isHost && ((roomState?.isLocked ?? false) || isQueueOnlyMode)
    }

    public func markLocalTrackEnded() {
        lastPassiveTrackEndTime = CACurrentMediaTime()
    }

    nonisolated public static func shouldAcceptSnapshot(_ incoming: JamRoomState, current: JamRoomState?) -> Bool {
        guard let current else { return true }
        if incoming.code != current.code { return true }
        if incoming.version > current.version { return true }
        if incoming.version < current.version { return false }
        return incoming.participants != current.participants
            || incoming.isLocked != current.isLocked
            || incoming.pendingRequests != current.pendingRequests
            || incoming.queueOnly != current.queueOnly
            || incoming.skipVotes != current.skipVotes
    }

    // MARK: - Testing / Echo Guard Hooks

    public func runWithOutboundSuppression(duration: TimeInterval = 1.2, _ work: () -> Void) {
        let prev = isApplyingRemoteState
        isApplyingRemoteState = true
        suppressOutboundUntil = max(suppressOutboundUntil, CACurrentMediaTime() + duration)
        work()
        isApplyingRemoteState = prev
    }

    // MARK: - Room Lifecycle

    @MainActor
    public func createRoom(displayName: String? = nil) async throws -> String {
        let resolvedName = cleanDisplayName(displayName)
        if let name = displayName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preferredDisplayName = resolvedName
        }

        let initialTrack = await resolveCurrentTrackForRoom(addedBy: resolvedName)
        let initialPosition = NowPlayingManager.shared.currentState.getAccurateTime()
        let initialPlaying = NowPlayingManager.shared.currentState.isPlaying && initialTrack != nil

        guard let primaryURL = URL(string: "\(serverBaseURL)/rooms") else {
            throw NSError(domain: "ListenTogether", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid Jam server URL"])
        }

        var candidateBases = [serverBaseURL]
        if serverBaseURL == Self.defaultServerBaseURL {
            candidateBases.append(Self.localDevServerBaseURL)
        }

        var payload: [String: Any] = [
            "hostClientId": clientId,
            "hostName": resolvedName,
            "isPlaying": initialPlaying,
            "positionSec": max(0, initialPosition)
        ]
        if let track = initialTrack,
           let encodedTrack = try? JSONEncoder().encode(track),
           let trackObj = try? JSONSerialization.jsonObject(with: encodedTrack) {
            payload["currentTrack"] = trackObj
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var lastError: Error = NSError(
            domain: "ListenTogether",
            code: -2,
            userInfo: [NSLocalizedDescriptionKey: "Jam server not reachable. Deploy mooziac-jam-worker or run `npx wrangler dev` locally."]
        )
        var createdResponse: JamCreateRoomResponse?

        for base in candidateBases {
            guard let url = URL(string: "\(base)/rooms") else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 4
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData

            do {
                let (data, response) = try await urlSession.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    continue
                }
                createdResponse = try JSONDecoder().decode(JamCreateRoomResponse.self, from: data)
                resolvedSessionBaseURL = base
                useEdgeIPForSession = false
                break
            } catch {
                lastError = error
                if base == Self.defaultServerBaseURL {
                    for edgeIP in Self.cloudflareEdgeIPs {
                        do {
                            let edgeData = try await Self.edgePostJSON(
                                edgeIP: edgeIP,
                                sniHost: Self.pagesPublicHost,
                                path: "/api/jam/rooms",
                                body: bodyData
                            )
                            createdResponse = try JSONDecoder().decode(JamCreateRoomResponse.self, from: edgeData)
                            resolvedSessionBaseURL = base
                            useEdgeIPForSession = true
                            break
                        } catch let edgeErr {
                            lastError = edgeErr
                        }
                    }
                    if createdResponse != nil { break }
                }
            }
        }

        guard let decoded = createdResponse else {
            throw lastError
        }
        let _ = primaryURL
        let code = decoded.code.uppercased()
        if let initialState = decoded.state {
            self.roomState = initialState.sanitizingVideoIDs()
        }
        enableAdBlockerForJamSession()
        roomEnteredTimestamp = CACurrentMediaTime()
        connectWebSocket(code: code, displayName: resolvedName, seedTrack: initialTrack, seedPos: initialPosition, seedPlaying: initialPlaying)
        return code
    }

    public func joinRoom(code rawInput: String, displayName: String? = nil) {
        guard let code = Self.extractRoomCode(from: rawInput) else {
            connectionState = .failed(message: "Invalid room code")
            notifyStateChanged()
            return
        }
        let resolvedName = cleanDisplayName(displayName)
        if let name = displayName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preferredDisplayName = resolvedName
        }
        capturePreJamPlayback()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let exists = await self.verifyRoomExists(code: code)
            guard exists else {
                self.connectionState = .failed(message: "Room not found")
                self.notifyStateChanged()
                return
            }
            self.enableAdBlockerForJamSession()
            self.roomEnteredTimestamp = CACurrentMediaTime()
            self.connectWebSocket(code: code, displayName: resolvedName, seedTrack: nil, seedPos: 0, seedPlaying: false)
        }
    }

    private func capturePreJamPlayback() {
        let nowPlaying = NowPlayingManager.shared
        let vid = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
        guard !vid.isEmpty, nowPlaying.engineMode == .online else {
            savedPreJamPlayback = nil
            return
        }
        savedPreJamPlayback = SavedPreJamPlayback(
            videoId: vid,
            title: nowPlaying.currentState.title,
            artist: nowPlaying.currentState.artist,
            artworkUrl: nowPlaying.currentState.artworkUrl,
            positionSec: max(0, nowPlaying.currentState.getAccurateTime()),
            wasPlaying: nowPlaying.currentState.isPlaying
        )
    }

    private func restorePreJamPlaybackIfNeeded() {
        guard let saved = savedPreJamPlayback else { return }
        savedPreJamPlayback = nil
        let nowPlaying = NowPlayingManager.shared
        let currentVid = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
        guard currentVid != saved.videoId else { return }
        nowPlaying.playOnlineVideoId(
            saved.videoId,
            title: saved.title,
            artist: saved.artist,
            artworkUrl: saved.artworkUrl,
            autoplay: saved.wasPlaying
        )
        if saved.positionSec > 1.0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                nowPlaying.seek(to: saved.positionSec)
            }
        }
    }

    public func leaveRoom() {
        let wasHost = isHost
        isIntentionalDisconnect = true
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pingTimer?.invalidate()
        pingTimer = nil
        driftTimer?.invalidate()
        driftTimer = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        nwWebSocket?.cancel()
        nwWebSocket = nil
        nwEdgeReady = false
        pendingEdgeSends.removeAll()
        useEdgeIPForSession = false
        activeRoomCode = nil
        resolvedSessionBaseURL = nil
        roomState = nil
        pendingTrackLoadVideoId = nil
        pendingInitialSeekTimestamp = nil
        lastAppliedTrackVideoId = nil
        lastPublishedTrackVideoId = nil
        lastPublishedTrackTime = 0.0
        lastPassiveTrackEndTime = 0.0
        pendingTrackPublishWorkItem?.cancel()
        pendingTrackPublishWorkItem = nil
        roomEnteredTimestamp = 0.0
        wasShowingAdInRoom = false
        fallbackTrackVideoIds.removeAll()
        failedTrackFallbackAttempts.removeAll()
        unavailableRoomVideoIds.removeAll()
        restoreAdBlockerAfterJamSession()
        bestPingRTTMs = .greatestFiniteMagnitude
        clockOffsetMs = 0
        connectionState = .idle
        let shouldRestore = !wasHost
        notifyStateChanged()
        if shouldRestore {
            restorePreJamPlaybackIfNeeded()
        } else {
            savedPreJamPlayback = nil
        }
    }

    private func enableAdBlockerForJamSession() {
        if adBlockPreviousValueBeforeJam == nil {
            adBlockPreviousValueBeforeJam = YouTubeSettings.shared.isAdBlockEnabled
        }
        if !YouTubeSettings.shared.isAdBlockEnabled {
            YouTubeSettings.shared.isAdBlockEnabled = true
            if #available(macOS 15.4, *) {
                Task { @MainActor in
                    await WebExtensionManager.shared.setAdBlockExtensionsEnabled(true)
                }
            }
        }
    }

    private func restoreAdBlockerAfterJamSession() {
        guard let prev = adBlockPreviousValueBeforeJam else { return }
        adBlockPreviousValueBeforeJam = nil
        if YouTubeSettings.shared.isAdBlockEnabled != prev {
            YouTubeSettings.shared.isAdBlockEnabled = prev
            if #available(macOS 15.4, *) {
                Task { @MainActor in
                    await WebExtensionManager.shared.setAdBlockExtensionsEnabled(prev)
                }
            }
        }
    }

    public func handleAdStateTransition(isAd: Bool) {
        guard isInRoom else {
            wasShowingAdInRoom = false
            return
        }
        if isAd {
            wasShowingAdInRoom = true
        } else if wasShowingAdInRoom {
            wasShowingAdInRoom = false
            if let state = roomState {
                syncPositionAndPlayState(to: state, allowSeek: true)
            }
        }
    }

    private var currentSharerDisplayName: String? {
        if let liveName = roomState?.participants.first(where: { $0.clientId == clientId })?.displayName,
           let clean = Self.sanitizeInviteName(liveName) {
            return clean
        }
        return Self.sanitizeInviteName(preferredDisplayName)
    }

    private func appendingSharerQuery(_ rawURL: String, sharedBy: String?) -> String {
        guard let name = Self.sanitizeInviteName(sharedBy ?? currentSharerDisplayName),
              var comps = URLComponents(string: rawURL) else {
            return rawURL
        }
        comps.queryItems = [URLQueryItem(name: "by", value: name)]
        return comps.string ?? rawURL
    }

    public func inviteDeepLink(for code: String? = nil, sharedBy: String? = nil) -> String? {
        guard let code = code ?? activeRoomCode ?? roomState?.code, !code.isEmpty else { return nil }
        return appendingSharerQuery("mooziac://jam/\(code)", sharedBy: sharedBy)
    }

    public func inviteWebURL(for code: String? = nil, sharedBy: String? = nil) -> String? {
        guard let code = code ?? activeRoomCode ?? roomState?.code, !code.isEmpty else { return nil }
        let base = (resolvedSessionBaseURL ?? serverBaseURL).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rawURL: String
        if base == Self.defaultServerBaseURL {
            rawURL = "\(Self.publicInviteRootURL)/\(code)"
        } else if base.hasSuffix("/api/jam") {
            let root = String(base.dropLast("/api/jam".count))
            rawURL = "\(root)/\(code)"
        } else {
            rawURL = "\(base)/jam/\(code)"
        }
        return appendingSharerQuery(rawURL, sharedBy: sharedBy)
    }

    // MARK: - Outbound Collaborative Actions

    public func publishLocalTrackChange(videoId: String, title: String, artist: String, artworkUrl: String, duration: Double, positionSec: Double = 0, isPlaying: Bool = true) {
        guard isInRoom, !isSuppressingOutbound, !isGuestControlLocked else { return }
        guard !videoId.isEmpty else { return }
        lastPublishedTrackVideoId = videoId
        lastPublishedTrackTime = CACurrentMediaTime()
        lastAppliedTrackVideoId = videoId

        pendingTrackPublishWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingTrackPublishWorkItem = nil
            guard self.isInRoom, !self.isSuppressingOutbound else { return }
            let nowPlaying = NowPlayingManager.shared
            let activeVid = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
            guard activeVid.isEmpty || activeVid == videoId else { return }

            let liveTitle = nowPlaying.currentState.title.isEmpty || nowPlaying.currentState.title == "Not Playing"
                ? title : nowPlaying.currentState.title
            let liveArtist = nowPlaying.currentState.artist.isEmpty ? artist : nowPlaying.currentState.artist
            let liveArtwork = nowPlaying.currentState.artworkUrl.isEmpty ? artworkUrl : nowPlaying.currentState.artworkUrl
            let liveDuration = nowPlaying.currentState.duration > 0 ? nowPlaying.currentState.duration : duration
            let livePlaying = isPlaying || nowPlaying.currentState.isPlaying

            let track = JamTrackInfo(
                videoId: videoId,
                title: liveTitle,
                artist: liveArtist,
                artworkUrl: liveArtwork,
                duration: max(0, liveDuration),
                addedBy: self.preferredDisplayName
            )
            self.sendJSON([
                "type": "setTrack",
                "clientId": self.clientId,
                "displayName": self.preferredDisplayName,
                "track": self.trackDictionary(track),
                "positionSec": max(0, nowPlaying.currentState.getAccurateTime()),
                "isPlaying": livePlaying
            ])
        }
        pendingTrackPublishWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    public func publishPlay(at position: Double? = nil) {
        guard isInRoom, !isSuppressingOutbound, !isGuestControlLocked else { return }
        var body: [String: Any] = [
            "type": "play",
            "clientId": clientId,
            "displayName": preferredDisplayName
        ]
        if let position, position.isFinite {
            body["positionSec"] = max(0, position)
        }
        sendJSON(body)
    }

    public func publishPause(at position: Double? = nil) {
        guard isInRoom, !isSuppressingOutbound, !isGuestControlLocked else { return }
        var body: [String: Any] = [
            "type": "pause",
            "clientId": clientId,
            "displayName": preferredDisplayName
        ]
        if let position, position.isFinite {
            body["positionSec"] = max(0, position)
        }
        sendJSON(body)
    }

    public func publishSeek(to position: Double) {
        guard isInRoom, !isSuppressingOutbound, !isGuestControlLocked, position.isFinite else { return }
        sendJSON([
            "type": "seek",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "positionSec": max(0, position)
        ])
    }

    public func enqueueTrack(_ track: JamTrackInfo, playNext: Bool = false) {
        guard isInRoom else { return }
        sendJSON([
            "type": "enqueue",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "track": trackDictionary(track),
            "playNext": playNext
        ])
    }

    public func removeQueuedTrack(index: Int, videoId: String = "") {
        guard isInRoom else { return }
        sendJSON([
            "type": "removeFromQueue",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "index": index,
            "videoId": videoId
        ])
    }

    public func reorderQueuedTrack(from fromIndex: Int, to toIndex: Int) {
        guard isInRoom else { return }
        sendJSON([
            "type": "reorderQueue",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "fromIndex": fromIndex,
            "toIndex": toIndex
        ])
    }

    public func setQueueOnly(_ queueOnly: Bool) {
        guard isInRoom, isHost else { return }
        sendJSON([
            "type": "setQueueOnly",
            "clientId": clientId,
            "queueOnly": queueOnly
        ])
    }

    public func toggleVoteSkip() {
        guard isInRoom else { return }
        sendJSON([
            "type": "voteSkip",
            "clientId": clientId,
            "displayName": preferredDisplayName
        ])
    }

    public func sendReaction(emoji: String, kind: String = "emoji") {
        guard isInRoom else { return }
        sendJSON([
            "type": "reaction",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "emoji": emoji,
            "kind": kind
        ])
    }

    public func setRoomLocked(_ locked: Bool) {
        guard isInRoom else { return }
        sendJSON([
            "type": "setLocked",
            "clientId": clientId,
            "isLocked": locked
        ])
    }

    public func approveJoin(clientId targetId: String) {
        guard isInRoom else { return }
        sendJSON([
            "type": "approve",
            "clientId": clientId,
            "targetClientId": targetId
        ])
    }

    public func denyJoin(clientId targetId: String) {
        guard isInRoom else { return }
        sendJSON([
            "type": "deny",
            "clientId": clientId,
            "targetClientId": targetId
        ])
    }

    public func kickParticipant(clientId targetId: String) {
        guard isInRoom else { return }
        sendJSON([
            "type": "kick",
            "clientId": clientId,
            "targetClientId": targetId
        ])
    }

    public func playQueuedTrack(at index: Int) {
        guard isInRoom else { return }
        sendJSON([
            "type": "playQueueIndex",
            "clientId": clientId,
            "displayName": preferredDisplayName,
            "index": index
        ])
    }

    public func skipToNextInRoom() -> Bool {
        guard isInRoom, !isGuestControlLocked, let queue = roomState?.queue, !queue.isEmpty else { return false }
        sendJSON([
            "type": "skipNext",
            "clientId": clientId,
            "displayName": preferredDisplayName
        ])
        return true
    }

    public func skipToPreviousInRoom() -> Bool {
        guard isInRoom, !isGuestControlLocked else { return false }
        sendJSON([
            "type": "skipPrevious",
            "clientId": clientId,
            "displayName": preferredDisplayName
        ])
        return true
    }

    public func forceResyncNow() {
        guard isInRoom else { return }
        sendPing()
        NowPlayingManager.shared.switchToOnlineMode()
        guard let state = roomState, let track = state.currentTrack, !track.videoId.isEmpty else { return }

        pendingTrackPublishWorkItem?.cancel()
        pendingTrackPublishWorkItem = nil
        lastPublishedTrackVideoId = nil

        let nowPlaying = NowPlayingManager.shared
        let expectedVid = expectedLocalVideoId(for: track.videoId)
        let localVideoId = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
        if localVideoId != expectedVid {
            lastAppliedTrackVideoId = expectedVid
            pendingTrackLoadVideoId = expectedVid
            pendingInitialSeekTimestamp = CACurrentMediaTime()
            runWithOutboundSuppression(duration: 2.2) {
                PlaylistManager.shared.clearActiveContext()
                nowPlaying.playOnlineVideoId(
                    expectedVid,
                    title: track.title,
                    artist: track.artist,
                    artworkUrl: track.artworkUrl,
                    autoplay: state.isPlaying
                )
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.pendingTrackLoadVideoId == expectedVid,
                      let latest = self.roomState,
                      latest.currentTrack?.videoId == track.videoId else { return }
                self.pendingTrackLoadVideoId = nil
                self.syncPositionAndPlayState(to: latest, allowSeek: true, driftThreshold: 0.25)
            }
        } else {
            syncPositionAndPlayState(to: state, allowSeek: true, driftThreshold: 0.25)
        }
    }

    public func playAndPublishLocalTrackInRoom(_ track: LocalTrack, fallbackQueue: [LocalTrack]) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let resolved = await self.resolveTrackForRoom(
                title: track.title,
                artist: track.artist,
                videoId: track.ytVideoId,
                artworkUrl: "",
                duration: track.duration
            )
            if let resolved {
                self.lastPublishedTrackVideoId = resolved.videoId
                self.lastPublishedTrackTime = CACurrentMediaTime()
                self.lastAppliedTrackVideoId = resolved.videoId
                self.runWithOutboundSuppression(duration: 2.2) {
                    NowPlayingManager.shared.playOnlineVideoId(
                        resolved.videoId,
                        title: resolved.title,
                        artist: resolved.artist,
                        artworkUrl: resolved.artworkUrl,
                        autoplay: true
                    )
                }
                self.sendJSON([
                    "type": "setTrack",
                    "clientId": self.clientId,
                    "displayName": self.preferredDisplayName,
                    "track": self.trackDictionary(resolved),
                    "positionSec": 0,
                    "isPlaying": true
                ])
            } else {
                NowPlayingManager.shared.playOfflineTrackDirect(track, in: fallbackQueue)
            }
        }
    }

    public func shouldPublishTrackForRoom(videoId: String) -> Bool {
        guard isInRoom, !isSuppressingOutbound, !isGuestControlLocked, !videoId.isEmpty else { return false }
        if pendingTrackLoadVideoId == videoId { return false }
        if !isHost && lastPassiveTrackEndTime > 0 && (CACurrentMediaTime() - lastPassiveTrackEndTime < 6.0) {
            return false
        }
        if let roomId = roomState?.currentTrack?.videoId, fallbackTrackVideoIds[roomId] == videoId {
            return false
        }
        if lastPublishedTrackVideoId == videoId && (CACurrentMediaTime() - lastPublishedTrackTime < 4.0) {
            return false
        }
        return roomState?.currentTrack?.videoId != videoId
    }

    public func expectedLocalVideoId(for roomVideoId: String) -> String {
        fallbackTrackVideoIds[roomVideoId] ?? roomVideoId
    }

    public func handlePlaybackFailure(videoId failingVideoId: String, code: Int, reason: String) {
        guard isInRoom, let state = roomState, let roomTrack = state.currentTrack, !roomTrack.videoId.isEmpty else {
            return
        }
        let roomVid = roomTrack.videoId
        guard !failingVideoId.isEmpty else { return }

        if let activeFallback = fallbackTrackVideoIds[roomVid], failingVideoId == activeFallback {
            fallbackTrackVideoIds.removeValue(forKey: roomVid)
            unavailableRoomVideoIds.insert(roomVid)
            postToast(message: "⚠️ Song not available in your region — tap Skip or wait for next track", isWarning: true)
            return
        }

        guard failingVideoId == roomVid else { return }
        if unavailableRoomVideoIds.contains(roomVid) || failedTrackFallbackAttempts.contains(roomVid) {
            return
        }
        failedTrackFallbackAttempts.insert(roomVid)
        Log.playback.warning("ListenTogether track \(roomVid) failed (code \(code): \(reason)) — searching regional alternate")

        Task { @MainActor [weak self] in
            guard let self else { return }
            let alternate = await self.searchPlayableAlternate(for: roomTrack)
            guard self.isInRoom,
                  let latestState = self.roomState,
                  latestState.currentTrack?.videoId == roomVid else {
                return
            }
            if let alt = alternate {
                self.fallbackTrackVideoIds[roomVid] = alt.videoId
                self.lastAppliedTrackVideoId = alt.videoId
                self.pendingTrackLoadVideoId = alt.videoId
                self.pendingInitialSeekTimestamp = CACurrentMediaTime()
                self.runWithOutboundSuppression(duration: 2.5) {
                    PlaylistManager.shared.clearActiveContext()
                    NowPlayingManager.shared.playOnlineVideoId(
                        alt.videoId,
                        title: roomTrack.title,
                        artist: roomTrack.artist,
                        artworkUrl: roomTrack.artworkUrl,
                        autoplay: latestState.isPlaying
                    )
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self,
                          self.pendingTrackLoadVideoId == alt.videoId,
                          let currentLatest = self.roomState,
                          currentLatest.currentTrack?.videoId == roomVid else { return }
                    self.pendingTrackLoadVideoId = nil
                    self.syncPositionAndPlayState(to: currentLatest, allowSeek: true)
                }
                self.postToast(message: "🌍 Switched to playable copy in your region", isWarning: false)
            } else {
                self.unavailableRoomVideoIds.insert(roomVid)
                self.postToast(message: "⚠️ Song not available in your region — tap Skip or wait for next track", isWarning: true)
            }
        }
    }

    private func postToast(message: String, isWarning: Bool) {
        NotificationCenter.default.post(
            name: Self.toastNotification,
            object: nil,
            userInfo: ["message": message, "isWarning": isWarning]
        )
    }

    private func parseDurationSeconds(_ raw: String) -> Double {
        let parts = raw.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 2 { return parts[0] * 60.0 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600.0 + parts[1] * 60.0 + parts[2] }
        return 0.0
    }

    private func searchPlayableAlternate(for roomTrack: JamTrackInfo) async -> YTMClient.Track? {
        let query = (roomTrack.artist.isEmpty ? roomTrack.title : "\(roomTrack.title) \(roomTrack.artist)")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        let songResults = await searchTracksList(query: query, filter: .songs)
        if let picked = pickClosestAlternate(from: songResults, excluding: roomTrack.videoId, targetDuration: roomTrack.duration, targetTitle: roomTrack.title) {
            return picked
        }
        let videoResults = await searchTracksList(query: query, filter: .videos)
        return pickClosestAlternate(from: videoResults, excluding: roomTrack.videoId, targetDuration: roomTrack.duration, targetTitle: roomTrack.title)
    }

    private func pickClosestAlternate(from candidates: [YTMClient.Track], excluding blockedId: String, targetDuration: Double, targetTitle: String) -> YTMClient.Track? {
        let filtered = candidates.filter { !$0.videoId.isEmpty && $0.videoId != blockedId }
        guard !filtered.isEmpty else { return nil }

        let targetWords = Set(targetTitle.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 })
        let titleMatched = filtered.filter { cand in
            if targetWords.isEmpty { return true }
            let candLower = cand.title.lowercased()
            return targetWords.contains(where: { candLower.contains($0) })
        }
        let pool = titleMatched.isEmpty ? filtered : titleMatched
        if targetDuration > 10.0 {
            let durationScored = pool.compactMap { cand -> (track: YTMClient.Track, diff: Double)? in
                let d = parseDurationSeconds(cand.duration)
                guard d > 0 else { return nil }
                return (cand, abs(d - targetDuration))
            }.sorted { $0.diff < $1.diff }
            if let best = durationScored.first, best.diff <= 10.0 {
                return best.track
            }
        }
        return pool.first
    }

    private func searchTracksList(query: String, filter: YTMClient.SearchFilter) async -> [YTMClient.Track] {
        await withCheckedContinuation { continuation in
            YTMClient.shared.searchTracks(query: query, filter: filter, limit: 8) { result in
                if case .success(let tracks) = result {
                    continuation.resume(returning: tracks)
                } else {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    /// Called by `ObserverBridge` after `playOnlineVideoId` finishes loading in WebKit so we align start position & play state.
    public func handleOnlineTrackLoaded(videoId: String) {
        guard isInRoom, !videoId.isEmpty else { return }
        if pendingTrackLoadVideoId == videoId, let state = roomState {
            pendingTrackLoadVideoId = nil
            pendingInitialSeekTimestamp = nil
            syncPositionAndPlayState(to: state, allowSeek: true)
        }
    }

    // MARK: - WebSocket Internals

    private func connectWebSocket(
        code: String,
        displayName: String,
        seedTrack: JamTrackInfo?,
        seedPos: Double,
        seedPlaying: Bool
    ) {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pingTimer?.invalidate()
        driftTimer?.invalidate()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        nwWebSocket?.cancel()
        nwWebSocket = nil
        nwEdgeReady = false
        pendingEdgeSends.removeAll()

        isIntentionalDisconnect = false
        activeRoomCode = code
        reconnectAttempt = 0
        connectionState = .connecting(code: code)
        notifyStateChanged()

        if useEdgeIPForSession && (resolvedSessionBaseURL ?? serverBaseURL) == Self.defaultServerBaseURL {
            connectEdgeWebSocket(code: code, displayName: displayName, seedTrack: seedTrack, seedPos: seedPos, seedPlaying: seedPlaying, edgeIPIndex: 0)
            return
        }

        guard let wsURL = makeWebSocketURL(code: code, displayName: displayName) else {
            connectionState = .failed(message: "Invalid WebSocket URL")
            notifyStateChanged()
            return
        }

        let task = urlSession.webSocketTask(with: wsURL)
        self.webSocketTask = task
        task.resume()

        sendPing()
        sendHello(displayName: displayName, seedTrack: seedTrack, seedPos: seedPos, seedPlaying: seedPlaying)

        startTimers()
        receiveNextMessage(for: task, code: code, displayName: displayName)
    }

    private func sendHello(displayName: String, seedTrack: JamTrackInfo?, seedPos: Double, seedPlaying: Bool) {
        var hello: [String: Any] = [
            "type": "hello",
            "clientId": clientId,
            "displayName": displayName,
            "positionSec": max(0, seedPos),
            "isPlaying": seedPlaying
        ]
        if let seedTrack {
            hello["initialTrack"] = trackDictionary(seedTrack)
        }
        sendJSON(hello)
    }

    private func connectEdgeWebSocket(
        code: String,
        displayName: String,
        seedTrack: JamTrackInfo?,
        seedPos: Double,
        seedPlaying: Bool,
        edgeIPIndex: Int
    ) {
        guard edgeIPIndex < Self.cloudflareEdgeIPs.count else {
            if serverBaseURL == Self.defaultServerBaseURL {
                useEdgeIPForSession = false
                resolvedSessionBaseURL = Self.localDevServerBaseURL
                connectWebSocket(code: code, displayName: displayName, seedTrack: seedTrack, seedPos: seedPos, seedPlaying: seedPlaying)
                return
            }
            scheduleReconnect(code: code, displayName: displayName)
            return
        }

        let ip = Self.cloudflareEdgeIPs[edgeIPIndex]
        var comps = URLComponents()
        comps.scheme = "wss"
        comps.host = ip
        comps.port = 443
        comps.path = "/api/jam/ws/\(code)"
        comps.queryItems = [
            URLQueryItem(name: "clientId", value: clientId),
            URLQueryItem(name: "name", value: displayName)
        ]
        guard let url = comps.url else {
            connectionState = .failed(message: "Invalid WebSocket URL")
            notifyStateChanged()
            return
        }

        let tlsOpts = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tlsOpts.securityProtocolOptions, Self.pagesPublicHost)
        let wsOpts = NWProtocolWebSocket.Options()
        wsOpts.autoReplyPing = true
        wsOpts.setAdditionalHeaders([("Host", Self.pagesPublicHost)])
        let params = NWParameters(tls: tlsOpts)
        params.defaultProtocolStack.applicationProtocols.insert(wsOpts, at: 0)

        let conn = NWConnection(to: .url(url), using: params)
        self.nwWebSocket = conn
        self.nwEdgeReady = false
        self.pendingEdgeSends.removeAll()

        sendPing()
        sendHello(displayName: displayName, seedTrack: seedTrack, seedPos: seedPos, seedPlaying: seedPlaying)

        conn.stateUpdateHandler = { [weak self] st in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.nwWebSocket === conn, !self.isIntentionalDisconnect else { return }
                switch st {
                case .ready:
                    self.nwEdgeReady = true
                    let queued = self.pendingEdgeSends
                    self.pendingEdgeSends.removeAll()
                    for text in queued {
                        self.sendEdgeText(text, on: conn)
                    }
                    self.startTimers()
                    self.receiveNextEdgeMessage(for: conn, code: code, displayName: displayName)
                case .failed(let err):
                    Log.playback.warning("ListenTogether edge socket error: \(err.localizedDescription)")
                    self.nwEdgeReady = false
                    if !self.connectionState.isConnected {
                        self.connectEdgeWebSocket(code: code, displayName: displayName, seedTrack: seedTrack, seedPos: seedPos, seedPlaying: seedPlaying, edgeIPIndex: edgeIPIndex + 1)
                    } else {
                        self.scheduleReconnect(code: code, displayName: displayName)
                    }
                case .cancelled:
                    self.nwEdgeReady = false
                default:
                    break
                }
            }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    private func receiveNextEdgeMessage(for conn: NWConnection, code: String, displayName: String) {
        conn.receiveMessage { [weak self] data, context, _, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.nwWebSocket === conn, !self.isIntentionalDisconnect else { return }
                if let error {
                    Log.playback.warning("ListenTogether edge receive error: \(error.localizedDescription)")
                    self.scheduleReconnect(code: code, displayName: displayName)
                    return
                }
                if let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata,
                   meta.opcode == .close {
                    self.scheduleReconnect(code: code, displayName: displayName)
                    return
                }
                if let data, !data.isEmpty, let text = String(data: data, encoding: .utf8) {
                    self.reconnectAttempt = 0
                    if !self.connectionState.isConnected {
                        self.connectionState = .connected(code: code)
                        self.notifyStateChanged()
                    }
                    self.handleIncomingText(text)
                }
                self.receiveNextEdgeMessage(for: conn, code: code, displayName: displayName)
            }
        }
    }

    private func makeWebSocketURL(code: String, displayName: String) -> URL? {
        var base = resolvedSessionBaseURL ?? serverBaseURL
        if base.hasPrefix("https://") {
            base = "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            base = "ws://" + base.dropFirst("http://".count)
        }
        var comps = URLComponents(string: "\(base)/ws/\(code)")
        comps?.queryItems = [
            URLQueryItem(name: "clientId", value: clientId),
            URLQueryItem(name: "name", value: displayName)
        ]
        return comps?.url
    }

    private func receiveNextMessage(for task: URLSessionWebSocketTask, code: String, displayName: String) {
        task.receive { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    self.reconnectAttempt = 0
                    if !self.connectionState.isConnected {
                        self.connectionState = .connected(code: code)
                        self.notifyStateChanged()
                    }
                    switch message {
                    case .string(let text):
                        self.handleIncomingText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleIncomingText(text)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveNextMessage(for: task, code: code, displayName: displayName)

                case .failure(let error):
                    guard !self.isIntentionalDisconnect else { return }
                    Log.playback.warning("ListenTogether socket error: \(error.localizedDescription)")
                    if (self.resolvedSessionBaseURL == nil || self.resolvedSessionBaseURL == Self.defaultServerBaseURL),
                       self.serverBaseURL == Self.defaultServerBaseURL {
                        if !self.useEdgeIPForSession {
                            self.useEdgeIPForSession = true
                            self.connectWebSocket(code: code, displayName: displayName, seedTrack: nil, seedPos: 0, seedPlaying: false)
                            return
                        }
                        self.useEdgeIPForSession = false
                        self.resolvedSessionBaseURL = Self.localDevServerBaseURL
                        self.connectWebSocket(code: code, displayName: displayName, seedTrack: nil, seedPos: 0, seedPlaying: false)
                        return
                    }
                    self.scheduleReconnect(code: code, displayName: displayName)
                }
            }
        }
    }

    private func scheduleReconnect(code: String, displayName: String) {
        guard !isIntentionalDisconnect, activeRoomCode == code else { return }
        reconnectWorkItem?.cancel()
        reconnectAttempt += 1
        connectionState = .reconnecting(code: code)
        notifyStateChanged()

        let delay = min(15.0, pow(2.0, Double(min(reconnectAttempt - 1, 4))))
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isIntentionalDisconnect, self.activeRoomCode == code else { return }
            self.connectWebSocket(code: code, displayName: displayName, seedTrack: nil, seedPos: 0, seedPlaying: false)
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func startTimers() {
        pingTimer?.invalidate()
        let pTimer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            self?.sendPing()
        }
        RunLoop.main.add(pTimer, forMode: .common)
        pingTimer = pTimer

        driftTimer?.invalidate()
        let dTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.performDriftCheck()
        }
        RunLoop.main.add(dTimer, forMode: .common)
        driftTimer = dTimer
    }

    private func sendPing() {
        let t0 = Date().timeIntervalSince1970 * 1000.0
        sendJSON(["type": "ping", "t0": t0])
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(JamServerEnvelope.self, from: data) else {
            return
        }

        switch envelope.type {
        case "pong":
            if let t0 = envelope.t0, let serverNowMs = envelope.serverNowMs {
                let nowMs = Date().timeIntervalSince1970 * 1000.0
                let rtt = max(0.0, nowMs - t0)
                if rtt <= bestPingRTTMs * 1.35 || bestPingRTTMs == .greatestFiniteMagnitude {
                    bestPingRTTMs = min(bestPingRTTMs, rtt)
                    clockOffsetMs = serverNowMs - (t0 + rtt / 2.0)
                }
            }

        case "roomState":
            guard let incoming = envelope.state?.sanitizingVideoIDs() else { return }
            guard Self.shouldAcceptSnapshot(incoming, current: roomState) else { return }
            let previousState = roomState
            roomState = incoming
            if !incoming.code.isEmpty {
                connectionState = .connected(code: incoming.code)
            }
            let participantsOnlyUpdate = (previousState != nil
                && previousState?.code == incoming.code
                && previousState?.version == incoming.version)
            if !participantsOnlyUpdate {
                applyIncomingPlaybackState(incoming, previous: previousState)
            }
            notifyStateChanged()

        case "peerCommand":
            guard let cmd = envelope.command, envelope.fromClientId != clientId else { return }
            if cmd == "next" {
                NowPlayingManager.shared.nextTrackFromJamPeerCommand()
            } else if cmd == "previous" {
                NowPlayingManager.shared.previousTrackFromJamPeerCommand()
            }

        case "pending":
            if let activeCode = connectionState.activeCode {
                connectionState = .connecting(code: activeCode)
                notifyStateChanged()
            }

        case "reaction":
            let emoji = envelope.emoji ?? "❤️"
            let kind = envelope.kind ?? "emoji"
            let fromName = envelope.fromName ?? "Listener"
            NotificationCenter.default.post(
                name: Self.reactionReceivedNotification,
                object: nil,
                userInfo: ["emoji": emoji, "kind": kind, "fromName": fromName]
            )

        case "kicked":
            let reason = envelope.reason ?? "Removed from room"
            leaveRoom()
            connectionState = .failed(message: reason)
            notifyStateChanged()

        default:
            break
        }
    }

    private func applyIncomingPlaybackState(_ incoming: JamRoomState, previous: JamRoomState?) {
        guard let targetTrack = incoming.currentTrack, !targetTrack.videoId.isEmpty else { return }

        let nowPlaying = NowPlayingManager.shared
        if unavailableRoomVideoIds.contains(targetTrack.videoId) {
            return
        }
        let expectedVid = expectedLocalVideoId(for: targetTrack.videoId)
        let localVideoId = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
        let justPublishedLocally = (lastPublishedTrackVideoId == targetTrack.videoId)
            && (CACurrentMediaTime() - lastPublishedTrackTime < 3.5)
        let pendingLocalSkip = (pendingTrackPublishWorkItem != nil) || ((CACurrentMediaTime() - nowPlaying.lastOptimisticSkipTime) < 1.5)
        let trackChanged = (localVideoId != expectedVid) && !justPublishedLocally && !pendingLocalSkip

        if trackChanged {
            pendingTrackPublishWorkItem?.cancel()
            pendingTrackPublishWorkItem = nil
            lastAppliedTrackVideoId = expectedVid
            pendingTrackLoadVideoId = expectedVid
            pendingInitialSeekTimestamp = CACurrentMediaTime()

            runWithOutboundSuppression(duration: 2.2) {
                PlaylistManager.shared.clearActiveContext()
                nowPlaying.evaluateJS("(function(){try{var v=document.querySelector('video');if(v)v.loop=false;var p=document.getElementById('movie_player')||document.querySelector('.html5-video-player');if(p&&typeof p.setLoop==='function')p.setLoop(false);}catch(e){}})();")
                nowPlaying.playOnlineVideoId(
                    expectedVid,
                    title: targetTrack.title,
                    artist: targetTrack.artist,
                    artworkUrl: targetTrack.artworkUrl,
                    autoplay: incoming.isPlaying
                )
            }

            // Safety net in case WebKit finishes resolving before ObserverBridge notices trackChanged
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.pendingTrackLoadVideoId == expectedVid,
                      let latest = self.roomState,
                      latest.currentTrack?.videoId == targetTrack.videoId else { return }
                self.pendingTrackLoadVideoId = nil
                self.syncPositionAndPlayState(to: latest, allowSeek: true)
            }
            return
        }

        lastAppliedTrackVideoId = expectedVid
        if justPublishedLocally && incoming.isPlaying == nowPlaying.currentState.isPlaying {
            // Local initiator is already playing/loading this exact track; skip redundant play/seek echo
            return
        }

        // Same track: apply play/pause/seek diffs if needed
        let playbackMutated = previous == nil
            || previous?.isPlaying != incoming.isPlaying
            || previous?.anchorPositionSec != incoming.anchorPositionSec
            || previous?.anchorServerMs != incoming.anchorServerMs
            || previous?.currentTrack?.videoId != targetTrack.videoId

        if playbackMutated {
            syncPositionAndPlayState(to: incoming, allowSeek: true)
        }
    }

    private func syncPositionAndPlayState(to state: JamRoomState, allowSeek: Bool, driftThreshold: Double = 0.70) {
        let nowPlaying = NowPlayingManager.shared
        guard nowPlaying.engineMode == .online else { return }

        let serverNowMs = (Date().timeIntervalSince1970 * 1000.0) + clockOffsetMs
        let expectedPos = Self.expectedPlaybackPosition(for: state, nowMs: serverNowMs)
        let localPos = nowPlaying.currentState.getAccurateTime()

        runWithOutboundSuppression(duration: 1.2) {
            if nowPlaying.currentState.isPlaying != state.isPlaying {
                nowPlaying.setRemotePlayState(isPlaying: state.isPlaying)
            }
            if allowSeek && abs(localPos - expectedPos) > driftThreshold {
                nowPlaying.seekRemote(to: expectedPos)
            }
        }
    }

    private func performDriftCheck() {
        guard isInRoom, let state = roomState, state.isPlaying, let track = state.currentTrack, !track.videoId.isEmpty else {
            return
        }
        let nowMedia = CACurrentMediaTime()
        if (nowMedia - roomEnteredTimestamp) < 3.5 {
            return
        }
        if let pendingTs = pendingInitialSeekTimestamp, nowMedia - pendingTs < 3.0 {
            return
        }
        let nowPlaying = NowPlayingManager.shared
        guard !nowPlaying.currentState.isAd else { return }
        if pendingTrackPublishWorkItem != nil || (nowMedia - nowPlaying.lastOptimisticSkipTime) < 3.0 {
            return
        }
        guard nowPlaying.engineMode == .online else { return }
        let localVid = nowPlaying.currentState.videoId.isEmpty ? nowPlaying.currentVideoId : nowPlaying.currentState.videoId
        let expectedVid = expectedLocalVideoId(for: track.videoId)
        if localVid != expectedVid {
            let justPublished = (lastPublishedTrackVideoId == localVid) && (nowMedia - lastPublishedTrackTime < 4.0)
            // Re-align if local YouTube autoplay drifted onto a different song than the room.
            if !justPublished && !unavailableRoomVideoIds.contains(track.videoId) && pendingTrackLoadVideoId == nil {
                lastAppliedTrackVideoId = expectedVid
                pendingTrackLoadVideoId = expectedVid
                pendingInitialSeekTimestamp = nowMedia
                runWithOutboundSuppression(duration: 2.2) {
                    PlaylistManager.shared.clearActiveContext()
                    nowPlaying.playOnlineVideoId(
                        expectedVid,
                        title: track.title,
                        artist: track.artist,
                        artworkUrl: track.artworkUrl,
                        autoplay: state.isPlaying
                    )
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, self.pendingTrackLoadVideoId == expectedVid,
                          let latest = self.roomState,
                          latest.currentTrack?.videoId == track.videoId else { return }
                    self.pendingTrackLoadVideoId = nil
                    self.syncPositionAndPlayState(to: latest, allowSeek: true)
                }
            }
            return
        }

        let serverNowMs = (Date().timeIntervalSince1970 * 1000.0) + clockOffsetMs
        let expectedPos = Self.expectedPlaybackPosition(for: state, nowMs: serverNowMs)
        let localPos = nowPlaying.currentState.getAccurateTime()

        if abs(localPos - expectedPos) > 1.80 {
            runWithOutboundSuppression(duration: 1.2) {
                nowPlaying.seekRemote(to: expectedPos)
            }
        }
    }

    private func resolveCurrentTrackForRoom(addedBy: String) async -> JamTrackInfo? {
        let nowPlaying = NowPlayingManager.shared
        if nowPlaying.engineMode == .offline, let local = NativeAudioPlayer.shared.currentTrack {
            if let ytId = local.ytVideoId, !ytId.isEmpty {
                return JamTrackInfo(
                    videoId: ytId,
                    title: local.title,
                    artist: local.artist,
                    artworkUrl: "",
                    duration: local.duration,
                    addedBy: addedBy
                )
            }
            let query = local.artist.isEmpty ? local.title : "\(local.title) \(local.artist)"
            if let matched = await searchBestOnlineTrack(query: query) {
                return JamTrackInfo(
                    videoId: matched.videoId,
                    title: matched.title,
                    artist: matched.artist,
                    artworkUrl: matched.artworkUrl,
                    duration: local.duration,
                    addedBy: addedBy
                )
            }
            return nil
        }

        let state = nowPlaying.currentState
        let vid = state.videoId.isEmpty ? nowPlaying.currentVideoId : state.videoId
        if !vid.isEmpty && !state.title.isEmpty && state.title != "Not Playing" {
            return JamTrackInfo(
                videoId: vid,
                title: state.title,
                artist: state.artist,
                artworkUrl: state.artworkUrl,
                duration: state.duration,
                addedBy: addedBy
            )
        }
        return nil
    }

    public func resolveTrackForRoom(title: String, artist: String, videoId: String?, artworkUrl: String = "", duration: Double = 0) async -> JamTrackInfo? {
        let addedBy = preferredDisplayName
        if let videoId, !videoId.isEmpty {
            return JamTrackInfo(videoId: videoId, title: title, artist: artist, artworkUrl: artworkUrl, duration: duration, addedBy: addedBy)
        }
        let query = artist.isEmpty ? title : "\(title) \(artist)"
        guard let matched = await searchBestOnlineTrack(query: query) else { return nil }
        return JamTrackInfo(
            videoId: matched.videoId,
            title: matched.title,
            artist: matched.artist,
            artworkUrl: matched.artworkUrl,
            duration: duration,
            addedBy: addedBy
        )
    }

    private func searchBestOnlineTrack(query: String) async -> YTMClient.Track? {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return await withCheckedContinuation { continuation in
            YTMClient.shared.searchTopTrack(query: clean, filter: .songs) { result in
                if case .success(let track) = result {
                    continuation.resume(returning: track)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func sendJSON(_ dictionary: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dictionary),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        if let conn = nwWebSocket {
            if nwEdgeReady {
                sendEdgeText(text, on: conn)
            } else {
                pendingEdgeSends.append(text)
            }
            return
        }
        guard let task = webSocketTask else { return }
        task.send(.string(text)) { error in
            if let error {
                Log.playback.debug("ListenTogether send error: \(error.localizedDescription)")
            }
        }
    }

    private func sendEdgeText(_ text: String, on conn: NWConnection) {
        guard let data = text.data(using: .utf8) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "jam-ws-text", metadata: [meta])
        conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { error in
            if let error {
                Log.playback.debug("ListenTogether edge send error: \(error.localizedDescription)")
            }
        })
    }

    // MARK: - Cloudflare Edge SNI Fallback Transport

    private struct JamRoomPreviewResponse: Decodable {
        let state: JamRoomState?
    }

    public func fetchRoomPreview(code: String) async -> JamRoomState? {
        guard let data = await fetchRoomStateData(code: code),
              let decoded = try? JSONDecoder().decode(JamRoomPreviewResponse.self, from: data) else {
            return nil
        }
        return decoded.state?.sanitizingVideoIDs()
    }

    private func verifyRoomExists(code: String) async -> Bool {
        await fetchRoomStateData(code: code) != nil
    }

    private func fetchRoomStateData(code: String) async -> Data? {
        let base = serverBaseURL
        let tryEdge: () async -> Data? = {
            guard base == Self.defaultServerBaseURL else { return nil }
            for edgeIP in Self.cloudflareEdgeIPs {
                do {
                    let data = try await Self.edgeHTTPRequest(
                        edgeIP: edgeIP,
                        sniHost: Self.pagesPublicHost,
                        method: "GET",
                        path: "/api/jam/rooms/\(code)",
                        body: nil
                    )
                    self.useEdgeIPForSession = true
                    self.resolvedSessionBaseURL = base
                    return data
                } catch let edgeErr as NSError where edgeErr.domain == "ListenTogether" && edgeErr.code == 404 {
                    return nil
                } catch {
                    continue
                }
            }
            return nil
        }

        if useEdgeIPForSession && base == Self.defaultServerBaseURL {
            return await tryEdge()
        }

        if let url = URL(string: "\(base)/rooms/\(code)") {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 2.5
            do {
                let (data, response) = try await urlSession.data(for: req)
                if let http = response as? HTTPURLResponse {
                    return (200...299).contains(http.statusCode) ? data : nil
                }
            } catch {
                return await tryEdge()
            }
        }
        return nil
    }

    private static func edgePostJSON(edgeIP: String, sniHost: String, path: String, body: Data) async throws -> Data {
        try await edgeHTTPRequest(edgeIP: edgeIP, sniHost: sniHost, method: "POST", path: path, body: body)
    }

    private static func edgeHTTPRequest(edgeIP: String, sniHost: String, method: String, path: String, body: Data?) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let tlsOpts = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(tlsOpts.securityProtocolOptions, sniHost)
            let params = NWParameters(tls: tlsOpts)
            let conn = NWConnection(to: .hostPort(host: NWEndpoint.Host(edgeIP), port: 443), using: params)

            let lock = NSLock()
            var finished = false
            let finish: (Result<Data, Error>) -> Void = { result in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                conn.cancel()
                continuation.resume(with: result)
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + 6.0) {
                finish(.failure(NSError(domain: "ListenTogether", code: -1001, userInfo: [NSLocalizedDescriptionKey: "Edge request timed out"])))
            }

            var reqText = "\(method) \(path) HTTP/1.1\r\n"
            reqText += "Host: \(sniHost)\r\n"
            reqText += "Accept: application/json\r\n"
            reqText += "Accept-Encoding: identity\r\n"
            if let body {
                reqText += "Content-Type: application/json\r\n"
                reqText += "Content-Length: \(body.count)\r\n"
            }
            reqText += "Connection: close\r\n\r\n"
            var tmpData = Data(reqText.utf8)
            if let body {
                tmpData.append(body)
            }
            let reqData = tmpData

            var responseBuffer = Data()
            func readLoop() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        responseBuffer.append(data)
                    }
                    if isComplete || error != nil {
                        if responseBuffer.isEmpty, let error {
                            finish(.failure(error))
                            return
                        }
                        do {
                            let parsed = try parseHTTP1Response(responseBuffer)
                            finish(.success(parsed))
                        } catch {
                            finish(.failure(error))
                        }
                        return
                    }
                    readLoop()
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: reqData, completion: .contentProcessed { sendErr in
                        if let sendErr {
                            finish(.failure(sendErr))
                        } else {
                            readLoop()
                        }
                    })
                case .failed(let err):
                    finish(.failure(err))
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
        }
    }

    private static func parseHTTP1Response(_ raw: Data) throws -> Data {
        guard let sepRange = raw.range(of: Data("\r\n\r\n".utf8)) else {
            throw NSError(domain: "ListenTogether", code: -1, userInfo: [NSLocalizedDescriptionKey: "Malformed HTTP response"])
        }
        let headerText = String(data: raw[..<sepRange.lowerBound], encoding: .utf8) ?? ""
        let statusLine = headerText.components(separatedBy: "\r\n").first ?? ""
        let statusCode = Int(statusLine.split(separator: " ").dropFirst().first ?? "0") ?? 0
        guard (200...299).contains(statusCode) else {
            throw NSError(domain: "ListenTogether", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "Jam HTTP error \(statusCode)"])
        }

        let bodyRaw = Data(raw[sepRange.upperBound...])
        if headerText.lowercased().contains("transfer-encoding: chunked") {
            return decodeChunkedHTTPBody(bodyRaw)
        }
        return bodyRaw
    }

    private static func decodeChunkedHTTPBody(_ data: Data) -> Data {
        var out = Data()
        var idx = data.startIndex
        let crlf = Data("\r\n".utf8)
        while idx < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: idx..<data.endIndex),
                  let sizeStr = String(data: data[idx..<lineEnd.lowerBound], encoding: .ascii)?
                    .split(separator: ";").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  let chunkLen = Int(sizeStr, radix: 16), chunkLen > 0 else {
                break
            }
            let chunkStart = lineEnd.upperBound
            let chunkEnd = data.index(chunkStart, offsetBy: min(chunkLen, data.distance(from: chunkStart, to: data.endIndex)))
            out.append(data[chunkStart..<chunkEnd])
            idx = chunkEnd
            if data[idx...].starts(with: crlf) {
                idx = data.index(idx, offsetBy: 2)
            }
        }
        return out.isEmpty ? data : out
    }

    private func trackDictionary(_ track: JamTrackInfo) -> [String: Any] {
        return [
            "videoId": track.videoId,
            "title": track.title,
            "artist": track.artist,
            "artworkUrl": track.artworkUrl,
            "duration": track.duration,
            "addedBy": track.addedBy
        ]
    }

    private func cleanDisplayName(_ input: String?) -> String {
        let clean = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.isEmpty ? preferredDisplayName : clean
    }

    private func notifyStateChanged() {
        NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: self)
    }
}
