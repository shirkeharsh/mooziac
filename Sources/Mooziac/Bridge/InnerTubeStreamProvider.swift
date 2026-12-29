import Foundation

/// Multi-client InnerTube direct stream extractor replicating the exact client
/// catalog, dedicated API keys, header-matching, visitor rotation, and master-audio
/// ranking from `LastWave-iOS` (`YouTubeStreamResolver.swift`).
public final class InnerTubeStreamProvider {
    public static let shared = InnerTubeStreamProvider()

    public struct ClientProfile {
        public let id: String
        public let name: String
        public let clientNameHeader: String
        public let clientVersion: String
        public let apiKey: String
        public let userAgent: String
        public let contextClient: [String: Any]
        public let requiresAuthOrToken: Bool
        public let useMusicHost: Bool
        public let isProgressiveFallback: Bool
    }

    // Dedicated per-client keys verified from LastWave-iOS `YouTubeStreamResolver.swift`
    private static let appleKey = "AIzaSyB-63vPrdThhKuerbB2N_l7Kwwcxj6yUAc"
    private static let kidsKey = "AIzaSyA8eiZmM1FaDVjRy-df2KTyQ_vz_yYM39w"
    private static let webKey = "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30"
    private static let defaultKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"

    private static let webUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    private static let kidsUA = "com.google.android.apps.youtube.kids/7.36.1 (Linux; U; Android 11) gzip"
    private static let producerUA = "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)"
    private static let consentCookie = "CONSENT=YES+cb.20210328-17-p0.en+FX+100; SOCS=CAISEwgDEgk0ODE3Nzk3MjQaAmVuIAEaBgiA_LyaBg"

