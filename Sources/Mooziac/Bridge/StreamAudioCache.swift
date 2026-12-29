import Foundation

/// Persistent LRU disk audio cache mirroring Mooziac Android's `StreamCache` (`media_cache`).
///
/// Features:
/// - Stores downloaded audio files atomically (`.part` → final file) in `~/Library/Caches/<bundle>/media_cache`.
/// - Adjustable LRU limit (`128 / 256 / 512 / 1024 / 2048 MiB`, default `512 MiB`).
/// - Quality-upgrade aware: a higher-quality stream (e.g. Muzo 24-bit FLAC) replaces a lower-quality cached file (e.g. 129k AAC).
/// - Zero extra API credits & instant seekable playback on replay (also eliminates progressive FLAC seek decode errors).
public final class StreamAudioCache {
    public static let shared = StreamAudioCache()
    public static let limitOptionsMiB = [128, 256, 512, 1024, 2048]
    private static let limitKey = "Mooziac_StreamCacheMiB"

    public struct Entry: Codable {
        public let videoId: String
        public let fileName: String
        public let sizeBytes: Int64
        public var lastTouch: TimeInterval
        public let provider: StreamProviderKind
        public let detail: String
        public let mimeType: String
        public let bitrateKbps: Int
        public let sampleRateHz: Int
        public let bitDepth: Int
        public let durationSec: Double
        public let title: String
        public let artist: String
        public let artworkUrl: String
        public let qualityScore: Double
        public let addonId: String
    }

