import Foundation
import Security

/// One user-added source. Same JSON contract as Mooziac Android's `ExternalAudioProvider`.
public struct AudioAddon: Codable, Equatable {
    public var id = UUID().uuidString
    public var name = "Custom Addon"
    public var url: String
    public var resolveUrl = ""
    public var healthUrl = ""
    public var authHeader = ""
    public var authQueryParam = ""
    public var enabled = true
    public var version = ""
}

public enum AddonError: LocalizedError {
    case badURL, unreachable(String)
    public var errorDescription: String? {
        switch self {
        case .badURL: return "Use https:// (http only for 127.0.0.1 / localhost)"
        case .unreachable(let why): return "Could not reach addon (\(why))"
        }
    }
}

public struct AddonRuntimeStatus {
    public let addonId: String
    public let name: String
    public let host: String
    public let enabled: Bool
    public let isPreferred: Bool
    public let lastStatus: String
    public let lastError: String
    public let latencyMs: Int
    public let cooldownRemainingSec: Int
}

/// Manages addon URLs and resolves a track to a direct audio URL.
/// Only reads JSON over HTTP; never downloads or runs addon code.
public final class AddonStreamProvider {
    public static let shared = AddonStreamProvider()

    private let defaults = UserDefaults.standard
    private let listKey = "Mooziac_Addons"
    private let enabledKey = "Mooziac_AddonsEnabled"
    private let preferredAddonKey = "Mooziac_PreferredAddonId"
    private let strictAddonKey = "Mooziac_StrictAddonPriority"
    private let cooldownsKey = "Mooziac_AddonCooldowns"
    private let missesKey = "Mooziac_AddonMisses"
    private let keychainService = "app.mooziac.addon-tokens"
    private let lock = NSLock()
    private var cooldownUntil: [String: Date] = [:]
    private var missUntil: [String: Date] = [:]
    private var perAddonStatus: [String: String] = [:]
    private var perAddonError: [String: String] = [:]
    private var perAddonLatencyMs: [String: Int] = [:]
    private var status = ""
    private static let userAgent = "Mooziac/1.0"

    private init() {
        loadPersistedState()
    }

    private func loadPersistedState() {
        let now = Date().timeIntervalSince1970
        let rawCooldowns = (defaults.dictionary(forKey: cooldownsKey) as? [String: Double]) ?? [:]
        let rawMisses = (defaults.dictionary(forKey: missesKey) as? [String: Double]) ?? [:]
        lock.withLock {
            for (k, ts) in rawCooldowns where ts > now { cooldownUntil[k] = Date(timeIntervalSince1970: ts) }
            for (k, ts) in rawMisses where ts > now { missUntil[k] = Date(timeIntervalSince1970: ts) }
        }
        if let first = lock.withLock({ cooldownUntil.first }) {
            let mins = max(1, Int(first.value.timeIntervalSinceNow / 60))
            if let name = addons.first(where: { $0.id == first.key })?.name {
                report("\(name): paused (resets in ~\(mins) min)")
            }
        }
    }

