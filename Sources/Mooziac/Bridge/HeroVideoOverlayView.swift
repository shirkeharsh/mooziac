import AppKit
import AVFoundation
import Foundation

/// Native zero-WebView muted video layer placed inside Mooziac's expanded
/// Hero Artwork stage (`DynamicIslandPlayerView`).
/// - Compact hero: crisp 480p fast-start (~25–40ms cached)
/// - Fullscreen: clean single-Space cinematic overlay covering Dock & Menu Bar
///   with zero ghost Space / extra window glitches, smooth fade straight back to
///   our official miniplayer, auto-hiding glass HUD, and smart black-bar crop
///   (Fill -> Crop 1.22x -> Crop 1.38x -> Fit) via button or `Z` key!
public final class HeroVideoOverlayView: NSView {
    public static let shared = HeroVideoOverlayView()

    /// Simple Song (Lyrics) vs Video choice in Hero mode & Fullscreen. Defaults to `.song` (Lyrics).
    public enum HeroStageMode: String, CaseIterable {
        case song = "song"
        case video = "video"

        public static var current: HeroStageMode {
            get {
                let raw = UserDefaults.standard.string(forKey: "MooziacBridgeLab_HeroStageModeV2") ?? HeroStageMode.song.rawValue
                return HeroStageMode(rawValue: raw) ?? .song
            }
            set {
                UserDefaults.standard.set(newValue.rawValue, forKey: "MooziacBridgeLab_HeroStageModeV2")
            }
        }
    }

    public enum AspectMode: Int, CaseIterable {
        case fill = 0       // .resizeAspectFill (edge-to-edge)
        case crop21 = 1     // 1.22x zoom (removes baked-in 2.0:1 / soft cinema bars)
        case cropScope = 2  // 1.38x zoom (removes thick baked-in 2.39:1 Bollywood bars)
        case fit = 3        // .resizeAspect (original uncropped frame)

        var label: String {
            switch self {
            case .fill: return "Fill"
            case .crop21: return "Crop 1.2×"
            case .cropScope: return "Crop 1.4×"
            case .fit: return "Fit"
            }
        }
    }

    private let playerLayer = AVPlayerLayer()
    private let shimmerLayer = CAGradientLayer()
    private let loadingSpinner = NSProgressIndicator()
    private var player: AVPlayer?
    private var statusObs: NSKeyValueObservation?
    private var syncTimer: Timer?

    // Black bars baked into a video's own frames are measured once, then zoomed out of view.
    private var barOutput: AVPlayerItemVideoOutput?
    private var barTick = 0
    private var barSamples = 0
    private var barMinX = 0
    private var barMinY = 0
    private var barContentSize: CGSize = .zero
    private var barFrameSize: CGSize = .zero
    private var currentVideoId: String = ""
    private var currentMaxHeight: Int = 480
    private var inFlightVideoId: String = ""
    private var inFlightCapHeight: Int = 0
    private var loadGeneration: UInt64 = 0
    private var lastHardSyncAt: Date = .distantPast
    private var lastDriftLogAt: Date = .distantPast
    private var isVideoSeeking: Bool = false

    // Fullscreen video lyrics state: OFF by default in video mode, single-line Apple Music style when ON
    private var showFullscreenLyrics: Bool = {
        if UserDefaults.standard.object(forKey: "MooziacBridgeLab_FullscreenVideoLyrics") == nil { return false }
        return UserDefaults.standard.bool(forKey: "MooziacBridgeLab_FullscreenVideoLyrics")
    }() {
        didSet { UserDefaults.standard.set(showFullscreenLyrics, forKey: "MooziacBridgeLab_FullscreenVideoLyrics") }
    }
    private var lyricsView: FullscreenAnimatedLyricsView?
    private var fullLyricsStage: FullscreenLyricsStageView?
    private var isFullscreenLyricsMode: Bool = false
    private var lyricsBottomConstraint: NSLayoutConstraint?
    private var lyricsLoadedVideoId: String = ""
    private var lyricsRequestedVideoId: String = ""
    private var liveTrackVideoId: String {
        if let vid = BridgePlayerEngine.shared.activeQuery?.videoId, !vid.isEmpty { return vid }
        return NowPlayingManager.shared.currentState.videoId
    }
    private var lyricsLines: [LRCLine] = []
    private var hudFullLyricsBtn: NSButton?

    // Clean single-Space fullscreen overlay (zero ghost Space / zero Dock / zero black bars!)
    private var fullscreenWindow: FullscreenKeyWindow?
    private var fullscreenContainer: FullscreenVideoContainerView?
    private var fullscreenLayer: AVPlayerLayer?
    private var fsBlurGen: UInt64 = 0
    private var hudContainer: NSVisualEffectView?
    private var hudTitleLabel: NSTextField?
    private var hudMetaLabel: NSTextField?
    private var activeVideoQualityLabel: String = ""
    private var hudTimeLabel: NSTextField?
    private var hudScrubber: NSSlider?
    private var hudPlayPauseBtn: NSButton?
    private var hudFillBtn: NSButton?
    private var hudLyricsBtn: NSButton?
    private var hudHideTimer: Timer?
    private var isHudScrubbing = false
    private var aspectMode: AspectMode = .fill
    private var wasMiniplayerVisible = false
    private var cursorHidden = false
    private var isMenuBarRevealed = false
    private var menuBarHideTimer: Timer?
    private var savedPresentationOptions: NSApplication.PresentationOptions?

