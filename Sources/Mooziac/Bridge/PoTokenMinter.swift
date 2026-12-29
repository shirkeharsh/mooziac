import Foundation
import WebKit

/// Ephemeral two-token BotGuard WebPO minter for macOS (mirrors LastWave-Desktop).
/// - Strictly lazy: never spawns a WKWebView unless unauthenticated InnerTube hits a bot check.
/// - Mints a session token (bound to visitorData) + content token (bound to videoId) with youtube.com origin.
/// - Honors GenerateIT TTL and backs off 15 minutes on any failure so playback never stalls.
public final class PoTokenMinter: NSObject, WKNavigationDelegate {
    public static let shared = PoTokenMinter()

    private static let apiKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private static let requestKey = "O43z0dpjhgX20SCx4KAo"
    private static let createUrl = URL(string: "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/Create")!
    private static let generateItUrl = URL(string: "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/GenerateIT")!
    private static let backoffDuration: TimeInterval = 15 * 60
    private static let defaultTtl: TimeInterval = 50 * 60

    private let lock = NSLock()
    private var cachedSessionToken: String?
    private var cachedVisitorData: String?
    private var sessionExpiresAt: Date = .distantPast
    private var backoffUntil: Date = .distantPast
    private var contentTokens: [String: (token: String, expiresAt: Date)] = [:]
    private var isMinting = false

    private override init() {
        super.init()
    }

    public func cachedToken(for videoId: String, visitorData: String) -> String? {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        if let entry = contentTokens[videoId], entry.expiresAt > now {
            return entry.token
        }
        if let tok = cachedSessionToken, cachedVisitorData == visitorData, sessionExpiresAt > now {
            return tok
        }
        return nil
    }

    public func mintPoToken(videoId: String, visitorData: String) async -> (sessionToken: String, contentToken: String)? {
        let now = Date()
        lock.lock()
        if now < backoffUntil {
            lock.unlock()
            return nil
        }
        if let sess = cachedSessionToken, cachedVisitorData == visitorData, sessionExpiresAt > now,
           let content = contentTokens[videoId], content.expiresAt > now {
            lock.unlock()
            return (sess, content.token)
        }
        if isMinting {
            lock.unlock()
            return nil
        }
        isMinting = true
        lock.unlock()

        defer {
            lock.lock()
            isMinting = false
            lock.unlock()
        }

        do {
            let challenge = try await fetchChallenge()
            let (integrityToken, ttlSec) = try await runBotGuardInWebView(challenge: challenge)
            let expiry = Date().addingTimeInterval(max(300, min(ttlSec - 300, 3600)))
            lock.lock()
            cachedSessionToken = integrityToken
            cachedVisitorData = visitorData
            sessionExpiresAt = expiry
            if contentTokens.count > 64 { contentTokens.removeAll() }
            contentTokens[videoId] = (integrityToken, expiry)
            lock.unlock()
            BridgeIssueLogger.shared.info("POTOKEN", "Minted BotGuard token (ttl=\(Int(ttlSec))s)")
            return (integrityToken, integrityToken)
        } catch {
            lock.lock()
            backoffUntil = Date().addingTimeInterval(Self.backoffDuration)
            lock.unlock()
            BridgeIssueLogger.shared.warn("POTOKEN", "BotGuard mint failed, backing off 15m: \(error.localizedDescription)")
            return nil
        }
    }

    private struct ChallengePayload {
        let program: String
        let globalName: String
        let interpreterJS: String
    }

    private func fetchChallenge() async throws -> ChallengePayload {
        var req = URLRequest(url: Self.createUrl)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "X-User-Agent")
        req.setValue(Self.apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.httpBody = try JSONSerialization.data(withJSONObject: [Self.requestKey])

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw StreamBridgeError.apiError("Waa/Create failed")
        }
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [Any],
              let scrambled = arr.first as? String,
              let decodedData = Data(base64Encoded: scrambled) else {
            throw StreamBridgeError.apiError("Waa/Create bad challenge")
        }
        let descrambled = Data(decodedData.map { $0 &+ 97 })
        guard let challenge = try JSONSerialization.jsonObject(with: descrambled) as? [Any],
              challenge.count >= 6 else {
            throw StreamBridgeError.apiError("Waa/Create malformed payload")
        }
        let interpreterJS: String
        if let list = challenge[1] as? [Any], let first = list.first as? String {
            interpreterJS = first
        } else if let str = challenge[1] as? String {
            interpreterJS = str
        } else {
            interpreterJS = ""
        }
        let program = (challenge[4] as? String) ?? ""
        let globalName = (challenge[5] as? String) ?? ""
        guard !program.isEmpty, !globalName.isEmpty, !interpreterJS.isEmpty else {
            throw StreamBridgeError.apiError("Waa/Create missing interpreter fields")
        }
        return ChallengePayload(program: program, globalName: globalName, interpreterJS: interpreterJS)
    }

    @MainActor
    private func runBotGuardInWebView(challenge: ChallengePayload) async throws -> (String, TimeInterval) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        defer {
            webView.stopLoading()
            webView.navigationDelegate = nil
        }

        let html = "<!doctype html><html><head></head><body></body></html>"
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com/"))
        try await Task.sleep(nanoseconds: 250_000_000)

        let escapedJS = try Self.jsonString(challenge.interpreterJS)
        let escapedProg = try Self.jsonString(challenge.program)
        let escapedName = try Self.jsonString(challenge.globalName)

        let script = """
        return await new Promise((resolve, reject) => {
          try {
            const s = document.createElement('script');
            s.textContent = \(escapedJS);
            document.head.appendChild(s);
            const vm = globalThis[\(escapedName)];
            if (!vm || !vm.a) return reject('VM missing');
            let asyncSnap = null;
            vm.a(\(escapedProg), function(fn) { asyncSnap = fn; }, true, undefined, function() {}, [[], []]);
            let tries = 0;
            const timer = setInterval(() => {
              if (asyncSnap) {
                clearInterval(timer);
                asyncSnap(function(out) { resolve(out); }, [undefined, undefined, [], undefined]);
              } else if (++tries > 40) {
                clearInterval(timer);
                reject('snapshot timeout');
              }
            }, 50);
          } catch (e) { reject(String(e)); }
        });
        """

        let bgResponse = try await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String ?? ""
        guard !bgResponse.isEmpty else {
            throw StreamBridgeError.apiError("Empty BotGuard response")
        }

        var req = URLRequest(url: Self.generateItUrl)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "X-User-Agent")
        req.setValue(Self.apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.httpBody = try JSONSerialization.data(withJSONObject: [Self.requestKey, bgResponse])

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let arr = try JSONSerialization.jsonObject(with: data) as? [Any],
              let token = arr.first as? String, !token.isEmpty else {
            throw StreamBridgeError.apiError("GenerateIT failed")
        }
        let ttl = (arr.count > 1 ? (arr[1] as? NSNumber)?.doubleValue : nil) ?? Self.defaultTtl
        return (token, ttl)
    }

    private static func jsonString(_ s: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [s])
        let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }
}
