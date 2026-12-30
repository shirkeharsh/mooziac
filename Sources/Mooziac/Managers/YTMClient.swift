import Foundation
import WebKit
import CryptoKit

/// Thin client for YouTube Music's internal InnerTube API.
///
/// The app authenticates through the embedded WKWebView, so the user's session
/// cookies (SAPISID etc.) already live in `WKWebsiteDataStore.default()`. We read
/// those cookies and replay them on the same API the YTM web player uses. No API
/// key, no registration, no cost — the public web-client key is hardcoded below.
///
/// Everything here runs off the main thread. Completion callbacks are delivered on
/// the calling queue unless otherwise noted.
public final class YTMClient {

    public static let shared = YTMClient()

    // Public web-client API key used by the YouTube Music web player. It is a
    // well-known public constant (also published by yt-dlp / ytmusicapi).
    private static let innerTubeAPIKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8"
    private static let baseURL = "https://music.youtube.com/youtubei/v1"

    private static let clientContext: [String: Any] = [
        "client": [
            "clientName": "WEB_REMIX",
            "clientVersion": "1.20250101.01.00",
            "hl": "en",
            "gl": "US"
        ]
    ]

    private static let cookieSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    public struct PlaylistSummary {
        public let playlistId: String
        public let browseId: String
        public let title: String
    }

    public struct PlaylistDetail {
        public let playlistId: String
        public let title: String
        public let tracks: [Track]
    }

    public struct Track {
        public let videoId: String
        public let title: String
        public let artist: String
        public let album: String
        public let artworkUrl: String
        public let duration: String
        public let isVideo: Bool
        public let setVideoId: String?

        public init(videoId: String, title: String, artist: String, album: String, artworkUrl: String, duration: String, isVideo: Bool = false, setVideoId: String? = nil) {
            self.videoId = videoId
            self.title = title
            self.artist = artist
            self.album = album
            self.artworkUrl = artworkUrl
            self.duration = duration
            self.isVideo = isVideo
            self.setVideoId = setVideoId
        }
    }

    public enum YTMError: Error {
        case notSignedIn
        case network(String)
        case badResponse
        case api(String)
    }

    public final class RequestToken {
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var children: [RequestToken] = []
        private var cancelled = false

        fileprivate var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        fileprivate func attach(_ task: URLSessionDataTask) {
            lock.lock()
            let shouldCancel = cancelled
            if !shouldCancel { self.task = task }
            lock.unlock()
            if shouldCancel { task.cancel() }
        }

        fileprivate func attachChild(_ child: RequestToken) {
            lock.lock()
            let shouldCancel = cancelled
            if !shouldCancel { children.append(child) }
            lock.unlock()
            if shouldCancel { child.cancel() }
        }

        public func cancel() {
            lock.lock()
            cancelled = true
            let task = self.task
            let pendingChildren = children
            self.task = nil
            self.children.removeAll()
            lock.unlock()
            task?.cancel()
            pendingChildren.forEach { $0.cancel() }
        }
    }

    private init() {}

    // MARK: - Auth (cookies + SAPISIDHASH)

    private struct AuthCredentials {
        let authorization: String
        let cookie: String
    }

