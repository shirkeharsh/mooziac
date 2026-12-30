import Foundation

/// Fetches high-resolution 1:1 square album art from the public iTunes Search JSON API
/// as a fallback when YouTube thumbnails are blurry or letterboxed 4:3 frames.
public enum ITunesArtworkProvider {
    private static let lock = NSLock()
    private static var cache: [String: URL] = [:]

    public static func fetchArtworkURL(title: String, artist: String, size: Int = 600) async -> URL? {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let cacheKey = "\(query.lowercased())|\(size)"

        lock.lock()
        if let hit = cache[cacheKey] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "term", value: query)
        ]
        guard let url = components?.url else { return nil }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else {
            return nil
        }

        let normTitle = title.lowercased()
        let best = results.first { item in
            let t = (item["trackName"] as? String ?? "").lowercased()
            return !t.isEmpty && (t.contains(normTitle) || normTitle.contains(t))
        } ?? results.first

        guard let rawArt = best?["artworkUrl100"] as? String else { return nil }
        let hiRes = rawArt.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb")
        guard let hiResURL = URL(string: hiRes) else { return nil }

        lock.lock()
        if cache.count >= 256 { cache.removeAll() }
        cache[cacheKey] = hiResURL
        lock.unlock()
        return hiResURL
    }
}