    private var hasNativeFullScreenWindow: Bool {
        NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.fullScreen) }
    }

    private func applyPresentationOptionsForFullscreen(_ options: NSApplication.PresentationOptions?) {
        // Avoid overwriting macOS-managed presentationOptions while another window is in a native Full Screen Space.
        if hasNativeFullScreenWindow {
            if options == nil { savedPresentationOptions = nil }
            return
        }
        if let options {
            if savedPresentationOptions == nil {
                savedPresentationOptions = NSApp.presentationOptions
            }
            NSApp.presentationOptions = options
        } else {
            NSApp.presentationOptions = savedPresentationOptions ?? []
            savedPresentationOptions = nil
        }
    }

    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var fsMouseMoveMonitor: Any?
    public private(set) var isAttached = false
    public private(set) var isFullscreen = false

    private override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Transparent background so blurred artwork (`heroAmbientImageView`) shows cleanly while loading — ZERO black flash!
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true

        // Smooth Apple-style translucent shimmer while video buffers
        shimmerLayer.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.14).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]
        shimmerLayer.locations = [0.0, 0.5, 1.0]
        shimmerLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        shimmerLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        shimmerLayer.opacity = 0.0
        layer?.addSublayer(shimmerLayer)

        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.opacity = 0.0
        layer?.addSublayer(playerLayer)

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .small
        loadingSpinner.isDisplayedWhenStopped = false
        loadingSpinner.appearance = NSAppearance(named: .darkAqua)
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(loadingSpinner)

        NSLayoutConstraint.activate([
            loadingSpinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        // Subscribe to unified LyricsManager broadcasts so Fullscreen always stays 100% synced with Hero & Menu Bar
        LyricsManager.shared.addLyricsObserver { [weak self] videoId, _, _, lines in
            DispatchQueue.main.async {
                guard let self, self.isFullscreen, !lines.isEmpty else { return }
                let curVid = BridgePlayerEngine.shared.activeQuery?.videoId ?? NowPlayingManager.shared.currentState.videoId
                if !videoId.isEmpty && !curVid.isEmpty && videoId != curVid { return }
                self.lyricsLoadedVideoId = curVid.isEmpty ? videoId : curVid
                self.lyricsLines = lines
                self.lyricsView?.setLyrics(lines)
                if self.isFullscreenLyricsMode {
                    self.fullLyricsStage?.setLyrics(lines)
                }
            }
        }

        // Double-click hero video to open fullscreen (controls live in the bottom hero controls bar!)
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, self.isAttached, !self.isFullscreen, let win = self.window, event.window === win else {
                return event
            }
            let ptInSelf = self.convert(event.locationInWindow, from: nil)
            if event.clickCount == 2 && self.bounds.contains(ptInSelf) {
                self.toggleFullscreen()
                return nil
            }
            return event
        }
    }

    private func isLoadingState(for av: AVPlayer?) -> Bool {
        guard let av, let item = av.currentItem else { return true }
        return item.status != .readyToPlay
    }

    private func updateFullscreenLoadingArtwork() {
        guard let container = fullscreenContainer else { return }
        let e = BridgePlayerEngine.shared
        let state = NowPlayingManager.shared.currentState
        let artURL = e.activeStream?.artworkUrl.isEmpty == false ? e.activeStream!.artworkUrl : state.artworkUrl
        let immediate: NSImage? = {
            if !artURL.isEmpty, let cached = AppArtworkHelper.shared.getMemoryCachedImage(forKey: artURL) { return cached }
            return StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.artworkImageView.image
        }()
        if let immediate { applyBlurredLoadingArtwork(immediate, to: container) }
        if !artURL.isEmpty, AppArtworkHelper.shared.getMemoryCachedImage(forKey: artURL) == nil, let url = URL(string: artURL) {
            let gen = fsBlurGen
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async {
                    guard let self, self.isFullscreen, gen == self.fsBlurGen, let c = self.fullscreenContainer else { return }
                    self.applyBlurredLoadingArtwork(img, to: c)
                }
            }.resume()
        }
    }

    private func applyBlurredLoadingArtwork(_ image: NSImage, to container: FullscreenVideoContainerView) {
        fsBlurGen &+= 1
        let gen = fsBlurGen
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let blurred = FullscreenLyricsStageView.makeBlurredPoster(image) ?? image
            var r = CGRect(origin: .zero, size: blurred.size)
            let cg = blurred.cgImage(forProposedRect: &r, context: nil, hints: nil)
            DispatchQueue.main.async {
                guard let self, gen == self.fsBlurGen, let cg, self.fullscreenContainer === container else { return }
                container.setLoadingBackdrop(cgImage: cg)
            }
        }
    }

    private func setVideoLoading(_ loading: Bool) {
        if loading {
            loadingSpinner.startAnimation(nil)
            shimmerLayer.opacity = 1.0
            if shimmerLayer.animation(forKey: "appleShimmer") == nil {
                let anim = CABasicAnimation(keyPath: "locations")
                anim.fromValue = [-0.6, -0.3, 0.0]
                anim.toValue = [1.0, 1.3, 1.6]
                anim.duration = 1.35
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shimmerLayer.add(anim, forKey: "appleShimmer")
            }
            if isFullscreen && !isFullscreenLyricsMode {
                updateFullscreenLoadingArtwork()
                fullscreenContainer?.setLoading(true)
            }
        } else {
            loadingSpinner.stopAnimation(nil)
            shimmerLayer.removeAnimation(forKey: "appleShimmer")
            shimmerLayer.opacity = 0.0
            fullscreenContainer?.setLoading(false)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = heroVideoFrame()
        shimmerLayer.frame = bounds
        CATransaction.commit()
    }

    public func attach(to host: NSView, videoId: String) {
        isAttached = true
        host.isHidden = false
        host.alphaValue = 1.0
        if superview !== host {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(self)
            NSLayoutConstraint.activate([
                topAnchor.constraint(equalTo: host.topAnchor),
                bottomAnchor.constraint(equalTo: host.bottomAnchor),
                leadingAnchor.constraint(equalTo: host.leadingAnchor),
                trailingAnchor.constraint(equalTo: host.trailingAnchor)
            ])
        }
        isHidden = false
        alphaValue = 1.0
        loadVideoIfNeeded(videoId: videoId, forceReload: false)
        startSyncTimer()
    }

    public func detachAndRelease() {
        guard isAttached || isFullscreen || player != nil || superview != nil else { return }
        // The Hero stage refreshes on every song change, even while hidden behind full screen.
        // Detach only the Hero surface: full screen stays open and keeps its player and sync timer.
        if isFullscreen {
            isAttached = false
            removeFromSuperview()
            return
        }
        isAttached = false
        loadGeneration &+= 1
        syncTimer?.invalidate()
        syncTimer = nil
        statusObs?.invalidate()
        statusObs = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        playerLayer.player = nil
        player = nil
        currentVideoId = ""
        loadedPlayerVideoId = ""
        inFlightVideoId = ""
        inFlightCapHeight = 0
        isVideoSeeking = false
        setVideoLoading(false)
        playerLayer.opacity = 0.0
        removeFromSuperview()
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Released native video player (0 MB)")
    }

    public func reloadForQualityChange() {
        let vid = !currentVideoId.isEmpty ? currentVideoId : (BridgePlayerEngine.shared.activeQuery?.videoId ?? "")
        guard !vid.isEmpty else { return }
        loadVideoIfNeeded(videoId: vid, forceReload: true)
    }

    // MARK: - Single-Space Cinematic Fullscreen (Video OR Full-Page Apple Music Liquid Glass Lyrics!)

    public func openFullscreenLyrics() {
        presentFullscreen(preferLyricsStage: true)
    }

    @objc public func toggleFullscreen() {
        if isFullscreen {
            closeFullscreenWindow()
            return
        }
        let preferLyrics = (HeroStageMode.current == .song)
        presentFullscreen(preferLyricsStage: preferLyrics)
    }

    public func presentFullscreen(preferLyricsStage: Bool, videoId overrideVideoId: String? = nil) {
        if let ov = overrideVideoId, !ov.isEmpty {
            pendingFullscreenVideoId = ov
            pendingFullscreenUntil = Date().addingTimeInterval(4.0)
        }
        if isFullscreen {
            if isFullscreenLyricsMode != preferLyricsStage {
                setFullscreenLyricsMode(preferLyricsStage)
            }
            if let ov = overrideVideoId, !ov.isEmpty, !preferLyricsStage {
                loadVideoIfNeeded(videoId: ov, forceReload: false)
            }
            return
        }
        let vid: String
        if let ov = overrideVideoId, !ov.isEmpty {
            vid = ov
        } else {
            vid = !currentVideoId.isEmpty ? currentVideoId : (BridgePlayerEngine.shared.activeQuery?.videoId ?? NowPlayingManager.shared.currentState.videoId)
        }
        guard !vid.isEmpty || preferLyricsStage else {
            BridgeIssueLogger.shared.warn("HERO_VIDEO", "Fullscreen requested with no active videoId")
            return
        }
        self.isFullscreenLyricsMode = preferLyricsStage

        // Hide the miniplayer panel while fullscreen is open (restored straight back on exit)
        if let panel = StatusItemManager.shared?.panel {
            wasMiniplayerVisible = panel.isVisible
            panel.orderOut(nil)
        }

        let targetScreen = window?.screen ?? NSScreen.main ?? NSScreen.screens.first!
        let fullFrame = targetScreen.frame

        let win = FullscreenKeyWindow(
            contentRect: fullFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: targetScreen
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = .black
        win.hasShadow = false
        // CRITICAL: enable mouseMoved events so moving the mouse (without clicking!) reveals HUD & top Menu Bar!
        win.acceptsMouseMovedEvents = true
        win.ignoresMouseEvents = false
        // Keep above Menu Bar (26) so Menu Bar & Dock stay 100% hidden until mouse hovers the very top edge
        win.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        win.isReleasedWhenClosed = false
        win.alphaValue = 0.0
        win.onEscape = { [weak self] in self?.closeFullscreenWindow() }

        let container = FullscreenVideoContainerView(frame: NSRect(origin: .zero, size: fullFrame.size))
        container.translatesAutoresizingMaskIntoConstraints = true
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.layer?.masksToBounds = true
        win.contentView = container

        let fsLayer = AVPlayerLayer()
        fsLayer.backgroundColor = NSColor.clear.cgColor
        fsLayer.frame = container.bounds
        fsLayer.zPosition = 2
        container.layer?.addSublayer(fsLayer)
        container.playerLayer = fsLayer
        container.onLayout = { [weak self] in self?.applyAspectMode() }
        container.onMouseMove = { [weak self] in
            guard let self, self.isFullscreen else { return }
            let screenY = NSEvent.mouseLocation.y
            let screenTop = self.fullscreenWindow?.screen?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 1050
            if screenY >= screenTop - 4 {
                self.setMenuBarRevealed(true)
            } else if screenY < screenTop - 42 && self.isMenuBarRevealed {
                self.setMenuBarRevealed(false)
            }
            self.revealHUDTemporarily()
        }

        buildFullPageLyricsStage(in: container)
        buildFullscreenLyrics(in: container)
        buildGlassHUD(in: container)
        container.bringOverlaysToFront(lyrics: fullLyricsStage, singleLine: lyricsView, hud: hudContainer)

        self.fullscreenWindow = win
        self.fullscreenContainer = container
        self.fullscreenLayer = fsLayer
        self.isFullscreen = true
        applyAspectMode()

        // Keep Dock & Menu Bar strictly hidden until mouse hovers top edge
        isMenuBarRevealed = false
        applyPresentationOptionsForFullscreen([.hideDock, .hideMenuBar])

        // Hand off live AVPlayer seamlessly (only in Video mode)
        self.playerLayer.player = nil
        fsLayer.player = isFullscreenLyricsMode ? nil : self.player
        fsLayer.isHidden = isFullscreenLyricsMode
        fullLyricsStage?.isHidden = !isFullscreenLyricsMode
        lyricsView?.isHidden = isFullscreenLyricsMode || !showFullscreenLyrics

        let switchingVideo = (!vid.isEmpty && vid != loadedPlayerVideoId)
        if switchingVideo || isLoadingState(for: player) {
            updateFullscreenLoadingArtwork()
            container.setLoading(true)
            fsLayer.opacity = 0.0
        } else {
            container.setLoading(false)
            fsLayer.opacity = 1.0
        }

        win.setFrame(fullFrame, display: true)
        win.layoutIfNeeded()
        applyAspectMode()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            win.animator().alphaValue = 1.0
        }

        // Shortcuts: Esc/F (exit), Space (play/pause), Z (Fill/Crop/Fit), L (Single-line Lyrics in video), Shift+L (Full-Page Apple Music Lyrics), Left/Right (±10s)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self, self.isFullscreen else { return ev }
            switch ev.keyCode {
            case 53, 3: self.closeFullscreenWindow(); return nil // Esc or F
            case 49: BridgePlayerEngine.shared.togglePlayPause(); self.revealHUDTemporarily(); return nil // Space
            case 6: if !self.isFullscreenLyricsMode { self.onHUDToggleFill() }; return nil // Z
            case 37:
                if ev.modifierFlags.contains(.shift) {
                    self.onHUDToggleFullLyricsStage()
                } else if !self.isFullscreenLyricsMode {
                    self.onHUDToggleLyrics()
                }
                return nil // L / Shift+L
            case 123: BridgePlayerEngine.shared.seek(to: BridgePlayerEngine.shared.exactPlaybackTime - 10); self.revealHUDTemporarily(); return nil
            case 124: BridgePlayerEngine.shared.seek(to: BridgePlayerEngine.shared.exactPlaybackTime + 10); self.revealHUDTemporarily(); return nil
            default: return ev
            }
        }

        fsMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] ev in
            guard let self, self.isFullscreen else { return ev }
            let screenY = NSEvent.mouseLocation.y
            let screenTop = self.fullscreenWindow?.screen?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 1050
            if screenY >= screenTop - 4 {
                self.setMenuBarRevealed(true)
            } else if screenY < screenTop - 42 && self.isMenuBarRevealed {
                self.setMenuBarRevealed(false)
            }
            guard ev.window === self.fullscreenWindow else { return ev }
            if ev.type == .leftMouseDown && ev.clickCount == 2 {
                self.closeFullscreenWindow()
                return nil
            }
            self.revealHUDTemporarily()
            return ev
        }

        if isFullscreenLyricsMode || showFullscreenLyrics {
            loadLyricsForFullscreen(videoId: liveTrackVideoId.isEmpty ? vid : liveTrackVideoId)
        }
        // Only build & blur the heavy Full Lyrics poster when actually in Full Lyrics mode (keeps VIDEO fullscreen instant!)
        if isFullscreenLyricsMode {
            updateFullLyricsMetadata()
        }

        updateHUDState()
        revealHUDTemporarily()
        if !isFullscreenLyricsMode && !vid.isEmpty {
            loadVideoIfNeeded(videoId: vid, forceReload: (InnerTubeStreamProvider.HeroVideoQuality.current == .auto))
        }
        startSyncTimer()
        let audioSrc = BridgePlayerEngine.shared.activeStream?.provider.badge ?? "-"
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Entered clean single-Space fullscreen (stage=\(isFullscreenLyricsMode ? "FULL_LYRICS" : "VIDEO"), vid='\(vid)', screen=\(Int(fullFrame.width))x\(Int(fullFrame.height)), actual=\(Int(win.frame.width))x\(Int(win.frame.height)), mode=\(aspectMode.label), audioSrc=\(audioSrc), videoLyrics=\(showFullscreenLyrics))")
    }

    private func applyAspectMode() {
        guard let container = fullscreenContainer, let fsLayer = fullscreenLayer else { return }
        let b = container.bounds
        let scale: CGFloat
        switch aspectMode {
        case .fill:
            fsLayer.videoGravity = .resizeAspectFill
            scale = 1.0
        case .crop21:
            fsLayer.videoGravity = .resizeAspectFill
            scale = 1.22
        case .cropScope:
            fsLayer.videoGravity = .resizeAspectFill
            scale = 1.38
        case .fit:
            fsLayer.videoGravity = .resizeAspect
            scale = 1.0
        }
        let w = b.width * scale
        let h = b.height * scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fsLayer.frame = NSRect(x: (b.width - w) * 0.5, y: (b.height - h) * 0.5, width: w, height: h)
        CATransaction.commit()
        hudFillBtn?.title = aspectMode.label
    }

    private func buildFullPageLyricsStage(in container: NSView) {
        let stage = FullscreenLyricsStageView()
        stage.translatesAutoresizingMaskIntoConstraints = false
        stage.isHidden = !isFullscreenLyricsMode
        stage.onSeekToTimestamp = { ts in
            BridgePlayerEngine.shared.seek(to: ts)
        }
        container.addSubview(stage)
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: container.topAnchor),
            stage.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        self.fullLyricsStage = stage
    }

    private func updateFullLyricsMetadata() {
        guard let stage = fullLyricsStage else { return }
        let e = BridgePlayerEngine.shared
        let state = NowPlayingManager.shared.currentState
        let title = (e.activeQuery?.title.isEmpty == false ? e.activeQuery?.title : e.activeStream?.matchedTitle) ?? state.title
        let artist = (e.activeQuery?.artist.isEmpty == false ? e.activeQuery?.artist : e.activeStream?.matchedArtist) ?? state.artist
        let qualityText: String = {
            if let s = e.activeStream, s.bitrateKbps >= 256 { return "HQ · \(s.bitrateKbps) kbps" }
            return ""
        }()
        let artURL = e.activeStream?.artworkUrl.isEmpty == false ? e.activeStream!.artworkUrl : state.artworkUrl
        let artImg: NSImage? = {
            if !artURL.isEmpty, let cached = AppArtworkHelper.shared.getMemoryCachedImage(forKey: artURL) { return cached }
            return StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.artworkImageView.image
        }()
        stage.updateTrackMetadata(
            title: title,
            artist: artist,
            qualityText: qualityText,
            artworkKey: "\(state.videoId)|\(artURL)",
            artwork: artImg
        )
        // If artwork wasn't cached yet, fetch it asynchronously
        if !artURL.isEmpty && AppArtworkHelper.shared.getMemoryCachedImage(forKey: artURL) == nil, let url = URL(string: artURL) {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async {
                    self?.fullLyricsStage?.updateTrackMetadata(
                        title: title,
                        artist: artist,
                        qualityText: qualityText,
                        artworkKey: "\(state.videoId)|\(artURL)|dl",
                        artwork: img
                    )
                }
            }.resume()
        }
    }

    /// True only when a video surface is actively visible (Hero Video or Fullscreen Video — never Lyrics/miniplayer/Settings).
    public var isVideoModeActivelyShowing: Bool {
        if isFullscreen { return !isFullscreenLyricsMode }
        return isAttached && HeroStageMode.current == .video
    }

    public func setFullscreenLyricsMode(_ enableFullLyrics: Bool) {
        isFullscreenLyricsMode = enableFullLyrics
        fullLyricsStage?.isHidden = !enableFullLyrics
        if !enableFullLyrics {
            fullscreenLayer?.isHidden = false
        }
        lyricsView?.isHidden = enableFullLyrics || !showFullscreenLyrics
        hudFillBtn?.isHidden = enableFullLyrics
        hudLyricsBtn?.isHidden = enableFullLyrics
        hudFullLyricsBtn?.title = enableFullLyrics ? "Video" : "Full Lyrics"
        hudFullLyricsBtn?.contentTintColor = enableFullLyrics ? .systemCyan : nil

        if enableFullLyrics {
            // Smoothly fade video out, then immediately pause/release decoder so CPU drops to 0%
            let activeGen = loadGeneration
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            fullscreenLayer?.opacity = 0.0
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) { [weak self] in
                guard let self, self.isFullscreenLyricsMode, self.loadGeneration == activeGen else { return }
                self.fullscreenLayer?.isHidden = true
                self.player?.pause()
                self.fullscreenLayer?.player = nil
                if !self.isAttached {
                    self.statusObs?.invalidate(); self.statusObs = nil
                    self.player?.replaceCurrentItem(with: nil)
                    self.playerLayer.player = nil
                    self.player = nil
                    self.loadedPlayerVideoId = ""
                    self.inFlightVideoId = ""
                    self.inFlightCapHeight = 0
                    self.setVideoLoading(false)
                }
            }
            updateFullLyricsMetadata()
            let vid = BridgePlayerEngine.shared.activeQuery?.videoId ?? currentVideoId
            if !vid.isEmpty { loadLyricsForFullscreen(videoId: vid) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isFullscreen, self.isFullscreenLyricsMode else { return }
                self.fullLyricsStage?.layoutSubtreeIfNeeded()
                self.fullLyricsStage?.updateTime(BridgePlayerEngine.shared.exactPlaybackTime, forceScroll: true)
            }
        } else {
            let vid = BridgePlayerEngine.shared.activeQuery?.videoId ?? currentVideoId
            fullscreenLayer?.player = player
            if let av = player, av.currentItem?.status == .readyToPlay, vid == loadedPlayerVideoId {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.20)
                fullscreenLayer?.opacity = 1.0
                CATransaction.commit()
                if BridgePlayerEngine.shared.isPlaying {
                    av.playImmediately(atRate: 1.0)
                }
            } else if !vid.isEmpty {
                loadVideoIfNeeded(videoId: vid, forceReload: false)
            }
        }
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Fullscreen stage switched → \(enableFullLyrics ? "FULL_LYRICS (audio-only, 0% video CPU)" : "VIDEO")")
        revealHUDTemporarily()
    }

    @objc private func onHUDToggleFullLyricsStage() {
        setFullscreenLyricsMode(!isFullscreenLyricsMode)
    }

    private func buildFullscreenLyrics(in container: NSView) {
        let lv = FullscreenAnimatedLyricsView()
        lv.translatesAutoresizingMaskIntoConstraints = false
        lv.isHidden = !showFullscreenLyrics
        container.addSubview(lv)

        let bottomC = lv.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -140)
        NSLayoutConstraint.activate([
            lv.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            lv.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 60),
            lv.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -60),
            bottomC
        ])
        self.lyricsView = lv
        self.lyricsBottomConstraint = bottomC
    }

    private func loadLyricsForFullscreen(videoId: String) {
        guard !videoId.isEmpty else { return }

        // 1. If we already have non-empty lyrics cached for this exact videoId, reuse immediately (0ms!)
        if videoId == lyricsLoadedVideoId && !lyricsLines.isEmpty {
            lyricsView?.setLyrics(lyricsLines)
            if isFullscreenLyricsMode { fullLyricsStage?.setLyrics(lyricsLines) }
            return
        }

        // 2. Check unified `LyricsManager.shared` active session or cache (single source of truth for Menu Bar, Hero & Fullscreen!)
        let engine = BridgePlayerEngine.shared
        let rawTitle = (engine.activeQuery?.title.isEmpty == false ? engine.activeQuery?.title : engine.activeStream?.matchedTitle) ?? NowPlayingManager.shared.currentState.title
        let rawArtist = (engine.activeQuery?.artist.isEmpty == false ? engine.activeQuery?.artist : engine.activeStream?.matchedArtist) ?? NowPlayingManager.shared.currentState.artist
        let cleanTitle = LyricsManager.cleanSongInfo(rawTitle)
        let cleanArtist = LyricsManager.cleanSongInfo(rawArtist)
        let dur = engine.duration > 0 ? engine.duration : (engine.activeQuery?.durationSec ?? 0)
        guard !cleanTitle.isEmpty else { return }
        lyricsRequestedVideoId = videoId

        if let shared = LyricsManager.shared.currentLRCLinesFor(videoId: videoId, trackID: videoId, title: cleanTitle, artist: cleanArtist, duration: dur), !shared.isEmpty {
            self.lyricsLoadedVideoId = videoId
            self.lyricsLines = shared
            self.lyricsView?.setLyrics(shared)
            if self.isFullscreenLyricsMode { self.fullLyricsStage?.setLyrics(shared) }
            BridgeIssueLogger.shared.info("LYRICS", "Fullscreen reused unified LyricsManager (\(shared.count) lines) vid='\(videoId)'")
            return
        }

        // Do NOT lock `lyricsLoadedVideoId` before non-empty lines arrive (prevents permanent empty cache!)
        self.lyricsLines = []
        self.lyricsView?.clear()
        if isFullscreenLyricsMode { fullLyricsStage?.clearLyrics(message: "♪  Loading lyrics…") }

        LyricsManager.shared.fetchLyrics(
            artist: cleanArtist,
            title: cleanTitle,
            duration: dur,
            trackID: videoId,
            videoId: videoId
        ) { [weak self] _, lines in
            DispatchQueue.main.async {
                guard let self else { return }
                let curVid = BridgePlayerEngine.shared.activeQuery?.videoId ?? NowPlayingManager.shared.currentState.videoId
                guard curVid == videoId else { return }
                if !lines.isEmpty {
                    self.lyricsLoadedVideoId = videoId
                    self.lyricsLines = lines
                    self.lyricsView?.setLyrics(lines)
                    if self.isFullscreenLyricsMode { self.fullLyricsStage?.setLyrics(lines) }
                    BridgeIssueLogger.shared.info("LYRICS", "Fullscreen loaded \(lines.count) synced lines for '\(cleanTitle)' (vid='\(videoId)')")
                } else if self.isFullscreenLyricsMode {
                    self.fullLyricsStage?.clearLyrics(message: "♪  No synced lyrics for this track")
                }
            }
        }
    }

    private func buildGlassHUD(in container: NSView) {
        let hud = NSVisualEffectView()
        hud.material = .hudWindow
        hud.blendingMode = .withinWindow
        hud.state = .active
        hud.wantsLayer = true
        hud.layer?.cornerRadius = 18
        hud.layer?.masksToBounds = true
        hud.layer?.borderWidth = 1
        hud.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        hud.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hud)

        let titleLbl = NSTextField(labelWithString: BridgePlayerEngine.shared.activeQuery?.title ?? "")
        titleLbl.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLbl.textColor = .white
        titleLbl.lineBreakMode = .byTruncatingTail

        let metaLbl = NSTextField(labelWithString: InnerTubeStreamProvider.HeroVideoQuality.current.displayName)
        metaLbl.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        metaLbl.textColor = NSColor.white.withAlphaComponent(0.72)

        let scrubber = NSSlider(value: 0, minValue: 0, maxValue: 1, target: self, action: #selector(onHUDScrub))
        scrubber.isContinuous = true

        let timeLbl = NSTextField(labelWithString: "0:00 / 0:00")
        timeLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        timeLbl.textColor = NSColor.white.withAlphaComponent(0.82)

        let prevBtn = makeHUDButton(symbol: "backward.fill", action: #selector(onHUDPrev))
        let playBtn = makeHUDButton(symbol: "pause.fill", action: #selector(onHUDPlayPause), pointSize: 17)
        let nextBtn = makeHUDButton(symbol: "forward.fill", action: #selector(onHUDNext))

        let lyricsBtn = NSButton(title: showFullscreenLyrics ? "Lyrics ON" : "Lyrics", target: self, action: #selector(onHUDToggleLyrics))
        lyricsBtn.bezelStyle = .rounded
        lyricsBtn.controlSize = .small
        lyricsBtn.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        lyricsBtn.contentTintColor = showFullscreenLyrics ? .systemCyan : nil
        lyricsBtn.toolTip = "Toggle single-line Apple Music lyrics in fullscreen (L)"

        let fillBtn = NSButton(title: aspectMode.label, target: self, action: #selector(onHUDToggleFill))
        fillBtn.bezelStyle = .rounded
        fillBtn.controlSize = .small
        fillBtn.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        fillBtn.toolTip = "Cycle Fill / Crop 1.2× / Crop 1.4× / Fit (Z)"

        let exitBtn = makeHUDButton(symbol: "arrow.down.right.and.arrow.up.left", action: #selector(toggleFullscreen), pointSize: 13)
        exitBtn.toolTip = "Exit Fullscreen (Esc)"

        let topRow = NSStackView(views: [titleLbl, NSView(), metaLbl])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY

        let fullLyricsBtn = NSButton(title: isFullscreenLyricsMode ? "Video" : "Full Lyrics", target: self, action: #selector(onHUDToggleFullLyricsStage))
        fullLyricsBtn.bezelStyle = .rounded
        fullLyricsBtn.controlSize = .small
        fullLyricsBtn.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        fullLyricsBtn.contentTintColor = isFullscreenLyricsMode ? .systemCyan : nil
        fullLyricsBtn.toolTip = "Switch between Fullscreen Video & Apple Music Full-Page Lyrics (Shift+L)"

        lyricsBtn.isHidden = isFullscreenLyricsMode
        fillBtn.isHidden = isFullscreenLyricsMode

        let ctrlRow = NSStackView(views: [prevBtn, playBtn, nextBtn, scrubber, timeLbl, lyricsBtn, fillBtn, fullLyricsBtn, exitBtn])
        ctrlRow.orientation = .horizontal
        ctrlRow.alignment = .centerY
        ctrlRow.spacing = 10
        timeLbl.setContentHuggingPriority(.required, for: .horizontal)
        lyricsBtn.setContentHuggingPriority(.required, for: .horizontal)
        fillBtn.setContentHuggingPriority(.required, for: .horizontal)
        fullLyricsBtn.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [topRow, ctrlRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 20, bottom: 14, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        hud.addSubview(stack)

        let prefWidth = hud.widthAnchor.constraint(equalToConstant: 880)
        prefWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            hud.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -32),
            hud.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            prefWidth,
            hud.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            hud.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: hud.topAnchor),
            stack.leadingAnchor.constraint(equalTo: hud.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: hud.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: hud.bottomAnchor),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            ctrlRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40)
        ])

        self.hudContainer = hud
        self.hudTitleLabel = titleLbl
        self.hudMetaLabel = metaLbl
        self.hudScrubber = scrubber
        self.hudTimeLabel = timeLbl
        self.hudPlayPauseBtn = playBtn
        self.hudFillBtn = fillBtn
        self.hudLyricsBtn = lyricsBtn
        self.hudFullLyricsBtn = fullLyricsBtn
    }

    @objc private func onHUDToggleLyrics() {
        showFullscreenLyrics.toggle()
        lyricsView?.isHidden = !showFullscreenLyrics
        hudLyricsBtn?.title = showFullscreenLyrics ? "Lyrics ON" : "Lyrics"
        hudLyricsBtn?.contentTintColor = showFullscreenLyrics ? .systemCyan : nil
        if showFullscreenLyrics {
            loadLyricsForFullscreen(videoId: liveTrackVideoId)
        }
        BridgeIssueLogger.shared.info("LYRICS", "Fullscreen video single-line lyrics toggled → \(showFullscreenLyrics)")
        revealHUDTemporarily()
    }

    @objc private func onHUDToggleFill() {
        let nextRaw = (aspectMode.rawValue + 1) % AspectMode.allCases.count
        aspectMode = AspectMode(rawValue: nextRaw) ?? .fill
        applyAspectMode()
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Fullscreen aspect mode → \(aspectMode.label)")
        revealHUDTemporarily()
    }

    private func makeHUDButton(symbol: String, action: Selector, pointSize: CGFloat = 14) -> NSButton {
        let btn = NSButton()
        btn.isBordered = false
        btn.target = self
        btn.action = action
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        btn.contentTintColor = .white
        return btn
    }

    private func revealHUDTemporarily() {
        setCursorHidden(false)
        if let hud = hudContainer, hud.alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                hud.animator().alphaValue = 1.0
                self.lyricsBottomConstraint?.animator().constant = -140
            }
        } else {
            lyricsBottomConstraint?.constant = -140
        }
        hudHideTimer?.invalidate()
        hudHideTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { [weak self] _ in
            guard let self, self.isFullscreen, !self.isHudScrubbing else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                self.hudContainer?.animator().alphaValue = 0.0
                self.lyricsBottomConstraint?.animator().constant = -44
            }
            self.setCursorHidden(true)
        }
    }

    private func setCursorHidden(_ hide: Bool) {
        if hide && !cursorHidden {
            NSCursor.hide()
            cursorHidden = true
        } else if !hide && cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
    }

    private func updateHUDState() {
        guard isFullscreen else { return }
        let e = BridgePlayerEngine.shared
        hudTitleLabel?.stringValue = e.activeQuery?.title ?? ""
        let t = e.exactPlaybackTime
        if !isHudScrubbing {
            hudScrubber?.maxValue = max(1, e.duration)
            hudScrubber?.doubleValue = min(max(1, e.duration), t)
        }
        hudTimeLabel?.stringValue = "\(fmtTime(t)) / \(fmtTime(e.duration))"
        hudLyricsBtn?.title = showFullscreenLyrics ? "Lyrics ON" : "Lyrics"
        hudLyricsBtn?.contentTintColor = showFullscreenLyrics ? .systemCyan : nil
        if isFullscreenLyricsMode {
            hudMetaLabel?.stringValue = "Lyrics"
        } else if let av = player {
            let sz = av.currentItem?.presentationSize ?? .zero
            if !activeVideoQualityLabel.isEmpty && sz.height > 0 {
                hudMetaLabel?.stringValue = "\(activeVideoQualityLabel) · \(Int(sz.width))×\(Int(sz.height))"
            } else if !activeVideoQualityLabel.isEmpty {
                hudMetaLabel?.stringValue = activeVideoQualityLabel
            } else {
                hudMetaLabel?.stringValue = sz.height > 0 ? "\(Int(sz.width))×\(Int(sz.height))" : ""
            }
        } else {
            hudMetaLabel?.stringValue = ""
        }
        if isFullscreenLyricsMode {
            fullLyricsStage?.updateTime(t)
        } else if showFullscreenLyrics {
            lyricsView?.updateTime(t)
        }
        let sym = e.isPlaying ? "pause.fill" : "play.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        hudPlayPauseBtn?.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }

    @objc private func onHUDPlayPause() {
        BridgePlayerEngine.shared.togglePlayPause()
        updateHUDState()
        revealHUDTemporarily()
    }

    @objc private func onHUDPrev() {
        BridgePlayerEngine.shared.playPrevious()
        revealHUDTemporarily()
    }

    @objc private func onHUDNext() {
        BridgePlayerEngine.shared.playNext()
        revealHUDTemporarily()
    }

    @objc private func onHUDScrub() {
        guard let slider = hudScrubber, let ev = NSApp.currentEvent else { return }
        if ev.type == .leftMouseUp {
            isHudScrubbing = false
            BridgePlayerEngine.shared.seek(to: slider.doubleValue)
            revealHUDTemporarily()
        } else {
            isHudScrubbing = true
            hudTimeLabel?.stringValue = "\(fmtTime(slider.doubleValue)) / \(fmtTime(BridgePlayerEngine.shared.duration))"
        }
    }

    private func setMenuBarRevealed(_ show: Bool) {
        guard show != isMenuBarRevealed, let win = fullscreenWindow else { return }
        isMenuBarRevealed = show
        menuBarHideTimer?.invalidate()
        menuBarHideTimer = nil
        if show {
            setCursorHidden(false)
            win.level = NSWindow.Level(rawValue: 21) // Above Dock (20), below Menu Bar (24)
            applyPresentationOptionsForFullscreen([.hideDock])
            // Auto-hide fallback in case mouse moves onto another app's menu bar item
            menuBarHideTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
                guard let self, self.isFullscreen, self.isMenuBarRevealed else {
                    self?.menuBarHideTimer?.invalidate()
                    self?.menuBarHideTimer = nil
                    return
                }
                let screenTop = self.fullscreenWindow?.screen?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 1050
                if NSEvent.mouseLocation.y < screenTop - 42 && NSApp.isActive {
                    self.setMenuBarRevealed(false)
                }
            }
        } else {
            applyPresentationOptionsForFullscreen([.hideDock, .hideMenuBar])
            win.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        }
    }

    private func closeFullscreenWindow() {
        menuBarHideTimer?.invalidate(); menuBarHideTimer = nil
        isMenuBarRevealed = false
        hudHideTimer?.invalidate(); hudHideTimer = nil
        setCursorHidden(false)
        if let km = keyMonitor { NSEvent.removeMonitor(km); keyMonitor = nil }
        if let mm = fsMouseMoveMonitor { NSEvent.removeMonitor(mm); fsMouseMoveMonitor = nil }
        applyPresentationOptionsForFullscreen(nil)

        guard let win = fullscreenWindow else {
            isFullscreen = false
            return
        }
        isFullscreen = false
        let closingWin = win
        self.fullscreenWindow = nil
        self.fullscreenContainer = nil
        self.fullscreenLayer?.player = nil
        self.fullscreenLayer = nil
        self.hudContainer = nil
        self.hudFillBtn = nil
        self.hudLyricsBtn = nil
        self.hudFullLyricsBtn = nil
        self.lyricsView = nil
        self.fullLyricsStage = nil
        self.lyricsBottomConstraint = nil
        isFullscreenLyricsMode = false

        // Restore miniplayer IMMEDIATELY on the exact same Space — zero ghost screen!
        if wasMiniplayerVisible, let sim = StatusItemManager.shared, let btn = sim.statusItem.button {
            sim.showPanel(btn)
        }
        if isAttached {
            playerLayer.player = player
            if player?.currentItem?.status == .readyToPlay {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                playerLayer.opacity = 1.0
                CATransaction.commit()
            }
            if InnerTubeStreamProvider.HeroVideoQuality.current == .auto, !currentVideoId.isEmpty {
                loadVideoIfNeeded(videoId: currentVideoId, forceReload: true)
            }
        } else {
            detachAndRelease()
            // Only re-attach an expanded Hero stage if the miniplayer panel is actually visible.
            if StatusItemManager.shared?.panel?.isVisible == true {
                StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.updateVisualStageContent(state: NowPlayingManager.shared.currentState)
            }
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            closingWin.animator().alphaValue = 0.0
        }, completionHandler: {
            closingWin.orderOut(nil)
            closingWin.contentView = nil
        })

        BridgeIssueLogger.shared.info("HERO_VIDEO", "Exited clean single-Space fullscreen & restored miniplayer")
    }

    /// Event-driven track switch called immediately by `BridgePlayerEngine.play(...)`.
    /// Releases stale video/lyrics cleanly and starts loading the new song's video & lyrics at 0ms.
    public func handleTrackChanged(to newVideoId: String) {
        guard !newVideoId.isEmpty, (isAttached || isFullscreen) else { return }
        if newVideoId == pendingFullscreenVideoId {
            pendingFullscreenVideoId = ""
            pendingFullscreenUntil = .distantPast
        }
        if newVideoId != loadedPlayerVideoId {
            // Stop stale video immediately so old frames never keep playing behind a new song!
            if !isFullscreenLyricsMode {
                loadVideoIfNeeded(videoId: newVideoId, forceReload: true)
            } else {
                loadGeneration &+= 1
                statusObs?.invalidate(); statusObs = nil
                player?.pause()
                player?.replaceCurrentItem(with: nil)
                playerLayer.player = nil
                fullscreenLayer?.player = nil
                player = nil
                loadedPlayerVideoId = ""
                currentVideoId = ""
                inFlightVideoId = ""
                inFlightCapHeight = 0
            }
        }
        if isFullscreen {
            if isFullscreenLyricsMode || showFullscreenLyrics {
                loadLyricsForFullscreen(videoId: newVideoId)
            }
            if isFullscreenLyricsMode {
                updateFullLyricsMetadata()
            }
        }
    }

    private var loadedPlayerVideoId: String = ""
    private var pendingFullscreenVideoId: String = ""
    private var pendingFullscreenUntil: Date = .distantPast

    public func loadVideoIfNeeded(videoId: String, forceReload: Bool = false) {
        let capHeight = InnerTubeStreamProvider.HeroVideoQuality.current.maxHeight(isFullscreen: isFullscreen)
        if !forceReload, videoId == loadedPlayerVideoId, capHeight == currentMaxHeight, player != nil { return }
        // Deduplicate back-to-back attach() calls while a fetch for this exact (videoId, capHeight) is already running
        if !forceReload, videoId == inFlightVideoId, capHeight == inFlightCapHeight { return }
        guard (isAttached && !isFullscreen) || (isFullscreen && !isFullscreenLyricsMode), !videoId.isEmpty else { return }

        currentVideoId = videoId
        currentMaxHeight = capHeight
        inFlightVideoId = videoId
        inFlightCapHeight = capHeight
        isVideoSeeking = false
        loadGeneration &+= 1
        let gen = loadGeneration

        // Stop old video right away when switching to a different videoId
        if videoId != loadedPlayerVideoId {
            statusObs?.invalidate(); statusObs = nil
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            playerLayer.player = nil
            fullscreenLayer?.player = nil
            player = nil
            loadedPlayerVideoId = ""
        }

        setVideoLoading(true)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        playerLayer.opacity = 0.0
        fullscreenLayer?.opacity = 0.0
        CATransaction.commit()
        hudMetaLabel?.stringValue = "Loading…"
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Fetching video vid='\(videoId)' cap=\(capHeight)p fullscreen=\(isFullscreen)")

        Task { [weak self] in
            let activeQuery = BridgePlayerEngine.shared.activeQuery
            let npState = NowPlayingManager.shared.currentState
            let trackTitle = (activeQuery?.videoId == videoId && !(activeQuery?.title.isEmpty ?? true)) ? (activeQuery?.title ?? "") : npState.title
            let trackArtist = (activeQuery?.videoId == videoId && !(activeQuery?.artist.isEmpty ?? true)) ? (activeQuery?.artist ?? "") : npState.artist
            let trackDur = (activeQuery?.videoId == videoId && (activeQuery?.durationSec ?? 0) > 0) ? (activeQuery?.durationSec ?? 0) : npState.duration

            guard let resolved = await InnerTubeStreamProvider.shared.resolveVideoStreamForTrack(
                videoId: videoId,
                title: trackTitle,
                artist: trackArtist,
                durationSec: trackDur,
                maxHeight: capHeight,
                bypassCache: forceReload
            ) else {
                await MainActor.run {
                    guard let self, gen == self.loadGeneration else { return }
                    self.inFlightVideoId = ""
                    self.inFlightCapHeight = 0
                    self.setVideoLoading(false)
                    self.hudMetaLabel?.stringValue = "No video available"
                    BridgeIssueLogger.shared.warn("HERO_VIDEO", "No video found for vid='\(videoId)'")
                }
                return
            }
            let res = resolved.result
            if resolved.upgradedFromATV {
                BridgeIssueLogger.shared.info("HERO_VIDEO", "Upgraded ATV vid='\(videoId)' → official MV vid='\(resolved.resolvedVideoId)' (\(res.label), \(res.width)x\(res.height))")
            }
            await MainActor.run {
                guard let self, gen == self.loadGeneration, (self.isAttached || self.isFullscreen) else { return }
                self.inFlightVideoId = ""
                self.inFlightCapHeight = 0
                let oldPlayer = self.player
                let opts: [String: Any] = res.headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": res.headers]
                let asset = AVURLAsset(url: res.url, options: opts)
                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = capHeight >= 1440 ? 4.0 : 2.5
                self.startBarDetection(on: item)
                let av = AVPlayer(playerItem: item)
                // Keep buffering guard enabled on cold start so video starts cleanly without 1s stutter/freeze.
                av.automaticallyWaitsToMinimizeStalling = true
                av.isMuted = true
                av.actionAtItemEnd = .pause

                self.statusObs?.invalidate()
                oldPlayer?.pause()
                oldPlayer?.replaceCurrentItem(with: nil)

                self.player = av
                self.loadedPlayerVideoId = videoId
                self.currentVideoId = videoId
                if self.isFullscreen {
                    self.fullscreenLayer?.player = av
                    self.playerLayer.player = nil
                    self.applyAspectMode()
                } else {
                    self.playerLayer.player = av
                    self.layoutSubtreeIfNeeded()
                    self.playerLayer.frame = self.heroVideoFrame()
                }

                let startedAt = Date()
                let label = res.label
                self.statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                    DispatchQueue.main.async {
                        guard let self, gen == self.loadGeneration else { return }
                        if it.status == .readyToPlay {
                            let sz = it.presentationSize
                            let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
                            BridgeIssueLogger.shared.info("HERO_VIDEO", "READY (\(label)) in \(ms)ms size=\(Int(sz.width))x\(Int(sz.height))")
                            // Seek to LIVE exactPlaybackTime BEFORE fading video in (eliminates 0:00 freeze/jump lag!).
                            let liveT = BridgePlayerEngine.shared.exactPlaybackTime
                            self.isVideoSeeking = true
                            self.lastHardSyncAt = Date()
                            let fastTol = CMTime(seconds: 0.15, preferredTimescale: 600)
                            av.seek(to: CMTime(seconds: max(0, liveT), preferredTimescale: 600), toleranceBefore: fastTol, toleranceAfter: fastTol) { [weak self] _ in
                                DispatchQueue.main.async {
                                    guard let self, gen == self.loadGeneration else { return }
                                    self.isVideoSeeking = false
                                    self.lastHardSyncAt = Date()
                                    self.setVideoLoading(false)
                                    // Trust user play intent (`isPlaying`), NOT transient buffering state after seek!
                                    if BridgePlayerEngine.shared.isPlaying {
                                        av.play()
                                    } else {
                                        av.pause()
                                    }
                                    // Smooth Apple Music fade-in only AFTER keyframe at liveT is ready.
                                    CATransaction.begin()
                                    CATransaction.setAnimationDuration(0.24)
                                    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                                    self.playerLayer.opacity = 1.0
                                    self.fullscreenLayer?.opacity = 1.0
                                    CATransaction.commit()
                                }
                            }
                        } else if it.status == .failed {
                            let errMsg = it.error?.localizedDescription ?? "unknown"
                            BridgeIssueLogger.shared.error("HERO_VIDEO", "FAILED (\(label)) err='\(errMsg)'")
                            self.setVideoLoading(false)
                            self.hudMetaLabel?.stringValue = "Video error"
                        }
                    }
                }

                self.activeVideoQualityLabel = res.label
                self.hudMetaLabel?.stringValue = res.label
                BridgePlayerEngine.shared.onLogEvent?("[HERO VIDEO] \(res.label) (muted over Bridge audio)")
            }
        }
    }

    /// Synchronous 0ms play/pause mirror called directly by BridgePlayerEngine (no timer lag!).
    public func setPlayingImmediately(_ playing: Bool, at seconds: Double) {
        guard let av = player, (isAttached || isFullscreen), !isFullscreenLyricsMode else { return }
        if playing {
            if av.rate < 0.01 {
                av.playImmediately(atRate: 1.0)
            }
            let vTime = CMTimeGetSeconds(av.currentTime())
            if vTime.isFinite && abs(vTime - seconds) > 0.6 {
                let fastTol = CMTime(seconds: 0.15, preferredTimescale: 600)
                av.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: fastTol, toleranceAfter: fastTol)
            }
        } else {
            av.pause()
        }
    }

    /// Immediately locks video to a scrubbed timestamp with fast tolerance.
    public func syncNow(to seconds: Double) {
        guard let av = player, (isAttached || isFullscreen) else { return }
        isVideoSeeking = true
        lastHardSyncAt = Date()
        let fastTol = CMTime(seconds: 0.12, preferredTimescale: 600)
        av.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: fastTol, toleranceAfter: fastTol) { [weak self] _ in
            DispatchQueue.main.async {
                self?.isVideoSeeking = false
                if BridgePlayerEngine.shared.isPlaying {
                    av.playImmediately(atRate: 1.0)
                }
            }
        }
        lyricsView?.updateTime(seconds)
    }

    // MARK: - Baked-in Black Bar Removal (hero only)

    private func startBarDetection(on item: AVPlayerItem) {
        barTick = 0
        barSamples = 0
        barContentSize = .zero
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        barOutput = output
        needsLayout = true
    }

    /// Frame that makes the real picture (without black bars) cover the hero box.
    private func heroVideoFrame() -> CGRect {
        let c = barContentSize, f = barFrameSize
        guard c.width > 0, c.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let full = max(bounds.width / f.width, bounds.height / f.height)
        let cropped = max(bounds.width / c.width, bounds.height / c.height)
        let zoom = max(1, cropped / full)
        return bounds.insetBy(dx: -bounds.width * (zoom - 1) / 2, dy: -bounds.height * (zoom - 1) / 2)
    }

    /// Runs once a second until 5 usable frames are seen, keeping the smallest bar found.
    private func sampleBlackBars() {
        guard let output = barOutput, let item = player?.currentItem, !isFullscreen else { return }
        barTick += 1
        guard barTick % 10 == 0 else { return }
        if let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil),
           let bars = Self.blackBars(in: buffer) {
            barMinX = barSamples == 0 ? bars.x : min(barMinX, bars.x)
            barMinY = barSamples == 0 ? bars.y : min(barMinY, bars.y)
            barSamples += 1
            barFrameSize = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        }
        guard barSamples >= 5 || barTick >= 300 else { return }
        if barSamples >= 5, barMinX > 2 || barMinY > 2 {
            // Two extra pixels hide the soft edge left by video compression.
            let x = barMinX > 2 ? barMinX + 2 : 0
            let y = barMinY > 2 ? barMinY + 2 : 0
            barContentSize = CGSize(width: barFrameSize.width - CGFloat(2 * x), height: barFrameSize.height - CGFloat(2 * y))
            needsLayout = true
        }
        item.remove(output)
        barOutput = nil
    }

    /// Symmetrical bar thickness in pixels, or nil when the frame is too dark to judge.
    private static func blackBars(in buffer: CVPixelBuffer) -> (x: Int, y: Int)? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 64, height > 64 else { return nil }
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        func isDark(_ x: Int, _ y: Int) -> Bool {
            let p = y * stride + x * 4
            return pixels[p] < 24 && pixels[p + 1] < 24 && pixels[p + 2] < 24
        }
        func rowIsBar(_ y: Int) -> Bool { (0..<48).allSatisfy { isDark($0 * (width - 1) / 47, y) } }
        func columnIsBar(_ x: Int) -> Bool { (0..<48).allSatisfy { isDark(x, $0 * (height - 1) / 47) } }
        func thickness(limit: Int, _ isBar: (Int) -> Bool) -> Int {
            var n = 0
            while n < limit && isBar(n) { n += 1 }
            return n
        }

        let limitY = height * 3 / 10, limitX = width * 3 / 10
        let top = thickness(limit: limitY) { rowIsBar($0) }
        let bottom = thickness(limit: limitY) { rowIsBar(height - 1 - $0) }
        let left = thickness(limit: limitX) { columnIsBar($0) }
        let right = thickness(limit: limitX) { columnIsBar(width - 1 - $0) }
        if max(top, bottom) >= limitY || max(left, right) >= limitX { return nil }
        return (min(left, right), min(top, bottom))
    }

    private func startSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, (self.isAttached || self.isFullscreen) else { return }
            self.sampleBlackBars()
            let engine = BridgePlayerEngine.shared
            if let activeVid = engine.activeQuery?.videoId, !activeVid.isEmpty,
               !self.isFullscreenLyricsMode,
               activeVid != self.loadedPlayerVideoId,
               activeVid != self.inFlightVideoId {
                // Don't snap back to the old track's video while a freshly clicked Music Video is resolving audio.
                let waitingForClickedVideo = !self.pendingFullscreenVideoId.isEmpty && Date() < self.pendingFullscreenUntil && activeVid != self.pendingFullscreenVideoId
                if !waitingForClickedVideo {
                    self.handleTrackChanged(to: activeVid)
                }
            }
            // Safety net: reload full screen lyrics whenever the playing track differs from the one shown
            if self.isFullscreen && (self.isFullscreenLyricsMode || self.showFullscreenLyrics) {
                let liveVid = self.liveTrackVideoId
                if !liveVid.isEmpty && liveVid != self.lyricsRequestedVideoId {
                    self.loadLyricsForFullscreen(videoId: liveVid)
                    if self.isFullscreenLyricsMode { self.updateFullLyricsMetadata() }
                }
            }
            self.updateHUDState()
            if self.isFullscreen && self.isFullscreenLyricsMode { return }
            guard let av = self.player, av.currentItem?.status == .readyToPlay, !self.isVideoSeeking else { return }

            // Pause ONLY when the user paused (`!engine.isPlaying`). Never leave video stuck paused after seek/buffering!
            guard engine.isPlaying else {
                if av.rate > 0.01 { av.pause() }
                return
            }

            // If audio is still briefly buffering after a seek, keep video paused only momentarily; once advancing, force play!
            guard engine.isAudioActuallyPlaying else { return }
            if av.rate < 0.01 {
                av.playImmediately(atRate: 1.0)
            }

            let target = engine.exactPlaybackTime
            let vTime = CMTimeGetSeconds(av.currentTime())
            guard vTime.isFinite else { return }
            let drift = vTime - target // + = video ahead, - = video behind
            let absDrift = abs(drift)

            if absDrift > 0.55 && Date().timeIntervalSince(self.lastHardSyncAt) > 1.4 {
                self.isVideoSeeking = true
                self.lastHardSyncAt = Date()
                if Date().timeIntervalSince(self.lastDriftLogAt) > 2.0 {
                    self.lastDriftLogAt = Date()
                    BridgeIssueLogger.shared.info("HERO_VIDEO", "SYNC_SEEK drift=\(String(format: "%+.2f", drift))s audioSrc=\(engine.activeStream?.provider.badge ?? "-")")
                }
                // Use keyframe-friendly 0.15s tolerance to avoid 1080p GOP decode freeze/stutter!
                let fastTol = CMTime(seconds: 0.15, preferredTimescale: 600)
                av.seek(to: CMTime(seconds: max(0, target), preferredTimescale: 600), toleranceBefore: fastTol, toleranceAfter: fastTol) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.isVideoSeeking = false
                        if BridgePlayerEngine.shared.isPlaying {
                            av.playImmediately(atRate: 1.0)
                        }
                    }
                }
            } else if absDrift > 0.08 {
                // Smooth rate micro-nudge (zero stutter, zero dropped frames!)
                let nudge: Float = drift > 0 ? 0.95 : 1.05
                if abs(av.rate - nudge) > 0.01 { av.rate = nudge }
            } else {
                if abs(av.rate - 1.0) > 0.01 { av.rate = 1.0 }
            }
        }
    }

    private func fmtTime(_ sec: Double) -> String {
        guard sec.isFinite && sec >= 0 else { return "0:00" }
        let n = Int(sec)
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}

