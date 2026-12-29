import Foundation

/// Unified 3-tier playback resolver:
///   - JioSaavn (strict title/artist/duration match, DES-ECB decrypt, 320kbps)
///   - InnerTube (multi-client rotation: VISIONOS -> ANDROID_VR -> IOS_MUSIC -> IOS -> WEB_REMIX)
///   - WebView (shared cookie auth + visitorData/sts token gen + in-page fetch + last-resort playback)
///
/// Every candidate stream URL is verified with a 1-byte HTTP Range probe before returning.
public final class StreamBridgeResolver {
    public static let shared = StreamBridgeResolver()

    private let probeSession: URLSession
    private struct CachedStreamEntry {
        let stream: ResolvedStream
        let fallbackStreams: [ResolvedStream]
        let cachedAt: TimeInterval
    }
    private static let maxCacheEntries = 60
    private static let cacheTTLSeconds: TimeInterval = 3 * 3600 // safely before YouTube URL expiry
    private var streamCache: [String: CachedStreamEntry] = [:]
    private let cacheLock = NSLock()
    private var inFlightDirect: [String: Task<ResolvedStream?, Never>] = [:]
    private let inFlightLock = NSLock()

    public var routingMode: StreamRoutingMode {
        get {
            let raw = UserDefaults.standard.string(forKey: "MooziacBridgeLab_RoutingMode") ?? StreamRoutingMode.auto.rawValue
            return StreamRoutingMode(rawValue: raw) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "MooziacBridgeLab_RoutingMode")
        }
    }

    public var isHookEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "MooziacBridgeLab_HookEnabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "MooziacBridgeLab_HookEnabled")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "MooziacBridgeLab_HookEnabled")
        }
    }

    /// JioSaavn is OFF by default — relies 100% on InnerTube (natural lip-sync, single source)
    /// unless the user explicitly enables JioSaavn in Menu Bar settings.
    public var isJioSaavnEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "MooziacBridgeLab_JioSaavnEnabled")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "MooziacBridgeLab_JioSaavnEnabled")
            clearCaches()
        }
    }

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.5
        config.timeoutIntervalForResource = 5.0
        self.probeSession = URLSession(configuration: config)
    }

    public func clearCaches() {
        cacheLock.lock()
        streamCache.removeAll()
        cacheLock.unlock()
        JioSaavnProvider.shared.clearCache()
    }

    public func invalidate(videoId: String) {
        guard !videoId.isEmpty else { return }
        cacheLock.lock()
        streamCache.removeValue(forKey: videoId)
        cacheLock.unlock()
    }

    // MARK: - Free-form Input Parser (URL, videoId, or "Song Artist")

    public func parseQuery(rawInput: String) async -> StreamQuery {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return StreamQuery() }

        // 1. Check if YouTube URL or exact 11-char videoId
        if let extractedId = Self.extractYouTubeVideoId(from: trimmed) {
            var q = StreamQuery(videoId: extractedId)
            if let meta = await fetchOEmbedMetadata(videoId: extractedId) {
                q.title = meta.title
                q.artist = meta.author
            }
            return q
        }

        // 2. Split "Title - Artist" if user typed a separator
        var title = trimmed
        var artist = ""
        if let range = trimmed.range(of: " - ") {
            title = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            artist = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var query = StreamQuery(title: title, artist: artist)

        // 3. Try resolving YouTube metadata so InnerTube + WebView fallback also work seamlessly
        if let ytmMatch = await searchTopTrackOnYouTube(query: trimmed) {
            query.videoId = ytmMatch.videoId
            if !ytmMatch.title.isEmpty { query.title = ytmMatch.title }
            if !ytmMatch.artist.isEmpty { query.artist = ytmMatch.artist }
            query.durationSec = Self.parseDurationSeconds(ytmMatch.duration)
        }

        return query
    }

    // MARK: - Side-by-Side Comparison (JioSaavn + InnerTube in parallel)

    public struct ProviderProbeResult {
        public let provider: StreamProviderKind
        public let stream: ResolvedStream?
        public let errorReason: String?
        public let latencyMs: Int
        public let attempts: [BridgeAttemptLog]
    }

    public struct ComparisonResult {
        public let query: StreamQuery
        public let jioSaavn: ProviderProbeResult
        public let innerTube: ProviderProbeResult
        public let usedAuthCookies: Bool
        public let totalMs: Int
    }

    public func compareBoth(query inputQuery: StreamQuery) async -> ComparisonResult {
        let start = Date()
        var query = inputQuery
        let auth = await WebViewTokenBridge.shared.fetchAuthSnapshot()

        if !query.videoId.isEmpty && query.title.isEmpty {
            if let meta = await fetchOEmbedMetadata(videoId: query.videoId) {
                query.title = meta.title
                query.artist = meta.author
            }
        }

        let querySnapshot = query
        let saavnEnabled = self.isJioSaavnEnabled
        async let saavnTask: ProviderProbeResult = saavnEnabled
            ? probeJioSaavnOnly(query: querySnapshot)
            : ProviderProbeResult(provider: .jioSaavn, stream: nil, errorReason: "Disabled in Menu Bar settings (InnerTube-only mode)", latencyMs: 0, attempts: [])
        async let ytTask = probeInnerTubeOnly(query: querySnapshot, auth: auth)

        let (saavnRes, ytRes) = await (saavnTask, ytTask)
        let total = elapsedMs(since: start)

        // Compute real measured kbps from Content-Range total bytes × 8 / duration (catches fake 320kbps!)
        async let realSaavn = measureStream(saavnRes.stream, fallbackDuration: querySnapshot.durationSec)
        async let realYT = measureStream(ytRes.stream, fallbackDuration: querySnapshot.durationSec)
        let (saavnMeasured, ytMeasured) = await (realSaavn, realYT)

        let finalSaavn = ProviderProbeResult(provider: saavnRes.provider, stream: saavnMeasured, errorReason: saavnRes.errorReason, latencyMs: saavnRes.latencyMs, attempts: saavnRes.attempts)
        let finalYT = ProviderProbeResult(provider: ytRes.provider, stream: ytMeasured, errorReason: ytRes.errorReason, latencyMs: ytRes.latencyMs, attempts: ytRes.attempts)

        if let s = finalSaavn.stream { setCached(s, for: querySnapshot.videoId) }
        if finalSaavn.stream == nil, let y = finalYT.stream { setCached(y, for: querySnapshot.videoId) }

        let sDesc = finalSaavn.stream.map {
            let real = $0.actualKbps > 1 ? String(format: "REAL %.0fkbps (%.1fMB)", $0.actualKbps, Double($0.totalBytes) / (1024 * 1024)) : "\($0.bitrateKbps)kbps"
            return "\(real) · \($0.detail) · HTTP \($0.probeStatus)"
        } ?? "FAIL: \(finalSaavn.errorReason ?? "none")"
        let yDesc = finalYT.stream.map {
            let real = $0.actualKbps > 1 ? String(format: "REAL %.0fkbps (%.1fMB)", $0.actualKbps, Double($0.totalBytes) / (1024 * 1024)) : "\($0.bitrateKbps)kbps"
            return "\(real) · \($0.detail) · HTTP \($0.probeStatus)"
        } ?? "FAIL: \(finalYT.errorReason ?? "none")"
        BridgeIssueLogger.shared.info("COMPARE", "query='\(querySnapshot.displayLabel)' vid='\(querySnapshot.videoId)' auth=\(auth.isSignedIn) total=\(total)ms | SAAVN=[\(sDesc) (\(finalSaavn.latencyMs)ms)] | INNERTUBE=[\(yDesc) (\(finalYT.latencyMs)ms)]")

        return ComparisonResult(
            query: querySnapshot,
            jioSaavn: finalSaavn,
            innerTube: finalYT,
            usedAuthCookies: auth.isSignedIn,
            totalMs: total
        )
    }

    private func measureStream(_ stream: ResolvedStream?, fallbackDuration: Double) async -> ResolvedStream? {
        guard let s = stream else { return nil }
        let totalBytes = await fetchTotalBytes(url: s.url, headers: s.headers)
        let dur = s.matchedDurationSec > 10 ? s.matchedDurationSec : fallbackDuration
        let actualKbps = (totalBytes > 0 && dur > 10)
            ? (Double(totalBytes) * 8.0) / (dur * 1000.0)
            : Double(s.bitrateKbps)
        return ResolvedStream(
            url: s.url,
            headers: s.headers,
            provider: s.provider,
            detail: s.detail,
            matchedId: s.matchedId,
            matchedTitle: s.matchedTitle,
            matchedArtist: s.matchedArtist,
            matchedDurationSec: s.matchedDurationSec,
            matchScore: s.matchScore,
            mimeType: s.mimeType,
            bitrateKbps: s.bitrateKbps,
            loudnessDb: s.loudnessDb,
            resolvedAt: s.resolvedAt,
            expiresAt: s.expiresAt,
            probeStatus: s.probeStatus,
            artworkUrl: s.artworkUrl,
            totalBytes: totalBytes,
            actualKbps: actualKbps
        )
    }

    private func fetchTotalBytes(url: URL, headers: [String: String]) async -> Int64 {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let (_, resp) = try? await probeSession.data(for: req),
              let http = resp as? HTTPURLResponse else { return 0 }
        // Parse "Content-Range: bytes 0-0/TOTAL"
        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = cr.lastIndex(of: "/"),
           let total = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces)) {
            return total
        }
        if let cl = http.value(forHTTPHeaderField: "Content-Length"),
           let len = Int64(cl), len > 1000 {
            return len
        }
        return 0
    }

    private func probeJioSaavnOnly(query: StreamQuery) async -> ProviderProbeResult {
        let start = Date()
        var logs: [BridgeAttemptLog] = []
        let stream = await tryJioSaavn(query: query, attempts: &logs)
        let err = stream == nil ? (logs.last?.reason ?? "No match") : nil
        return ProviderProbeResult(provider: .jioSaavn, stream: stream, errorReason: err, latencyMs: elapsedMs(since: start), attempts: logs)
    }

    private func probeInnerTubeOnly(query: StreamQuery, auth: WebViewTokenBridge.AuthSnapshot) async -> ProviderProbeResult {
        let start = Date()
        var logs: [BridgeAttemptLog] = []
        let (stream, _) = await tryInnerTubeRotation(query: query, auth: auth, tokens: nil, attempts: &logs)
        let err = stream == nil ? (logs.last?.reason ?? "InnerTube failed") : nil
        return ProviderProbeResult(provider: .innerTube, stream: stream, errorReason: err, latencyMs: elapsedMs(since: start), attempts: logs)
    }

    public var lastFallbackReason: String = ""

    /// LastWave-style instant-start resolver:
    /// Gives enabled addons (especially a user-selected `preferredAddonId`) a fair window to resolve
    /// without letting JioSaavn bypass them, while preserving automatic fallback to keep playback live.
    public func resolveFastWithUpgrade(
        query inputQuery: StreamQuery,
        allowAddons: Bool = true,
        addonWaitBudgetMs: Int = 2500,
        onUpgrade: @escaping (ResolvedStream, [ResolvedStream], StreamQuery) -> Void
    ) async -> (result: BridgeResolutionResult, comparison: ComparisonResult?) {
        let overallStart = Date()
        var query = inputQuery
        let auth = await WebViewTokenBridge.shared.fetchAuthSnapshot()
        let activeMode = routingMode
        let preferredAddonId = AddonStreamProvider.shared.preferredAddonId
        let effectiveBudgetMs = preferredAddonId != nil ? max(addonWaitBudgetMs, 4000) : addonWaitBudgetMs

        if !query.videoId.isEmpty && query.title.isEmpty {
            if let meta = await fetchOEmbedMetadata(videoId: query.videoId) {
                query.title = meta.title
                query.artist = meta.author
            }
        }

        let videoSyncActive = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }

        // 0. Persistent disk audio cache (Android StreamCache parity): 0ms, offline-ready, 0 API quota!
        if !query.videoId.isEmpty, let diskStream = StreamAudioCache.shared.cachedStream(for: query.videoId) {
            let ms = elapsedMs(since: overallStart)
            let attempts = [BridgeAttemptLog(
                provider: diskStream.provider,
                detail: "disk · \(diskStream.detail)",
                ok: true,
                reason: "Disk cache hit (\(diskStream.qualitySummary))",
                latencyMs: ms,
                probeStatus: 200
            )]
            // If cached locally as lossy (e.g. YouTube 129k) and addons are ready, try upgrading silently to lossless FLAC.
            if allowAddons && activeMode != .innerTubeFirst && !diskStream.isLossless && AddonStreamProvider.shared.shouldTry(query) {
                let qCopy = query
                let currentScore = diskStream.qualityScore
                Task { [weak self] in
                    let lateAddons = await AddonStreamProvider.shared.resolveAll(query: qCopy)
                    guard let self, !lateAddons.isEmpty, !Task.isCancelled else { return }
                    let all = (lateAddons + [diskStream]).sorted { $0.qualityScore > $1.qualityScore }
                    let liveVideoSync = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }
                    if let best = self.selectWinner(from: all, mode: activeMode, videoSyncActive: liveVideoSync, youtubeDurationSec: diskStream.matchedDurationSec),
                       best.qualityScore > currentScore {
                        let nextFallbacks = all.filter { !self.sameCandidate($0, best) }
                        self.setCached(best, for: qCopy.videoId, fallbacks: nextFallbacks)
                        BridgeIssueLogger.shared.info("UPGRADE", "Disk-cached track upgraded → \(best.provider.badge):\(best.detail)[\(best.qualitySummary)]")
                        onUpgrade(best, nextFallbacks, qCopy)
                    }
                }
            }
            let res = BridgeResolutionResult(
                query: query,
                stream: diskStream,
                webViewFallbackVideoId: nil,
                attempts: attempts,
                usedAuthCookies: auth.isSignedIn,
                usedTokenBridge: false,
                totalMs: ms,
                routingMode: activeMode
            )
            return (logAndReturn(res), nil)
        }

        // Instant memory cache hit (0ms, 0 API credits).
        if !query.videoId.isEmpty, let entry = getCachedEntry(videoId: query.videoId) {
            let pool = ([entry.stream] + entry.fallbackStreams).filter { !$0.isExpired }
            if let top = selectWinner(from: pool, mode: activeMode, videoSyncActive: videoSyncActive, youtubeDurationSec: query.durationSec) {
                let fallbacks = pool.filter { !sameCandidate($0, top) }
                let ms = elapsedMs(since: overallStart)
                let attempts = [BridgeAttemptLog(
                    provider: top.provider,
                    detail: "cache · \(top.detail)",
                    ok: true,
                    reason: "Instant cache hit (\(top.qualitySummary), \(fallbacks.count) fallbacks)",
                    latencyMs: ms,
                    probeStatus: top.probeStatus
                )]
                // If cached winner isn't lossless and an addon is ready again (e.g. after a 429 or ingest),
                // retry addons silently in the background and hot-swap seamlessly if found!
                if allowAddons && activeMode != .innerTubeFirst && !top.isLossless && AddonStreamProvider.shared.shouldTry(query) {
                    let qCopy = query
                    let currentPool = pool
                    let currentScore = top.qualityScore
                    let ytDurCached = pool.first(where: { $0.provider == .innerTube })?.matchedDurationSec ?? qCopy.durationSec
                    Task { [weak self] in
                        let lateAddons = await AddonStreamProvider.shared.resolveAll(query: qCopy)
                        guard let self, !lateAddons.isEmpty, !Task.isCancelled else { return }
                        let all = (lateAddons + currentPool).sorted { $0.qualityScore > $1.qualityScore }
                        let liveVideoSync = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }
                        if let best = self.selectWinner(from: all, mode: activeMode, videoSyncActive: liveVideoSync, youtubeDurationSec: ytDurCached),
                           best.qualityScore > currentScore {
                            let nextFallbacks = all.filter { !self.sameCandidate($0, best) }
                            self.setCached(best, for: qCopy.videoId, fallbacks: nextFallbacks)
                            BridgeIssueLogger.shared.info("UPGRADE", "Cached track upgraded → \(best.provider.badge):\(best.detail)[\(best.qualitySummary)]")
                            onUpgrade(best, nextFallbacks, qCopy)
                        }
                    }
                }
                let res = BridgeResolutionResult(
                    query: query,
                    stream: top,
                    webViewFallbackVideoId: nil,
                    attempts: attempts,
                    usedAuthCookies: auth.isSignedIn,
                    usedTokenBridge: false,
                    totalMs: ms,
                    routingMode: activeMode,
                    fallbackStreams: fallbacks
                )
                return (logAndReturn(res), nil)
            }
        }

        let querySnapshot = query
        let tryAddons = allowAddons && activeMode != .innerTubeFirst && AddonStreamProvider.shared.shouldTry(querySnapshot)
        let trySaavn = isJioSaavnEnabled && activeMode != .innerTubeFirst && !(AddonStreamProvider.shared.strictAddonOnly && tryAddons)

        // Start fast direct tiers + addons concurrently.
        let addonStart = Date()
        let addonTask = Task<[ResolvedStream], Never> {
            guard tryAddons else { return [] }
            return await AddonStreamProvider.shared.resolveAll(query: querySnapshot)
        }
        async let saavnTask: ProviderProbeResult = trySaavn
            ? probeJioSaavnOnly(query: querySnapshot)
            : ProviderProbeResult(provider: .jioSaavn, stream: nil, errorReason: activeMode == .innerTubeFirst ? "InnerTube First mode" : (AddonStreamProvider.shared.strictAddonOnly ? "Skipped (Strict Addon Priority)" : "Disabled in settings"), latencyMs: 0, attempts: [])
        async let ytTask: ProviderProbeResult = probeInnerTubeDeduplicated(query: querySnapshot, auth: auth)

        let (saavnRes, ytRes) = await (saavnTask, ytTask)
        if Task.isCancelled {
            addonTask.cancel()
            return (BridgeResolutionResult(query: querySnapshot, stream: nil, webViewFallbackVideoId: nil, attempts: [], usedAuthCookies: auth.isSignedIn, usedTokenBridge: false, totalMs: elapsedMs(since: overallStart), routingMode: activeMode), nil)
        }

        let finalSaavn = ProviderProbeResult(provider: saavnRes.provider, stream: saavnRes.stream, errorReason: saavnRes.errorReason, latencyMs: saavnRes.latencyMs, attempts: saavnRes.attempts)
        let finalYT = ProviderProbeResult(provider: ytRes.provider, stream: ytRes.stream, errorReason: ytRes.errorReason, latencyMs: ytRes.latencyMs, attempts: ytRes.attempts)

        let directCandidates = [finalSaavn.stream, finalYT.stream].compactMap { $0 }.sorted { $0.qualityScore > $1.qualityScore }

        // Give enabled addons a fair budget (and >=4s when user picked a specific addon!) so JioSaavn doesn't steal playback.
        let elapsedSoFar = elapsedMs(since: addonStart)
        let remainingMs = directCandidates.isEmpty ? 4500 : max(0, effectiveBudgetMs - elapsedSoFar)

        var addonStreams: [ResolvedStream] = []
        var addonFinished = !tryAddons
        if tryAddons && remainingMs > 0 {
            if let resolved = await Self.awaitWithTimeout(task: addonTask, timeoutMs: remainingMs) {
                addonStreams = resolved
                addonFinished = true
            }
        }

        let ytDur = finalYT.stream?.matchedDurationSec ?? querySnapshot.durationSec
        let candidates = addonStreams + directCandidates
        let ranked = candidates.sorted { $0.qualityScore > $1.qualityScore }

        var attempts: [BridgeAttemptLog] = []
        if tryAddons && addonFinished {
            let addonMs = elapsedMs(since: addonStart)
            if addonStreams.isEmpty {
                attempts.append(BridgeAttemptLog(provider: .addon, detail: "resolveAll", ok: false, reason: AddonStreamProvider.shared.lastStatus, latencyMs: addonMs))
            } else {
                for a in addonStreams {
                    attempts.append(BridgeAttemptLog(provider: .addon, detail: a.detail, ok: true, reason: "\(a.qualitySummary) · score=\(Int(a.qualityScore))", latencyMs: addonMs))
                }
            }
        } else if tryAddons {
            attempts.append(BridgeAttemptLog(provider: .addon, detail: "background", ok: true, reason: "Fast-started direct audio; checking addons in background", latencyMs: elapsedMs(since: addonStart)))
        }
        attempts.append(contentsOf: finalSaavn.attempts)
        attempts.append(contentsOf: finalYT.attempts)

        let total = elapsedMs(since: overallStart)
        let comparison = ComparisonResult(
            query: querySnapshot,
            jioSaavn: finalSaavn,
            innerTube: finalYT,
            usedAuthCookies: auth.isSignedIn,
            totalMs: total
        )

        var fallbackReasonText = ""
        if tryAddons && addonFinished && addonStreams.isEmpty {
            fallbackReasonText = AddonStreamProvider.shared.lastStatus.isEmpty ? "Addon unavailable — used automatic fallback" : AddonStreamProvider.shared.lastStatus
        } else if tryAddons && !addonFinished {
            fallbackReasonText = "Checking addon in background"
        }
        self.lastFallbackReason = fallbackReasonText

        if var winner = selectWinner(from: ranked, mode: activeMode, videoSyncActive: videoSyncActive, youtubeDurationSec: ytDur) {
            if winner.provider != .addon && !fallbackReasonText.isEmpty {
                winner.fallbackReason = fallbackReasonText
            }
            let fallbacks = ranked.filter { !sameCandidate($0, winner) }
            setCached(winner, for: querySnapshot.videoId, fallbacks: fallbacks)

            // Keep slow addon lookup alive in background — seamlessly upgrade if it beats the fast-start stream!
            if tryAddons && !addonFinished {
                let fastWinnerScore = winner.qualityScore
                let currentPool = ranked
                Task { [weak self] in
                    let lateAddons = await addonTask.value
                    let addonMs = self?.elapsedMs(since: addonStart) ?? 0
                    guard let self, !Task.isCancelled else { return }
                    if lateAddons.isEmpty {
                        BridgeIssueLogger.shared.warn("ATTEMPT", "FAIL [ADDON] background (\(addonMs)ms) http=- :: \(AddonStreamProvider.shared.lastStatus)")
                        return
                    }
                    let all = (lateAddons + currentPool).sorted { $0.qualityScore > $1.qualityScore }
                    let liveVideoSync = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }
                    if let best = self.selectWinner(from: all, mode: activeMode, videoSyncActive: liveVideoSync, youtubeDurationSec: ytDur),
                       best.qualityScore > fastWinnerScore {
                        let nextFallbacks = all.filter { !self.sameCandidate($0, best) }
                        self.setCached(best, for: querySnapshot.videoId, fallbacks: nextFallbacks)
                        BridgeIssueLogger.shared.info("UPGRADE", "Late addon beat fast-start (\(addonMs)ms) → \(best.provider.badge):\(best.detail)[\(best.qualitySummary)]")
                        onUpgrade(best, nextFallbacks, querySnapshot)
                    }
                }
            }

            let summary = ranked.map { "\($0.provider.badge):\($0.detail)[\($0.qualitySummary),score=\(Int($0.qualityScore))]" }.joined(separator: " > ")
            BridgeIssueLogger.shared.info("BEST", "FAST query='\(querySnapshot.displayLabel)' vid='\(querySnapshot.videoId)' mode=\(activeMode.rawValue) videoSync=\(videoSyncActive) total=\(total)ms | \(summary)")

            let res = BridgeResolutionResult(
                query: querySnapshot,
                stream: winner,
                webViewFallbackVideoId: nil,
                attempts: attempts,
                usedAuthCookies: auth.isSignedIn,
                usedTokenBridge: false,
                totalMs: total,
                routingMode: activeMode,
                fallbackStreams: fallbacks
            )
            return (logAndReturn(res), comparison)
        }

        // Direct tiers failed — wait for addons or fall back to full resolve (only if NOT cancelled).
        addonTask.cancel()
        guard !Task.isCancelled else {
            return (BridgeResolutionResult(query: querySnapshot, stream: nil, webViewFallbackVideoId: nil, attempts: attempts, usedAuthCookies: auth.isSignedIn, usedTokenBridge: false, totalMs: total, routingMode: activeMode), comparison)
        }
        let fallbackRes = await resolve(query: querySnapshot, skipCache: true)
        return (fallbackRes, comparison)
    }

    /// Deduplicates concurrent InnerTube requests for the same `videoId` (e.g. preload + user click).
    private func probeInnerTubeDeduplicated(query: StreamQuery, auth: WebViewTokenBridge.AuthSnapshot) async -> ProviderProbeResult {
        guard !query.videoId.isEmpty else {
            return await probeInnerTubeOnly(query: query, auth: auth)
        }
        let vid = query.videoId
        let start = Date()
        let task: Task<ResolvedStream?, Never> = inFlightLock.withLock {
            if let existing = inFlightDirect[vid] { return existing }
            let created = Task<ResolvedStream?, Never> { [weak self] in
                guard let self else { return nil }
                let res = await self.probeInnerTubeOnly(query: query, auth: auth)
                return res.stream
            }
            inFlightDirect[vid] = created
            return created
        }
        let stream = await task.value
        inFlightLock.withLock { _ = inFlightDirect.removeValue(forKey: vid) }
        let ms = elapsedMs(since: start)
        if let stream {
            let log = BridgeAttemptLog(provider: .innerTube, detail: stream.detail, ok: true, reason: "\(stream.detail) · HTTP \(stream.probeStatus) (deduped)", latencyMs: ms, probeStatus: stream.probeStatus)
            return ProviderProbeResult(provider: .innerTube, stream: stream, errorReason: nil, latencyMs: ms, attempts: [log])
        }
        return ProviderProbeResult(provider: .innerTube, stream: nil, errorReason: Task.isCancelled ? "Cancelled" : "InnerTube failed", latencyMs: ms, attempts: [])
    }

    private static func awaitWithTimeout<T: Sendable>(task: Task<T, Never>, timeoutMs: Int) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(1, timeoutMs)) * 1_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Queries ALL enabled addons + JioSaavn (if enabled) + InnerTube in parallel,
    /// scores every valid stream by real audio quality (lossless > bit depth > sample rate > bitrate),
    /// protects A/V sync when video is actively shown, and returns lower-ranked streams as instant fallbacks.
    public func resolveBest(
        query inputQuery: StreamQuery,
        allowAddons: Bool = true,
        excludeProviders: Set<StreamProviderKind> = [],
        excludeAddonIds: Set<String> = [],
        skipCache: Bool = false
    ) async -> (result: BridgeResolutionResult, comparison: ComparisonResult?) {
        let overallStart = Date()
        var query = inputQuery
        let auth = await WebViewTokenBridge.shared.fetchAuthSnapshot()

        if !query.videoId.isEmpty && query.title.isEmpty {
            if let meta = await fetchOEmbedMetadata(videoId: query.videoId) {
                query.title = meta.title
                query.artist = meta.author
            }
        }

        let videoSyncActive = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }

        // Reuse cached ranked pool when valid (saves API credits & instant playback after preload).
        if !skipCache, !query.videoId.isEmpty,
           let entry = getCachedEntry(videoId: query.videoId) {
            let pool = ([entry.stream] + entry.fallbackStreams).filter { s in
                !s.isExpired && !excludeProviders.contains(s.provider) && (s.addonId.isEmpty || !excludeAddonIds.contains(s.addonId))
            }
            if let top = selectWinner(from: pool, videoSyncActive: videoSyncActive, youtubeDurationSec: query.durationSec) {
                let fallbacks = pool.filter { !sameCandidate($0, top) }
                let ms = elapsedMs(since: overallStart)
                let attempts = [BridgeAttemptLog(
                    provider: top.provider,
                    detail: "cache · \(top.detail)",
                    ok: true,
                    reason: "Best-quality cache hit (\(top.qualitySummary), \(fallbacks.count) fallbacks)",
                    latencyMs: ms,
                    probeStatus: top.probeStatus
                )]
                let res = BridgeResolutionResult(
                    query: query,
                    stream: top,
                    webViewFallbackVideoId: nil,
                    attempts: attempts,
                    usedAuthCookies: auth.isSignedIn,
                    usedTokenBridge: false,
                    totalMs: ms,
                    routingMode: routingMode,
                    fallbackStreams: fallbacks
                )
                return (logAndReturn(res), nil)
            }
        }

        let querySnapshot = query
        let tryAddons = allowAddons && !excludeProviders.contains(.addon) && AddonStreamProvider.shared.shouldTry(querySnapshot, excludeAddonIds: excludeAddonIds)
        let trySaavn = isJioSaavnEnabled && !excludeProviders.contains(.jioSaavn)
        let tryYT = !excludeProviders.contains(.innerTube)

        let addonStart = Date()
        async let addonTask: [ResolvedStream] = tryAddons
            ? AddonStreamProvider.shared.resolveAll(query: querySnapshot, excludeAddonIds: excludeAddonIds)
            : []
        async let saavnTask: ProviderProbeResult = trySaavn
            ? probeJioSaavnOnly(query: querySnapshot)
            : ProviderProbeResult(provider: .jioSaavn, stream: nil, errorReason: excludeProviders.contains(.jioSaavn) ? "Excluded" : "Disabled in Menu Bar settings", latencyMs: 0, attempts: [])
        async let ytTask: ProviderProbeResult = tryYT
            ? probeInnerTubeOnly(query: querySnapshot, auth: auth)
            : ProviderProbeResult(provider: .innerTube, stream: nil, errorReason: "Excluded", latencyMs: 0, attempts: [])

        let (addonStreams, saavnRes, ytRes) = await (addonTask, saavnTask, ytTask)
        let addonMs = elapsedMs(since: addonStart)

        // Measure real kbps for JioSaavn & InnerTube (never range-probe addon URLs).
        async let realSaavn = measureStream(saavnRes.stream, fallbackDuration: querySnapshot.durationSec)
        async let realYT = measureStream(ytRes.stream, fallbackDuration: querySnapshot.durationSec)
        let (saavnMeasured, ytMeasured) = await (realSaavn, realYT)

        let finalSaavn = ProviderProbeResult(provider: saavnRes.provider, stream: saavnMeasured, errorReason: saavnRes.errorReason, latencyMs: saavnRes.latencyMs, attempts: saavnRes.attempts)
        let finalYT = ProviderProbeResult(provider: ytRes.provider, stream: ytMeasured, errorReason: ytRes.errorReason, latencyMs: ytRes.latencyMs, attempts: ytRes.attempts)

        var candidates: [ResolvedStream] = addonStreams
        if let s = finalSaavn.stream { candidates.append(s) }
        if let y = finalYT.stream { candidates.append(y) }
        let ranked = candidates.sorted { $0.qualityScore > $1.qualityScore }

        var attempts: [BridgeAttemptLog] = []
        if tryAddons {
            if addonStreams.isEmpty {
                attempts.append(BridgeAttemptLog(provider: .addon, detail: "resolveAll", ok: false, reason: AddonStreamProvider.shared.lastStatus, latencyMs: addonMs))
            } else {
                for a in addonStreams {
                    attempts.append(BridgeAttemptLog(provider: .addon, detail: a.detail, ok: true, reason: "\(a.qualitySummary) · score=\(Int(a.qualityScore))", latencyMs: addonMs))
                }
            }
        }
        attempts.append(contentsOf: finalSaavn.attempts)
        attempts.append(contentsOf: finalYT.attempts)

        let total = elapsedMs(since: overallStart)
        let comparison = ComparisonResult(
            query: querySnapshot,
            jioSaavn: finalSaavn,
            innerTube: finalYT,
            usedAuthCookies: auth.isSignedIn,
            totalMs: total
        )

        let ytDur = finalYT.stream?.matchedDurationSec ?? querySnapshot.durationSec
        if let winner = selectWinner(from: ranked, videoSyncActive: videoSyncActive, youtubeDurationSec: ytDur) {
            let fallbacks = ranked.filter { !sameCandidate($0, winner) }
            setCached(winner, for: querySnapshot.videoId, fallbacks: fallbacks)

            let summary = ranked.map { "\($0.provider.badge):\($0.detail)[\($0.qualitySummary),score=\(Int($0.qualityScore))]" }.joined(separator: " > ")
            BridgeIssueLogger.shared.info("BEST", "query='\(querySnapshot.displayLabel)' vid='\(querySnapshot.videoId)' videoSync=\(videoSyncActive) total=\(total)ms | \(summary)")

            let res = BridgeResolutionResult(
                query: querySnapshot,
                stream: winner,
                webViewFallbackVideoId: nil,
                attempts: attempts,
                usedAuthCookies: auth.isSignedIn,
                usedTokenBridge: false,
                totalMs: total,
                routingMode: routingMode,
                fallbackStreams: fallbacks
            )
            return (logAndReturn(res), comparison)
        }

        // All parallel direct candidates failed — escalate to token bridge / in-page fetch / WebView fallback.
        let fallbackRes = await resolve(query: querySnapshot, excludeProviders: excludeProviders, excludeAddonIds: excludeAddonIds, skipCache: true)
        return (fallbackRes, comparison)
    }

    private func selectWinner(from ranked: [ResolvedStream], mode: StreamRoutingMode? = nil, videoSyncActive: Bool, youtubeDurationSec: Double) -> ResolvedStream? {
        guard let best = ranked.first else { return nil }
        let activeMode = mode ?? routingMode
        if activeMode == .innerTubeFirst, let yt = ranked.first(where: { $0.provider == .innerTube }) {
            return yt
        }
        // User-selected or enabled working addon always takes priority over JioSaavn (unless video lip-sync requires YT).
        if activeMode != .jioSaavnFirst {
            if let prefId = AddonStreamProvider.shared.preferredAddonId,
               let pref = ranked.first(where: { $0.provider == .addon && $0.addonId == prefId }) {
                if videoSyncActive, youtubeDurationSec > 10, pref.matchedDurationSec > 10,
                   abs(pref.matchedDurationSec - youtubeDurationSec) > 2.5,
                   let yt = ranked.first(where: { $0.provider == .innerTube }) {
                    return yt
                }
                return pref
            }
            if let firstAddon = ranked.first(where: { $0.provider == .addon }) {
                if videoSyncActive, youtubeDurationSec > 10, firstAddon.matchedDurationSec > 10,
                   abs(firstAddon.matchedDurationSec - youtubeDurationSec) > 2.5,
                   let yt = ranked.first(where: { $0.provider == .innerTube }) {
                    return yt
                }
                return firstAddon
            }
        }
        guard videoSyncActive, best.provider != .innerTube else { return best }
        // When video is visible, lock to InnerTube only if the higher-res stream's edit differs noticeably (>2.5s).
        if youtubeDurationSec > 10, best.matchedDurationSec > 10,
           abs(best.matchedDurationSec - youtubeDurationSec) > 2.5,
           let yt = ranked.first(where: { $0.provider == .innerTube }) {
            BridgeIssueLogger.shared.info("SYNC", "Video active & duration mismatch (Δ\(String(format: "%.1f", abs(best.matchedDurationSec - youtubeDurationSec)))s) → locking to INNERTUBE for lip-sync")
            return yt
        }
        return best
    }

    private func sameCandidate(_ a: ResolvedStream, _ b: ResolvedStream) -> Bool {
        a.provider == b.provider && a.addonId == b.addonId && a.url == b.url
    }

    // MARK: - Main Resolution Pipeline

    public func resolve(
        query inputQuery: StreamQuery,
        mode overrideMode: StreamRoutingMode? = nil,
        excludeProviders: Set<StreamProviderKind> = [],
        excludeAddonIds: Set<String> = [],
        skipCache: Bool = false
    ) async -> BridgeResolutionResult {
        let res = await resolveInternal(
            query: inputQuery,
            mode: overrideMode,
            excludeProviders: excludeProviders,
            excludeAddonIds: excludeAddonIds,
            skipCache: skipCache
        )
        return logAndReturn(res)
    }

    private func logAndReturn(_ finalResult: BridgeResolutionResult) -> BridgeResolutionResult {
        if let s = finalResult.stream {
            BridgeIssueLogger.shared.info("RESOLVE", "OK query='\(finalResult.query.displayLabel)' vid='\(finalResult.query.videoId)' mode=\(finalResult.routingMode.rawValue) auth=\(finalResult.usedAuthCookies) tok=\(finalResult.usedTokenBridge) winner=\(s.provider.badge) detail='\(s.detail)' http=\(s.probeStatus) total=\(finalResult.totalMs)ms")
        } else if let wv = finalResult.webViewFallbackVideoId {
            BridgeIssueLogger.shared.warn("RESOLVE", "WEBVIEW_FALLBACK query='\(finalResult.query.displayLabel)' vid='\(wv)' mode=\(finalResult.routingMode.rawValue) auth=\(finalResult.usedAuthCookies) tok=\(finalResult.usedTokenBridge) total=\(finalResult.totalMs)ms")
        } else if !Task.isCancelled {
            BridgeIssueLogger.shared.error("RESOLVE", "FAILED query='\(finalResult.query.displayLabel)' vid='\(finalResult.query.videoId)' mode=\(finalResult.routingMode.rawValue) total=\(finalResult.totalMs)ms")
        }
        for a in finalResult.attempts {
            let line = "\(a.ok ? "OK" : "FAIL") [\(a.provider.badge)] \(a.detail) (\(a.latencyMs)ms) http=\(a.probeStatus.map(String.init) ?? "-") :: \(a.reason)"
            if a.ok {
                BridgeIssueLogger.shared.info("ATTEMPT", line)
            } else {
                BridgeIssueLogger.shared.warn("ATTEMPT", line)
            }
        }
        return finalResult
    }

    private func resolveInternal(
        query inputQuery: StreamQuery,
        mode overrideMode: StreamRoutingMode? = nil,
        excludeProviders: Set<StreamProviderKind> = [],
        excludeAddonIds: Set<String> = [],
        skipCache: Bool = false
    ) async -> BridgeResolutionResult {
        let overallStart = Date()
        let activeMode = overrideMode ?? self.routingMode
        var query = inputQuery
        var attempts: [BridgeAttemptLog] = []
        var usedTokenBridge = false

        let auth = await WebViewTokenBridge.shared.fetchAuthSnapshot()

        // Enrich metadata if videoId exists without title
        if !query.videoId.isEmpty && query.title.isEmpty {
            if let meta = await fetchOEmbedMetadata(videoId: query.videoId) {
                query.title = meta.title
                query.artist = meta.author
            }
        }

        // Decide tier order before checking cache so mode switches immediately take effect.
        // When user enables JioSaavn, highest audio quality (320kbps) ALWAYS takes priority!
        let saavnFirst: Bool
        switch activeMode {
        case .jioSaavnFirst: saavnFirst = true
        case .innerTubeFirst: saavnFirst = false
        case .auto: saavnFirst = self.isJioSaavnEnabled
        }

        var tierOrder: [StreamProviderKind]
        if !self.isJioSaavnEnabled {
            tierOrder = [.innerTube]
        } else {
            tierOrder = saavnFirst
                ? [.jioSaavn, .innerTube]
                : [.innerTube, .jioSaavn]
        }

        // Addons get first priority; if none can serve this track, the normal tiers follow.
        if !excludeProviders.contains(.addon) && AddonStreamProvider.shared.shouldTry(query, excludeAddonIds: excludeAddonIds) {
            if AddonStreamProvider.shared.strictAddonOnly && activeMode != .jioSaavnFirst {
                tierOrder.removeAll { $0 == .jioSaavn }
            }
            tierOrder.insert(.addon, at: 0)
        }

        // Cache hit only if the cached stream matches the active top-priority provider
        // (or all higher-priority providers are excluded)
        let topAllowedTier = tierOrder.first(where: { !excludeProviders.contains($0) })
        if !skipCache, !query.videoId.isEmpty,
           let cached = getCached(videoId: query.videoId),
           !cached.isExpired,
           !excludeProviders.contains(cached.provider),
           (cached.addonId.isEmpty || !excludeAddonIds.contains(cached.addonId)),
           (topAllowedTier == nil || cached.provider == topAllowedTier) {
            let probeStart = Date()
            // Addon servers may ignore Range requests; a probe could download the whole file.
            var code = 200
            if cached.provider != .addon {
                code = await rangeProbe(url: cached.url, headers: cached.headers)
            }
            let ms = elapsedMs(since: probeStart)
            if code == 200 || code == 206 {
                attempts.append(BridgeAttemptLog(
                    provider: cached.provider,
                    detail: "cache · \(cached.detail)",
                    ok: true,
                    reason: "Cache hit + Range probe OK",
                    latencyMs: ms,
                    probeStatus: code
                ))
                return BridgeResolutionResult(
                    query: query,
                    stream: cached,
                    webViewFallbackVideoId: nil,
                    attempts: attempts,
                    usedAuthCookies: auth.isSignedIn,
                    usedTokenBridge: false,
                    totalMs: elapsedMs(since: overallStart),
                    routingMode: activeMode
                )
            } else {
                invalidate(videoId: query.videoId)
                attempts.append(BridgeAttemptLog(
                    provider: cached.provider,
                    detail: "cache expired",
                    ok: false,
                    reason: "Cached URL probe returned HTTP \(code)",
                    latencyMs: ms,
                    probeStatus: code
                ))
            }
        }

        for tier in tierOrder {
            if excludeProviders.contains(tier) {
                attempts.append(BridgeAttemptLog(
                    provider: tier,
                    detail: "skipped",
                    ok: false,
                    reason: "Excluded (simulated fallback or prior failure)",
                    latencyMs: 0
                ))
                continue
            }

            switch tier {
            case .addon:
                let addonStart = Date()
                let addonMatches = await AddonStreamProvider.shared.resolveAll(query: query, excludeAddonIds: excludeAddonIds)
                let stream = addonMatches.first
                let addonFallbacks = Array(addonMatches.dropFirst())
                attempts.append(BridgeAttemptLog(
                    provider: .addon,
                    detail: stream?.detail ?? "resolve",
                    ok: stream != nil,
                    reason: AddonStreamProvider.shared.lastStatus,
                    latencyMs: elapsedMs(since: addonStart)
                ))
                if let stream {
                    setCached(stream, for: query.videoId, fallbacks: addonFallbacks)
                    return BridgeResolutionResult(
                        query: query,
                        stream: stream,
                        webViewFallbackVideoId: nil,
                        attempts: attempts,
                        usedAuthCookies: auth.isSignedIn,
                        usedTokenBridge: usedTokenBridge,
                        totalMs: elapsedMs(since: overallStart),
                        routingMode: activeMode,
                        fallbackStreams: addonFallbacks
                    )
                }

            case .jioSaavn:
                if let stream = await tryJioSaavn(query: query, attempts: &attempts) {
                    setCached(stream, for: query.videoId)
                    return BridgeResolutionResult(
                        query: query,
                        stream: stream,
                        webViewFallbackVideoId: nil,
                        attempts: attempts,
                        usedAuthCookies: auth.isSignedIn,
                        usedTokenBridge: usedTokenBridge,
                        totalMs: elapsedMs(since: overallStart),
                        routingMode: activeMode
                    )
                }

            case .innerTube:
                let (stream, needsTokenBridge) = await tryInnerTubeRotation(
                    query: query,
                    auth: auth,
                    tokens: nil,
                    attempts: &attempts
                )
                if let stream {
                    setCached(stream, for: query.videoId)
                    return BridgeResolutionResult(
                        query: query,
                        stream: stream,
                        webViewFallbackVideoId: nil,
                        attempts: attempts,
                        usedAuthCookies: auth.isSignedIn,
                        usedTokenBridge: usedTokenBridge,
                        totalMs: elapsedMs(since: overallStart),
                        routingMode: activeMode
                    )
                }

                // If direct InnerTube hit login/bot/cipher, escalate to hidden WebView Token Bridge!
                if needsTokenBridge && !query.videoId.isEmpty {
                    usedTokenBridge = true
                    let tokStart = Date()
                    let pageTokens = await WebViewTokenBridge.shared.fetchPageTokens(forceRefresh: true)
                    attempts.append(BridgeAttemptLog(
                        provider: .webView,
                        detail: "token gen",
                        ok: pageTokens?.visitorData != nil,
                        reason: pageTokens?.visitorData != nil
                            ? "Extracted visitorData + sts=\(pageTokens?.signatureTimestamp ?? 0)"
                            : "No visitorData found in hidden WebView",
                        latencyMs: elapsedMs(since: tokStart)
                    ))

                    if let pageTokens {
                        let (retried, _) = await tryInnerTubeRotation(
                            query: query,
                            auth: auth,
                            tokens: pageTokens,
                            onlyWebRemix: true,
                            attempts: &attempts
                        )
                        if let retried {
                            setCached(retried, for: query.videoId)
                            return BridgeResolutionResult(
                                query: query,
                                stream: retried,
                                webViewFallbackVideoId: nil,
                                attempts: attempts,
                                usedAuthCookies: auth.isSignedIn,
                                usedTokenBridge: true,
                                totalMs: elapsedMs(since: overallStart),
                                routingMode: activeMode
                            )
                        }
                    }

                    // Try in-page fetch() inside the hidden WebView
                    if !excludeProviders.contains(.webView) {
                        let wvStart = Date()
                        do {
                            let wvStream = try await WebViewTokenBridge.shared.fetchPlayerViaWebView(videoId: query.videoId, auth: auth)
                            let code = await rangeProbe(url: wvStream.url, headers: wvStream.headers)
                            let ms = elapsedMs(since: wvStart)
                            if code == 200 || code == 206 {
                                let verified = Self.withProbe(wvStream, status: code)
                                attempts.append(BridgeAttemptLog(
                                    provider: .webView,
                                    detail: "in-page fetch",
                                    ok: true,
                                    reason: "\(verified.detail) · HTTP \(code)",
                                    latencyMs: ms,
                                    probeStatus: code
                                ))
                                setCached(verified, for: query.videoId)
                                return BridgeResolutionResult(
                                    query: query,
                                    stream: verified,
                                    webViewFallbackVideoId: nil,
                                    attempts: attempts,
                                    usedAuthCookies: auth.isSignedIn,
                                    usedTokenBridge: true,
                                    totalMs: elapsedMs(since: overallStart),
                                    routingMode: activeMode
                                )
                            } else {
                                attempts.append(BridgeAttemptLog(
                                    provider: .webView,
                                    detail: "in-page fetch",
                                    ok: false,
                                    reason: "Range probe failed (HTTP \(code))",
                                    latencyMs: ms,
                                    probeStatus: code
                                ))
                            }
                        } catch {
                            attempts.append(BridgeAttemptLog(
                                provider: .webView,
                                detail: "in-page fetch",
                                ok: false,
                                reason: error.localizedDescription,
                                latencyMs: elapsedMs(since: wvStart)
                            ))
                        }
                    }
                }

            case .webView:
                break
            }
        }

        // Last-resort: hand off to full WebView playback if we have a videoId (never on cancelled tasks!).
        if !Task.isCancelled && query.allowWebViewFallback && !query.videoId.isEmpty {
            attempts.append(BridgeAttemptLog(
                provider: .webView,
                detail: "playback fallback",
                ok: true,
                reason: "All direct audio tiers failed/excluded → WebView plays \(query.videoId)",
                latencyMs: 0
            ))
            return BridgeResolutionResult(
                query: query,
                stream: nil,
                webViewFallbackVideoId: query.videoId,
                attempts: attempts,
                usedAuthCookies: auth.isSignedIn,
                usedTokenBridge: usedTokenBridge,
                totalMs: elapsedMs(since: overallStart),
                routingMode: activeMode
            )
        }

        return BridgeResolutionResult(
            query: query,
            stream: nil,
            webViewFallbackVideoId: nil,
            attempts: attempts,
            usedAuthCookies: auth.isSignedIn,
            usedTokenBridge: usedTokenBridge,
            totalMs: elapsedMs(since: overallStart),
            routingMode: activeMode
        )
    }

    // MARK: - Tier Helpers

    private func tryJioSaavn(query: StreamQuery, attempts: inout [BridgeAttemptLog]) async -> ResolvedStream? {
        guard !query.title.isEmpty else {
            attempts.append(BridgeAttemptLog(
                provider: .jioSaavn,
                detail: "search",
                ok: false,
                reason: "No song title available for JioSaavn match",
                latencyMs: 0
            ))
            return nil
        }

        let start = Date()
        do {
            let stream = try await JioSaavnProvider.shared.resolve(query: query)
            let code = await rangeProbe(url: stream.url, headers: stream.headers)
            let ms = elapsedMs(since: start)
            if code == 200 || code == 206 {
                let verified = Self.withProbe(stream, status: code)
                let durNote = (query.durationSec > 0 && verified.matchedDurationSec > 0)
                    ? String(format: " · Δ%.1fs", abs(verified.matchedDurationSec - query.durationSec))
                    : ""
                attempts.append(BridgeAttemptLog(
                    provider: .jioSaavn,
                    detail: verified.detail,
                    ok: true,
                    reason: "Matched '\(verified.matchedTitle)' by \(verified.matchedArtist)\(durNote) · HTTP \(code)",
                    latencyMs: ms,
                    probeStatus: code
                ))
                return verified
            } else {
                attempts.append(BridgeAttemptLog(
                    provider: .jioSaavn,
                    detail: stream.detail,
                    ok: false,
                    reason: "Range probe failed (HTTP \(code))",
                    latencyMs: ms,
                    probeStatus: code
                ))
                return nil
            }
        } catch {
            attempts.append(BridgeAttemptLog(
                provider: .jioSaavn,
                detail: "search",
                ok: false,
                reason: error.localizedDescription,
                latencyMs: elapsedMs(since: start)
            ))
            return nil
        }
    }

    private func tryInnerTubeRotation(
        query: StreamQuery,
        auth: WebViewTokenBridge.AuthSnapshot,
        tokens: WebViewTokenBridge.PageTokens?,
        onlyWebRemix: Bool = false,
        attempts: inout [BridgeAttemptLog]
    ) async -> (ResolvedStream?, Bool) {
        guard !query.videoId.isEmpty else {
            attempts.append(BridgeAttemptLog(
                provider: .innerTube,
                detail: "player",
                ok: false,
                reason: "No YouTube videoId available",
                latencyMs: 0
            ))
            return (nil, false)
        }

        let candidates = onlyWebRemix
            ? InnerTubeStreamProvider.profiles.filter { $0.id == "WEB_REMIX" }
            : InnerTubeStreamProvider.shared.orderedProfiles(for: query.videoId)

        var needsTokenBridge = false
        var activeVideoId = query.videoId
        var triedReplacement = false

        for profile in candidates {
            if profile.requiresAuthOrToken && !auth.isSignedIn && tokens?.visitorData == nil {
                continue
            }

            let isVisionOS = (profile.name == "VISIONOS")
            let initialVisitor = isVisionOS
                ? (InnerTubeStreamProvider.shared.cachedSpareVisitor() ?? tokens?.visitorData)
                : tokens?.visitorData

            let start = Date()
            do {
                let stream = try await InnerTubeStreamProvider.shared.resolve(
                    videoId: activeVideoId,
                    profile: profile,
                    auth: auth,
                    visitorData: initialVisitor,
                    signatureTimestamp: tokens?.signatureTimestamp
                )
                let code = await rangeProbe(url: stream.url, headers: stream.headers)
                let ms = elapsedMs(since: start)
                if code == 200 || code == 206 {
                    InnerTubeStreamProvider.shared.recordSuccess(clientId: profile.id)
                    let verified = Self.withProbe(stream, status: code)
                    attempts.append(BridgeAttemptLog(
                        provider: .innerTube,
                        detail: profile.id,
                        ok: true,
                        reason: "\(verified.detail) · HTTP \(code) (1MiB probe)",
                        latencyMs: ms,
                        probeStatus: code
                    ))
                    return (verified, false)
                } else {
                    InnerTubeStreamProvider.shared.recordFailure(clientId: profile.id, videoId: activeVideoId)
                    if code == 403 { needsTokenBridge = true }
                    attempts.append(BridgeAttemptLog(
                        provider: .innerTube,
                        detail: profile.id,
                        ok: false,
                        reason: "1MiB Range probe failed (HTTP \(code))",
                        latencyMs: ms,
                        probeStatus: code
                    ))
                }
            } catch let err as StreamBridgeError {
                // LastWave-iOS trick: ~1 in 7 VISIONOS visitors get bot-checked. Mint a fresh spare visitor and retry once.
                if isVisionOS, case .botCheckRequired = err, InnerTubeStreamProvider.shared.canMintNewVisitor() {
                    var recovered: ResolvedStream?
                    for _ in 0..<2 {
                        guard let freshVisitor = await InnerTubeStreamProvider.shared.mintVisitorData() else { break }
                        if let retryStream = try? await InnerTubeStreamProvider.shared.resolve(
                            videoId: activeVideoId,
                            profile: profile,
                            auth: auth,
                            visitorData: freshVisitor,
                            signatureTimestamp: tokens?.signatureTimestamp
                        ) {
                            let code = await rangeProbe(url: retryStream.url, headers: retryStream.headers)
                            if code == 200 || code == 206 {
                                InnerTubeStreamProvider.shared.setSpareVisitor(freshVisitor)
                                InnerTubeStreamProvider.shared.recordSuccess(clientId: profile.id)
                                recovered = Self.withProbe(retryStream, status: code)
                                attempts.append(BridgeAttemptLog(
                                    provider: .innerTube,
                                    detail: "\(profile.id) (new visitor)",
                                    ok: true,
                                    reason: "\(retryStream.detail) · HTTP \(code) (spare visitor)",
                                    latencyMs: elapsedMs(since: start),
                                    probeStatus: code
                                ))
                                break
                            }
                        }
                    }
                    if let recovered { return (recovered, false) }
                    InnerTubeStreamProvider.shared.backoffNewVisitor()
                }

                // LastWave-iOS permanent refusal check (don't waste time retrying removed/private videos)
                let msg = err.localizedDescription
                if InnerTubeStreamProvider.isPermanentRefusal(msg) {
                    if !triedReplacement, let replacementId = await InnerTubeStreamProvider.shared.resolveReplacementVideoId(for: activeVideoId) {
                        triedReplacement = true
                        activeVideoId = replacementId
                        attempts.append(BridgeAttemptLog(
                            provider: .innerTube,
                            detail: "resolve_url",
                            ok: true,
                            reason: "Track re-released → switched ID to \(replacementId)",
                            latencyMs: elapsedMs(since: start)
                        ))
                        continue
                    }
                    attempts.append(BridgeAttemptLog(
                        provider: .innerTube,
                        detail: profile.id,
                        ok: false,
                        reason: "Permanent refusal: \(msg)",
                        latencyMs: elapsedMs(since: start)
                    ))
                    return (nil, false)
                }

                InnerTubeStreamProvider.shared.recordFailure(clientId: profile.id, videoId: activeVideoId)
                switch err {
                case .loginRequired, .botCheckRequired, .cipheredFormat:
                    needsTokenBridge = true
                default:
                    break
                }
                attempts.append(BridgeAttemptLog(
                    provider: .innerTube,
                    detail: profile.id,
                    ok: false,
                    reason: msg,
                    latencyMs: elapsedMs(since: start)
                ))
            } catch {
                InnerTubeStreamProvider.shared.recordFailure(clientId: profile.id, videoId: activeVideoId)
                attempts.append(BridgeAttemptLog(
                    provider: .innerTube,
                    detail: profile.id,
                    ok: false,
                    reason: error.localizedDescription,
                    latencyMs: elapsedMs(since: start)
                ))
            }
        }

        return (nil, needsTokenBridge)
    }

    // MARK: - LastWave-iOS 1 MiB Offset Range Probe (catches streams that 403 after 1 MB)

    public func rangeProbe(url: URL, headers: [String: String]) async -> Int {
        let host = url.host?.lowercased() ?? ""
        // For googlevideo.com, probe 16 KB at the 1 MiB mark first (catches 1 MiB throttling/403).
        if host.contains("googlevideo.com") {
            let code1M = await singleRangeGet(url: url, headers: headers, range: "bytes=1048576-1064959")
            if code1M == 200 || code1M == 206 { return code1M }
            // File may be smaller than 1 MiB (HTTP 416) -> fall back to start bytes
            if code1M != 416 { return code1M }
        }
        return await singleRangeGet(url: url, headers: headers, range: "bytes=0-16383")
    }

    private func singleRangeGet(url: URL, headers: [String: String], range: String) async -> Int {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(range, forHTTPHeaderField: "Range")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (_, resp) = try await probeSession.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            return 0
        }
    }

    // MARK: - Metadata Lookup Helpers

    private func searchTopTrackOnYouTube(query: String) async -> YTMClient.Track? {
        await withCheckedContinuation { continuation in
            var resumed = false
            YTMClient.shared.searchTopTrack(query: query, filter: .songs) { result in
                guard !resumed else { return }
                resumed = true
                switch result {
                case .success(let track):
                    continuation.resume(returning: track)
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4.0) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: nil)
            }
        }
    }

    private func fetchOEmbedMetadata(videoId: String) async -> (title: String, author: String)? {
        guard let url = URL(string: "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoId)&format=json") else {
            return nil
        }
        do {
            let (data, resp) = try await probeSession.data(from: url)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let title = json["title"] as? String else {
                return nil
            }
            let author = (json["author_name"] as? String) ?? ""
            return (title, author)
        } catch {
            return nil
        }
    }

    // MARK: - Small Utilities

    private func getCachedEntry(videoId: String) -> CachedStreamEntry? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let entry = streamCache[videoId] else { return nil }
        if Date().timeIntervalSince1970 - entry.cachedAt > Self.cacheTTLSeconds {
            streamCache.removeValue(forKey: videoId)
            return nil
        }
        return entry
    }

    private func getCached(videoId: String) -> ResolvedStream? {
        getCachedEntry(videoId: videoId)?.stream
    }

    private func setCached(_ stream: ResolvedStream, for videoId: String, fallbacks: [ResolvedStream] = []) {
        guard !videoId.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        cacheLock.lock()
        streamCache[videoId] = CachedStreamEntry(stream: stream, fallbackStreams: fallbacks, cachedAt: now)
        if streamCache.count > Self.maxCacheEntries {
            // Evict expired first, then oldest entries down to the cap.
            streamCache = streamCache.filter { now - $0.value.cachedAt <= Self.cacheTTLSeconds }
            if streamCache.count > Self.maxCacheEntries {
                let overflow = streamCache.count - Self.maxCacheEntries
                let oldestKeys = streamCache.sorted { $0.value.cachedAt < $1.value.cachedAt }.prefix(overflow).map(\.key)
                for k in oldestKeys { streamCache.removeValue(forKey: k) }
            }
        }
        cacheLock.unlock()
    }

    private func elapsedMs(since date: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(date) * 1000))
    }

    private static func withProbe(_ s: ResolvedStream, status: Int) -> ResolvedStream {
        var copy = ResolvedStream(
            url: s.url,
            headers: s.headers,
            provider: s.provider,
            detail: s.detail,
            matchedId: s.matchedId,
            matchedTitle: s.matchedTitle,
            matchedArtist: s.matchedArtist,
            matchedDurationSec: s.matchedDurationSec,
            matchScore: s.matchScore,
            mimeType: s.mimeType,
            bitrateKbps: s.bitrateKbps,
            loudnessDb: s.loudnessDb,
            resolvedAt: s.resolvedAt,
            expiresAt: s.expiresAt,
            probeStatus: status,
            artworkUrl: s.artworkUrl,
            totalBytes: s.totalBytes,
            actualKbps: s.actualKbps
        )
        copy.sampleRateHz = s.sampleRateHz
        copy.bitDepth = s.bitDepth
        copy.addonId = s.addonId
        return copy
    }

    public static func extractYouTubeVideoId(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let idRegex = "^[A-Za-z0-9_-]{11}$"
        if trimmed.range(of: idRegex, options: .regularExpression) != nil {
            return trimmed
        }
        guard let url = URL(string: trimmed), let host = url.host?.lowercased() else { return nil }
        if host.contains("youtu.be") {
            let candidate = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return candidate.range(of: idRegex, options: .regularExpression) != nil ? candidate : nil
        }
        if host.contains("youtube.com") {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
               v.range(of: idRegex, options: .regularExpression) != nil {
                return v
            }
            let parts = url.pathComponents
            if let idx = parts.firstIndex(of: "shorts"), idx + 1 < parts.count {
                let candidate = parts[idx + 1]
                return candidate.range(of: idRegex, options: .regularExpression) != nil ? candidate : nil
            }
        }
        return nil
    }

    public static func parseDurationSeconds(_ text: String) -> Double {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return 0 }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return parts[0]
    }
}
