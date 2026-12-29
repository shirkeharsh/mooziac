import Foundation

public enum StreamProviderKind: String, CaseIterable, Codable {
    case jioSaavn = "JioSaavn"
    case innerTube = "InnerTube"
    case webView = "WebView"
    case addon = "Addon"

    public var badge: String {
        switch self {
        case .jioSaavn: return "SAAVN"
        case .innerTube: return "INNERTUBE"
        case .webView: return "WEBVIEW"
        case .addon: return "ADDON"
        }
    }
}

public enum StreamRoutingMode: String, CaseIterable {
    case auto = "auto"
    case jioSaavnFirst = "jiosaavn_first"
    case innerTubeFirst = "innertube_first"

    public var displayName: String {
        switch self {
        case .auto: return "Auto (Auth-Aware)"
        case .jioSaavnFirst: return "JioSaavn First"
        case .innerTubeFirst: return "InnerTube First"
        }
    }
}

public struct StreamQuery {
    public var videoId: String
    public var title: String
    public var artist: String
    public var durationSec: Double
    public var preferHighQuality: Bool
    public var allowWebViewFallback: Bool

    public init(
        videoId: String = "",
        title: String = "",
        artist: String = "",
        durationSec: Double = 0,
        preferHighQuality: Bool = true,
        allowWebViewFallback: Bool = true
    ) {
        self.videoId = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.durationSec = durationSec
        self.preferHighQuality = preferHighQuality
        self.allowWebViewFallback = allowWebViewFallback
    }

    public var displayLabel: String {
        if !title.isEmpty && !artist.isEmpty { return "\(title) — \(artist)" }
        if !title.isEmpty { return title }
        return videoId
    }
}

public struct ResolvedStream {
    public let url: URL
    public let headers: [String: String]
    public let provider: StreamProviderKind
    public let detail: String
    public let matchedId: String
    public let matchedTitle: String
    public let matchedArtist: String
    public let matchedDurationSec: Double
    public let matchScore: Double
    public let mimeType: String
    public let bitrateKbps: Int
    public let loudnessDb: Double?
    public let resolvedAt: Date
    public let expiresAt: Date
    public let probeStatus: Int
    public let artworkUrl: String
    public let totalBytes: Int64
    public let actualKbps: Double
    /// Reported by addons; 0 when unknown.
    public var sampleRateHz = 0
    public var bitDepth = 0
    /// Specific addon ID when `provider == .addon` (enables per-addon fallback when multiple addons exist).
    public var addonId = ""
    /// Human-readable reason if a fallback occurred (e.g. selected addon failed / timed out).
    public var fallbackReason = ""
    /// Round-trip resolve latency in milliseconds.
    public var resolveLatencyMs = 0

    public var isLossless: Bool {
        let m = mimeType.lowercased()
        return m.contains("flac") || m.contains("alac") || m.contains("wav") || m.contains("aiff") || m.contains("pcm")
    }

    public var effectiveKbps: Double {
        actualKbps > 1 ? actualKbps : Double(bitrateKbps)
    }

    /// Clean codec name without raw container labels (never displays MP4 / M4A / WEBM).
    public var displayCodec: String {
        let m = mimeType.lowercased()
        if m.contains("flac") { return "FLAC" }
        if m.contains("alac") { return "ALAC" }
        if m.contains("wav") || m.contains("pcm") { return "WAV" }
        if m.contains("aiff") { return "AIFF" }
        if m.contains("opus") || m.contains("webm") || m.contains("ogg") { return "Opus" }
        if m.contains("mp3") || m.contains("mpeg") { return "MP3" }
        if m.contains("mp4") || m.contains("m4a") || m.contains("aac") { return "AAC" }
        return isLossless ? "FLAC" : "AAC"
    }

    public var qualityTier: String {
        if isLossless && (bitDepth >= 24 || sampleRateHz > 48_000) { return "Hi-Res Lossless" }
        if isLossless { return "Lossless" }
        if effectiveKbps >= 250 { return "High" }
        return "Standard"
    }

    public var activeSourceDisplayName: String {
        switch provider {
        case .addon:
            let parts = detail.components(separatedBy: " · ")
            return parts.first?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? parts[0] : "Addon"
        case .jioSaavn:
            return "JioSaavn"
        case .innerTube:
            return "YouTube Music"
        case .webView:
            return "WebView Fallback"
        }
    }

    /// Unified quality score used to pick the highest-quality stream across all addons, JioSaavn, and InnerTube.
    public var qualityScore: Double {
        let m = mimeType.lowercased()
        if isLossless {
            // Lossless always beats lossy. Rank by bit depth, then sample rate, then bitrate.
            return 10_000.0
                + Double(bitDepth) * 100.0
                + Double(sampleRateHz) / 100.0
                + effectiveKbps
                + providerTieBreaker
        }
        let codecBase: Double
        if m.contains("opus") || m.contains("webm") {
            codecBase = 1_010.0
        } else if m.contains("mp3") || m.contains("mpeg") {
            codecBase = 900.0
        } else {
            codecBase = 1_000.0
        }
        return codecBase
            + effectiveKbps
            + Double(sampleRateHz) / 1_000.0
            + providerTieBreaker
    }