private final class FullscreenKeyWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private final class FullscreenVideoContainerView: NSView {
    weak var playerLayer: AVPlayerLayer?
    var onLayout: (() -> Void)?
    var onMouseMove: (() -> Void)?

    private let loadingBgLayer = CALayer()
    private let loadingScrimLayer = CALayer()
    private let loadingShimmerLayer = CAGradientLayer()
    private let loadingSpinner = NSProgressIndicator()
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true

        loadingBgLayer.contentsGravity = .resizeAspectFill
        loadingBgLayer.masksToBounds = true
        loadingBgLayer.opacity = 0.0
        loadingBgLayer.zPosition = 0
        layer?.addSublayer(loadingBgLayer)

        loadingScrimLayer.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
        loadingScrimLayer.opacity = 0.0
        loadingScrimLayer.zPosition = 1
        layer?.addSublayer(loadingScrimLayer)

        loadingShimmerLayer.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.12).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ]
        loadingShimmerLayer.locations = [0.0, 0.5, 1.0]
        loadingShimmerLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        loadingShimmerLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        loadingShimmerLayer.opacity = 0.0
        loadingShimmerLayer.zPosition = 4
        layer?.addSublayer(loadingShimmerLayer)

        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .regular
        loadingSpinner.isDisplayedWhenStopped = false
        loadingSpinner.appearance = NSAppearance(named: .darkAqua)
        loadingSpinner.wantsLayer = true
        loadingSpinner.layer?.zPosition = 4
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(loadingSpinner)

        NSLayoutConstraint.activate([
            loadingSpinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            loadingSpinner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func bringOverlaysToFront(lyrics: NSView?, singleLine: NSView?, hud: NSView?) {
        lyrics?.layer?.zPosition = 5
        singleLine?.layer?.zPosition = 6
        hud?.layer?.zPosition = 10
    }

    func setLoadingBackdrop(cgImage: CGImage) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.30)
        loadingBgLayer.contents = cgImage
        CATransaction.commit()
    }

    func setLoading(_ loading: Bool) {
        if loading {
            loadingSpinner.startAnimation(nil)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.20)
            loadingBgLayer.opacity = 1.0
            loadingScrimLayer.opacity = 1.0
            loadingShimmerLayer.opacity = 1.0
            CATransaction.commit()
            if loadingShimmerLayer.animation(forKey: "fsShimmer") == nil {
                let anim = CABasicAnimation(keyPath: "locations")
                anim.fromValue = [-0.6, -0.3, 0.0]
                anim.toValue = [1.0, 1.3, 1.6]
                anim.duration = 1.4
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                loadingShimmerLayer.add(anim, forKey: "fsShimmer")
            }
        } else {
            loadingSpinner.stopAnimation(nil)
            loadingShimmerLayer.removeAnimation(forKey: "fsShimmer")
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.30)
            loadingBgLayer.opacity = 0.0
            loadingScrimLayer.opacity = 0.0
            loadingShimmerLayer.opacity = 0.0
            CATransaction.commit()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMove?()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseMove?()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        loadingBgLayer.frame = bounds.insetBy(dx: -60, dy: -60)
        loadingScrimLayer.frame = bounds
        loadingShimmerLayer.frame = bounds
        CATransaction.commit()
        onLayout?()
    }
}

