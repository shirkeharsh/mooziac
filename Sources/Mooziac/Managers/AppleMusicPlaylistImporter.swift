import Foundation

/// Public Apple Music playlist metadata & track parser (pure HTTP/HTML JSON-LD — zero WebView, no login).
public enum AppleMusicPlaylistImporter {
    public struct ImportedTrack: Equatable {
        public let title: String
        public let artist: String
    }

    public struct ImportedPlaylist: Equatable {
        public let title: String
        public let tracks: [ImportedTrack]
    }

    public static func isAppleMusicPlaylistURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased() else { return false }
        return host.contains("music.apple.com") && url.path.contains("/playlist/")
    }

    public static func fetchPlaylist(urlString: String) async throws -> ImportedPlaylist {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAppleMusicPlaylistURL(trimmed), let url = URL(string: trimmed) else {
            throw NSError(domain: "AppleMusicPlaylistImporter", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid Apple Music playlist URL"])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let html = String(data: data, encoding: .utf8) ?? ""
        return parsePlaylistHTML(html)
    }

    static func parsePlaylistHTML(_ html: String) -> ImportedPlaylist {
        var title = "Imported Apple Music Playlist"
        var tracks: [ImportedTrack] = []

        if let titleRange = html.range(of: #"<meta property="og:title" content="([^"]+)""#, options: .regularExpression) {
            let match = String(html[titleRange])
            if let q1 = match.range(of: "content=\""), let q2 = match.range(of: "\"", options: .backwards), q1.upperBound < q2.lowerBound {
                title = String(match[q1.upperBound..<q2.lowerBound])
                    .replacingOccurrences(of: " on Apple Music", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Parse embedded serialized-server-data / ld+json MusicRecording entries cleanly.
        let pattern = #""@type"\s*:\s*"MusicRecording"[^}]*?"name"\s*:\s*"([^"]+)"[^}]*?"byArtist"\s*:\s*\[\s*\{\s*"@type"\s*:\s*"MusicGroup"\s*,\s*"name"\s*:\s*"([^"]+)""#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) {
            let ns = html as NSString
            let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 3 {
                let song = ns.substring(with: m.range(at: 1))
                let artist = ns.substring(with: m.range(at: 2))
                tracks.append(ImportedTrack(title: song, artist: artist))
            }
        }

        return ImportedPlaylist(title: title, tracks: tracks)
    }
}
