import Foundation
import CommonCrypto

/// Direct JioSaavn audio resolver (public `api.php` + local DES-ECB URL decryption):
/// - Geo/explicit headers (`X-Forwarded-For`, `Accept-Language: en-IN`, `explicit_content=1`, `ctx=android`)
/// - Safe regex rendition rewrite preserving query parameters (never lies about 320kbps)
/// - Explicit version prioritization
/// - Strict title, variant-marker, full-artist recall, and duration matching
/// - Local DES-ECB URL decryption (no external proxy server required)
public final class JioSaavnProvider {
    public static let shared = JioSaavnProvider()

    private let session: URLSession
    private let cacheKey = "MooziacBridgeLab_SaavnIdCache_v3"
    private let cooldownKey = "MooziacBridgeLab_SaavnCooldown_v1"
    private var idCache: [String: String] = [:]
    private var cooldownUntil: Date = .distantPast
    private var cooldownReason: String = ""
    private var consecutiveFailures: Int = 0
    private let lock = NSLock()

    private static let desKey = "38346591"
    private static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"

    private static let variantKeywords: Set<String> = [
        "remix", "slowed", "reverb", "lofi", "lo-fi", "live", "cover",
        "karaoke", "instrumental", "sped", "nightcore", "8d", "mashup",
        "unplugged", "acoustic", "flip", "extended", "piano", "reprise"
    ]

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        self.session = URLSession(configuration: config)
        if let saved = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] {
            self.idCache = saved
        }
        if let cd = UserDefaults.standard.dictionary(forKey: cooldownKey),
           let until = cd["until"] as? TimeInterval,
           until > Date().timeIntervalSince1970 {
            self.cooldownUntil = Date(timeIntervalSince1970: until)
            self.cooldownReason = (cd["reason"] as? String) ?? "blocked or unreachable"
        }
    }

    public func clearCache() {
        lock.withLock {
            idCache.removeAll()
            UserDefaults.standard.removeObject(forKey: cacheKey)
        }
        clearCooldown()
    }

    public func clearCooldown() {
        lock.withLock {
            cooldownUntil = .distantPast
            cooldownReason = ""
            consecutiveFailures = 0
            UserDefaults.standard.removeObject(forKey: cooldownKey)
        }
    }

    private func activeCooldownMessage() -> String? {
        lock.withLock {
            let remaining = cooldownUntil.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            let mins = max(1, Int(ceil(remaining / 60.0)))
            return "JioSaavn paused (\(cooldownReason) — retry in ~\(mins)m)"
        }
    }

    private func recordSuccess() {
        lock.withLock {
            if consecutiveFailures > 0 || cooldownUntil > .distantPast {
                consecutiveFailures = 0
                cooldownUntil = .distantPast
                cooldownReason = ""
                UserDefaults.standard.removeObject(forKey: cooldownKey)
            }
        }
    }

    private func recordFailure(statusCode: Int? = nil, error: Error? = nil) {
        var logMsg: String?
        lock.withLock {
            consecutiveFailures += 1
            let isGeoOrHardBlock: Bool
            let reason: String
            if let code = statusCode {
                if code == 451 {
                    isGeoOrHardBlock = true
                    reason = "region blocked (HTTP 451)"
                } else if code == 403 {
                    isGeoOrHardBlock = true
                    reason = "blocked (HTTP 403)"
                } else if code == 429 {
                    isGeoOrHardBlock = false
                    reason = "rate limited (HTTP 429)"
                } else {
                    isGeoOrHardBlock = false
                    reason = "HTTP \(code)"
                }
            } else if let urlErr = error as? URLError {
                switch urlErr.code {
                case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .secureConnectionFailed:
                    isGeoOrHardBlock = true
                    reason = "unreachable/blocked (\(urlErr.code.rawValue))"
                case .timedOut:
                    isGeoOrHardBlock = false
                    reason = "timed out"
                default:
                    isGeoOrHardBlock = false
                    reason = urlErr.localizedDescription
                }
            } else {
                isGeoOrHardBlock = false
                reason = error?.localizedDescription ?? "unreachable"
            }

            if isGeoOrHardBlock || consecutiveFailures >= 2 {
                let durationSec: TimeInterval = isGeoOrHardBlock ? 30 * 60 : 10 * 60
                cooldownUntil = Date().addingTimeInterval(durationSec)
                cooldownReason = reason
                UserDefaults.standard.set(
                    ["until": cooldownUntil.timeIntervalSince1970, "reason": reason],
                    forKey: cooldownKey
                )
                logMsg = "Cooldown activated for \(Int(durationSec / 60))m reason='\(reason)' failures=\(consecutiveFailures)"
            }
        }
        if let logMsg {
            BridgeIssueLogger.shared.warn("SAAVN", logMsg)
        }
    }

    private func cacheMapping(videoId: String, saavnId: String) {
        guard !videoId.isEmpty, !saavnId.isEmpty else { return }
        lock.lock()
        idCache[videoId] = saavnId
        if idCache.count > 400 {
            let keysToDrop = Array(idCache.keys.prefix(100))
            keysToDrop.forEach { idCache.removeValue(forKey: $0) }
        }
        UserDefaults.standard.set(idCache, forKey: cacheKey)
        lock.unlock()
    }

    private func cachedSaavnId(for videoId: String) -> String? {
        guard !videoId.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        return idCache[videoId]
    }

    // MARK: - Public Resolve

    public func resolve(query: StreamQuery) async throws -> ResolvedStream {
        if let pauseMsg = activeCooldownMessage() {
            throw StreamBridgeError.apiError(pauseMsg)
        }

        let cleanedTitle = Self.cleanTitle(query.title)
        let primaryArtist = Self.primaryArtist(query.artist)
        let searchText = [cleanedTitle, primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")

        guard !searchText.isEmpty else {
            throw StreamBridgeError.emptyQuery
        }

        // Fast path: cached videoId -> saavnId mapping (still re-validated strictly so stale entries never play wrong songs!)
        if let cachedId = cachedSaavnId(for: query.videoId),
           let detailSong = try? await fetchSongById(cachedId) {
            let check = Self.scoreCandidate(query: query, candidate: detailSong)
            if check.score >= 0.58,
               let resolved = try? buildStream(from: detailSong, matchScore: check.score, detailSuffix: "cache", preferHigh: query.preferHighQuality) {
                return resolved
            } else {
                lock.withLock {
                    idCache.removeValue(forKey: query.videoId)
                    UserDefaults.standard.set(idCache, forKey: cacheKey)
                }
                BridgeIssueLogger.shared.warn("SAAVN", "Evicted stale cached saavnId=\(cachedId) for vid=\(query.videoId) reason='\(check.reason)'")
            }
        }

        let rawCandidates = try await searchSongs(term: searchText, limit: 10)
        guard !rawCandidates.isEmpty else {
            throw StreamBridgeError.noMatch("No JioSaavn results for '\(searchText)'")
        }

        // Rank all candidates, prioritize explicit over clean duplicates
        // when scores tie, and prefer artist-credited rows over runtime-identical covers.
        let ordered = rawCandidates.sorted { lhs, rhs in
            if lhs.isExplicit != rhs.isExplicit { return lhs.isExplicit && !rhs.isExplicit }
            return false
        }

        var scoredMatches: [(song: SaavnSong, score: Double, artistMatched: Bool, reason: String)] = []
        var lastReject = "Below match threshold"

        for song in ordered {
            let check = Self.scoreCandidate(query: query, candidate: song)
            if check.score >= 0.58 {
                scoredMatches.append((song, check.score, check.artistMatched, check.reason))
            } else {
                lastReject = "\(song.title) — \(song.artists) (\(check.reason))"
            }
        }

        // If any match explicitly credits the requested artist, drop uncredited covers
        let credited = scoredMatches.filter { $0.artistMatched }
        let pool = credited.isEmpty ? scoredMatches : credited

        guard let winner = pool.sorted(by: { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.01 { return lhs.score > rhs.score }
            return lhs.song.isExplicit && !rhs.song.isExplicit
        }).first else {
            throw StreamBridgeError.noMatch("Strict match rejected all results. Last: \(lastReject)")
        }

        var finalSong = winner.song
        if finalSong.encryptedMediaURL.isEmpty,
           let fetched = try? await fetchSongById(finalSong.id) {
            finalSong = fetched
        }

        let stream = try buildStream(
            from: finalSong,
            matchScore: winner.score,
            detailSuffix: String(format: "%.0f%% match", winner.score * 100),
            preferHigh: query.preferHighQuality
        )

        cacheMapping(videoId: query.videoId, saavnId: finalSong.id)
        return stream
    }

    // MARK: - API Calls

    struct SaavnSong {
        let id: String
        let title: String
        let artists: String
        let album: String
        let durationSec: Double
        let encryptedMediaURL: String
        let has320: Bool
        let isExplicit: Bool
        let artworkUrl: String
    }

    private static func applySaavnHeaders(_ req: inout URLRequest) {
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("49.36.0.1", forHTTPHeaderField: "X-Forwarded-For")
        req.setValue("49.36.0.1", forHTTPHeaderField: "X-Real-IP")
        req.setValue("en-IN,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("explicit_content=1", forHTTPHeaderField: "Cookie")
        req.setValue("https://www.jiosaavn.com/", forHTTPHeaderField: "Referer")
    }

    private func searchSongs(term: String, limit: Int) async throws -> [SaavnSong] {
        var comps = URLComponents(string: "https://www.jiosaavn.com/api.php")!
        comps.queryItems = [
            URLQueryItem(name: "__call", value: "search.getResults"),
            URLQueryItem(name: "_format", value: "json"),
            URLQueryItem(name: "_marker", value: "0"),
            URLQueryItem(name: "api_version", value: "4"),
            URLQueryItem(name: "ctx", value: "android"),
            URLQueryItem(name: "n", value: "\(limit)"),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "q", value: term)
        ]

        guard let url = comps.url else { throw StreamBridgeError.apiError("Bad JioSaavn URL") }
        var req = URLRequest(url: url)
        Self.applySaavnHeaders(&req)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled {
                recordFailure(error: error)
            }
            throw error
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            recordFailure(statusCode: http.statusCode)
            throw StreamBridgeError.apiError("JioSaavn HTTP \(http.statusCode)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else {
            recordFailure(error: StreamBridgeError.apiError("Unexpected JioSaavn JSON"))
            throw StreamBridgeError.apiError("Unexpected JioSaavn JSON")
        }

        recordSuccess()
        return results.compactMap(Self.parseSong)
    }

    private func fetchSongById(_ id: String) async throws -> SaavnSong? {
        var comps = URLComponents(string: "https://www.jiosaavn.com/api.php")!
        comps.queryItems = [
            URLQueryItem(name: "__call", value: "song.getDetails"),
            URLQueryItem(name: "_format", value: "json"),
            URLQueryItem(name: "_marker", value: "0"),
            URLQueryItem(name: "api_version", value: "4"),
            URLQueryItem(name: "ctx", value: "android"),
            URLQueryItem(name: "pids", value: id)
        ]

        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        Self.applySaavnHeaders(&req)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled {
                recordFailure(error: error)
            }
            return nil
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            recordFailure(statusCode: http.statusCode)
            return nil
        }

        recordSuccess()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Handles both {"songs":[...]} and {<id>: {...}} envelopes
        if let songs = json["songs"] as? [[String: Any]], let first = songs.first {
            return Self.parseSong(first)
        }
        if let entry = json[id] as? [String: Any] {
            return Self.parseSong(entry)
        }
        return nil
    }

    private static func parseSong(_ dict: [String: Any]) -> SaavnSong? {
        guard let id = dict["id"] as? String, !id.isEmpty else { return nil }
        let rawTitle = (dict["title"] as? String) ?? (dict["song"] as? String) ?? ""
        let title = htmlUnescape(rawTitle)
        guard !title.isEmpty else { return nil }

        let moreInfo = dict["more_info"] as? [String: Any] ?? [:]

        var artistNames: [String] = []
        if let artistMap = moreInfo["artistMap"] as? [String: Any] {
            if let primary = artistMap["primary_artists"] as? [[String: Any]] {
                artistNames.append(contentsOf: primary.compactMap { $0["name"] as? String })
            }
            if artistNames.isEmpty, let all = artistMap["artists"] as? [[String: Any]] {
                artistNames.append(contentsOf: all.prefix(3).compactMap { $0["name"] as? String })
            }
        }
        if artistNames.isEmpty, let singers = moreInfo["singers"] as? String, !singers.isEmpty {
            artistNames = [singers]
        }
        if artistNames.isEmpty, let primaryArtists = dict["primary_artists"] as? String, !primaryArtists.isEmpty {
            artistNames = [primaryArtists]
        }
        if artistNames.isEmpty, let subtitle = dict["subtitle"] as? String, !subtitle.isEmpty {
            artistNames = [subtitle]
        }

        let artists = htmlUnescape(artistNames.joined(separator: ", "))
        let album = htmlUnescape((moreInfo["album"] as? String) ?? (dict["album"] as? String) ?? "")

        let durVal: Double
        if let s = moreInfo["duration"] as? String, let d = Double(s) {
            durVal = d
        } else if let d = moreInfo["duration"] as? Double {
            durVal = d
        } else if let s = dict["duration"] as? String, let d = Double(s) {
            durVal = d
        } else {
            durVal = 0
        }

        let enc = (moreInfo["encrypted_media_url"] as? String) ?? (dict["encrypted_media_url"] as? String) ?? ""
        let kbps320Flag = ((moreInfo["320kbps"] as? String) ?? (dict["320kbps"] as? String) ?? "false").lowercased()
        let has320 = (kbps320Flag == "true" || kbps320Flag == "1")

        let expFlag = ((dict["explicit_content"] as? String) ?? "0").lowercased()
        let isExplicit = (expFlag == "1" || expFlag == "true")

        let img = ((dict["image"] as? String) ?? "")
            .replacingOccurrences(of: "150x150", with: "500x500")
            .replacingOccurrences(of: "50x50", with: "500x500")

        return SaavnSong(
            id: id,
            title: title,
            artists: artists,
            album: album,
            durationSec: durVal,
            encryptedMediaURL: enc,
            has320: has320,
            isExplicit: isExplicit,
            artworkUrl: img
        )
    }

    // MARK: - Rendition Selection (preserves query params, never lies about 320kbps)

    public static func selectBestSaavnStream(decryptedURL: String, supports320: Bool, preferHigh: Bool) -> (url: String, kbps: Int)? {
        let https = decryptedURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "https://")
        guard !https.isEmpty else { return nil }

        let pattern = "_(48|96|160|320)\\.(mp4|aac|mp3)(?=[?#]|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: https, range: NSRange(https.startIndex..., in: https)),
              let fullRange = Range(match.range(at: 0), in: https),
              let rateRange = Range(match.range(at: 1), in: https),
              let extRange = Range(match.range(at: 2), in: https) else {
            // Do not falsely advertise 320kbps when no rewrite actually occurred
            return (https, 0)
        }

        let offered = Int(https[rateRange]) ?? 96
        let ext = String(https[extRange])
        if preferHigh && supports320 {
            var rewritten = https
            rewritten.replaceSubrange(fullRange, with: "_320.\(ext)")
            return (rewritten, 320)
        }
        return (https, offered)
    }

    private func buildStream(from song: SaavnSong, matchScore: Double, detailSuffix: String, preferHigh: Bool) throws -> ResolvedStream {
        guard !song.encryptedMediaURL.isEmpty,
              let decrypted = Self.decryptMediaURL(song.encryptedMediaURL),
              let picked = Self.selectBestSaavnStream(decryptedURL: decrypted, supports320: song.has320, preferHigh: preferHigh),
              let streamURL = URL(string: picked.url) else {
            throw StreamBridgeError.decryptFailed
        }

        let rateLabel = picked.kbps > 0 ? "\(picked.kbps)kbps" : "unknown kbps"
        return ResolvedStream(
            url: streamURL,
            headers: [
                "User-Agent": Self.userAgent,
                "Referer": "https://www.jiosaavn.com/"
            ],
            provider: .jioSaavn,
            detail: "\(rateLabel) · \(detailSuffix)",
            matchedId: song.id,
            matchedTitle: song.title,
            matchedArtist: song.artists,
            matchedDurationSec: song.durationSec,
            matchScore: matchScore,
            mimeType: "audio/mp4",
            bitrateKbps: picked.kbps,
            expiresAt: Date().addingTimeInterval(6 * 3600),
            artworkUrl: song.artworkUrl
        )
    }

    public static func decryptMediaURL(_ encryptedBase64: String) -> String? {
        guard let cipherData = Data(base64Encoded: encryptedBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let keyData = desKey.data(using: .utf8),
              keyData.count == kCCKeySizeDES else {
            return nil
        }

        let outCapacity = cipherData.count + kCCBlockSizeDES
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength = 0

        let status = cipherData.withUnsafeBytes { cipherPtr in
            keyData.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmDES),
                    CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                    keyPtr.baseAddress, kCCKeySizeDES,
                    nil,
                    cipherPtr.baseAddress, cipherData.count,
                    &outBytes, outCapacity,
                    &outLength
                )
            }
        }

        guard status == kCCSuccess else { return nil }
        return String(bytes: outBytes.prefix(outLength), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Official JioSaavn Synced Lyrics (`subtitles_cdn_uri` .lrc)

    /// Fetches studio-exact time-synced `.lrc` lyrics directly from JioSaavn's CDN for `saavnId`.
    /// Matches the 320kbps JioSaavn audio timing down to the millisecond (no YT MV intro/outro drift!).
    public func fetchSyncedLyrics(saavnId: String) async -> String? {
        guard !saavnId.isEmpty,
              var comps = URLComponents(string: "https://www.jiosaavn.com/api.php") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "__call", value: "lyrics.getLyrics"),
            URLQueryItem(name: "lyrics_id", value: saavnId),
            URLQueryItem(name: "_format", value: "json"),
            URLQueryItem(name: "ctx", value: "android")
        ]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        Self.applySaavnHeaders(&req)

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subStr = json["subtitles_cdn_uri"] as? String,
              let subURL = URL(string: subStr) else {
            return nil
        }

        var lReq = URLRequest(url: subURL)
        lReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (lData, lResp) = try? await session.data(for: lReq),
              (lResp as? HTTPURLResponse)?.statusCode == 200,
              let lrc = String(data: lData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              lrc.range(of: "\\[\\d{1,2}:\\d{2}", options: .regularExpression) != nil else {
            return nil
        }
        return lrc
    }

    // MARK: - Strict Matching (variant + full artist recall + studio-friendly duration scoring)

    static func scoreCandidate(query: StreamQuery, candidate: SaavnSong) -> (score: Double, artistMatched: Bool, reason: String) {
        let qTitleRaw = cleanTitle(query.title)
        let cTitleRaw = cleanTitle(candidate.title)

        let qTitleTokens = tokenize(qTitleRaw)
        let cTitleTokens = tokenize(cTitleRaw)
        let qArtistTokens = tokenize(query.artist)
        let cArtistTokens = tokenize(candidate.artists)

        // 1. Variant mismatch hard-reject (remix / slowed / live / cover / karaoke etc.)
        let qAllTokens = qTitleTokens.union(tokenize(query.title))
        let cAllTokens = cTitleTokens.union(tokenize(candidate.title))
        for kw in variantKeywords {
            if qAllTokens.contains(kw) != cAllTokens.contains(kw) {
                return (0.0, false, "variant mismatch '\(kw)'")
            }
        }

        // 2. Duration scoring (YouTube music videos are often 30–120s longer than the real 320kbps studio song
        //    due to movie intros/dialogues/credits — score smoothly instead of rejecting the exact studio track!)
        var durationScore = 0.75
        if query.durationSec > 10 && candidate.durationSec > 10 {
            let diff = abs(candidate.durationSec - query.durationSec)
            if diff > 180.0 || candidate.durationSec < 60.0 {
                return (0.0, false, String(format: "duration off %.0fs", diff))
            } else if diff <= 3.0 {
                durationScore = 1.0
            } else if diff <= 10.0 {
                durationScore = 0.88
            } else if diff <= 35.0 {
                durationScore = 0.72
            } else {
                durationScore = 0.56
            }
        }

        // 3. Title token overlap
        let titleOverlap: Double
        if !qTitleTokens.isEmpty && !cTitleTokens.isEmpty {
            let inter = Double(qTitleTokens.intersection(cTitleTokens).count)
            if inter == 0 { return (0.0, false, "title mismatch") }
            let recall = inter / Double(qTitleTokens.count)
            let jaccard = inter / Double(qTitleTokens.union(cTitleTokens).count)
            titleOverlap = 0.65 * recall + 0.35 * jaccard
            if qTitleRaw.lowercased() == cTitleRaw.lowercased() {
                durationScore = min(1.0, durationScore + 0.05)
            }
        } else {
            return (0.0, false, "empty title")
        }

        // 4. Full-artist recall (rejects wrong co-singers like Neha Kakkar vs Shreya Ghoshal)
        var artistScore = 0.7
        var artistMatched = false
        if !qArtistTokens.isEmpty && !cArtistTokens.isEmpty {
            let inter = Double(qArtistTokens.intersection(cArtistTokens).count)
            let recall = inter / Double(qArtistTokens.count)
            let jaccard = inter / Double(qArtistTokens.union(cArtistTokens).count)
            artistScore = 0.70 * recall + 0.30 * jaccard
            artistMatched = recall >= 0.60
            if !artistMatched {
                return (0.0, false, String(format: "artist mismatch (%.0f%% recall)", recall * 100))
            }
        } else if !qArtistTokens.isEmpty {
            return (0.0, false, "missing artist credit")
        }

        let total = 0.55 * titleOverlap + 0.25 * artistScore + 0.20 * durationScore
        let reason = String(format: "t=%.0f%% a=%.0f%% d=%.0f%%", titleOverlap * 100, artistScore * 100, durationScore * 100)
        return (total, artistMatched, reason)
    }

    public static func cleanTitle(_ raw: String) -> String {
        var s = raw
        let patterns = [
            "\\s*\\([^)]*(official|video|audio|lyric|lyrics|4k|hd|mv|visualizer|full song|music video|hq)[^)]*\\)",
            "\\s*\\[[^\\]]*(official|video|audio|lyric|lyrics|4k|hd|mv|visualizer|full song|music video|hq)[^\\]]*\\]",
            "\\s*\\|.*$"
        ]
        for p in patterns {
            s = s.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func primaryArtist(_ raw: String) -> String {
        let separators = [",", "&", "feat.", "ft.", "x ", " - "]
        var s = raw
        for sep in separators {
            if let range = s.range(of: sep, options: .caseInsensitive) {
                s = String(s[..<range.lowerBound])
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokenize(_ text: String) -> Set<String> {
        let lower = text.lowercased()
            .replacingOccurrences(of: "[^a-z0-9\\s-]", with: " ", options: .regularExpression)
        let stopWords: Set<String> = ["the", "a", "an", "of", "in", "by", "feat", "ft", "and", "from", "song", "official"]
        return Set(
            lower.split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { $0.count >= 2 && !stopWords.contains($0) }
        )
    }

    private static func htmlUnescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
