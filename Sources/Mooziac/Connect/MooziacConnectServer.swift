import Foundation
import Network
import CryptoKit

/// Clean-room Mooziac Connect LAN server for macOS.
/// - Advertises Bonjour `_mooziac-connect._tcp` and UDP broadcast beacon (port 47829).
/// - Listens on TCP 47828 for length-prefixed AES-256-GCM frames (key = SHA-256("mooziac-connect-v1:" + pin)).
/// - Pushes live playback state and executes remote controls from paired Android devices.
public final class MooziacConnectServer {
    public static let shared = MooziacConnectServer()
    public static let controlPort: UInt16 = 47828
    public static let discoveryPort: UInt16 = 47829
    private static let nonceSize = 12
    private static let tagSize = 16

    public private(set) var isRunning = false
    public private(set) var pin: String = MooziacConnectServer.generatePin()
    public let deviceName: String = Host.current().localizedName ?? "Mac"
    public var onStatusChanged: (() -> Void)?

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var authenticated: Set<ObjectIdentifier> = []
    private var stateTimer: Timer?
    private var beaconTimer: Timer?
    private var udpSocket: Int32 = -1
    /// A handoff whose seek is still waiting for the new video to load (main thread only).
    private var pendingTransfer: (id: String, position: Double, play: Bool)?
    private let queue = DispatchQueue(label: "app.mooziac.connect", qos: .userInitiated)

    public var connectedCount: Int { authenticated.count }

    private init() {}

    public static func generatePin() -> String {
        String(Int.random(in: 100000...999999))
    }

    public func regeneratePin() {
        pin = Self.generatePin()
        disconnectAllClients()
        notifyStatus()
    }

