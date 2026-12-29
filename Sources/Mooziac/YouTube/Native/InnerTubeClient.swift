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
    private var cachedRuleList: WKContentRuleList?
    private var isReady = false
    private var isStarting = false
    private var waiting: [(Bool) -> Void] = []
    private var idleWorkItem: DispatchWorkItem?
    private static let idleTimeoutSeconds: TimeInterval = 600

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

        if let cached = cachedRuleList {
            wv.configuration.userContentController.add(cached)
            wv.load(URLRequest(url: URL(string: "https://www.youtube.com/")!))
            return
        }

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
                if let list {
                    self.cachedRuleList = list
                    wv.configuration.userContentController.add(list)
                }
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
        guard webView === self.webView else { return }
        self.webView?.navigationDelegate = nil
        self.webView = nil
        self.isReady = false
        if !waiting.isEmpty {
            self.isStarting = true
            start()
        } else {
            self.isStarting = false
        }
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
    for (let i = 0; i < 100; i++) {
        if (window.ytcfg && ytcfg.get && ytcfg.get('INNERTUBE_API_KEY') && ytcfg.get('INNERTUBE_CONTEXT')) break;
        await new Promise(r => setTimeout(r, 50));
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

    private func request(endpoint: String, body: [String: Any], canRetry: Bool = true, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        whenReady { [weak self] ok in
            guard ok, let self, let wv = self.webView,
                  let data = try? JSONSerialization.data(withJSONObject: body),
                  let bodyString = String(data: data, encoding: .utf8) else {
                if canRetry, let self {
                    self.shutdown()
                    self.request(endpoint: endpoint, body: body, canRetry: false, completion: completion)
                } else {
                    completion(.failure(InnerTubeError.notReady))
                }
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
                        if canRetry {
                            self.shutdown()
                            self.request(endpoint: endpoint, body: body, canRetry: false, completion: completion)
                        } else {
                            completion(.failure(error))
                        }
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

    func browse(id: String, params: String? = nil, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        var body: [String: Any] = ["browseId": id]
        if let params, !params.isEmpty {
            body["params"] = params
        }
        request(endpoint: "browse", body: body, completion: completion)
    }

    func search(query: String, params: String? = nil, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        var body: [String: Any] = ["query": query]
        if let params, !params.isEmpty {
            body["params"] = params
        }
        request(endpoint: "search", body: body, completion: completion)
    }

    /// `endpoint` is "browse" or "search", whichever produced the token.
    func continuation(endpoint: String, token: String, completion: @escaping (Result<NativeFeedPage, Error>) -> Void) {
        request(endpoint: endpoint, body: ["continuation": token], completion: completion)
    }

    /// Subscribes or unsubscribes to a channel using the signed-in YouTube session.
    func setChannelSubscribed(_ subscribed: Bool, channelId: String, params: String?, completion: @escaping (Result<Bool, Error>) -> Void) {
        whenReady { [weak self] ok in
            guard ok, let self, let wv = self.webView else {
                DispatchQueue.main.async { completion(.failure(InnerTubeError.notReady)) }
                return
            }
            var body: [String: Any] = ["channelIds": [channelId]]
            if let params, !params.isEmpty {
                body["params"] = params
            }
            guard let data = try? JSONSerialization.data(withJSONObject: body),
                  let bodyString = String(data: data, encoding: .utf8) else {
                DispatchQueue.main.async { completion(.failure(InnerTubeError.badResponse)) }
                return
            }
            let endpoint = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
            wv.callAsyncJavaScript(
                Self.script,
                arguments: ["endpoint": endpoint, "body": bodyString],
                in: nil,
                in: .page
            ) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .failure(let err):
                        completion(.failure(err))
                    case .success(let value):
                        guard let text = value as? String,
                              let raw = text.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                              json["error"] == nil else {
                            completion(.failure(InnerTubeError.badResponse))
                            return
                        }
                        completion(.success(subscribed))
                    }
                }
            }
        }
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
                case "chipViewModel":
                    if let d = value as? [String: Any], let chip = chip(fromViewModel: d),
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
        page.searchFilters = searchFilters(from: root)
        if let rootDict = root as? [String: Any] {
            page.channelTabs = extractChannelTabs(from: rootDict)
            page.channelHeader = extractChannelHeader(from: rootDict, fallbackChannelId: page.channelTabs.first?.browseId)
        }
        return page
    }

    /// The filter menu YouTube sends with search results. Each option carries its own `params`.
    private static func searchFilters(from root: Any) -> [NativeSearchFilterGroup] {
        var groups: [NativeSearchFilterGroup] = []

        func walk(_ node: Any) {
            if let array = node as? [Any] {
                array.forEach(walk)
                return
            }
            guard let dict = node as? [String: Any] else { return }
            guard let group = dict["searchFilterGroupRenderer"] as? [String: Any] else {
                dict.values.forEach(walk)
                return
            }
            let filters = (group["filters"] as? [[String: Any]] ?? []).compactMap { item -> NativeSearchFilter? in
                guard let f = item["searchFilterRenderer"] as? [String: Any] else { return nil }
                let title = text(f["label"])
                let endpoint = (f["navigationEndpoint"] as? [String: Any])?["searchEndpoint"] as? [String: Any]
                let params = endpoint?["params"] as? String
                let selected = (f["status"] as? String) == "FILTER_STATUS_SELECTED"
                guard !title.isEmpty, params != nil || selected else { return nil }
                return NativeSearchFilter(title: title, params: params, isSelected: selected)
            }
            if !filters.isEmpty {
                groups.append(NativeSearchFilterGroup(title: text(group["title"]), filters: filters))
            }
        }

        walk(root)
        return groups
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

    private static func extractChannelTarget(in node: Any?) -> (browseId: String?, url: URL?) {
        guard let node else { return (nil, nil) }
        for item in deepFind("browseEndpoint", in: node, limit: 4) {
            guard let ep = item as? [String: Any],
                  let browseId = ep["browseId"] as? String,
                  !browseId.isEmpty else { continue }
            if browseId.hasPrefix("VL") || browseId.hasPrefix("PL") || browseId.hasPrefix("RD") {
                continue
            }
            let canonical = (ep["canonicalBaseUrl"] as? String) ?? ""
            let channelURL: URL?
            if !canonical.isEmpty {
                channelURL = url(canonical.hasPrefix("http") ? canonical : "https://www.youtube.com\(canonical)")
            } else {
                channelURL = URL(string: "https://www.youtube.com/channel/\(browseId)")
            }
            return (browseId, channelURL)
        }
        return (nil, nil)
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

    private static func chip(fromViewModel d: [String: Any]) -> NativeChip? {
        let title = text(d["text"])
        guard !title.isEmpty else { return nil }
        let cmd = (d["tapCommand"] as? [String: Any])?["innertubeCommand"]
        let next = continuationToken(in: cmd)
        return NativeChip(title: title, token: next, isSelected: (d["selected"] as? Bool) ?? false)
    }

    private static func extractChannelTabs(from root: [String: Any]) -> [NativeChannelTab] {
        guard let contents = root["contents"] as? [String: Any],
              let twoCol = contents["twoColumnBrowseResultsRenderer"] as? [String: Any],
              let tabs = twoCol["tabs"] as? [[String: Any]] else { return [] }

        var out: [NativeChannelTab] = []
        for tab in tabs {
            guard let tr = tab["tabRenderer"] as? [String: Any],
                  let title = tr["title"] as? String, !title.isEmpty,
                  let ep = (tr["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any],
                  let browseId = ep["browseId"] as? String, !browseId.isEmpty else { continue }
            let params = ep["params"] as? String
            let selected = (tr["selected"] as? Bool) ?? false
            out.append(NativeChannelTab(title: title, browseId: browseId, params: params, isSelected: selected))
        }
        return out
    }

    private static func extractChannelHeader(from root: [String: Any], fallbackChannelId: String?) -> NativeChannelHeader? {
        guard let header = root["header"] as? [String: Any] else { return nil }

        if let phr = header["pageHeaderRenderer"] as? [String: Any],
           let vm = (phr["content"] as? [String: Any])?["pageHeaderViewModel"] as? [String: Any] {
            let titleObj = ((vm["title"] as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"]
            let title = text(titleObj).isEmpty ? ((phr["pageTitle"] as? String) ?? "") : text(titleObj)
            guard !title.isEmpty else { return nil }

            let isVerified = deepFind("imageName", in: titleObj ?? [:], limit: 2)
                .compactMap { $0 as? String }
                .contains { $0.contains("CHECK_CIRCLE") }

            let bannerSources = deepFind("sources", in: vm["banner"] ?? [:], limit: 1).first as? [[String: Any]]
            let bannerURL = url(bannerSources?.last?["url"] as? String)

            let avatarSources = deepFind("sources", in: vm["image"] ?? [:], limit: 1).first as? [[String: Any]]
            let avatarURL = url(avatarSources?.last?["url"] as? String)

            let metaRows = ((vm["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any])?["metadataRows"] as? [[String: Any]] ?? []
            var parts: [String] = []
            for row in metaRows {
                for p in (row["metadataParts"] as? [[String: Any]]) ?? [] {
                    let t = text(p["text"] ?? p["attributedText"] ?? p)
                    if !t.isEmpty { parts.append(t) }
                }
            }
            let handle = parts.first(where: { $0.hasPrefix("@") }) ?? ""
            let subText = parts.first(where: { $0.localizedCaseInsensitiveContains("subscriber") }) ?? ""
            let vidText = parts.first(where: { $0.localizedCaseInsensitiveContains("video") }) ?? ""

            let descObj = (vm["description"] as? [String: Any])?["descriptionPreviewViewModel"] as? [String: Any]
            let description = text(descObj?["description"])

            let actions = vm["actions"] ?? [:]
            let subInfo = extractSubscribeState(in: actions, fallbackChannelId: fallbackChannelId)

            let resolvedChannelId = subInfo.channelId ?? fallbackChannelId ?? ""
            guard !resolvedChannelId.isEmpty else { return nil }

            return NativeChannelHeader(
                channelId: resolvedChannelId,
                title: title,
                handle: handle,
                subscriberText: subText,
                videoCountText: vidText,
                description: description,
                avatarURL: avatarURL,
                bannerURL: bannerURL,
                isVerified: isVerified,
                isSubscribed: subInfo.isSubscribed,
                canSubscribe: subInfo.canSubscribe,
                subscribeParams: subInfo.subscribeParams,
                unsubscribeParams: subInfo.unsubscribeParams
            )
        }

        if let c4 = header["c4TabbedHeaderRenderer"] as? [String: Any],
           let title = c4["title"] as? String, !title.isEmpty {
            let channelId = (c4["channelId"] as? String) ?? fallbackChannelId ?? ""
            guard !channelId.isEmpty else { return nil }
            let avatarThumbs = (c4["avatar"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            let bannerThumbs = (c4["banner"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
            let handle = text(c4["channelHandleText"])
            let subText = text(c4["subscriberCountText"])
            let vidText = text(c4["videosCountText"])
            let isVerified = deepFind("style", in: c4["badges"] ?? [:], limit: 4)
                .compactMap { $0 as? String }
                .contains { $0.contains("VERIFIED") }
            let subInfo = extractSubscribeState(in: c4["subscribeButton"] ?? [:], fallbackChannelId: channelId)

            return NativeChannelHeader(
                channelId: channelId,
                title: title,
                handle: handle,
                subscriberText: subText,
                videoCountText: vidText,
                description: text(c4["tagline"]),
                avatarURL: url(avatarThumbs?.last?["url"] as? String),
                bannerURL: url(bannerThumbs?.last?["url"] as? String),
                isVerified: isVerified,
                isSubscribed: subInfo.isSubscribed,
                canSubscribe: subInfo.canSubscribe,
                subscribeParams: subInfo.subscribeParams,
                unsubscribeParams: subInfo.unsubscribeParams
            )
        }

        return nil
    }

    private static func extractSubscribeState(
        in node: Any,
        fallbackChannelId: String?
    ) -> (channelId: String?, isSubscribed: Bool, canSubscribe: Bool, subscribeParams: String?, unsubscribeParams: String?) {
        if let sbvm = deepFind("subscribeButtonViewModel", in: node, limit: 1).first as? [String: Any] {
            let isSubscribed = (sbvm["subscribed"] as? Bool) ?? false
            let subEp = deepFind("subscribeEndpoint", in: sbvm, limit: 1).first as? [String: Any]
            let unsubEp = deepFind("unsubscribeEndpoint", in: sbvm, limit: 1).first as? [String: Any]
            let cid = (sbvm["channelId"] as? String)
                ?? (subEp?["channelIds"] as? [String])?.first
                ?? (unsubEp?["channelIds"] as? [String])?.first
                ?? fallbackChannelId
            let hasAction = (subEp != nil || unsubEp != nil)
            return (cid, isSubscribed, hasAction, subEp?["params"] as? String, unsubEp?["params"] as? String)
        }
        if let sbr = deepFind("subscribeButtonRenderer", in: node, limit: 1).first as? [String: Any] {
            let isSubscribed = (sbr["subscribed"] as? Bool) ?? false
            let subEp = deepFind("subscribeEndpoint", in: sbr, limit: 1).first as? [String: Any]
            let unsubEp = deepFind("unsubscribeEndpoint", in: sbr, limit: 1).first as? [String: Any]
            let cid = (sbr["channelId"] as? String)
                ?? (subEp?["channelIds"] as? [String])?.first
                ?? (unsubEp?["channelIds"] as? [String])?.first
                ?? fallbackChannelId
            let enabled = (sbr["enabled"] as? Bool) ?? true
            let hasAction = enabled && (subEp != nil || unsubEp != nil)
            return (cid, isSubscribed, hasAction, subEp?["params"] as? String, unsubEp?["params"] as? String)
        }
        return (fallbackChannelId, false, false, nil, nil)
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
        let channelTarget = extractChannelTarget(in: d["ownerText"] ?? d["longBylineText"] ?? d["shortBylineText"])
        return NativeVideo(
            id: id, kind: .video, title: title, channel: channel, meta: meta,
            duration: duration, thumbnailURL: thumbURL,
            isLive: isLive, progress: progress,
            channelBrowseId: channelTarget.browseId,
            channelURL: channelTarget.url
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
        let avatarTarget = extractChannelTarget(in: metadata?["image"])
        let rowTarget = avatarTarget.browseId != nil ? avatarTarget : extractChannelTarget(in: rows.first)

        return NativeVideo(
            id: id, kind: kind, title: title, channel: channel, meta: meta,
            duration: kind == .playlist ? "" : duration, thumbnailURL: thumb,
            isLive: isLive, progress: min(max(progress, 0), 1),
            firstVideoId: firstVideoId,
            channelBrowseId: rowTarget.browseId,
            channelURL: rowTarget.url
        )
    }
}