    private let lock = NSLock()
    private let fm = FileManager.default
    private let cacheDir: URL
    private let indexURL: URL
    private var entries: [String: Entry] = [:]
    private var inFlightDownloads = Set<String>()
    private let downloadSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    public var limitMiB: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: Self.limitKey)
            return Self.limitOptionsMiB.contains(v) ? v : 512
        }
        set {
            let clamped = Self.limitOptionsMiB.contains(newValue) ? newValue : 512
            UserDefaults.standard.set(clamped, forKey: Self.limitKey)
            lock.withLock { trimLocked(incomingBytes: 0) }
        }
    }

    public var totalSizeBytes: Int64 {
        lock.withLock { entries.values.reduce(0) { $0 + $1.sizeBytes } }
    }

    public var trackCount: Int {
        lock.withLock { entries.count }
    }

    public var formattedSummary: String {
        let bytes = totalSizeBytes
        let mb = Double(bytes) / (1024.0 * 1024.0)
        let count = trackCount
        return String(format: "%.1f MB / %d MB · %d song%@", mb, limitMiB, count, count == 1 ? "" : "s")
    }

    private init() {
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let bundle = Bundle.main.bundleIdentifier ?? "app.mooziac.mac.bridgelab"
        self.cacheDir = base.appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("media_cache", isDirectory: true)
        self.indexURL = cacheDir.appendingPathComponent("index.json")
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        loadIndex()
    }

    // MARK: - Lookup

    /// Returns a playable `file://` `ResolvedStream` if `videoId` is cached on disk.
    public func cachedStream(for videoId: String) -> ResolvedStream? {
        guard !videoId.isEmpty else { return nil }
        return lock.withLock {
            guard var entry = entries[videoId] else { return nil }
            let fileURL = cacheDir.appendingPathComponent(entry.fileName)
            guard fm.fileExists(atPath: fileURL.path) else {
                entries.removeValue(forKey: videoId)
                saveIndexLocked()
                return nil
            }
            entry.lastTouch = Date().timeIntervalSince1970
            entries[videoId] = entry
            saveIndexLocked()

            var stream = ResolvedStream(
                url: fileURL,
                headers: [:],
                provider: entry.provider,
                detail: entry.detail.contains("cached") ? entry.detail : "\(entry.detail) · disk cache",
                matchedId: entry.videoId,
                matchedTitle: entry.title,
                matchedArtist: entry.artist,
                matchedDurationSec: entry.durationSec,
                mimeType: entry.mimeType,
                bitrateKbps: entry.bitrateKbps,
                resolvedAt: Date(),
                // Disk files never expire like signed HTTP URLs.
                expiresAt: Date().addingTimeInterval(365 * 24 * 3600),
                probeStatus: 200,
                artworkUrl: entry.artworkUrl,
                totalBytes: entry.sizeBytes,
                actualKbps: entry.durationSec > 1 ? (Double(entry.sizeBytes) * 8.0 / (entry.durationSec * 1000.0)) : Double(entry.bitrateKbps)
            )
            stream.sampleRateHz = entry.sampleRateHz
            stream.bitDepth = entry.bitDepth
            stream.addonId = entry.addonId
            return stream
        }
    }

    public func cachedQualityScore(for videoId: String) -> Double? {
        guard !videoId.isEmpty else { return nil }
        return lock.withLock { entries[videoId]?.qualityScore }
    }

    // MARK: - Background Caching

    /// Downloads `stream` atomically into `media_cache` in the background.
    /// Skips files that already exist locally at equal or higher quality.
    public func cacheInBackground(stream: ResolvedStream, query: StreamQuery) {
        let vid = !query.videoId.isEmpty ? query.videoId : stream.matchedId
        guard !vid.isEmpty, !stream.url.isFileURL, stream.provider != .webView else { return }

        let shouldStart: Bool = lock.withLock {
            if inFlightDownloads.contains(vid) { return false }
            if let existing = entries[vid], existing.qualityScore >= stream.qualityScore {
                let fileURL = cacheDir.appendingPathComponent(existing.fileName)
                if fm.fileExists(atPath: fileURL.path) { return false }
            }
            inFlightDownloads.insert(vid)
            return true
        }
        guard shouldStart else { return }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { _ = self.inFlightDownloads.remove(vid) } }

            let ext = Self.fileExtension(for: stream.mimeType)
            let safeVid = vid.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
            let fileName = "\(safeVid)_\(stream.provider.badge.lowercased()).\(ext)"
            let finalURL = self.cacheDir.appendingPathComponent(fileName)
            let partURL = self.cacheDir.appendingPathComponent(fileName + ".part")
            try? self.fm.removeItem(at: partURL)

            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }

            do {
                let (tempURL, resp) = try await self.downloadSession.download(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    try? self.fm.removeItem(at: tempURL)
                    return
                }
                let attrs = try? self.fm.attributesOfItem(atPath: tempURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                // Ignore tiny error payloads or absurdly large files (> 180 MB for a single song).
                guard size > 64 * 1024, size < 180 * 1024 * 1024 else {
                    try? self.fm.removeItem(at: tempURL)
                    return
                }

                try? self.fm.moveItem(at: tempURL, to: partURL)
                try? self.fm.removeItem(at: finalURL)
                try self.fm.moveItem(at: partURL, to: finalURL)

                let entry = Entry(
                    videoId: vid,
                    fileName: fileName,
                    sizeBytes: size,
                    lastTouch: Date().timeIntervalSince1970,
                    provider: stream.provider,
                    detail: stream.detail.replacingOccurrences(of: " · disk cache", with: ""),
                    mimeType: stream.mimeType,
                    bitrateKbps: stream.bitrateKbps,
                    sampleRateHz: stream.sampleRateHz,
                    bitDepth: stream.bitDepth,
                    durationSec: stream.matchedDurationSec > 1 ? stream.matchedDurationSec : query.durationSec,
                    title: !stream.matchedTitle.isEmpty ? stream.matchedTitle : query.title,
                    artist: !stream.matchedArtist.isEmpty ? stream.matchedArtist : query.artist,
                    artworkUrl: stream.artworkUrl,
                    qualityScore: stream.qualityScore,
                    addonId: stream.addonId
                )

                self.lock.withLock {
                    if let old = self.entries[vid], old.fileName != fileName {
                        try? self.fm.removeItem(at: self.cacheDir.appendingPathComponent(old.fileName))
                    }
                    self.entries[vid] = entry
                    self.trimLocked(incomingBytes: 0)
                    self.saveIndexLocked()
                }
                let mb = Double(size) / (1024.0 * 1024.0)
                BridgeIssueLogger.shared.info("DISK_CACHE", String(format: "Saved vid='%@' %@ (%@ · %.1fMB) total=%@", vid, stream.provider.badge, stream.qualitySummary, mb, self.formattedSummary))
            } catch {
                try? self.fm.removeItem(at: partURL)
            }
        }
    }

    // MARK: - Management

    public func clear() {
        lock.withLock {
            for e in entries.values {
                try? fm.removeItem(at: cacheDir.appendingPathComponent(e.fileName))
            }
            entries.removeAll()
            saveIndexLocked()
        }
        // Clean any leftover orphan `.part` files too.
        if let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
            for f in files where f.lastPathComponent != "index.json" {
                try? fm.removeItem(at: f)
            }
        }
        BridgeIssueLogger.shared.info("DISK_CACHE", "Cleared stream audio cache")
    }

    public func remove(videoId: String) {
        lock.withLock {
            guard let old = entries.removeValue(forKey: videoId) else { return }
            try? fm.removeItem(at: cacheDir.appendingPathComponent(old.fileName))
            saveIndexLocked()
        }
    }

    private func trimLocked(incomingBytes: Int64) {
        let limitBytes = Int64(limitMiB) * 1024 * 1024
        var current = entries.values.reduce(Int64(0)) { $0 + $1.sizeBytes }
        guard current + incomingBytes > limitBytes else { return }

        let oldestFirst = entries.values.sorted { $0.lastTouch < $1.lastTouch }
        for e in oldestFirst {
            if current + incomingBytes <= limitBytes { break }
            try? fm.removeItem(at: cacheDir.appendingPathComponent(e.fileName))
            entries.removeValue(forKey: e.videoId)
            current -= e.sizeBytes
        }
        saveIndexLocked()
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        lock.withLock {
            entries = decoded.filter { fm.fileExists(atPath: cacheDir.appendingPathComponent($0.value.fileName).path) }
            trimLocked(incomingBytes: 0)
        }
    }

    private func saveIndexLocked() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static func fileExtension(for mime: String) -> String {
        let m = mime.lowercased()
        if m.contains("flac") { return "flac" }
        if m.contains("alac") { return "m4a" }
        if m.contains("wav") { return "wav" }
        if m.contains("aiff") { return "aiff" }
        if m.contains("opus") || m.contains("webm") { return "opus" }
        if m.contains("mpeg") || m.contains("mp3") { return "mp3" }
        return "m4a"
    }
}