    private var providerTieBreaker: Double {
        switch provider {
        case .addon: return 0.5
        case .jioSaavn: return 0.2
        case .innerTube: return 0.0
        case .webView: return -100.0
        }
    }

    public var qualitySummary: String {
        var parts = [displayCodec]
        if bitDepth > 0 { parts.append("\(bitDepth)-bit") }
        if sampleRateHz > 0 { parts.append(String(format: "%gkHz", Double(sampleRateHz) / 1000.0)) }
        let kbps = Int(effectiveKbps.rounded())
        if kbps > 0 { parts.append("\(kbps) kbps") }
        return parts.joined(separator: " · ")
    }

    public var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }

    public init(
        url: URL,
        headers: [String: String] = [:],
        provider: StreamProviderKind,
        detail: String,
        matchedId: String = "",
        matchedTitle: String = "",
        matchedArtist: String = "",
        matchedDurationSec: Double = 0,
        matchScore: Double = 1.0,
        mimeType: String = "audio/mp4",
        bitrateKbps: Int = 128,
        loudnessDb: Double? = nil,
        resolvedAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(3600),
        probeStatus: Int = 0,
        artworkUrl: String = "",
        totalBytes: Int64 = 0,
        actualKbps: Double = 0
    ) {
        self.url = url
        self.headers = headers
        self.provider = provider
        self.detail = detail
        self.matchedId = matchedId
        self.matchedTitle = matchedTitle
        self.matchedArtist = matchedArtist
        self.matchedDurationSec = matchedDurationSec
        self.matchScore = matchScore
        self.mimeType = mimeType
        self.bitrateKbps = bitrateKbps
        self.loudnessDb = loudnessDb
        self.resolvedAt = resolvedAt
        self.expiresAt = expiresAt
        self.probeStatus = probeStatus
        self.artworkUrl = artworkUrl
        self.totalBytes = totalBytes
        self.actualKbps = actualKbps
    }
}

public struct BridgeAttemptLog {
    public let provider: StreamProviderKind
    public let detail: String
    public let ok: Bool
    public let reason: String
    public let latencyMs: Int
    public let probeStatus: Int?
    public let timestamp: Date

    public init(
        provider: StreamProviderKind,
        detail: String,
        ok: Bool,
        reason: String,
        latencyMs: Int,
        probeStatus: Int? = nil,
        timestamp: Date = Date()
    ) {
        self.provider = provider
        self.detail = detail
        self.ok = ok
        self.reason = reason
        self.latencyMs = latencyMs
        self.probeStatus = probeStatus
        self.timestamp = timestamp
    }
}

public struct BridgeResolutionResult {
    public let query: StreamQuery
    public let stream: ResolvedStream?
    public let webViewFallbackVideoId: String?
    public let attempts: [BridgeAttemptLog]
    public let usedAuthCookies: Bool
    public let usedTokenBridge: Bool
    public let totalMs: Int
    public let routingMode: StreamRoutingMode
    /// Lower-ranked candidate streams ready for instant 0ms failover.
    public let fallbackStreams: [ResolvedStream]

    public init(
        query: StreamQuery,
        stream: ResolvedStream?,
        webViewFallbackVideoId: String?,
        attempts: [BridgeAttemptLog],
        usedAuthCookies: Bool,
        usedTokenBridge: Bool,
        totalMs: Int,
        routingMode: StreamRoutingMode,
        fallbackStreams: [ResolvedStream] = []
    ) {
        self.query = query
        self.stream = stream
        self.webViewFallbackVideoId = webViewFallbackVideoId
        self.attempts = attempts
        self.usedAuthCookies = usedAuthCookies
        self.usedTokenBridge = usedTokenBridge
        self.totalMs = totalMs
        self.routingMode = routingMode
        self.fallbackStreams = fallbackStreams
    }
}

public enum StreamBridgeError: LocalizedError {
    case emptyQuery
    case noMatch(String)
    case apiError(String)
    case cipheredFormat
    case loginRequired(String)
    case botCheckRequired(String)
    case probeFailed(Int)
    case timeout
    case decryptFailed

    public var errorDescription: String? {
        switch self {
        case .emptyQuery: return "Empty track query"
        case .noMatch(let msg): return msg
        case .apiError(let msg): return msg
        case .cipheredFormat: return "Stream URL is ciphered"
        case .loginRequired(let msg): return "Login required: \(msg)"
        case .botCheckRequired(let msg): return "Bot/PoToken check: \(msg)"
        case .probeFailed(let code): return "Range probe failed (HTTP \(code))"
        case .timeout: return "Request timed out"
        case .decryptFailed: return "Failed to decrypt JioSaavn media URL"
        }
    }
}