    /// Reads the session cookies from the active WKWebView data store and returns
    /// the combined `Authorization` header (`SAPISIDHASH` / `SAPISID1PHASH` / `SAPISID3PHASH`)
    /// and deduplicated `Cookie` string scoped strictly to `music.youtube.com`.
    private func authCredentials(completion: @escaping (Result<AuthCredentials, Error>) -> Void) {
        DispatchQueue.main.async {
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                let now = Date()
                let ytmCookies = cookies.filter { cookie in
                    let d = cookie.domain.lowercased()
                    let domainMatches = (d == ".youtube.com" || d == "youtube.com" || d == "music.youtube.com")
                    let notExpired = (cookie.expiresDate == nil || cookie.expiresDate! > now)
                    return domainMatches && notExpired && !cookie.value.isEmpty
                }

                // Deduplicate by cookie name, preferring exact host `music.youtube.com` over `.youtube.com`
                var cookieByName: [String: HTTPCookie] = [:]
                for cookie in ytmCookies {
                    if let existing = cookieByName[cookie.name] {
                        if cookie.domain.lowercased() == "music.youtube.com" && existing.domain.lowercased() != "music.youtube.com" {
                            cookieByName[cookie.name] = cookie
                        }
                    } else {
                        cookieByName[cookie.name] = cookie
                    }
                }

                let origin = "https://music.youtube.com"
                let timestamp = Int(Date().timeIntervalSince1970)
                var authParts: [String] = []
                if let val = cookieByName["SAPISID"]?.value, !val.isEmpty {
                    authParts.append("SAPISIDHASH \(timestamp)_\(Self.sha1Hex("\(timestamp) \(val) \(origin)"))")
                }
                if let val = cookieByName["__Secure-1PAPISID"]?.value, !val.isEmpty {
                    authParts.append("SAPISID1PHASH \(timestamp)_\(Self.sha1Hex("\(timestamp) \(val) \(origin)"))")
                }
                if let val = cookieByName["__Secure-3PAPISID"]?.value, !val.isEmpty {
                    authParts.append("SAPISID3PHASH \(timestamp)_\(Self.sha1Hex("\(timestamp) \(val) \(origin)"))")
                }

                guard !authParts.isEmpty else {
                    completion(.failure(YTMError.notSignedIn))
                    return
                }

                let cookieString = cookieByName.values
                    .sorted { $0.name < $1.name }
                    .map { "\($0.name)=\($0.value)" }
                    .joined(separator: "; ")

                completion(.success(AuthCredentials(
                    authorization: authParts.joined(separator: " "),
                    cookie: cookieString
                )))
            }
        }
    }

    private static func sha1Hex(_ string: String) -> String {
        let data = Data(string.utf8)
        let digest = Insecure.SHA1.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Core request

    private static func isResponseLoggedIn(_ json: [String: Any]) -> Bool {
        guard let ctx = json["responseContext"] as? [String: Any],
              let paramsList = ctx["serviceTrackingParams"] as? [[String: Any]] else {
            return true
        }
        for service in paramsList {
            if let params = service["params"] as? [[String: Any]] {
                for p in params {
                    let key = p["key"] as? String
                    let val = p["value"] as? String
                    if key == "logged_in" || key == "yt_li" {
                        return val == "1"
                    }
                }
            }
        }
        return true
    }

    private func postViaWebViewIfReady(
        endpoint: String,
        payload: [String: Any],
        authorization: String,
        token: RequestToken,
        completion: @escaping (Result<[String: Any], Error>?) -> Void
    ) {
        DispatchQueue.main.async {
            guard !token.isCancelled else { return }
            guard let webView = StatusItemManager.shared?.mainViewController.webViewContainer.webView,
                  let host = webView.url?.host?.lowercased(),
                  host == "music.youtube.com" else {
                completion(nil)
                return
            }

            guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
                  let payloadJSON = String(data: payloadData, encoding: .utf8) else {
                completion(nil)
                return
            }

            let js = """
            try {
                if (!window.ytcfg || typeof window.ytcfg.get !== 'function' || !window.ytcfg.get('LOGGED_IN')) {
                    return JSON.stringify({ __mooziacFallback: true });
                }
                const apiKey = window.ytcfg.get('INNERTUBE_API_KEY') || fallbackApiKey;
                const ctx = window.ytcfg.get('INNERTUBE_CONTEXT');
                if (!apiKey || !ctx) {
                    return JSON.stringify({ __mooziacFallback: true });
                }
                const body = Object.assign({}, JSON.parse(payloadJSON), { context: ctx });
                const headers = {
                    'Content-Type': 'application/json',
                    'X-Origin': 'https://music.youtube.com'
                };
                if (authHeader) { headers['Authorization'] = authHeader; }
                const sessionIdx = window.ytcfg.get('SESSION_INDEX');
                headers['X-Goog-AuthUser'] = (sessionIdx !== undefined && sessionIdx !== null) ? String(sessionIdx) : '0';
                const pageId = window.ytcfg.get('DELEGATED_SESSION_ID');
                if (pageId) { headers['X-Goog-PageId'] = String(pageId); }
                const idToken = window.ytcfg.get('ID_TOKEN');
                if (idToken) { headers['X-Youtube-Identity-Token'] = String(idToken); }
                const visitor = window.ytcfg.get('VISITOR_DATA');
                if (visitor) { headers['X-Goog-Visitor-Id'] = String(visitor); }

                const resp = await fetch('/youtubei/v1/' + endpoint + '?alt=json&key=' + encodeURIComponent(apiKey), {
                    method: 'POST',
                    credentials: 'include',
                    headers: headers,
                    body: JSON.stringify(body)
                });
                const text = await resp.text();
                return JSON.stringify({ status: resp.status, text: text });
            } catch (err) {
                return JSON.stringify({ __mooziacFallback: true, error: String(err) });
            }
            """

            webView.callAsyncJavaScript(
                js,
                arguments: [
                    "endpoint": endpoint,
                    "payloadJSON": payloadJSON,
                    "authHeader": authorization,
                    "fallbackApiKey": Self.innerTubeAPIKey
                ],
                in: nil,
                in: .page
            ) { result in
                guard !token.isCancelled else { return }
                switch result {
                case .failure:
                    completion(nil)
                case .success(let value):
                    guard let wrapperStr = value as? String,
                          let wrapperData = wrapperStr.data(using: .utf8),
                          let wrapper = try? JSONSerialization.jsonObject(with: wrapperData) as? [String: Any] else {
                        completion(nil)
                        return
                    }
                    if wrapper["__mooziacFallback"] as? Bool == true {
                        completion(nil)
                        return
                    }
                    let status = wrapper["status"] as? Int ?? 0
                    guard (200...299).contains(status),
                          let bodyText = wrapper["text"] as? String,
                          let bodyData = bodyText.data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
                        completion(nil)
                        return
                    }
                    DispatchQueue.global(qos: .userInitiated).async {
                        completion(.success(json))
                    }
                }
            }
        }
    }

    @discardableResult
    private func post(
        endpoint: String,
        payload: [String: Any],
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) -> RequestToken {
        let token = RequestToken()
        guard let url = URL(string: "\(Self.baseURL)/\(endpoint)?alt=json&key=\(Self.innerTubeAPIKey)") else {
            completion(.failure(YTMError.badResponse))
            return token
        }

        var body = payload
        body["context"] = Self.clientContext

        authCredentials { [weak self] result in
            guard let self = self, !token.isCancelled else { return }
            let creds = try? result.get()

            self.postViaWebViewIfReady(
                endpoint: endpoint,
                payload: payload,
                authorization: creds?.authorization ?? "",
                token: token
            ) { webResult in
                guard !token.isCancelled else { return }
                if let webResult = webResult {
                    completion(webResult)
                    return
                }

                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.httpShouldHandleCookies = false
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
                request.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
                request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
                request.setValue(YTMWebViewContainer.userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")

                if let creds = creds {
                    request.setValue(creds.authorization, forHTTPHeaderField: "Authorization")
                    if !creds.cookie.isEmpty {
                        request.setValue(creds.cookie, forHTTPHeaderField: "Cookie")
                    }
                }
                do {
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                } catch {
                    completion(.failure(error))
                    return
                }
                let task = Self.cookieSession.dataTask(with: request) { data, response, error in
                    guard !token.isCancelled else { return }
                    if let error = error {
                        completion(.failure(YTMError.network(error.localizedDescription)))
                        return
                    }
                    guard let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let data = data else {
                        completion(.failure(YTMError.badResponse))
                        return
                    }
                    do {
                        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            completion(.failure(YTMError.badResponse))
                            return
                        }
                        completion(.success(json))
                    } catch {
                        Log.sync.error("YTM JSON parse error: \(error.localizedDescription)")
                        completion(.failure(YTMError.badResponse))
                    }
                }
                token.attach(task)
                task.resume()
            }
        }
        return token
    }

    // MARK: - Browse (lists + contents + continuations)

    public func browse(browseId: String, continuation: String? = nil, params: String? = nil,
                       completion: @escaping (Result<[String: Any], Error>) -> Void) {
        var payload: [String: Any]
        if let continuation = continuation {
            payload = ["continuation": continuation]
        } else {
            payload = ["browseId": browseId]
            if let params, !params.isEmpty {
                payload["params"] = params
            }
        }
        post(endpoint: "browse", payload: payload, completion: completion)
    }

    /// YouTube Music's radio ("up next") for one song, personalised when signed in.
    public func radioTracks(seedVideoId: String, completion: @escaping ([Track]) -> Void) {
        let payload: [String: Any] = [
            "videoId": seedVideoId,
            "playlistId": "RDAMVM\(seedVideoId)",
            "isAudioOnly": true
        ]
        _ = post(endpoint: "next", payload: payload) { result in
            guard case .success(let json) = result else {
                completion([])
                return
            }
            func text(_ node: Any?) -> String {
                let runs = (node as? [String: Any])?["runs"] as? [[String: Any]] ?? []
                return runs.compactMap { $0["text"] as? String }.joined()
            }
            var tracks: [Track] = []
            func walk(_ node: Any) {
                if let dict = node as? [String: Any] {
                    if let item = dict["playlistPanelVideoRenderer"] as? [String: Any] {
                        let id = item["videoId"] as? String ?? ""
                        let title = text(item["title"])
                        let byline = text(item["shortBylineText"])
                        let thumbs = (item["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
                        if !id.isEmpty && !title.isEmpty {
                            tracks.append(Track(videoId: id, title: title, artist: byline, album: "",
                                                artworkUrl: thumbs?.last?["url"] as? String ?? "",
                                                duration: text(item["lengthText"])))
                        }
                        return
                    }
                    // Keep list order: "contents" arrays carry the ranking.
                    dict.values.forEach { walk($0) }
                } else if let array = node as? [Any] {
                    array.forEach { walk($0) }
                }
            }
            walk(json)
            completion(tracks)
        }
    }

    /// Fetches every playlist on the signed-in account (merge loop included).
    public func fetchAccountPlaylists(completion: @escaping (Result<[PlaylistSummary], Error>) -> Void) {
        fetchAllBrowsePages(browseId: "FEmusic_liked_playlists") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pages):
                if let firstPage = pages.first, !Self.isResponseLoggedIn(firstPage) {
                    Log.sync.error("Pull: FEmusic_liked_playlists returned logged_in=0")
                    completion(.failure(YTMError.notSignedIn))
                    return
                }
                var seen = Set<String>()
                var playlists: [PlaylistSummary] = []
                for page in pages {
                    for p in Self.parsePlaylistSummaries(from: page) where !seen.contains(p.playlistId) {
                        seen.insert(p.playlistId)
                        playlists.append(p)
                    }
                }
                completion(.success(playlists))
            }
        }
    }

    /// The account's "Liked Music" list. `complete` is false if pages were left unread.
    public func fetchLikedMusic(completion: @escaping (Result<(tracks: [Track], complete: Bool), Error>) -> Void) {
        fetchAllBrowsePages(browseId: "VLLM", pageLimit: 200) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pages):
                var seen = Set<String>()
                var tracks: [Track] = []
                for page in pages {
                    for t in Self.parseTracks(from: page) where seen.insert(t.videoId).inserted {
                        tracks.append(t)
                    }
                }
                let leftover = pages.last.flatMap { Self.continuationToken(in: $0) } ?? ""
                completion(.success((tracks: tracks, complete: leftover.isEmpty)))
            }
        }
    }

    /// Fetches all tracks in a playlist or the liked-songs list.
    public func fetchTracks(browseId: String, completion: @escaping (Result<[Track], Error>) -> Void) {
        fetchAllBrowsePages(browseId: browseId) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pages):
                var seen = Set<String>()
                var tracks: [Track] = []
                for page in pages {
                    for t in Self.parseTracks(from: page) where !seen.contains(t.videoId) {
                        seen.insert(t.videoId)
                        tracks.append(t)
                    }
                }
                completion(.success(tracks))
            }
        }
    }

    /// Fetches all details (title and tracks) for any public, unlisted, or account playlist.
    public func fetchPlaylistDetails(playlistId: String, pageLimit: Int = 15,
                                     completion: @escaping (Result<PlaylistDetail, Error>) -> Void) {
        let cleanId = playlistId.replacingOccurrences(of: "VL", with: "")
        let browseId = "VL\(cleanId)"
        fetchAllBrowsePages(browseId: browseId, pageLimit: pageLimit) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pages):
                guard let firstPage = pages.first else {
                    completion(.failure(YTMError.badResponse))
                    return
                }
                let title = Self.parsePlaylistTitle(from: firstPage)
                var seen = Set<String>()
                var tracks: [Track] = []
                for page in pages {
                    for t in Self.parseTracks(from: page) where !seen.contains(t.videoId) {
                        seen.insert(t.videoId)
                        tracks.append(t)
                    }
                }
                completion(.success(PlaylistDetail(playlistId: cleanId, title: title, tracks: tracks)))
            }
        }
    }

    /// Fetches single track details (title, artist, artwork, duration) from public oEmbed with player fallback.
    public func fetchTrackDetails(videoId: String, completion: @escaping (Result<Track, Error>) -> Void) {
        guard let oembedURL = URL(string: "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoId)&format=json") else {
            completion(.failure(YTMError.badResponse))
            return
        }

        let task = URLSession.shared.dataTask(with: oembedURL) { [weak self] data, response, error in
            if let data = data {
                do {
                    if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let rawTitle = json["title"] as? String ?? "YouTube Track"
                var author = json["author_name"] as? String ?? ""
                var title = rawTitle

                if rawTitle.contains(" - ") {
                    let parts = rawTitle.components(separatedBy: " - ")
                    if parts.count >= 2 {
                        let potentialArtist = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        let potentialTitle = parts[1...].joined(separator: " - ").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !potentialArtist.isEmpty && !potentialTitle.isEmpty {
                            author = potentialArtist
                            title = potentialTitle
                        }
                    }
                }

                        let cleanedTitle = title
                            .replacingOccurrences(of: "(Official Video)", with: "", options: .caseInsensitive)
                            .replacingOccurrences(of: "(Official Music Video)", with: "", options: .caseInsensitive)
                            .replacingOccurrences(of: "[Official Music Video]", with: "", options: .caseInsensitive)
                            .replacingOccurrences(of: "(Official Audio)", with: "", options: .caseInsensitive)
                            .replacingOccurrences(of: "[Official Audio]", with: "", options: .caseInsensitive)
                            .replacingOccurrences(of: "(Audio)", with: "", options: .caseInsensitive)
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        let artworkUrl = (json["thumbnail_url"] as? String) ?? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"

                        completion(.success(Track(
                            videoId: videoId,
                            title: cleanedTitle.isEmpty ? rawTitle : cleanedTitle,
                            artist: author,
                            album: "",
                            artworkUrl: artworkUrl,
                            duration: ""
                        )))
                        return
                    }
                } catch {
                    Log.sync.debug("oEmbed JSON parsing failed, falling back to player endpoint: \(error.localizedDescription)")
                }
            }

            // Fallback to InnerTube player endpoint
            let payload: [String: Any] = ["videoId": videoId]
            self?.post(endpoint: "player", payload: payload) { result in
                switch result {
                case .failure(let err):
                    completion(.failure(err))
                case .success(let json):
                    if let details = json["videoDetails"] as? [String: Any] {
                        let title = details["title"] as? String ?? "YouTube Track"
                        let artist = details["author"] as? String ?? ""
                        let artworkUrl = "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
                        completion(.success(Track(
                            videoId: videoId,
                            title: title,
                            artist: artist,
                            album: "",
                            artworkUrl: artworkUrl,
                            duration: ""
                        )))
                    } else {
                        completion(.failure(YTMError.badResponse))
                    }
                }
            }
        }
        task.resume()
    }

    // MARK: - Search

    public struct ArtistSummary {
        public let browseId: String
        public let name: String
        public let subtitle: String
        public let artworkUrl: String
        public init(browseId: String, name: String, subtitle: String, artworkUrl: String) {
            self.browseId = browseId
            self.name = name
            self.subtitle = subtitle
            self.artworkUrl = artworkUrl
        }
    }

    public enum SearchFilter {
        case songs
        case videos
        case artists
        case episodes

        public var params: String {
            switch self {
            case .videos:
                return "EgWKAQIQAWoSEAUQDhAJEAMQEBAKEAQQFRAR"
            case .songs:
                return "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
            case .artists:
                return "EgWKAQIgAWoSEAUQDhAJEAMQEBAKEAQQFRAR"
            case .episodes:
                return "EgWKAQJYAWoSEAUQDhAJEAMQEBAKEAQQFRAR"
            }
        }
    }

    /// Raw InnerTube search (unfiltered or filtered) for rich native search pages
    /// containing Top Result (`musicCardShelfRenderer`), Artists, Songs, and Videos.
    @discardableResult
    public func searchRaw(query: String, filter: SearchFilter? = nil,
                          completion: @escaping (Result<[String: Any], Error>) -> Void) -> RequestToken? {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else {
            completion(.success([:]))
            return nil
        }
        var payload: [String: Any] = ["query": cleanQuery]
        if let filter { payload["params"] = filter.params }
        return post(endpoint: "search", payload: payload, completion: completion)
    }

    /// Searches matching artists (circular avatars + browseId) via YouTube Music InnerTube.
    @discardableResult
    public func searchArtists(query: String, limit: Int = 8,
                              completion: @escaping (Result<[ArtistSummary], Error>) -> Void) -> RequestToken? {
        return searchRaw(query: query, filter: .artists) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let page):
                var seen = Set<String>()
                var artists: [ArtistSummary] = []
                var dicts: [[String: Any]] = []
                Self.collectDicts(page, into: &dicts)
                for d in dicts {
                    guard let rend = d["musicResponsiveListItemRenderer"] as? [String: Any] else { continue }
                    let nav = rend["navigationEndpoint"] as? [String: Any]
                    let browse = nav?["browseEndpoint"] as? [String: Any]
                    guard let bid = browse?["browseId"] as? String,
                          bid.hasPrefix("UC") || bid.hasPrefix("FEmusic_artist"),
                          !seen.contains(bid) else { continue }
                    let cols = rend["flexColumns"] as? [[String: Any]] ?? []
                    let name = cols.indices.contains(0)
                        ? Self.textFrom((cols[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"])
                        : ""
                    let sub = cols.indices.contains(1)
                        ? Self.textFrom((cols[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"])
                        : "Artist"
                    let thumbs = (((rend["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
                    let art = (thumbs?.last?["url"] as? String) ?? ""
                    guard !name.isEmpty else { continue }
                    seen.insert(bid)
                    artists.append(ArtistSummary(browseId: bid, name: name, subtitle: sub.isEmpty ? "Artist" : sub, artworkUrl: art))
                    if artists.count >= limit { break }
                }
                completion(.success(artists))
            }
        }
    }

    /// Searches YouTube Music via the InnerTube API for the best matching song/video.
    /// Returns the top track with its videoId, title, artist, and artwork.
    public func searchTopTrack(query: String, filter: SearchFilter = .songs, completion: @escaping (Result<Track, Error>) -> Void) {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else {
            completion(.failure(YTMError.badResponse))
            return
        }

        let isVideo = (filter == .videos)
        let payload: [String: Any] = [
            "query": cleanQuery,
            "params": filter.params
        ]
        post(endpoint: "search", payload: payload) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let json):
                if let track = Self.parseTopTrack(from: json, isVideo: isVideo) {
                    completion(.success(track))
                } else {
                    completion(.failure(YTMError.badResponse))
                }
            }
        }
    }

    /// Searches song or video results for the live search dropdown. The returned token
    /// cancels work that is no longer relevant to the current query.
    @discardableResult
    public func searchTracks(query: String, filter: SearchFilter = .songs, limit: Int = 8,
                             completion: @escaping (Result<[Track], Error>) -> Void) -> RequestToken? {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else {
            completion(.success([]))
            return nil
        }
        guard limit > 0 else {
            completion(.success([]))
            return nil
        }
        let isVideo = (filter == .videos)
        let filterParam = filter.params

        // For video search keep the single filtered request. For songs, run the Songs filter
        // strategy: run the Songs filter and unfiltered Top Results in parallel so official
        // music-video-only releases and Top Result cards are never missed.
        if isVideo || filter != .songs {
            let payload: [String: Any] = [
                "query": cleanQuery,
                "params": filterParam
            ]
            return post(endpoint: "search", payload: payload) { result in
                switch result {
                case .failure(let error):
                    completion(.failure(error))
                case .success(let page):
                    let tracks = Self.parseSearchTracks(from: page, limit: limit, isVideo: isVideo)
                    completion(.success(tracks))
                }
            }
        }

        let parentToken = RequestToken()
        let lock = NSLock()
        var filteredResult: Result<[Track], Error>?
        var mixedResult: Result<[Track], Error>?
        var completed = false

        func finishIfReady() {
            lock.lock()
            guard !completed, !parentToken.isCancelled,
                  let f = filteredResult, let m = mixedResult else {
                lock.unlock()
                return
            }
            completed = true
            lock.unlock()

            let primary = (try? f.get()) ?? []
            let secondary = (try? m.get()) ?? []

            if primary.isEmpty && secondary.isEmpty {
                // Plain JSON HTTP fallback to regular YouTube (WEB client) when WEB_REMIX returns empty.
                let fallbackChild = Self.searchWebYouTubeFallback(query: cleanQuery, limit: limit) { webResult in
                    guard !parentToken.isCancelled else { return }
                    switch webResult {
                    case .success(let tracks) where !tracks.isEmpty:
                        completion(.success(tracks))
                    default:
                        if case .failure(let err) = f {
                            completion(.failure(err))
                        } else if case .failure(let err) = m {
                            completion(.failure(err))
                        } else {
                            completion(.success([]))
                        }
                    }
                }
                parentToken.attachChild(fallbackChild)
                return
            }

            var merged: [Track] = []
            var seenIds = Set<String>()
            var seenKeys = Set<String>()
            for track in primary + secondary {
                guard seenIds.insert(track.videoId).inserted else { continue }
                let key = Self.songDedupKey(title: track.title, artist: track.artist)
                if !key.isEmpty, !seenKeys.insert(key).inserted { continue }
                merged.append(track)
                if merged.count >= limit { break }
            }
            completion(.success(merged))
        }

        let filteredPayload: [String: Any] = [
            "query": cleanQuery,
            "params": filterParam
        ]
        let filteredChild = post(endpoint: "search", payload: filteredPayload) { result in
            let mapped = result.map { Self.parseSearchTracks(from: $0, limit: limit, isVideo: false) }
            lock.lock()
            filteredResult = mapped
            lock.unlock()
            finishIfReady()
        }
        parentToken.attachChild(filteredChild)

        let mixedPayload: [String: Any] = ["query": cleanQuery]
        let mixedChild = post(endpoint: "search", payload: mixedPayload) { result in
            let mapped = result.map { Self.parseSearchTracks(from: $0, limit: limit, isVideo: false) }
            lock.lock()
            mixedResult = mapped
            lock.unlock()
            finishIfReady()
        }
        parentToken.attachChild(mixedChild)

        finishIfReady()
        return parentToken
    }

    private static func parseSearchTracks(from page: [String: Any], limit: Int, isVideo: Bool = false) -> [Track] {
        guard let contents = page["contents"] as? [String: Any],
              let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
              let tabs = tabbed["tabs"] as? [[String: Any]],
              let tab = tabs.first?["tabRenderer"] as? [String: Any],
              let content = tab["content"] as? [String: Any],
              let sectionList = content["sectionListRenderer"] as? [String: Any],
              let sections = sectionList["contents"] as? [[String: Any]] else { return [] }

        var rawItems: [[String: Any]] = []
        for section in sections {
            if let shelf = section["musicShelfRenderer"] as? [String: Any],
               let items = shelf["contents"] as? [[String: Any]] {
                rawItems.append(contentsOf: items)
            } else if let cardShelf = section["musicCardShelfRenderer"] as? [String: Any] {
                // Include rows inside the Top Result card shelf (and check its header tap target).
                if let cardItems = cardShelf["contents"] as? [[String: Any]] {
                    rawItems.append(contentsOf: cardItems)
                }
            } else if let itemSection = section["itemSectionRenderer"] as? [String: Any],
                      let items = itemSection["contents"] as? [[String: Any]] {
                rawItems.append(contentsOf: items)
            }
        }

        var results: [Track] = []
        var seen = Set<String>()
        for item in rawItems {
            guard let renderer = item["musicResponsiveListItemRenderer"] as? [String: Any],
                  let videoId = extractVideoId(from: renderer),
                  videoId.count == 11,
                  videoId.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
                  !seen.contains(videoId) else { continue }

            // Only read the title column on the actual song row. Walking the whole
            // response tree can mistake page labels such as “YT Music” for a track.
            let columns = renderer["flexColumns"] as? [[String: Any]] ?? []
            let firstColumn = columns.first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any]
            let title = textFrom(firstColumn?["text"] ?? renderer["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedTitle = title.lowercased()
            guard !title.isEmpty,
                  normalizedTitle != "yt music",
                  normalizedTitle != "youtube music" else { continue }

            var artist = ""
            var album = ""
            if columns.count > 1,
               let secondColumn = columns[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
                let parts = textFrom(secondColumn["text"]).components(separatedBy: " • ")
                    .filter { !isDurationText($0) }
                artist = parts.first ?? ""
                if parts.count > 1 { album = parts.dropFirst().joined(separator: " • ") }
            }

            let artworkURL = "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
            seen.insert(videoId)
            results.append(Track(videoId: videoId,
                                 title: title,
                                 artist: artist,
                                 album: album,
                                 artworkUrl: artworkURL,
                                 duration: durationText(in: renderer),
                                 isVideo: isVideo))
            if results.count >= limit { return results }
        }
        return results
    }

    private static let webSearchAPIKey = "AIzaSyAO_FJ2SlqAz8GlBg1fA54p0wDE7Xk80mU"
    private static let webSearchURL = "https://www.youtube.com/youtubei/v1/search?prettyPrint=false"

    /// Normalized dedup key preserving version/language qualifiers so e.g. a Hindi dub or
    /// acoustic take does not collapse into the original recording.
    static func songDedupKey(title: String, artist: String) -> String {
        let lowerTitle = title.lowercased()
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerArtist = artist.lowercased()
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lowerTitle.isEmpty else { return "" }
        let tags = ["hindi", "tamil", "telugu", "punjabi", "live", "acoustic", "unplugged", "remix", "slowed", "reverb", "instrumental", "cover"]
            .filter { lowerTitle.contains($0) }
            .joined(separator: ",")
        return "\(lowerTitle)|\(lowerArtist)|\(tags)"
    }

    /// Plain HTTP JSON fallback to standard YouTube (`WEB` client) when `WEB_REMIX` returns empty.
    private static func searchWebYouTubeFallback(
        query: String,
        limit: Int,
        completion: @escaping (Result<[Track], Error>) -> Void
    ) -> RequestToken {
        let token = RequestToken()
        guard let url = URL(string: "\(webSearchURL)&key=\(webSearchAPIKey)") else {
            completion(.failure(YTMError.badResponse))
            return token
        }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20261011.05.00",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "query": query
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(YTMError.badResponse))
            return token
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = data
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(YTMWebViewContainer.userAgent, forHTTPHeaderField: "User-Agent")

        let task = cookieSession.dataTask(with: request) { respData, _, error in
            guard !token.isCancelled else { return }
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let respData = respData,
                  let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
                completion(.failure(YTMError.badResponse))
                return
            }
            completion(.success(parseWebSearchTracks(from: json, limit: limit)))
        }
        token.attach(task)
        task.resume()
        return token
    }

    private static func parseWebSearchTracks(from page: [String: Any], limit: Int) -> [Track] {
        var dicts: [[String: Any]] = []
        collectDicts(page, into: &dicts)
        var results: [Track] = []
        var seen = Set<String>()
        for d in dicts {
            guard let vr = d["videoRenderer"] as? [String: Any],
                  let videoId = vr["videoId"] as? String,
                  videoId.count == 11,
                  seen.insert(videoId).inserted else { continue }
            let title = textFrom(vr["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let artist = textFrom(vr["ownerText"] ?? vr["shortBylineText"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = textFrom(vr["lengthText"]).trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(Track(
                videoId: videoId,
                title: title,
                artist: artist,
                album: "",
                artworkUrl: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
                duration: duration,
                isVideo: true
            ))
            if results.count >= limit { break }
        }
        return results
    }

    /// Loops through `continuation` tokens until the response stops returning one
    /// (capped at a sane page count so a huge library can't spin forever).
    private func fetchAllBrowsePages(browseId: String, pageLimit: Int = 10,
                                     completion: @escaping (Result<[[String: Any]], Error>) -> Void) {
        var pages: [[String: Any]] = []

        func next(_ continuation: String?) {
            let payload: [String: Any]
            if let continuation = continuation {
                payload = ["continuation": continuation]
            } else {
                payload = ["browseId": browseId]
            }
            post(endpoint: "browse", payload: payload) { result in
                switch result {
                case .failure(let error):
                    completion(.failure(error))
                case .success(let json):
                    if pages.isEmpty {
                        Self.dumpDebugPage(json, browseId: browseId)
                    }
                    pages.append(json)
                    let token = Self.continuationToken(in: json)
                    if let token = token, !token.isEmpty, pages.count < pageLimit {
                        next(token)
                    } else {
                        completion(.success(pages))
                    }
                }
            }
        }
        next(nil)
    }

    // MARK: - Playlist mutation

    public func createPlaylist(title: String,
                               description: String = "",
                               privacyStatus: String = "PRIVATE",
                               videoIds: [String],
                               completion: @escaping (Result<String, Error>) -> Void) {
        var payload: [String: Any] = [
            "title": title,
            "privacyStatus": privacyStatus.uppercased(),
            "videoIds": videoIds
        ]
        if !description.isEmpty {
            payload["description"] = description
        }
        post(endpoint: "playlist/create", payload: payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let json):
                if let pid = json["playlistId"] as? String, !pid.isEmpty {
                    completion(.success(pid))
                } else if let pid = Self.findFirstString(in: json, key: "playlistId", prefix: "PL") {
                    completion(.success(pid))
                } else {
                    completion(.failure(YTMError.api("Playlist created but no id returned")))
                }
            }
        }
    }

    public func editPlaylist(playlistId: String,
                             actions: [[String: Any]],
                             completion: @escaping (Result<Void, Error>) -> Void) {
        guard !actions.isEmpty else {
            completion(.success(()))
            return
        }
        let payload: [String: Any] = [
            "playlistId": playlistId,
            "actions": actions
        ]
        post(endpoint: "browse/edit_playlist", payload: payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }

    public func editPlaylistMetadata(playlistId: String,
                                     title: String?,
                                     description: String?,
                                     privacyStatus: String?,
                                     completion: @escaping (Result<Void, Error>) -> Void) {
        var actions: [[String: Any]] = []
        if let title = title, !title.isEmpty {
            actions.append(["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title])
        }
        if let description = description {
            actions.append(["action": "ACTION_SET_PLAYLIST_DESCRIPTION", "playlistDescription": description])
        }
        if let privacy = privacyStatus, !privacy.isEmpty {
            actions.append(["action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": privacy.uppercased()])
        }
        editPlaylist(playlistId: playlistId, actions: actions, completion: completion)
    }

    public func removeFromPlaylist(playlistId: String,
                                   videoId: String,
                                   setVideoId: String,
                                   completion: @escaping (Result<Void, Error>) -> Void) {
        let actions: [[String: Any]] = [[
            "action": "ACTION_REMOVE_VIDEO",
            "removedVideoId": videoId,
            "setVideoId": setVideoId
        ]]
        editPlaylist(playlistId: playlistId, actions: actions, completion: completion)
    }

    public func deletePlaylist(playlistId: String,
                               completion: @escaping (Result<Void, Error>) -> Void) {
        post(endpoint: "playlist/delete", payload: ["playlistId": playlistId]) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }

    public func addToPlaylist(playlistId: String, videoIds: [String],
                              completion: @escaping (Result<Void, Error>) -> Void) {
        guard !videoIds.isEmpty else {
            completion(.success(()))
            return
        }
        let payload: [String: Any] = [
            "playlistId": playlistId,
            "videoIds": videoIds
        ]
        post(endpoint: "playlist/add", payload: payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }

    public func like(videoId: String, liked: Bool,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        let endpoint = liked ? "like/like" : "like/removeLike"
        let payload: [String: Any] = ["target": ["videoId": videoId]]
        post(endpoint: endpoint, payload: payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                completion(.success(()))
            }
        }
    }

    // MARK: - Tolerant JSON extraction

    /// Temporary debug aid: writes the first browse response for a given browseId
    /// to a file in /tmp so response shape can be inspected while testing. Remove
    /// once the sync is confirmed working.
    private static func dumpDebugPage(_ json: [String: Any], browseId: String) {
        do {
            let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
            guard let string = String(data: data, encoding: .utf8) else { return }
            let safe = browseId.replacingOccurrences(of: "/", with: "_")
            let url = URL(fileURLWithPath: "/tmp/ytm_\(safe).json")
            try string.write(to: url, atomically: true, encoding: .utf8)
            Log.web.debug("Dumped \(browseId) response to \(url.path)")
        } catch {
            Log.web.debug("Failed to dump debug page for \(browseId): \(error.localizedDescription)")
        }
    }

    /// DFS that collects every dictionary in a JSON tree.
    private static func collectDicts(_ value: Any?, into result: inout [[String: Any]]) {
        guard let value = value else { return }
        if let dict = value as? [String: Any] {
            result.append(dict)
            for (_, v) in dict {
                collectDicts(v, into: &result)
            }
        } else if let arr = value as? [Any] {
            for v in arr {
                collectDicts(v, into: &result)
            }
        }
    }

    /// DFS for the first string value for a key (optionally prefix-filtered).
    private static func findFirstString(in dict: [String: Any], key: String, prefix: String? = nil) -> String? {
        if let v = dict[key] as? String, prefix == nil || v.hasPrefix(prefix ?? "") {
            return v
        }
        for (k, v) in dict {
            if k == key, let s = v as? String, prefix == nil || s.hasPrefix(prefix ?? "") {
                return s
            }
            if let sub = v as? [String: Any], let found = findFirstString(in: sub, key: key, prefix: prefix) {
                return found
            }
            if let arr = v as? [Any] {
                for item in arr {
                    if let sub = item as? [String: Any], let found = findFirstString(in: sub, key: key, prefix: prefix) {
                        return found
                    }
                }
            }
        }
        return nil
    }

    /// Pulls plain text out of a YTM "text" dict (handles `runs` and `simpleText`).
    /// True for "3:45" or "1:02:03" (not album names, view counts, etc).
    static func isDurationText(_ text: String) -> Bool {
        text.range(of: "^\\d{1,3}(:\\d{2}){1,2}$", options: .regularExpression) != nil
    }

    /// Finds a track's length wherever YouTube Music put it: `lengthText`,
    /// the fixed column (playlists, library) or inside "Artist • Album • 3:45" (search).
    static func durationText(in renderer: [String: Any]) -> String {
        var candidates = [textFrom(renderer["lengthText"])]
        let columnKeys = [("fixedColumns", "musicResponsiveListItemFixedColumnRenderer"),
                          ("flexColumns", "musicResponsiveListItemFlexColumnRenderer")]
        for (listKey, itemKey) in columnKeys {
            // Skip column 0 of flexColumns: a song can be titled "4:44".
            let columns = (renderer[listKey] as? [[String: Any]] ?? []).dropFirst(listKey == "flexColumns" ? 1 : 0)
            for column in columns {
                let text = textFrom((column[itemKey] as? [String: Any])?["text"])
                candidates += text.components(separatedBy: " • ")
            }
        }
        return candidates.map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: isDurationText) ?? ""
    }

    private static func textFrom(_ value: Any?) -> String {
        guard let value = value else { return "" }
        if let dict = value as? [String: Any] {
            if let runs = dict["runs"] as? [[String: Any]] {
                return runs.compactMap { $0["text"] as? String }.joined()
            }
            if let simpleText = dict["simpleText"] as? String {
                return simpleText
            }
        }
        if let s = value as? String { return s }
        return ""
    }

    /// Title of a list item. Lives either in a direct `title` key
    /// (`gridPlaylistRenderer`) or in `flexColumns[0]` (list view).
    private static func listItemTitle(_ dict: [String: Any]) -> String {
        let t = textFrom(dict["title"])
        if !t.isEmpty { return t }
        if let flex = dict["flexColumns"] as? [[String: Any]], !flex.isEmpty,
           let col = flex[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
            return textFrom(col["text"])
        }
        return ""
    }

    /// Extracts the playlist's own title from the top-level browse page response.
    public static func parsePlaylistTitle(from page: [String: Any]) -> String {
        if let header = page["header"] as? [String: Any] {
            if let respHeader = header["musicResponsiveHeaderRenderer"] as? [String: Any],
               let title = respHeader["title"] as? [String: Any] {
                let t = textFrom(title)
                if !t.isEmpty { return t }
            }
            if let editHeader = header["musicEditablePlaylistDetailHeaderRenderer"] as? [String: Any],
               let innerHeader = editHeader["header"] as? [String: Any],
               let respHeader = innerHeader["musicResponsiveHeaderRenderer"] as? [String: Any],
               let title = respHeader["title"] as? [String: Any] {
                let t = textFrom(title)
                if !t.isEmpty { return t }
            }
            if let detailHeader = header["musicDetailHeaderRenderer"] as? [String: Any],
               let title = detailHeader["title"] as? [String: Any] {
                let t = textFrom(title)
                if !t.isEmpty { return t }
            }
        }
        if let microformat = page["microformat"] as? [String: Any],
           let microData = microformat["microformatDataRenderer"] as? [String: Any],
           let title = microData["title"] as? String, !title.isEmpty {
            return title
        }
        if let title = findFirstString(in: page, key: "title", prefix: nil), !title.isEmpty {
            return title
        }
        return "Imported Playlist"
    }

    private static func parsePlaylistSummaries(from page: [String: Any]) -> [PlaylistSummary] {
        var dicts: [[String: Any]] = []
        collectDicts(page, into: &dicts)

        var results: [PlaylistSummary] = []
        var seen = Set<String>()
        for dict in dicts {
            // Playlist identity: list view exposes it as a "VL..." browseId inside
            // navigationEndpoint; grid view has a direct "PL..." playlistId.
            var playlistId: String?
            var browseId: String?
            if let nav = dict["navigationEndpoint"] as? [String: Any],
               let browse = nav["browseEndpoint"] as? [String: Any],
               let b = browse["browseId"] as? String, b.hasPrefix("VL") {
                browseId = b
                playlistId = String(b.dropFirst(2))
            } else if let p = dict["playlistId"] as? String, p.hasPrefix("PL") {
                playlistId = p
                browseId = "VL\(p)"
            }
            guard let playlistId = playlistId,
                  !playlistId.isEmpty,
                  playlistId != "LM",
                  playlistId != "SE",
                  !seen.contains(playlistId) else { continue }
            let title = listItemTitle(dict)
            guard !title.isEmpty else { continue }
            seen.insert(playlistId)
            results.append(PlaylistSummary(playlistId: playlistId,
                                           browseId: browseId ?? "VL\(playlistId)",
                                           title: title))
        }
        return results
    }

    private static func parseTracks(from page: [String: Any]) -> [Track] {
        var dicts: [[String: Any]] = []
        collectDicts(page, into: &dicts)

        var results: [Track] = []
        var seen = Set<String>()

        for dict in dicts {
            // The owning renderer carries its own videoId in playlistItemData or a
            // watchEndpoint navigation. Prefer those, then fall back to a generic
            // DFS search, and validate the 11-char video id shape.
            let videoId: String? = {
                if let data = dict["playlistItemData"] as? [String: Any],
                   let v = data["videoId"] as? String, !v.isEmpty {
                    return v
                }
                if let nav = dict["navigationEndpoint"] as? [String: Any],
                   let watch = nav["watchEndpoint"] as? [String: Any],
                   let v = watch["videoId"] as? String, !v.isEmpty {
                    return v
                }
                if let v = dict["videoId"] as? String, v.count == 11 {
                    return v
                }
                if let found = findFirstString(in: dict, key: "videoId", prefix: ""),
                   found.count == 11 {
                    return found
                }
                return nil
            }()

            guard let videoId = videoId, !videoId.isEmpty, !seen.contains(videoId) else { continue }
            let title = listItemTitle(dict)
            guard !title.isEmpty else { continue }

            // Artist/album/duration live in flexColumns. Column 0 is the title,
            // column 1 is "Artist" or "Artist • Album", column 2 is the duration.
            var artist = ""
            var album = ""
            let duration: String
            if let flexColumns = dict["flexColumns"] as? [[String: Any]] {
                if flexColumns.count >= 2,
                   let col = flexColumns[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
                    let t = textFrom(col["text"])
                    if !t.isEmpty {
                        let parts = t.components(separatedBy: " • ")
                        artist = parts[0]
                        if parts.count > 1 { album = parts.dropFirst().joined(separator: " • ") }
                    }
                } else if let col = flexColumns[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
                    let runs = (col["text"] as? [String: Any])?["runs"] as? [[String: Any]]
                    if let runs = runs, runs.count > 1 {
                        artist = runs.dropFirst().compactMap { $0["text"] as? String }.joined()
                    }
                }
            }
            duration = durationText(in: dict)

            var artworkUrl = ""
            if let thumbnail = dict["thumbnail"] as? [String: Any] {
                let direct = thumbnail["thumbnails"] as? [[String: Any]]
                let musicRenderer = thumbnail["musicThumbnailRenderer"] as? [String: Any]
                let nestedThumbnail = musicRenderer?["thumbnail"] as? [String: Any]
                let nested = nestedThumbnail?["thumbnails"] as? [[String: Any]]
                if let url = (direct ?? nested)?.last?["url"] as? String {
                    artworkUrl = url
                }
            }

            if artworkUrl.isEmpty {
                artworkUrl = "https://i.ytimg.com/vi/\(videoId)/mqdefault.jpg"
            }

            let setVideoId: String? = {
                if let data = dict["playlistItemData"] as? [String: Any],
                   let svid = data["playlistSetVideoId"] as? String, !svid.isEmpty {
                    return svid
                }
                if let svid = dict["playlistSetVideoId"] as? String, !svid.isEmpty {
                    return svid
                }
                if let nav = dict["navigationEndpoint"] as? [String: Any],
                   let watch = nav["watchEndpoint"] as? [String: Any],
                   let svid = watch["playlistSetVideoId"] as? String, !svid.isEmpty {
                    return svid
                }
                return nil
            }()

            seen.insert(videoId)
            results.append(Track(videoId: videoId, title: title, artist: artist,
                                 album: album, artworkUrl: artworkUrl, duration: duration, setVideoId: setVideoId))
        }
        return results
    }

    /// Finds a `continuationCommand.token` anywhere in the response.
    private static func continuationToken(in page: [String: Any]) -> String? {
        var dicts: [[String: Any]] = []
        collectDicts(page, into: &dicts)
        for dict in dicts {
            if dict["commandName"] as? String == "continuation" ||
                dict["token"] as? String != nil {
                if let cmd = dict["continuationCommand"] as? [String: Any],
                   let token = cmd["token"] as? String {
                    return token
                }
                if let token = dict["token"] as? String, !token.isEmpty {
                    return token
                }
            }
        }
        return nil
    }

    /// Parses the top matching song or video from an InnerTube search response.
    public static func parseTopTrack(from page: [String: Any], isVideo: Bool = false) -> Track? {
        guard let contents = page["contents"] as? [String: Any],
              let tabbed = contents["tabbedSearchResultsRenderer"] as? [String: Any],
              let tabs = tabbed["tabs"] as? [[String: Any]],
              let firstTab = tabs.first,
              let tabRenderer = firstTab["tabRenderer"] as? [String: Any],
              let tabContent = tabRenderer["content"] as? [String: Any],
              let sectionList = tabContent["sectionListRenderer"] as? [String: Any],
              let sections = sectionList["contents"] as? [[String: Any]] else {
            return nil
        }

        // 1. Check Top Card shelf (musicCardShelfRenderer)
        for s in sections {
            if let card = s["musicCardShelfRenderer"] as? [String: Any] {
                let title = textFrom(card["title"])
                let subtitle = textFrom(card["subtitle"])
                let isPodcast = subtitle.contains("Episode") || subtitle.contains("Podcast")

                if !isPodcast {
                    // Check direct onTap watchEndpoint
                    if let onTap = card["onTap"] as? [String: Any],
                       let watch = onTap["watchEndpoint"] as? [String: Any],
                       let vid = watch["videoId"] as? String, !vid.isEmpty {
                        return Track(videoId: vid, title: title, artist: subtitle, album: "", artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg", duration: "", isVideo: isVideo)
                    }

                    // Check card buttons for direct videoId (excluding radio/mix playlist)
                    if let buttons = card["buttons"] as? [[String: Any]] {
                        for b in buttons {
                            if let rend = b["buttonRenderer"] as? [String: Any] {
                                let nav = (rend["navigationEndpoint"] as? [String: Any]) ?? (rend["command"] as? [String: Any])
                                if let watch = nav?["watchEndpoint"] as? [String: Any],
                                   let vid = watch["videoId"] as? String, !vid.isEmpty {
                                    let plist = watch["playlistId"] as? String ?? ""
                                    if !plist.hasPrefix("RD") {
                                        return Track(videoId: vid, title: title, artist: subtitle, album: "", artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg", duration: "", isVideo: isVideo)
                                    }
                                }
                            }
                        }
                    }
                }

                // Check card contents (e.g. top songs list inside artist card)
                if let cardContents = card["contents"] as? [[String: Any]] {
                    for item in cardContents {
                        if let r = item["musicResponsiveListItemRenderer"] as? [String: Any],
                           let vid = extractVideoId(from: r) {
                            let itemTitle = listItemTitle(r)
                            return Track(videoId: vid, title: itemTitle.isEmpty ? title : itemTitle, artist: subtitle, album: "", artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg", duration: durationText(in: r), isVideo: isVideo)
                        }
                    }
                }
            }
        }

        // 2. Check general shelves (musicShelfRenderer or itemSectionRenderer)
        for s in sections {
            var candidateRenderers: [[String: Any]] = []
            if let shelf = s["musicShelfRenderer"] as? [String: Any] {
                if let items = shelf["contents"] as? [[String: Any]] {
                    for item in items {
                        if let r = item["musicResponsiveListItemRenderer"] as? [String: Any] {
                            candidateRenderers.append(r)
                        }
                    }
                }
            } else if let isr = s["itemSectionRenderer"] as? [String: Any] {
                if let items = isr["contents"] as? [[String: Any]] {
                    for item in items {
                        if let r = item["musicResponsiveListItemRenderer"] as? [String: Any] {
                            candidateRenderers.append(r)
                        } else if let subShelf = item["musicShelfRenderer"] as? [String: Any],
                                  let subItems = subShelf["contents"] as? [[String: Any]] {
                            for subItem in subItems {
                                if let r = subItem["musicResponsiveListItemRenderer"] as? [String: Any] {
                                    candidateRenderers.append(r)
                                }
                            }
                        }
                    }
                }
            }

            for r in candidateRenderers {
                if let vid = extractVideoId(from: r) {
                    let title = listItemTitle(r)
                    var artist = ""
                    if let flexColumns = r["flexColumns"] as? [[String: Any]], flexColumns.count >= 2,
                       let col = flexColumns[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
                        let t = textFrom(col["text"])
                        if !t.isEmpty {
                            artist = t.components(separatedBy: " • ").first ?? ""
                        }
                    }
                    guard !title.isEmpty else { continue }
                    return Track(videoId: vid, title: title, artist: artist, album: "", artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg", duration: durationText(in: r), isVideo: isVideo)
                }
            }
        }

        return nil
    }

    private static func extractVideoId(from dict: [String: Any]) -> String? {
        if let data = dict["playlistItemData"] as? [String: Any],
           let vid = data["videoId"] as? String, !vid.isEmpty {
            return vid
        }
        if let overlay = dict["overlay"] as? [String: Any],
           let thumbOverlay = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumbOverlay["content"] as? [String: Any],
           let playBtn = content["musicPlayButtonRenderer"] as? [String: Any],
           let nav = playBtn["playNavigationEndpoint"] as? [String: Any],
           let watch = nav["watchEndpoint"] as? [String: Any],
           let vid = watch["videoId"] as? String, !vid.isEmpty {
            return vid
        }
        if let nav = dict["navigationEndpoint"] as? [String: Any],
           let watch = nav["watchEndpoint"] as? [String: Any],
           let vid = watch["videoId"] as? String, !vid.isEmpty {
            return vid
        }
        if let vid = dict["videoId"] as? String, vid.count == 11 {
            return vid
        }
        return nil
    }

    // MARK: - Direct Stream Extraction (VISIONOS Client)

    public struct DirectStreamResult {
        public let streamURL: URL
        public let itag: Int
        public let mimeType: String
        public let contentLength: Int64?
        public let approxDurationMs: Double?
        public let loudnessDb: Double?
    }

    public func fetchDirectStreamURL(videoId: String, completion: @escaping (Result<DirectStreamResult, Error>) -> Void) {
        guard let url = URL(string: "\(Self.baseURL)/player?alt=json&key=\(Self.innerTubeAPIKey)&prettyPrint=false") else {
            completion(.failure(YTMError.badResponse))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue("0.1", forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")

        let clientContext: [String: Any] = [
            "client": [
                "clientName": "VISIONOS",
                "clientVersion": "0.1",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice14,1",
                "osName": "visionOS",
                "osVersion": "1.3.21O771",
                "hl": "en",
                "gl": "US"
            ]
        ]

        let body: [String: Any] = [
            "context": clientContext,
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        authCredentials { [weak self] authResult in
            guard self != nil else { return }
            if case .success(let creds) = authResult {
                request.setValue(creds.authorization, forHTTPHeaderField: "Authorization")
                if !creds.cookie.isEmpty {
                    request.setValue(creds.cookie, forHTTPHeaderField: "Cookie")
                }
            }

            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            } catch {
                completion(.failure(error))
                return
            }

            let task = URLSession.shared.dataTask(with: request) { data, _, error in
                if let error = error {
                    completion(.failure(error))
                    return
                }
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    completion(.failure(YTMError.badResponse))
                    return
                }

                if let playability = json["playabilityStatus"] as? [String: Any],
                   let status = playability["status"] as? String,
                   status != "OK" {
                    let reason = playability["reason"] as? String ?? status
                    completion(.failure(YTMError.api(reason)))
                    return
                }

                guard let streamingData = json["streamingData"] as? [String: Any],
                      let adaptiveFormats = streamingData["adaptiveFormats"] as? [[String: Any]] else {
                    completion(.failure(YTMError.api("No streamingData found")))
                    return
                }

                var loudnessDb: Double? = nil
                if let playerConfig = json["playerConfig"] as? [String: Any],
                   let audioConfig = playerConfig["audioConfig"] as? [String: Any] {
                    loudnessDb = audioConfig["loudnessDb"] as? Double
                }

                let audioFormats = adaptiveFormats.filter { fmt in
                    guard let mime = fmt["mimeType"] as? String, mime.contains("audio"),
                          let urlStr = fmt["url"] as? String, !urlStr.isEmpty else { return false }
                    return true
                }

                let chosenFormat = audioFormats.first(where: { ($0["itag"] as? Int) == 140 }) ??
                                   audioFormats.first(where: { ($0["itag"] as? Int) == 251 }) ??
                                   audioFormats.first

                guard let format = chosenFormat,
                      let urlStr = format["url"] as? String,
                      let streamURL = URL(string: urlStr) else {
                    completion(.failure(YTMError.api("No direct stream URL available")))
                    return
                }

                let itag = format["itag"] as? Int ?? 0
                let mimeType = format["mimeType"] as? String ?? "audio/mp4"
                let contentLengthStr = format["contentLength"] as? String
                let contentLength = contentLengthStr.flatMap(Int64.init)
                let durationStr = format["approxDurationMs"] as? String
                let approxDurationMs = durationStr.flatMap(Double.init)

                let res = DirectStreamResult(
                    streamURL: streamURL,
                    itag: itag,
                    mimeType: mimeType,
                    contentLength: contentLength,
                    approxDurationMs: approxDurationMs,
                    loudnessDb: loudnessDb
                )
                completion(.success(res))
            }
            task.resume()
        }
    }

    // MARK: - Official YouTube Music Synced Lyrics (IOS_MUSIC Client)

    public func fetchOfficialLyrics(videoId: String, completion: @escaping (Result<[LRCLine], Error>) -> Void) {
        guard let nextURL = URL(string: "\(Self.baseURL)/next?alt=json&key=\(Self.innerTubeAPIKey)&prettyPrint=false") else {
            completion(.failure(YTMError.badResponse))
            return
        }

        var nextRequest = URLRequest(url: nextURL)
        nextRequest.httpMethod = "POST"
        nextRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        nextRequest.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        nextRequest.setValue(YTMWebViewContainer.userAgent, forHTTPHeaderField: "User-Agent")

        let nextBody: [String: Any] = [
            "context": Self.clientContext,
            "videoId": videoId
        ]

        authCredentials { [weak self] authResult in
            guard let self = self else { return }
            let creds = (try? authResult.get())
            if let creds = creds {
                nextRequest.setValue(creds.authorization, forHTTPHeaderField: "Authorization")
                if !creds.cookie.isEmpty {
                    nextRequest.setValue(creds.cookie, forHTTPHeaderField: "Cookie")
                }
            }

            do {
                nextRequest.httpBody = try JSONSerialization.data(withJSONObject: nextBody)
            } catch {
                completion(.failure(error))
                return
            }

            let task = URLSession.shared.dataTask(with: nextRequest) { data, _, error in
                if let error = error {
                    completion(.failure(error))
                    return
                }
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    completion(.failure(YTMError.badResponse))
                    return
                }

                guard let lyricsBrowseId = Self.extractLyricsBrowseId(from: json), !lyricsBrowseId.isEmpty else {
                    completion(.failure(YTMError.api("No lyrics browseId found for this track")))
                    return
                }

                self.fetchLyricsFromBrowse(browseId: lyricsBrowseId, auth: creds, completion: completion)
            }
            task.resume()
        }
    }

    public static func extractLyricsBrowseId(from json: [String: Any]) -> String? {
        func search(in obj: Any) -> String? {
            if let dict = obj as? [String: Any] {
                if let be = dict["browseEndpoint"] as? [String: Any] {
                    if let configs = be["browseEndpointContextSupportedConfigs"] as? [String: Any],
                       let musicConfig = configs["browseEndpointContextMusicConfig"] as? [String: Any],
                       (musicConfig["pageType"] as? String) == "MUSIC_PAGE_TYPE_TRACK_LYRICS" {
                        return be["browseId"] as? String
                    }
                }
                for (_, v) in dict {
                    if let found = search(in: v) { return found }
                }
            } else if let arr = obj as? [Any] {
                for v in arr {
                    if let found = search(in: v) { return found }
                }
            }
            return nil
        }
        return search(in: json)
    }

    public static func parseTimedLyrics(from json: [String: Any]) -> [LRCLine] {
        var timedLines: [LRCLine] = []
        func searchTimed(_ obj: Any) {
            if let dict = obj as? [String: Any] {
                if let list = dict["timedLyricsData"] as? [[String: Any]] {
                    for item in list {
                        guard let text = item["lyricLine"] as? String, !text.isEmpty,
                              let cue = item["cueRange"] as? [String: Any],
                              let startStr = cue["startTimeMilliseconds"] as? String,
                              let startMs = Double(startStr) else { continue }
                        let endMs = (cue["endTimeMilliseconds"] as? String).flatMap(Double.init)
                        let startSec = startMs / 1000.0
                        let endSec = endMs.map { $0 / 1000.0 }
                        timedLines.append(LRCLine(timestamp: startSec, text: text, nextTimestamp: endSec))
                    }
                    if !timedLines.isEmpty { return }
                }
                for (_, v) in dict {
                    searchTimed(v)
                    if !timedLines.isEmpty { return }
                }
            } else if let arr = obj as? [Any] {
                for v in arr {
                    searchTimed(v)
                    if !timedLines.isEmpty { return }
                }
            }
        }
        searchTimed(json)
        return timedLines
    }

    public static func parsePlainLyrics(from json: [String: Any]) -> String? {
        func searchPlain(_ obj: Any) -> String? {
            if let dict = obj as? [String: Any] {
                if let shelf = dict["musicDescriptionShelfRenderer"] as? [String: Any],
                   let desc = shelf["description"] as? [String: Any],
                   let runs = desc["runs"] as? [[String: Any]] {
                    let text = runs.compactMap { $0["text"] as? String }.joined()
                    if !text.isEmpty { return text }
                }
                for (_, v) in dict {
                    if let found = searchPlain(v) { return found }
                }
            } else if let arr = obj as? [Any] {
                for v in arr {
                    if let found = searchPlain(v) { return found }
                }
            }
            return nil
        }
        return searchPlain(json)
    }

    private func fetchLyricsFromBrowse(browseId: String, auth: AuthCredentials? = nil, completion: @escaping (Result<[LRCLine], Error>) -> Void) {
        guard let browseURL = URL(string: "\(Self.baseURL)/browse?alt=json&key=\(Self.innerTubeAPIKey)&prettyPrint=false") else {
            completion(.failure(YTMError.badResponse))
            return
        }

        var request = URLRequest(url: browseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("com.google.ios.youtubemusic/7.01.05 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)", forHTTPHeaderField: "User-Agent")
        request.setValue("26", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue("7.01.05", forHTTPHeaderField: "X-YouTube-Client-Version")

        if let creds = auth {
            request.setValue(creds.authorization, forHTTPHeaderField: "Authorization")
            if !creds.cookie.isEmpty {
                request.setValue(creds.cookie, forHTTPHeaderField: "Cookie")
            }
        }

        let iosClientContext: [String: Any] = [
            "client": [
                "clientName": "IOS_MUSIC",
                "clientVersion": "7.01.05",
                "osName": "iOS",
                "osVersion": "18.2.0.22C152",
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "hl": "en",
                "gl": "US"
            ]
        ]

        let body: [String: Any] = [
            "context": iosClientContext,
            "browseId": browseId
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            completion(.failure(error))
            return
        }

        let task = URLSession.shared.dataTask(with: request) { data, _, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.failure(YTMError.badResponse))
                return
            }

            let timedLines = Self.parseTimedLyrics(from: json)
            if !timedLines.isEmpty {
                completion(.success(timedLines))
                return
            }

            // If official timed lyrics are not available, fail cleanly so caller searches LRCLib for verified synced lyrics
            completion(.failure(YTMError.api("No synced timed lyrics available on YouTube Music")))
        }
        task.resume()
    }

    /// Direct cookie-authenticated account lookup (0 MB WebView) returning avatar URL and display name.
    public func fetchAccountMenuInfo(completion: @escaping (_ avatarURL: URL?, _ displayName: String?) -> Void) {
        post(endpoint: "account/account_menu", payload: [:]) { result in
            guard case .success(let json) = result else {
                DispatchQueue.main.async { completion(nil, nil) }
                return
            }
            let avatarURL = Self.extractAccountAvatarURL(from: json)
            let displayName = Self.extractAccountDisplayName(from: json)
            DispatchQueue.main.async { completion(avatarURL, displayName) }
        }
    }

    private static func extractAccountAvatarURL(from node: Any) -> URL? {
        if let dict = node as? [String: Any] {
            if let photo = dict["accountPhoto"] as? [String: Any],
               let thumbs = photo["thumbnails"] as? [[String: Any]],
               let raw = thumbs.last?["url"] as? String {
                let normalized = raw.hasPrefix("//") ? "https:\(raw)" : raw
                if let url = URL(string: normalized), normalized.hasPrefix("http") {
                    return url
                }
            }
            for (_, v) in dict {
                if let found = extractAccountAvatarURL(from: v) { return found }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = extractAccountAvatarURL(from: item) { return found }
            }
        }
        return nil
    }

    private static func extractAccountDisplayName(from node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let nameObj = dict["accountName"] as? [String: Any] {
                if let simple = nameObj["simpleText"] as? String, !simple.isEmpty {
                    return simple.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let runs = nameObj["runs"] as? [[String: Any]] {
                    let text = runs.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return text }
                }
            }
            for (_, v) in dict {
                if let found = extractAccountDisplayName(from: v) { return found }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = extractAccountDisplayName(from: item) { return found }
            }
        }
        return nil
    }
}
