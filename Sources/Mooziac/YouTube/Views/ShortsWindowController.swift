import AppKit
import WebKit

/// Dedicated phone-proportioned (9:16) window for YouTube Shorts.
/// Supports vertical two-finger/mouse-wheel scrolling between Shorts,
/// and left-to-right trackpad swipe to close Shorts and return to the main YouTube window.
public final class ShortsWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
    public static let shared = ShortsWindowController()

    private var webView: WKWebView?
    private let topBar = NSVisualEffectView()
    private let closeBtn = NSButton()
    private let autoScrollBtn = NSButton()
    private let likeBtn = NSButton()
    private let commentBtn = NSButton()
    private let shareBtn = NSButton()
    private let infoBtn = NSButton()
    private let spinner = NSProgressIndicator()
    private var isInfoVisible = false
    private var isAutoScrollEnabled = false
    private var scrollMonitor: Any?
    private var horizontalSwipeAccumulator: CGFloat = 0
    private var swipeCooldownUntil: Date = .distantPast
    private var isClosingShorts = false

    private init() {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWidth: CGFloat = 316
        let targetHeight: CGFloat = 617
        let rect = NSRect(
            x: round(screenFrame.midX - targetWidth / 2),
            y: round(screenFrame.midY - targetHeight / 2),
            width: targetWidth,
            height: targetHeight
        )

        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "YouTube Shorts"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.08, green: 0.05, blue: 0.09, alpha: 1.0)
        window.minSize = NSSize(width: 280, height: 500)
        window.maxSize = NSSize(width: 540, height: 960)
        window.setFrameAutosaveName("MooziacShortsWindow")
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(type)?.isHidden = true
        }

        super.init(window: window)
        window.delegate = self
        setupUI(in: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI(in window: NSWindow) {
        let container = NSView(frame: window.contentView?.bounds ?? .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(red: 0.08, green: 0.05, blue: 0.09, alpha: 1.0).cgColor
        window.contentView = container

        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.material = .hudWindow
        topBar.blendingMode = .withinWindow
        topBar.state = .active
        container.addSubview(topBar)

        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.isBordered = false
        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(cfg)
        closeBtn.contentTintColor = NSColor(red: 1.0, green: 0.38, blue: 0.34, alpha: 0.95)
        closeBtn.target = self
        closeBtn.action = #selector(returnToYouTube)
        closeBtn.toolTip = "Close Shorts (or swipe right)"

        for (btn, sym, tip, sel) in [
            (autoScrollBtn, "hand.point.up", "Smart Auto-Scroll", #selector(toggleAutoScroll)),
            (likeBtn, "heart", "Like Short", #selector(tapLike)),
            (commentBtn, "bubble.right", "Comments", #selector(tapComments)),
            (shareBtn, "arrowshape.turn.up.right", "Share", #selector(tapShare)),
            (infoBtn, "info.circle", "Video Info & Subscribe", #selector(toggleInfo))
        ] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.isBordered = false
            btn.image = NSImage(systemSymbolName: sym, accessibilityDescription: tip)?.withSymbolConfiguration(cfg)
            btn.contentTintColor = .white
            btn.target = self
            btn.action = sel
            btn.toolTip = tip
        }

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)

        [closeBtn, autoScrollBtn, likeBtn, commentBtn, shareBtn, infoBtn].forEach { topBar.addSubview($0) }
        container.addSubview(spinner)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: container.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 38),

            closeBtn.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 10),
            closeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 24),
            closeBtn.heightAnchor.constraint(equalToConstant: 24),

            infoBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            infoBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            infoBtn.widthAnchor.constraint(equalToConstant: 26),
            infoBtn.heightAnchor.constraint(equalToConstant: 26),

            shareBtn.trailingAnchor.constraint(equalTo: infoBtn.leadingAnchor, constant: -4),
            shareBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            shareBtn.widthAnchor.constraint(equalToConstant: 26),
            shareBtn.heightAnchor.constraint(equalToConstant: 26),

            commentBtn.trailingAnchor.constraint(equalTo: shareBtn.leadingAnchor, constant: -4),
            commentBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            commentBtn.widthAnchor.constraint(equalToConstant: 26),
            commentBtn.heightAnchor.constraint(equalToConstant: 26),

            likeBtn.trailingAnchor.constraint(equalTo: commentBtn.leadingAnchor, constant: -4),
            likeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            likeBtn.widthAnchor.constraint(equalToConstant: 26),
            likeBtn.heightAnchor.constraint(equalToConstant: 26),

            autoScrollBtn.trailingAnchor.constraint(equalTo: likeBtn.leadingAnchor, constant: -4),
            autoScrollBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            autoScrollBtn.widthAnchor.constraint(equalToConstant: 26),
            autoScrollBtn.heightAnchor.constraint(equalToConstant: 26),

            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
    }

    private func ensureWebView() -> WKWebView {
        if let existing = webView { return existing }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = YouTubeWebView.isolatedDataStore
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.setValue(false, forKey: "webGLEnabled")

        let ucc = config.userContentController
        ucc.addUserScript(YouTubeWebView.codecOptimizerScript)
        if AppSettings.shared.isAdBlockEnabled {
            YouTubeAdBlocker.configure(userContentController: ucc)
        }
        ucc.addUserScript(Self.shortsLayoutScript)

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.customUserAgent = YouTubeWebView.desktopUserAgent
        wv.navigationDelegate = self
        wv.wantsLayer = true
        wv.setValue(false, forKey: "drawsBackground")
        wv.layer?.backgroundColor = NSColor.black.cgColor

        if let container = window?.contentView {
            container.addSubview(wv, positioned: .below, relativeTo: spinner)
            NSLayoutConstraint.activate([
                wv.topAnchor.constraint(equalTo: topBar.bottomAnchor),
                wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        self.webView = wv
        return wv
    }

    private static let shortsLayoutScript = WKUserScript(
        source: """
        (function() {
            var css = `
                html, body {
                    background: #0f0a12 !important;
                    overflow: hidden !important;
                }
                #masthead-container, ytd-masthead, #guide, tp-yt-app-drawer#guide,
                ytd-mini-guide-renderer, #shorts-inner-container ~ * {
                    display: none !important;
                }
                ytd-app, #page-manager.ytd-app {
                    margin-top: 0 !important;
                    margin-left: 0 !important;
                    --ytd-masthead-height: 0px !important;
                }
                /* Hide bottom channel/title/subscribe overlay unless toggled on via Info button */
                html:not(.mooziac-show-info) ytd-reel-player-overlay-renderer #overlay,
                html:not(.mooziac-show-info) ytd-reel-player-header-renderer,
                html:not(.mooziac-show-info) yt-reel-metapanel-view-model,
                html:not(.mooziac-show-info) #metapanel.ytd-reel-player-overlay-renderer {
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
                html.mooziac-show-info ytd-reel-player-overlay-renderer #overlay,
                html.mooziac-show-info ytd-reel-player-header-renderer,
                html.mooziac-show-info yt-reel-metapanel-view-model,
                html.mooziac-show-info #metapanel.ytd-reel-player-overlay-renderer {
                    opacity: 1 !important;
                    pointer-events: auto !important;
                    background: linear-gradient(to top, rgba(12, 8, 16, 0.88), rgba(12, 8, 16, 0.55) 75%, transparent) !important;
                    border-radius: 12px 12px 0 0 !important;
                }
                ytd-shorts, #shorts-container, #shorts-inner-container,
                ytd-reel-video-renderer, #player-container.ytd-reel-video-renderer,
                .player-wrapper.ytd-reel-video-renderer {
                    width: 100vw !important;
                    height: 100vh !important;
                    max-width: 100vw !important;
                    max-height: 100vh !important;
                    padding: 0 !important;
                    margin: 0 !important;
                    border-radius: 0 !important;
                }
                .navigation-container.ytd-shorts {
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
                ytd-reel-player-overlay-renderer #actions,
                #actions.ytd-reel-player-overlay-renderer,
                .action-container.ytd-reel-player-overlay-renderer,
                reel-action-bar-view-model,
                ytd-reel-player-overlay-renderer #like-button,
                ytd-reel-player-overlay-renderer #dislike-button,
                ytd-reel-player-overlay-renderer #comments-button,
                ytd-reel-player-overlay-renderer #share-button,
                ytd-reel-player-overlay-renderer #remix-button,
                ytd-reel-player-overlay-renderer #pivot-button {
                    display: none !important;
                }
                /* Fit Shorts comments/engagement panel cleanly inside the portrait window ONLY when expanded */
                #anchored-panel.ytd-shorts:not(:has(ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"])) {
                    display: none !important;
                }
                #anchored-panel.ytd-shorts:has(ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"]),
                ytd-shorts ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"] {
                    position: fixed !important;
                    left: 0 !important;
                    right: 0 !important;
                    bottom: 0 !important;
                    top: 34% !important;
                    width: 100vw !important;
                    max-width: 100vw !important;
                    min-width: 0 !important;
                    height: 66vh !important;
                    max-height: 66vh !important;
                    z-index: 9999 !important;
                    background: rgba(18, 12, 22, 0.96) !important;
                    border-radius: 16px 16px 0 0 !important;
                    overflow-y: auto !important;
                    overflow-x: hidden !important;
                    box-sizing: border-box !important;
                }
                ytd-shorts ytd-engagement-panel-section-list-renderer * {
                    max-width: 100% !important;
                    box-sizing: border-box !important;
                }
                tp-yt-paper-dialog {
                    max-width: calc(100vw - 24px) !important;
                }
            `;
            var style = document.createElement('style');
            style.id = 'mooziac-shorts-only';
            style.textContent = css;
            (document.head || document.documentElement).appendChild(style);
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )

    public func show() {
        isClosingShorts = false
        horizontalSwipeAccumulator = 0
        let wv = ensureWebView()
        spinner.startAnimation(nil)
        if let url = URL(string: "https://www.youtube.com/shorts") {
            wv.load(URLRequest(url: url))
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installScrollMonitor()
    }

    @objc public func returnToYouTube() {
        closeShortsAndShowMain()
    }

    @objc private func toggleAutoScroll() {
        isAutoScrollEnabled.toggle()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        autoScrollBtn.image = NSImage(
            systemSymbolName: isAutoScrollEnabled ? "hand.point.up.fill" : "hand.point.up",
            accessibilityDescription: "Smart Auto-Scroll"
        )?.withSymbolConfiguration(cfg)
        autoScrollBtn.contentTintColor = isAutoScrollEnabled
            ? NSColor(red: 1.0, green: 0.48, blue: 0.45, alpha: 1.0)
            : .white
        applyAutoScrollState()
    }

    private func applyAutoScrollState() {
        let enabled = isAutoScrollEnabled ? "true" : "false"
        let js = """
        (function() {
            window.__mooziacAutoScroll = \(enabled);
            if (window.__mooziacAutoScrollHooked) return;
            window.__mooziacAutoScrollHooked = true;
            window.__mooziacManualScrollAt = 0;
            window.__mooziacAutoAdvancedAt = 0;

            var markManual = function(e) {
                if (e && e.isTrusted === false) return;
                window.__mooziacManualScrollAt = Date.now();
                document.querySelectorAll('video').forEach(function(v) { v.__mzLastTime = 0; });
            };
            window.addEventListener('wheel', markManual, { passive: true, capture: true });
            window.addEventListener('keydown', function(e) {
                if (e.isTrusted === false) return;
                if (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === 'PageDown' || e.key === 'PageUp') {
                    markManual(e);
                }
            }, true);

            var triggerNextShort = function() {
                var now = Date.now();
                var panelOpen = !!document.querySelector('ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"]');
                if (panelOpen) return;
                if (now - window.__mooziacManualScrollAt <= 1200) return;
                if (now - window.__mooziacAutoAdvancedAt <= 1200) return;
                window.__mooziacAutoAdvancedAt = now;

                var nextBtn = document.querySelector('#navigation-button-down button, ytd-shorts button[aria-label*="Next" i]');
                if (nextBtn) {
                    nextBtn.click();
                    return;
                }
                var sc = document.querySelector('#shorts-container');
                if (sc) {
                    sc.scrollBy({ top: window.innerHeight, behavior: 'smooth' });
                }
                document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', code: 'ArrowDown', keyCode: 40, which: 40, bubbles: true }));
            };

            document.addEventListener('ended', function(e) {
                var v = e.target;
                if (!v || v.tagName !== 'VIDEO' || !window.__mooziacAutoScroll) return;
                v.__mzLastTime = 0;
                triggerNextShort();
            }, true);

            document.addEventListener('timeupdate', function(e) {
                var v = e.target;
                if (!v || v.tagName !== 'VIDEO' || !window.__mooziacAutoScroll) return;
                if (v.paused || !(v.duration > 0.5) || v.offsetHeight <= 0) return;

                var last = v.__mzLastTime || 0;
                var cur = v.currentTime || 0;
                if (last > Math.max(0.8, v.duration - 1.8) && cur < 1.2 && cur < last - 0.8) {
                    v.__mzLastTime = 0;
                    triggerNextShort();
                    return;
                }
                v.__mzLastTime = cur;
            }, true);
        })();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    @objc private func toggleInfo() {
        isInfoVisible.toggle()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        infoBtn.image = NSImage(
            systemSymbolName: isInfoVisible ? "info.circle.fill" : "info.circle",
            accessibilityDescription: "Video Info & Subscribe"
        )?.withSymbolConfiguration(cfg)
        infoBtn.contentTintColor = isInfoVisible ? NSColor(red: 1.0, green: 0.48, blue: 0.45, alpha: 1.0) : .white
        applyInfoVisibility()
    }

    private func applyInfoVisibility() {
        let js = isInfoVisible
            ? "document.documentElement.classList.add('mooziac-show-info');"
            : "document.documentElement.classList.remove('mooziac-show-info');"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    @objc private func tapLike() {
        clickActiveOverlayButton("#like-button button, like-button-view-model button")
    }

    @objc private func tapComments() {
        clickActiveOverlayButton("#comments-button button, [aria-label*='comment' i]")
    }

    @objc private func tapShare() {
        clickActiveOverlayButton("#share-button button, [aria-label*='share' i]")
    }

    private func clickActiveOverlayButton(_ selector: String) {
        let js = """
        (function() {
            var root = document.querySelector('ytd-reel-video-renderer[is-active]') || document;
            var btn = root.querySelector("\(selector)") || document.querySelector("\(selector)");
            if (btn) btn.click();
        })();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private func closeShortsAndShowMain() {
        guard !isClosingShorts else { return }
        isClosingShorts = true
        removeScrollMonitor()
        if let wv = webView {
            wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();m.muted=true;}catch(e){}});", completionHandler: nil)
            wv.stopLoading()
            wv.load(URLRequest(url: URL(string: "about:blank")!))
        }
        window?.orderOut(nil)
        if MainVideoWindowController.shared.isEmbedded {
            LiquidGlassDockWindowController.shared.focusHubWindow()
            return
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        NSApp.activate(ignoringOtherApps: true)
        MainVideoWindowController.shared.showWindow(nil)
        MainVideoWindowController.shared.window?.makeKeyAndOrderFront(nil)
        MainVideoWindowController.shared.ensureInitialFocus()
    }

    private func installScrollMonitor() {
        removeScrollMonitor()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self, let win = self.window, win.isKeyWindow, event.window === win else {
                return event
            }
            if event.type == .swipe {
                if event.deltaX > 0 {
                    self.closeShortsAndShowMain()
                    return nil
                }
                return event
            }
            if Date() < self.swipeCooldownUntil { return event }
            if event.phase == .began || event.phase == .mayBegin {
                self.horizontalSwipeAccumulator = 0
            }
            // Left-to-right two-finger swipe on trackpad (scrollingDeltaX > 0)
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5, event.scrollingDeltaX > 0 {
                self.horizontalSwipeAccumulator += event.scrollingDeltaX
                if self.horizontalSwipeAccumulator > 55 {
                    self.horizontalSwipeAccumulator = 0
                    self.swipeCooldownUntil = Date().addingTimeInterval(0.6)
                    self.closeShortsAndShowMain()
                    return nil
                }
            } else if event.phase == .ended || event.phase == .cancelled {
                self.horizontalSwipeAccumulator = 0
            }
            return event
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
    }

    // MARK: - NSWindowDelegate & WKNavigationDelegate

    public func windowWillClose(_ notification: Notification) {
        closeShortsAndShowMain()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimation(nil)
        applyInfoVisibility()
        applyAutoScrollState()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimation(nil)
    }
}