/// Apple Music-style single-line animated lyrics overlay for fullscreen movie mode.
/// Shows ONLY the single active line with word-by-word glow highlight and smooth fade/pop transition.
private final class FullscreenAnimatedLyricsView: NSView {
    private let currentLabel = NSTextField(labelWithString: "")
    private let bgCard = NSVisualEffectView()

    private var lines: [LRCLine] = []
    private var lastRenderedIndex: Int = -999
    private var lastRenderedWordIndex: Int = -999

    private let activeFont = NSFont.systemFont(ofSize: 30, weight: .bold)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        bgCard.material = .hudWindow
        bgCard.blendingMode = .withinWindow
        bgCard.state = .active
        bgCard.wantsLayer = true
        bgCard.layer?.cornerRadius = 16
        bgCard.layer?.masksToBounds = true
        bgCard.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        bgCard.layer?.borderWidth = 0.75
        bgCard.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        bgCard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgCard)

        currentLabel.alignment = .center
        currentLabel.maximumNumberOfLines = 1
        currentLabel.usesSingleLineMode = true
        currentLabel.lineBreakMode = .byTruncatingTail
        currentLabel.wantsLayer = true
        currentLabel.font = activeFont
        currentLabel.textColor = .white
        currentLabel.translatesAutoresizingMaskIntoConstraints = false
        bgCard.addSubview(currentLabel)

        NSLayoutConstraint.activate([
            bgCard.topAnchor.constraint(equalTo: topAnchor),
            bgCard.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgCard.trailingAnchor.constraint(equalTo: trailingAnchor),
            currentLabel.topAnchor.constraint(equalTo: bgCard.topAnchor, constant: 10),
            currentLabel.bottomAnchor.constraint(equalTo: bgCard.bottomAnchor, constant: -10),
            currentLabel.leadingAnchor.constraint(equalTo: bgCard.leadingAnchor, constant: 28),
            currentLabel.trailingAnchor.constraint(equalTo: bgCard.trailingAnchor, constant: -28),
            currentLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 1200)
        ])

        alphaValue = 0.0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setLyrics(_ newLines: [LRCLine]) {
        lines = newLines
        lastRenderedIndex = -999
        lastRenderedWordIndex = -999
        if lines.isEmpty {
            clear()
        } else {
            updateTime(BridgePlayerEngine.shared.exactPlaybackTime)
        }
    }

    func clear() {
        lines = []
        lastRenderedIndex = -999
        lastRenderedWordIndex = -999
        currentLabel.stringValue = ""
        animator().alphaValue = 0.0
    }

    func updateTime(_ currentTime: Double) {
        guard !lines.isEmpty else {
            if alphaValue > 0.01 { animator().alphaValue = 0.0 }
            return
        }
        let effectiveTime = currentTime + 0.15
        guard let activeInfo = SyncedLyricsParser.activeLineAndWord(at: currentTime, in: lines, leadOffset: 0.15) else {
            if effectiveTime < lines[0].timestamp {
                // Hide cleanly during intro until first lyric line arrives
                if alphaValue > 0.01 { animator().alphaValue = 0.0 }
            } else {
                render(activeIdx: -2, line: nil, wordIdx: -1)
            }
            return
        }
        if alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                self.animator().alphaValue = 1.0
            }
        }
        render(activeIdx: activeInfo.lineIndex, line: activeInfo.line, wordIdx: activeInfo.activeWordIndex)
    }

    private func render(activeIdx: Int, line: LRCLine?, wordIdx: Int) {
        let isNewLine = activeIdx != lastRenderedIndex
        let isNewWord = wordIdx != lastRenderedWordIndex
        guard isNewLine || isNewWord else { return }

        if isNewLine {
            lastRenderedIndex = activeIdx
            lastRenderedWordIndex = wordIdx

            let t = CATransition()
            t.duration = 0.26
            t.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            t.type = .push
            t.subtype = .fromTop
            currentLabel.layer?.add(t, forKey: "appleLineSlide")

            let bloom = CAKeyframeAnimation(keyPath: "transform.scale")
            bloom.values = [0.97, 1.02, 1.0]
            bloom.keyTimes = [0.0, 0.45, 1.0]
            bloom.duration = 0.26
            bloom.timingFunction = CAMediaTimingFunction(name: .easeOut)
            currentLabel.layer?.add(bloom, forKey: "appleLineBloom")
        } else {
            lastRenderedWordIndex = wordIdx
        }

        if let active = line {
            currentLabel.attributedStringValue = buildAttributedLine(active, activeWordIndex: wordIdx)
        } else {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            currentLabel.attributedStringValue = NSAttributedString(string: "♪ ♪ ♪", attributes: [
                .font: activeFont,
                .foregroundColor: NSColor.white.withAlphaComponent(0.65),
                .shadow: shadow
            ])
        }
    }

    private func buildAttributedLine(_ line: LRCLine, activeWordIndex: Int) -> NSAttributedString {
        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        pStyle.lineBreakMode = .byTruncatingTail

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = CGSize(width: 0, height: -1.5)

        let accent = DynamicIslandPlayerView.sharedAmbientAccentColor ?? NSColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0)
        let activeColor = accent.blended(withFraction: 0.72, of: .white) ?? .white

        guard !line.words.isEmpty else {
            return NSAttributedString(string: line.text, attributes: [
                .font: activeFont,
                .foregroundColor: NSColor.white,
                .shadow: shadow,
                .paragraphStyle: pStyle
            ])
        }

        let attr = NSMutableAttributedString()
        for (idx, w) in line.words.enumerated() {
            let s = idx == line.words.count - 1 ? w.text : "\(w.text) "
            let color: NSColor
            if idx < activeWordIndex {
                color = NSColor.white.withAlphaComponent(0.96)
            } else if idx == activeWordIndex {
                color = activeColor
            } else {
                color = NSColor.white.withAlphaComponent(0.40)
            }
            let wordShadow = NSShadow()
            wordShadow.shadowColor = (idx == activeWordIndex ? accent : .black).withAlphaComponent(idx == activeWordIndex ? 0.80 : 0.90)
            wordShadow.shadowBlurRadius = idx == activeWordIndex ? 12 : 5
            wordShadow.shadowOffset = CGSize(width: 0, height: -1)
            attr.append(NSAttributedString(string: s, attributes: [
                .font: activeFont,
                .foregroundColor: color,
                .shadow: wordShadow,
                .paragraphStyle: pStyle
            ]))
        }
        return attr
    }
}
