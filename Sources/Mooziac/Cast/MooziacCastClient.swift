import Foundation
import Network
import Security

public struct CastDeviceInfo: Equatable {
    public let id: String
    public let name: String
    public let host: String
    public let port: UInt16
}

/// Clean-room Cast V2 LAN client for macOS.
/// Discovers Chromecast devices via Bonjour (`_googlecast._tcp`) and connects over TLS port 8009
/// to launch the Default Media Receiver (`CC1AD845`).
public final class MooziacCastClient {
    public static let shared = MooziacCastClient()
    private static let defaultReceiver = "CC1AD845"
    private static let nsConn = "urn:x-cast:com.google.cast.tp.connection"
    private static let nsHeartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    private static let nsReceiver = "urn:x-cast:com.google.cast.receiver"
    private static let nsMedia = "urn:x-cast:com.google.cast.media"

    public private(set) var devices: [CastDeviceInfo] = []
    public private(set) var connectedDevice: CastDeviceInfo?
    public private(set) var isPlaying = false
    public private(set) var statusText = "Idle"
    public var onChanged: (() -> Void)?

    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var pingTimer: Timer?
    private var transportId: String?
    private var mediaSessionId: Int?
    private var reqCounter = 1
    private var pendingLoad: (() -> Void)?
    private let queue = DispatchQueue(label: "app.mooziac.cast", qos: .userInitiated)

    private init() {}

    public func startDiscovery() {
        guard browser == nil else { return }
        let desc = NWBrowser.Descriptor.bonjour(type: "_googlecast._tcp", domain: nil)
        let params = NWParameters()
        let b = NWBrowser(for: desc, using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self else { return }
            var found: [CastDeviceInfo] = []
            for r in results {
                if case .service(let name, _, _, _) = r.endpoint {
                    let cleanName = name.components(separatedBy: "-").dropLast().joined(separator: " ")
                    let friendly = cleanName.isEmpty ? name : cleanName
                    found.append(CastDeviceInfo(id: name, name: friendly, host: name, port: 8009))
                }
            }
            self.devices = found
            self.notify()
        }
        b.start(queue: queue)
        browser = b
    }

    public func stopDiscovery() {
        browser?.cancel()
        browser = nil
    }

