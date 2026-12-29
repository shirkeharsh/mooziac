import Foundation
import WebKit
import CryptoKit

/// Shares Mooziac's live WKWebsiteDataStore cookies and runs a lightweight hidden
/// WKWebView on music.youtube.com to:
/// 1. Export SAPISIDHASH auth headers + cookie strings for InnerTube.
/// 2. Extract live visitorData / clientVersion / signatureTimestamp.
/// 3. Execute in-page `/youtubei/v1/player` fetches when direct HTTP gets blocked
///    by login/bot/PoToken checks.
public final class WebViewTokenBridge: NSObject, WKNavigationDelegate {
    public static let shared = WebViewTokenBridge()

    public struct AuthSnapshot {
        public let isSignedIn: Bool
        public let authorizationHeader: String
        public let cookieHeader: String
        public let cookieCount: Int

        public static let signedOut = AuthSnapshot(isSignedIn: false, authorizationHeader: "", cookieHeader: "", cookieCount: 0)
    }

    public struct PageTokens {
        public let visitorData: String?
        public let clientVersion: String?
        public let signatureTimestamp: Int?
        public let fetchedAt: Date

        public var isExpired: Bool {
            Date().timeIntervalSince(fetchedAt) > 1800
        }
    }

    private var webView: WKWebView?
    private var isReady = false
    private var isStarting = false
    private var readyContinuations: [CheckedContinuation<Bool, Never>] = []
    private var cachedTokens: PageTokens?
    private var idleWorkItem: DispatchWorkItem?
    private static let idleTimeoutSec: TimeInterval = 45
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private override init() { super.init() }

    // MARK: - Cookies / Auth Snapshot