    private func persistStateLocked() {
        let now = Date().timeIntervalSince1970
        let cd = cooldownUntil.compactMapValues { $0.timeIntervalSince1970 > now ? $0.timeIntervalSince1970 : nil }
        let ms = missUntil.compactMapValues { $0.timeIntervalSince1970 > now ? $0.timeIntervalSince1970 : nil }
        defaults.set(cd, forKey: cooldownsKey)
        defaults.set(ms, forKey: missesKey)
    }
    /// What happened the last time an addon was asked, shown in the UI.
    public var lastStatus: String {
        lock.withLock { status }
    }
    public func report(_ text: String, addonId: String? = nil, error: String? = nil, latencyMs: Int? = nil) {
        lock.withLock {
            status = text
            if let addonId {
                perAddonStatus[addonId] = text
                if let error { perAddonError[addonId] = error }
                if let latencyMs { perAddonLatencyMs[addonId] = latencyMs }
            }
        }
    }
    public func runtimeStatus(for addon: AudioAddon) -> AddonRuntimeStatus {
        let host = URL(string: addon.url)?.host ?? "addon"
        let isPref = preferredAddonId == addon.id
        return lock.withLock {
            let now = Date()
            let cdSec = cooldownUntil[addon.id].map { max(0, Int($0.timeIntervalSince(now).rounded(.up))) } ?? 0
            return AddonRuntimeStatus(
                addonId: addon.id,
                name: addon.name,
                host: host,
                enabled: addon.enabled,
                isPreferred: isPref,
                lastStatus: perAddonStatus[addon.id] ?? "",
                lastError: perAddonError[addon.id] ?? "",
                latencyMs: perAddonLatencyMs[addon.id] ?? 0,
                cooldownRemainingSec: cdSec
            )
        }
    }
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6.0
        c.timeoutIntervalForResource = 8.0
        return URLSession(configuration: c)
    }()

    // MARK: - Storage

    public var isEnabled: Bool {
        get { defaults.bool(forKey: enabledKey) }
        set { defaults.set(newValue, forKey: enabledKey); resetState() }
    }

    /// Optional explicit addon selected by the user (LastWave-style manual priority override).
    public var preferredAddonId: String? {
        get {
            let raw = defaults.string(forKey: preferredAddonKey)
            return (raw?.isEmpty == false) ? raw : nil
        }
        set {
            if let v = newValue, !v.isEmpty {
                defaults.set(v, forKey: preferredAddonKey)
            } else {
                defaults.removeObject(forKey: preferredAddonKey)
            }
        }
    }

    /// When enabled, avoid dropping to JioSaavn during auto-fallback (only addons → YouTube Music).
    public var strictAddonOnly: Bool {
        get { defaults.bool(forKey: strictAddonKey) }
        set { defaults.set(newValue, forKey: strictAddonKey) }
    }

    public var addons: [AudioAddon] {
        guard let data = defaults.data(forKey: listKey),
              let list = try? JSONDecoder().decode([AudioAddon].self, from: data) else { return [] }
        return list
    }

    public func save(_ list: [AudioAddon]) {
        defaults.set(try? JSONEncoder().encode(list), forKey: listKey)
        if let pref = preferredAddonId, !list.contains(where: { $0.id == pref && $0.enabled }) {
            preferredAddonId = nil
        }
        resetState()
    }

    public func setEnabled(id: String, enabled: Bool) {
        var list = addons
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].enabled = enabled
        save(list)
    }

    public func moveUp(id: String) {
        var list = addons
        guard let idx = list.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        list.swapAt(idx, idx - 1)
        save(list)
    }

    public func moveDown(id: String) {
        var list = addons
        guard let idx = list.firstIndex(where: { $0.id == id }), idx + 1 < list.count else { return }
        list.swapAt(idx, idx + 1)
        save(list)
    }

    public func add(_ addon: AudioAddon, token: String) {
        setToken(token, for: addon.id)
        save(addons + [addon])
        isEnabled = true
    }

    public func remove(id: String) {
        setToken("", for: id)
        if preferredAddonId == id { preferredAddonId = nil }
        save(addons.filter { $0.id != id })
    }

    private func resetState() {
        lock.withLock {
            cooldownUntil.removeAll()
            missUntil.removeAll()
            perAddonStatus.removeAll()
            perAddonError.removeAll()
            perAddonLatencyMs.removeAll()
            status = ""
            defaults.removeObject(forKey: cooldownsKey)
            defaults.removeObject(forKey: missesKey)
        }
    }

    private func keychainQuery(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: id]
    }

    private func token(for id: String) -> String {
        var q = keychainQuery(id)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    private func setToken(_ token: String, for id: String) {
        SecItemDelete(keychainQuery(id) as CFDictionary)
        guard !token.isEmpty else { return }
        var q = keychainQuery(id)
        q[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }

    // MARK: - URL / auth helpers

    public static func isAllowed(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased() ?? ""
        if scheme == "https" { return !host.isEmpty }
        return scheme == "http" && (host == "127.0.0.1" || host == "localhost")
    }

    private static func base(of raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/manifest.json") { s.removeLast("/manifest.json".count) }
        return s
    }

    private static func embeddedKey(in raw: String) -> String {
        let parts = URL(string: raw)?.pathComponents ?? []
        guard let i = parts.firstIndex(of: "addon"), i + 1 < parts.count else { return "" }
        let key = parts[i + 1]
        return key.count >= 8 && key.lowercased() != "manifest.json" ? key : ""
    }

    private func authHeaders(token: String, header: String, queryParam: String) -> [String: String] {
        guard !token.isEmpty, queryParam.isEmpty || !header.isEmpty else { return [:] }
        let name = header.isEmpty ? "Authorization" : header
        let prefixed = ["bearer ", "basic ", "token "].contains { token.lowercased().hasPrefix($0) }
        let value = (name.lowercased() == "authorization" && !prefixed) ? "Bearer \(token)" : token
        return [name: value]
    }

    private func request(_ url: URL, token: String, header: String, queryParam: String) -> URLRequest {
        var target = url
        if !token.isEmpty, !queryParam.isEmpty,
           var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = (comps.queryItems ?? []).filter { $0.name != queryParam }
            items.append(URLQueryItem(name: queryParam, value: token))
            comps.queryItems = items
            target = comps.url ?? url
        }
        var req = URLRequest(url: target)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in authHeaders(token: token, header: header, queryParam: queryParam) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return req
    }

    private func getJSON(_ req: URLRequest) async throws -> (status: Int, json: [String: Any]?, retryAfterSec: TimeInterval?) {
        var copy = req
        if copy.value(forHTTPHeaderField: "User-Agent") == nil {
            copy.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (data, resp) = try await session.data(for: copy)
        let http = resp as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let retry = http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        return (status, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], retry)
    }

    // MARK: - Muzo Data (a plain API, not an addon server)

    private static func isMuzo(_ raw: String) -> Bool {
        URL(string: raw)?.host?.lowercased() == "data.kouzu.in"
    }

    /// The key typed in the token field, or one pasted inside the URL.
    private func muzoKey(url: String, token: String) -> String {
        if !token.isEmpty { return token }
        if let r = url.range(of: "(muzo|mz)_live_[A-Za-z0-9_-]+", options: .regularExpression) {
            return String(url[r])
        }
        return Self.embeddedKey(in: url)
    }

    private func muzoLookup(videoId: String, key: String) async throws -> (status: Int, json: [String: Any]?, retryAfterSec: TimeInterval?) {
        var comps = URLComponents(string: "https://data.kouzu.in/api/v1/stream/lossless")!
        comps.queryItems = [URLQueryItem(name: "id", value: videoId)]
        var req = URLRequest(url: comps.url!)
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return try await getJSON(req)
    }

    private static func muzoProblem(_ status: Int, json: [String: Any]? = nil) -> String {
        switch status {
        case 401, 403: return "key is missing or wrong (HTTP \(status))"
        case 404:
            if (json?["queued"] as? Bool) == true {
                return "not cached yet (queued by Muzo — retry in ~1 min)"
            }
            return "does not have this song yet"
        case 429:
            if let limit = (json?["limit"] as? NSNumber)?.intValue,
               let current = (json?["current"] as? NSNumber)?.intValue {
                return "daily quota used up (\(current)/\(limit)) — resets at 00:00 UTC"
            }
            if let err = json?["error"] as? String, !err.isEmpty { return err }
            return "rate limit hit (HTTP 429)"
        default: return "request failed (HTTP \(status))"
        }
    }

    /// Cleans UI-decorated artist strings like `"Song · Ed Sheeran · 3:54"` into `"Ed Sheeran"`.
    public static func cleanArtist(_ raw: String) -> String {
        let parts = raw.components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let prefixes = Set(["song", "video", "single", "album", "ep", "music video"])
        let filtered = parts.filter { p in
            let low = p.lowercased()
            if prefixes.contains(low) { return false }
            if low.range(of: "^\\d+:\\d{2}(:\\d{2})?$", options: .regularExpression) != nil { return false }
            if low.range(of: "^[\\d.,]+[kmb]?\\s*(plays|views)$", options: .regularExpression) != nil { return false }
            return true
        }
        return filtered.first ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strict LastWave-style search matching so alternate YouTube upload IDs find
    /// lossless matches without ever picking a remix, cover, slowed version, or wrong song.
    private func searchAlternateIds(baseURL: String, query: StreamQuery, token: String, header: String, queryParam: String) async -> [String] {
        let cleanTitle = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return [] }
        let cleanedArtist = Self.cleanArtist(query.artist)
        let searchTerm = [cleanTitle, cleanedArtist]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .replacingOccurrences(of: "\\b(song|official|music|video|audio|lyrics)\\b", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchTerm.isEmpty,
              var comps = URLComponents(string: baseURL + "/search") else { return [] }
        comps.queryItems = [URLQueryItem(name: "q", value: searchTerm)]
        guard let url = comps.url, Self.isAllowed(url) else { return [] }
        var searchReq = request(url, token: token, header: header, queryParam: queryParam)
        searchReq.timeoutInterval = 1.8
        guard let res = try? await getJSON(searchReq),
              (200..<300).contains(res.status),
              let tracks = res.json?["tracks"] as? [[String: Any]] else { return [] }

        func norm(_ s: String) -> String {
            s.lowercased()
                .replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "[^a-z0-9\\s]", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let targetTitle = norm(cleanTitle)
        let targetArtist = norm(cleanedArtist)
        let targetLower = (cleanTitle + " " + cleanedArtist).lowercased()
        let unwantedTags = ["live", "slowed", "reverb", "remix", "hardtekk", "cover", "drum lesson", "karaoke", "instrumental", "loop pedal", " x "]

        var scored: [(id: String, score: Double)] = []
        for t in tracks {
            guard let id = t["id"] as? String, !id.isEmpty, id != query.videoId else { continue }
            let rawTitle = (t["title"] as? String) ?? ""
            let rawArtist = (t["artist"] as? String) ?? ""
            let candLower = (rawTitle + " " + rawArtist).lowercased()
            // Reject alternate editions (live/slowed/remix/cover/mashup) unless the user asked for them.
            if unwantedTags.contains(where: { candLower.contains($0) && !targetLower.contains($0) }) { continue }
            // Also reject parenthetical tags like "(Live)" when target doesn't say live.
            let candTitle = norm(rawTitle)
            guard !candTitle.isEmpty, candTitle == targetTitle || candTitle.contains(targetTitle) || targetTitle.contains(candTitle) else { continue }

            let dur = (t["duration"] as? NSNumber)?.doubleValue ?? 0
            if query.durationSec > 0, dur > 0, abs(dur - query.durationSec) > 5 { continue }

            var score = (candTitle == targetTitle) ? 100.0 : 60.0
            let candArtist = norm(rawArtist)
            let artistTokens = targetArtist.split(separator: " ").filter { $0.count > 2 }
            let overlap = artistTokens.filter { candArtist.contains($0) }.count
            score += Double(overlap) * 20.0
            if dur > 0 && query.durationSec > 0 { score += max(0, 15.0 - abs(dur - query.durationSec) * 3.0) }
            if dur > 0 { score += 10.0 }
            scored.append((id, score))
        }
        return scored.sorted { $0.score > $1.score }.prefix(1).map(\.id)
    }

    private func extractURLs(from json: [String: Any]) -> [URL] {
        var raws: [String] = []
        if let u = json["url"] as? String, !u.isEmpty { raws.append(u) }
        if let u = json["losslessUrl"] as? String, !u.isEmpty { raws.append(u) }
        if let list = json["urls"] as? [String] { raws.append(contentsOf: list) }
        if let list = json["losslessUrls"] as? [String] { raws.append(contentsOf: list) }
        var seen = Set<String>()
        var out: [URL] = []
        for raw in raws where seen.insert(raw).inserted {
            if let u = URL(string: raw), Self.isAllowed(u) { out.append(u) }
        }
        return out
    }

    private func parseMuzoQuality(_ json: [String: Any]) -> (mime: String, bitDepth: Int, bitrateKbps: Int, label: String) {
        let q = (json["quality"] as? String ?? "").lowercased()
        let fmt = (json["format"] as? String ?? "").lowercased()
        let explicitBitDepth = (json["bitDepth"] as? NSNumber)?.intValue ?? 0
        let explicitKbps = (json["bitrateKbps"] as? NSNumber)?.intValue ?? (json["bitrate"] as? NSNumber)?.intValue ?? 0
        if fmt == "m4a" || fmt == "aac" || q.contains("high") && !q.contains("lossless") {
            let kbps = explicitKbps > 0 ? explicitKbps : 256
            return ("audio/mp4", 0, kbps, "AAC \(kbps)k")
        }
        let bits = explicitBitDepth > 0 ? explicitBitDepth : (q.contains("24") ? 24 : (q.contains("16") ? 16 : 0))
        let label = bits > 0 ? "\(bits)-bit FLAC" : "FLAC"
        return ("audio/flac", bits, explicitKbps, label)
    }

    private func buildMuzoStreams(addon: AudioAddon, key: String, vid: String, outer: [String: Any], query: StreamQuery) -> [ResolvedStream] {
        let json = (outer["data"] as? [String: Any]) ?? outer
        let urls = extractURLs(from: json)
        guard !urls.isEmpty else {
            report("\(addon.name): no audio link in reply (fields: \(json.keys.sorted().joined(separator: ", ")))")
            return []
        }
        let qInfo = parseMuzoQuality(json)
        let duration = Double((json["durationSec"] as? NSNumber)?.intValue ?? (json["duration"] as? NSNumber)?.intValue ?? 0)
        if query.durationSec > 0, duration > 0, abs(duration - query.durationSec) > 5 {
            report("\(addon.name): skipped wrong duration (\(Int(duration))s vs \(Int(query.durationSec))s)")
            return []
        }
        let sampleRate = (json["sampleRateHz"] as? NSNumber)?.intValue ?? (json["sampleRate"] as? NSNumber)?.intValue ?? 0
        let mirrorNote = urls.count > 1 ? " (\(urls.count) mirrors)" : ""
        report("\(addon.name): \(qInfo.label) ready\(mirrorNote)")
        return urls.enumerated().map { mirrorIdx, url in
            let mirrorSuffix = urls.count > 1 ? " · M\(mirrorIdx + 1)" : ""
            var stream = ResolvedStream(
                url: url,
                headers: ["Authorization": "Bearer \(key)", "User-Agent": Self.userAgent],
                provider: .addon,
                detail: "\(addon.name) · \(qInfo.label)\(mirrorSuffix)",
                matchedId: vid,
                matchedTitle: query.title,
                matchedArtist: query.artist,
                matchedDurationSec: duration > 0 ? duration : query.durationSec,
                mimeType: qInfo.mime,
                bitrateKbps: qInfo.bitrateKbps
            )
            stream.sampleRateHz = sampleRate
            stream.bitDepth = qInfo.bitDepth
            stream.addonId = addon.id
            return stream
        }
    }

    private func resolveMuzo(_ addon: AudioAddon, query: StreamQuery) async -> [ResolvedStream] {
        let key = muzoKey(url: addon.url, token: token(for: addon.id))
        guard !key.isEmpty else {
            report("\(addon.name): no API key. Remove it and add again with your muzo_live_ key")
            return []
        }
        guard !query.videoId.isEmpty else {
            report("\(addon.name): this song has no YouTube ID")
            return []
        }

        // 1 request per song only (protects Muzo's 100/day free-tier API quota).
        var lastStatus = 404
        var lastJSON: [String: Any]?
        do {
            let res = try await muzoLookup(videoId: query.videoId, key: key)
            lastStatus = res.status
            lastJSON = res.json
            if (200..<300).contains(res.status), let outer = res.json {
                let streams = buildMuzoStreams(addon: addon, key: key, vid: query.videoId, outer: outer, query: query)
                if !streams.isEmpty { return streams }
            } else if res.status != 404 {
                report("\(addon.name): \(Self.muzoProblem(res.status, json: res.json))")
                let isDailyQuota = (res.json?["error"] as? String ?? "").lowercased().contains("daily quota")
                let pause: TimeInterval = res.status == 429
                    ? min(res.retryAfterSec ?? (isDailyQuota ? 1800 : 15), 21600)
                    : 20
                coolDown(addon, seconds: pause)
                return []
            }
        } catch {
            report("\(addon.name): \(error.localizedDescription)")
            coolDown(addon, seconds: 15)
            return []
        }

        let isQueued = (lastJSON?["queued"] as? Bool) == true
        report("\(addon.name): \(Self.muzoProblem(lastStatus, json: lastJSON))")
        if lastStatus == 404 {
            let ttl: TimeInterval = isQueued ? 90 : 600
            lock.withLock {
                missUntil[addon.id + "|" + query.videoId] = Date().addingTimeInterval(ttl)
                persistStateLocked()
            }
        }
        return []
    }

    // MARK: - Add / Test

    /// Accepts a manifest.json URL or a plain base URL (which uses /health and /resolve).
    public func inspect(rawURL: String, token: String, header: String, queryParam: String) async throws -> AudioAddon {
        var clean = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasSuffix("/") { clean.removeLast() }
        guard let url = URL(string: clean), Self.isAllowed(url) else { throw AddonError.badURL }
        if Self.isMuzo(clean) {
            guard !muzoKey(url: clean, token: token).isEmpty else {
                throw AddonError.unreachable("Muzo Data needs your muzo_live_ key in the token field")
            }
            var muzo = AudioAddon(url: clean)
            muzo.name = "Muzo Data"
            return muzo
        }
        let isManifest = clean.lowercased().hasSuffix(".json")
        let base = Self.base(of: clean)
        var addon = AudioAddon(url: clean)
        addon.authHeader = header
        addon.authQueryParam = queryParam
        addon.resolveUrl = base + "/resolve"
        addon.healthUrl = base + "/health"

        if let manifestURL = URL(string: isManifest ? clean : clean + "/manifest.json"),
           let res = try? await getJSON(request(manifestURL, token: token, header: header, queryParam: queryParam)),
           (200..<300).contains(res.status),
           let obj = res.json, let name = obj["name"] as? String, !name.isEmpty {
            let endpoints = obj["endpoints"] as? [String: Any]
            func absolute(_ key: String) -> String? {
                guard let raw = (endpoints?[key] ?? obj[key + "Url"]) as? String, !raw.isEmpty else { return nil }
                return URL(string: raw, relativeTo: manifestURL)?.absoluteString
            }
            addon.name = name
            addon.version = obj["version"] as? String ?? ""
            addon.url = manifestURL.absoluteString
            addon.resolveUrl = absolute("resolve") ?? addon.resolveUrl
            addon.healthUrl = absolute("health") ?? addon.healthUrl
            guard let r = URL(string: addon.resolveUrl), Self.isAllowed(r) else { throw AddonError.badURL }
            return addon
        }

        guard let health = URL(string: addon.healthUrl) else { throw AddonError.badURL }
        let res = try await getJSON(request(health, token: token, header: header, queryParam: queryParam))
        guard (200..<300).contains(res.status) else { throw AddonError.unreachable("HTTP \(res.status)") }
        addon.name = (res.json?["name"] as? String) ?? url.host ?? "Custom Addon"
        addon.version = res.json?["version"] as? String ?? ""
        return addon
    }

    /// Returns round-trip milliseconds.
    public func test(_ addon: AudioAddon) async throws -> Int {
        if Self.isMuzo(addon.url) {
            // One real lookup (uses 1 Muzo credit), using the song from Muzo's own docs.
            let start = Date()
            let res = try await muzoLookup(videoId: "R-hYM3BqTbA", key: muzoKey(url: addon.url, token: token(for: addon.id)))
            guard (200..<300).contains(res.status) else { throw AddonError.unreachable(Self.muzoProblem(res.status)) }
            return Int(Date().timeIntervalSince(start) * 1000)
        }
        var last = "no endpoint"
        for raw in [addon.healthUrl, Self.base(of: addon.url) + "/manifest.json"] {
            guard let url = URL(string: raw), Self.isAllowed(url) else { continue }
            let start = Date()
            let res = try await getJSON(request(url, token: token(for: addon.id), header: addon.authHeader, queryParam: addon.authQueryParam))
            if (200..<300).contains(res.status), res.json != nil {
                return Int(Date().timeIntervalSince(start) * 1000)
            }
            last = "HTTP \(res.status)"
        }
        throw AddonError.unreachable(last)
    }

    // MARK: - Resolve

    private func isUsable(_ addon: AudioAddon, key: String) -> Bool {
        lock.withLock {
            let now = Date()
            if let until = cooldownUntil[addon.id], until > now { return false }
            if let until = missUntil[addon.id + "|" + key], until > now { return false }
            return true
        }
    }

    public func shouldTry(_ query: StreamQuery, excludeAddonIds: Set<String> = [], targetAddonId: String? = nil) -> Bool {
        let key = query.videoId.isEmpty ? query.title : query.videoId
        guard isEnabled && !key.isEmpty else { return false }
        let target = targetAddonId ?? preferredAddonId
        if let target, addons.contains(where: { $0.id == target && $0.enabled && !excludeAddonIds.contains($0.id) }) {
            return true
        }
        return addons.contains { $0.enabled && !excludeAddonIds.contains($0.id) && isUsable($0, key: key) }
    }

    private func coolDown(_ addon: AudioAddon, seconds: TimeInterval = 30) {
        lock.withLock {
            cooldownUntil[addon.id] = Date().addingTimeInterval(seconds)
            if seconds >= 60 { persistStateLocked() }
        }
    }

    /// Queries enabled addons respecting priority order and `targetAddonId`/`preferredAddonId`.
    /// When an explicit addon is selected, bypasses cooldown/miss cache and returns its stream first,
    /// falling back across remaining enabled addons in user priority order.
    public func resolveAll(query: StreamQuery, excludeAddonIds: Set<String> = [], targetAddonId: String? = nil) async -> [ResolvedStream] {
        guard isEnabled else { return [] }
        let key = query.videoId.isEmpty ? query.title : query.videoId
        guard !key.isEmpty else { return [] }
        let explicitId = targetAddonId ?? preferredAddonId
        let allEnabled = addons.filter { $0.enabled && !excludeAddonIds.contains($0.id) }
        guard !allEnabled.isEmpty else { return [] }

        var ordered: [AudioAddon] = []
        if let explicitId, let chosen = allEnabled.first(where: { $0.id == explicitId }) {
            ordered.append(chosen)
            // Keep remaining usable addons as automatic fallback candidates.
            ordered.append(contentsOf: allEnabled.filter { $0.id != explicitId && isUsable($0, key: key) })
        } else {
            ordered = allEnabled.filter { isUsable($0, key: key) }
        }
        guard !ordered.isEmpty else { return [] }

        let priorityIndex = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.id, $0) })
        var results: [ResolvedStream] = []
        await withTaskGroup(of: (String, [ResolvedStream]).self) { group in
            for addon in ordered {
                group.addTask { [weak self] in
                    guard let self else { return (addon.id, []) }
                    let start = Date()
                    let streams = await self.resolveSingle(addon, query: query, key: key)
                    let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    let stamped = streams.map { s -> ResolvedStream in
                        var copy = s
                        copy.resolveLatencyMs = ms
                        return copy
                    }
                    if let first = stamped.first {
                        self.report("\(addon.name): \(first.qualitySummary) (\(ms) ms)", addonId: addon.id, error: "", latencyMs: ms)
                    } else {
                        self.lock.withLock { self.perAddonLatencyMs[addon.id] = ms }
                    }
                    return (addon.id, stamped)
                }
            }
            for await (_, streams) in group {
                results.append(contentsOf: streams)
            }
        }

        let sorted: [ResolvedStream]
        if let explicitId, results.contains(where: { $0.addonId == explicitId }) {
            sorted = results.sorted { a, b in
                let aPref = (a.addonId == explicitId)
                let bPref = (b.addonId == explicitId)
                if aPref != bPref { return aPref }
                return a.qualityScore > b.qualityScore
            }
        } else {
            sorted = results.sorted { a, b in
                if a.isLossless != b.isLossless { return a.isLossless }
                let ai = priorityIndex[a.addonId] ?? 999
                let bi = priorityIndex[b.addonId] ?? 999
                if ai != bi { return ai < bi }
                return a.qualityScore > b.qualityScore
            }
        }
        if let best = sorted.first {
            let uniqueAddons = Set(sorted.map(\.addonId)).count
            if ordered.count > 1 && uniqueAddons > 1 {
                report("Selected \(best.detail) (\(best.qualitySummary)) · \(uniqueAddons)/\(ordered.count) addons ready")
            } else if sorted.count > 1 {
                report("\(best.detail) (\(best.qualitySummary), \(sorted.count) mirrors)")
            } else {
                report("\(best.detail) (\(best.qualitySummary))")
            }
        }
        return sorted
    }

    public func resolve(query: StreamQuery, excludeAddonIds: Set<String> = [], targetAddonId: String? = nil) async -> ResolvedStream? {
        await resolveAll(query: query, excludeAddonIds: excludeAddonIds, targetAddonId: targetAddonId).first
    }

    private func resolveSingle(_ addon: AudioAddon, query: StreamQuery, key: String) async -> [ResolvedStream] {
        if Self.isMuzo(addon.url) {
            return await resolveMuzo(addon, query: query)
        }
        var candidates: [URL] = []
        if let r = URL(string: addon.resolveUrl),
           var comps = URLComponents(url: r, resolvingAgainstBaseURL: true) {
            var items = comps.queryItems ?? []
            items += [URLQueryItem(name: "videoId", value: query.videoId),
                      URLQueryItem(name: "title", value: query.title),
                      URLQueryItem(name: "artist", value: query.artist),
                      URLQueryItem(name: "duration", value: String(Int(query.durationSec))),
                      URLQueryItem(name: "quality", value: "lossless")]
            comps.queryItems = items
            if let u = comps.url { candidates.append(u) }
        }
        if !query.videoId.isEmpty, let s = URL(string: Self.base(of: addon.url) + "/stream/" + query.videoId) {
            if addon.url.contains("/addon/") || addon.url.contains("/a/") { candidates.insert(s, at: 0) } else { candidates.append(s) }
        }

        let secret = token(for: addon.id)
        var sawMiss = false
        var sawQueued = false
        var triedSearch = false
        var idx = 0
        while idx < candidates.count {
            let endpoint = candidates[idx]
            idx += 1
            guard Self.isAllowed(endpoint) else { continue }
            do {
                let res = try await getJSON(request(endpoint, token: secret, header: addon.authHeader, queryParam: addon.authQueryParam))
                if res.status == 404 || res.status == 204 {
                    sawMiss = true
                    if (res.json?["queued"] as? Bool) == true { sawQueued = true }
                    let msg = sawQueued ? "not cached yet (queued — retry in ~1 min)" : "does not have this song (HTTP \(res.status))"
                    report("\(addon.name): \(msg)", addonId: addon.id, error: msg)
                    if !triedSearch && idx == candidates.count && !query.title.isEmpty {
                        triedSearch = true
                        let altIds = await searchAlternateIds(baseURL: Self.base(of: addon.url), query: query, token: secret, header: addon.authHeader, queryParam: addon.authQueryParam)
                        for altId in altIds {
                            if let s = URL(string: Self.base(of: addon.url) + "/stream/" + altId) { candidates.append(s) }
                        }
                    }
                    continue
                }
                if res.status >= 500 {
                    let msg = "server error (HTTP \(res.status))"
                    report("\(addon.name): \(msg)", addonId: addon.id, error: msg)
                    coolDown(addon, seconds: 45); break
                }
                guard (200..<300).contains(res.status), let json = res.json else {
                    let msg = "refused the request (HTTP \(res.status))"
                    report("\(addon.name): \(msg)", addonId: addon.id, error: msg)
                    continue
                }
                let streams = parseAll(json, addon: addon, token: secret, query: query)
                guard !streams.isEmpty else {
                    let msg = "reply had no usable audio link"
                    report("\(addon.name): \(msg)", addonId: addon.id, error: msg)
                    continue
                }
                report("\(addon.name): found the song", addonId: addon.id, error: "")
                return streams
            } catch {
                let msg = error.localizedDescription
                report("\(addon.name): \(msg)", addonId: addon.id, error: msg)
                coolDown(addon, seconds: 45)
                break
            }
        }
        if sawMiss {
            let ttl: TimeInterval = sawQueued ? 90 : 600
            lock.withLock {
                missUntil[addon.id + "|" + key] = Date().addingTimeInterval(ttl)
                persistStateLocked()
            }
        }
        return []
    }

    private func parseAll(_ json: [String: Any], addon: AudioAddon, token: String, query: StreamQuery) -> [ResolvedStream] {
        if let available = json["available"] as? Bool, !available { return [] }
        if let available = json["available"] as? [String: Any], let lossless = available["lossless"] as? Bool, !lossless { return [] }
        let urls = extractURLs(from: json)
        guard !urls.isEmpty else { return [] }

        func number(_ keys: String...) -> Int {
            keys.compactMap { (json[$0] as? NSNumber)?.intValue }.first { $0 > 0 } ?? 0
        }
        let duration = Double(number("durationSec", "duration"))
        if query.durationSec > 0, duration > 0, abs(duration - query.durationSec) > 5 { return [] }

        let format = (json["format"] as? String ?? "").lowercased()
        let mimeByFormat = ["flac": "audio/flac", "alac": "audio/alac", "wav": "audio/wav", "aiff": "audio/aiff",
                            "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/mp4"]
        let mime = (json["mimeType"] as? String) ?? mimeByFormat[format] ?? "audio/flac"

        var headers = json["headers"] as? [String: String] ?? [:]
        var secret = token
        if secret.isEmpty, (json["authRequired"] as? Bool) == true { secret = Self.embeddedKey(in: addon.url) }
        headers.merge(authHeaders(token: secret, header: addon.authHeader, queryParam: addon.authQueryParam)) { a, _ in a }
        if headers["User-Agent"] == nil { headers["User-Agent"] = Self.userAgent }

        let qStr = (json["quality"] as? String ?? "").lowercased()
        let parsedBits = number("bitDepth") > 0 ? number("bitDepth") : (qStr.contains("24") ? 24 : (qStr.contains("16") ? 16 : 0))
        let baseLabel: String
        if mime.contains("flac") { baseLabel = "FLAC" }
        else if mime.contains("alac") { baseLabel = "ALAC" }
        else if mime.contains("wav") { baseLabel = "WAV" }
        else if mime.contains("opus") || mime.contains("webm") { baseLabel = "Opus" }
        else if mime.contains("mpeg") || mime.contains("mp3") { baseLabel = "MP3" }
        else { baseLabel = "AAC" }

        return urls.enumerated().map { idx, url in
            let mirrorSuffix = urls.count > 1 ? " · M\(idx + 1)" : ""
            var stream = ResolvedStream(
                url: url,
                headers: headers,
                provider: .addon,
                detail: "\(addon.name) · \(baseLabel)\(mirrorSuffix)",
                matchedId: query.videoId,
                matchedTitle: query.title,
                matchedArtist: query.artist,
                matchedDurationSec: duration > 0 ? duration : query.durationSec,
                mimeType: mime,
                bitrateKbps: number("bitrateKbps", "bitrate")
            )
            stream.sampleRateHz = number("sampleRateHz", "sampleRate")
            stream.bitDepth = parsedBits
            stream.addonId = addon.id
            return stream
        }
    }
}
