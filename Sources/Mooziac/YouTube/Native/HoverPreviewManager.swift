import AppKit
import AVFoundation
import WebKit

/// Non-interactive wrapper so clicking an inline hover preview still triggers the card's click action.
private final class HoverPreviewHostView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isHidden = true
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Plays a muted inline video preview inside the currently hovered thumbnail card.
/// Prefers direct hardware-decoded `AVPlayerLayer` playback via InnerTube `ANDROID_VR`
/// and automatically falls back to a single shared muted `WKWebView` for live/age-gated videos.
final class HoverPreviewManager: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = HoverPreviewManager()

    private struct CachedStream {
        let url: URL?
        let expiresAt: Date
    }

    private let hostView = HoverPreviewHostView()
    private var avPlayer: AVPlayer?
    private var avTimeObserver: Any?
    private var avEndObserver: NSObjectProtocol?
    private var avTask: URLSessionDataTask?
    private var streamCache: [String: CachedStream] = [:]

    private var webView: WKWebView?
    private var isWebPageLoaded = false
    private var pendingWebLoadVideoId: String?

    private weak var activeContainer: NSView?
    private var pendingTimer: DispatchWorkItem?
    private var idleTeardownTimer: DispatchWorkItem?
    private var activeVideoId: String?

    private static let messageHandlerName = "mooziacHoverPreview"
    private static let hoverDelay: TimeInterval = 0.42
    private static let idleTeardownDelay: TimeInterval = 60.0
    private static let cacheTTL: TimeInterval = 300.0
    private static let androidVRUserAgent = "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"

    private override init() {
        super.init()
        hostView.alphaValue = 0.0
        hostView.translatesAutoresizingMaskIntoConstraints = false
    }

    // MARK: - Public API

    func schedulePreview(videoId: String, in container: NSView, below sibling: NSView?) {
        guard videoId.isValidYouTubeVideoID else { return }
        if activeContainer === container && activeVideoId == videoId { return }

        cancelPendingTimer()
        if activeContainer !== container {
            stopActiveMedia()
            detachHostView()
        }

        activeContainer = container
        activeVideoId = videoId

        let work = DispatchWorkItem { [weak self, weak container, weak sibling] in
            guard let self, let container, self.activeContainer === container, self.activeVideoId == videoId else { return }
            self.startPreview(videoId: videoId, in: container, below: sibling)
        }
        pendingTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
    }

    func cancelPreview(for container: NSView) {
        guard activeContainer === container else { return }
        stopImmediately()
    }

    func stopImmediately() {
        cancelPendingTimer()
        activeContainer = nil
        activeVideoId = nil
        pendingWebLoadVideoId = nil
        stopActiveMedia()
        detachHostView()
        scheduleIdleTeardown()
    }

    func teardown() {
        cancelPendingTimer()
        idleTeardownTimer?.cancel()
        idleTeardownTimer = nil
        activeContainer = nil
        activeVideoId = nil
        pendingWebLoadVideoId = nil
        stopActiveMedia()
        detachHostView()
        if let wv = webView {
            wv.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
            wv.navigationDelegate = nil
            wv.stopLoading()
            wv.removeFromSuperview()
            webView = nil
        }
        isWebPageLoaded = false
    }

    // MARK: - Internal Playback

    private func cancelPendingTimer() {
        pendingTimer?.cancel()
        pendingTimer = nil
    }

    private func scheduleIdleTeardown() {
        idleTeardownTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.activeContainer == nil else { return }
            self.teardown()
        }
        idleTeardownTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleTeardownDelay, execute: item)
    }

    private func stopActiveMedia() {
        avTask?.cancel()
        avTask = nil
        if let obs = avTimeObserver, let player = avPlayer {
            player.removeTimeObserver(obs)
        }
        avTimeObserver = nil
        if let endObs = avEndObserver {
            NotificationCenter.default.removeObserver(endObs)
            avEndObserver = nil
        }
        avPlayer?.pause()
        avPlayer?.replaceCurrentItem(with: nil)
        hostView.playerLayer.player = nil
        hostView.playerLayer.isHidden = true

        webView?.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
        webView?.isHidden = true
    }

    private func detachHostView() {
        hostView.alphaValue = 0.0
        hostView.removeFromSuperview()
    }

    private func attachHostView(in container: NSView, below sibling: NSView?) {
        if hostView.superview !== container {
            hostView.removeFromSuperview()
            hostView.alphaValue = 0.02
            if let sibling, sibling.superview === container {
                container.addSubview(hostView, positioned: .below, relativeTo: sibling)
            } else {
                container.addSubview(hostView)
            }
            NSLayoutConstraint.activate([
                hostView.topAnchor.constraint(equalTo: container.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
            ])
        }
    }

    private func startPreview(videoId: String, in container: NSView, below sibling: NSView?) {
        idleTeardownTimer?.cancel()
        idleTeardownTimer = nil

        attachHostView(in: container, below: sibling)

        if let cached = streamCache[videoId], cached.expiresAt > Date() {
            if let url = cached.url {
                playDirectAVStream(url, videoId: videoId)
            } else {
                startWebPreview(videoId: videoId)
            }
            return
        }

        fetchDirectStreamURL(videoId: videoId) { [weak self] url in
            guard let self, self.activeVideoId == videoId, self.activeContainer === container else { return }
            self.streamCache[videoId] = CachedStream(url: url, expiresAt: Date().addingTimeInterval(Self.cacheTTL))
            if let url {
                self.playDirectAVStream(url, videoId: videoId)
            } else {
                self.startWebPreview(videoId: videoId)
            }
        }
    }

    private func fetchDirectStreamURL(videoId: String, completion: @escaping (URL?) -> Void) {
        avTask?.cancel()
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            completion(nil)
            return
        }
        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "ANDROID_VR",
                    "clientVersion": "1.60.19",
                    "hl": "en",
                    "gl": "US"
                ]
            ],
            "videoId": videoId
        ]
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.androidVRUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        let task = URLSession.shared.dataTask(with: req) { data, _, _ in
            var foundURL: URL?
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let streaming = json["streamingData"] as? [String: Any] {
                if let formats = streaming["formats"] as? [[String: Any]] {
                    for fmt in formats {
                        if let raw = fmt["url"] as? String, let u = URL(string: raw) {
                            foundURL = u
                            break
                        }
                    }
                }
                if foundURL == nil, let hls = streaming["hlsManifestUrl"] as? String, let u = URL(string: hls) {
                    foundURL = u
                }
            }
            DispatchQueue.main.async { completion(foundURL) }
        }
        avTask = task
        task.resume()
    }

    private func playDirectAVStream(_ url: URL, videoId: String) {
        guard activeVideoId == videoId, activeContainer != nil else { return }
        webView?.isHidden = true
        hostView.playerLayer.isHidden = false

        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": Self.androidVRUserAgent]
        ])
        let item = AVPlayerItem(asset: asset)
        let player = avPlayer ?? AVPlayer()
        avPlayer = player
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        player.replaceCurrentItem(with: item)
        hostView.playerLayer.player = player
        hostView.playerLayer.frame = hostView.bounds

        avEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }

        avTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak player] time in
            guard let self, let player, self.activeVideoId == videoId, self.activeContainer != nil else { return }
            if time.seconds > 0.02 || player.timeControlStatus == .playing {
                if self.hostView.alphaValue < 0.99 {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.18
                        self.hostView.animator().alphaValue = 1.0
                    }
                }
                if let obs = self.avTimeObserver {
                    player.removeTimeObserver(obs)
                    self.avTimeObserver = nil
                }
            }
        }

        player.play()
    }

    // MARK: - WebKit Fallback Preview

    private func startWebPreview(videoId: String) {
        hostView.playerLayer.isHidden = true
        hostView.alphaValue = 0.02

        let wv = ensureWebView()
        wv.isHidden = false
        if wv.superview !== hostView {
            wv.removeFromSuperview()
            wv.translatesAutoresizingMaskIntoConstraints = false
            hostView.addSubview(wv)
            NSLayoutConstraint.activate([
                wv.topAnchor.constraint(equalTo: hostView.topAnchor),
                wv.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
                wv.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: hostView.trailingAnchor)
            ])
        }

        if isWebPageLoaded, wv.url?.host?.contains("youtube.com") == true {
            wv.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(videoId.jsStringLiteral));", completionHandler: nil)
        } else if let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)") {
            pendingWebLoadVideoId = videoId
            wv.load(URLRequest(url: url))
        }
    }

    private func ensureWebView() -> WKWebView {
        if let existing = webView { return existing }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = YouTubeWebView.isolatedDataStore
        let webpagePrefs = WKWebpagePreferences()
        webpagePrefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = webpagePrefs
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false
        config.preferences.setValue(false, forKey: "webGLEnabled")
        if #available(macOS 15.4, *) {
            config.webExtensionController = WebExtensionManager.shared.webExtensionController
        }

        let ucc = config.userContentController
        ucc.add(self, name: Self.messageHandlerName)
        ucc.addUserScript(YouTubeWebView.codecOptimizerScript)
        if AppSettings.shared.isAdBlockEnabled {
            YouTubeAdBlocker.configure(userContentController: ucc)
        }
        ucc.addUserScript(Self.previewStyleScript)
        ucc.addUserScript(Self.previewControllerScript)

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = YouTubeWebView.desktopUserAgent
        wv.navigationDelegate = self
        wv.setValue(false, forKey: "drawsBackground")
        self.webView = wv
        return wv
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        isWebPageLoaded = true
        if let activeId = activeVideoId, activeContainer != nil {
            if pendingWebLoadVideoId != activeId {
                webView.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(activeId.jsStringLiteral));", completionHandler: nil)
            } else {
                webView.evaluateJavaScript("window.__mooziacStartPreviewWatch && window.__mooziacStartPreviewWatch(\(activeId.jsStringLiteral));", completionHandler: nil)
            }
            pendingWebLoadVideoId = nil
        } else {
            webView.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              let dict = message.body as? [String: Any],
              (dict["event"] as? String) == "previewPlaying",
              let vid = dict["videoId"] as? String,
              vid == activeVideoId,
              activeContainer != nil else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeVideoId == vid, self.activeContainer != nil else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                self.hostView.animator().alphaValue = 1.0
            }
        }
    }

    // MARK: - Scripts

    private static let previewStyleScript = WKUserScript(
        source: """
        (function() {
            var css = `
                html, body {
                    overflow: hidden !important;
                    background: #000 !important;
                    pointer-events: none !important;
                }
                #masthead-container, ytd-masthead, #guide, #guide-wrapper, ytd-mini-guide-renderer,
                #secondary, #below, #comments, ytd-comments, ytd-miniplayer,
                .ytp-chrome-top, .ytp-chrome-bottom, .ytp-gradient-top, .ytp-gradient-bottom,
                .ytp-pause-overlay, .ytp-bezel, .ytp-spinner, .ytp-ce-element, .ytp-cards-teaser {
                    display: none !important;
                    opacity: 0 !important;
                }
                #movie_player {
                    position: fixed !important;
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    z-index: 999999 !important;
                }
                .html5-video-container {
                    width: 100vw !important;
                    height: 100vh !important;
                }
                #movie_player video {
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    object-fit: cover !important;
                }
            `;
            window.__mooziacEnsurePreviewStyle = function() {
                if (document.getElementById('mooziac-hover-preview-style')) return;
                var style = document.createElement('style');
                style.id = 'mooziac-hover-preview-style';
                style.textContent = css;
                (document.head || document.documentElement).appendChild(style);
            };
            window.__mooziacEnsurePreviewStyle();
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    private static let previewControllerScript = WKUserScript(
        source: """
        (function() {
            if (window.__mooziacHoverPreviewInit) return;
            window.__mooziacHoverPreviewInit = true;
            window.__mooziacPreviewTargetId = null;

            if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();

            function enforceMuted() {
                document.querySelectorAll('video, audio').forEach(function(m) {
                    try { m.muted = true; m.volume = 0; } catch(e) {}
                });
            }

            function notifyIfPlaying() {
                if (!window.__mooziacPreviewTargetId) return;
                if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();
                enforceMuted();
                var player = document.getElementById('movie_player');
                if (player && player.classList.contains('ad-showing')) return;
                var video = (player && player.querySelector('video')) || document.querySelector('video');
                if (!video) return;
                if (video.paused && !video.ended) {
                    try { video.play().catch(function(){}); } catch(e) {}
                    return;
                }
                if (video.ended || video.readyState < 2) return;
                var params = new URLSearchParams(window.location.search);
                if (params.get('v') !== window.__mooziacPreviewTargetId) return;
                try {
                    window.webkit.messageHandlers.mooziacHoverPreview.postMessage({
                        event: 'previewPlaying',
                        videoId: window.__mooziacPreviewTargetId
                    });
                } catch(e) {}
            }

            window.__mooziacStartPreviewWatch = function(videoId) {
                window.__mooziacPreviewTargetId = videoId;
                if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();
                enforceMuted();
                notifyIfPlaying();
            };

            window.__mooziacLoadPreview = function(videoId) {
                window.__mooziacPreviewTargetId = videoId;
                enforceMuted();
                var params = new URLSearchParams(window.location.search);
                if (window.location.pathname.indexOf('/watch') === 0 && params.get('v') === videoId) {
                    window.__mooziacStartPreviewWatch(videoId);
                    return;
                }
                try {
                    var ytdApp = document.querySelector('ytd-app');
                    if (ytdApp && typeof ytdApp.fire === 'function') {
                        ytdApp.fire('yt-navigate', {
                            endpoint: {
                                commandMetadata: { webCommandMetadata: { url: '/watch?v=' + videoId, webPageType: 'WEB_PAGE_TYPE_WATCH', rootVe: 3832 } },
                                watchEndpoint: { videoId: videoId }
                            }
                        });
                        return;
                    }
                } catch(e) {}
                window.location.replace('https://www.youtube.com/watch?v=' + encodeURIComponent(videoId));
            };

            window.__mooziacStopPreview = function() {
                window.__mooziacPreviewTargetId = null;
                document.querySelectorAll('video, audio').forEach(function(m) {
                    try { m.pause(); m.muted = true; m.volume = 0; } catch(e) {}
                });
            };

            setInterval(function() {
                if (window.__mooziacPreviewTargetId) {
                    notifyIfPlaying();
                }
            }, 250);
            document.addEventListener('playing', notifyIfPlaying, true);
            document.addEventListener('timeupdate', notifyIfPlaying, true);
            document.addEventListener('volumechange', enforceMuted, true);
            window.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacPreviewTargetId) {
                    window.__mooziacStartPreviewWatch(window.__mooziacPreviewTargetId);
                } else {
                    window.__mooziacStopPreview();
                }
            }, true);
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )
}