    public func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    public func start() {
        guard !isRunning else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let port = NWEndpoint.Port(rawValue: Self.controlPort)!
            let listener = try NWListener(using: params, on: port)
            listener.service = NWListener.Service(name: deviceName, type: "_mooziac-connect._tcp")
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleNewConnection(conn)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                if case .ready = state {
                    self.isRunning = true
                    self.notifyStatus()
                } else if case .failed = state {
                    self.stop()
                }
            }
            listener.start(queue: queue)
            self.listener = listener
            self.isRunning = true
            setupUdpBeacon()
            startTimers()
            notifyStatus()
        } catch {
            stop()
        }
    }

    public func stop() {
        isRunning = false
        listener?.cancel()
        listener = nil
        disconnectAllClients()
        DispatchQueue.main.async {
            self.stateTimer?.invalidate()
            self.stateTimer = nil
            self.beaconTimer?.invalidate()
            self.beaconTimer = nil
        }
        if udpSocket >= 0 {
            close(udpSocket)
            udpSocket = -1
        }
        notifyStatus()
    }

    private func disconnectAllClients() {
        queue.async {
            for (_, conn) in self.connections { conn.cancel() }
            self.connections.removeAll()
            self.authenticated.removeAll()
        }
    }

    private func startTimers() {
        DispatchQueue.main.async {
            self.stateTimer?.invalidate()
            self.stateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.broadcastState()
            }
            self.beaconTimer?.invalidate()
            self.beaconTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.sendUdpBeacon()
            }
            self.sendUdpBeacon()
        }
    }

    private func setupUdpBeacon() {
        udpSocket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if udpSocket >= 0 {
            var yes: Int32 = 1
            setsockopt(udpSocket, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        }
    }

    private func sendUdpBeacon() {
        guard isRunning, udpSocket >= 0 else { return }
        let payload: [String: Any] = [
            "app": "mooziac-connect",
            "v": 1,
            "name": deviceName,
            "os": "macOS",
            "port": Int(Self.controlPort),
            "pin": pin
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.discoveryPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("255.255.255.255")
        data.withUnsafeBytes { ptr in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = sendto(udpSocket, ptr.baseAddress, data.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    public func localIPAddress() -> String {
        var address = "127.0.0.1"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let first = ifaddr {
            defer { freeifaddrs(ifaddr) }
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let current = ptr {
                if current.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                    let name = String(cString: current.pointee.ifa_name)
                    if name == "en0" || name == "en1" {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        getnameinfo(current.pointee.ifa_addr, socklen_t(current.pointee.ifa_addr.pointee.sa_len),
                                    &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                        address = String(cString: hostname)
                        if name == "en0" { break }
                    }
                }
                ptr = current.pointee.ifa_next
            }
        }
        return address
    }

    private func deriveKey() -> SymmetricKey {
        let hash = SHA256.hash(data: Data("mooziac-connect-v1:\(pin)".utf8))
        return SymmetricKey(data: hash)
    }

    private func encryptFrame(_ jsonObject: [String: Any]) -> Data? {
        guard let plaintext = try? JSONSerialization.data(withJSONObject: jsonObject) else { return nil }
        let key = deriveKey()
        guard let sealed = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealed.combined else { return nil }
        var len = UInt32(combined.count).bigEndian
        var frame = Data(bytes: &len, count: 4)
        frame.append(combined)
        return frame
    }

    private func decryptPayload(_ combined: Data) -> [String: Any]? {
        guard combined.count >= Self.nonceSize + Self.tagSize else { return nil }
        guard let box = try? AES.GCM.SealedBox(combined: combined),
              let plain = try? AES.GCM.open(box, using: deriveKey()),
              let obj = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func handleNewConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        connections[id] = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.readNextFrame(conn: conn, id: id)
            case .cancelled, .failed:
                self.connections.removeValue(forKey: id)
                if self.authenticated.remove(id) != nil {
                    self.notifyStatus()
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func readNextFrame(conn: NWConnection, id: ObjectIdentifier) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, isComplete, error in
            guard let self = self, let data = data, data.count == 4, error == nil, !isComplete else {
                conn.cancel()
                return
            }
            let len = Int(data.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            guard len >= Self.nonceSize + Self.tagSize, len <= 65536 else {
                conn.cancel()
                return
            }
            conn.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self] payload, _, _, err in
                guard let self = self, let payload = payload, payload.count == len, err == nil,
                      let obj = self.decryptPayload(payload) else {
                    conn.cancel()
                    return
                }
                if !self.authenticated.contains(id) {
                    self.authenticated.insert(id)
                    self.notifyStatus()
                    self.sendState(to: conn)
                }
                self.handleCommand(obj)
                self.readNextFrame(conn: conn, id: id)
            }
        }
    }

    private func handleCommand(_ obj: [String: Any]) {
        guard let action = obj["action"] as? String else { return }
        DispatchQueue.main.async {
            let np = NowPlayingManager.shared
            switch action {
            case "play":
                self.pendingTransfer?.play = true
                if !np.currentState.isPlaying { np.togglePlayPause() }
            case "pause":
                self.pendingTransfer?.play = false
                if np.currentState.isPlaying { np.togglePlayPause() }
            case "toggle":
                np.togglePlayPause()
            case "next":
                np.nextTrack()
            case "prev":
                np.previousTrack()
            case "seek":
                self.pendingTransfer = nil
                if let sec = (obj["value"] as? NSNumber)?.doubleValue {
                    np.seek(to: max(0, sec))
                }
            case "volume":
                if let vol = (obj["value"] as? NSNumber)?.doubleValue {
                    AppVolumeManager.shared.setEffectiveVolume(Float(max(0.0, min(1.0, vol))))
                }
            case "play_video":
                if let vid = obj["videoId"] as? String, !vid.isEmpty {
                    let title = obj["title"] as? String ?? ""
                    let artist = obj["artist"] as? String ?? ""
                    let artworkUrl = obj["artworkUrl"] as? String ?? ""
                    np.playOnlineVideoId(vid, title: title, artist: artist, artworkUrl: artworkUrl, autoplay: true)
                }
            case "transfer_playback":
                if let vid = obj["videoId"] as? String, !vid.isEmpty {
                    let title = obj["title"] as? String ?? ""
                    let artist = obj["artist"] as? String ?? ""
                    let artworkUrl = obj["artworkUrl"] as? String ?? ""
                    let shouldPlay = (obj["isPlaying"] as? Bool) ?? true
                    let posSec = ((obj["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
                    if let vol = (obj["volume"] as? NSNumber)?.doubleValue {
                        AppVolumeManager.shared.setEffectiveVolume(Float(max(0.0, min(1.0, vol))))
                    }
                    np.playOnlineVideoId(vid, title: title, artist: artist, artworkUrl: artworkUrl, autoplay: shouldPlay)
                    if posSec > 0.5 {
                        self.pendingTransfer = (vid, posSec, shouldPlay)
                        self.seekWhenLoaded(vid, attempt: 0)
                    } else {
                        self.pendingTransfer = nil
                    }
                }
            case "switch_source":
                if let sourceKey = obj["source"] as? String, !sourceKey.isEmpty {
                    BridgePlayerEngine.shared.switchStreamSource(sourceKey) { [weak self] _, _ in
                        self?.broadcastState()
                    }
                }
            default:
                break
            }
        }
    }

    /// Seeks once the transferred video is really loaded instead of after a fixed delay.
    private func seekWhenLoaded(_ videoId: String, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, let pending = self.pendingTransfer, pending.id == videoId else { return }
            let np = NowPlayingManager.shared
            let st = np.currentState
            guard st.videoId == videoId else {
                self.pendingTransfer = nil
                return
            }
            let loaded = attempt >= 3 && st.duration > pending.position && (st.isPlaying || !pending.play)
            if loaded || attempt >= 25 {
                np.seek(to: pending.position)
                if !pending.play { np.setRemotePlayState(isPlaying: false) }
                self.pendingTransfer = nil
            } else {
                self.seekWhenLoaded(videoId, attempt: attempt + 1)
            }
        }
    }

    private func broadcastState() {
        queue.async {
            guard !self.authenticated.isEmpty else { return }
            let conns = self.authenticated.compactMap { self.connections[$0] }
            guard !conns.isEmpty else { return }
            DispatchQueue.main.async {
                guard let frame = self.encryptFrame(self.buildStatePayload()) else { return }
                self.queue.async {
                    for conn in conns {
                        conn.send(content: frame, completion: .contentProcessed { _ in })
                    }
                }
            }
        }
    }

    private func sendState(to conn: NWConnection) {
        DispatchQueue.main.async {
            guard let frame = self.encryptFrame(self.buildStatePayload()) else { return }
            self.queue.async {
                conn.send(content: frame, completion: .contentProcessed { _ in })
            }
        }
    }

    private func buildStatePayload() -> [String: Any] {
        let st = NowPlayingManager.shared.currentState
        let stream = BridgePlayerEngine.shared.activeStream
        let addonsEnabled = AddonStreamProvider.shared.isEnabled
        let enabledAddons: [[String: Any]] = addonsEnabled
            ? AddonStreamProvider.shared.addons.filter { $0.enabled }.map { ["id": $0.id, "name": $0.name] }
            : []
        let effKbps = Int((stream?.actualKbps ?? 0) > 0 ? (stream?.actualKbps ?? 0).rounded() : Double(stream?.bitrateKbps ?? 0))
        var payload: [String: Any] = [
            "type": "state",
            "name": deviceName,
            "os": "macOS",
            "title": st.title,
            "artist": st.artist,
            "artworkUrl": st.artworkUrl,
            "videoId": st.videoId,
            "isPlaying": st.isPlaying,
            "positionMs": Int64(max(0, st.currentTime * 1000)),
            "durationMs": Int64(max(0, st.duration * 1000)),
            "volume": Double(max(0.0, min(1.0, AppVolumeManager.shared.getEffectiveVolume()))),
            "addons": enabledAddons,
            "addonsEnabled": addonsEnabled,
            "jioSaavnEnabled": StreamBridgeResolver.shared.isJioSaavnEnabled,
            "routingMode": StreamBridgeResolver.shared.routingMode.rawValue,
            "activeSource": stream?.activeSourceDisplayName ?? "",
            "activeSourceBadge": stream?.provider.badge ?? "",
            "activeAddonId": (stream?.provider == .addon ? stream?.addonId : nil) ?? "",
            "sampleRateHz": stream?.sampleRateHz ?? 0,
            "bitDepth": stream?.bitDepth ?? 0,
            "bitrateKbps": effKbps,
            "mimeType": stream?.mimeType ?? "",
            "isLossless": stream?.isLossless ?? false,
            "qualityLabel": stream?.qualityTier ?? ""
        ]
        // While loading a handoff, report the target instead of 0 or the previous song's timing.
        if let pending = pendingTransfer, pending.id == st.videoId {
            payload["positionMs"] = Int64(pending.position * 1000)
            payload["durationMs"] = Int64(0)
            payload["isPlaying"] = pending.play
        }
        return payload
    }

    private func notifyStatus() {
        DispatchQueue.main.async {
            self.onStatusChanged?()
        }
    }
}
