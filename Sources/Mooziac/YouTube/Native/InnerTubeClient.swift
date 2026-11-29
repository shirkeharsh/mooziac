import AppKit
import WebKit

enum InnerTubeError: Error, LocalizedError {
    case notReady
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notReady: return "YouTube didn't respond. Check your connection."
        case .badResponse: return "YouTube sent something unexpected."
        }
    }
}

/// Fetches YouTube's own feed data (home, search, subscriptions...) for the native UI.
///
/// It runs requests from inside a small hidden web view that shares the YouTube login,
/// so the feed is personalised exactly like the website, and Premium / sign-in just work.
/// Nothing is shown from that web view; only the JSON answer is used.
final class InnerTubeClient: NSObject, WKNavigationDelegate {
    static let shared = InnerTubeClient()

    private var webView: WKWebView?
    private var isReady = false
    private var isStarting = false
    private var waiting: [(Bool) -> Void] = []
    private var idleWorkItem: DispatchWorkItem?
    private static let idleTimeoutSeconds: TimeInterval = 60

    private override init() { super.init() }

    // MARK: - Lifecycle

    /// Frees the hidden web view (used when the YouTube window closes, idle, or the account changes).
    func shutdown() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        isReady = false
        isStarting = false
        flush(false)
    }

    private func touchIdleTimer() {
        idleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.waiting.isEmpty else { return }
            self.shutdown()
        }
        idleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleTimeoutSeconds, execute: item)
    }

    private func flush(_ ok: Bool) {
        let callbacks = waiting
        waiting.removeAll()
        callbacks.forEach { $0(ok) }
    }

    private func whenReady(_ block: @escaping (Bool) -> Void) {
        touchIdleTimer()
        if isReady { block(true); return }
        waiting.append(block)
        guard !isStarting else { return }
        isStarting = true
        start()
    }

    private func start() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = YouTubeWebView.isolatedDataStore
        config.mediaTypesRequiringUserActionForPlayback = .all

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        wv.customUserAgent = YouTubeWebView.desktopUserAgent
        wv.navigationDelegate = self
        self.webView = wv

        // The hidden page never needs pictures, video or fonts: block them to keep it light.
        let rules = """
        [{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "mooziac-innertube-lite",
            encodedContentRuleList: rules
        ) { [weak self, weak wv] list, _ in
            DispatchQueue.main.async {
                guard let self, let wv, self.webView === wv else { return }
                if let list { wv.configuration.userContentController.add(list) }
                wv.load(URLRequest(url: URL(string: "https://www.youtube.com/")!))
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        isReady = true
        isStarting = false
        flush(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failIfCurrent(webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failIfCurrent(webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failIfCurrent(webView)
    }

    private func failIfCurrent(_ wv: WKWebView) {
        guard wv === webView else { return }
        shutdown()
    }

    // MARK: - Requests

    private static let script = #"""
    const sha1 = async (s) => {
        const buf = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(s));
        return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
    };
    for (let i = 0; i < 60; i++) {
        if (window.ytcfg && ytcfg.get && ytcfg.get('INNERTUBE_API_KEY') && ytcfg.get('INNERTUBE_CONTEXT')) break;
        await new Promise(r => setTimeout(r, 100));
    }
    if (!(window.ytcfg && ytcfg.get && ytcfg.get('INNERTUBE_API_KEY'))) throw new Error('ytcfg unavailable');
    const key = ytcfg.get('INNERTUBE_API_KEY');
    const payload = Object.assign({ context: ytcfg.get('INNERTUBE_CONTEXT') }, JSON.parse(body));
    const headers = {
        'Content-Type': 'application/json',
        'X-Youtube-Client-Name': String(ytcfg.get('INNERTUBE_CONTEXT_CLIENT_NAME') || 1),
        'X-Youtube-Client-Version': String(ytcfg.get('INNERTUBE_CONTEXT_CLIENT_VERSION') || '')
    };
    const m = document.cookie.match(/(?:^|;\s*)(?:__Secure-3PAPISID|SAPISID)=([^;]+)/);
    if (m) {
        const ts = Math.floor(Date.now() / 1000);
        const h = await sha1(ts + ' ' + m[1] + ' https://www.youtube.com');
        headers['Authorization'] = 'SAPISIDHASH ' + ts + '_' + h;
        headers['X-Origin'] = 'https://www.youtube.com';
        headers['X-Goog-AuthUser'] = '0';
    }
    const res = await fetch('/youtubei/v1/' + endpoint + '?key=' + key + '&prettyPrint=false', {
        method: 'POST', credentials: 'include', headers: headers, body: JSON.stringify(payload)
    });
    return await res.text();
    """#

    private func request(endpoint: String, body: [String: Any], completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        whenReady { [weak self] ok in
            guard ok, let self, let wv = self.webView,
                  let data = try? JSONSerialization.data(withJSONObject: body),
                  let bodyString = String(data: data, encoding: .utf8) else {
                completion(.failure(InnerTubeError.notReady))
                return
            }
            wv.callAsyncJavaScript(
                Self.script,
                arguments: ["endpoint": endpoint, "body": bodyString],
                in: nil,
                in: .page
            ) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .failure(let error):
                        completion(.failure(error))
                    case .success(let value):
                        guard let text = value as? String,
                              let raw = text.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: raw) else {
                            completion(.failure(InnerTubeError.badResponse))
                            return
                        }
                        completion(.success(InnerTubeParser.parse(json)))
                    }
                }
            }
        }
    }

    func browse(id: String, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        request(endpoint: "browse", body: ["browseId": id], completion: completion)
    }

    func search(query: String, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        request(endpoint: "search", body: ["query": query], completion: completion)
    }

    /// `endpoint` is "browse" or "search", whichever produced the token.
    func continuation(endpoint: String, token: String, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        request(endpoint: endpoint, body: ["continuation": token], completion: completion)
    }

    /// Fetches the signed-in user's YouTube profile photo URL and Premium status.
    func fetchAccountInfo(completion: @escaping (_ avatarURL: URL?, _ isPremium: Bool) -> Void) {
        whenReady { [weak self] ok in
            guard ok, let self, let wv = self.webView else {
                DispatchQueue.main.async { completion(nil, false) }
                return
            }
            let js = """
            const menuText = await (async () => {
            \(Self.script)
            })();
            const isPremium = Boolean(
                (window.yt && window.yt.config_ && window.yt.config_.IS_PREMIUM === true) ||
                (window.ytcfg && typeof window.ytcfg.get === 'function' && window.ytcfg.get('IS_PREMIUM') === true) ||
                document.querySelector('ytd-topbar-logo-renderer[is-premium], #logo[is-premium]')
            );
            return JSON.stringify({ menu: menuText, isPremium: isPremium });
            """
            wv.callAsyncJavaScript(
                js,
                arguments: ["endpoint": "account/account_menu", "body": "{}"],
                in: nil,
                in: .page
            ) { result in
                var foundURL: URL?
                var isPremium = false
                if case .success(let value) = result,
                   let wrapperStr = value as? String,
                   let wrapperData = wrapperStr.data(using: .utf8),
                   let wrapper = try? JSONSerialization.jsonObject(with: wrapperData) as? [String: Any] {
                    isPremium = (wrapper["isPremium"] as? Bool) ?? false
                    if let text = wrapper["menu"] as? String,
                       let raw = text.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: raw) {
                        foundURL = InnerTubeParser.extractAvatarURL(from: json)
                    }
                }
                DispatchQueue.main.async { completion(foundURL, isPremium) }
            }
        }
    }
}

// MARK: - Parser

/// Turns YouTube's deeply nested JSON into flat `NativeVideo` cards.
/// It walks the whole tree and picks out known card shapes, so it keeps working when
/// YouTube moves things around inside the response.
enum InnerTubeParser {
    static func parse(_ root: Any) -> NativeFeedPage {
        var page = NativeFeedPage()
        var seen = Set<String>()

        func walk(_ node: Any) {
            if let array = node as? [Any] {
                for item in array { walk(item) }
                return
            }
            guard let dict = node as? [String: Any] else { return }

            for (key, value) in dict {
                switch key {
                case "videoRenderer", "gridVideoRenderer", "compactVideoRenderer":
                    if let d = value as? [String: Any], let v = video(from: d), seen.insert(v.id).inserted {
                        page.videos.append(v)
                    }
                case "lockupViewModel":
                    if let d = value as? [String: Any], let v = video(fromLockup: d), seen.insert(v.id).inserted {
                        page.videos.append(v)
                    }
                case "shortsLockupViewModel", "reelItemRenderer", "reelShelfRenderer":
                    continue // Shorts have their own tab
                case "chipCloudChipRenderer":
                    if let d = value as? [String: Any], let chip = chip(from: d),
                       !page.chips.contains(where: { $0.title == chip.title }) {
                        page.chips.append(chip)
                    }
                case "continuationItemRenderer":
                    if let d = value as? [String: Any],
                       let next = continuationToken(in: d["continuationEndpoint"]) {
                        page.continuation = next
                    }
                case "nextContinuationData":
                    if let d = value as? [String: Any], let next = d["continuation"] as? String {
                        page.continuation = next
                    }
                default:
                    walk(value)
                }
            }
        }

        walk(root)
        return page
    }

    // MARK: Helpers

    private static func text(_ any: Any?) -> String {
        if let s = any as? String { return s }
        guard let d = any as? [String: Any] else { return "" }
        if let s = d["simpleText"] as? String { return s }
        if let runs = d["runs"] as? [[String: Any]] { return runs.compactMap { $0["text"] as? String }.joined() }
        if let s = d["content"] as? String { return s }
        if let sub = d["text"] { return text(sub) }
        return ""
    }

    private static func firstText(_ d: [String: Any], _ keys: [String]) -> String {
        for k in keys {
            let t = text(d[k])
            if !t.isEmpty { return t }
        }
        return ""
    }

    private static func continuationToken(in any: Any?) -> String? {
        guard let d = any as? [String: Any] else { return nil }
        if let cmd = d["continuationCommand"] as? [String: Any], let t = cmd["token"] as? String { return t }
        if let exec = d["commandExecutorCommand"] as? [String: Any],
           let cmds = exec["commands"] as? [[String: Any]] {
            for c in cmds {
                if let t = continuationToken(in: c) { return t }
            }
        }
        return nil
    }

    private static func url(_ s: String?) -> URL? {
        guard var s, !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        return URL(string: s)
    }

    static func extractAvatarURL(from root: Any) -> URL? {
        for candidate in deepFind("accountPhoto", in: root, limit: 2) {
            if let dict = candidate as? [String: Any],
               let thumbs = dict["thumbnails"] as? [[String: Any]],
               let u = url(thumbs.last?["url"] as? String) {
                return u
            }
        }
        return nil
    }

    /// Collects every value stored under `key` anywhere inside `node`.
    private static func deepFind(_ key: String, in node: Any, limit: Int = 8) -> [Any] {
        var out: [Any] = []
        func go(_ n: Any) {
            guard out.count < limit else { return }
            if let d = n as? [String: Any] {
                if let v = d[key] { out.append(v) }
                for (_, v) in d { go(v) }
            } else if let a = n as? [Any] {
                for v in a { go(v) }
            }
        }
        go(node)
        return out
    }

    private static func chip(from d: [String: Any]) -> NativeChip? {
        let title = text(d["text"])
        guard !title.isEmpty else { return nil }
        let next = continuationToken(in: d["navigationEndpoint"])
        return NativeChip(title: title, token: next, isSelected: (d["isSelected"] as? Bool) ?? false)
    }

    // MARK: Card shapes

    /// Classic `videoRenderer` shape.
    private static func video(from d: [String: Any]) -> NativeVideo? {
        guard let id = d["videoId"] as? String else { return nil }
        let title = text(d["title"])
        guard !title.isEmpty else { return nil }

        let channel = firstText(d, ["ownerText", "longBylineText", "shortBylineText"])
        let views = firstText(d, ["viewCountText", "shortViewCountText"])
        let published = text(d["publishedTimeText"])
        let meta = [views, published].filter { !$0.isEmpty }.joined(separator: " · ")

        var duration = text(d["lengthText"])
        var isLive = false
        var progress = 0.0

        for overlay in (d["thumbnailOverlays"] as? [[String: Any]]) ?? [] {
            if let ts = overlay["thumbnailOverlayTimeStatusRenderer"] as? [String: Any] {
                if (ts["style"] as? String) == "LIVE" {
                    isLive = true
                    duration = "LIVE"
                } else if duration.isEmpty {
                    duration = text(ts["text"])
                }
            }
            if let rp = overlay["thumbnailOverlayResumePlaybackRenderer"] as? [String: Any],
               let pct = (rp["percentDurationWatched"] as? NSNumber)?.doubleValue {
                progress = min(max(pct / 100.0, 0), 1)
            }
        }

        let thumbs = (d["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbURL = url(thumbs?.last?["url"] as? String) ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
        return NativeVideo(
            id: id, kind: .video, title: title, channel: channel, meta: meta,
            duration: duration, thumbnailURL: thumbURL,
            isLive: isLive, progress: progress
        )
    }

    /// Newer `lockupViewModel` shape (YouTube is moving everything to this).
    private static func video(fromLockup d: [String: Any]) -> NativeVideo? {
        guard let id = d["contentId"] as? String, let type = d["contentType"] as? String else { return nil }
        let kind: NativeVideo.Kind
        switch type {
        case "LOCKUP_CONTENT_TYPE_VIDEO": kind = .video
        case "LOCKUP_CONTENT_TYPE_PLAYLIST": kind = .playlist
        default: return nil
        }

        let metadata = (d["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title = text(metadata?["title"])
        guard !title.isEmpty else { return nil }

        let rows = ((metadata?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"] as? [[String: Any]] ?? []
        let rowTexts: [[String]] = rows.map { row in
            ((row["metadataParts"] as? [[String: Any]]) ?? [])
                .map { text($0["text"] ?? $0["attributedText"] ?? $0) }
                .filter { !$0.isEmpty }
        }.filter { !$0.isEmpty }
        let channel = rowTexts.first?.first ?? ""
        let meta: String
        if rowTexts.count >= 2 {
            meta = rowTexts.dropFirst().flatMap { $0 }.joined(separator: " · ")
        } else {
            meta = rowTexts.first?.dropFirst().joined(separator: " · ") ?? ""
        }

        let content: Any = d["contentImage"] ?? [String: Any]()
        let thumbVM = deepFind("thumbnailViewModel", in: content, limit: 1).first ?? content
        let sources = deepFind("sources", in: thumbVM, limit: 1).first as? [[String: Any]]
            ?? deepFind("thumbnails", in: content, limit: 1).first as? [[String: Any]]
        let parsedThumb = url(sources?.last?["url"] as? String)
        let thumb = parsedThumb ?? (kind == .video ? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg") : nil)

        var duration = ""
        var isLive = false
        for badge in deepFind("thumbnailBadgeViewModel", in: content) {
            let t = text((badge as? [String: Any])?["text"])
            if t.uppercased() == "LIVE" { isLive = true; duration = "LIVE"; break }
            if duration.isEmpty, !t.isEmpty { duration = t }
        }
        let progress = ((deepFind("startPercent", in: content, limit: 1).first as? NSNumber)?.doubleValue ?? 0) / 100.0
        var firstVideoId: String?
        if kind == .playlist,
           let ep = deepFind("watchEndpoint", in: d["rendererContext"] ?? d, limit: 1).first as? [String: Any],
           let vid = ep["videoId"] as? String, !vid.isEmpty {
            firstVideoId = vid
        }

        return NativeVideo(
            id: id, kind: kind, title: title, channel: channel, meta: meta,
            duration: kind == .playlist ? "" : duration, thumbnailURL: thumb,
            isLive: isLive, progress: min(max(progress, 0), 1),
            firstVideoId: firstVideoId
        )
    }
}