    public func cast(device: CastDeviceInfo, mediaURL: String, mimeType: String, title: String, artist: String, artworkURL: String) {
        if connectedDevice?.id == device.id, transportId != nil {
            sendLoad(mediaURL: mediaURL, mimeType: mimeType, title: title, artist: artist, artworkURL: artworkURL)
            return
        }
        disconnect()
        statusText = "Connecting to \(device.name)…"
        notify()

        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
            // Chromecast devices present self-signed LAN certificates.
            complete(true)
        }, queue)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let endpoint: NWEndpoint
        if let port = NWEndpoint.Port(rawValue: device.port), device.host.contains(".") {
            endpoint = .hostPort(host: .init(device.host), port: port)
        } else {
            endpoint = .service(name: device.id, type: "_googlecast._tcp", domain: "local.", interface: nil)
        }

        let conn = NWConnection(to: endpoint, using: params)
        connection = conn
        pendingLoad = { [weak self] in
            self?.sendLoad(mediaURL: mediaURL, mimeType: mimeType, title: title, artist: artist, artworkURL: artworkURL)
        }
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.connectedDevice = device
                self.statusText = "Launching receiver…"
                self.notify()
                self.sendMessage(src: "sender-0", dst: "receiver-0", ns: Self.nsConn, json: ["type": "CONNECT"])
                self.sendMessage(src: "sender-0", dst: "receiver-0", ns: Self.nsReceiver, json: [
                    "type": "LAUNCH",
                    "appId": Self.defaultReceiver,
                    "requestId": self.nextReqId()
                ])
                self.startHeartbeat()
                self.receiveNext(conn)
            case .failed, .cancelled:
                self.disconnect()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    public func togglePlayPause() {
        guard let tid = transportId, let msid = mediaSessionId else { return }
        sendMessage(src: "sender-0", dst: tid, ns: Self.nsMedia, json: [
            "type": isPlaying ? "PAUSE" : "PLAY",
            "mediaSessionId": msid,
            "requestId": nextReqId()
        ])
    }

    public func disconnect() {
        pingTimer?.invalidate()
        pingTimer = nil
        connection?.cancel()
        connection = nil
        connectedDevice = nil
        transportId = nil
        mediaSessionId = nil
        pendingLoad = nil
        isPlaying = false
        statusText = "Idle"
        notify()
    }

    private func startHeartbeat() {
        DispatchQueue.main.async { [weak self] in
            self?.pingTimer?.invalidate()
            self?.pingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.sendMessage(src: "sender-0", dst: "receiver-0", ns: Self.nsHeartbeat, json: ["type": "PING"])
            }
        }
    }

    private func sendLoad(mediaURL: String, mimeType: String, title: String, artist: String, artworkURL: String) {
        guard let tid = transportId else { return }
        var meta: [String: Any] = ["metadataType": 3, "title": title, "artist": artist]
        if artworkURL.hasPrefix("http") {
            meta["images"] = [["url": artworkURL]]
        }
        let media: [String: Any] = [
            "contentId": mediaURL,
            "contentType": mimeType,
            "streamType": "BUFFERED",
            "metadata": meta
        ]
        sendMessage(src: "sender-0", dst: tid, ns: Self.nsMedia, json: [
            "type": "LOAD",
            "media": media,
            "autoplay": true,
            "requestId": nextReqId()
        ])
    }

    private func receiveNext(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, isComplete, err in
            guard let self = self, let data = data, data.count == 4, err == nil, !isComplete else {
                self?.disconnect()
                return
            }
            let len = Int(data.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
            guard len > 0, len <= 1_048_576 else { self.disconnect(); return }
            conn.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self] payload, _, _, e in
                guard let self = self, let payload = payload, payload.count == len, e == nil else {
                    self?.disconnect()
                    return
                }
                if let (ns, text) = Self.decodeCastPayload(payload),
                   let jd = text.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: jd) as? [String: Any] {
                    self.handleMessage(ns: ns, obj: obj)
                }
                self.receiveNext(conn)
            }
        }
    }

    private func handleMessage(ns: String, obj: [String: Any]) {
        let type = obj["type"] as? String ?? ""
        if ns == Self.nsHeartbeat && type == "PING" {
            sendMessage(src: "sender-0", dst: "receiver-0", ns: Self.nsHeartbeat, json: ["type": "PONG"])
        } else if ns == Self.nsReceiver && type == "RECEIVER_STATUS" {
            if let status = obj["status"] as? [String: Any],
               let apps = status["applications"] as? [[String: Any]],
               let first = apps.first,
               (first["appId"] as? String) == Self.defaultReceiver,
               let tid = first["transportId"] as? String, !tid.isEmpty, tid != transportId {
                transportId = tid
                sendMessage(src: "sender-0", dst: tid, ns: Self.nsConn, json: ["type": "CONNECT"])
                pendingLoad?()
                pendingLoad = nil
            }
        } else if ns == Self.nsMedia && type == "MEDIA_STATUS" {
            if let statuses = obj["status"] as? [[String: Any]], let st = statuses.first {
                if let id = st["mediaSessionId"] as? Int { mediaSessionId = id }
                let ps = st["playerState"] as? String ?? ""
                isPlaying = (ps == "PLAYING" || ps == "BUFFERING")
                statusText = ps.isEmpty ? "Connected" : ps
                notify()
            }
        }
    }

    private func nextReqId() -> Int {
        defer { reqCounter += 1 }
        return reqCounter
    }

    private func sendMessage(src: String, dst: String, ns: String, json: [String: Any]) {
        guard let conn = connection,
              let jsonData = try? JSONSerialization.data(withJSONObject: json),
              let jsonText = String(data: jsonData, encoding: .utf8) else { return }
        let pb = Self.encodeCastMessage(src: src, dst: dst, ns: ns, payload: jsonText)
        var len = UInt32(pb.count).bigEndian
        var frame = Data(bytes: &len, count: 4)
        frame.append(pb)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }

    private static func encodeCastMessage(src: String, dst: String, ns: String, payload: String) -> Data {
        var d = Data()
        func varint(_ v: Int) {
            var x = v
            while x >= 0x80 { d.append(UInt8((x & 0x7F) | 0x80)); x >>= 7 }
            d.append(UInt8(x))
        }
        func str(_ field: Int, _ s: String) {
            let b = Data(s.utf8)
            varint((field << 3) | 2); varint(b.count); d.append(b)
        }
        varint(1 << 3); varint(0)
        str(2, src); str(3, dst); str(4, ns)
        varint(5 << 3); varint(0)
        str(6, payload)
        return d
    }

    private static func decodeCastPayload(_ data: Data) -> (String, String)? {
        let bytes = [UInt8](data)
        var i = 0
        var ns = ""
        var payload = ""
        func readVarint() -> Int {
            var res = 0; var shift = 0
            while i < bytes.count {
                let b = Int(bytes[i]); i += 1
                res |= (b & 0x7F) << shift
                if (b & 0x80) == 0 { break }
                shift += 7
            }
            return res
        }
        while i < bytes.count {
            let tag = readVarint()
            let field = tag >> 3
            let wire = tag & 7
            if wire == 0 { _ = readVarint() }
            else if wire == 2 {
                let len = readVarint()
                guard i + len <= bytes.count else { return nil }
                let str = String(bytes: bytes[i..<(i + len)], encoding: .utf8) ?? ""
                i += len
                if field == 4 { ns = str }
                else if field == 6 { payload = str }
            } else { return nil }
        }
        return (!ns.isEmpty && !payload.isEmpty) ? (ns, payload) : nil
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in self?.onChanged?() }
    }
}
