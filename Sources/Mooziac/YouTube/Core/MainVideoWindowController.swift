import AppKit
import UniformTypeIdentifiers
import WebKit

final class MainVideoContainerView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
}

public class MainVideoWindowController: NSWindowController, NSWindowDelegate, MooziacHeaderBarDelegate, WKNavigationDelegate {
    public static let shared = MainVideoWindowController()
    public private(set) static var isWindowVisible: Bool = false

    public static func calculateDefaultFrame() -> NSRect {
        guard let screen = NSScreen.main else {
            return NSRect(x: 160, y: 200, width: 1180, height: 700)
        }
        let visible = screen.visibleFrame
        let targetWidth = min(1180.0, visible.width - 40)
        let targetHeight = min(700.0, visible.height - 40)
        let x = round(visible.minX + (visible.width - targetWidth) / 2.0)
        let y = round(visible.minY + (visible.height - targetHeight) / 2.0)

        return NSRect(x: x, y: y, width: targetWidth, height: targetHeight)
    }

    private var webView: YouTubeWebView?
    private var nativeShell: NativeShellView?
    private var urlObserver: NSKeyValueObservation?
    /// Web history entries that belong to earlier pages; Back goes to the native screen once we're past them.
    private var sessionBackBase = 0
    private var pendingWebReveal = false
    private var pendingWebRevealTimeoutWorkItem: DispatchWorkItem?
    private var isYouTubeDownloadActive = false
    var onYouTubeDownloadProgress: ((CircularProgressDownloadButton.State, String?) -> Void)?
    private var webViewIdleTeardownWorkItem: DispatchWorkItem?
    /// How long the hidden YouTube web view (and its WebContent process) is kept warm before it is
    /// torn down. Re-creating it means re-booting the whole YouTube page, which is the slow part
    /// of opening a video. Raise for faster opens, lower to free memory sooner.
    private static let webViewIdleTeardownDelay: TimeInterval = 60
    private var lastVisitedURL: URL? = URL(string: "https://www.youtube.com")
    private var webViewConstraints: [NSLayoutConstraint] = []
    private let playerBridge: YouTubePlayerBridge
    private let headerBarView: MooziacHeaderBarView
    private let visualEffectBackdrop = NSVisualEffectView()
    private var containerView: MainVideoContainerView?
    private var currentAmbientColor: NSColor?
    private var currentArtworkTask: URLSessionDataTask?
    private var lastProcessedVideoId: String = ""

    private var canGoBackObserver: NSKeyValueObservation?
    private var canGoForwardObserver: NSKeyValueObservation?
    private var headerBarHeightConstraint: NSLayoutConstraint?
    private var headerBarTopConstraint: NSLayoutConstraint?
    private var headerBarConstraints: [NSLayoutConstraint] = []
    private var fullscreenTitlebarAccessory: NSTitlebarAccessoryViewController?
    private var webViewTopConstraint: NSLayoutConstraint?
    private var nativeShellTopConstraint: NSLayoutConstraint?
    private var mouseCheckTimer: Timer?
    private var headerBarHideTimer: Timer?
    public private(set) var isUserSignedIn: Bool = false
    public private(set) var isPlayerFullscreen: Bool = false
    private var wasWindowAlreadyInFullScreenBeforePlayer: Bool = false
    private var isTransitioningFullScreen: Bool = false
    /// Close / minimize requested while in (or entering) full screen: finish once the transition ends.
    private var pendingCloseAfterFullScreenExit: Bool = false
    private var pendingMinimizeAfterFullScreenExit: Bool = false
    private var wasInPictureInPicture: Bool = false
    public private(set) var isWebMiniplayerActive: Bool = false
    private var miniplayerOverlayView: NSView?
    private var miniplayerOverlayConstraints: [NSLayoutConstraint] = []
    private var miniplayerPlayPauseButton: NSButton?

    private var videoTrimmerOverlay: VideoTrimmerOverlayView?
    private var latestHeatmapMarkers: [(time: Double, intensity: Double)] = []
    private var latestSponsorSegments: [(start: Double, end: Double, category: String)] = []
    private var latestBestPartTime: Double?