    /// Exact priority order:
    ///   VISIONOS 0.1 -> VISIONOS 1.02 -> ANDROID_VR 1.65.10 -> ANDROID_KIDS -> IOS 21.26.4 -> IOS_PRODUCER -> WEB_REMIX (auth/token)
    public static let profiles: [ClientProfile] = [
        ClientProfile(
            id: "VISIONOS_0_1",
            name: "VISIONOS",
            clientNameHeader: "101",
            clientVersion: "0.1",
            apiKey: appleKey,
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
            contextClient: [
                "clientName": "VISIONOS",
                "clientVersion": "0.1",
                "osName": "VISION_OS",
                "osVersion": "1.3",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice14,1",
                "platform": "MOBILE",
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: true,
            isProgressiveFallback: false
        ),
        ClientProfile(
            id: "VISIONOS_1_02",
            name: "VISIONOS",
            clientNameHeader: "101",
            clientVersion: "1.02",
            apiKey: appleKey,
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            contextClient: [
                "clientName": "VISIONOS",
                "clientVersion": "1.02",
                "osName": "visionOS",
                "osVersion": "26.5.23O471",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice17,1",
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: true,
            isProgressiveFallback: false
        ),
        ClientProfile(
            id: "ANDROID_VR",
            name: "ANDROID_VR",
            clientNameHeader: "28",
            clientVersion: "1.65.10",
            apiKey: defaultKey,
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            contextClient: [
                "clientName": "ANDROID_VR",
                "clientVersion": "1.65.10",
                "deviceMake": "Oculus",
                "deviceModel": "Quest 3",
                "androidSdkVersion": 32,
                "osName": "Android",
                "osVersion": "12L",
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: false,
            isProgressiveFallback: false
        ),
        ClientProfile(
            id: "ANDROID_KIDS",
            name: "ANDROID_KIDS",
            clientNameHeader: "18",
            clientVersion: "7.36.1",
            apiKey: kidsKey,
            userAgent: kidsUA,
            contextClient: [
                "clientName": "ANDROID_KIDS",
                "clientVersion": "7.36.1",
                "osName": "Android",
                "osVersion": "11",
                "androidSdkVersion": "30",
                "userAgent": kidsUA,
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: false,
            isProgressiveFallback: false
        ),
        ClientProfile(
            id: "IOS_21_26",
            name: "IOS",
            clientNameHeader: "5",
            clientVersion: "21.26.4",
            apiKey: appleKey,
            userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            contextClient: [
                "clientName": "IOS",
                "clientVersion": "21.26.4",
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "18.3.2.22D82",
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: false,
            isProgressiveFallback: false
        ),
        ClientProfile(
            id: "IOS_PRODUCER",
            name: "IOS_PRODUCER",
            clientNameHeader: "92",
            clientVersion: "0.10",
            apiKey: appleKey,
            userAgent: producerUA,
            contextClient: [
                "clientName": "IOS_PRODUCER",
                "clientVersion": "0.10",
                "osName": "iPhone",
                "osVersion": "18.6.2.22G100",
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "userAgent": producerUA,
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: false,
            useMusicHost: false,
            isProgressiveFallback: true
        ),
        ClientProfile(
            id: "WEB_REMIX",
            name: "WEB_REMIX",
            clientNameHeader: "67",
            clientVersion: "1.20260707.12.00",
            apiKey: webKey,
            userAgent: webUA,
            contextClient: [
                "clientName": "WEB_REMIX",
                "clientVersion": "1.20260707.12.00",
                "hl": "en",
                "gl": "US"
            ],
            requiresAuthOrToken: true,
            useMusicHost: true,
            isProgressiveFallback: false
        )
    ]

    private let session: URLSession
    // LastWave-iOS circuit breaker + spare visitor state
    private let lock = NSLock()
    private var cooling: [String: Date] = [:]     // "videoId|clientId" -> until (10m hard refusal)
    private var unplayableUntil: [String: Date] = [:] // videoId -> until (10m verdict TTL)
    private var consecutiveFails: [String: Int] = [:]
    private var resting: [String: Date] = [:]     // clientId -> until (10m after 3 fails)
    private var spareVisitor: String?
    private var noNewVisitorUntil: Date = .distantPast

    public func clearExclusions() {
        lock.lock()
        cooling.removeAll()
        unplayableUntil.removeAll()
        resting.removeAll()
        consecutiveFails.removeAll()
        lock.unlock()
    }

    public func isKnownUnplayable(_ videoId: String) -> Bool {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        guard let until = unplayableUntil[videoId] else { return false }
        if until > now { return true }
        unplayableUntil.removeValue(forKey: videoId)
        return false
    }

    public func markUnplayable(_ videoId: String, ttlSec: TimeInterval = 600) {
        lock.lock()
        if unplayableUntil.count > 128 { unplayableUntil.removeAll() }
        unplayableUntil[videoId] = Date().addingTimeInterval(ttlSec)
        lock.unlock()
    }

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        self.session = URLSession(configuration: config)
    }

    // MARK: - Circuit Breaker Helpers (LastWave-iOS)

    public func orderedProfiles(for videoId: String) -> [ClientProfile] {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        cooling = cooling.filter { $0.value > now }
        resting = resting.filter { $0.value > now }
        let notCooling = Self.profiles.filter { (cooling["\(videoId)|\($0.id)"] ?? .distantPast) <= now }
        let pool = notCooling.isEmpty ? Self.profiles : notCooling
        return pool.filter { resting[$0.id] == nil } + pool.filter { resting[$0.id] != nil }
    }

    public func recordSuccess(clientId: String) {
        lock.lock()
        consecutiveFails[clientId] = 0
        lock.unlock()
    }

    public func recordFailure(clientId: String, videoId: String, cooldownSec: TimeInterval = 600) {
        lock.lock()
        cooling["\(videoId)|\(clientId)"] = Date().addingTimeInterval(cooldownSec)
        let n = (consecutiveFails[clientId] ?? 0) + 1
        if n >= 3 {
            consecutiveFails[clientId] = 0
            resting[clientId] = Date().addingTimeInterval(600)
        } else {
            consecutiveFails[clientId] = n
        }
        lock.unlock()
    }

    public func cachedSpareVisitor() -> String? {
        lock.lock(); defer { lock.unlock() }
        return spareVisitor
    }

    public func setSpareVisitor(_ visitor: String) {
        lock.lock()
        spareVisitor = visitor
        lock.unlock()
    }

    public func canMintNewVisitor() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() >= noNewVisitorUntil
    }

    public func backoffNewVisitor() {
        lock.lock()
        noNewVisitorUntil = Date().addingTimeInterval(300)
        lock.unlock()
    }

    // MARK: - Mint fresh anonymous visitor (LastWave-iOS `newVisitor()`)

    public func mintVisitorData() async -> String? {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/visitor_id?key=\(Self.webKey)&prettyPrint=false") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.20260707.12.00", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00", "hl": "en", "gl": "US"]]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ctx = json["responseContext"] as? [String: Any],
              let visitor = ctx["visitorData"] as? String, !visitor.isEmpty else {
            return nil
        }
        return visitor
    }

    // MARK: - Resolve re-released track replacement ID (LastWave-iOS `replacement(for:)`)

    public func resolveReplacementVideoId(for videoId: String) async -> String? {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/navigation/resolve_url?key=\(Self.webKey)&prettyPrint=false") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00", "hl": "en", "gl": "US"]],
            "url": "https://music.youtube.com/watch?v=\(videoId)"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await session.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let endpoint = json["endpoint"] as? [String: Any],
              let watch = endpoint["watchEndpoint"] as? [String: Any],
              let other = watch["videoId"] as? String,
              other != videoId,
              other.count == 11 else {
            return nil
        }
        return other
    }

    // MARK: - Native Video Stream Extractor (360p -> 4K + Auto — zero WebView!)

    public enum HeroVideoQuality: String, CaseIterable {
        case auto = "auto"
        case p360 = "360"
        case p480 = "480"
        case p720 = "720"
        case p1080 = "1080"
        case p1440 = "1440"
        case p2160 = "2160"

        public var displayName: String {
            switch self {
            case .auto: return "Auto"
            case .p360: return "360p"
            case .p480: return "480p"
            case .p720: return "720p"
            case .p1080: return "1080p"
            case .p1440: return "1440p (2K)"
            case .p2160: return "2160p (4K)"
            }
        }

        public func maxHeight(isFullscreen: Bool) -> Int {
            switch self {
            // Auto & 4K always pick the best available quality from source (up to 4K),
            // while explicit lower caps (360p–1440p) strictly honor the user's limit.
            case .auto: return 2160
            case .p360: return 360
            case .p480: return 480
            case .p720: return 720
            case .p1080: return 1080
            case .p1440: return 1440
            case .p2160: return 2160
            }
        }

        public static var current: HeroVideoQuality {
            get {
                let raw = UserDefaults.standard.string(forKey: "MooziacBridgeLab_HeroVideoQuality") ?? "auto"
                return HeroVideoQuality(rawValue: raw) ?? .auto
            }
            set {
                UserDefaults.standard.set(newValue.rawValue, forKey: "MooziacBridgeLab_HeroVideoQuality")
            }
        }
    }

    public struct VideoStreamResult: Sendable {
        public let url: URL
        public let headers: [String: String]
        public let label: String
        public let height: Int
        public let width: Int
        public let isMusicVideo: Bool
    }

    // In-memory video stream cache keyed by "videoId|maxHeight" + song-vs-video aspect cache + ATV->OMV mapping
    private var videoCache: [String: (result: VideoStreamResult, expiresAt: Date)] = [:]
    private var musicVideoKindCache: [String: Bool] = [:]
    private var officialMVIdCache: [String: String] = [:]

    /// Returns true for real widescreen music videos (16:9 / 2.39:1), false for square ATV album-art songs, nil if unknown.
    public func knownIsMusicVideo(for videoId: String) -> Bool? {
        guard !videoId.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        return musicVideoKindCache[videoId]
    }

    private func recordMusicVideoKind(_ isMV: Bool, for videoId: String) {
        guard !videoId.isEmpty else { return }
        lock.lock()
        musicVideoKindCache[videoId] = isMV
        lock.unlock()
    }

    private func cachedOfficialMVId(for videoId: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return officialMVIdCache[videoId]
    }

    private func setCachedOfficialMVId(_ mvId: String, for videoId: String) {
        guard !videoId.isEmpty else { return }
        lock.lock()
        officialMVIdCache[videoId] = mvId
        if officialMVIdCache.count > 200 {
            let drop = Array(officialMVIdCache.keys.prefix(50))
            drop.forEach { officialMVIdCache.removeValue(forKey: $0) }
        }
        lock.unlock()
    }

    public func cachedVideoStream(for videoId: String, maxHeight: Int) -> VideoStreamResult? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = videoCache["\(videoId)|\(maxHeight)"], entry.expiresAt > Date().addingTimeInterval(60) else { return nil }
        // Never let a poisoned 360p fallback block a high-res request (>= 720p)
        if maxHeight >= 720 && entry.result.height > 0 && entry.result.height < 720 {
            return nil
        }
        musicVideoKindCache[videoId] = entry.result.isMusicVideo
        return entry.result
    }

    private func cacheVideoStream(_ res: VideoStreamResult, for videoId: String, maxHeight: Int, expiresInSec: Double) {
        guard !videoId.isEmpty else { return }
        // Only cache a low-res fallback briefly for high-res keys so we retry HD/4K clients on next switch
        let ttl: Double = (maxHeight >= 720 && res.height > 0 && res.height < 720) ? 90 : max(300, expiresInSec)
        lock.lock()
        videoCache["\(videoId)|\(maxHeight)"] = (res, Date().addingTimeInterval(ttl))
        if videoCache.count > 100 {
            let drop = Array(videoCache.keys.prefix(25))
            drop.forEach { videoCache.removeValue(forKey: $0) }
        }
        lock.unlock()
    }

    // Picks best AVPlayer-compatible MP4 up to maxPreferredHeight (supports H.264 avc1 + AV1 av01 up to 4K 2160p!).
    private static func pickFastVideoStream(
        streamingData sd: [String: Any],
        profile: ClientProfile,
        host: String,
        maxPreferredHeight: Int = 480
    ) -> VideoStreamResult? {
        if let adaptive = sd["adaptiveFormats"] as? [[String: Any]] {
            // Include BOTH H.264 (avc1) and HEVC (hev1/hvc1) so 1440p/4K source streams are never discarded
            // when avc1 stops at 1080p. Avoids AV1 (av01) which decodes black on pre-M3 Macs.
            let mp4Videos = adaptive.filter { fmt in
                let mime = (fmt["mimeType"] as? String) ?? ""
                let codecOk = mime.contains("avc1") || mime.contains("hev1") || mime.contains("hvc1")
                return mime.contains("video/mp4") && codecOk && ((fmt["url"] as? String)?.isEmpty == false)
            }

            let rank: ([String: Any], [String: Any]) -> Bool = { a, b in
                let ha = (a["height"] as? Int) ?? 0
                let hb = (b["height"] as? Int) ?? 0
                if ha != hb { return ha > hb }
                let aH264 = ((a["mimeType"] as? String) ?? "").contains("avc1")
                let bH264 = ((b["mimeType"] as? String) ?? "").contains("avc1")
                if aH264 != bH264 { return aH264 }
                return ((a["bitrate"] as? Int) ?? 0) > ((b["bitrate"] as? Int) ?? 0)
            }

            let withinCap = mp4Videos
                .filter { (($0["height"] as? Int) ?? 0) <= maxPreferredHeight && (($0["height"] as? Int) ?? 0) >= 240 }
                .sorted(by: rank)

            let fallbackAll = mp4Videos.sorted(by: rank)
            let picked = withinCap.first ?? (maxPreferredHeight >= 1440 ? fallbackAll.first : fallbackAll.last)

            if let picked, let uStr = picked["url"] as? String, let vURL = URL(string: uStr) {
                let h = (picked["height"] as? Int) ?? 0
                let w = (picked["width"] as? Int) ?? 0
                let mime = (picked["mimeType"] as? String) ?? ""
                let codecTag = mime.contains("avc1") ? "H264" : "HEVC"
                let resTag = h >= 2160 ? "4K" : "\(h)p"
                let isMV = (w > 0 && h > 0) ? (Double(w) / Double(h) > 1.25) : false
                let headers = Self.mediaHeaders(for: vURL, fallbackUA: profile.userAgent, origin: host)
                return VideoStreamResult(url: vURL, headers: headers, label: "\(resTag) \(codecTag)", height: h, width: w, isMusicVideo: isMV)
            }
        }
        // Progressive muxed MP4 fallback (pick highest available resolution)
        if let prog = sd["formats"] as? [[String: Any]] {
            let mp4 = prog
                .filter { (($0["mimeType"] as? String)?.contains("video/mp4") == true) && (($0["url"] as? String)?.isEmpty == false) }
                .sorted { (($0["height"] as? Int) ?? 0) > (($1["height"] as? Int) ?? 0) }
            if let picked = mp4.first, let uStr = picked["url"] as? String, let vURL = URL(string: uStr) {
                let h = (picked["height"] as? Int) ?? 360
                let w = (picked["width"] as? Int) ?? 0
                let isMV = (w > 0 && h > 0) ? (Double(w) / Double(h) > 1.25) : false
                let headers = Self.mediaHeaders(for: vURL, fallbackUA: profile.userAgent, origin: host)
                return VideoStreamResult(url: vURL, headers: headers, label: "\(h)p MP4", height: h, width: w, isMusicVideo: isMV)
            }
        }
        // HLS fallback
        if let hlsStr = sd["hlsManifestUrl"] as? String, let hlsURL = URL(string: hlsStr) {
            let headers = Self.mediaHeaders(for: hlsURL, fallbackUA: profile.userAgent, origin: host)
            return VideoStreamResult(url: hlsURL, headers: headers, label: "HLS", height: 0, width: 0, isMusicVideo: true)
        }
        return nil
    }

    public func fetchVideoStream(videoId: String, maxHeight: Int = 480, bypassCache: Bool = false) async -> VideoStreamResult? {
        guard !videoId.isEmpty else { return nil }
        if !bypassCache, let cached = cachedVideoStream(for: videoId, maxHeight: maxHeight) {
            BridgeIssueLogger.shared.info("HERO_VIDEO", "Cache hit (\(cached.label), cap=\(maxHeight)p) 0ms API wait!")
            return cached
        }
        let auth = await WebViewTokenBridge.shared.fetchAuthSnapshot()
        let ordered = Self.profiles.filter { !$0.requiresAuthOrToken || auth.isSignedIn }
        // Try adaptive high-res clients FIRST; only use progressive 360p fallback (IOS_PRODUCER) as last resort!
        let adaptiveProfiles = ordered.filter { !$0.isProgressiveFallback }
        let fallbackProfiles = ordered.filter { $0.isProgressiveFallback }
        var lowResFallback: (VideoStreamResult, Double)?

        func attempt(profile: ClientProfile, visitorOverride: String?) async -> (result: VideoStreamResult?, expSec: Double, botChecked: Bool) {
            let host = profile.useMusicHost ? "https://music.youtube.com" : "https://www.youtube.com"
            guard let url = URL(string: "\(host)/youtubei/v1/player?alt=json&key=\(profile.apiKey)&prettyPrint=false") else {
                return (nil, 0, false)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(profile.clientNameHeader, forHTTPHeaderField: "X-YouTube-Client-Name")
            req.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
            req.setValue(host, forHTTPHeaderField: "Origin")
            req.setValue("\(host)/", forHTTPHeaderField: "Referer")

            var clientObj = profile.contextClient
            let chosenVisitor = visitorOverride ?? (profile.name == "VISIONOS" ? cachedSpareVisitor() : nil)
            if let chosenVisitor, !chosenVisitor.isEmpty {
                clientObj["visitorData"] = chosenVisitor
                req.setValue(chosenVisitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
            }
            // Only attach web Cookie/SAPISID auth to web clients (`requiresAuthOrToken`).
            // Anonymous mobile clients (VISIONOS/ANDROID_VR/ANDROID_KIDS/IOS) fail with LOGIN_REQUIRED
            // and fall back to 360p IOS_PRODUCER when web auth headers are sent!
            if profile.requiresAuthOrToken && auth.isSignedIn {
                req.setValue(auth.authorizationHeader, forHTTPHeaderField: "Authorization")
                if !auth.cookieHeader.isEmpty {
                    req.setValue(auth.cookieHeader, forHTTPHeaderField: "Cookie")
                }
            } else {
                req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
            }

            let body: [String: Any] = [
                "context": ["client": clientObj],
                "videoId": videoId,
                "contentCheckOk": true,
                "racyCheckOk": true
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)

            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (nil, 0, false)
            }

            if let playability = json["playabilityStatus"] as? [String: Any],
               let status = playability["status"] as? String, status != "OK" {
                let reason = (playability["reason"] as? String) ?? status
                let isBot = reason.localizedCaseInsensitiveContains("bot") || reason.localizedCaseInsensitiveContains("reloaded")
                return (nil, 0, isBot)
            }

            guard let sd = json["streamingData"] as? [String: Any] else {
                return (nil, 0, false)
            }

            let expSec = (sd["expiresInSeconds"] as? String).flatMap(Double.init) ?? 18000
            if let res = Self.pickFastVideoStream(streamingData: sd, profile: profile, host: host, maxPreferredHeight: maxHeight) {
                let details = json["videoDetails"] as? [String: Any]
                let mvType = (details?["musicVideoType"] as? String) ?? ""
                let isRealMV: Bool
                if mvType == "MUSIC_VIDEO_TYPE_ATV" {
                    isRealMV = false
                } else if mvType == "MUSIC_VIDEO_TYPE_OMV" || mvType == "MUSIC_VIDEO_TYPE_UGC" {
                    isRealMV = true
                } else {
                    isRealMV = res.isMusicVideo
                }
                let finalRes = VideoStreamResult(url: res.url, headers: res.headers, label: res.label, height: res.height, width: res.width, isMusicVideo: isRealMV)
                return (finalRes, expSec, false)
            }
            return (nil, 0, false)
        }

        for profile in (adaptiveProfiles + fallbackProfiles) {
            var outcome = await attempt(profile: profile, visitorOverride: nil)
            // Mint a fresh anonymous visitor if VISIONOS hits a bot check (matches audio resolver trick)
            if outcome.result == nil && outcome.botChecked && profile.name == "VISIONOS" && canMintNewVisitor() {
                var recovered = false
                for _ in 0..<2 {
                    guard let fresh = await mintVisitorData() else { break }
                    let retry = await attempt(profile: profile, visitorOverride: fresh)
                    if retry.result != nil {
                        setSpareVisitor(fresh)
                        outcome = retry
                        recovered = true
                        break
                    }
                }
                if !recovered { backoffNewVisitor() }
            }

            if let finalRes = outcome.result {
                // Keep searching other clients if this gave only low-res progressive/360p while user wants >= 720p
                if maxHeight >= 720 && finalRes.height > 0 && finalRes.height < 720 && !profile.isProgressiveFallback {
                    if lowResFallback == nil { lowResFallback = (finalRes, outcome.expSec) }
                    continue
                }
                if profile.isProgressiveFallback && maxHeight >= 720 && lowResFallback != nil {
                    break
                }
                recordMusicVideoKind(finalRes.isMusicVideo, for: videoId)
                cacheVideoStream(finalRes, for: videoId, maxHeight: maxHeight, expiresInSec: outcome.expSec)
                BridgeIssueLogger.shared.info("HERO_VIDEO", "Resolved via \(profile.id) → \(finalRes.label) (\(finalRes.width)x\(finalRes.height), cap=\(maxHeight)p)")
                return finalRes
            }
        }

        if let (fallback, expSec) = lowResFallback {
            recordMusicVideoKind(fallback.isMusicVideo, for: videoId)
            cacheVideoStream(fallback, for: videoId, maxHeight: maxHeight, expiresInSec: expSec)
            return fallback
        }
        return nil
    }

    /// Searches YouTube Music `.videos` for the real official widescreen music video (OMV)
    /// corresponding to a `- Topic` / `MUSIC_VIDEO_TYPE_ATV` audio track.
    public func searchOfficialMusicVideoId(title: String, artist: String, durationSec: Double) async -> String? {
        let cleanTitle = Self.cleanSearchTitle(title)
        let cleanArtist = Self.cleanSearchArtist(artist)
        guard !cleanTitle.isEmpty else { return nil }
        let query = cleanArtist.isEmpty ? cleanTitle : "\(cleanTitle) \(cleanArtist)"

        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search?key=\(Self.webKey)&prettyPrint=false") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.20260707.12.00", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")

        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00", "hl": "en", "gl": Locale.current.region?.identifier ?? "IN"]],
            "query": query,
            "params": "EgWKAQIQAWoSEAUQDhAJEAMQEBAKEAQQFRAR" // YTMusic SearchFilter.videos
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var rows: [[String: Any]] = []
        Self.collectResponsiveRows(json, into: &rows)

        let titleTokens = Set(Self.normalizeTokens(cleanTitle))
        let artistTokens = Set(Self.normalizeTokens(cleanArtist))
        let titleLower = cleanTitle.lowercased()
        let bannedMarkers = ["lyric", "lyrics", "audio", "slowed", "reverb", "8d", "nightcore", "status", "shorts", "karaoke", "instrumental", "cover"]

        var bestVid: String?
        var bestScore = Int.min

        for row in rows.prefix(10) {
            let pid = (row["playlistItemData"] as? [String: Any])?["videoId"] as? String
            let navVid = ((row["overlay"] as? [String: Any])?["musicItemThumbnailOverlayRenderer"] as? [String: Any])
                .flatMap { ($0["content"] as? [String: Any])?["musicPlayButtonRenderer"] as? [String: Any] }
                .flatMap { ($0["playNavigationEndpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any] }
                .flatMap { $0["videoId"] as? String }
            guard let vid = pid ?? navVid, vid.count == 11 else { continue }

            let cols = row["flexColumns"] as? [[String: Any]] ?? []
            let rowTitle = cols.indices.contains(0) ? Self.runsText((cols[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : ""
            let rowMeta = cols.indices.contains(1) ? Self.runsText((cols[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : ""
            guard !rowTitle.isEmpty else { continue }

            let rLower = rowTitle.lowercased()
            let rTokens = Set(Self.normalizeTokens(rowTitle))
            let mTokens = Set(Self.normalizeTokens(rowMeta))

            var score = 0
            // Require meaningful title overlap so we never swap in the wrong song
            let overlapTitle = titleTokens.intersection(rTokens).count
            guard !titleTokens.isEmpty && overlapTitle > 0 else { continue }
            score += overlapTitle * 30
            if overlapTitle == titleTokens.count { score += 20 }

            let overlapArtist = artistTokens.intersection(mTokens.union(rTokens)).count
            score += overlapArtist * 18

            if rLower.contains("official music video") || rLower.contains("official video") { score += 28 }
            else if rLower.contains("video song") || rLower.contains("full video") { score += 18 }

            for bad in bannedMarkers where !titleLower.contains(bad) && rLower.contains(bad) {
                score -= 40
            }

            // Duration closeness check (music videos often have a 10-40s intro/outro)
            let parts = rowMeta.components(separatedBy: " • ")
            if durationSec > 0, let durPart = parts.last, durPart.contains(":") {
                let d = StreamBridgeResolver.parseDurationSeconds(durPart)
                if d > 0 {
                    let delta = abs(d - durationSec)
                    if delta <= 12 { score += 25 }
                    else if delta <= 45 { score += 10 }
                    else if delta > 90 { score -= 35 }
                }
            }

            if score > bestScore {
                bestScore = score
                bestVid = vid
            }
        }
        return bestScore >= 25 ? bestVid : nil
    }

    /// Resolves the highest-quality playable video stream for a track.
    /// When the active track ID is a `- Topic` / `MUSIC_VIDEO_TYPE_ATV` square album-cover stream,
    /// automatically upgrades to the matching official widescreen `16:9` music video (OMV).
    public func resolveVideoStreamForTrack(
        videoId: String,
        title: String,
        artist: String,
        durationSec: Double,
        maxHeight: Int,
        bypassCache: Bool = false
    ) async -> (result: VideoStreamResult, resolvedVideoId: String, upgradedFromATV: Bool)? {
        let primary = await fetchVideoStream(videoId: videoId, maxHeight: maxHeight, bypassCache: bypassCache)
        if let primary, primary.isMusicVideo {
            return (primary, videoId, false)
        }

        // Check cached ATV -> official MV mapping first
        if let cachedMV = cachedOfficialMVId(for: videoId), !cachedMV.isEmpty, cachedMV != videoId {
            if let mvStream = await fetchVideoStream(videoId: cachedMV, maxHeight: maxHeight, bypassCache: bypassCache), mvStream.isMusicVideo {
                return (mvStream, cachedMV, true)
            }
        }

        // Automatically search for the real official 16:9 music video (fixes Next/Forward `- Topic` tracks!)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty, let mvId = await searchOfficialMusicVideoId(title: cleanTitle, artist: artist, durationSec: durationSec), mvId != videoId {
            if let mvStream = await fetchVideoStream(videoId: mvId, maxHeight: maxHeight, bypassCache: bypassCache), mvStream.isMusicVideo {
                setCachedOfficialMVId(mvId, for: videoId)
                return (mvStream, mvId, true)
            }
        }

        if let primary {
            return (primary, videoId, false)
        }
        return nil
    }

    private static func collectResponsiveRows(_ val: Any?, into out: inout [[String: Any]]) {
        if let d = val as? [String: Any] {
            if let hit = d["musicResponsiveListItemRenderer"] as? [String: Any] {
                out.append(hit)
                return
            }
            for (_, v) in d { collectResponsiveRows(v, into: &out) }
        } else if let arr = val as? [Any] {
            for item in arr { collectResponsiveRows(item, into: &out) }
        }
    }

    private static func cleanSearchTitle(_ raw: String) -> String {
        var s = raw
        if let r = s.range(of: #"\s*[\(\[]From\s+[^\)\]]+[\)\]]"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(r)
        }
        if let r = s.range(of: #"\s*[\(\[]feat\.?[^\)\]]+[\)\]]"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(r)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanSearchArtist(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
        return s.components(separatedBy: CharacterSet(charactersIn: ",&")).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeTokens(_ raw: String) -> [String] {
        raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && $0 != "the" && $0 != "ft" && $0 != "feat" && $0 != "from" }
    }

    // MARK: - Pure-HTTP Radio / Up Next Queue (Zero WebView!)

    public func fetchRadioUpNext(videoId: String, limit: Int = 20) async -> [StreamQuery] {
        guard !videoId.isEmpty,
              let url = URL(string: "https://music.youtube.com/youtubei/v1/next?key=\(Self.webKey)&prettyPrint=false") else {
            return []
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.20260707.12.00", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")

        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00", "hl": "en", "gl": Locale.current.region?.identifier ?? "IN"]],
            "videoId": videoId,
            "playlistId": "RDAMVM\(videoId)",
            "isAudioOnly": true
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var panels: [[String: Any]] = []
        Self.collectPanelRenderers(json, into: &panels)

        var out: [StreamQuery] = []
        var seen: Set<String> = [videoId]
        for p in panels {
            guard let vid = p["videoId"] as? String, vid.count == 11, !seen.contains(vid) else { continue }
            let title = Self.runsText(p["title"])
            guard !title.isEmpty else { continue }
            let byline = Self.runsText(p["longBylineText"] ?? p["shortBylineText"])
            let artist = byline.components(separatedBy: " • ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? byline
            let durStr = Self.runsText(p["lengthText"])
            let dur = StreamBridgeResolver.parseDurationSeconds(durStr)
            seen.insert(vid)
            out.append(StreamQuery(videoId: vid, title: title, artist: artist, durationSec: dur))
            if out.count >= limit { break }
        }
        return out
    }

    private static func collectPanelRenderers(_ val: Any?, into out: inout [[String: Any]]) {
        if let d = val as? [String: Any] {
            if let hit = d["playlistPanelVideoRenderer"] as? [String: Any] {
                out.append(hit)
            }
            for (_, v) in d { collectPanelRenderers(v, into: &out) }
        } else if let arr = val as? [Any] {
            for item in arr { collectPanelRenderers(item, into: &out) }
        }
    }

    private static func runsText(_ val: Any?) -> String {
        guard let d = val as? [String: Any] else { return "" }
        if let simple = d["simpleText"] as? String { return simple }
        if let runs = d["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    // MARK: - Player Call

    public func resolve(
        videoId: String,
        profile: ClientProfile,
        auth: WebViewTokenBridge.AuthSnapshot?,
        poToken: String? = nil,
        visitorData: String? = nil,
        signatureTimestamp: Int? = nil
    ) async throws -> ResolvedStream {
        guard !videoId.isEmpty else { throw StreamBridgeError.emptyQuery }

        let host = profile.useMusicHost ? "https://music.youtube.com" : "https://www.youtube.com"
        guard let url = URL(string: "\(host)/youtubei/v1/player?alt=json&key=\(profile.apiKey)&prettyPrint=false") else {
            throw StreamBridgeError.apiError("Bad InnerTube URL")
        }

        var clientObj = profile.contextClient
        if let visitorData, !visitorData.isEmpty {
            clientObj["visitorData"] = visitorData
        }

        var body: [String: Any] = [
            "context": ["client": clientObj],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        if let poToken, !poToken.isEmpty {
            body["serviceIntegrityDimensions"] = ["poToken": poToken]
        }

        if let signatureTimestamp, signatureTimestamp > 0 {
            body["playbackContext"] = [
                "contentPlaybackContext": ["signatureTimestamp": signatureTimestamp]
            ]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(profile.clientNameHeader, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue(host, forHTTPHeaderField: "Origin")
        req.setValue("\(host)/", forHTTPHeaderField: "Referer")

        if let visitorData, !visitorData.isEmpty {
            req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        // Only attach web Cookie/SAPISID auth to web clients (`requiresAuthOrToken`) so signing in
        // never poisons anonymous mobile profiles (VISIONOS/ANDROID_VR/ANDROID_KIDS/IOS) down to 360p.
        if profile.requiresAuthOrToken, let auth, auth.isSignedIn {
            req.setValue(auth.authorizationHeader, forHTTPHeaderField: "Authorization")
            if !auth.cookieHeader.isEmpty {
                req.setValue(auth.cookieHeader, forHTTPHeaderField: "Cookie")
            }
        } else {
            req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw StreamBridgeError.apiError("\(profile.id) HTTP \(http.statusCode)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StreamBridgeError.apiError("\(profile.id) invalid JSON")
        }

        // FREE zero-cost prefetch: cache the 480p hero preview AND high-res fullscreen URLs from this audio `/player` response!
        // Never poison the high-res 2160p cache slot with IOS_PRODUCER's 360p progressive fallback.
        if let sd = json["streamingData"] as? [String: Any] {
            let expSec = (sd["expiresInSeconds"] as? String).flatMap(Double.init) ?? 18000
            if let fastVid = Self.pickFastVideoStream(streamingData: sd, profile: profile, host: host, maxPreferredHeight: 480) {
                cacheVideoStream(fastVid, for: videoId, maxHeight: 480, expiresInSec: expSec)
            }
            if !profile.isProgressiveFallback,
               let hiVid = Self.pickFastVideoStream(streamingData: sd, profile: profile, host: host, maxPreferredHeight: 2160),
               hiVid.height >= 720 {
                cacheVideoStream(hiVid, for: videoId, maxHeight: 2160, expiresInSec: expSec)
            }
        }

        return try Self.parsePlayerResponse(
            json: json,
            videoId: videoId,
            sourceLabel: profile.id,
            userAgent: profile.userAgent,
            origin: host,
            allowProgressive: profile.isProgressiveFallback
        )
    }

    // MARK: - Stream Header Matching (match fetch headers to the URL's `c=` minting client)

    public static func mediaHeaders(for streamURL: URL, fallbackUA: String, origin: String) -> [String: String] {
        var ua = fallbackUA
        if let comps = URLComponents(url: streamURL, resolvingAgainstBaseURL: false),
           let clientParam = comps.queryItems?.first(where: { $0.name == "c" })?.value?.uppercased() {
            if let matched = profiles.first(where: { $0.name == clientParam }) {
                ua = matched.userAgent
            }
        }
        return [
            "User-Agent": ua,
            "Origin": origin,
            "Referer": "\(origin)/"
        ]
    }

    /// LastWave-iOS `isGone`: errors that hold for every client (don't waste loops).
    public static func isPermanentRefusal(_ reason: String) -> Bool {
        let lower = reason.lowercased()
        let markers = [
            "video has been removed", "video has been deleted", "video was removed", "video was deleted",
            "this video is private", "this is a private video", "not available in your country",
            "blocked in your country", "copyright claim", "account associated with this video has been terminated"
        ]
        return markers.contains { lower.contains($0) }
    }

    /// LastWave-iOS `detour`: deprioritize auto-dubs and DRC ("stable volume") tracks.
    private static func detourRank(_ format: [String: Any]) -> Int {
        var rank = 0
        if let track = format["audioTrack"] as? [String: Any] {
            let isDefault = (track["audioIsDefault"] as? Bool) ?? true
            if !isDefault { rank += 2 }
        }
        if let xtags = format["xtags"] as? String, xtags.contains("drc=1") {
            rank += 1
        }
        return rank
    }

    public static func parsePlayerResponse(
        json: [String: Any],
        videoId: String,
        sourceLabel: String,
        userAgent: String,
        origin: String,
        allowProgressive: Bool = false
    ) throws -> ResolvedStream {
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            let reason = (playability["reason"] as? String) ?? status
            if reason.localizedCaseInsensitiveContains("bot") || reason.localizedCaseInsensitiveContains("reloaded") {
                throw StreamBridgeError.botCheckRequired("\(sourceLabel): \(reason)")
            }
            if status == "LOGIN_REQUIRED" || reason.localizedCaseInsensitiveContains("sign in") {
                throw StreamBridgeError.loginRequired("\(sourceLabel): \(reason)")
            }
            throw StreamBridgeError.apiError("\(sourceLabel): \(reason)")
        }

        guard let streamingData = json["streamingData"] as? [String: Any] else {
            throw StreamBridgeError.apiError("\(sourceLabel): missing streamingData")
        }

        var loudnessDb: Double?
        if let playerConfig = json["playerConfig"] as? [String: Any],
           let audioConfig = playerConfig["audioConfig"] as? [String: Any] {
            loudnessDb = audioConfig["loudnessDb"] as? Double
        }

        let expiresIn = (streamingData["expiresInSeconds"] as? String).flatMap(Double.init) ?? 18000
        let adaptive = (streamingData["adaptiveFormats"] as? [[String: Any]]) ?? []
        let progressive = allowProgressive ? ((streamingData["formats"] as? [[String: Any]]) ?? []) : []

        let aacAudio = adaptive.filter { fmt in
            let mime = (fmt["mimeType"] as? String) ?? ""
            return mime.contains("audio/mp4")
        }
        let progMP4 = progressive.filter { fmt in
            let mime = (fmt["mimeType"] as? String) ?? ""
            return mime.contains("video/mp4")
        }
        let allCandidates = aacAudio + progMP4

        let direct = allCandidates.filter { fmt in
            guard let urlStr = fmt["url"] as? String, !urlStr.isEmpty else { return false }
            return true
        }

        guard !direct.isEmpty else {
            let hasCipher = adaptive.contains { ($0["signatureCipher"] as? String) != nil || ($0["cipher"] as? String) != nil }
            if hasCipher { throw StreamBridgeError.cipheredFormat }
            throw StreamBridgeError.apiError("\(sourceLabel): no direct audio/mp4 format")
        }

        // LastWave-iOS ranking: real master (detour=0) first, then highest bitrate (itag 141 > 140 > 139)
        let ranked = direct.sorted { lhs, rhs in
            let dL = detourRank(lhs)
            let dR = detourRank(rhs)
            if dL != dR { return dL < dR }
            let bL = (lhs["averageBitrate"] as? Int) ?? (lhs["bitrate"] as? Int) ?? 0
            let bR = (rhs["averageBitrate"] as? Int) ?? (rhs["bitrate"] as? Int) ?? 0
            return bL > bR
        }

        let chosen = ranked[0]
        guard let urlStr = chosen["url"] as? String, let streamURL = URL(string: urlStr) else {
            throw StreamBridgeError.apiError("\(sourceLabel): invalid stream URL")
        }

        let itag = chosen["itag"] as? Int ?? 0
        let mime = (chosen["mimeType"] as? String)?.components(separatedBy: ";").first ?? "audio/mp4"
        let bitrate = ((chosen["averageBitrate"] as? Int) ?? (chosen["bitrate"] as? Int) ?? 128000) / 1000
        let durationSec = ((chosen["approxDurationMs"] as? String).flatMap(Double.init) ?? 0) / 1000.0
        let contentLen = (chosen["contentLength"] as? String).flatMap(Int64.init) ?? 0

        var matchedTitle = ""
        var matchedArtist = ""
        var artworkUrl = ""
        if let details = json["videoDetails"] as? [String: Any] {
            matchedTitle = (details["title"] as? String) ?? ""
            matchedArtist = (details["author"] as? String) ?? ""
            if let thumbs = (details["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]],
               let bestThumb = thumbs.last?["url"] as? String {
                artworkUrl = bestThumb
            }
        }

        // Match User-Agent to the `c=` client encoded in the URL
        let headers = mediaHeaders(for: streamURL, fallbackUA: userAgent, origin: origin)
        let sizeNote = contentLen > 0 ? " · \(contentLen / 1024)KB" : ""

        return ResolvedStream(
            url: streamURL,
            headers: headers,
            provider: .innerTube,
            detail: "\(sourceLabel) · itag \(itag) · \(bitrate)kbps\(sizeNote)",
            matchedId: videoId,
            matchedTitle: matchedTitle,
            matchedArtist: matchedArtist,
            matchedDurationSec: durationSec,
            matchScore: 1.0,
            mimeType: mime,
            bitrateKbps: bitrate,
            loudnessDb: loudnessDb,
            expiresAt: Date().addingTimeInterval(max(300, expiresIn)),
            artworkUrl: artworkUrl
        )
    }
}
