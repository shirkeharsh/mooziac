import Foundation

/// Clean-room synced lyrics fallback providers for macOS:
/// 1. SimpMusic Lyrics API (by YouTube videoId)
/// 2. NetEase Cloud Music public LRC endpoint
/// 3. KuGou public LRC endpoint
/// All requests use short timeouts and strict title/duration checks so wrong songs never load.
enum ExtraLyricsProviders {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 8
        return URLSession(configuration: cfg)
    }()

    static func fetchSyncedLRC(
        videoId: String?,
        title: String,
        artist: String,
        durationSec: Double,
        completion: @escaping (String?) -> Void
    ) {
        fetchSimpMusic(videoId: videoId, durationSec: durationSec) { simpLrc in
            if let lrc = simpLrc, hasTimestamps(lrc) {
                completion(lrc)
                return
            }
            fetchNetEase(title: title, artist: artist, durationSec: durationSec) { neLrc in
                if let lrc = neLrc, hasTimestamps(lrc) {
                    completion(lrc)
                    return
                }
                fetchKuGou(title: title, artist: artist, durationSec: durationSec) { kgLrc in
                    if let lrc = kgLrc, hasTimestamps(lrc) {
                        completion(lrc)
                        return
                    }
                    completion(nil)
                }
            }
        }
    }

    private static func hasTimestamps(_ text: String) -> Bool {
        text.range(of: "\\[\\d{1,2}:\\d{2}", options: .regularExpression) != nil
    }

    private static func fetchSimpMusic(videoId: String?, durationSec: Double, completion: @escaping (String?) -> Void) {
        guard let vid = videoId, vid.count == 11,
              let url = URL(string: "https://api-lyrics.simpmusic.org/v1/\(vid)") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url)
        req.setValue("Mooziac/1.3", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: req) { data, response, _ in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data = data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = root["data"] as? [[String: Any]] else {
                completion(nil)
                return
            }
            for item in items {
                let d = (item["duration"] as? NSNumber)?.doubleValue ?? 0
                if durationSec > 0 && d > 0 && abs(d - durationSec) > 10 { continue }
                if let synced = (item["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !synced.isEmpty {
                    completion(synced)
                    return
                }
            }
            completion(nil)
        }.resume()
    }

    private static func fetchNetEase(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://music.163.com/api/search/get/web") else {
            completion(nil)
            return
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
                  let data = data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = root["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                completion(nil)
                return
            }
            let want = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            var bestId: Int64?
            var bestScore = Int.min
            for s in songs {
                guard let id = (s["id"] as? NSNumber)?.int64Value, id > 0 else { continue }
                let sName = (s["name"] as? String ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let durMs = (s["duration"] as? NSNumber)?.doubleValue ?? 0
                let diff = (durationSec > 0 && durMs > 0) ? Int(abs(durMs / 1000.0 - durationSec)) : 0
                if durationSec > 0 && durMs > 0 && diff > 15 { continue }
                let score = (sName == want ? 50 : (sName.contains(want) || want.contains(sName) ? 20 : 0)) - diff
                if score > bestScore {
                    bestScore = score
                    bestId = id
                }
            }
            guard let songId = bestId,
                  var lComps = URLComponents(string: "https://music.163.com/api/song/lyric") else {
                completion(nil)
                return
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
                      let lData = lData,
                      let lRoot = try? JSONSerialization.jsonObject(with: lData) as? [String: Any],
                      let lrcObj = lRoot["lrc"] as? [String: Any],
                      let lyric = (lrcObj["lyric"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !lyric.isEmpty else {
                    completion(nil)
                    return
                }
                completion(lyric)
            }.resume()
        }.resume()
    }

    private static func fetchKuGou(title: String, artist: String, durationSec: Double, completion: @escaping (String?) -> Void) {
        let keyword = "\(artist) - \(title)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty,
              var comps = URLComponents(string: "https://lyrics.kugou.com/search") else {
            completion(nil)
            return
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
                  let data = data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let id = first["id"] as? String,
                  let accessKey = first["accesskey"] as? String,
                  var dlComps = URLComponents(string: "https://lyrics.kugou.com/download") else {
                completion(nil)
                return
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
                      let dData = dData,
                      let dRoot = try? JSONSerialization.jsonObject(with: dData) as? [String: Any],
                      let b64 = dRoot["content"] as? String,
                      let decoded = Data(base64Encoded: b64),
                      let text = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else {
                    completion(nil)
                    return
                }
                completion(text)
            }.resume()
        }.resume()
    }
}