    init() {
        let bridge = YouTubePlayerBridge()
        self.playerBridge = bridge
        self.headerBarView = MooziacHeaderBarView()

        let initialRect = MainVideoWindowController.calculateDefaultFrame()
        let window = NSWindow(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        window.title = "Mooziac"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.acceptsMouseMovedEvents = true
        window.isOpaque = true
        window.backgroundColor = NSColor(red: 0.105, green: 0.082, blue: 0.220, alpha: 1.0)
        window.minSize = NSSize(width: 520, height: 340)
        window.collectionBehavior = [.fullScreenPrimary]
        window.setFrame(initialRect, display: true)
        window.setFrameAutosaveName("MooziacMainWindow")

        super.init(window: window)
        hideDefaultTrafficLights(window: window)
        window.delegate = self
        headerBarView.delegate = self

        setupViews(window: window)
        setupCoordinator()
        checkAuthenticationStatus()
        setupKeyboardShortcuts()

        applyTheme(.liquidFluid)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews(window: NSWindow) {
        let container = MainVideoContainerView(frame: window.contentView?.bounds ?? .zero)
        container.wantsLayer = true
        let darkBg = NSColor(red: 0.105, green: 0.082, blue: 0.220, alpha: 1.0)
        container.layer?.backgroundColor = darkBg.cgColor
        self.containerView = container
        window.contentView = container

        visualEffectBackdrop.wantsLayer = true
        visualEffectBackdrop.material = .hudWindow
        visualEffectBackdrop.blendingMode = .behindWindow
        visualEffectBackdrop.state = .inactive
        visualEffectBackdrop.isHidden = true
        visualEffectBackdrop.translatesAutoresizingMaskIntoConstraints = false

        headerBarView.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(visualEffectBackdrop)
        container.addSubview(headerBarView)

        let heightConstraint = headerBarView.heightAnchor.constraint(equalToConstant: 44)
        self.headerBarHeightConstraint = heightConstraint
        let topConstraint = headerBarView.topAnchor.constraint(equalTo: container.topAnchor)
        self.headerBarTopConstraint = topConstraint
        let barConstraints = [
            topConstraint,
            headerBarView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerBarView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            heightConstraint
        ]
        self.headerBarConstraints = barConstraints

        NSLayoutConstraint.activate([
            visualEffectBackdrop.topAnchor.constraint(equalTo: container.topAnchor),
            visualEffectBackdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            visualEffectBackdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            visualEffectBackdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ] + barConstraints)

        if YouTubeSettings.shared.isNativeUIEnabled {
            installNativeShell(in: container)
        }
    }

    // MARK: - Native interface

    public var isNativeBrowseVisible: Bool {
        guard let shell = nativeShell, !shell.isHidden else { return false }
        return shell.isBrowseVisible && (webView?.isHidden != false)
    }

    public var isLocalPlayerVisible: Bool {
        guard let shell = nativeShell, !shell.isHidden else { return false }
        return shell.isLocalPlayerVisible && (webView?.isHidden != false)
    }

    public func ensureInitialFocus() {
        guard let win = window else { return }
        if let shell = nativeShell, !shell.isHidden {
            if shell.isSearchFieldFocused { return }
            if let wv = webView, !wv.isHidden {
                win.makeFirstResponder(wv)
            } else if win.firstResponder == nil || win.firstResponder === win {
                win.makeFirstResponder(shell)
            }
        } else if let wv = webView, !wv.isHidden {
            win.makeFirstResponder(wv)
        }
    }

    private static func isYouTubeHome(_ url: URL?) -> Bool {
        guard let url, url.host?.contains("youtube.com") == true else { return false }
        return url.path.isEmpty || url.path == "/"
    }

    private func installNativeShell(in container: NSView) {
        let shell = NativeShellView()
        shell.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(shell, positioned: .below, relativeTo: headerBarView)
        let shellTop = shell.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
        self.nativeShellTopConstraint = shellTop
        NSLayoutConstraint.activate([
            shellTop,
            shell.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            shell.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            shell.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        shell.onOpenVideo = { [weak self] video in
            guard let url = video.watchURL else { return }
            self?.loadURL(url)
        }
        shell.onOpenWebURL = { [weak self] url in
            self?.loadURL(url)
        }
        shell.onOpenShorts = { [weak self] in self?.headerBarDidTapShorts() }
        shell.onAvatarTap = { [weak self] view in self?.showAccountMenu(from: view) }
        shell.onNavigationStateChange = { [weak self] in self?.refreshNavigationButtons() }
        shell.onWillNavigateNative = { [weak self] in
            guard let self else { return }
            self.pendingWebReveal = false
            self.pendingWebRevealTimeoutWorkItem?.cancel()
            self.pendingWebRevealTimeoutWorkItem = nil
            if self.webView?.isHidden == false && !self.isWebMiniplayerActive {
                if VideoPlayerCoordinator.shared.currentState.isPlaying {
                    self.enterWebMiniplayer()
                } else {
                    self.stopHiddenWebPlayer()
                }
                self.lastVisitedURL = URL(string: "https://www.youtube.com")
                self.refreshNavigationButtons()
            }
            shell.setBrowseVisible(true)
        }
        shell.onWillOpenLocalPlayer = { [weak self] in
            self?.stopHiddenWebPlayer()
        }

        nativeShell = shell
        refreshNavigationButtons()
    }

    /// Stops any playing video/Shorts audio and hides the web player.
    /// Schedules WebContent process teardown after `webViewIdleTeardownDelay` if the user stays on Native Home.
    private func stopHiddenWebPlayer() {
        HoverPreviewManager.shared.stopImmediately()
        isWebMiniplayerActive = false
        miniplayerOverlayView?.isHidden = true
        VideoPlayerCoordinator.shared.pause()
        if let wv = webView {
            wv.evaluateJavaScript("document.documentElement.classList.remove('mooziac-mini-embed'); document.querySelectorAll('video, audio').forEach(function(m){ try { m.pause(); m.muted = true; } catch(e){} });", completionHandler: nil)
            wv.stopLoading()
            wv.isHidden = true
            wv.alphaValue = 1.0
            wv.load(URLRequest(url: URL(string: "about:blank")!))
        }
        webViewIdleTeardownWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.webView?.isHidden == true else { return }
            self.teardownWebView()
        }
        webViewIdleTeardownWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.webViewIdleTeardownDelay, execute: item)
    }

    /// Ensures `nativeShell.topAnchor` stays anchored cleanly when switching back to Home/miniplayer
    /// whether the window is currently in macOS fullscreen or windowed mode.
    private func syncNativeShellTopConstraint() {
        guard let container = containerView, let shell = nativeShell else { return }
        let isFullscreen = window?.styleMask.contains(.fullScreen) == true
        nativeShellTopConstraint?.isActive = false
        nativeShellTopConstraint = (isFullscreen || isEmbeddedInHub)
            ? shell.topAnchor.constraint(equalTo: container.topAnchor)
            : shell.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
        nativeShellTopConstraint?.isActive = true
    }

    /// Drops the currently playing web video into a floating bottom-right miniplayer over Native Browse.
    public func minimizePlayingVideoToMiniplayer() {
        guard let shell = nativeShell else { return }
        if isPlayerFullscreen { handleBridgeFullscreenRequest(wantsFullscreen: false) }
        syncNativeShellTopConstraint()
        enterWebMiniplayer()
        lastVisitedURL = URL(string: "https://www.youtube.com")
        shell.isHidden = false
        shell.alphaValue = 1.0
        shell.setBrowseVisible(true)
        shell.activate()
        refreshNavigationButtons()
    }

    private func enterWebMiniplayer() {
        guard let container = containerView, let shell = nativeShell, let wv = webView else { return }
        pendingWebReveal = false
        pendingWebRevealTimeoutWorkItem?.cancel()
        pendingWebRevealTimeoutWorkItem = nil
        webViewIdleTeardownWorkItem?.cancel()
        webViewIdleTeardownWorkItem = nil
        if isPlayerFullscreen { handleBridgeFullscreenRequest(wantsFullscreen: false) }

        isWebMiniplayerActive = true
        wv.isHidden = false
        wv.alphaValue = 1.0
        wv.wantsLayer = true
        wv.layer?.cornerRadius = 14
        wv.layer?.masksToBounds = true
        wv.layer?.borderWidth = 1.0
        wv.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        container.addSubview(wv, positioned: .above, relativeTo: shell)

        NSLayoutConstraint.deactivate(webViewConstraints)
        webViewTopConstraint?.isActive = false
        let anchorView = shell.contentArea
        let w = wv.widthAnchor.constraint(equalToConstant: 360)
        let h = wv.heightAnchor.constraint(equalToConstant: 202.5)
        let trailing = wv.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor, constant: -16)
        let bottom = wv.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor, constant: -16)
        self.webViewTopConstraint = nil
        self.webViewConstraints = [w, h, trailing, bottom]
        NSLayoutConstraint.activate(self.webViewConstraints)

        ensureMiniplayerOverlay(in: container, anchoredTo: wv)
        miniplayerOverlayView?.isHidden = false
        wv.evaluateJavaScript("document.documentElement.classList.add('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
        container.layoutSubtreeIfNeeded()
        refreshNavigationButtons()
    }

    private func ensureMiniplayerOverlay(in container: NSView, anchoredTo wv: YouTubeWebView) {
        if let existing = miniplayerOverlayView {
            container.addSubview(existing, positioned: .above, relativeTo: wv)
            NSLayoutConstraint.deactivate(miniplayerOverlayConstraints)
            miniplayerOverlayConstraints = [
                existing.topAnchor.constraint(equalTo: wv.topAnchor, constant: 8),
                existing.trailingAnchor.constraint(equalTo: wv.trailingAnchor, constant: -8)
            ]
            NSLayoutConstraint.activate(miniplayerOverlayConstraints)
            return
        }

        let pill = NSView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor(white: 0.06, alpha: 0.78).cgColor
        pill.layer?.cornerRadius = 12
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor

        let playPauseBtn = NSButton()
        playPauseBtn.translatesAutoresizingMaskIntoConstraints = false
        playPauseBtn.bezelStyle = .inline
        playPauseBtn.isBordered = false
        let isPlayingNow = VideoPlayerCoordinator.shared.currentState.isPlaying
        playPauseBtn.image = NSImage(systemSymbolName: isPlayingNow ? "pause.fill" : "play.fill", accessibilityDescription: "Play / Pause")
        playPauseBtn.contentTintColor = .white
        playPauseBtn.toolTip = "Play / Pause"
        playPauseBtn.target = self
        playPauseBtn.action = #selector(toggleMiniplayerPlayPause)
        self.miniplayerPlayPauseButton = playPauseBtn

        let expandBtn = NSButton()
        expandBtn.translatesAutoresizingMaskIntoConstraints = false
        expandBtn.bezelStyle = .inline
        expandBtn.isBordered = false
        expandBtn.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Expand Player")
        expandBtn.contentTintColor = .white
        expandBtn.toolTip = "Return to Full Player"
        expandBtn.target = self
        expandBtn.action = #selector(expandMiniplayerTapped)

        let closeBtn = NSButton()
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.bezelStyle = .inline
        closeBtn.isBordered = false
        closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Miniplayer")
        closeBtn.contentTintColor = .white
        closeBtn.toolTip = "Close Miniplayer"
        closeBtn.target = self
        closeBtn.action = #selector(closeMiniplayerTapped)

        pill.addSubview(playPauseBtn)
        pill.addSubview(expandBtn)
        pill.addSubview(closeBtn)
        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 26),
            playPauseBtn.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
            playPauseBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            playPauseBtn.widthAnchor.constraint(equalToConstant: 16),
            playPauseBtn.heightAnchor.constraint(equalToConstant: 16),
            expandBtn.leadingAnchor.constraint(equalTo: playPauseBtn.trailingAnchor, constant: 9),
            expandBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            expandBtn.widthAnchor.constraint(equalToConstant: 16),
            expandBtn.heightAnchor.constraint(equalToConstant: 16),
            closeBtn.leadingAnchor.constraint(equalTo: expandBtn.trailingAnchor, constant: 9),
            closeBtn.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
            closeBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 16),
            closeBtn.heightAnchor.constraint(equalToConstant: 16)
        ])

        container.addSubview(pill, positioned: .above, relativeTo: wv)
        miniplayerOverlayConstraints = [
            pill.topAnchor.constraint(equalTo: wv.topAnchor, constant: 8),
            pill.trailingAnchor.constraint(equalTo: wv.trailingAnchor, constant: -8)
        ]
        NSLayoutConstraint.activate(miniplayerOverlayConstraints)
        self.miniplayerOverlayView = pill
    }

    @objc private func toggleMiniplayerPlayPause() {
        VideoPlayerCoordinator.shared.togglePlayPause()
    }

    @objc private func expandMiniplayerTapped() {
        revealWebView()
    }

    @objc private func closeMiniplayerTapped() {
        stopHiddenWebPlayer()
        refreshNavigationButtons()
    }

    /// Back to the native Home/search screen (pauses whatever was playing).
    private func showNativeBrowse() {
        guard let shell = nativeShell else { return }
        pendingWebReveal = false
        shell.setLoadingIndicator(false)
        if isPlayerFullscreen { handleBridgeFullscreenRequest(wantsFullscreen: false) }
        stopHiddenWebPlayer()
        syncNativeShellTopConstraint()
        lastVisitedURL = URL(string: "https://www.youtube.com")
        shell.isHidden = false
        shell.alphaValue = 1.0
        shell.setBrowseVisible(true)
        shell.activate()
        refreshNavigationButtons()
    }

    /// Switch from the native screen to the web player (watching, Shorts, sign-in).
    private func revealWebView() {
        // Ensure music playback pauses when watching a YouTube video.
        BridgePlayerEngine.shared.pausePlayback()
        NativeAudioPlayer.shared.pause()
        NowPlayingManager.shared.pause()
        NowPlayingManager.shared.applyOptimisticPlayState(false)
        HoverPreviewManager.shared.stopImmediately()
        pendingWebRevealTimeoutWorkItem?.cancel()
        pendingWebRevealTimeoutWorkItem = nil
        webViewIdleTeardownWorkItem?.cancel()
        webViewIdleTeardownWorkItem = nil
        guard let shell = nativeShell else { return }
        shell.closeLocalPlayer()
        shell.setLoadingIndicator(false)
        shell.isHidden = false
        shell.setBrowseVisible(false)
        if let wv = webView, (wv.isHidden || isWebMiniplayerActive) {
            if let theme = hostTheme {
                wv.applyHostTheme(theme)
            } else {
                wv.applyHostTheme(isLight: hostIsLight, accent: hostAccent)
            }
            let wasMini = isWebMiniplayerActive
            isWebMiniplayerActive = false
            miniplayerOverlayView?.isHidden = true
            wv.layer?.borderWidth = 0
            wv.layer?.borderColor = nil
            let isWindowFullscreen = window?.styleMask.contains(.fullScreen) == true
            if wasMini {
                let shouldStayPaused = !VideoPlayerCoordinator.shared.currentState.isPlaying
                wv.evaluateJavaScript("""
                (function() {
                    var stayPaused = \(shouldStayPaused ? "true" : "false") || window.__mooziacUserPaused === true;
                    document.documentElement.classList.remove('mooziac-mini-embed');
                    window.dispatchEvent(new Event('resize'));
                    if (stayPaused) {
                        var keepPaused = function() {
                            var v = document.querySelector('#movie_player video') || document.querySelector('video');
                            var p = document.getElementById('movie_player');
                            if (v && !v.paused) { try { v.pause(); } catch(e) {} }
                            if (p && typeof p.pauseVideo === 'function') { try { p.pauseVideo(); } catch(e) {} }
                        };
                        keepPaused();
                        setTimeout(keepPaused, 120);
                        setTimeout(keepPaused, 320);
                    }
                })();
                """, completionHandler: nil)
                updateFullscreenLayout(isFullscreen: isWindowFullscreen)
            } else {
                sessionBackBase = wv.url == nil ? 0 : wv.backForwardList.backList.count + 1
                wv.alphaValue = 0.0
                wv.isHidden = false
                updateFullscreenLayout(isFullscreen: isWindowFullscreen)
                wv.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak wv] in
                    wv?.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
                }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    wv.animator().alphaValue = 1.0
                }
            }
        } else {
            updateFullscreenLayout(isFullscreen: window?.styleMask.contains(.fullScreen) == true)
        }
        refreshNavigationButtons()
        if let wv = webView, !wv.isHidden, shell.isSearchFieldFocused != true {
            let hostWin = isEmbeddedInHub ? LiquidGlassDockWindowController.shared.window : window
            hostWin?.makeFirstResponder(wv)
        }
    }

    /// Steps back cleanly inside embedded YouTube (watch page → browse → history).
    /// Returns `true` if navigation was handled inside YouTube, `false` if already at root.
    @discardableResult
    public func navigateBackInEmbed() -> Bool {
        if let wv = webView, !wv.isHidden, !isWebMiniplayerActive {
            if wv.canGoBack, wv.backForwardList.backList.count > sessionBackBase {
                wv.goBack()
            } else if wv.url?.path == "/watch" || VideoPlayerCoordinator.shared.currentState.isPlaying {
                // Match native YouTube: drop the video into the floating bottom-right miniplayer instead of killing playback.
                minimizePlayingVideoToMiniplayer()
            } else {
                showNativeBrowse()
            }
            refreshNavigationButtons()
            return true
        }
        if let shell = nativeShell {
            if shell.isLocalPlayerVisible {
                shell.closeLocalPlayer()
                refreshNavigationButtons()
                return true
            }
            if shell.canGoBack {
                shell.goBack()
                refreshNavigationButtons()
                return true
            }
        }
        return false
    }

    private func refreshNavigationButtons() {
        if let shell = nativeShell, (webView?.isHidden != false || isWebMiniplayerActive) {
            headerBarView.updateNavigationState(canGoBack: shell.canGoBack || shell.isLocalPlayerVisible, canGoForward: false)
            return
        }
        let webVisible = webView?.isHidden == false && !isWebMiniplayerActive
        let back = (webView?.canGoBack ?? false) || (nativeShell != nil && webVisible)
        headerBarView.updateNavigationState(canGoBack: back, canGoForward: webView?.canGoForward ?? false)
    }

    private func showAccountMenu(from view: NSView) {
        let menu = NSMenu()
        let item: NSMenuItem
        if isUserSignedIn {
            item = menu.addItem(withTitle: "Sign out of YouTube", action: #selector(didSelectSignOut), keyEquivalent: "")
        } else {
            item = menu.addItem(withTitle: "Sign in to YouTube", action: #selector(didSelectSignIn), keyEquivalent: "")
        }
        item.target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @discardableResult
    public func ensureWebView() -> YouTubeWebView {
        if let existing = self.webView {
            return existing
        }

        let wv = YouTubeWebView(frame: .zero, bridge: playerBridge)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.navigationDelegate = self
        self.webView = wv

        if let container = self.containerView {
            if let shell = nativeShell {
                container.addSubview(wv, positioned: .above, relativeTo: shell)
            } else {
                container.addSubview(wv)
                if fullscreenTitlebarAccessory == nil {
                    container.addSubview(headerBarView, positioned: .above, relativeTo: wv)
                }
            }
            headerBarView.wantsLayer = true
            headerBarView.layer?.zPosition = 1000

            let anchorView: NSView = nativeShell?.contentArea ?? container
            let topConstraint: NSLayoutConstraint
            if nativeShell != nil {
                topConstraint = wv.topAnchor.constraint(equalTo: anchorView.topAnchor)
            } else if fullscreenTitlebarAccessory != nil {
                topConstraint = wv.topAnchor.constraint(equalTo: container.topAnchor)
            } else {
                topConstraint = wv.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
            }
            self.webViewTopConstraint = topConstraint
            if nativeShell != nil {
                wv.wantsLayer = true
                wv.layer?.cornerRadius = 22
                wv.layer?.masksToBounds = true
            }

            let constraints = [
                topConstraint,
                wv.leadingAnchor.constraint(equalTo: anchorView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor)
            ]
            self.webViewConstraints = constraints
            NSLayoutConstraint.activate(constraints)
        }

        VideoPlayerCoordinator.shared.webView = wv
        setupNavigationObservers()

        let targetURL = lastVisitedURL ?? URL(string: "https://www.youtube.com")!
        if let shell = nativeShell, Self.isYouTubeHome(targetURL) {
            // Native mode: the feed is drawn by the native UI, the web view only plays videos.
            wv.isHidden = true
            shell.isHidden = false
            shell.activate()
            checkAuthenticationStatus()
            refreshNavigationButtons()
        } else {
            wv.isHidden = false
            nativeShell?.isHidden = true
            wv.load(URLRequest(url: targetURL))
            refreshNavigationButtons()
        }
        return wv
    }

    public func teardownWebView() {
        guard let wv = self.webView else { return }

        // 1. Capture current URL to restore when user returns to YouTube
        if let currentURL = wv.url, currentURL.host?.contains("youtube.com") == true {
            lastVisitedURL = currentURL
        }
        // Native mode always reopens on the native Home screen
        if nativeShell != nil {
            lastVisitedURL = URL(string: "https://www.youtube.com")
        }
        urlObserver?.invalidate()
        urlObserver = nil

        // 2. Identify the specific WebContent PID for this web view so we can guarantee termination
        let pidNum = wv.value(forKey: "_webProcessIdentifier") as? NSNumber
        let webPID = pidNum?.int32Value ?? 0

        canGoBackObserver?.invalidate()
        canGoBackObserver = nil
        canGoForwardObserver?.invalidate()
        canGoForwardObserver = nil

        headerBarView.updateNavigationState(canGoBack: false, canGoForward: false)

        if #available(macOS 15.4, *) {
            WebExtensionManager.shared.detachWebView()
        }

        if #available(macOS 12.0, *) {
            wv.pauseAllMediaPlayback()
        }
        wv.stopLoading()

        VideoPlayerCoordinator.shared.webView = nil

        NSLayoutConstraint.deactivate(webViewConstraints)
        webViewConstraints.removeAll()
        wv.removeFromSuperview()

        // 3. Close media presentations and instruct WebKit to terminate the WebContent process
        if wv.responds(to: NSSelectorFromString("_closeAllMediaPresentations")) {
            wv.perform(NSSelectorFromString("_closeAllMediaPresentations"))
        }
        if wv.responds(to: NSSelectorFromString("_killWebContentProcess")) {
            wv.perform(NSSelectorFromString("_killWebContentProcess"))
        }
        if wv.responds(to: NSSelectorFromString("_close")) {
            wv.perform(NSSelectorFromString("_close"))
        }

        // 4. If the WebContent PID is still alive, send SIGKILL to ensure it disappears from Task Manager
        if webPID > 0 {
            kill(webPID, SIGKILL)
        }

        self.webView = nil
    }

    private func setupCoordinator() {
        playerBridge.delegate = VideoPlayerCoordinator.shared
        VideoPlayerCoordinator.shared.webView = webView
    }

    private func setupNavigationObservers() {
        guard let wv = self.webView else { return }
        canGoBackObserver = wv.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshNavigationButtons() }
        }

        canGoForwardObserver = wv.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshNavigationButtons() }
        }

        // If the web page ends up on the YouTube home page (logo click, sign-in redirect),
        // show the native Home instead.
        urlObserver = wv.observe(\.url, options: [.new]) { [weak self] webView, _ in
            DispatchQueue.main.async {
                guard let self, self.nativeShell != nil, !webView.isHidden, !self.isWebMiniplayerActive,
                      Self.isYouTubeHome(webView.url) else { return }
                if VideoPlayerCoordinator.shared.currentState.isPlaying {
                    return
                }
                self.showNativeBrowse()
            }
        }
    }

    private func setupKeyboardShortcuts() {
        KeyboardShortcutHandler.shared.startMonitoring()
    }

    // MARK: - Navigation & Refresh Actions
    @objc public func reload() {
        if let shell = nativeShell, webView?.isHidden != false {
            shell.reloadCurrent()
            return
        }
        webView?.reload()
    }

    public func loadURL(_ url: URL) {
        lastVisitedURL = url
        if nativeShell != nil, Self.isYouTubeHome(url) {
            _ = ensureWebView()
            showNativeBrowse()
            return
        }
        webViewIdleTeardownWorkItem?.cancel()
        webViewIdleTeardownWorkItem = nil
        let wv = ensureWebView()
        if let shell = nativeShell, webView?.isHidden != false {
            pendingWebReveal = true
            wv.isHidden = true
            shell.setLoadingIndicator(true)
            pendingWebRevealTimeoutWorkItem?.cancel()
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.pendingWebReveal else { return }
                self.pendingWebReveal = false
                self.revealWebView()
            }
            pendingWebRevealTimeoutWorkItem = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: timeout)
        } else {
            revealWebView()
        }
        if url.isFileURL {
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            wv.load(URLRequest(url: url))
        }
    }

    @objc public func reconfigureAndReload() {
        guard let webView = self.webView else { return }
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.removeAllContentRuleLists()

        // Same installer as the first load, so nothing gets lost or swapped on reconfigure
        YouTubeWebView.installUserScripts(into: ucc)

        webView.reload()
    }

    @objc public func goBack() {
        if let shell = nativeShell, (webView?.isHidden != false || isWebMiniplayerActive) {
            if shell.isLocalPlayerVisible {
                shell.closeLocalPlayer()
            } else {
                shell.goBack()
            }
            return
        }
        if nativeShell != nil {
            // Web player in native mode: step back inside this viewing session, then return to the native screen
            // (dropping into miniplayer if a video is actively playing).
            if let wv = webView, wv.backForwardList.backList.count > sessionBackBase {
                wv.goBack()
            } else if VideoPlayerCoordinator.shared.currentState.isPlaying {
                minimizePlayingVideoToMiniplayer()
            } else {
                showNativeBrowse()
            }
            return
        }
        guard let wv = self.webView else { return }
        wv.evaluateJavaScript("window.__mooziacMinimizeToMiniplayer ? window.__mooziacMinimizeToMiniplayer() : false;") { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let self = self, let currentWv = self.webView else { return }
                if let handled = result as? Bool, handled { return }
                if currentWv.canGoBack { currentWv.goBack() }
            }
        }
    }

    @objc public func goForward() {
        if let wv = webView, wv.canGoForward { wv.goForward() }
    }

    @objc public func togglePiP() {
        VideoPlayerCoordinator.shared.togglePictureInPicture()
    }

    public func focusSearch() {
        if let shell = nativeShell, !shell.isHidden {
            shell.focusSearch()
            return
        }
        guard let wv = self.webView else { return }
        let script = """
        (function() {
            var searchInput = document.querySelector('input#search') || document.querySelector('input[name="search_query"]');
            if (searchInput) {
                searchInput.focus();
                searchInput.select();
            }
        })();
        """
        wv.evaluateJavaScript(script, completionHandler: nil)
    }

    public func updatePlaybackState(_ state: VideoPlaybackState) {
        headerBarView.updatePlaybackState(state)
        if let btn = miniplayerPlayPauseButton {
            btn.image = NSImage(
                systemSymbolName: state.isPlaying ? "pause.fill" : "play.fill",
                accessibilityDescription: "Play / Pause"
            )
        }

        if state.isPictureInPicture {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.applyPiPSpacesBehavior()
            }
        } else if wasInPictureInPicture {
            NSApp.presentationOptions = []
            restoreWindowFromMinimizeOrHidden()
        }
        wasInPictureInPicture = state.isPictureInPicture

        // NOTE: Do NOT touch the header bar's height/hidden/alpha here.
        // In fullscreen its visibility is fully controlled by the hover logic
        // (showOverlayHeaderBar / scheduleHeaderBarHide). Playback state updates
        // fire constantly and used to collapse the bar to 0pt height and re-hide it.
    }

    // MARK: - Theme Management
    public func applyTheme(_ theme: PlayerTheme = .liquidFluid, ambientColor: NSColor? = nil) {
        if isEmbeddedInHub {
            visualEffectBackdrop.isHidden = true
            visualEffectBackdrop.state = .inactive
            containerView?.layer?.backgroundColor = NSColor.clear.cgColor
            nativeShell?.layer?.backgroundColor = NSColor.clear.cgColor
            webView?.reapplyHostTheme()
            return
        }
        guard let window = self.window else { return }

        visualEffectBackdrop.isHidden = true
        visualEffectBackdrop.state = .inactive
        window.isOpaque = true
        let darkBg = NSColor(red: 0.105, green: 0.082, blue: 0.220, alpha: 1.0)
        window.backgroundColor = darkBg
        containerView?.layer?.backgroundColor = darkBg.cgColor
        containerView?.layer?.drawsAsynchronously = true

        headerBarView.applyTheme(.liquidFluid)
        webView?.applyThemeUnderPage(.liquidFluid)
    }

    public func updateBestPart(time: Double, formattedTime: String, heatmapMarkers: [(time: Double, intensity: Double)] = []) {
        latestBestPartTime = time > 0 ? time : nil
        if !heatmapMarkers.isEmpty {
            latestHeatmapMarkers = heatmapMarkers
        }
        headerBarView.updateBestPart(time: time, formattedTime: formattedTime)
    }

    public func updateSponsorSegments(_ segments: [(start: Double, end: Double, category: String)]) {
        latestSponsorSegments = segments
    }

    public func resetBestPart() {
        latestBestPartTime = nil
        latestHeatmapMarkers = []
        latestSponsorSegments = []
        headerBarView.resetBestPart()
    }

    public func activeLocalTrimContext() -> ActiveTrimContext? {
        return nativeShell?.activeLocalTrimContext()
    }

    public func localVideoCurrentTime() -> Double {
        return nativeShell?.localPlayerCurrentTime() ?? 0.0
    }

    public func setLocalPlayerTrimmerPaused(_ paused: Bool) {
        nativeShell?.setLocalPlayerTrimmerPaused(paused)
    }

    public func toggleVideoTrimmerOverlay(forceShow: Bool? = nil) {
        guard let container = containerView else { return }
        if let existing = videoTrimmerOverlay, !existing.isHidden, forceShow != true {
            existing.deactivate()
            existing.isHidden = true
            return
        }
        guard let ctx = SmartTrimmerCoordinator.shared.currentYouTubeContext() else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Play a video first to open Smart Trimmer")
            return
        }

        let overlay: VideoTrimmerOverlayView
        if let existing = videoTrimmerOverlay {
            overlay = existing
        } else {
            overlay = VideoTrimmerOverlayView()
            overlay.translatesAutoresizingMaskIntoConstraints = false
            overlay.isHidden = true
            overlay.onClose = { [weak self] in
                self?.videoTrimmerOverlay?.isHidden = true
            }
            overlay.onSeek = { [weak self] seconds in
                if self?.isLocalPlayerVisible == true {
                    self?.nativeShell?.seekLocalPlayer(to: seconds)
                } else {
                    VideoPlayerCoordinator.shared.seekTo(seconds: seconds)
                }
            }
            container.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
                overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
                overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -68)
            ])
            self.videoTrimmerOverlay = overlay
        }

        overlay.attachCropOverlay(to: container)
        overlay.isHidden = false
        overlay.activate(
            with: ctx,
            heatmapMarkers: latestHeatmapMarkers,
            sponsorSegments: latestSponsorSegments,
            bestPartTime: latestBestPartTime
        )
        restoreWindowFromMinimizeOrHidden()
    }

    // MARK: - MooziacHeaderBarDelegate
    public func headerBarDidTapClose() {
        closeYouTubeAndReturnToMooziac()
    }

    var embeddedNativeShell: NativeShellView? { nativeShell }
    public var isEmbedded: Bool { isEmbeddedInHub }
    private var isEmbeddedInHub = false
    private var hostIsLight = false
    private var hostAccent: NSColor = .controlAccentColor
    private var hostTheme: YouTubeHostTheme?

    /// Syncs both the native YouTube browse UI and the live watch-page WKWebView to Mooziac's exact GlassPalette theme.
    public func applyHostTheme(_ theme: YouTubeHostTheme) {
        hostTheme = theme
        hostIsLight = theme.isLight
        hostAccent = theme.accent
        nativeShell?.applyHostTheme(
            isLight: theme.isLight,
            accent: theme.accent,
            glassFill: theme.glassFill,
            glassStrongFill: theme.glassStrongFill,
            glassBorder: theme.glassBorder,
            textPrimary: theme.textPrimary,
            textSecondary: theme.textSecondary
        )
        webView?.applyHostTheme(theme)
    }

    public func applyHostTheme(isLight: Bool, accent: NSColor) {
        hostIsLight = isLight
        hostAccent = accent
        nativeShell?.applyHostTheme(isLight: isLight, accent: accent)
        webView?.applyHostTheme(isLight: isLight, accent: accent)
    }

    public var hasActivePlayingVideo: Bool {
        guard let wv = webView, !wv.isHidden else { return false }
        return VideoPlayerCoordinator.shared.currentState.isPlaying || wv.url?.path == "/watch"
    }
    public private(set) var isPiPPoppedOutForHub = false

    /// Keeps the YouTube WebView alive and floats the active video in macOS PiP while the user visits Settings.
    public func popOutPiPForHubNavigation() {
        guard let wv = webView, !wv.isHidden else { return }
        // Clear corner-miniplayer state so returning from PiP lands cleanly in the full inline player.
        isWebMiniplayerActive = false
        miniplayerOverlayView?.isHidden = true
        wv.layer?.borderWidth = 0
        wv.layer?.borderColor = nil
        isPiPPoppedOutForHub = true
        let js = """
        (function() {
            document.documentElement.classList.remove('mooziac-mini-embed');
            var v = document.querySelector('#movie_player video') || document.querySelector('video');
            if (v && v.webkitSetPresentationMode && v.webkitPresentationMode !== 'picture-in-picture') {
                try { v.webkitSetPresentationMode('picture-in-picture'); } catch(e) {}
            } else if (v && !document.pictureInPictureElement && typeof v.requestPictureInPicture === 'function') {
                try { v.requestPictureInPicture(); } catch(e) {}
            }
        })();
        """
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Returns a PiP-popped (or manually PiP'd) YouTube video right back inline inside the hub window.
    public func popInPiPForYouTube() {
        guard let wv = webView else {
            isPiPPoppedOutForHub = false
            return
        }
        isPiPPoppedOutForHub = false
        isWebMiniplayerActive = false
        miniplayerOverlayView?.isHidden = true
        wv.layer?.borderWidth = 0
        wv.layer?.borderColor = nil
        let shouldStayPaused = !VideoPlayerCoordinator.shared.currentState.isPlaying
        let js = """
        (function() {
            document.documentElement.classList.remove('mooziac-mini-embed');
            var v = document.querySelector('#movie_player video') || document.querySelector('video');
            var stayPaused = \(shouldStayPaused ? "true" : "false") || window.__mooziacUserPaused === true || (v && v.paused);
            if (v && v.webkitSetPresentationMode && v.webkitPresentationMode === 'picture-in-picture') {
                try { v.webkitSetPresentationMode('inline'); } catch(e) {}
            }
            if (document.pictureInPictureElement && typeof document.exitPictureInPicture === 'function') {
                try { document.exitPictureInPicture(); } catch(e) {}
            }
            window.dispatchEvent(new Event('resize'));
            if (stayPaused) {
                var keepPaused = function() {
                    var vv = document.querySelector('#movie_player video') || document.querySelector('video');
                    var pp = document.getElementById('movie_player');
                    if (vv && !vv.paused) { try { vv.pause(); } catch(e) {} }
                    if (pp && typeof pp.pauseVideo === 'function') { try { pp.pauseVideo(); } catch(e) {} }
                };
                keepPaused();
                setTimeout(keepPaused, 120);
                setTimeout(keepPaused, 320);
            }
        })();
        """
        wv.evaluateJavaScript(js, completionHandler: nil)
        wv.isHidden = false
        wv.alphaValue = 1.0
        updateFullscreenLayout(isFullscreen: false)
        revealWebView()
    }

    /// Mounts YouTube's full live container (native feed, video player, AdBlock, SponsorBlock,
    /// Downloads, Trimmer) directly inside the Liquid Glass hub window instead of a separate window.
    @discardableResult
    public func embedInto(host: NSView) -> Bool {
        guard let container = containerView else { return false }
        isEmbeddedInHub = true
        Self.isWindowVisible = true
        window?.isOpaque = false
        window?.backgroundColor = .clear
        window?.orderOut(nil)
        headerBarView.isHidden = true
        visualEffectBackdrop.isHidden = true
        visualEffectBackdrop.state = .inactive
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.wantsLayer = true
        if let shell = nativeShell {
            shell.isHidden = false
            shell.alphaValue = 1.0
            shell.layer?.backgroundColor = NSColor.clear.cgColor
            shell.setEmbeddedMode(true)
            nativeShellTopConstraint?.isActive = false
            nativeShellTopConstraint = shell.topAnchor.constraint(equalTo: container.topAnchor)
            nativeShellTopConstraint?.isActive = true
        }
        container.removeFromSuperview()
        container.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: host.topAnchor),
            container.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        if let shell = nativeShell {
            // Never show a blank/black container when returning to YouTube without an active web video.
            if !isPiPPoppedOutForHub && (webView == nil || webView?.isHidden == true) {
                shell.setBrowseVisible(true)
            }
            shell.activate()
        }
        return true
    }

    public func detachFromEmbed() {
        guard isEmbeddedInHub else { return }
        isPiPPoppedOutForHub = false
        isWebMiniplayerActive = false
        miniplayerOverlayView?.isHidden = true
        if let wv = webView {
            wv.evaluateJavaScript("""
            (function() {
                document.documentElement.classList.remove('mooziac-mini-embed');
                var v = document.querySelector('#movie_player video') || document.querySelector('video');
                if (v && v.webkitSetPresentationMode && v.webkitPresentationMode === 'picture-in-picture') {
                    try { v.webkitSetPresentationMode('inline'); } catch(e) {}
                }
                if (document.pictureInPictureElement && typeof document.exitPictureInPicture === 'function') {
                    try { document.exitPictureInPicture(); } catch(e) {}
                }
            })();
            """, completionHandler: nil)
        }
        stopHiddenWebPlayer()
        teardownWebView()
        nativeShell?.isHidden = false
        nativeShell?.setBrowseVisible(true)
        HoverPreviewManager.shared.teardown()
        Self.isWindowVisible = false
    }

    public override func showWindow(_ sender: Any?) {
        if isEmbeddedInHub {
            Self.isWindowVisible = true
            LiquidGlassDockWindowController.shared.focusHubWindow()
            if let shell = nativeShell, !shell.isHidden { shell.activate() }
            return
        }
        Self.isWindowVisible = true
        window?.alphaValue = 1.0
        window?.ignoresMouseEvents = false
        super.showWindow(sender)
        if let shell = nativeShell, !shell.isHidden { shell.activate() }
    }

    public func closeYouTubeAndReturnToMooziac() {
        // Stop playback right away so nothing keeps playing while the window animates out
        VideoPlayerCoordinator.shared.pause()

        // Never hide a window that is still in a full-screen Space (that can leave a black screen).
        // Leave full screen first; the real close happens when the transition has finished.
        if isTransitioningFullScreen {
            pendingCloseAfterFullScreenExit = true
            return
        }
        if let win = window, win.styleMask.contains(.fullScreen) {
            pendingCloseAfterFullScreenExit = true
            win.toggleFullScreen(nil)
            return
        }
        finishClosingYouTube()
    }

    private func finishClosingYouTube() {
        pendingCloseAfterFullScreenExit = false
        pendingMinimizeAfterFullScreenExit = false
        Self.isWindowVisible = false
        KeyboardShortcutHandler.shared.stopMonitoring()
        nativeShell?.hideSearchSuggestions()
        VideoPlayerCoordinator.shared.pause()
        HoverPreviewManager.shared.teardown()
        if nativeShell != nil {
            // Keep the (blank, silent) web view and InnerTubeClient warm so the next open is fast.
            // Both tear down automatically after their idle timeouts.
            stopHiddenWebPlayer()
        } else {
            teardownWebView()
            InnerTubeClient.shared.shutdown()
        }
        isPlayerFullscreen = false
        wasWindowAlreadyInFullScreenBeforePlayer = false
        NSApp.presentationOptions = []
        window?.alphaValue = 1.0
        window?.ignoresMouseEvents = false
        window?.orderOut(nil)
        StatusItemManager.shared?.resumeMooziacFromYouTube()
    }

    public func headerBarDidTapQuit() {
        closeYouTubeAndReturnToMooziac()
    }

    public func headerBarDidTapMinimize() {
        performMinimize()
    }

    public func headerBarDidTapFullscreen() {
        toggleWindowFullscreen()
    }

    public func toggleWindowFullscreen() {
        if isEmbeddedInHub {
            setPlayerFullscreen(!isPlayerFullscreen)
            return
        }
        guard let win = window, !isTransitioningFullScreen else { return }
        if isPlayerFullscreen {
            // If the window only went full screen because of the player, leaving player mode
            // already leaves full screen. Toggling again would flip it straight back.
            let windowExitsWithPlayer = !wasWindowAlreadyInFullScreenBeforePlayer
            setPlayerFullscreen(false)
            if windowExitsWithPlayer { return }
        }
        wasWindowAlreadyInFullScreenBeforePlayer = false
        if !win.styleMask.contains(.fullScreen) {
            NSApp.setActivationPolicy(.regular)
        }
        win.collectionBehavior = [.fullScreenPrimary]
        win.toggleFullScreen(nil)
    }

    public func setPlayerFullscreen(_ enabled: Bool) {
        if isEmbeddedInHub {
            isPlayerFullscreen = enabled
            LiquidGlassDockWindowController.shared.setEmbeddedVideoFullscreen(enabled)
            updateFullscreenLayout(isFullscreen: enabled)
            webView?.needsLayout = true
            webView?.layoutSubtreeIfNeeded()
            webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(enabled));", completionHandler: nil)
            if let hostWin = LiquidGlassDockWindowController.shared.window {
                hostWin.contentView?.layoutSubtreeIfNeeded()
                if enabled {
                    if !hostWin.styleMask.contains(.fullScreen) {
                        wasWindowAlreadyInFullScreenBeforePlayer = false
                        NSApp.setActivationPolicy(.regular)
                        hostWin.toggleFullScreen(nil)
                    } else {
                        wasWindowAlreadyInFullScreenBeforePlayer = true
                    }
                } else if !wasWindowAlreadyInFullScreenBeforePlayer, hostWin.styleMask.contains(.fullScreen) {
                    hostWin.toggleFullScreen(nil)
                }
            }
            return
        }
        isPlayerFullscreen = enabled
        updateFullscreenLayout(isFullscreen: window?.styleMask.contains(.fullScreen) == true)
        window?.contentView?.needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
        webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()
        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(enabled));", completionHandler: nil)

        // If player fullscreen is exiting and the window was NOT in window fullscreen before player expanded,
        // exit window fullscreen back to windowed mode:
        if !enabled && !wasWindowAlreadyInFullScreenBeforePlayer {
            if let win = window, win.styleMask.contains(.fullScreen) {
                win.toggleFullScreen(nil)
            }
        }
    }

    public func updateFullscreenLayout(isFullscreen: Bool) {
        guard let container = self.containerView else { return }
        stopFullscreenMouseMonitoring()

        // When embedded inside the Liquid Glass hub, never show the standalone window header bar
        // (close/minimize/fullscreen controls) or attach a titlebar accessory.
        if isEmbeddedInHub {
            headerBarHeightConstraint?.constant = 0
            headerBarTopConstraint?.constant = 0
            headerBarView.alphaValue = 0.0
            headerBarView.isHidden = true
            visualEffectBackdrop.isHidden = true
            visualEffectBackdrop.state = .inactive
            container.layer?.backgroundColor = NSColor.clear.cgColor
            if let shell = nativeShell {
                shell.setEmbeddedMode(true)
                shell.setLocalPlayerFullscreen(false)
                nativeShellTopConstraint?.isActive = false
                nativeShellTopConstraint = shell.topAnchor.constraint(equalTo: container.topAnchor)
                nativeShellTopConstraint?.isActive = true
            }
            guard let wv = self.webView else {
                container.layoutSubtreeIfNeeded()
                return
            }
            NSLayoutConstraint.deactivate(webViewConstraints)
            webViewTopConstraint?.isActive = false
            if isWebMiniplayerActive, let shell = nativeShell {
                shell.isHidden = false
                shell.setBrowseVisible(true)
                enterWebMiniplayer()
                container.layoutSubtreeIfNeeded()
                return
            }
            nativeShell?.isHidden = false
            let anchorView: NSView = isPlayerFullscreen ? container : (nativeShell?.contentArea ?? container)
            let topConstraint = wv.topAnchor.constraint(equalTo: anchorView.topAnchor)
            self.webViewTopConstraint = topConstraint
            wv.layer?.cornerRadius = isPlayerFullscreen ? 0 : 18
            let constraints = [
                topConstraint,
                wv.leadingAnchor.constraint(equalTo: anchorView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor)
            ]
            self.webViewConstraints = constraints
            NSLayoutConstraint.activate(constraints)
            container.layoutSubtreeIfNeeded()
            return
        }

        if isFullscreen {
            attachHeaderBarAsFullscreenTitlebarAccessory()
        } else {
            detachHeaderBarFromFullscreenTitlebarAccessory()
        }
        guard let wv = self.webView else {
            if let shell = nativeShell {
                nativeShellTopConstraint?.isActive = false
                nativeShellTopConstraint = isFullscreen
                    ? shell.topAnchor.constraint(equalTo: container.topAnchor)
                    : shell.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
                nativeShellTopConstraint?.isActive = true
                shell.setLocalPlayerFullscreen(isFullscreen && shell.isLocalPlayerVisible)
            }
            headerBarTopConstraint?.constant = 0
            headerBarView.alphaValue = 1.0
            headerBarView.isHidden = false
            container.layoutSubtreeIfNeeded()
            return
        }
        NSLog("[Mooziac FS] updateFullscreenLayout isFullscreen=\(isFullscreen)")
        NSLayoutConstraint.deactivate(webViewConstraints)
        webViewTopConstraint?.isActive = false
        if isFullscreen {
            nativeShell?.hideSearchSuggestions()
            if let shell = nativeShell, (wv.isHidden || isWebMiniplayerActive) {
                shell.isHidden = false
                nativeShellTopConstraint?.isActive = false
                nativeShellTopConstraint = shell.topAnchor.constraint(equalTo: container.topAnchor)
                nativeShellTopConstraint?.isActive = true
                shell.setLocalPlayerFullscreen(shell.isLocalPlayerVisible)
                if isWebMiniplayerActive {
                    enterWebMiniplayer()
                }
            } else {
                nativeShell?.isHidden = true
                wv.layer?.cornerRadius = 0
                let topConstraint = wv.topAnchor.constraint(equalTo: container.topAnchor)
                self.webViewTopConstraint = topConstraint
                let constraints = [
                    topConstraint,
                    wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    wv.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ]
                self.webViewConstraints = constraints
                NSLayoutConstraint.activate(constraints)
            }
            headerBarTopConstraint?.constant = 0
            headerBarView.alphaValue = 1.0
            headerBarView.isHidden = false
        } else {
            headerBarTopConstraint?.constant = 0
            if isWebMiniplayerActive, let shell = nativeShell {
                shell.isHidden = false
                nativeShellTopConstraint?.isActive = false
                nativeShellTopConstraint = shell.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
                nativeShellTopConstraint?.isActive = true
                shell.setBrowseVisible(true)
                enterWebMiniplayer()
                headerBarHeightConstraint?.constant = 44
                headerBarView.alphaValue = 1.0
                headerBarView.isHidden = false
                container.layoutSubtreeIfNeeded()
                return
            }
            nativeShell?.isHidden = false
            if let shell = nativeShell {
                nativeShellTopConstraint?.isActive = false
                nativeShellTopConstraint = shell.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
                nativeShellTopConstraint?.isActive = true
                shell.setLocalPlayerFullscreen(false)
            }
            let anchorView: NSView = nativeShell?.contentArea ?? container
            let topConstraint = nativeShell != nil
                ? wv.topAnchor.constraint(equalTo: anchorView.topAnchor)
                : wv.topAnchor.constraint(equalTo: headerBarView.bottomAnchor)
            self.webViewTopConstraint = topConstraint
            wv.layer?.cornerRadius = nativeShell != nil ? 22 : 0
            let constraints = [
                topConstraint,
                wv.leadingAnchor.constraint(equalTo: anchorView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: anchorView.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: anchorView.bottomAnchor)
            ]
            self.webViewConstraints = constraints
            NSLayoutConstraint.activate(constraints)
            headerBarHeightConstraint?.constant = 44
            headerBarTopConstraint?.constant = 0
            headerBarView.alphaValue = 1.0
            headerBarView.isHidden = false
        }
        container.layoutSubtreeIfNeeded()
    }

    /// Places `headerBarView` directly inside `NSTitlebarView` (`layoutAttribute = .trailing`, full
    /// window width) during macOS fullscreen so macOS slides down BOTH the real Menu Bar and
    /// Mooziac's navbar together with zero empty titlebar bar in between.
    private func attachHeaderBarAsFullscreenTitlebarAccessory() {
        guard fullscreenTitlebarAccessory == nil, let win = window else { return }
        nativeShellTopConstraint?.isActive = false
        webViewTopConstraint?.isActive = false
        NSLayoutConstraint.deactivate(headerBarConstraints)

        let targetWidth = max(600, win.screen?.frame.width ?? win.frame.width)
        headerBarView.removeFromSuperview()
        let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: targetWidth, height: 32))
        wrapper.translatesAutoresizingMaskIntoConstraints = true
        wrapper.autoresizingMask = [.width, .height]
        headerBarView.translatesAutoresizingMaskIntoConstraints = false
        headerBarView.isHidden = false
        headerBarView.alphaValue = 1.0
        wrapper.addSubview(headerBarView)
        NSLayoutConstraint.activate([
            headerBarView.topAnchor.constraint(equalTo: wrapper.topAnchor),
            headerBarView.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            headerBarView.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            headerBarView.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor)
        ])

        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = wrapper
        accessory.layoutAttribute = .trailing
        accessory.fullScreenMinHeight = 0
        fullscreenTitlebarAccessory = accessory
        win.addTitlebarAccessoryViewController(accessory)
    }

    private func syncFullscreenAccessoryWidth() {
        guard let win = window, let accessory = fullscreenTitlebarAccessory else { return }
        let targetWidth = max(600, win.frame.width)
        if abs(accessory.view.frame.width - targetWidth) > 0.5 {
            var f = accessory.view.frame
            f.size.width = targetWidth
            accessory.view.frame = f
        }
    }

    private func detachHeaderBarFromFullscreenTitlebarAccessory() {
        guard let container = containerView else { return }
        if let accessory = fullscreenTitlebarAccessory {
            if let win = window, let idx = win.titlebarAccessoryViewControllers.firstIndex(of: accessory) {
                win.removeTitlebarAccessoryViewController(at: idx)
            }
            fullscreenTitlebarAccessory = nil
        }
        if headerBarView.superview !== container {
            headerBarView.removeFromSuperview()
            headerBarView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(headerBarView, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate(headerBarConstraints)
        }
    }

    /// Leaves room above `headerBarView` in fullscreen so the auto-hidden macOS menu bar
    /// slides down cleanly above our navbar without covering it.
    private func fullscreenHeaderTopOffset() -> CGFloat {
        let menuThickness = NSStatusBar.system.thickness
        let safeTop = containerView?.safeAreaInsets.top ?? 0
        return max(menuThickness, safeTop)
    }

    public func startFullscreenMouseMonitoring() {
        stopFullscreenMouseMonitoring()

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.handleMouseMovementForTopEdge()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.mouseCheckTimer = timer
    }

    public func stopFullscreenMouseMonitoring() {
        mouseCheckTimer?.invalidate()
        mouseCheckTimer = nil
        headerBarHideTimer?.invalidate()
        headerBarHideTimer = nil
    }

    public func handleMouseMovementForTopEdge() {
        // Navbar stays hidden in fullscreen; macOS menu bar handles top-edge hover cleanly.
    }

    public func showOverlayHeaderBar() {
        // Intentionally kept hidden in fullscreen.
        headerBarHideTimer?.invalidate()
        headerBarHideTimer = nil
    }

    public func scheduleHeaderBarHide() {
        guard let win = window, win.styleMask.contains(.fullScreen) else { return }
        headerBarHideTimer?.invalidate()
        NSLog("[Mooziac FS] scheduleHeaderBarHide: scheduling hide in 1.5s")
        headerBarHideTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self = self, let win = self.window, win.styleMask.contains(.fullScreen) else { return }
            let mouseLoc = NSEvent.mouseLocation
            let screen = win.screen ?? NSScreen.main
            let screenFrame = screen?.frame ?? win.frame
            let distanceFromTop = screenFrame.maxY - mouseLoc.y

            // Safeguard: do not hide if mouse returned to or is hovering over the menu bar or header bar
            if distanceFromTop <= self.fullscreenHeaderTopOffset() + 52 {
                NSLog("[Mooziac FS] scheduleHeaderBarHide cancelled: cursor is at top (dist=\(distanceFromTop))")
                return
            }

            NSLog("[Mooziac FS] scheduleHeaderBarHide: fading out header bar")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.headerBarView.animator().alphaValue = 0.0
            } completionHandler: {
                if let win = self.window, win.styleMask.contains(.fullScreen) && self.headerBarView.alphaValue == 0.0 {
                    self.headerBarView.isHidden = true
                    NSLog("[Mooziac FS] headerBar is now hidden")
                }
            }
        }
    }

    public func handleBridgeFullscreenRequest(wantsFullscreen: Bool? = nil) {
        let targetPlayerFs = wantsFullscreen ?? !isPlayerFullscreen
        if isEmbeddedInHub {
            setPlayerFullscreen(targetPlayerFs)
            return
        }
        guard let win = window, !isTransitioningFullScreen else { return }
        let isWindowFs = win.styleMask.contains(.fullScreen)

        if isWindowFs {
            // Window is ALREADY in macOS fullscreen space
            if targetPlayerFs {
                wasWindowAlreadyInFullScreenBeforePlayer = true
                setPlayerFullscreen(true)
            } else {
                setPlayerFullscreen(false)
                wasWindowAlreadyInFullScreenBeforePlayer = false
            }
        } else {
            // Window is currently in WINDOWED mode
            if targetPlayerFs {
                wasWindowAlreadyInFullScreenBeforePlayer = false
                isPlayerFullscreen = true
                NSApp.setActivationPolicy(.regular)
                win.collectionBehavior = [.fullScreenPrimary]
                win.toggleFullScreen(nil)
            } else {
                setPlayerFullscreen(false)
            }
        }
    }

    public var isPiPActive: Bool {
        VideoPlayerCoordinator.shared.currentState.isPictureInPicture ||
            NSApp.windows.contains { w in
                guard w.isVisible else { return false }
                let cls = String(describing: type(of: w))
                return cls.contains("PIP") || cls.contains("PictureInPicture")
            }
    }

    public func performMinimize() {
        Self.isWindowVisible = false
        KeyboardShortcutHandler.shared.stopMonitoring()
        guard let win = window else { return }
        if isTransitioningFullScreen || win.styleMask.contains(.fullScreen) {
            // Minimize once the full-screen transition has really finished (no guessing with a timer)
            pendingMinimizeAfterFullScreenExit = true
            if !isTransitioningFullScreen {
                win.toggleFullScreen(nil)
            }
            return
        }
        // When Picture-in-Picture is active, both miniaturize(nil) and orderOut(nil)
        // mark the host NSWindow as off-screen/non-visible, causing macOS PIPViewController
        // to reject the "Return to Window" button. Keep the window in the window list
        // while making it completely transparent, click-through, and ordered behind other apps.
        if isPiPActive {
            win.alphaValue = 0.0
            win.ignoresMouseEvents = true
            win.orderBack(nil)
            return
        }
        let btn = win.standardWindowButton(.miniaturizeButton)
        let wasHidden = btn?.isHidden ?? false
        let wasAlpha = btn?.alphaValue ?? 0
        btn?.isHidden = false
        btn?.alphaValue = 1.0
        btn?.isEnabled = true
        win.miniaturize(nil)
        btn?.alphaValue = wasAlpha
        btn?.isHidden = wasHidden
    }

    public func handleBridgePiPDidExit() {
        NSApp.presentationOptions = []
        wasInPictureInPicture = false
        if isPiPPoppedOutForHub {
            isPiPPoppedOutForHub = false
            return
        }
        restoreWindowFromMinimizeOrHidden()
    }

    public func restoreWindowFromMinimizeOrHidden() {
        if isEmbeddedInHub {
            LiquidGlassDockWindowController.shared.focusHubWindow()
            return
        }
        guard let win = window else { return }
        if win.isMiniaturized {
            win.deminiaturize(nil)
        }
        let needsRestore = !win.isVisible || !Self.isWindowVisible || win.alphaValue < 0.99 || win.ignoresMouseEvents
        win.alphaValue = 1.0
        win.ignoresMouseEvents = false
        if needsRestore {
            NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            NSApp.activate(ignoringOtherApps: true)
            showWindow(nil)
            win.makeKeyAndOrderFront(nil)
            ensureInitialFocus()
            KeyboardShortcutHandler.shared.startMonitoring()
        }
    }

    public func headerBarDidTapBack() {
        goBack()
    }

    public func headerBarDidTapForward() {
        goForward()
    }

    public func headerBarDidTapReload() {
        reload()
    }

    public func headerBarDidTapShorts() {
        if isPlayerFullscreen {
            handleBridgeFullscreenRequest(wantsFullscreen: false)
        }
        VideoPlayerCoordinator.shared.pause()
        nativeShell?.closeLocalPlayer()
        window?.orderOut(nil)
        ShortsWindowController.shared.show()
    }

    public func headerBarDidTapCaptions() {
        VideoPlayerCoordinator.shared.toggleSubtitles()
    }

    public func headerBarDidTapLike() {}

    public func headerBarDidTapPlaylists(from sender: NSButton) {
        presentPlaylistsMenu(from: sender)
    }

    public func presentPlaylistsMenu(from sender: NSView) {
        let menu = NSMenu(title: "Playlists & Library")
        let current = VideoPlayerCoordinator.shared.currentState

        // 1. Watch History Submenu (Offline)
        let records = YouTubeDatabaseManager.shared.fetchHistory(limit: 30)
        let historyMenuItem = NSMenuItem(title: "Watch History (\(records.count))", action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "Watch History") {
            historyMenuItem.image = img
        }
        let historySubmenu = NSMenu(title: "Watch History")
        if records.isEmpty {
            let emptyItem = NSMenuItem(title: "No Watch History Yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            historySubmenu.addItem(emptyItem)
        } else {
            let subHeader = NSMenuItem(title: "Recent Watch History (Offline):", action: nil, keyEquivalent: "")
            subHeader.isEnabled = false
            historySubmenu.addItem(subHeader)

            for record in records {
                let cleanTitle = truncateText(record.title, maxLength: 42)
                let time = record.relativePlayedTimeString
                let item = NSMenuItem(title: "\(cleanTitle)  (\(time))", action: #selector(didSelectPlayVideoById(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = record.videoId
                item.toolTip = "\(record.title)\nChannel: \(record.channel)\nWatched: \(record.relativePlayedTimeString)"
                if let icon = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil) {
                    item.image = icon
                }
                historySubmenu.addItem(item)
            }

            historySubmenu.addItem(NSMenuItem.separator())

            let clearItem = NSMenuItem(title: "Clear Watch History…", action: #selector(didTapClearHistory), keyEquivalent: "")
            clearItem.target = self
            if let img = NSImage(systemSymbolName: "trash", accessibilityDescription: nil) {
                clearItem.image = img
            }
            historySubmenu.addItem(clearItem)
        }
        historyMenuItem.submenu = historySubmenu
        menu.addItem(historyMenuItem)

        menu.addItem(NSMenuItem.separator())

        // 2. New & Import Playlist Actions
        let newPlaylistItem = NSMenuItem(title: "New Playlist…", action: #selector(didSelectCreatePlaylist), keyEquivalent: "")
        newPlaylistItem.target = self
        if let img = NSImage(systemSymbolName: "plus.rectangle.on.rectangle", accessibilityDescription: nil) {
            newPlaylistItem.image = img
        }
        menu.addItem(newPlaylistItem)

        let importPlItem = NSMenuItem(title: "Import Playlist (M3U8 / JSON)…", action: #selector(didSelectImportYouTubePlaylistFile), keyEquivalent: "")
        importPlItem.target = self
        if let img = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil) {
            importPlItem.image = img
        }
        menu.addItem(importPlItem)

        let searchPlItem = NSMenuItem(title: "Search Saved Videos…", action: #selector(didSelectSearchYouTubePlaylists), keyEquivalent: "")
        searchPlItem.target = self
        if let img = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) {
            searchPlItem.image = img
        }
        menu.addItem(searchPlItem)

        // 3. Add Current Video to Playlist (if a video is active)
        if !current.videoId.isEmpty {
            let addSubmenu = NSMenu(title: "Add to Playlist")
            let playlists = YouTubeDatabaseManager.shared.fetchPlaylists()
            for pl in playlists {
                let plItem = NSMenuItem(title: pl.name, action: #selector(didSelectAddCurrentToPlaylist(_:)), keyEquivalent: "")
                plItem.target = self
                plItem.representedObject = pl.id
                addSubmenu.addItem(plItem)
            }
            if playlists.isEmpty {
                let emptyItem = NSMenuItem(title: "No Playlists Yet", action: nil, keyEquivalent: "")
                emptyItem.isEnabled = false
                addSubmenu.addItem(emptyItem)
            }
            let addToItem = NSMenuItem(title: "Add Current Video to…", action: nil, keyEquivalent: "")
            addToItem.submenu = addSubmenu
            if let img = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil) {
                addToItem.image = img
            }
            menu.addItem(addToItem)
        }

        menu.addItem(NSMenuItem.separator())

        // 5. User Playlists Section
        let headerItem = NSMenuItem(title: "Your Offline Playlists:", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        let playlists = YouTubeDatabaseManager.shared.fetchPlaylists()
        if playlists.isEmpty {
            let emptyPl = NSMenuItem(title: "  (No playlists created)", action: nil, keyEquivalent: "")
            emptyPl.isEnabled = false
            menu.addItem(emptyPl)
        } else {
            for pl in playlists {
                let plItem = NSMenuItem(title: "\(pl.name) (\(pl.itemCount))", action: nil, keyEquivalent: "")
                if let img = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil) {
                    plItem.image = img
                }
                let plSubmenu = NSMenu(title: pl.name)

                let items = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pl.id)
                if !items.isEmpty {
                    let playAll = NSMenuItem(title: "Play All (Queue)", action: #selector(didSelectPlayAllInYouTubePlaylist(_:)), keyEquivalent: "")
                    playAll.target = self
                    playAll.representedObject = ["playlistId": pl.id, "shuffle": false]
                    if let playImg = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil) {
                        playAll.image = playImg
                    }
                    plSubmenu.addItem(playAll)

                    let shuffleAll = NSMenuItem(title: "Shuffle Play", action: #selector(didSelectPlayAllInYouTubePlaylist(_:)), keyEquivalent: "")
                    shuffleAll.target = self
                    shuffleAll.representedObject = ["playlistId": pl.id, "shuffle": true]
                    if let shufImg = NSImage(systemSymbolName: "shuffle", accessibilityDescription: nil) {
                        shuffleAll.image = shufImg
                    }
                    plSubmenu.addItem(shuffleAll)
                    plSubmenu.addItem(NSMenuItem.separator())

                    for (idx, item) in items.prefix(25).enumerated() {
                        let title = item.title.isEmpty ? item.videoId : item.title
                        let cleanTitle = truncateText(title, maxLength: 42)
                        let vi = NSMenuItem(title: cleanTitle, action: #selector(didSelectPlayVideoById(_:)), keyEquivalent: "")
                        vi.target = self
                        vi.representedObject = item.videoId
                        vi.toolTip = title

                        let itemSub = NSMenu(title: cleanTitle)
                        let playNow = NSMenuItem(title: "Play Now", action: #selector(didSelectPlayVideoById(_:)), keyEquivalent: "")
                        playNow.target = self
                        playNow.representedObject = item.videoId
                        itemSub.addItem(playNow)

                        if idx > 0 {
                            let moveUp = NSMenuItem(title: "Move Up", action: #selector(didSelectMoveYouTubePlaylistVideo(_:)), keyEquivalent: "")
                            moveUp.target = self
                            moveUp.representedObject = ["playlistId": pl.id, "videoId": item.videoId, "delta": -1]
                            itemSub.addItem(moveUp)
                        }
                        if idx < items.count - 1 {
                            let moveDown = NSMenuItem(title: "Move Down", action: #selector(didSelectMoveYouTubePlaylistVideo(_:)), keyEquivalent: "")
                            moveDown.target = self
                            moveDown.representedObject = ["playlistId": pl.id, "videoId": item.videoId, "delta": 1]
                            itemSub.addItem(moveDown)
                        }
                        itemSub.addItem(NSMenuItem.separator())
                        let removeVid = NSMenuItem(title: "Remove from Playlist", action: #selector(didSelectRemoveYouTubePlaylistVideo(_:)), keyEquivalent: "")
                        removeVid.target = self
                        removeVid.representedObject = ["playlistId": pl.id, "videoId": item.videoId]
                        itemSub.addItem(removeVid)

                        vi.submenu = itemSub
                        plSubmenu.addItem(vi)
                    }
                    plSubmenu.addItem(NSMenuItem.separator())
                } else {
                    let emptyVideos = NSMenuItem(title: "Empty Playlist", action: nil, keyEquivalent: "")
                    emptyVideos.isEnabled = false
                    plSubmenu.addItem(emptyVideos)
                    plSubmenu.addItem(NSMenuItem.separator())
                }

                let renamePl = NSMenuItem(title: "Rename \"\(pl.name)\"…", action: #selector(didSelectRenameYouTubePlaylist(_:)), keyEquivalent: "")
                renamePl.target = self
                renamePl.representedObject = pl
                plSubmenu.addItem(renamePl)

                let exportM3U = NSMenuItem(title: "Export as M3U8…", action: #selector(didSelectExportYouTubePlaylist(_:)), keyEquivalent: "")
                exportM3U.target = self
                exportM3U.representedObject = ["playlist": pl, "format": PlaylistFileCodec.Format.m3u8.rawValue]
                plSubmenu.addItem(exportM3U)

                let exportJSON = NSMenuItem(title: "Export as JSON…", action: #selector(didSelectExportYouTubePlaylist(_:)), keyEquivalent: "")
                exportJSON.target = self
                exportJSON.representedObject = ["playlist": pl, "format": PlaylistFileCodec.Format.json.rawValue]
                plSubmenu.addItem(exportJSON)

                let deletePl = NSMenuItem(title: "Delete \"\(pl.name)\"", action: #selector(didSelectDeletePlaylist(_:)), keyEquivalent: "")
                deletePl.target = self
                deletePl.representedObject = pl.id
                if let trashImg = NSImage(systemSymbolName: "trash", accessibilityDescription: nil) {
                    deletePl.image = trashImg
                }
                plSubmenu.addItem(deletePl)

                plItem.submenu = plSubmenu
                menu.addItem(plItem)
            }
        }

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    private func truncateText(_ text: String, maxLength: Int = 42) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLength { return trimmed }
        let index = trimmed.index(trimmed.startIndex, offsetBy: maxLength - 1)
        return String(trimmed[..<index]) + "…"
    }

    @objc private func didSelectCreatePlaylist() {
        let alert = NSAlert()
        alert.messageText = "New Offline Playlist"
        alert.informativeText = "Enter a name for your local playlist (never synced to Google):"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "Playlist Name"
        alert.accessoryView = input

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            _ = YouTubeDatabaseManager.shared.createPlaylist(name: name)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Playlist \"\(name)\" Created")
        }
    }

    @objc private func didSelectAddCurrentToPlaylist(_ sender: NSMenuItem) {
        guard let playlistId = sender.representedObject as? String else { return }
        let state = VideoPlayerCoordinator.shared.currentState
        guard !state.videoId.isEmpty else { return }

        let success = YouTubeDatabaseManager.shared.addVideoToPlaylist(
            playlistId: playlistId,
            videoId: state.videoId,
            title: state.title.isEmpty ? "YouTube Video" : state.title,
            channel: state.channel,
            duration: state.duration
        )
        if success {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Added to \(sender.title)")
        } else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Already in \(sender.title)")
        }
    }

    @objc private func didSelectDeletePlaylist(_ sender: NSMenuItem) {
        guard let playlistId = sender.representedObject as? String else { return }
        YouTubeDatabaseManager.shared.deletePlaylist(id: playlistId)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Playlist Deleted")
    }

    @objc private func didSelectRenameYouTubePlaylist(_ sender: NSMenuItem) {
        guard let playlist = sender.representedObject as? LocalPlaylistRecord else { return }
        renameYouTubePlaylist(playlist)
    }

    private func renameYouTubePlaylist(_ playlist: LocalPlaylistRecord) {
        let alert = NSAlert()
        alert.messageText = "Rename Playlist"
        alert.informativeText = "Enter a new name:"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = playlist.name
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            let newName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty else { return }
            YouTubeDatabaseManager.shared.renamePlaylist(id: playlist.id, name: newName)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Renamed to \"\(newName)\"")
        }
    }

    @objc private func didSelectPlayAllInYouTubePlaylist(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let pid = info["playlistId"] as? String else { return }
        let shuffle = info["shuffle"] as? Bool ?? false
        playYouTubePlaylist(playlistId: pid, shuffle: shuffle)
    }

    private func playYouTubePlaylist(playlistId pid: String, shuffle: Bool) {
        var videos = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pid).map { $0.videoId }
        guard !videos.isEmpty else { return }
        if shuffle { videos.shuffle() }
        if videos.count == 1 {
            playVideoById(videos[0])
        } else if let url = URL(string: "https://www.youtube.com/watch_videos?video_ids=\(videos.prefix(50).joined(separator: ","))") {
            loadURL(url)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: shuffle ? "Shuffling Playlist" : "Playing Playlist Queue")
        }
    }

    @objc private func didSelectMoveYouTubePlaylistVideo(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let pid = info["playlistId"] as? String,
              let vid = info["videoId"] as? String,
              let delta = info["delta"] as? Int else { return }
        var ids = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pid).map { $0.videoId }
        guard let idx = ids.firstIndex(of: vid) else { return }
        let target = idx + delta
        guard target >= 0 && target < ids.count else { return }
        ids.swapAt(idx, target)
        YouTubeDatabaseManager.shared.reorderPlaylistItems(playlistId: pid, orderedVideoIds: ids)
    }

    @objc private func didSelectRemoveYouTubePlaylistVideo(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let pid = info["playlistId"],
              let vid = info["videoId"] else { return }
        YouTubeDatabaseManager.shared.removeVideoFromPlaylist(playlistId: pid, videoId: vid)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Removed from Playlist")
    }

    @objc private func didSelectSearchYouTubePlaylists() {
        let alert = NSAlert()
        alert.messageText = "Search Offline Playlists"
        alert.informativeText = "Enter a video or playlist title to play:"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Find & Play")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "Search keyword…"
        alert.accessoryView = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return }

        for pl in YouTubeDatabaseManager.shared.fetchPlaylists() {
            let items = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pl.id)
            if let match = items.first(where: { $0.title.lowercased().contains(query) || $0.channel.lowercased().contains(query) }) {
                playVideoById(match.videoId)
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Playing \"\(match.title)\"")
                return
            }
        }
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "No matching saved video found")
    }

    @objc private func didSelectImportYouTubePlaylistFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "m3u8") ?? .plainText,
            UTType(filenameExtension: "m3u") ?? .plainText,
            .json
        ]
        panel.prompt = "Import"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK, let fileURL = panel.url,
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = try? PlaylistFileCodec.decode(data, from: fileURL) else { return }
            let ytTracks = decoded.document.tracks.filter { $0.ytVideoId != nil && !$0.ytVideoId!.isEmpty }
            guard !ytTracks.isEmpty else {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "No YouTube tracks found in file")
                return
            }
            let pid = YouTubeDatabaseManager.shared.createPlaylist(name: decoded.document.name)
            for t in ytTracks {
                if let vid = t.ytVideoId {
                    YouTubeDatabaseManager.shared.addVideoToPlaylist(
                        playlistId: pid,
                        videoId: vid,
                        title: t.title.isEmpty ? vid : t.title,
                        channel: t.artist,
                        duration: 0
                    )
                }
            }
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Imported \"\(decoded.document.name)\" (\(ytTracks.count) videos)")
        }
    }

    @objc private func didSelectExportYouTubePlaylist(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let pl = info["playlist"] as? LocalPlaylistRecord,
              let rawFmt = info["format"] as? String,
              let fmt = PlaylistFileCodec.Format(rawValue: rawFmt) else { return }
        exportYouTubePlaylist(pl, format: fmt)
    }

    private func exportYouTubePlaylist(_ pl: LocalPlaylistRecord, format fmt: PlaylistFileCodec.Format) {
        let items = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pl.id)
        let tracks = items.map {
            PlaylistFileCodec.Track(
                path: "https://www.youtube.com/watch?v=\($0.videoId)",
                title: $0.title,
                artist: $0.channel,
                ytVideoId: $0.videoId
            )
        }
        guard !tracks.isEmpty,
              let data = try? PlaylistFileCodec.encode(PlaylistFileCodec.Document(name: pl.name, tracks: tracks), as: fmt) else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Empty playlist")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: fmt.fileExtension) ?? .data]
        panel.nameFieldStringValue = "\(pl.name).\(fmt.fileExtension)"
        panel.prompt = "Export"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Exported \"\(pl.name)\"")
        }
    }

    @objc private func didSelectPlayVideoById(_ sender: NSMenuItem) {
        guard let videoId = sender.representedObject as? String, !videoId.isEmpty else { return }
        playVideoById(videoId)
    }

    public func playVideoById(_ videoId: String) {
        guard !videoId.isEmpty else { return }
        if nativeShell != nil {
            let wv = ensureWebView()
            revealWebView()
            if wv.url == nil, let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)") {
                loadURL(url)
                return
            }
        }
        let js = """
        (function() {
            var vid = \(videoId.jsStringLiteral);

            // If already on this video, seek to start and play cleanly
            if (window.location.href.includes(vid)) {
                var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.seekTo === 'function') {
                    p.seekTo(0, true);
                    if (typeof p.playVideo === 'function') p.playVideo();
                    return true;
                }
            }

            // 1. Seamless YouTube Polymer navigation (SPA)
            var navigated = false;
            try {
                var ytdApp = document.querySelector('ytd-app');
                if (ytdApp && typeof ytdApp.fire === 'function') {
                    ytdApp.fire('yt-navigate', {
                        endpoint: {
                            commandMetadata: {
                                webCommandMetadata: {
                                    url: '/watch?v=' + vid,
                                    webPageType: 'WEB_PAGE_TYPE_WATCH',
                                    rootVe: 3832
                                }
                            },
                            watchEndpoint: {
                                videoId: vid
                            }
                        }
                    });
                    navigated = true;
                }
            } catch(e) {}

            // 2. Simulated link click on YouTube endpoint
            if (!navigated) {
                try {
                    var a = document.createElement('a');
                    a.href = '/watch?v=' + vid;
                    a.className = 'yt-simple-endpoint';
                    document.body.appendChild(a);
                    a.click();
                    a.remove();
                    navigated = true;
                } catch(e) {}
            }

            // 3. Fallback: if URL didn't update after 300ms, detach media decoder and navigate
            setTimeout(function() {
                if (!window.location.href.includes(vid)) {
                    var v = document.querySelector('video');
                    if (v) {
                        try { v.pause(); v.removeAttribute('src'); v.load(); } catch(e) {}
                    }
                    window.location.href = 'https://www.youtube.com/watch?v=' + vid;
                }
            }, 300);
            return true;
        })();
        """
        ensureWebView().evaluateJavaScript(js) { [weak self] _, error in
            if error != nil {
                if let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)") {
                    self?.webView?.load(URLRequest(url: url))
                }
            }
        }
    }

    public func headerBarDidTapHistory(from sender: NSButton) {
        headerBarDidTapPlaylists(from: sender)
    }

    @objc private func didTapClearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear Watch History?"
        alert.informativeText = "This will remove all locally stored watch history records. This action cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            YouTubeDatabaseManager.shared.clearHistory()
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Watch History Cleared")
        }
    }

    public func headerBarDidTapBestPart() {}

    public func headerBarDidTapQualityPicker(from sender: NSButton) {
        let menu = NSMenu(title: "Resolution")
        let qualities: [VideoQuality] = [
            .auto,
            .uhd2160,
            .qhd1440,
            .fhd1080,
            .hd720,
            .large,
            .medium
        ]

        let current = VideoPlayerCoordinator.shared.currentState.currentQuality

        for q in qualities {
            let item = NSMenuItem(title: q.displayName, action: #selector(didSelectQualityItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = q
            if q == current {
                item.state = .on
            }
            menu.addItem(item)
        }

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    @objc private func didSelectQualityItem(_ sender: NSMenuItem) {
        guard let quality = sender.representedObject as? VideoQuality else { return }
        VideoPlayerCoordinator.shared.setQuality(quality)
        headerBarView.updatePlaybackState(VideoPlayerCoordinator.shared.currentState)
    }

    public func headerBarDidTapDownload(from sender: NSButton) {
        presentDownloadMenu(from: sender)
    }

    public func presentDownloadSheet() {
        presentDownloadMenu(from: headerBarView.downloadButton)
    }

    public func presentDownloadMenu(from sender: NSView) {
        if isYouTubeDownloadActive {
            YouTubeDownloadService.shared.cancelDownload()
            isYouTubeDownloadActive = false
            headerBarView.downloadButton.downloadState = .idleDownload
            onYouTubeDownloadProgress?(.idleDownload, nil)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Download Cancelled")
            return
        }

        let state = VideoPlayerCoordinator.shared.currentState
        guard !state.videoId.isEmpty else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "No active video to download")
            return
        }

        let menu = NSMenu(title: "Download")

        let videoItem = NSMenuItem(title: "Video (Best Quality + CC)", action: #selector(didSelectQuickDownloadVideo), keyEquivalent: "")
        videoItem.target = self
        if let img = NSImage(systemSymbolName: "film", accessibilityDescription: nil) {
            videoItem.image = img
        }
        menu.addItem(videoItem)

        let audioItem = NSMenuItem(title: "Audio Only (Best Quality)", action: #selector(didSelectQuickDownloadAudio), keyEquivalent: "")
        audioItem.target = self
        if let img = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil) {
            audioItem.image = img
        }
        menu.addItem(audioItem)

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    @objc private func didSelectQuickDownloadVideo() {
        startQuickYouTubeDownload(audioOnly: false)
    }

    @objc private func didSelectQuickDownloadAudio() {
        startQuickYouTubeDownload(audioOnly: true)
    }

    private func startQuickYouTubeDownload(audioOnly: Bool) {
        let state = VideoPlayerCoordinator.shared.currentState
        guard !state.videoId.isEmpty else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "No active video to download")
            return
        }

        let title = state.title.isEmpty ? "YouTube Video (\(state.videoId))" : state.title
        let format: YouTubeDownloadService.DownloadFormat = audioOnly
            ? YouTubeDownloadService.DownloadFormat(
                id: "bestaudio/best",
                label: "Audio Only (Best Quality)",
                isAudioOnly: true
            )
            : YouTubeDownloadService.DownloadFormat(
                id: "bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best",
                label: "Best Video + CC",
                isAudioOnly: false,
                height: 2160
            )

        isYouTubeDownloadActive = true
        headerBarView.downloadButton.downloadState = .queued
        onYouTubeDownloadProgress?(.queued, "Preparing download: \(title)")

        YouTubeDownloadService.shared.download(
            videoId: state.videoId,
            videoTitle: title,
            format: format,
            downloadSubtitles: !audioOnly
        ) { [weak self] dlState in
            DispatchQueue.main.async {
                guard let self else { return }
                switch dlState {
                case .idle:
                    self.isYouTubeDownloadActive = false
                    self.headerBarView.downloadButton.downloadState = .idleDownload
                    self.onYouTubeDownloadProgress?(.idleDownload, nil)
                case .preparing:
                    self.headerBarView.downloadButton.downloadState = .queued
                    self.onYouTubeDownloadProgress?(.queued, "Preparing download: \(title)")
                case .downloading(let progress, let speed):
                    self.headerBarView.downloadButton.downloadState = .downloading(progress: progress, eta: speed)
                    let pct = Int(round(progress * 100))
                    self.onYouTubeDownloadProgress?(.downloading(progress: progress, eta: speed), "Downloading \(pct)% \(speed)")
                case .completed(let filename, _):
                    self.isYouTubeDownloadActive = false
                    self.headerBarView.downloadButton.downloadState = .completed
                    self.onYouTubeDownloadProgress?(.completed, "Downloaded \(filename)")
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Downloaded \(filename)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        guard let self, !self.isYouTubeDownloadActive else { return }
                        self.headerBarView.downloadButton.downloadState = .idleDownload
                        self.onYouTubeDownloadProgress?(.idleDownload, nil)
                    }
                case .failed(let message):
                    self.isYouTubeDownloadActive = false
                    self.headerBarView.downloadButton.downloadState = .idleDownload
                    self.onYouTubeDownloadProgress?(.idleDownload, nil)
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: message)
                }
            }
        }
    }

    public func headerBarDidTapSpeedPicker(from sender: NSButton) {
        let menu = NSMenu(title: "Playback Speed")
        let speeds: [(Double, String)] = [
            (0.25, "0.25× (Quarter Speed)"),
            (0.50, "0.50× (Half Speed)"),
            (0.75, "0.75×"),
            (1.00, "1.00× (Normal)"),
            (1.25, "1.25×"),
            (1.50, "1.50×"),
            (1.75, "1.75×"),
            (2.00, "2.00× (Double Speed)"),
            (2.50, "2.50×"),
            (3.00, "3.00× (Triple Speed)")
        ]

        let currentSpeed = VideoPlayerCoordinator.shared.currentPlaybackSpeed

        for (rate, label) in speeds {
            let item = NSMenuItem(title: label, action: #selector(didSelectSpeedItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rate
            if abs(rate - currentSpeed) < 0.01 {
                item.state = .on
            }
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let slowerItem = NSMenuItem(title: "Slower (-0.25×)", action: #selector(didSelectSlowerSpeed), keyEquivalent: "")
        slowerItem.target = self
        menu.addItem(slowerItem)

        let fasterItem = NSMenuItem(title: "Faster (+0.25×)", action: #selector(didSelectFasterSpeed), keyEquivalent: "")
        fasterItem.target = self
        menu.addItem(fasterItem)

        let resetItem = NSMenuItem(title: "Reset to Normal (1.0×)", action: #selector(didSelectResetSpeed), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    @objc private func didSelectSpeedItem(_ sender: NSMenuItem) {
        guard let speed = sender.representedObject as? Double else { return }
        VideoPlayerCoordinator.shared.setPlaybackSpeed(speed)
    }

    @objc private func didSelectSlowerSpeed() {
        VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: -0.25)
    }

    @objc private func didSelectFasterSpeed() {
        VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: 0.25)
    }

    @objc private func didSelectResetSpeed() {
        VideoPlayerCoordinator.shared.resetPlaybackSpeed()
    }

    public func updatePlaybackSpeed(_ speed: Double) {
        headerBarView.updatePlaybackSpeed(speed)
    }

    public func toggleDistractionFreeMode() {
        let current = AppSettings.shared.isDistractionFreeEnabled
        let newState = !current
        AppSettings.shared.isDistractionFreeEnabled = newState
        let js = "window.__mooziacSetDistractionFree && window.__mooziacSetDistractionFree(\(newState));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
        let msg = newState ? "Focus Mode: Enabled (Comments & Rail Hidden)" : "Focus Mode: Disabled"
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
    }

    public func checkAuthenticationStatus() {
        YouTubeWebView.isolatedDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self = self else { return }
            let signedIn = cookies.contains { cookie in
                (cookie.domain.contains("youtube.com") || cookie.domain.contains("google.com")) &&
                (cookie.name == "LOGIN_INFO" || cookie.name == "SAPISID" || cookie.name == "SSID" || cookie.name == "SID") &&
                !cookie.value.isEmpty
            }
            DispatchQueue.main.async {
                let previous = self.isUserSignedIn
                self.isUserSignedIn = signedIn
                let wasAdBlockEnabled = AppSettings.shared.isAdBlockEnabled
                if signedIn {
                    AppSettings.shared.applySignedInDefaultsIfNeeded()
                } else {
                    AppSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
                }
                let didAdBlockChange = (wasAdBlockEnabled != AppSettings.shared.isAdBlockEnabled)

                // Notify webview DOM about authentication state
                let js = "window.__mooziacUserSignedIn = \(signedIn); if (\(signedIn)) { document.documentElement.classList.add('mooziac-signed-in'); } else { document.documentElement.classList.remove('mooziac-signed-in'); }"
                self.webView?.evaluateJavaScript(js, completionHandler: nil)
                self.nativeShell?.refreshAvatar(signedIn: signedIn)

                if previous != signedIn || didAdBlockChange {
                    if previous != signedIn {
                        LikedSongsManager.shared.refreshSignInStatus()
                        self.nativeShell?.accountDidChange()
                    }
                    Log.app.info("Authentication state transitioned: signedIn = \(signedIn), adBlock = \(AppSettings.shared.isAdBlockEnabled). Reconfiguration triggered.")
                    // Clear memory & disk caches to eliminate any lingering ad rules or cached responses
                    YouTubeWebView.isolatedDataStore.removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast) {}
                    if #available(macOS 15.4, *) {
                        Task { @MainActor in
                            await WebExtensionManager.shared.setAdBlockExtensionsEnabled(AppSettings.shared.isAdBlockEnabled)
                        }
                    }
                    self.reconfigureAndReload()
                }
            }
        }
    }

    public func headerBarDidTapShield(from sender: NSButton) {
        presentShieldMenu(from: sender)
    }

    public func presentShieldMenu(from sender: NSView) {
        checkAuthenticationStatus()
        let menu = NSMenu(title: "Shield & Tools")

        let ident = AccountSessionManager.shared.displayIdentity.map { " (\($0))" } ?? ""
        let statusStr = isUserSignedIn ? "Signed In\(ident)" : "Signed Out"

        let activeSection = NSMenuItem(title: "Google Account (Shared)", action: nil, keyEquivalent: "")
        activeSection.isEnabled = false
        menu.addItem(activeSection)

        let accountHeader = NSMenuItem(title: statusStr, action: nil, keyEquivalent: "")
        accountHeader.isEnabled = false
        menu.addItem(accountHeader)

        if isUserSignedIn {
            let signOutItem = NSMenuItem(title: "Sign Out…", action: #selector(didSelectSignOut), keyEquivalent: "")
            signOutItem.target = self
            menu.addItem(signOutItem)
        } else {
            let signInItem = NSMenuItem(title: "Sign In with Google…", action: #selector(didSelectSignIn), keyEquivalent: "")
            signInItem.target = self
            menu.addItem(signInItem)
        }

        menu.addItem(NSMenuItem.separator())

        let adBlockItem = NSMenuItem(title: "Ad Blocker (Undetected)", action: #selector(didToggleShieldAdBlock), keyEquivalent: "")
        adBlockItem.target = self
        adBlockItem.state = AppSettings.shared.isAdBlockEnabled ? .on : .off
        adBlockItem.isEnabled = true
        menu.addItem(adBlockItem)

        let sponsorBlockItem = NSMenuItem(title: "SponsorBlock (Auto-Skip)", action: #selector(didToggleShieldSponsorBlock), keyEquivalent: "")
        sponsorBlockItem.target = self
        sponsorBlockItem.state = AppSettings.shared.isSponsorBlockEnabled ? .on : .off
        sponsorBlockItem.isEnabled = true
        menu.addItem(sponsorBlockItem)

        menu.addItem(NSMenuItem.separator())

        let focusItem = NSMenuItem(title: "Focus Mode (Hide Comments & Rail)", action: #selector(didToggleFocusMode), keyEquivalent: "F")
        focusItem.keyEquivalentModifierMask = [.command, .shift]
        focusItem.target = self
        focusItem.state = AppSettings.shared.isDistractionFreeEnabled ? .on : .off
        menu.addItem(focusItem)

        let ccItem = NSMenuItem(title: "Closed Captions (CC)", action: #selector(didToggleSubtitles), keyEquivalent: "")
        ccItem.target = self
        ccItem.state = VideoPlayerCoordinator.shared.currentState.isCaptionsActive ? .on : .off
        menu.addItem(ccItem)

        let pipSpacesItem = NSMenuItem(title: "Keep PiP Across All Spaces", action: #selector(didTogglePiPSpacesBehavior), keyEquivalent: "")
        pipSpacesItem.target = self
        pipSpacesItem.state = AppSettings.shared.isPiPKeepAcrossSpaces ? .on : .off
        menu.addItem(pipSpacesItem)

        menu.addItem(NSMenuItem.separator())

        let copyLinkItem = NSMenuItem(title: "Copy Video Link", action: #selector(didCopyVideoURL), keyEquivalent: "c")
        copyLinkItem.keyEquivalentModifierMask = [.command]
        copyLinkItem.target = self
        menu.addItem(copyLinkItem)

        let copyTimeLinkItem = NSMenuItem(title: "Copy Link at Current Timestamp", action: #selector(didCopyVideoURLWithTimestamp), keyEquivalent: "C")
        copyTimeLinkItem.keyEquivalentModifierMask = [.command, .shift]
        copyTimeLinkItem.target = self
        menu.addItem(copyTimeLinkItem)

        let downloadMenuItem = NSMenuItem(title: "Download Video / Audio…", action: #selector(didSelectDownloadMenu), keyEquivalent: "d")
        downloadMenuItem.keyEquivalentModifierMask = [.command]
        downloadMenuItem.target = self
        menu.addItem(downloadMenuItem)

        let point = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    @objc private func didSelectSignIn() {
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F") {
            let wv = ensureWebView()
            revealWebView()
            wv.load(URLRequest(url: url))
        }
    }

    @objc private func didSelectSignOut() {
        AccountSessionManager.shared.clearSharedSession { [weak self] in
            self?.lastVisitedURL = URL(string: "https://www.youtube.com")
            self?.teardownWebView()
            _ = self?.ensureWebView()
            self?.nativeShell?.accountDidChange()
            self?.checkAuthenticationStatus()
            LikedSongsManager.shared.refreshSignInStatus()
            StatusItemManager.shared?.markPlayerEngineNeedsReloadOnResume()
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Signed Out")
        }
    }

    @objc private func didToggleFocusMode() {
        toggleDistractionFreeMode()
    }

    @objc private func didToggleSubtitles() {
        VideoPlayerCoordinator.shared.toggleSubtitles()
    }

    @objc private func didCopyVideoURL() {
        VideoPlayerCoordinator.shared.copyVideoURL(includeTimestamp: false)
    }

    @objc private func didCopyVideoURLWithTimestamp() {
        VideoPlayerCoordinator.shared.copyVideoURL(includeTimestamp: true)
    }

    @objc private func didSelectDownloadMenu() {
        presentDownloadSheet()
    }

    @objc private func didToggleShieldAdBlock() {
        let newState = !AppSettings.shared.isAdBlockEnabled
        AppSettings.shared.isAdBlockEnabled = newState
        let text = newState ? "Ad Blocker: Enabled" : "Ad Blocker: Disabled"
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: text)
        headerBarView.updatePlaybackState(VideoPlayerCoordinator.shared.currentState)
        if #available(macOS 15.4, *) {
            Task { @MainActor in
                await WebExtensionManager.shared.setAdBlockExtensionsEnabled(newState)
            }
        }
        reconfigureAndReload()
    }

    @objc private func didToggleShieldSponsorBlock() {
        let newState = !AppSettings.shared.isSponsorBlockEnabled
        AppSettings.shared.isSponsorBlockEnabled = newState
        let text = newState ? "SponsorBlock: Enabled" : "SponsorBlock: Disabled"
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: text)
        headerBarView.updatePlaybackState(VideoPlayerCoordinator.shared.currentState)
        reconfigureAndReload()
    }

    public func headerBarDidTapPiP() {
        togglePiP()
    }

    public func applyPiPSpacesBehavior() {
        let keepAcrossSpaces = AppSettings.shared.isPiPKeepAcrossSpaces
        DispatchQueue.main.async {
            for win in NSApp.windows {
                let className = String(describing: type(of: win))
                if className.contains("PIP") || className.contains("PictureInPicture") {
                    if keepAcrossSpaces {
                        win.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
                    } else {
                        win.collectionBehavior.remove([.canJoinAllSpaces, .fullScreenAuxiliary])
                    }
                }
            }
        }
    }

    @objc private func didTogglePiPSpacesBehavior() {
        let current = AppSettings.shared.isPiPKeepAcrossSpaces
        let newState = !current
        AppSettings.shared.isPiPKeepAcrossSpaces = newState
        applyPiPSpacesBehavior()
        let text = newState ? "PiP: Keep Across Spaces (All Desktops)" : "PiP: This Desktop Only"
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: text)
    }

    public func headerBarDidTapTheater() {
        VideoPlayerCoordinator.shared.toggleTheaterMode()
    }

    // MARK: - NSWindowDelegate Fullscreen Hooks
    public func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
        updateFullscreenLayout(isFullscreen: true)
        syncFullscreenAccessoryWidth()
        headerBarView.updateFullscreenState(isFullscreen: true)
        window?.contentView?.needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
        webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()
    }

    public func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
        updateFullscreenLayout(isFullscreen: true)
        syncFullscreenAccessoryWidth()
        headerBarView.updateFullscreenState(isFullscreen: true)
        window?.contentView?.needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
        webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()

        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(isPlayerFullscreen));", completionHandler: nil)

        // Close or minimize was requested while we were still entering full screen: leave again now
        if pendingCloseAfterFullScreenExit || pendingMinimizeAfterFullScreenExit {
            DispatchQueue.main.async { [weak self] in
                self?.window?.toggleFullScreen(nil)
            }
        }
    }

    public func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        // Without this the "transitioning" flag stays true forever and full screen stops working
        isTransitioningFullScreen = false
        isPlayerFullscreen = false
        wasWindowAlreadyInFullScreenBeforePlayer = false
        NSApp.presentationOptions = []
        NSApp.setActivationPolicy(.accessory)
        updateFullscreenLayout(isFullscreen: false)
        headerBarView.updateFullscreenState(isFullscreen: false)
        runPendingWindowActionAfterFullScreen()
    }

    public func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        pendingCloseAfterFullScreenExit = false
        pendingMinimizeAfterFullScreenExit = false
        updateFullscreenLayout(isFullscreen: true)
        headerBarView.updateFullscreenState(isFullscreen: true)
    }

    private func runPendingWindowActionAfterFullScreen() {
        if pendingCloseAfterFullScreenExit {
            DispatchQueue.main.async { [weak self] in self?.finishClosingYouTube() }
        } else if pendingMinimizeAfterFullScreenExit {
            pendingMinimizeAfterFullScreenExit = false
            DispatchQueue.main.async { [weak self] in self?.performMinimize() }
        }
    }

    public func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
        NSApp.presentationOptions = []
        stopFullscreenMouseMonitoring()
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
        updateFullscreenLayout(isFullscreen: false)
        headerBarView.updateFullscreenState(isFullscreen: false)
        window?.contentView?.needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
        webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        isPlayerFullscreen = false
        wasWindowAlreadyInFullScreenBeforePlayer = false
        stopFullscreenMouseMonitoring()
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
        updateFullscreenLayout(isFullscreen: false)
        headerBarView.updateFullscreenState(isFullscreen: false)
        window?.contentView?.needsLayout = true
        window?.contentView?.layoutSubtreeIfNeeded()
        webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()

        // Explicitly clear macOS presentation options and return to .accessory (no Dock icon)
        NSApp.presentationOptions = []
        NSApp.setActivationPolicy(.accessory)
        restoreSystemChromeAfterFullScreen()

        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(false);", completionHandler: nil)

        runPendingWindowActionAfterFullScreen()
    }

    public func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        // Auto-hide macOS menu bar & Dock while YouTube window is in .regular mode so hovering
        // the top edge reveals the real macOS menu bar directly above Mooziac's navbar.
        return [.fullScreen, .autoHideMenuBar, .autoHideDock]
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeYouTubeAndReturnToMooziac()
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        Self.isWindowVisible = false
        stopFullscreenMouseMonitoring()
        canGoBackObserver?.invalidate()
        canGoForwardObserver?.invalidate()
        KeyboardShortcutHandler.shared.stopMonitoring()
    }

    public func windowDidResize(_ notification: Notification) {
        syncFullscreenAccessoryWidth()
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
    }

    /// After leaving full screen (or restoring the window) the menu bar and Dock can stay
    /// unreachable until the user clicks somewhere. Re-activating the app and making the
    /// window key again clears that state without any click.
    private func restoreSystemChromeAfterFullScreen() {
        func apply() {
            guard !isEmbeddedInHub else { return }
            guard let win = window, !win.styleMask.contains(.fullScreen) else { return }
            NSApp.presentationOptions = []
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            if let wv = webView, !wv.isHidden { win.makeFirstResponder(wv) }
        }
        apply()
        // The system finishes the full screen exit animation a moment later; do it once more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { apply() }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        Self.isWindowVisible = true
        if let win = window, !win.styleMask.contains(.fullScreen), !isTransitioningFullScreen {
            NSApp.presentationOptions = []
        }
        KeyboardShortcutHandler.shared.startMonitoring()
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        HoverPreviewManager.shared.stopImmediately()
        KeyboardShortcutHandler.shared.stopMonitoring()
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        Self.isWindowVisible = false
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        Self.isWindowVisible = true
        restoreSystemChromeAfterFullScreen()
        if let win = window {
            hideDefaultTrafficLights(window: win)
        }
    }

    public func hideDefaultTrafficLights(window: NSWindow) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let btn = window.standardWindowButton(type) {
                btn.isHidden = true
                btn.alphaValue = 0
                btn.isEnabled = false
            }
        }
    }

    // MARK: - WKNavigationDelegate
    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let ytWv = webView as? YouTubeWebView {
            if let theme = hostTheme {
                ytWv.applyHostTheme(theme)
            } else {
                ytWv.reapplyHostTheme()
            }
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if self.webView === webView, pendingWebReveal {
            pendingWebReveal = false
            pendingWebRevealTimeoutWorkItem?.cancel()
            pendingWebRevealTimeoutWorkItem = nil
            nativeShell?.setLoadingIndicator(false)
        }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if self.webView === webView, pendingWebReveal {
            pendingWebReveal = false
            pendingWebRevealTimeoutWorkItem?.cancel()
            pendingWebRevealTimeoutWorkItem = nil
            nativeShell?.setLoadingIndicator(false)
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if self.webView === webView, pendingWebReveal, !Self.isYouTubeHome(webView.url) {
            pendingWebReveal = false
            revealWebView()
        }
        checkAuthenticationStatus()
        let theme = AppSettings.shared.currentTheme
        applyTheme(theme, ambientColor: currentAmbientColor)
        if let ytWv = webView as? YouTubeWebView {
            if let ht = hostTheme {
                ytWv.applyHostTheme(ht)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak ytWv] in
                    ytWv?.applyHostTheme(ht)
                }
            } else {
                ytWv.reapplyHostTheme()
            }
        }
        if AppSettings.shared.isDistractionFreeEnabled {
            webView.evaluateJavaScript("window.__mooziacSetDistractionFree && window.__mooziacSetDistractionFree(true);", completionHandler: nil)
        }
        let speed = AppSettings.shared.defaultPlaybackSpeed
        if speed != 1.0 {
            webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setPlaybackRate(\(speed));", completionHandler: nil)
        }
        if YouTubeSettings.shared.isTheaterModeDefault {
            webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setTheater(true);", completionHandler: nil)
        }
        webView.evaluateJavaScript("window.__mooziacHasNativeShell = \(nativeShell != nil ? "true" : "false"); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        Log.web.warning("WebKit WebContent process terminated; reloading to recover rendering...")
        webView.reload()
    }
}