    public func fetchAuthSnapshot() async -> AuthSnapshot {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    let now = Date()
                    let ytmCookies = cookies.filter { cookie in
                        let d = cookie.domain.lowercased()
                        let match = (d == ".youtube.com" || d == "youtube.com" || d == "music.youtube.com")
                        let alive = (cookie.expiresDate == nil || cookie.expiresDate! > now)
                        return match && alive && !cookie.value.isEmpty
                    }

                    var byName: [String: HTTPCookie] = [:]
                    for c in ytmCookies {
                        if let existing = byName[c.name] {
                            if c.domain.lowercased() == "music.youtube.com" && existing.domain.lowercased() != "music.youtube.com" {
                                byName[c.name] = c
                            }
                        } else {
                            byName[c.name] = c
                        }
                    }

                    let origin = "https://music.youtube.com"
                    let ts = Int(Date().timeIntervalSince1970)
                    var authParts: [String] = []

                    if let v = byName["SAPISID"]?.value, !v.isEmpty {
                        authParts.append("SAPISIDHASH \(ts)_\(Self.sha1Hex("\(ts) \(v) \(origin)"))")
                    }
                    if let v = byName["__Secure-1PAPISID"]?.value, !v.isEmpty {
                        authParts.append("SAPISID1PHASH \(ts)_\(Self.sha1Hex("\(ts) \(v) \(origin)"))")
                    }
                    if let v = byName["__Secure-3PAPISID"]?.value, !v.isEmpty {
                        authParts.append("SAPISID3PHASH \(ts)_\(Self.sha1Hex("\(ts) \(v) \(origin)"))")
                    }

                    let cookieHeader = byName.values
                        .sorted { $0.name < $1.name }
                        .map { "\($0.name)=\($0.value)" }
                        .joined(separator: "; ")

                    let snap = AuthSnapshot(
                        isSignedIn: !authParts.isEmpty,
                        authorizationHeader: authParts.joined(separator: " "),
                        cookieHeader: cookieHeader,
                        cookieCount: byName.count
                    )
                    continuation.resume(returning: snap)
                }
            }
        }
    }

    // MARK: - Hidden Token WebView Lifecycle

    @MainActor
    public func shutdown() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        isReady = false
        isStarting = false
        let waiting = readyContinuations
        readyContinuations.removeAll()
        waiting.forEach { $0.resume(returning: false) }
    }

    @MainActor
    private func touchIdleTimer() {
        idleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.shutdown()
            }
        }
        idleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleTimeoutSec, execute: item)
    }

    @MainActor
    public func ensureReady(timeoutSec: TimeInterval = 8.0) async -> Bool {
        touchIdleTimer()
        if isReady, webView != nil { return true }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSec * 1_000_000_000))
            await MainActor.run {
                if !self.isReady && self.isStarting {
                    self.isStarting = false
                    let waiting = self.readyContinuations
                    self.readyContinuations.removeAll()
                    waiting.forEach { $0.resume(returning: false) }
                }
            }
        }

        let ready = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            readyContinuations.append(continuation)
            guard !isStarting else { return }
            isStarting = true

            let config = WKWebViewConfiguration()
            config.websiteDataStore = WKWebsiteDataStore.default()
            config.mediaTypesRequiringUserActionForPlayback = .all

            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
            wv.customUserAgent = Self.userAgent
            wv.navigationDelegate = self
            self.webView = wv

            let rules = """
            [{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]
            """
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "mooziac-bridgelab-token-lite",
                encodedContentRuleList: rules
            ) { [weak self, weak wv] list, _ in
                Task { @MainActor in
                    guard let self, let wv, self.webView === wv else { return }
                    if let list {
                        wv.configuration.userContentController.add(list)
                    }
                    wv.load(URLRequest(url: URL(string: "https://music.youtube.com/")!))
                }
            }
        }

        timeoutTask.cancel()
        return ready
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        isReady = true
        isStarting = false
        let waiting = readyContinuations
        readyContinuations.removeAll()
        waiting.forEach { $0.resume(returning: true) }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failIfCurrent(webView)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failIfCurrent(webView)
    }

    private func failIfCurrent(_ wv: WKWebView) {
        guard wv === self.webView else { return }
        isReady = false
        isStarting = false
        let waiting = readyContinuations
        readyContinuations.removeAll()
        waiting.forEach { $0.resume(returning: false) }
    }

    // MARK: - Extract Live Page Tokens (visitorData / clientVersion / sts)

    public func fetchPageTokens(forceRefresh: Bool = false) async -> PageTokens? {
        if !forceRefresh, let cached = cachedTokens, !cached.isExpired {
            return cached
        }

        let ready = await ensureReady()
        guard ready else { return nil }

        let js = """
        (function() {
            try {
                var cfg = window.ytcfg && typeof window.ytcfg.get === 'function' ? window.ytcfg : null;
                var visitor = cfg ? (cfg.get('VISITOR_DATA') || '') : '';
                var version = cfg ? (cfg.get('INNERTUBE_CLIENT_VERSION') || '') : '';
                var sts = cfg ? (cfg.get('STS') || 0) : 0;
                return JSON.stringify({ visitorData: visitor, clientVersion: version, sts: Number(sts) || 0 });
            } catch (e) {
                return JSON.stringify({ visitorData: '', clientVersion: '', sts: 0 });
            }
        })();
        """

        guard let raw = await evalString(js),
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let visitor = (json["visitorData"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let version = (json["clientVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let stsVal = json["sts"] as? Int
        let sts = (stsVal ?? 0) > 0 ? stsVal : nil

        let tokens = PageTokens(visitorData: visitor, clientVersion: version, signatureTimestamp: sts, fetchedAt: Date())
        self.cachedTokens = tokens
        return tokens
    }

    // MARK: - In-Page Authenticated Player Fetch (last-resort before full WebView playback)

    public func fetchPlayerViaWebView(videoId: String, auth: AuthSnapshot) async throws -> ResolvedStream {
        guard !videoId.isEmpty else { throw StreamBridgeError.emptyQuery }
        let ready = await ensureReady()
        guard ready else {
            throw StreamBridgeError.apiError("Hidden token WebView not ready")
        }

        let tokens = await fetchPageTokens(forceRefresh: false)
        let escapedId = videoId.replacingOccurrences(of: "'", with: "\\'")
        let authHeaderJS = auth.authorizationHeader.replacingOccurrences(of: "'", with: "\\'")
        let visitorJS = (tokens?.visitorData ?? "").replacingOccurrences(of: "'", with: "\\'")
        let clientVerJS = (tokens?.clientVersion ?? "1.20260707.12.00").replacingOccurrences(of: "'", with: "\\'")
        let stsNum = tokens?.signatureTimestamp ?? 0

        let js = """
        const headers = { 'Content-Type': 'application/json' };
        if ('\(authHeaderJS)'.length > 0) headers['Authorization'] = '\(authHeaderJS)';
        if ('\(visitorJS)'.length > 0) headers['X-Goog-Visitor-Id'] = '\(visitorJS)';
        const body = {
            context: {
                client: {
                    clientName: 'WEB_REMIX',
                    clientVersion: '\(clientVerJS)',
                    hl: 'en',
                    gl: 'US',
                    visitorData: '\(visitorJS)'
                }
            },
            videoId: '\(escapedId)',
            contentCheckOk: true,
            racyCheckOk: true
        };
        if (\(stsNum) > 0) {
            body.playbackContext = { contentPlaybackContext: { signatureTimestamp: \(stsNum) } };
        }
        const resp = await fetch('https://music.youtube.com/youtubei/v1/player?prettyPrint=false', {
            method: 'POST',
            credentials: 'include',
            headers,
            body: JSON.stringify(body)
        });
        const text = await resp.text();
        return JSON.stringify({ status: resp.status, body: text });
        """

        guard let resultStr = await callAsyncJavaScript(js),
              let data = resultStr.data(using: .utf8),
              let wrap = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = wrap["status"] as? Int,
              let bodyText = wrap["body"] as? String else {
            throw StreamBridgeError.apiError("WebView in-page fetch failed")
        }

        guard (200...299).contains(status),
              let bodyData = bodyText.data(using: .utf8),
              let playerJSON = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
            throw StreamBridgeError.apiError("WebView fetch HTTP \(status)")
        }

        return try InnerTubeStreamProvider.parsePlayerResponse(
            json: playerJSON,
            videoId: videoId,
            sourceLabel: "WEBVIEW_FETCH",
            userAgent: Self.userAgent,
            origin: "https://music.youtube.com"
        )
    }

    @MainActor
    private func evalString(_ js: String) async -> String? {
        guard let webView else { return nil }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(js) { res, _ in
                continuation.resume(returning: res as? String)
            }
        }
    }

    @MainActor
    private func callAsyncJavaScript(_ body: String) async -> String? {
        guard let webView else { return nil }
        return await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case .success(let value):
                    continuation.resume(returning: value as? String)
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func sha1Hex(_ string: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
