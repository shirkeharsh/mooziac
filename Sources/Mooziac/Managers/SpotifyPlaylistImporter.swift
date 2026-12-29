import Foundation

/// Swift port of RoidMooziac's `SpotifyPlaylistSource` + `SpotifyMatcher`.
/// Reads any public Spotify playlist (embed page + anonymous pathfinder pagination for >100 tracks
/// + `spotify.link` short links) and scores YouTube Music candidates accurately.
public enum SpotifyPlaylistImporter {
    public struct Track {
        public let title: String
        public let artists: [String]
        public let durationSec: Int
    }

    public struct PlaylistData {
        public let id: String
        public let name: String
        public let coverUrl: String
        public let tracks: [Track]
        public let truncated: Bool
    }

    public enum ImportError: LocalizedError {
        case invalidLink
        case fetchFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidLink:
                return "That is not a Spotify playlist link."
            case .fetchFailed(let msg):
                return msg
            }
        }
    }

    private static let pageSize = 100
    private static let queryHash = "19ff1327c29e99c208c86d7a9d8f1929cfdf3d3202a0ff4253c821f1901aa94d"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    private static let playlistLinkRegex = try! NSRegularExpression(
        pattern: #"(?:spotify:playlist:|open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?playlist/)([A-Za-z0-9]{22})"#
    )
    private static let shortLinkRegex = try! NSRegularExpression(
        pattern: #"https://(spotify\.link|spotify\.app\.link)/\S+"#
    )
    private static let nextDataRegex = try! NSRegularExpression(
        pattern: #"<script id="__NEXT_DATA__"[^>]*>(.*?)</script>"#,
        options: [.dotMatchesLineSeparators]
    )

    public static func isSpotifyURL(_ input: String) -> Bool {
        let lower = input.lowercased()
        return lower.contains("open.spotify.com/") || lower.contains("spotify:playlist:") || lower.contains("spotify.link/") || lower.contains("spotify.app.link/")
    }

    public static func playlistId(from input: String) -> String? {
        let ns = input as NSString
        guard let m = playlistLinkRegex.firstMatch(in: input, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    public static func fetchPlaylist(from link: String, completion: @escaping (Result<PlaylistData, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try fetchSync(link: link)
                completion(.success(data))
            } catch {
                completion(.failure(error))
            }
        }
    }

    private static func fetchSync(link: String) throws -> PlaylistData {
        let resolvedId: String
        if let id = playlistId(from: link) {
            resolvedId = id
        } else if let id = resolveShortLink(link) {
            resolvedId = id
        } else {
            throw ImportError.invalidLink
        }

        let embedURL = "https://open.spotify.com/embed/playlist/\(resolvedId)"
        let html = try httpGetString(urlString: embedURL, bearerToken: nil)
        let nsHTML = html as NSString
        guard let m = nextDataRegex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)),
              m.numberOfRanges >= 2 else {
            throw ImportError.fetchFailed("Couldn't read this Spotify playlist. Make sure it is public.")
        }
        let rawJSON = nsHTML.substring(with: m.range(at: 1))
        guard let jsonData = rawJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw ImportError.fetchFailed("Couldn't parse Spotify playlist data.")
        }

        let props = dictPath(root, ["props", "pageProps"])
        guard let entity = dictPath(props, ["state", "data", "entity"]) else {
            throw ImportError.fetchFailed("This playlist is private or no longer exists.")
        }

        var tracks: [Track] = []
        if let list = entity["trackList"] as? [[String: Any]] {
            for row in list {
                let title = clean((row["title"] as? String) ?? "")
                guard !title.isEmpty else { continue }
                let subtitle = (row["subtitle"] as? String) ?? ""
                let artists = subtitle.split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }
                let durMs = (row["duration"] as? NSNumber)?.int64Value ?? Int64((row["duration"] as? String) ?? "0") ?? 0
                tracks.append(Track(title: title, artists: artists, durationSec: Int(durMs / 1000)))
            }
        }
        guard !tracks.isEmpty else {
            throw ImportError.fetchFailed("No songs found. Check that the playlist is public.")
        }

        var truncated = false
        if tracks.count >= pageSize {
            let token = (dictPath(props, ["state", "settings", "session"])?["accessToken"] as? String)
            if let token, !token.isEmpty {
                do {
                    try fetchRemainingPages(id: resolvedId, token: token, into: &tracks)
                } catch {
                    truncated = true
                }
            } else {
                truncated = true
            }
        }

        let cover = largestCover(in: (entity["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])
            ?? largestCover(in: (entity["visualIdentity"] as? [String: Any])?["image"] as? [[String: Any]])
            ?? ""
        let rawName = (entity["name"] as? String) ?? (entity["title"] as? String) ?? ""
        let name = clean(rawName).isEmpty ? "Spotify Playlist" : clean(rawName)
        return PlaylistData(id: resolvedId, name: name, coverUrl: cover, tracks: tracks, truncated: truncated)
    }

    private static func fetchRemainingPages(id: String, token: String, into tracks: inout [Track]) throws {
        var offset = tracks.count
        while true {
            var comps = URLComponents(string: "https://api-partner.spotify.com/pathfinder/v1/query")!
            let vars = #"{"uri":"spotify:playlist:\#(id)","offset":\#(offset),"limit":\#(pageSize),"enableWatchFeedEntrypoint":false}"#
            let exts = #"{"persistedQuery":{"version":1,"sha256Hash":"\#(queryHash)"}}"#
            comps.queryItems = [
                URLQueryItem(name: "operationName", value: "fetchPlaylist"),
                URLQueryItem(name: "variables", value: vars),
                URLQueryItem(name: "extensions", value: exts),
            ]
            guard let urlStr = comps.url?.absoluteString else { return }
            let body = try httpGetString(urlString: urlStr, bearerToken: token)
            guard let data = body.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let content = dictPath(root, ["data", "playlistV2", "content"]),
                  let total = (content["totalCount"] as? NSNumber)?.intValue,
                  let items = content["items"] as? [[String: Any]] else {
                throw ImportError.fetchFailed("Unexpected Spotify pagination reply")
            }
            for item in items {
                guard let trackData = dictPath(item, ["itemV2", "data"]) else { continue }
                let title = clean((trackData["name"] as? String) ?? "")
                guard !title.isEmpty else { continue }
                let artistItems = (trackData["artists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
                let artists = artistItems.compactMap { dictPath($0, ["profile"])?["name"] as? String }.map(clean).filter { !$0.isEmpty }
                let durMs = (dictPath(trackData, ["trackDuration"])?["totalMilliseconds"] as? NSNumber)?.int64Value ?? 0
                tracks.append(Track(title: title, artists: artists, durationSec: Int(durMs / 1000)))
            }
            offset += items.count
            if offset >= total || items.isEmpty { return }
        }
    }

    private static func resolveShortLink(_ link: String) -> String? {
        let ns = link as NSString
        guard let m = shortLinkRegex.firstMatch(in: link, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let shortURLString = ns.substring(with: m.range)
        guard let url = URL(string: shortURLString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var found: String?
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            if let finalURL = resp?.url?.absoluteString, let id = playlistId(from: finalURL) {
                found = id
                return
            }
            if let data, let body = String(data: data, encoding: .utf8) {
                found = playlistId(from: body)
            }
        }.resume()
        _ = sem.wait(timeout: .now() + 10)
        return found
    }

    private static func httpGetString(urlString: String, bearerToken: String?) throws -> String {
        guard let url = URL(string: urlString) else {
            throw ImportError.fetchFailed("Invalid Spotify URL")
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let bearerToken {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            req.setValue("WebPlayer", forHTTPHeaderField: "App-platform")
        }
        let sem = DispatchSemaphore(value: 0)
        var resultData: Data?
        var resultErr: Error?
        var statusCode = 0
        URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            resultErr = err
            resultData = data
            statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        }.resume()
        _ = sem.wait(timeout: .now() + 12)
        if let resultErr { throw resultErr }
        guard (200...299).contains(statusCode), let data = resultData, let str = String(data: data, encoding: .utf8) else {
            throw ImportError.fetchFailed("Spotify returned HTTP \(statusCode)")
        }
        return str
    }

    private static func dictPath(_ root: [String: Any]?, _ keys: [String]) -> [String: Any]? {
        var cur: Any? = root
        for key in keys {
            guard let dict = cur as? [String: Any] else { return nil }
            cur = dict[key]
        }
        return cur as? [String: Any]
    }

    private static func largestCover(in sources: [[String: Any]]?) -> String? {
        guard let sources, !sources.isEmpty else { return nil }
        var bestURL: String?
        var bestDim = -1
        for src in sources.reversed() {
            guard let url = src["url"] as? String, !url.isEmpty else { continue }
            let w = (src["width"] as? NSNumber)?.intValue ?? 0
            let h = (src["height"] as? NSNumber)?.intValue ?? 0
            let dim = min(w > 0 ? w : h, h > 0 ? h : w)
            if dim > bestDim {
                bestDim = dim
                bestURL = url
            }
        }
        return bestURL
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Candidate Matching (Exact RoidMooziac `SpotifyMatcher` algorithm)

    private static let noiseBracketsRegex = try! NSRegularExpression(
        pattern: #"[(\[][^)\]]*\b(from|feat\.?|ft\.?|with|remaster(ed)?|official)\b[^)\]]*[)\]]"#,
        options: [.caseInsensitive]
    )
    private static let noiseSuffixRegex = try! NSRegularExpression(
        pattern: #"\s[-–]\s.*\b(from|remaster(ed)?|feat\.?)\b.*$"#,
        options: [.caseInsensitive]
    )
    private static let versionMarkers: Set<String> = [
        "remix", "live", "acoustic", "karaoke", "instrumental", "slowed", "reverb", "lofi", "cover", "sped"
    ]

    public static func matchScore(
        wantedTitle: String,
        wantedArtists: [String],
        wantedDurationSec: Int,
        candidateTitle: String,
        candidateArtists: String,
        candidateDurationSec: Int
    ) -> Double? {
        let wanted = Set(titleWords(wantedTitle))
        let found = Set(titleWords(candidateTitle))
        guard !wanted.isEmpty, !found.isEmpty else { return nil }

        let titleScore = Double(wanted.intersection(found).count) / Double(max(wanted.count, found.count))
        guard titleScore >= 0.5 else { return nil }

        let haystack = " " + normalizedWords(candidateArtists).joined(separator: " ") + " "
        let artistMatch = wantedArtists.contains { name in
            let needle = normalizedWords(name).joined(separator: " ")
            return !needle.isEmpty && haystack.contains(" \(needle) ")
        }
        let artistScore = artistMatch ? 1.0 : 0.0

        let durationScore: Double
        if wantedDurationSec <= 0 || candidateDurationSec <= 0 {
            durationScore = 0.5
        } else {
            let diff = abs(wantedDurationSec - candidateDurationSec)
            if diff <= 3 { durationScore = 1.0 }
            else if diff <= 10 { durationScore = 0.6 }
            else if diff <= 30 { durationScore = 0.2 }
            else { durationScore = 0.0 }
        }

        let wantedAll = Set(normalizedWords(wantedTitle))
        let foundAll = Set(normalizedWords(candidateTitle))
        let wrongVersion = versionMarkers.contains { wantedAll.contains($0) != foundAll.contains($0) }

        let total = 0.55 * titleScore + 0.30 * artistScore + 0.15 * durationScore - (wrongVersion ? 0.25 : 0.0)
        return total >= 0.6 ? total : nil
    }

    private static func titleWords(_ value: String) -> [String] {
        var s = value.lowercased()
        let r1 = NSRange(location: 0, length: (s as NSString).length)
        s = noiseBracketsRegex.stringByReplacingMatches(in: s, range: r1, withTemplate: " ")
        let r2 = NSRange(location: 0, length: (s as NSString).length)
        s = noiseSuffixRegex.stringByReplacingMatches(in: s, range: r2, withTemplate: "")
        return normalizedWords(s)
    }

    private static func normalizedWords(_ value: String) -> [String] {
        let folded = value.lowercased().folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
