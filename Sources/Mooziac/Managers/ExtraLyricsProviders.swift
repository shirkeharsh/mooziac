import Foundation

/// Full Android (`RoidMooziac/core-lyrics`) parity synced lyrics fallback chain for macOS:
/// 1. BetterLyrics (Apple Music TTML word-level synced lyrics → LRC)
/// 2. YouLyPlus / LyricsPlus (6 mirrors raced in parallel)
/// 3. SimpMusic Lyrics API (by YouTube videoId)
/// 4. NetEase Cloud Music public LRC endpoint
/// 5. KuGou public LRC endpoint
enum ExtraLyricsProviders {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 7
        return URLSession(configuration: cfg)
    }()

    private static let youLyServers: [String] = [
        "https://lyricsplus.prjktla.my.id",
        "https://lyricsplus.atomix.one",
        "https://lyricsplus.binimum.org",
        "https://lyricsplus.prjktla.workers.dev",
        "https://lyricsplus-seven.vercel.app",
        "https://lyrics-plus-backend.vercel.app"
    ]

    private static var lastWorkingYouLyServer: String?
    private static let serverLock = NSLock()

    static func fetchSyncedLRC(
        videoId: String?,
        title: String,
        artist: String,
        durationSec: Double,
        completion: @escaping (String?) -> Void
    ) {
        let cleanTitle = LyricsManager.cleanSongInfo(title)
        let cleanArtist = isLabelLikeArtist(artist) ? "" : LyricsManager.cleanSongInfo(artist)

        // 1. BetterLyrics (TTML)
        fetchBetterLyrics(title: cleanTitle, artist: cleanArtist, durationSec: durationSec) { blLrc in
            if let lrc = blLrc, hasTimestamps(lrc) {
                BridgeIssueLogger.shared.info("LYRICS", "Hit BetterLyrics for '\(cleanTitle)'")
                completion(lrc)
                return
            }
            // 2. YouLyPlus (6 community mirrors raced in parallel)
            fetchYouLyPlus(title: cleanTitle, artist: cleanArtist, durationSec: durationSec) { ylLrc in
                if let lrc = ylLrc, hasTimestamps(lrc) {
                    BridgeIssueLogger.shared.info("LYRICS", "Hit YouLyPlus for '\(cleanTitle)'")
                    completion(lrc)
                    return
                }
                // 3. SimpMusic (by YouTube videoId)
                fetchSimpMusic(videoId: videoId, durationSec: durationSec) { simpLrc in
                    if let lrc = simpLrc, hasTimestamps(lrc) {
                        BridgeIssueLogger.shared.info("LYRICS", "Hit SimpMusic for '\(cleanTitle)'")
                        completion(lrc)
                        return
                    }
                    // 4. NetEase
                    fetchNetEase(title: cleanTitle, artist: cleanArtist, durationSec: durationSec) { neLrc in
                        if let lrc = neLrc, hasTimestamps(lrc) {
                            BridgeIssueLogger.shared.info("LYRICS", "Hit NetEase for '\(cleanTitle)'")
                            completion(lrc)
                            return
                        }
                        // 5. KuGou
                        fetchKuGou(title: cleanTitle, artist: cleanArtist, durationSec: durationSec) { kgLrc in
                            if let lrc = kgLrc, hasTimestamps(lrc) {
                                BridgeIssueLogger.shared.info("LYRICS", "Hit KuGou for '\(cleanTitle)'")
                                completion(lrc)
                                return
                            }
                            completion(nil)
                        }
                    }
                }
            }
        }
    }

    private static func isLabelLikeArtist(_ artist: String) -> Bool {
        let lower = artist.lowercased()
        let markers = ["t-series", "tips official", "zee music", "sony music", "yrf", "saregama", "speed records", "vevo", "eros now", "shemaroo", "classics", "records"]
        return markers.contains { lower.contains($0) }
    }

    private static func hasTimestamps(_ text: String) -> Bool {
        text.range(of: "\\[\\d{1,2}:\\d{2}", options: .regularExpression) != nil
    }

    // MARK: - 1. BetterLyrics (https://lyrics-api.boidu.dev/getLyrics)

    private static func fetchBetterLyrics(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        guard !title.isEmpty, var comps = URLComponents(string: "https://lyrics-api.boidu.dev/getLyrics") else {
            completion(nil); return
        }
        var items = [URLQueryItem(name: "s", value: title)]
        if !artist.isEmpty { items.append(URLQueryItem(name: "a", value: artist)) }
        if durationSec > 0 { items.append(URLQueryItem(name: "d", value: String(Int(durationSec)))) }
        comps.queryItems = items
        guard let url = comps.url else { completion(nil); return }

        session.dataTask(with: url) { data, resp, _ in
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ttml = json["ttml"] as? String, !ttml.isEmpty else {
                completion(nil); return
            }
            let lrc = convertTTMLToLRC(ttml)
            completion(lrc.isEmpty ? nil : lrc)
        }.resume()
    }

    private static func convertTTMLToLRC(_ ttml: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<p[^>]*begin=\"([^\"]+)\"[^>]*>(.*?)</p>", options: [.dotMatchesLineSeparators]) else {
            return ""
        }
        let ns = ttml as NSString
        let matches = regex.matches(in: ttml, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        for m in matches where m.numberOfRanges >= 3 {
            let beginStr = ns.substring(with: m.range(at: 1))
            var body = ns.substring(with: m.range(at: 2))
            // Strip translation/bg/span tags cleanly leaving readable lyric line
            body = body.replacingOccurrences(of: "<span[^>]*role=\"x-(?:translation|roman)\"[^>]*>.*?</span>", with: "", options: [.regularExpression, .caseInsensitive])
            body = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            body = body.replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, let sec = parseTTMLTime(beginStr) else { continue }
            let ms = Int(sec * 1000)
            out.append(String(format: "[%02d:%02d.%02d]%@", ms / 60000, (ms % 60000) / 1000, (ms % 1000) / 10, body))
        }
        return out.joined(separator: "\n")
    }

    private static func parseTTMLTime(_ s: String) -> Double? {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return Double(s)
    }

    // MARK: - 2. YouLyPlus / LyricsPlus (6 mirrors raced in parallel)

    private static func fetchYouLyPlus(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        guard !title.isEmpty else { completion(nil); return }
        serverLock.lock()
        let promoted = lastWorkingYouLyServer
        serverLock.unlock()
        let ordered = promoted.map { p in [p] + youLyServers.filter { $0 != p } } ?? youLyServers

        let lock = NSLock()
        var finished = false
        var remaining = ordered.count

        for srv in ordered {
            guard var comps = URLComponents(string: "\(srv)/v2/lyrics/get") else {
                lock.lock(); remaining -= 1; let done = !finished && remaining == 0; lock.unlock()
                if done { completion(nil) }
                continue
            }
            var items = [URLQueryItem(name: "title", value: title)]
            if !artist.isEmpty { items.append(URLQueryItem(name: "artist", value: artist)) }
            if durationSec > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(durationSec)))) }
            comps.queryItems = items
            guard let url = comps.url else {
                lock.lock(); remaining -= 1; let done = !finished && remaining == 0; lock.unlock()
                if done { completion(nil) }
                continue
            }
            session.dataTask(with: url) { data, resp, _ in
                var found: String?
                if let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let synced = json["syncedLyrics"] as? String, hasTimestamps(synced) {
                        found = synced
                    } else if let itemsArr = json["lyrics"] as? [[String: Any]], !itemsArr.isEmpty {
                        let converted = convertYouLyItemsToLRC(itemsArr)
                        if hasTimestamps(converted) { found = converted }
                    }
                }
                lock.lock()
                if let found, !finished {
                    finished = true
                    lock.unlock()
                    serverLock.lock(); lastWorkingYouLyServer = srv; serverLock.unlock()
                    completion(found)
                    return
                }
                remaining -= 1
                let done = !finished && remaining == 0
                lock.unlock()
                if done { completion(nil) }
            }.resume()
        }
    }

    private static func convertYouLyItemsToLRC(_ items: [[String: Any]]) -> String {
        var out: [String] = []
        for item in items {
            let ms = (item["time"] as? NSNumber)?.intValue ?? 0
            let text: String = {
                if let t = item["text"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty {
                    return t.trimmingCharacters(in: .whitespaces)
                }
                if let syls = item["syllabus"] as? [[String: Any]] {
                    return syls.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespaces)
                }
                return ""
            }()
            guard !text.isEmpty else { continue }
            out.append(String(format: "[%02d:%02d.%02d]%@", ms / 60000, (ms % 60000) / 1000, (ms % 1000) / 10, text))
        }
        return out.joined(separator: "\n")
    }

    // MARK: - 3. SimpMusic

    private static func fetchSimpMusic(videoId: String?, durationSec: Double, completion: @escaping (String?) -> Void) {
        guard let vid = videoId, vid.count == 11,
              let url = URL(string: "https://api-lyrics.simpmusic.org/v1/\(vid)") else {
            completion(nil); return
        }
        var req = URLRequest(url: url)
        req.setValue("Mooziac/1.3", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: req) { data, response, _ in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = root["data"] as? [[String: Any]] else {
                completion(nil); return
            }
            var bestSynced: String?
            var bestDiff = Double.greatestFiniteMagnitude
            for item in items {
                let d = (item["duration"] as? NSNumber)?.doubleValue ?? 0
                let diff = (durationSec > 0 && d > 0) ? abs(d - durationSec) : 0
                if durationSec > 0 && d > 0 && diff > 45 && items.count > 1 { continue }
                if let synced = (item["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !synced.isEmpty, diff < bestDiff {
                    bestDiff = diff
                    bestSynced = synced
                }
            }
            completion(bestSynced)
        }.resume()
    }

    // MARK: - 4. NetEase Cloud Music

    private static func fetchNetEase(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://music.163.com/api/search/get/web") else {
            completion(nil); return
        }
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let searchURL = comps.url else { completion(nil); return }
        var req = URLRequest(url: searchURL)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { data, response, _ in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = root["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                completion(nil); return
            }
            let want = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            var bestId: Int64?
            var bestScore = Int.min
            for s in songs {
                guard let id = (s["id"] as? NSNumber)?.int64Value, id > 0 else { continue }
                let sName = (s["name"] as? String ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let durMs = (s["duration"] as? NSNumber)?.doubleValue ?? 0
                let diff = (durationSec > 0 && durMs > 0) ? Int(abs(durMs / 1000.0 - durationSec)) : 0
                if durationSec > 0 && durMs > 0 && diff > 45 && !(sName == want) { continue }
                let score = (sName == want ? 80 : (sName.contains(want) || want.contains(sName) ? 35 : 0)) - min(diff, 60)
                if score > bestScore { bestScore = score; bestId = id }
            }
            guard let songId = bestId,
                  var lComps = URLComponents(string: "https://music.163.com/api/song/lyric") else {
                completion(nil); return
            }
            lComps.queryItems = [
                URLQueryItem(name: "id", value: String(songId)),
                URLQueryItem(name: "lv", value: "1"),
                URLQueryItem(name: "tv", value: "1")
            ]
            guard let lUrl = lComps.url else { completion(nil); return }
            var lReq = URLRequest(url: lUrl)
            lReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            lReq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            session.dataTask(with: lReq) { lData, lResp, _ in
                guard let lHttp = lResp as? HTTPURLResponse, lHttp.statusCode == 200,
                      let lData,
                      let lRoot = try? JSONSerialization.jsonObject(with: lData) as? [String: Any],
                      let lrcObj = lRoot["lrc"] as? [String: Any],
                      let lyric = (lrcObj["lyric"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !lyric.isEmpty else {
                    completion(nil); return
                }
                completion(lyric)
            }.resume()
        }.resume()
    }

    // MARK: - 5. KuGou

    private static func fetchKuGou(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        let keyword = artist.isEmpty ? title : "\(artist) - \(title)"
        guard !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              var comps = URLComponents(string: "https://lyrics.kugou.com/search") else {
            completion(nil); return
        }
        comps.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "duration", value: durationSec > 0 ? String(Int(durationSec * 1000)) : "0")
        ]
        guard let searchURL = comps.url else { completion(nil); return }
        session.dataTask(with: searchURL) { data, response, _ in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let id = first["id"] as? String,
                  let accessKey = first["accesskey"] as? String,
                  var dlComps = URLComponents(string: "https://lyrics.kugou.com/download") else {
                completion(nil); return
            }
            dlComps.queryItems = [
                URLQueryItem(name: "ver", value: "1"),
                URLQueryItem(name: "client", value: "pc"),
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "accesskey", value: accessKey),
                URLQueryItem(name: "fmt", value: "lrc"),
                URLQueryItem(name: "charset", value: "utf8")
            ]
            guard let dlURL = dlComps.url else { completion(nil); return }
            session.dataTask(with: dlURL) { dData, dResp, _ in
                guard let dHttp = dResp as? HTTPURLResponse, dHttp.statusCode == 200,
                      let dData,
                      let dRoot = try? JSONSerialization.jsonObject(with: dData) as? [String: Any],
                      let b64 = dRoot["content"] as? String,
                      let decoded = Data(base64Encoded: b64),
                      let text = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else {
                    completion(nil); return
                }
                completion(text)
            }.resume()
        }.resume()
    }
}
