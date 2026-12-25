import Foundation

/// Fetches public SoundCloud playlist or track metadata from SSR hydration JSON (with oEmbed fallback)
/// without requiring API keys or private credentials. Matched tracks are resolved on YouTube Music.
public enum SoundCloudPlaylistImporter {
    public struct TrackMeta {
        public let title: String
        public let artist: String
        public let durationSec: Int
    }

    public struct PlaylistMeta {
        public let title: String
        public let url: String
        public let coverUrl: String?
        public let tracks: [TrackMeta]
        public let truncated: Bool
    }

    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    public static func isSoundCloudURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "soundcloud.com" ||
            host == "www.soundcloud.com" ||
            host == "m.soundcloud.com" ||
            host == "on.soundcloud.com"
    }

    public static func fetchPlaylist(from rawURL: String, completion: @escaping (Result<PlaylistMeta, Error>) -> Void) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), isSoundCloudURL(trimmed) else {
            completion(.failure(makeError(400, "Invalid SoundCloud link.")))
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                completion(.failure(makeError(http.statusCode, "SoundCloud returned HTTP \(http.statusCode).")))
                return
            }
            let finalURL = response?.url?.absoluteString ?? trimmed
            if let data = data,
               let html = String(data: data, encoding: .utf8),
               let parsed = parseHydration(html: html, canonicalURL: finalURL) {
                completion(.success(parsed))
                return
            }

            fetchOEmbed(canonicalURL: finalURL) { oembedResult in
                switch oembedResult {
                case .success(let meta):
                    completion(.success(meta))
                case .failure:
                    completion(.failure(makeError(404, "Couldn't read that SoundCloud playlist. Make sure it's public.")))
                }
            }
        }.resume()
    }

    private static func parseHydration(html: String, canonicalURL: String) -> PlaylistMeta? {
        let marker = "window.__sc_hydration ="
        guard let markerRange = html.range(of: marker),
              let jsonStart = html.range(of: "[", range: markerRange.upperBound..<html.endIndex) else {
            return nil
        }
        let endRange = html.range(of: ";</script>", range: jsonStart.lowerBound..<html.endIndex)
            ?? html.range(of: "</script>", range: jsonStart.lowerBound..<html.endIndex)
        guard let scriptEnd = endRange else { return nil }

        let rawJSON = String(html[jsonStart.lowerBound..<scriptEnd.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ";"))
        guard let jsonData = rawJSON.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
            return nil
        }

        var playlistDict: [String: Any]?
        var soundDict: [String: Any]?
        for entry in entries {
            guard let kind = entry["hydratable"] as? String,
                  let data = entry["data"] as? [String: Any] else { continue }
            if kind == "playlist" { playlistDict = data }
            else if kind == "sound" { soundDict = data }
        }

        if let pl = playlistDict {
            let title = (pl["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackArtist = ((pl["user"] as? [String: Any])?["username"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawTracks = pl["tracks"] as? [[String: Any]] ?? []
            let expectedCount = pl["track_count"] as? Int ?? rawTracks.count
            var tracks: [TrackMeta] = []

            for t in rawTracks {
                guard let tTitle = (t["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !tTitle.isEmpty else { continue } // Skip hydration stubs ({ "id": ... }).
                let tArtist = ((t["user"] as? [String: Any])?["username"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty ?? fallbackArtist
                let durMs = (t["duration"] as? NSNumber)?.doubleValue ?? 0
                let durSec = max(0, Int((durMs / 1000.0).rounded()))
                tracks.append(TrackMeta(title: tTitle, artist: tArtist, durationSec: durSec))
            }

            if !tracks.isEmpty {
                let rawCover = (pl["artwork_url"] as? String) ?? (rawTracks.first?["artwork_url"] as? String)
                return PlaylistMeta(
                    title: (title?.isEmpty == false) ? title! : "SoundCloud Playlist",
                    url: (pl["permalink_url"] as? String) ?? canonicalURL,
                    coverUrl: upgradeArtwork(rawCover),
                    tracks: tracks,
                    truncated: expectedCount > tracks.count || rawTracks.count > tracks.count
                )
            }
        }

        if let s = soundDict,
           let tTitle = (s["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tTitle.isEmpty {
            let tArtist = ((s["user"] as? [String: Any])?["username"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let durMs = (s["duration"] as? NSNumber)?.doubleValue ?? 0
            return PlaylistMeta(
                title: tTitle,
                url: (s["permalink_url"] as? String) ?? canonicalURL,
                coverUrl: upgradeArtwork(s["artwork_url"] as? String),
                tracks: [TrackMeta(title: tTitle, artist: tArtist, durationSec: max(0, Int((durMs / 1000.0).rounded())))],
                truncated: false
            )
        }
        return nil
    }

    private static func fetchOEmbed(canonicalURL: String, completion: @escaping (Result<PlaylistMeta, Error>) -> Void) {
        var comps = URLComponents(string: "https://soundcloud.com/oembed")
        comps?.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "url", value: canonicalURL)
        ]
        guard let apiURL = comps?.url else {
            completion(.failure(makeError(400, "Invalid oEmbed URL.")))
            return
        }
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 10
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawTitle = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTitle.isEmpty else {
                completion(.failure(makeError(404, "oEmbed metadata unavailable.")))
                return
            }
            let author = (obj["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let suffix = " by \(author)"
            let cleanedTitle = (!author.isEmpty && rawTitle.lowercased().hasSuffix(suffix.lowercased()))
                ? String(rawTitle.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                : rawTitle
            completion(.success(PlaylistMeta(
                title: cleanedTitle,
                url: canonicalURL,
                coverUrl: upgradeArtwork(obj["thumbnail_url"] as? String),
                tracks: [TrackMeta(title: cleanedTitle, artist: author, durationSec: 0)],
                truncated: canonicalURL.contains("/sets/")
            )))
        }.resume()
    }

    static func upgradeArtwork(_ raw: String?) -> String? {
        guard let url = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !url.isEmpty, url != "null" else { return nil }
        return url.replacingOccurrences(of: "-large.", with: "-t500x500.")
    }

    private static func makeError(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "SoundCloudPlaylistImporter", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
