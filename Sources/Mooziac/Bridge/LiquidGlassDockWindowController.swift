import AppKit
import ImageIO
import QuartzCore
import UniformTypeIdentifiers
import WebKit

/// Standalone wide Apple Liquid Glass hub for Explore/Discover, Playlists, Downloads,
/// and 100% of Mooziac's right-click menu bar settings — styled after Mooziac Android's
/// visual tokens (grouped 18pt glass cards, 0.5pt inset hairline dividers, monochrome
/// SF Symbol rows, search bar, contrast-safe switches, optical specular rims) in a
/// native desktop landscape layout.
///
/// NOTE: Player docking is intentionally disabled for now — the miniplayer panel stays
/// completely untouched where it is.
public final class LiquidGlassDockWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    public static let shared = LiquidGlassDockWindowController()

    private static let enabledKey = "MooziacBridgeLab_UseLiquidGlassDock"
    private static let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 180
        cache.totalCostLimit = 64 * 1024 * 1024 // 64 MB hard cap
        return cache
    }()
    private static let artworkDecodeQueue = DispatchQueue(label: "mooziac.artwork.decode", qos: .userInitiated, attributes: .concurrent)
    private static let inFlightLock = NSLock()
    private static let sidebarLeadingInset: CGFloat = 16
    private static let sidebarWidth: CGFloat = 258
    private static let mainPaneGap: CGFloat = 24
    private static let mainPaneTrailingInset: CGFloat = 24
    private static let horizontalChromeWidth = sidebarLeadingInset + sidebarWidth + mainPaneGap + mainPaneTrailingInset
    private static let minimumMainPaneWidth: CGFloat = 318
    private static var inFlightArtwork: [String: [WeakArtworkTarget]] = [:]
    private final class WeakArtworkTarget {
        weak var view: AspectFillArtworkView?
        let expectedRaw: String
        let expectedNormalized: String
        init(_ view: AspectFillArtworkView, raw: String, normalized: String) {
            self.view = view
            self.expectedRaw = raw
            self.expectedNormalized = normalized
        }
    }
    private var reloadDebounceWorkItem: DispatchWorkItem?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    fileprivate static let cardTileWidth: CGFloat = 176
    private var signInOverlay: InWindowSignInOverlay?

    /// Right-click Menu Bar switch controlling 3-dots (`⋯`) button behavior:
    /// - `true` (default): opens this standalone Liquid Glass hub
    /// - `false`: keeps the classic inline dropdown menu inside the miniplayer pill
    public static var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
        }
    }

    public enum Tab: Int, CaseIterable {
        case explore = 0
        case playlists = 1
        case downloads = 2
        case settings = 3
        case quickApps = 4

        var title: String {
            switch self {
            case .explore: return "Home"
            case .playlists: return "Playlists"
            case .downloads: return "Downloads"
            case .settings: return "Settings"
            case .quickApps: return "Quick Apps"
            }
        }

        var subtitle: String {
            switch self {
            case .explore: return "Discover fresh music, moods & recently played"
            case .playlists: return "Your library, smart mixes & imports"
            case .downloads: return "Offline saved tracks & folder tools"
            case .settings: return "Every Mooziac preference, organized in one place"
            case .quickApps: return "Fast access to YouTube, Stage, Connect, Cast & tools"
            }
        }

        var symbol: String {
            switch self {
            case .explore: return "house"
            case .playlists: return "music.note.list"
            case .downloads: return "arrow.down.circle"
            case .settings: return "slider.horizontal.3"
            case .quickApps: return "square.grid.2x2"
            }
        }
    }

    private enum SettingsCategory: String, CaseIterable {
        case account = "account"
        case audio = "audio"
        case video = "video"
        case lyrics = "lyrics"
        case appearance = "appearance"
        case privacy = "privacy"
        case shortcuts = "shortcuts"
        case gestures = "gestures"
        case library = "library"
        case updates = "updates"

        var title: String {
            switch self {
            case .account: return "Account & Sync"
            case .audio: return "Audio & Playback"
            case .video: return "Video & Hero Mode"
            case .lyrics: return "Lyrics"
            case .appearance: return "Appearance & Window"
            case .privacy: return "Ad Block & Privacy"
            case .shortcuts: return "Shortcuts & Connect"
            case .gestures: return "Trackpad Gestures"
            case .library: return "Library & Downloads"
            case .updates: return "Updates & Support"
            }
        }

        var subtitle: String {
            switch self {
            case .account: return "Google sign-in, YTM sync, Last.fm & ListenBrainz"
            case .audio: return "JioSaavn 320k, AutoMix, Smart Radio, Focus Audio"
            case .video: return "Hero quality cap, default mode, YouTube speed"
            case .lyrics: return "Menu bar centered & fullscreen single-line lyrics"
            case .appearance: return "Themes, 3-dots window, Pin on Top, Launch at Login"
            case .privacy: return "Ad Blocker & SponsorBlock auto-skip"
            case .shortcuts: return "Global hotkeys, Remote Connect & Cast"
            case .gestures: return "Edge volume, corner taps & custom mappings"
            case .library: return "Download folder, imports & listening history"
            case .updates: return "Updates, Discord, Support & Quit"
            }
        }

        var symbol: String {
            switch self {
            case .account: return "person.crop.circle"
            case .audio: return "headphones"
            case .video: return "play.tv"
            case .lyrics: return "text.quote"
            case .appearance: return "paintbrush"
            case .privacy: return "shield.checkered"
            case .shortcuts: return "keyboard"
            case .gestures: return "hand.draw"
            case .library: return "folder"
            case .updates: return "arrow.down.app"
            }
        }

        /// Classic macOS System Settings squircle badge tint for instant visual scanning.
        var tintColor: NSColor {
            switch self {
            case .account: return NSColor(calibratedRed: 0.20, green: 0.56, blue: 0.98, alpha: 1.0)
            case .audio: return NSColor(calibratedRed: 0.96, green: 0.28, blue: 0.42, alpha: 1.0)
            case .video: return NSColor(calibratedRed: 0.62, green: 0.36, blue: 0.96, alpha: 1.0)
            case .lyrics: return NSColor(calibratedRed: 0.98, green: 0.56, blue: 0.18, alpha: 1.0)
            case .appearance: return NSColor(calibratedRed: 0.35, green: 0.44, blue: 0.98, alpha: 1.0)
            case .privacy: return NSColor(calibratedRed: 0.18, green: 0.72, blue: 0.42, alpha: 1.0)
            case .shortcuts: return NSColor(calibratedRed: 0.48, green: 0.50, blue: 0.56, alpha: 1.0)
            case .gestures: return NSColor(calibratedRed: 0.16, green: 0.70, blue: 0.76, alpha: 1.0)
            case .library: return NSColor(calibratedRed: 0.92, green: 0.68, blue: 0.16, alpha: 1.0)
            case .updates: return NSColor(calibratedRed: 0.32, green: 0.60, blue: 0.86, alpha: 1.0)
            }
        }
    }

    private struct DiscoverShelf {
        let title: String
        let items: [YTMClient.Track]
    }

    private struct SettingEntry {
        let category: SettingsCategory
        let sectionTitle: String
        let title: String
        let subtitle: String
        let keywords: String
        let makeView: () -> NSView
    }

    /// Always `false` while miniplayer docking is disabled so StatusItemManager leaves the
    /// real miniplayer panel completely untouched.
    public var isDocked: Bool { false }

    /// Tracks whether the standalone Liquid Glass hub is currently open.
    public private(set) var isOpen = false

    private var activeTab: Tab = .explore
    private var showingHistory = false
    private var showingEqualizer = false
    private var selectedPlaylist: PlaylistRecord?
    private var selectedSettingsCategory: SettingsCategory?
    private var searchQuery: String = ""
    private var hasPositionedInitially = false
    private var isClosingInternally = false
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var lastAccountAvatarURL: String?
    private var isFetchingAccountAvatar = false
    private var cachedAccountAvatarImage: NSImage?
    private var ambientDominantColor: NSColor?
    private var palette: GlassPalette = GlassPalette.make(for: PlayerDesign.current, ambientColor: nil)
    private var lastExploreGridColumnCount: Int?
    private var lastExploreArtworkTileWidth: CGFloat?
    private var lastExploreVideoTileWidth: CGFloat?
    private var hasCompactPlaylistHeaderActions = false
    private var exploreGridColumnOverride: Int?
    private var exploreContentWidthOverride: CGFloat?
    private var currentMusicVideoTileWidth: CGFloat = 304

    // Explore / Discover state — dynamically personalized to the user's region + live YTM chipCloudRenderer!
    private static var currentRegionCode: String {
        if #available(macOS 13.0, *) {
            return Locale.current.region?.identifier.uppercased() ?? "US"
        }
        return Locale.current.regionCode?.uppercased() ?? "US"
    }

    private static var currentRegionName: String {
        Locale.current.localizedString(forRegionCode: currentRegionCode) ?? "Global"
    }

    private static func defaultRegionalMoods() -> [(label: String, query: String?)] {
        let code = currentRegionCode
        let regionName = currentRegionName
        var list: [(String, String?)] = [
            ("For You", nil),
            ("Trending", "top trending songs \(regionName)"),
        ]
        switch code {
        case "IN":
            list.append(("Hindi", "latest hindi hits"))
            list.append(("Regional", "top indian regional hits"))
        case "PK":
            list.append(("Urdu", "latest urdu hits"))
        case "KR":
            list.append(("K-Pop", "top k-pop hits"))
        case "JP":
            list.append(("J-Pop", "top j-pop hits"))
        case "ES", "MX", "AR", "CO", "CL", "PE":
            list.append(("Latin", "top latin hits"))
        case "BR":
            list.append(("Brasil", "top brazilian hits"))
        case "FR":
            list.append(("French", "top french pop hits"))
        case "DE", "AT", "CH":
            list.append(("Deutsch", "top german hits"))
        case "GB":
            list.append(("UK Hits", "top uk chart hits"))
        case "TR":
            list.append(("Türkçe", "top turkish pop hits"))
        case "ID":
            list.append(("Indo Pop", "top indonesian hits"))
        case "PH":
            list.append(("OPM", "top opm filipino hits"))
        case "NG", "GH", "ZA", "KE":
            list.append(("Afrobeats", "top afrobeats hits"))
        case "AE", "SA", "EG", "JO", "KW", "QA":
            list.append(("Arabic", "top arabic hits"))
        default:
            list.append(("Top Hits", "top hits \(regionName)"))
        }
        list += [
            ("Pop", "pop hits top songs"),
            ("Chill", "chill indie vibes music"),
            ("Lo-fi", "lofi hip hop beats study"),
            ("Workout", "workout gym energy music"),
            ("Focus", "deep focus instrumental music"),
            ("Party", "party dance club hits"),
            ("Acoustic", "acoustic chill songs"),
            ("Electronic", "electronic dance chill beats"),
        ]
        return list
    }

    private var discoverMoods: [(label: String, query: String?)] = LiquidGlassDockWindowController.defaultRegionalMoods()
    private var moodChipParams: [String: String] = [:]
    private var moodShelves: [DiscoverShelf] = []
    private var selectedMoodIndex = 0
    private var discoverShelves: [DiscoverShelf] = []
    /// YouTube Music's own Speed dial / Listen again / Quick picks row from FEmusic_home.
    private var ytSpeedDial: [YTMClient.Track] = []
    private var suggestedTracks: [YTMClient.Track] = []
    private var moodTracks: [YTMClient.Track] = []
    private var isLoadingDiscover = false
    private var isLoadingMoreDiscover = false
    private var lastDiscoverTasteRevision: Int = -1
    private var homeContinuation: String?
    private var exploreContinuation: String?
    private var seenDiscoverShelfTitles = Set<String>()
    private var discoverFallbackSeedIndex = 0
    private let discoverFallbackTopics: [String] = {
        let r = LiquidGlassDockWindowController.currentRegionName
        return [
            "new music releases \(r)",
            "top hits \(r)",
            "indie chill vibes playlist",
            "trending pop hits",
            "acoustic sessions songs",
            "electronic night drive",
            "hip hop essentials",
            "throwback classics hits",
            "late night r&b chill",
            "ambient focus instrumental",
        ]
    }()
    private weak var discoverLoadMoreView: NSView?
    private var lastDiscoverLoadAt: Date?
    private var moodRequestToken = UUID()
    private var searchDebounceWorkItem: DispatchWorkItem?
    private var lastAmbientArtworkObjectID: ObjectIdentifier?

    // Native YouTube Music-style rich search & Artist page state
    private var searchTopArtist: YTMClient.ArtistSummary?
    private var searchTopTrack: YTMClient.Track?
    private var searchArtists: [YTMClient.ArtistSummary] = []
    private var searchVideos: [YTMClient.Track] = []
    private var selectedArtist: YTMClient.ArtistSummary?
    private var artistSongs: [YTMClient.Track] = []
    private var artistVideos: [YTMClient.Track] = []
    private var artistRequestToken = UUID()
    private var isLoadingArtist = false

    // Row 1: Endless, deduplicated HD Music Videos shelf (click opens fullscreen video directly)
    private var musicVideos: [YTMClient.Track] = []
    private var seenMusicVideoIds = Set<String>()
    private var seenMusicVideoKeys = Set<String>()
    private var musicVideoQueryIndex: Int = UserDefaults.standard.integer(forKey: "MooziacBridgeLab_MVQueryIdx")
    private var previousMusicVideoIds = Set<String>()
    private var isLoadingMusicVideos = false
    private weak var musicVideoShelfScroll: BackstageShelfScrollView?
    private weak var musicVideoShelfStack: NSStackView?
    private var musicVideoBoundsObserver: NSObjectProtocol?
    private let musicVideoQueries: [String] = {
        let r = LiquidGlassDockWindowController.currentRegionName
        return [
            "official music video \(r)",
            "trending official music video",
            "pop official music video",
            "top music videos \(r)",
            "indie official music video",
            "hip hop official music video",
            "electronic official music video",
            "r&b official music video",
            "acoustic live music video",
            "rock official music video",
            "throwback official music video",
        ]
    }()

    // Window dimensions — wide desktop proportions (never portrait)
    private let defaultWidth: CGFloat = 1044
    private let defaultHeight: CGFloat = 680
    private var miniPlayerTimer: Timer?
    private let sourceBadge = SourceBadgeButton()

    // Root & Backdrop
    private let glassView = OpticalGlassBackdropView()

    // Left Sidebar
    private let sidebarCard = OpticalGlassCardView(cornerRadius: 20)
    private let brandLogoView = MooziacLogoView()
    private let accountCard = AccountSidebarCard(isInteractive: true)
    private var navButtons: [SidebarNavButton] = []
    private var actionButtons: [SidebarActionButton] = []
    private let musicNavStack = NSStackView()
    private let youtubeNavStack = NSStackView()
    private var ytActionButtons: [SidebarActionButton] = []
    private var isYouTubeMode = false
    private var isEmbeddedVideoFullscreen = false
    private var youtubeNormalConstraints: [NSLayoutConstraint] = []
    private var youtubeFullscreenConstraints: [NSLayoutConstraint] = []
    private var youtubeHeaderTitle = "YouTube"
    private var youtubeHeaderSubtitle = "Watch, Shorts, Playlists & Subscriptions"
    private let youtubeHostView = NSView()
    private let miniPlayerCard = SquareMiniPlayerCard()

    // Right Main Pane Header
    private let backButton = NSButton()
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let headerSubtitleLabel = NSTextField(labelWithString: "")
    private let headerActionStack = NSStackView()
    private let newPlaylistButton = ActionPillButton(title: "New Playlist", symbol: "plus", filled: true)
    private let importFileButton = ActionPillButton(title: "Import File", symbol: "doc.badge.plus", filled: false)
    private let importLinkButton = ActionPillButton(title: "Import Link", symbol: "link", filled: false)
    private let refreshDiscoverButton = ActionPillButton(title: "Refresh", symbol: "arrow.clockwise", filled: false)
    private let headerDownloadProgressButton = CircularProgressDownloadButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
    private let discordHeaderButton = ActionPillButton(title: "", symbol: "bubble.left.and.bubble.right.fill", filled: false, customTint: NSColor(calibratedRed: 0x58/255.0, green: 0x65/255.0, blue: 0xF2/255.0, alpha: 1.0))
    private let coffeeHeaderButton = ActionPillButton(title: "", symbol: "cup.and.saucer.fill", filled: false, customTint: NSColor(calibratedRed: 0xFF/255.0, green: 0xDD/255.0, blue: 0x00/255.0, alpha: 1.0))
    private let githubHeaderButton = ActionPillButton(title: "", symbol: "chevron.left.forwardslash.chevron.right", filled: false)
    private let settingsHeaderButton = ActionPillButton(title: "", symbol: "gearshape.fill", filled: false)

    // Search Bar (rounded 18pt, native Liquid Glass pill)
    private let searchContainer = OpticalGlassCardView(cornerRadius: 19, isInteractive: true)
    private let searchIconView = NSImageView()
    private let searchField = NSTextField()
    private lazy var ytSuggestionsView = SearchSuggestionsView()
    private var ytSuggestTask: URLSessionDataTask?
    private var ytSuggestions: [String] = []
    private var ytSuggestionIndex = -1
    private let searchClearButton = NSButton()

    // Main Scroll Content
    private let scrollView = OverlayScrollView()
    private let contentStack = NSStackView()

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Mooziac"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        if #available(macOS 11.0, *) {
            win.titlebarSeparatorStyle = .none
        }
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        // Enable native window dragging on empty spaces & titlebar area.
        win.isMovableByWindowBackground = true
        win.isExcludedFromWindowsMenu = false
        win.tabbingMode = .disallowed
        // Keep the sidebar navigation above its docked mini player, while letting
        // the main pane use a compact layout at narrower window widths.
        win.minSize = NSSize(width: Self.horizontalChromeWidth + Self.minimumMainPaneWidth, height: 620)
        win.collectionBehavior = [.managed, .fullScreenPrimary]
        win.isReleasedWhenClosed = false
        if !win.setFrameAutosaveName("MooziacLiquidGlassHub") {
            win.center()
        }

        super.init(window: win)
        win.delegate = self
        setupUI()
        applyPalette(animated: false)
        registerObservers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    // MARK: - Open / Close (Standalone — no player docking)

    public func toggleDock() {
        if isOpen && window?.isVisible == true {
            undockAndClose()
        } else {
            dockAndShow()
        }
    }

    /// Brings the embedded Liquid Glass hub window back to the front without disturbing active tabs.
    public func focusHubWindow() {
        guard let win = window else { return }
        if win.isMiniaturized { win.deminiaturize(nil) }
        if !isOpen || !win.isVisible {
            dockAndShow()
        } else {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // Smooth dock/undock transition state (never uses addChildWindow, keeps Spaces 100% native)
    private var savedPanelFrameForRestore: NSRect?
    private var shouldRestoreMenuBarPanel = false
    private var transitionGeneration: UInt64 = 0
    private var isTransitioningFullScreen = false
    private var pendingCloseAfterFullScreenExit = false
    private var pendingCloseRestoreMenuBar = true

    public func dockAndShow(tab: Tab? = nil) {
        guard let win = window else { return }
        pendingCloseAfterFullScreenExit = false
        if let tab {
            activeTab = tab
            if tab != .playlists { selectedPlaylist = nil }
            if tab != .settings { selectedSettingsCategory = nil }
        }
        isOpen = true
        transitionGeneration &+= 1
        let gen = transitionGeneration

        if !hasPositionedInitially {
            hasPositionedInitially = true
            let offScreen = !NSScreen.screens.contains { $0.visibleFrame.intersects(win.frame) }
            if offScreen || win.frame.width < 200 || win.frame.height < 200 {
                let screen = StatusItemManager.shared?.panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
                let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let w = min(defaultWidth, max(win.minSize.width, vis.width - 48))
                let h = min(defaultHeight, max(win.minSize.height, vis.height - 64))
                let x = round(vis.midX - w * 0.5)
                let y = round(vis.midY - h * 0.5)
                win.setFrame(NSRect(x: x, y: y, width: round(w), height: round(h)), display: true)
            }
        }

        restoreUserWindowSize()
        PlaylistSyncManager.shared.syncIfStale()

        LikedSongsManager.shared.refreshSignInStatus()
        updateAmbientArtwork()
        applyPalette(animated: false)
        reloadContent()

        if activeTab == .explore {
            ensureDiscoverLoaded(force: false)
            if musicVideos.isEmpty { loadMoreMusicVideos(reset: false) }
        }

        // Capture floating menu bar miniplayer panel to smoothly glide it into the square dock slot
        let panel = StatusItemManager.shared?.panel
        let panelWasVisible = (panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0.05)
        if let panel, panelWasVisible {
            savedPanelFrameForRestore = panel.frame
            shouldRestoreMenuBarPanel = true
        } else if savedPanelFrameForRestore == nil, let panel {
            savedPanelFrameForRestore = panel.frame
        }

        win.alphaValue = 0.0
        win.makeKeyAndOrderFront(nil)
        win.contentView?.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        HubPerfLogger.startHitchMonitor()
        let glassStats = Self.countGlassViews(in: win.contentView)
        BridgeIssueLogger.shared.info("HUB_PERF", "OPEN tab=\(activeTab.rawValue) design=\(PlayerDesign.current.rawValue) winFrame=\(Self.fmtRect(win.frame)) scale=\(win.backingScaleFactor) glassViews=\(glassStats.total) interactiveGlass=\(glassStats.interactive)")
        startMiniPlayerTimer()
        refreshMiniPlayer()

        let slotScreenRect = screenRectForMiniPlayerSlot(in: win)

        // Dock-in glide animation: menu bar pill smoothly glides into the left square slot as the glass hub arrives
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.30
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            win.animator().alphaValue = 1.0
            if let panel, panelWasVisible, let target = slotScreenRect {
                let glideFrame = NSRect(
                    x: target.midX - panel.frame.width * 0.35,
                    y: target.midY - panel.frame.height * 0.35,
                    width: max(180, target.width),
                    height: max(100, panel.frame.height * 0.9)
                )
                panel.animator().setFrame(glideFrame, display: true)
                panel.animator().alphaValue = 0.0
            }
        }, completionHandler: { [weak self] in
            guard let self, self.transitionGeneration == gen, self.isOpen else { return }
            if let panel, panelWasVisible {
                panel.orderOut(nil)
                panel.alphaValue = 1.0
                if let orig = self.savedPanelFrameForRestore {
                    panel.setFrame(orig, display: false)
                }
                NowPlayingManager.shared.setPanelVisibility(false)
            }
        })
    }

    public func undockAndClose(restoreMenuBar: Bool = true) {
        if isEmbeddedVideoFullscreen {
            setEmbeddedVideoFullscreen(false)
        }
        dismissInWindowSignIn()
        guard let win = window else { return }
        // Never fade out / orderOut a window while it owns a native macOS Full Screen Space,
        // or the user gets stranded on an empty black Full Screen Space.
        if win.styleMask.contains(.fullScreen) || isTransitioningFullScreen {
            pendingCloseAfterFullScreenExit = true
            pendingCloseRestoreMenuBar = restoreMenuBar
            if !isTransitioningFullScreen && win.styleMask.contains(.fullScreen) {
                BridgeIssueLogger.shared.info("HUB_PERF", "CLOSE deferred until native fullscreen exits (restoreMenuBar=\(restoreMenuBar))")
                win.toggleFullScreen(nil)
            }
            return
        }
        pendingCloseAfterFullScreenExit = false
        // Never leave a popped-out YouTube PiP stranded when the Hub closes or minimizes.
        let ytCtrl = MainVideoWindowController.shared
        if ytCtrl.isPiPPoppedOutForHub || ytCtrl.isPiPActive || VideoPlayerCoordinator.shared.currentState.isPictureInPicture {
            ytCtrl.popInPiPForYouTube()
            ytCtrl.detachFromEmbed()
        }
        saveUserWindowSize()
        stopMiniPlayerTimer()
        HubPerfLogger.stopHitchMonitor()
        BridgeIssueLogger.shared.info("HUB_PERF", "CLOSE tab=\(activeTab.rawValue) restoreMenuBar=\(restoreMenuBar)")
        guard win.isVisible || isOpen else {
            isOpen = false
            return
        }
        guard !isClosingInternally else { return }
        isClosingInternally = true
        isOpen = false
        transitionGeneration &+= 1
        let gen = transitionGeneration

        let panel = StatusItemManager.shared?.panel
        let shouldRestore = restoreMenuBar && (shouldRestoreMenuBarPanel || panel != nil)
        shouldRestoreMenuBarPanel = false
        let targetPanelFrame = savedPanelFrameForRestore ?? panel?.frame
        let slotScreenRect = screenRectForMiniPlayerSlot(in: win)

        if shouldRestore, let panel, let finalFrame = targetPanelFrame {
            let startFrame: NSRect
            if let slot = slotScreenRect {
                startFrame = NSRect(
                    x: round(slot.midX - finalFrame.width * 0.5),
                    y: round(slot.midY - finalFrame.height * 0.5),
                    width: finalFrame.width,
                    height: finalFrame.height
                )
            } else {
                startFrame = finalFrame
            }
            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0.0
            panel.makeKeyAndOrderFront(nil)
            NowPlayingManager.shared.setPanelVisibility(true)
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            win.animator().alphaValue = 0.0
            if shouldRestore, let panel, let finalFrame = targetPanelFrame {
                panel.animator().setFrame(finalFrame, display: true)
                panel.animator().alphaValue = 1.0
            }
        }, completionHandler: { [weak self] in
            guard let self else { return }
            win.orderOut(nil)
            win.alphaValue = 1.0
            if self.transitionGeneration == gen && shouldRestore {
                if let sim = StatusItemManager.shared, let panel = sim.panel {
                    panel.alphaValue = 1.0
                    panel.makeKeyAndOrderFront(nil)
                }
            }
            self.isClosingInternally = false
        })
    }

    private func screenRectForMiniPlayerSlot(in win: NSWindow) -> NSRect? {
        guard miniPlayerCard.bounds.width > 10, miniPlayerCard.bounds.height > 10 else { return nil }
        let inWindow = miniPlayerCard.convert(miniPlayerCard.bounds, to: nil)
        return win.convertToScreen(inWindow)
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        undockAndClose()
        return false
    }

    public func windowDidResize(_ notification: Notification) {
        updateResponsiveHeaderActions()

        // Home's Speed Dial and mood grids choose their column count from the current
        // width. Rebuild when a responsive size changes enough to matter; the native
        // window keeps resizing smoothly between those layout updates.
        guard activeTab == .explore, !isYouTubeMode else { return }
        guard exploreLayoutNeedsReflow(for: availableContentWidth) else { return }
        scheduleDebouncedReload(preserveScroll: true)
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        saveUserWindowSize()
    }

    private static let userWindowSizeKey = "MooziacHubUserSize"

    private func saveUserWindowSize() {
        guard let win = window, win.isVisible, !win.styleMask.contains(.fullScreen), !isEmbeddedVideoFullscreen else { return }
        UserDefaults.standard.set(NSStringFromSize(win.frame.size), forKey: Self.userWindowSizeKey)
    }

    /// Reapplies the size the user last chose, never larger than the current screen.
    private func restoreUserWindowSize() {
        guard let win = window, !win.styleMask.contains(.fullScreen),
              let stored = UserDefaults.standard.string(forKey: Self.userWindowSizeKey),
              let visible = (win.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = NSSizeFromString(stored)
        guard size.width > 0, size.height > 0 else { return }
        var frame = win.frame
        let width = max(win.minSize.width, min(size.width, visible.width))
        let height = max(win.minSize.height, min(size.height, visible.height))
        frame.origin.y = frame.maxY - height
        frame.size = NSSize(width: width, height: height)
        frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - width))
        frame.origin.y = max(visible.minY, frame.origin.y)
        win.setFrame(frame, display: false)
    }

    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let proposedContentWidth = max(0, frameSize.width - Self.horizontalChromeWidth)
        updateResponsiveHeaderActions(for: proposedContentWidth)
        guard activeTab == .explore, !isYouTubeMode else { return frameSize }
        // Reflow before AppKit resolves the resize against old Home child widths.
        if exploreLayoutNeedsReflow(for: proposedContentWidth) {
            let columns = exploreGridColumnCount(for: proposedContentWidth)
            exploreGridColumnOverride = columns
            exploreContentWidthOverride = proposedContentWidth
            reloadContent(preserveScroll: true)
            exploreGridColumnOverride = nil
            exploreContentWidthOverride = nil
            updateResponsiveHeaderActions(for: proposedContentWidth)
        }
        return frameSize
    }

    public func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    public func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        if pendingCloseAfterFullScreenExit, let win = window {
            DispatchQueue.main.async {
                win.toggleFullScreen(nil)
            }
        }
    }

    public func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        if pendingCloseAfterFullScreenExit {
            let restore = pendingCloseRestoreMenuBar
            pendingCloseAfterFullScreenExit = false
            undockAndClose(restoreMenuBar: restore)
        }
    }

    public func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    public func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isTransitioningFullScreen = false
        pendingCloseAfterFullScreenExit = false
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        if isEmbeddedVideoFullscreen {
            MainVideoWindowController.shared.handleBridgeFullscreenRequest(wantsFullscreen: false)
        }
        if pendingCloseAfterFullScreenExit {
            let restore = pendingCloseRestoreMenuBar
            pendingCloseAfterFullScreenExit = false
            DispatchQueue.main.async { [weak self] in
                self?.undockAndClose(restoreMenuBar: restore)
            }
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        if isEmbeddedVideoFullscreen {
            MainVideoWindowController.shared.handleBridgeFullscreenRequest(wantsFullscreen: false)
        } else if signInOverlay != nil {
            dismissInWindowSignIn()
        } else if activeTab == .playlists && selectedPlaylist != nil {
            onBackClicked()
        } else if activeTab == .settings && selectedSettingsCategory != nil {
            onBackClicked()
        } else if let win = window, win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        } else {
            undockAndClose(restoreMenuBar: true)
        }
    }

    // MARK: - Observers

    private func scheduleDebouncedReload(preserveScroll: Bool = true) {
        reloadDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isOpen else { return }
            self.reloadContent(preserveScroll: preserveScroll)
        }
        reloadDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func registerObservers() {
        let nc = NotificationCenter.default
        if memoryPressureSource == nil {
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            src.setEventHandler {
                Self.artworkCache.removeAllObjects()
                StreamBridgeResolver.shared.clearCaches()
                BridgeIssueLogger.shared.info("MEM", "Memory pressure event — flushed artworkCache & streamCache")
            }
            src.resume()
            memoryPressureSource = src
        }
        observers.append(nc.addObserver(forName: NSNotification.Name("Mooziac_PlaylistsUpdated"), object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            BridgeIssueLogger.shared.info("HUB_EVENT", "PlaylistsUpdated activeTab=\(self.activeTab.rawValue)")
            self.updateSidebarCounts()
            if self.activeTab == .playlists { self.scheduleDebouncedReload(preserveScroll: true) }
        })
        observers.append(nc.addObserver(forName: HistoryManager.historyUpdatedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen, !self.isYouTubeMode else { return }
            if self.showingHistory {
                self.clearStack()
                self.buildHistoryView()
            } else if !self.showingEqualizer && self.activeTab == .explore && self.selectedMoodIndex == 0
                        && self.selectedArtist == nil && self.searchQuery.isEmpty {
                self.scheduleDebouncedReload(preserveScroll: true)
                self.ensureDiscoverLoaded(force: false)
            }
        })
        observers.append(nc.addObserver(forName: LikedSongsManager.likedSongsUpdatedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            RecommendationEngine.shared.bumpTasteRevision()
            if self.activeTab == .explore && !self.isYouTubeMode && self.selectedMoodIndex == 0 {
                self.ensureDiscoverLoaded(force: false)
            }
            if self.activeTab == .playlists {
                if let sel = self.selectedPlaylist, sel.id == "smart_liked_songs" || sel.id == "smart_recently_added",
                   let refreshed = PlaylistManager.shared.fetchSmartPlaylists().first(where: { $0.id == sel.id }) {
                    self.selectedPlaylist = refreshed
                }
                self.scheduleDebouncedReload(preserveScroll: true)
            }
        })
        observers.append(nc.addObserver(forName: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            BridgeIssueLogger.shared.info("HUB_EVENT", "LibraryUpdated activeTab=\(self.activeTab.rawValue)")
            self.updateSidebarCounts()
            if self.activeTab == .downloads || (self.activeTab == .settings && self.selectedSettingsCategory == .library) {
                self.scheduleDebouncedReload(preserveScroll: true)
            }
        })
        observers.append(nc.addObserver(forName: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            BridgeIssueLogger.shared.info("HUB_EVENT", "PlaybackStateChanged design=\(PlayerDesign.current.rawValue) tab=\(self.activeTab.rawValue)")
            self.updateAmbientArtwork()
            self.refreshMiniPlayer()
        })
        observers.append(nc.addObserver(forName: NSNotification.Name("YTM_playerDesignChanged"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            BridgeIssueLogger.shared.info("HUB_EVENT", "PlayerDesignChanged design=\(PlayerDesign.current.rawValue) isOpen=\(self.isOpen)")
            self.applyPalette(animated: true)
            if self.isOpen { self.reloadContent(preserveScroll: true) }
        })
        scrollView.contentView.postsBoundsChangedNotifications = true
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            guard let self, self.isOpen else { return }
            HubPerfLogger.logMainScroll(scrollView: self.scrollView, tab: self.activeTab.rawValue)
            self.maybeTriggerInfiniteDiscover()
        })
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.applyPalette(animated: true)
            if self.isOpen {
                if self.showingHistory {
                    self.clearStack()
                    self.buildHistoryView()
                } else if self.showingEqualizer {
                    self.clearStack()
                    self.buildEqualizerView()
                } else {
                    self.reloadContent(preserveScroll: true)
                }
            }
        })
    }

    private func updateAmbientArtwork() {
        let t0 = CACurrentMediaTime()
        guard let art = StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.artworkImageView.image else {
            guard lastAmbientArtworkObjectID != nil else { return }
            lastAmbientArtworkObjectID = nil
            ambientDominantColor = nil
            glassView.setAmbientImage(nil)
            applyPalette(animated: true)
            return
        }
        let artID = ObjectIdentifier(art)
        if artID == lastAmbientArtworkObjectID {
            return
        }
        lastAmbientArtworkObjectID = artID
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let blurred = FullscreenLyricsStageView.makeBlurredPoster(art) ?? art
            var rect = CGRect(origin: .zero, size: blurred.size)
            let cg = blurred.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            let dominant = Self.extractDominantColor(from: art)
            let bgMs = (CACurrentMediaTime() - t0) * 1000.0
            DispatchQueue.main.async {
                guard let self, self.lastAmbientArtworkObjectID == artID else { return }
                let m0 = CACurrentMediaTime()
                self.ambientDominantColor = dominant
                self.glassView.setAmbientImage(cg)
                self.applyPalette(animated: true)
                let willReload = (self.isOpen && PlayerDesign.current == .adaptive)
                if willReload {
                    self.reloadContent(preserveScroll: true)
                }
                let mainMs = (CACurrentMediaTime() - m0) * 1000.0
                BridgeIssueLogger.shared.info("HUB_PERF", String(format: "AMBIENT_ART bg=%.1fms main=%.1fms willReload=%@ artSize=%.0fx%.0f", bgMs, mainMs, willReload ? "true" : "false", art.size.width, art.size.height))
            }
        }
    }

    private static func extractDominantColor(from image: NSImage) -> NSColor? {
        let size = NSSize(width: 12, height: 12)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()

        var rSum: CGFloat = 0, gSum: CGFloat = 0, bSum: CGFloat = 0, weightSum: CGFloat = 0
        for y in 0..<Int(size.height) {
            for x in 0..<Int(size.width) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                let sat = max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent)
                if lum > 0.08 && lum < 0.92 {
                    let w = 0.35 + sat * 1.4
                    rSum += c.redComponent * w
                    gSum += c.greenComponent * w
                    bSum += c.blueComponent * w
                    weightSum += w
                }
            }
        }
        guard weightSum > 0 else { return nil }
        return NSColor(calibratedRed: rSum / weightSum, green: gSum / weightSum, blue: bSum / weightSum, alpha: 1.0)
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let win = window else { return }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: defaultWidth, height: defaultHeight))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        win.contentView = root

        glassView.frame = root.bounds
        glassView.autoresizingMask = [.width, .height]
        root.addSubview(glassView)
        let canvasHost = glassView.body

        // Left floating Liquid Glass sidebar rail
        sidebarCard.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.addSubview(sidebarCard)
        let sideHost = sidebarCard.body

        // Real Mooziac transparent logo floating cleanly inside Liquid Glass
        brandLogoView.translatesAutoresizingMaskIntoConstraints = false
        brandLogoView.onTap = { [weak self] in
            guard let self else { return }
            self.selectedMoodIndex = 0
            self.selectedArtist = nil
            self.selectTab(.explore)
        }
        sideHost.addSubview(brandLogoView)

        // Login / Account card right inside the sidebar!
        accountCard.translatesAutoresizingMaskIntoConstraints = false
        accountCard.onTap = { [weak self] in
            guard let self else { return }
            if LikedSongsManager.shared.isSignedIn {
                self.showingHistory = false
                self.showingEqualizer = false
                self.activeTab = .settings
                self.selectedSettingsCategory = .account
                self.searchQuery = ""
                self.searchField.stringValue = ""
                self.searchClearButton.isHidden = true
                self.reloadContent()
            } else {
                // Desktop in-window Google sign-in (stays inside this wide hub, never opens phone popover!)
                self.presentInWindowSignIn()
            }
        }
        sideHost.addSubview(accountCard)

        let navStack = musicNavStack
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 4
        navStack.translatesAutoresizingMaskIntoConstraints = false
        sideHost.addSubview(navStack)

        youtubeNavStack.orientation = .vertical
        youtubeNavStack.alignment = .leading
        youtubeNavStack.spacing = 2
        youtubeNavStack.translatesAutoresizingMaskIntoConstraints = false
        youtubeNavStack.isHidden = true
        sideHost.addSubview(youtubeNavStack)

        let backToMusicBtn = SidebarActionButton(symbol: "chevron.left.circle.fill", title: "Back to Music", tint: palette.accent, height: 26) { [weak self] in
            self?.exitYouTubeMode()
        }
        backToMusicBtn.translatesAutoresizingMaskIntoConstraints = false
        ytActionButtons.append(backToMusicBtn)
        youtubeNavStack.addArrangedSubview(backToMusicBtn)
        backToMusicBtn.widthAnchor.constraint(equalTo: youtubeNavStack.widthAnchor).isActive = true

        // YouTube destinations (Home is excluded). They are placed into sections below.
        func destinationButton(_ dest: NativeDestination, _ title: String) -> SidebarActionButton {
            let symbol = dest.symbolCandidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "play.rectangle"
            return SidebarActionButton(symbol: symbol, title: title, tint: nil, height: 26) { [weak self] in
                guard let self else { return }
                self.youtubeHeaderTitle = "YouTube · \(title)"
                self.youtubeHeaderSubtitle = "Embedded YouTube Mode"
                self.updateHeaderVisuals()
                MainVideoWindowController.shared.embeddedNativeShell?.selectDestination(dest)
            }
        }

        // Integrated YouTube player controls inside the left panel (uniform spacing, no divider gap).
        let ytPlaylistBtn = SidebarActionButton(symbol: "music.note.list", title: "Playlists", tint: nil, height: 26) { [weak self] in
            guard let self else { return }
            if let anchor = self.ytActionButtons.first(where: { $0.actionTag == 101 }) {
                MainVideoWindowController.shared.presentPlaylistsMenu(from: anchor)
            }
        }
        ytPlaylistBtn.actionTag = 101
        let ytDownloadBtn = SidebarActionButton(symbol: "arrow.down.circle", title: "Download Video", tint: nil, height: 26) { [weak self] in
            guard let self else { return }
            if let anchor = self.ytActionButtons.first(where: { $0.actionTag == 102 }) {
                MainVideoWindowController.shared.presentDownloadMenu(from: anchor)
            }
        }
        ytDownloadBtn.actionTag = 102
        let ytShieldBtn = SidebarActionButton(symbol: "shield.lefthalf.filled", title: "Ad Shield", tint: nil, height: 26) { [weak self] in
            guard let self else { return }
            if let anchor = self.ytActionButtons.first(where: { $0.actionTag == 103 }) {
                MainVideoWindowController.shared.presentShieldMenu(from: anchor)
            }
        }
        ytShieldBtn.actionTag = 103
        let ytMiniBtn = SidebarActionButton(symbol: "pip.enter", title: "Picture in Picture", tint: nil, height: 26) {
            MainVideoWindowController.shared.headerBarDidTapPiP()
        }
        let ytTheaterBtn = SidebarActionButton(symbol: "arrow.left.and.right.square", title: "Theater Mode", tint: nil, height: 26) {
            MainVideoWindowController.shared.headerBarDidTapTheater()
        }
        let ytFilterBtn = SidebarActionButton(symbol: "line.3.horizontal.decrease.circle", title: "Search Filters", tint: nil, height: 26) { [weak self] in
            guard let self else { return }
            if let anchor = self.ytActionButtons.first(where: { $0.actionTag == 104 }) {
                MainVideoWindowController.shared.embeddedNativeShell?.presentSearchFilterMenu(from: anchor)
            }
        }
        ytFilterBtn.actionTag = 104
        let sections: [(String, [SidebarActionButton])] = [
            ("Browse", [destinationButton(.shorts, "Shorts"),
                        destinationButton(.subscriptions, "Subscriptions"),
                        destinationButton(.you, "You")]),
            ("Your Collection", [destinationButton(.library, "Library"),
                                 ytPlaylistBtn,
                                 destinationButton(.watchHistory, "History"),
                                 destinationButton(.downloads, "Downloads")]),
            ("Tools", [ytFilterBtn, ytDownloadBtn, ytShieldBtn, ytMiniBtn, ytTheaterBtn])
        ]
        for (heading, buttons) in sections {
            // Heading text lines up with the row icons.
            let header = NSView()
            header.translatesAutoresizingMaskIntoConstraints = false
            let label = NSTextField(labelWithString: heading.uppercased())
            label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(label)
            youtubeNavStack.addArrangedSubview(header)
            NSLayoutConstraint.activate([
                header.heightAnchor.constraint(equalToConstant: 26),
                header.widthAnchor.constraint(equalTo: youtubeNavStack.widthAnchor),
                label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
                label.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4)
            ])
            for btn in buttons {
                btn.translatesAutoresizingMaskIntoConstraints = false
                ytActionButtons.append(btn)
                youtubeNavStack.addArrangedSubview(btn)
                btn.widthAnchor.constraint(equalTo: youtubeNavStack.widthAnchor).isActive = true
            }
        }

        for tab in [Tab.explore, .playlists, .downloads] {
            let btn = SidebarNavButton(tab: tab) { [weak self] selected in
                self?.selectTab(selected)
            }
            btn.translatesAutoresizingMaskIntoConstraints = false
            navButtons.append(btn)
            navStack.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        let quickActions: [(symbol: String, title: String, tint: NSColor?, action: () -> Void)] = [
            ("clock", "History", nil, { [weak self] in
                guard let self else { return }
                self.showingHistory = true
                self.showingEqualizer = false
                self.selectedPlaylist = nil
                self.selectedSettingsCategory = nil
                self.updateHeaderVisuals()
                self.headerTitleLabel.stringValue = "History"
                self.headerSubtitleLabel.stringValue = "Recently played tracks"
                self.clearStack()
                self.buildHistoryView()
            }),
            ("play.rectangle.fill", "YouTube", nil, { [weak self] in self?.enterYouTubeMode() }),
            ("slider.vertical.3", "Equalizer", nil, { [weak self] in
                guard let self else { return }
                self.showingHistory = false
                self.showingEqualizer = true
                self.selectedPlaylist = nil
                self.selectedSettingsCategory = nil
                self.updateHeaderVisuals()
                self.headerTitleLabel.stringValue = "10-band Equalizer"
                self.headerSubtitleLabel.stringValue = "Parametric peaking EQ & preamp for online and local playback"
                self.clearStack()
                self.buildEqualizerView()
            }),
            ("questionmark.circle", "Support", nil, { StatusItemManager.shared?.openSupportFromMenu() }),
            ("power", "Quit Mooziac", NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0), { StatusItemManager.shared?.quitFromMenu() }),
        ]
        for item in quickActions {
            let btn = SidebarActionButton(symbol: item.symbol, title: item.title, tint: item.tint, onTap: item.action)
            btn.translatesAutoresizingMaskIntoConstraints = false
            actionButtons.append(btn)
            navStack.addArrangedSubview(btn)
            btn.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
        }

        // Aesthetic docked miniplayer card on the left sidebar (click body/artwork to return to menu bar miniplayer).
        miniPlayerCard.translatesAutoresizingMaskIntoConstraints = false
        miniPlayerCard.onOpenMiniPlayer = { [weak self] in
            self?.undockAndClose(restoreMenuBar: true)
        }
        sideHost.addSubview(miniPlayerCard)

        // Right main pane header
        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.addSubview(headerView)

        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.isBordered = false
        backButton.wantsLayer = true
        backButton.layer?.cornerRadius = 14
        backButton.layer?.cornerCurve = .circular
        backButton.layer?.masksToBounds = true
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .bold))
        backButton.target = self
        backButton.action = #selector(onBackClicked)
        backButton.isHidden = true
        headerView.addSubview(backButton)

        let titleStack = NSStackView()
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1.5
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleStack)

        headerTitleLabel.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerSubtitleLabel.font = NSFont.systemFont(ofSize: 11.8, weight: .regular)
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(headerTitleLabel)
        headerTitleLabel.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(onHeaderTitleClicked)))
        titleStack.addArrangedSubview(headerSubtitleLabel)

        headerActionStack.orientation = .horizontal
        headerActionStack.spacing = 8
        headerActionStack.alignment = .centerY
        headerActionStack.translatesAutoresizingMaskIntoConstraints = false
        newPlaylistButton.onTap = { [weak self] in self?.onNewPlaylistClicked() }
        importFileButton.toolTip = "Import Playlist File (.m3u8, .m3u, .json)"
        importFileButton.onTap = { [weak self] in self?.onImportPlaylistFileClicked() }
        importLinkButton.onTap = { StatusItemManager.shared?.importPlaylistFromMenu() }
        refreshDiscoverButton.onTap = { [weak self] in
            guard let self else { return }
            triggerGooeyPlayEffect(on: self.refreshDiscoverButton, tint: self.palette.accent)
            if self.selectedMoodIndex > 0 && self.discoverMoods.indices.contains(self.selectedMoodIndex) {
                let mood = self.discoverMoods[self.selectedMoodIndex]
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "↻ Refreshing \(mood.label)…")
                self.loadMoodSelection(label: mood.label, query: mood.query ?? mood.label)
            } else {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "↻ Refreshing Home feed…")
                self.ensureDiscoverLoaded(force: true)
            }
        }
        discordHeaderButton.image = Self.makeDiscordIcon()
        discordHeaderButton.toolTip = "Join Discord"
        discordHeaderButton.onTap = { StatusItemManager.shared?.openDiscordFromMenu() }
        coffeeHeaderButton.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Buy Me a Coffee")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        coffeeHeaderButton.toolTip = "Buy Me a Coffee"
        coffeeHeaderButton.onTap = {
            if let url = URL(string: "https://buymeacoffee.com/shirkeharsh") {
                NSWorkspace.shared.open(url)
            }
        }
        githubHeaderButton.image = Self.makeGitHubIcon()
        githubHeaderButton.toolTip = "GitHub"
        githubHeaderButton.onTap = {
            if let url = URL(string: "https://github.com/shirkeharsh/mooziac") {
                NSWorkspace.shared.open(url)
            }
        }
        settingsHeaderButton.image = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: "Settings")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold))
        settingsHeaderButton.toolTip = "Settings"
        settingsHeaderButton.onTap = { [weak self] in self?.selectTab(.settings) }
        for b in [discordHeaderButton, coffeeHeaderButton, githubHeaderButton, settingsHeaderButton] {
            b.translatesAutoresizingMaskIntoConstraints = false
            b.imagePosition = .imageOnly
            b.imageScaling = .scaleProportionallyDown
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentHuggingPriority(.required, for: .vertical)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .vertical)
            b.widthAnchor.constraint(equalToConstant: 28).isActive = true
            b.heightAnchor.constraint(equalToConstant: 28).isActive = true
            b.layer?.cornerCurve = .circular
            b.layer?.cornerRadius = 14
            b.layer?.masksToBounds = true
        }
        headerDownloadProgressButton.translatesAutoresizingMaskIntoConstraints = false
        headerDownloadProgressButton.wantsLayer = true
        headerDownloadProgressButton.layer?.cornerCurve = .circular
        headerDownloadProgressButton.layer?.cornerRadius = 14
        headerDownloadProgressButton.layer?.masksToBounds = true
        headerDownloadProgressButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
        headerDownloadProgressButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
        headerDownloadProgressButton.isHidden = true
        headerDownloadProgressButton.target = self
        headerDownloadProgressButton.action = #selector(onHeaderDownloadProgressClicked)
        MainVideoWindowController.shared.onYouTubeDownloadProgress = { [weak self] state, tip in
            guard let self else { return }
            self.headerDownloadProgressButton.downloadState = state
            self.headerDownloadProgressButton.toolTip = tip ?? "Download Progress"
            self.headerDownloadProgressButton.isHidden = (state == .idleDownload)
        }
        DownloadManager.shared.onProgressUpdated = { [weak self] info in
            DispatchQueue.main.async {
                guard let self else { return }
                switch info.status {
                case .queued:
                    self.headerDownloadProgressButton.downloadState = .queued
                    self.headerDownloadProgressButton.toolTip = "Queued: \(info.title)"
                    self.headerDownloadProgressButton.isHidden = false
                case .downloading(let progress, let eta, let speed):
                    let pct = Int(round(progress * 100))
                    self.headerDownloadProgressButton.downloadState = .downloading(progress: progress, eta: eta.isEmpty ? speed : eta)
                    self.headerDownloadProgressButton.toolTip = "Downloading \(pct)% · \(info.title)"
                    self.headerDownloadProgressButton.isHidden = false
                case .completed:
                    self.headerDownloadProgressButton.downloadState = .completed
                    self.headerDownloadProgressButton.toolTip = "Downloaded: \(info.title)"
                    self.headerDownloadProgressButton.isHidden = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        guard let self, !DownloadManager.shared.isDownloading else { return }
                        self.headerDownloadProgressButton.downloadState = .idleDownload
                        self.headerDownloadProgressButton.isHidden = true
                    }
                case .failed(let msg):
                    self.headerDownloadProgressButton.downloadState = .idleDownload
                    self.headerDownloadProgressButton.toolTip = "Download failed: \(msg)"
                    self.headerDownloadProgressButton.isHidden = true
                }
            }
        }

        headerActionStack.heightAnchor.constraint(equalToConstant: 28).isActive = true
        headerActionStack.addArrangedSubview(importFileButton)
        headerActionStack.addArrangedSubview(importLinkButton)
        headerActionStack.addArrangedSubview(newPlaylistButton)
        headerActionStack.addArrangedSubview(sourceBadge)
        headerActionStack.addArrangedSubview(headerDownloadProgressButton)
        headerActionStack.addArrangedSubview(discordHeaderButton)
        headerActionStack.addArrangedSubview(coffeeHeaderButton)
        headerActionStack.addArrangedSubview(githubHeaderButton)
        headerActionStack.addArrangedSubview(settingsHeaderButton)
        headerView.addSubview(headerActionStack)

        // Search bar (19pt native Liquid Glass pill)
        searchContainer.translatesAutoresizingMaskIntoConstraints = false
        canvasHost.addSubview(searchContainer)
        let searchHost = searchContainer.body

        searchIconView.translatesAutoresizingMaskIntoConstraints = false
        searchIconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        searchHost.addSubview(searchIconView)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(onSearchSubmit)
        searchHost.addSubview(searchField)

        searchClearButton.translatesAutoresizingMaskIntoConstraints = false
        searchClearButton.isBordered = false
        searchClearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        searchClearButton.target = self
        searchClearButton.action = #selector(onClearSearch)
        searchClearButton.isHidden = true
        searchHost.addSubview(searchClearButton)

        // Full-height scroll view (NO player dock tray!)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed
        scrollView.usesPredominantAxisScrolling = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        canvasHost.addSubview(scrollView)

        youtubeHostView.translatesAutoresizingMaskIntoConstraints = false
        youtubeHostView.isHidden = true
        youtubeHostView.wantsLayer = true
        youtubeHostView.layer?.cornerRadius = 18
        youtubeHostView.layer?.cornerCurve = .continuous
        youtubeHostView.layer?.masksToBounds = true
        canvasHost.addSubview(youtubeHostView)

        let docView = FlippedStackContainerView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 18
        contentStack.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 26, right: 0)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(contentStack)
        scrollView.documentView = docView

        NSLayoutConstraint.activate([
            // Sidebar rail (clear of traffic lights)
            sidebarCard.topAnchor.constraint(equalTo: canvasHost.topAnchor, constant: 42),
            sidebarCard.leadingAnchor.constraint(equalTo: canvasHost.leadingAnchor, constant: Self.sidebarLeadingInset),
            sidebarCard.bottomAnchor.constraint(equalTo: canvasHost.bottomAnchor, constant: -16),
            sidebarCard.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),

            brandLogoView.topAnchor.constraint(equalTo: sideHost.topAnchor, constant: 8),
            brandLogoView.leadingAnchor.constraint(equalTo: sideHost.leadingAnchor, constant: 18),
            brandLogoView.trailingAnchor.constraint(equalTo: sideHost.trailingAnchor, constant: -18),
            brandLogoView.heightAnchor.constraint(equalToConstant: 48),

            accountCard.topAnchor.constraint(equalTo: brandLogoView.bottomAnchor, constant: 8),
            accountCard.leadingAnchor.constraint(equalTo: sideHost.leadingAnchor, constant: 10),
            accountCard.trailingAnchor.constraint(equalTo: sideHost.trailingAnchor, constant: -10),
            accountCard.heightAnchor.constraint(equalToConstant: 48),

            navStack.topAnchor.constraint(equalTo: accountCard.bottomAnchor, constant: 12),
            navStack.leadingAnchor.constraint(equalTo: sideHost.leadingAnchor, constant: 10),
            navStack.trailingAnchor.constraint(equalTo: sideHost.trailingAnchor, constant: -10),

            youtubeNavStack.topAnchor.constraint(equalTo: accountCard.bottomAnchor, constant: 12),
            youtubeNavStack.leadingAnchor.constraint(equalTo: sideHost.leadingAnchor, constant: 10),
            youtubeNavStack.trailingAnchor.constraint(equalTo: sideHost.trailingAnchor, constant: -10),

            miniPlayerCard.leadingAnchor.constraint(equalTo: sideHost.leadingAnchor, constant: 10),
            miniPlayerCard.trailingAnchor.constraint(equalTo: sideHost.trailingAnchor, constant: -10),
            miniPlayerCard.bottomAnchor.constraint(equalTo: sideHost.bottomAnchor, constant: -10),
            miniPlayerCard.heightAnchor.constraint(equalToConstant: 112),

            // Right main pane header
            headerView.topAnchor.constraint(equalTo: canvasHost.topAnchor, constant: 34),
            headerView.leadingAnchor.constraint(equalTo: sidebarCard.trailingAnchor, constant: Self.mainPaneGap),
            headerView.trailingAnchor.constraint(equalTo: canvasHost.trailingAnchor, constant: -Self.mainPaneTrailingInset),
            headerView.heightAnchor.constraint(equalToConstant: 48),

            backButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 28),
            backButton.heightAnchor.constraint(equalToConstant: 28),

            titleStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 0),
            titleStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: headerActionStack.leadingAnchor, constant: -12),

            headerActionStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerActionStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            // Search bar
            searchContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 12),
            searchContainer.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            searchContainer.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            searchContainer.heightAnchor.constraint(equalToConstant: 38),

            searchIconView.leadingAnchor.constraint(equalTo: searchHost.leadingAnchor, constant: 13),
            searchIconView.centerYAnchor.constraint(equalTo: searchHost.centerYAnchor),
            searchIconView.widthAnchor.constraint(equalToConstant: 16),
            searchIconView.heightAnchor.constraint(equalToConstant: 16),

            searchField.leadingAnchor.constraint(equalTo: searchIconView.trailingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: searchClearButton.leadingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: searchHost.centerYAnchor),

            searchClearButton.trailingAnchor.constraint(equalTo: searchHost.trailingAnchor, constant: -11),
            searchClearButton.centerYAnchor.constraint(equalTo: searchHost.centerYAnchor),
            searchClearButton.widthAnchor.constraint(equalToConstant: 18),
            searchClearButton.heightAnchor.constraint(equalToConstant: 18),

            // Full-height scroll view
            scrollView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: canvasHost.bottomAnchor, constant: -14),

            contentStack.topAnchor.constraint(equalTo: docView.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
        ])

        youtubeNormalConstraints = [
            youtubeHostView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 12),
            youtubeHostView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            youtubeHostView.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            youtubeHostView.bottomAnchor.constraint(equalTo: canvasHost.bottomAnchor, constant: -14),
        ]
        youtubeFullscreenConstraints = [
            youtubeHostView.topAnchor.constraint(equalTo: canvasHost.topAnchor),
            youtubeHostView.leadingAnchor.constraint(equalTo: canvasHost.leadingAnchor),
            youtubeHostView.trailingAnchor.constraint(equalTo: canvasHost.trailingAnchor),
            youtubeHostView.bottomAnchor.constraint(equalTo: canvasHost.bottomAnchor),
        ]
        NSLayoutConstraint.activate(youtubeNormalConstraints)

        updateSidebarCounts()
        updateAccountCard()
        updateHeaderVisuals()
    }

    // MARK: - Theme Application

    private func applyPalette(animated: Bool) {
        let p = GlassPalette.make(for: PlayerDesign.current, ambientColor: ambientDominantColor)
        self.palette = p

        if let window {
            window.appearance = NSAppearance(named: p.appearanceName)
        }
        glassView.applyPalette(p, animated: animated)
        brandLogoView.applyPalette(p)
        sidebarCard.applyStyle(fill: p.sidebarFill, isDark: !p.isLight, borderAlpha: p.isLight ? 0.14 : 0.15)
        searchContainer.applyStyle(fill: p.fieldFill, isDark: !p.isLight, borderAlpha: p.isLight ? 0.14 : 0.14)

        headerTitleLabel.textColor = p.textPrimary
        headerSubtitleLabel.textColor = p.textSecondary

        backButton.layer?.backgroundColor = p.pillFill.cgColor
        backButton.contentTintColor = p.textPrimary
        newPlaylistButton.applyPalette(p)
        importFileButton.applyPalette(p)
        importLinkButton.applyPalette(p)
        refreshDiscoverButton.applyPalette(p)
        sourceBadge.applyColors(text: p.textPrimary, fill: p.pillFill)
        discordHeaderButton.applyPalette(p)
        coffeeHeaderButton.applyPalette(p)
        coffeeHeaderButton.layer?.backgroundColor = NSColor(calibratedRed: 0xFF/255.0, green: 0xDD/255.0, blue: 0x00/255.0, alpha: p.isLight ? 0.92 : 0.16).cgColor
        coffeeHeaderButton.contentTintColor = p.isLight ? NSColor(calibratedRed: 0x0D/255.0, green: 0x0C/255.0, blue: 0x22/255.0, alpha: 1.0) : NSColor(calibratedRed: 0xFF/255.0, green: 0xDD/255.0, blue: 0x00/255.0, alpha: 1.0)
        githubHeaderButton.applyPalette(p)
        githubHeaderButton.contentTintColor = p.isLight ? NSColor(calibratedRed: 0x24/255.0, green: 0x29/255.0, blue: 0x2F/255.0, alpha: 1.0) : .white
        settingsHeaderButton.applyPalette(p)

        searchIconView.contentTintColor = p.textSecondary
        searchClearButton.contentTintColor = p.textSecondary
        searchField.textColor = p.textPrimary
        updateSearchPlaceholder()
        updateAccountCard()
        refreshMiniPlayer()

        for btn in navButtons {
            btn.updateStyle(selected: btn.tab == activeTab && !showingHistory && !showingEqualizer, palette: p)
        }
        for btn in actionButtons {
            btn.applyPalette(p)
        }
        for btn in ytActionButtons {
            btn.applyPalette(p)
        }
        let hostTheme = makeYouTubeHostTheme(from: p)
        NativeTheme.apply(
            isLight: hostTheme.isLight,
            accent: hostTheme.accent,
            glassFill: hostTheme.glassFill,
            glassStrongFill: hostTheme.glassStrongFill,
            glassBorder: hostTheme.glassBorder,
            textPrimary: hostTheme.textPrimary,
            textSecondary: hostTheme.textSecondary
        )
        MainVideoWindowController.shared.applyHostTheme(hostTheme)
    }

    private func makeYouTubeHostTheme(from p: GlassPalette) -> YouTubeHostTheme {
        let menuBg = (p.canvasTint.usingColorSpace(.sRGB) ?? NSColor(white: p.isLight ? 0.96 : 0.10, alpha: 1.0))
            .withAlphaComponent(0.94)
        return YouTubeHostTheme(
            isLight: p.isLight,
            accent: p.accent,
            onAccent: p.onAccent,
            glassFill: p.glassFill,
            glassStrongFill: p.pillFill,
            glassBorder: p.divider,
            menuBackground: menuBg,
            textPrimary: p.textPrimary,
            textSecondary: p.textSecondary
        )
    }

    private func startMiniPlayerTimer() {
        stopMiniPlayerTimer()
        let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.isOpen else {
                self?.stopMiniPlayerTimer()
                return
            }
            // Skip polling work when window is minimized/occluded or paused with no progress change.
            guard let win = self.window, win.isVisible, !win.isMiniaturized else { return }
            if !self.isYouTubeMode {
                self.sourceBadge.refresh()
            } else {
                self.sourceBadge.isHidden = true
            }
            guard NowPlayingManager.shared.currentState.isPlaying else { return }
            self.refreshMiniPlayer()
        }
        miniPlayerTimer = t
    }

    private func stopMiniPlayerTimer() {
        miniPlayerTimer?.invalidate()
        miniPlayerTimer = nil
    }

    private func refreshMiniPlayer() {
        if !isYouTubeMode {
            sourceBadge.refresh()
        } else {
            sourceBadge.isHidden = true
        }
        let state = NowPlayingManager.shared.currentState
        let fallbackArt = StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.artworkImageView.image
        miniPlayerCard.update(state: state, fallbackArtwork: fallbackArt, palette: palette)
    }

    private func updateAccountCard() {
        let signedIn = LikedSongsManager.shared.isSignedIn
        let identity = AccountSessionManager.shared.displayIdentity
        accountCard.configure(signedIn: signedIn, identity: identity, avatarImage: signedIn ? cachedAccountAvatarImage : nil, palette: palette)
        if signedIn {
            fetchAccountAvatarIfNeeded()
        } else {
            lastAccountAvatarURL = nil
            cachedAccountAvatarImage = nil
        }
    }

    private func fetchAccountAvatarIfNeeded() {
        guard !isFetchingAccountAvatar else { return }
        if cachedAccountAvatarImage != nil { return }
        isFetchingAccountAvatar = true

        // Primary: direct HTTP account/account_menu using signed-in cookies (works with 0 MB WebView playback!)
        YTMClient.shared.fetchAccountMenuInfo { [weak self] avatarURL, displayName in
            guard let self else { return }
            if let displayName, !displayName.isEmpty {
                AccountSessionManager.shared.updateDisplayIdentity(displayName)
                let signedIn = LikedSongsManager.shared.isSignedIn
                self.accountCard.configure(signedIn: signedIn, identity: displayName, avatarImage: self.cachedAccountAvatarImage, palette: self.palette)
            }
            if let avatarURL {
                self.downloadAccountAvatar(from: avatarURL)
                return
            }

            // Fallback: inspect live WebView DOM or InnerTubeClient if available
            let js = """
            (function() {
                try {
                    var sels = [
                        'ytmusic-settings-button img',
                        'ytmusic-account-chip-renderer img',
                        '#avatar-btn img',
                        'yt-img-shadow#avatar img',
                        'img[src*="googleusercontent.com"]',
                        'img[src*="ggpht.com"]'
                    ];
                    for (var i = 0; i < sels.length; i++) {
                        var el = document.querySelector(sels[i]);
                        if (el && el.src && el.src.indexOf('http') === 0) return el.src;
                    }
                    return '';
                } catch(e) { return ''; }
            })();
            """
            NowPlayingManager.shared.evaluateJSWithResult(js) { [weak self] result in
                guard let self else { return }
                if let str = result as? String, let url = URL(string: str), !str.isEmpty {
                    self.downloadAccountAvatar(from: url)
                    return
                }
                InnerTubeClient.shared.fetchAccountInfo { [weak self] fallbackURL, _ in
                    guard let self else { return }
                    if let fallbackURL {
                        self.downloadAccountAvatar(from: fallbackURL)
                    } else {
                        self.isFetchingAccountAvatar = false
                    }
                }
            }
        }
    }

    private func downloadAccountAvatar(from url: URL) {
        let key = url.absoluteString
        if key == lastAccountAvatarURL, cachedAccountAvatarImage != nil {
            isFetchingAccountAvatar = false
            return
        }
        lastAccountAvatarURL = key
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let img = data.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isFetchingAccountAvatar = false
                guard let img else { return }
                self.cachedAccountAvatarImage = img
                let signedIn = LikedSongsManager.shared.isSignedIn
                let identity = AccountSessionManager.shared.displayIdentity
                self.accountCard.configure(signedIn: signedIn, identity: identity, avatarImage: signedIn ? img : nil, palette: self.palette)
            }
        }.resume()
    }

    private func updateSearchPlaceholder() {
        let text: String
        if isYouTubeMode {
            text = "Search YouTube videos…"
        } else {
            switch activeTab {
            case .explore: text = "Search YouTube Music & press Enter to discover songs…"
            case .playlists: text = selectedPlaylist == nil ? "Filter playlists" : "Filter songs in playlist"
            case .downloads: text = "Filter offline downloads"
            case .settings: text = "Search all settings (audio, shortcuts, gestures, sync, ad block…)"
            case .quickApps: text = "Filter quick apps & tools…"
            }
        }
        searchField.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .foregroundColor: palette.textTertiary,
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
    }

    private func updateSidebarCounts() {
        let downloadsCount = LocalLibraryManager.shared.allTracks.count
        for btn in navButtons {
            switch btn.tab {
            case .explore: btn.setBadge(nil)
            case .playlists: btn.setBadge(nil)
            case .downloads: btn.setBadge(downloadsCount > 0 ? "\(downloadsCount)" : nil)
            case .settings: btn.setBadge(nil)
            case .quickApps: btn.setBadge(nil)
            }
        }
    }

    private static func makeDiscordIcon(size: CGFloat = 14) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let s = rect.width / 24.0
            let path = NSBezierPath()
            // Discord Clyde outer silhouette (24x24 viewBox)
            path.move(to: NSPoint(x: 20.317 * s, y: 4.37 * s))
            path.curve(to: NSPoint(x: 15.432 * s, y: 2.855 * s), controlPoint1: NSPoint(x: 18.787 * s, y: 3.668 * s), controlPoint2: NSPoint(x: 17.152 * s, y: 3.151 * s))
            path.curve(to: NSPoint(x: 14.824 * s, y: 4.104 * s), controlPoint1: NSPoint(x: 15.221 * s, y: 3.231 * s), controlPoint2: NSPoint(x: 14.974 * s, y: 3.738 * s))
            path.curve(to: NSPoint(x: 9.176 * s, y: 4.104 * s), controlPoint1: NSPoint(x: 12.95 * s, y: 3.825 * s), controlPoint2: NSPoint(x: 11.05 * s, y: 3.825 * s))
            path.curve(to: NSPoint(x: 8.56 * s, y: 2.855 * s), controlPoint1: NSPoint(x: 9.026 * s, y: 3.738 * s), controlPoint2: NSPoint(x: 8.771 * s, y: 3.231 * s))
            path.curve(to: NSPoint(x: 3.673 * s, y: 4.373 * s), controlPoint1: NSPoint(x: 6.84 * s, y: 3.152 * s), controlPoint2: NSPoint(x: 5.205 * s, y: 3.669 * s))
            path.curve(to: NSPoint(x: 0.996 * s, y: 17.274 * s), controlPoint1: NSPoint(x: 0.58 * s, y: 8.99 * s), controlPoint2: NSPoint(x: -0.258 * s, y: 13.492 * s))
            path.curve(to: NSPoint(x: 6.993 * s, y: 20.303 * s), controlPoint1: NSPoint(x: 2.752 * s, y: 18.567 * s), controlPoint2: NSPoint(x: 4.783 * s, y: 19.631 * s))
            path.curve(to: NSPoint(x: 8.277 * s, y: 18.218 * s), controlPoint1: NSPoint(x: 7.476 * s, y: 19.647 * s), controlPoint2: NSPoint(x: 7.906 * s, y: 18.95 * s))
            path.curve(to: NSPoint(x: 6.256 * s, y: 17.245 * s), controlPoint1: NSPoint(x: 7.571 * s, y: 17.952 * s), controlPoint2: NSPoint(x: 6.895 * s, y: 17.628 * s))
            path.curve(to: NSPoint(x: 6.752 * s, y: 16.854 * s), controlPoint1: NSPoint(x: 6.425 * s, y: 17.121 * s), controlPoint2: NSPoint(x: 6.591 * s, y: 16.991 * s))
            path.curve(to: NSPoint(x: 17.248 * s, y: 16.854 * s), controlPoint1: NSPoint(x: 10.16 * s, y: 18.425 * s), controlPoint2: NSPoint(x: 13.84 * s, y: 18.425 * s))
            path.curve(to: NSPoint(x: 17.744 * s, y: 17.245 * s), controlPoint1: NSPoint(x: 17.41 * s, y: 16.991 * s), controlPoint2: NSPoint(x: 17.575 * s, y: 17.121 * s))
            path.curve(to: NSPoint(x: 15.72 * s, y: 18.218 * s), controlPoint1: NSPoint(x: 17.105 * s, y: 17.628 * s), controlPoint2: NSPoint(x: 16.429 * s, y: 17.952 * s))
            path.curve(to: NSPoint(x: 17.004 * s, y: 20.303 * s), controlPoint1: NSPoint(x: 16.091 * s, y: 18.95 * s), controlPoint2: NSPoint(x: 16.521 * s, y: 19.647 * s))
            path.curve(to: NSPoint(x: 23.004 * s, y: 17.274 * s), controlPoint1: NSPoint(x: 19.217 * s, y: 19.631 * s), controlPoint2: NSPoint(x: 21.248 * s, y: 18.567 * s))
            path.curve(to: NSPoint(x: 20.317 * s, y: 4.37 * s), controlPoint1: NSPoint(x: 24.477 * s, y: 12.889 * s), controlPoint2: NSPoint(x: 23.14 * s, y: 8.431 * s))
            path.close()
            // Punch out left & right eyes using even-odd winding
            path.appendOval(in: NSRect(x: 6.85 * s, y: 10.6 * s, width: 3.35 * s, height: 3.7 * s))
            path.appendOval(in: NSRect(x: 13.8 * s, y: 10.6 * s, width: 3.35 * s, height: 3.7 * s))
            path.windingRule = .evenOdd
            NSColor.black.setFill()
            path.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    private static func makeGitHubIcon(size: CGFloat = 14) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let s = rect.width / 24.0
            let path = NSBezierPath()
            // GitHub Octocat mark (24x24 viewBox)
            path.move(to: NSPoint(x: 12 * s, y: 0.5 * s))
            path.curve(to: NSPoint(x: 0.5 * s, y: 12.0 * s), controlPoint1: NSPoint(x: 5.649 * s, y: 0.5 * s), controlPoint2: NSPoint(x: 0.5 * s, y: 5.649 * s))
            path.curve(to: NSPoint(x: 8.366 * s, y: 22.912 * s), controlPoint1: NSPoint(x: 0.5 * s, y: 17.081 * s), controlPoint2: NSPoint(x: 3.796 * s, y: 21.392 * s))
            path.curve(to: NSPoint(x: 9.156 * s, y: 22.352 * s), controlPoint1: NSPoint(x: 8.941 * s, y: 23.018 * s), controlPoint2: NSPoint(x: 9.156 * s, y: 22.662 * s))
            path.line(to: NSPoint(x: 9.156 * s, y: 20.382 * s))
            path.curve(to: NSPoint(x: 5.218 * s, y: 18.842 * s), controlPoint1: NSPoint(x: 5.959 * s, y: 21.076 * s), controlPoint2: NSPoint(x: 5.284 * s, y: 18.842 * s))
            path.curve(to: NSPoint(x: 4.103 * s, y: 17.284 * s), controlPoint1: NSPoint(x: 4.696 * s, y: 17.515 * s), controlPoint2: NSPoint(x: 3.943 * s, y: 17.162 * s))
            path.curve(to: NSPoint(x: 4.18 * s, y: 16.517 * s), controlPoint1: NSPoint(x: 3.06 * s, y: 16.571 * s), controlPoint2: NSPoint(x: 4.18 * s, y: 16.517 * s))
            path.curve(to: NSPoint(x: 5.94 * s, y: 17.702 * s), controlPoint1: NSPoint(x: 5.335 * s, y: 16.598 * s), controlPoint2: NSPoint(x: 5.94 * s, y: 17.702 * s))
            path.curve(to: NSPoint(x: 9.21 * s, y: 18.587 * s), controlPoint1: NSPoint(x: 6.965 * s, y: 19.459 * s), controlPoint2: NSPoint(x: 8.63 * s, y: 18.951 * s))
            path.curve(to: NSPoint(x: 9.963 * s, y: 16.715 * s), controlPoint1: NSPoint(x: 9.313 * s, y: 17.844 * s), controlPoint2: NSPoint(x: 9.61 * s, y: 17.337 * s))
            path.curve(to: NSPoint(x: 4.718 * s, y: 11.033 * s), controlPoint1: NSPoint(x: 7.41 * s, y: 16.425 * s), controlPoint2: NSPoint(x: 4.718 * s, y: 15.438 * s))
            path.curve(to: NSPoint(x: 5.908 * s, y: 7.934 * s), controlPoint1: NSPoint(x: 4.718 * s, y: 9.779 * s), controlPoint2: NSPoint(x: 5.166 * s, y: 8.754 * s))
            path.curve(to: NSPoint(x: 6.021 * s, y: 4.878 * s), controlPoint1: NSPoint(x: 5.788 * s, y: 7.641 * s), controlPoint2: NSPoint(x: 5.392 * s, y: 6.466 * s))
            path.curve(to: NSPoint(x: 9.184 * s, y: 6.082 * s), controlPoint1: NSPoint(x: 6.021 * s, y: 4.878 * s), controlPoint2: NSPoint(x: 6.992 * s, y: 4.567 * s))
            path.curve(to: NSPoint(x: 14.816 * s, y: 6.082 * s), controlPoint1: NSPoint(x: 10.976 * s, y: 5.584 * s), controlPoint2: NSPoint(x: 13.024 * s, y: 5.584 * s))
            path.curve(to: NSPoint(x: 17.979 * s, y: 4.878 * s), controlPoint1: NSPoint(x: 17.008 * s, y: 4.567 * s), controlPoint2: NSPoint(x: 17.979 * s, y: 4.878 * s))
            path.curve(to: NSPoint(x: 18.092 * s, y: 7.934 * s), controlPoint1: NSPoint(x: 18.608 * s, y: 6.466 * s), controlPoint2: NSPoint(x: 18.212 * s, y: 7.641 * s))
            path.curve(to: NSPoint(x: 19.282 * s, y: 11.033 * s), controlPoint1: NSPoint(x: 18.834 * s, y: 8.754 * s), controlPoint2: NSPoint(x: 19.282 * s, y: 9.779 * s))
            path.curve(to: NSPoint(x: 14.022 * s, y: 16.706 * s), controlPoint1: NSPoint(x: 19.282 * s, y: 15.449 * s), controlPoint2: NSPoint(x: 16.583 * s, y: 16.422 * s))
            path.curve(to: NSPoint(x: 14.835 * s, y: 19.233 * s), controlPoint1: NSPoint(x: 14.47 * s, y: 17.09 * s), controlPoint2: NSPoint(x: 14.835 * s, y: 17.85 * s))
            path.line(to: NSPoint(x: 14.835 * s, y: 22.352 * s))
            path.curve(to: NSPoint(x: 15.634 * s, y: 22.912 * s), controlPoint1: NSPoint(x: 14.835 * s, y: 22.662 * s), controlPoint2: NSPoint(x: 15.059 * s, y: 23.018 * s))
            path.curve(to: NSPoint(x: 23.5 * s, y: 12.0 * s), controlPoint1: NSPoint(x: 20.204 * s, y: 21.392 * s), controlPoint2: NSPoint(x: 23.5 * s, y: 17.081 * s))
            path.curve(to: NSPoint(x: 12 * s, y: 0.5 * s), controlPoint1: NSPoint(x: 23.5 * s, y: 5.649 * s), controlPoint2: NSPoint(x: 18.351 * s, y: 0.5 * s))
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    private func enterYouTubeMode() {
        // Pause any playing music so song audio never clashes with YouTube videos.
        BridgePlayerEngine.shared.pausePlayback()
        NativeAudioPlayer.shared.pause()
        NowPlayingManager.shared.pause()
        NowPlayingManager.shared.applyOptimisticPlayState(false)
        refreshMiniPlayer()

        isYouTubeMode = true
        youtubeHeaderTitle = "YouTube"
        youtubeHeaderSubtitle = "Watch, Shorts, Playlists & Subscriptions"
        musicNavStack.isHidden = true
        youtubeNavStack.isHidden = false
        scrollView.isHidden = true
        youtubeHostView.isHidden = false
        searchQuery = ""
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        let yt = MainVideoWindowController.shared
        let returningFromPiP = yt.isPiPPoppedOutForHub || yt.isPiPActive || VideoPlayerCoordinator.shared.currentState.isPictureInPicture
        if yt.embedInto(host: youtubeHostView) {
            yt.applyHostTheme(makeYouTubeHostTheme(from: palette))
            if returningFromPiP {
                yt.popInPiPForYouTube()
            }
        }
        updateHeaderVisuals()
        if let win = window { win.makeKeyAndOrderFront(nil) }
    }

    public func setEmbeddedVideoFullscreen(_ fullscreen: Bool) {
        guard isEmbeddedVideoFullscreen != fullscreen else { return }
        isEmbeddedVideoFullscreen = fullscreen
        sidebarCard.isHidden = fullscreen
        headerTitleLabel.superview?.superview?.isHidden = fullscreen
        searchContainer.isHidden = fullscreen
        if fullscreen { hideYouTubeSuggestions() }
        if fullscreen {
            NSLayoutConstraint.deactivate(youtubeNormalConstraints)
            NSLayoutConstraint.activate(youtubeFullscreenConstraints)
            youtubeHostView.layer?.cornerRadius = 0
        } else {
            NSLayoutConstraint.deactivate(youtubeFullscreenConstraints)
            NSLayoutConstraint.activate(youtubeNormalConstraints)
            youtubeHostView.layer?.cornerRadius = 18
        }
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func exitYouTubeMode(keepPiPAlive: Bool = false) {
        guard isYouTubeMode else { return }
        if isEmbeddedVideoFullscreen {
            setEmbeddedVideoFullscreen(false)
        }
        isYouTubeMode = false
        searchDebounceWorkItem?.cancel()
        ytSuggestTask?.cancel()
        hideYouTubeSuggestions()
        let yt = MainVideoWindowController.shared
        if keepPiPAlive && yt.hasActivePlayingVideo {
            yt.popOutPiPForHubNavigation()
        } else {
            yt.detachFromEmbed()
        }
        youtubeHostView.isHidden = true
        scrollView.isHidden = false
        youtubeNavStack.isHidden = true
        musicNavStack.isHidden = false
        updateHeaderVisuals()
        updateSearchPlaceholder()
    }

    private func selectTab(_ tab: Tab) {
        if isYouTubeMode {
            exitYouTubeMode(keepPiPAlive: tab == .settings)
        } else if tab != .settings && (MainVideoWindowController.shared.isPiPPoppedOutForHub || MainVideoWindowController.shared.isPiPActive) {
            // Never leave an orphaned YouTube PiP floating when switching back to Music tabs.
            MainVideoWindowController.shared.detachFromEmbed()
        }
        showingHistory = false
        showingEqualizer = false
        activeTab = tab
        if tab != .playlists { selectedPlaylist = nil }
        if tab != .settings { selectedSettingsCategory = nil }
        if tab != .explore { clearSearchState() }
        searchQuery = ""
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        updateHeaderVisuals()
        reloadContent()
        if tab == .explore {
            ensureDiscoverLoaded(force: false)
        }
    }

    /// Clicking the "YouTube" title works like YouTube's logo: go to Home and refresh it.
    @objc private func onHeaderTitleClicked() {
        guard isYouTubeMode else { return }
        searchDebounceWorkItem?.cancel()
        ytSuggestTask?.cancel()
        hideYouTubeSuggestions()
        searchQuery = ""
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        window?.makeFirstResponder(nil)
        youtubeHeaderTitle = "YouTube"
        youtubeHeaderSubtitle = "Watch, Shorts, Playlists & Subscriptions"
        updateHeaderVisuals()
        MainVideoWindowController.shared.embeddedNativeShell?.selectDestination(.home)
    }

    private func updateHeaderVisuals() {
        if isYouTubeMode {
            headerTitleLabel.stringValue = youtubeHeaderTitle
            headerTitleLabel.font = NSFont.systemFont(ofSize: 24, weight: .bold)
            headerSubtitleLabel.stringValue = youtubeHeaderSubtitle
            backButton.isHidden = false
            newPlaylistButton.isHidden = true
            importFileButton.isHidden = true
            importLinkButton.isHidden = true
            refreshDiscoverButton.isHidden = true
            sourceBadge.isHidden = true
            if let titleParent = headerTitleLabel.superview, let headerView = titleParent.superview {
                for c in headerView.constraints where c.firstAttribute == .leading && c.firstItem === titleParent {
                    c.constant = 38
                }
            }
            updateResponsiveHeaderActions()
            updateSearchPlaceholder()
            return
        }
        sourceBadge.isHidden = false
        for btn in navButtons {
            btn.updateStyle(selected: btn.tab == activeTab && !showingHistory && !showingEqualizer, palette: palette)
        }
        let inPlaylistDetail = (activeTab == .playlists && selectedPlaylist != nil)
        let inSettingsDetail = (activeTab == .settings && selectedSettingsCategory != nil && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let inArtistDetail = (activeTab == .explore && selectedArtist != nil)
        let showBack = inPlaylistDetail || inSettingsDetail || inArtistDetail
        backButton.isHidden = !showBack

        newPlaylistButton.isHidden = !(activeTab == .playlists && !inPlaylistDetail)
        importFileButton.isHidden = !(activeTab == .playlists && !inPlaylistDetail)
        importLinkButton.isHidden = !(activeTab == .playlists && !inPlaylistDetail)
        refreshDiscoverButton.isHidden = !(activeTab == .explore && !inArtistDetail && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        if inPlaylistDetail, let pl = selectedPlaylist {
            headerTitleLabel.stringValue = pl.name
            headerTitleLabel.font = NSFont.systemFont(ofSize: 21, weight: .bold)
            headerSubtitleLabel.stringValue = "\(pl.itemCount) \(pl.itemCount == 1 ? "song" : "songs")" + (pl.isSmart ? " · Smart Playlist" : "")
        } else if inArtistDetail, let artist = selectedArtist {
            headerTitleLabel.stringValue = artist.name
            headerTitleLabel.font = NSFont.systemFont(ofSize: 22, weight: .bold)
            headerSubtitleLabel.stringValue = artist.subtitle.isEmpty ? "Artist" : artist.subtitle
        } else if inSettingsDetail, let cat = selectedSettingsCategory {
            headerTitleLabel.stringValue = cat.title
            headerTitleLabel.font = NSFont.systemFont(ofSize: 22, weight: .bold)
            headerSubtitleLabel.stringValue = cat.subtitle
        } else if activeTab == .explore {
            headerTitleLabel.stringValue = Self.timeOfDayGreeting()
            headerTitleLabel.font = NSFont.systemFont(ofSize: 24, weight: .bold)
            headerSubtitleLabel.stringValue = activeTab.subtitle
        } else {
            headerTitleLabel.stringValue = activeTab.title
            headerTitleLabel.font = NSFont.systemFont(ofSize: 24, weight: .bold)
            headerSubtitleLabel.stringValue = activeTab.subtitle
        }

        if let titleParent = headerTitleLabel.superview, let headerView = titleParent.superview {
            for c in headerView.constraints where c.firstAttribute == .leading && c.firstItem === titleParent {
                c.constant = showBack ? 38 : 0
            }
        }
        updateResponsiveHeaderActions()
        updateSearchPlaceholder()
    }

    private func updateResponsiveHeaderActions() {
        guard let headerView = headerTitleLabel.superview?.superview else { return }
        updateResponsiveHeaderActions(for: headerView.bounds.width)
    }

    private func updateResponsiveHeaderActions(for width: CGFloat) {
        let hideCommunityActions = width < 560
        discordHeaderButton.isHidden = hideCommunityActions
        coffeeHeaderButton.isHidden = hideCommunityActions
        githubHeaderButton.isHidden = hideCommunityActions
        let compactPlaylistActions = width < 360
        if compactPlaylistActions != hasCompactPlaylistHeaderActions {
            hasCompactPlaylistHeaderActions = compactPlaylistActions
            newPlaylistButton.title = compactPlaylistActions ? "" : "New Playlist"
            importFileButton.title = compactPlaylistActions ? "" : "Import File"
            importLinkButton.title = compactPlaylistActions ? "" : "Import Link"
            for button in [newPlaylistButton, importFileButton, importLinkButton] {
                button.imagePosition = compactPlaylistActions ? .imageOnly : .imageLeading
            }
            newPlaylistButton.toolTip = "New Playlist"
            importFileButton.toolTip = "Import Playlist File"
            importLinkButton.toolTip = "Import Playlist Link"
        }
        if !isYouTubeMode {
            sourceBadge.isHidden = width < 470
        }
    }

    @objc private func onHeaderDownloadProgressClicked() {
        if isYouTubeMode {
            MainVideoWindowController.shared.embeddedNativeShell?.selectDestination(.downloads)
            youtubeHeaderTitle = "YouTube · Downloads"
            youtubeHeaderSubtitle = "Embedded YouTube Mode"
            updateHeaderVisuals()
        } else {
            selectTab(.downloads)
        }
    }

    @objc private func onBackClicked() {
        if isYouTubeMode {
            // Always stay inside YouTube when pressing '<' — only "Back to Music" in the left panel returns to Music.
            if !MainVideoWindowController.shared.navigateBackInEmbed() {
                MainVideoWindowController.shared.embeddedNativeShell?.selectDestination(.home)
            }
            youtubeHeaderTitle = "YouTube"
            youtubeHeaderSubtitle = "Watch, Shorts, Playlists & Subscriptions"
            updateHeaderVisuals()
            return
        }
        if activeTab == .explore && selectedArtist != nil {
            selectedArtist = nil
            artistSongs = []
            artistVideos = []
            isLoadingArtist = false
            updateHeaderVisuals()
            reloadContent()
            return
        }
        if activeTab == .playlists && selectedPlaylist != nil {
            selectedPlaylist = nil
        } else if activeTab == .settings && selectedSettingsCategory != nil {
            selectedSettingsCategory = nil
        }
        searchQuery = ""
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        updateHeaderVisuals()
        reloadContent()
    }

    private func clearSearchState() {
        moodRequestToken = UUID()
        isLoadingDiscover = false
        moodTracks = []
        searchTopArtist = nil
        searchTopTrack = nil
        searchArtists = []
        searchVideos = []
        selectedArtist = nil
        artistSongs = []
        artistVideos = []
        isLoadingArtist = false
    }

    @objc private func onClearSearch() {
        searchDebounceWorkItem?.cancel()
        searchQuery = ""
        searchField.stringValue = ""
        searchClearButton.isHidden = true
        ytSuggestTask?.cancel()
        hideYouTubeSuggestions()
        if isYouTubeMode { return }
        if activeTab == .explore {
            clearSearchState()
            selectedMoodIndex = 0
        }
        reloadContent()
    }

    @objc private func onSearchSubmit() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if isYouTubeMode {
            searchDebounceWorkItem?.cancel()
            ytSuggestTask?.cancel()
            hideYouTubeSuggestions()
            youtubeHeaderTitle = "YouTube · \(q)"
            youtubeHeaderSubtitle = "Search results"
            updateHeaderVisuals()
            MainVideoWindowController.shared.embeddedNativeShell?.performExternalSearch(q)
            return
        }
        guard activeTab == .explore else { return }
        showingHistory = false
        showingEqualizer = false
        searchDebounceWorkItem?.cancel()
        selectedArtist = nil
        performRichSearch(query: q)
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === searchField else { return }
        searchQuery = field.stringValue
        searchClearButton.isHidden = searchQuery.isEmpty
        if isYouTubeMode {
            scheduleYouTubeSuggestions()
            return
        }
        if activeTab != .explore {
            reloadContent()
            return
        }
        searchDebounceWorkItem?.cancel()
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count >= 2 {
            showingHistory = false
            showingEqualizer = false
        }
        if q.isEmpty {
            clearSearchState()
            selectedMoodIndex = 0
            reloadContent()
            return
        }
        guard q.count >= 2 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeTab == .explore else { return }
            let liveQ = self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard liveQ == q else { return }
            self.selectedArtist = nil
            self.performRichSearch(query: liveQ)
        }
        searchDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    // MARK: YouTube search suggestions

    private func scheduleYouTubeSuggestions() {
        searchDebounceWorkItem?.cancel()
        ytSuggestTask?.cancel()
        ytSuggestionIndex = -1
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            hideYouTubeSuggestions()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.fetchYouTubeSuggestions(for: q) }
        searchDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func fetchYouTubeSuggestions(for query: String) {
        var comps = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "firefox"),
            URLQueryItem(name: "ds", value: "yt"),
            URLQueryItem(name: "ie", value: "utf-8"),
            URLQueryItem(name: "oe", value: "utf-8"),
            URLQueryItem(name: "q", value: query)
        ]
        guard let url = comps?.url else { return }
        ytSuggestTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  arr.count >= 2,
                  let list = arr[1] as? [String] else { return }
            DispatchQueue.main.async {
                guard let self, self.isYouTubeMode, self.searchField.currentEditor() != nil,
                      self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
                self.showYouTubeSuggestions(Array(list.prefix(8)))
            }
        }
        ytSuggestTask?.resume()
    }

    private func showYouTubeSuggestions(_ items: [String]) {
        guard !items.isEmpty, let host = searchContainer.superview else {
            hideYouTubeSuggestions()
            return
        }
        let dropdown = ytSuggestionsView
        if dropdown.superview == nil {
            dropdown.translatesAutoresizingMaskIntoConstraints = false
            dropdown.wantsLayer = true
            dropdown.layer?.zPosition = 999
            dropdown.onSelect = { [weak self] query in self?.pickYouTubeSuggestion(query) }
            // Added last so it floats above the YouTube view.
            host.addSubview(dropdown, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                dropdown.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 6),
                dropdown.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor),
                dropdown.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor)
            ])
        }
        ytSuggestions = items
        ytSuggestionIndex = -1
        dropdown.configure(items: items)
        dropdown.isHidden = false
    }

    private func hideYouTubeSuggestions() {
        ytSuggestionsView.isHidden = true
        ytSuggestions = []
        ytSuggestionIndex = -1
    }

    private func pickYouTubeSuggestion(_ query: String) {
        searchField.stringValue = query
        searchQuery = query
        searchClearButton.isHidden = false
        onSearchSubmit()
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField, isYouTubeMode, !ytSuggestionsView.isHidden else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            ytSuggestionIndex = min(ytSuggestions.count - 1, ytSuggestionIndex + 1)
        case #selector(NSResponder.moveUp(_:)):
            ytSuggestionIndex = max(-1, ytSuggestionIndex - 1)
        case #selector(NSResponder.cancelOperation(_:)):
            hideYouTubeSuggestions()
            return true
        case #selector(NSResponder.insertNewline(_:)) where ytSuggestions.indices.contains(ytSuggestionIndex):
            pickYouTubeSuggestion(ytSuggestions[ytSuggestionIndex])
            return true
        default:
            return false
        }
        ytSuggestionsView.setHighlighted(index: ytSuggestionIndex)
        return true
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === searchField else { return }
        // Short delay so a click on a suggestion lands first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.searchField.currentEditor() == nil else { return }
            self.hideYouTubeSuggestions()
        }
    }

    private func onNewPlaylistClicked() {
        let alert = NSAlert()
        alert.messageText = "New Playlist"
        alert.informativeText = "Enter a name for your new playlist."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "Late Night Vibes"
        alert.accessoryView = input
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                _ = PlaylistManager.shared.createPlaylist(name: name)
                updateSidebarCounts()
                reloadContent()
            }
        }
    }

    private func onImportPlaylistFileClicked() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "m3u8") ?? .plainText,
            UTType(filenameExtension: "m3u") ?? .plainText,
            .json
        ]
        panel.prompt = "Import Playlist"
        panel.message = "Choose a supported playlist file (.m3u8, .m3u, or .json)."

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let fileURL = panel.url else { return }
            do {
                let data = try Data(contentsOf: fileURL)
                let result = try PlaylistFileCodec.decode(data, from: fileURL)
                guard !result.document.tracks.isEmpty else {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "⚠️ No tracks found in playlist file")
                    return
                }
                guard PlaylistManager.shared.importPlaylistFile(result.document) != nil else {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✕ Couldn't create playlist")
                    return
                }
                let skippedNote = result.skippedEntryCount > 0 ? " (\(result.skippedEntryCount) skipped)" : ""
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Imported \"\(result.document.name)\" (\(result.document.tracks.count) tracks)\(skippedNote)")
                self?.updateSidebarCounts()
                self?.reloadContent()
            } catch {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
            }
        }

        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handleResponse)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: handleResponse)
        }
    }

    // MARK: - Responsive Grid Metrics

    private var availableContentWidth: CGFloat {
        if let exploreContentWidthOverride { return exploreContentWidthOverride }
        let w = scrollView.contentView.bounds.width
        if w > 100 { return w }
        let rootWidth = window?.contentView?.bounds.width ?? 0
        return rootWidth > 100
            ? max(0, rootWidth - Self.horizontalChromeWidth)
            : (defaultWidth - Self.horizontalChromeWidth)
    }

    private func exploreGridColumnCount(for width: CGFloat) -> Int {
        if selectedMoodIndex > 0 {
            return max(1, Int((width + 14) / (responsiveArtworkTileWidth(for: width) + 14)))
        }
        let minimumColumnWidth: CGFloat = 190
        return max(1, min(3, Int((width + 12) / (minimumColumnWidth + 12))))
    }

    private func responsiveArtworkTileWidth(for width: CGFloat) -> CGFloat {
        // Keep two tiles and their gutter within the available Home content width,
        // while preserving the desktop size when the pane has room.
        let twoColumnWidth = max(112, (width - 14) / 2)
        return min(Self.cardTileWidth, twoColumnWidth)
    }

    private func responsiveVideoTileWidth(for width: CGFloat) -> CGFloat {
        min(304, max(180, width * 0.72))
    }

    private func exploreLayoutNeedsReflow(for width: CGFloat) -> Bool {
        let columns = exploreGridColumnCount(for: width)
        let artworkWidth = responsiveArtworkTileWidth(for: width)
        let videoWidth = responsiveVideoTileWidth(for: width)
        let artworkChanged = lastExploreArtworkTileWidth.map { abs($0 - artworkWidth) >= 16 } ?? true
        let videoChanged = lastExploreVideoTileWidth.map { abs($0 - videoWidth) >= 20 } ?? true
        return lastExploreGridColumnCount != columns || artworkChanged || videoChanged
    }

    private func makeResponsiveCardGrid(views: [NSView], minCardWidth: CGFloat = 148, spacing: CGFloat = 14, maxCols: Int = 5) -> NSView {
        let avail = availableContentWidth
        let cols = max(2, min(maxCols, Int((avail + spacing) / (minCardWidth + spacing))))

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = spacing + 2
        grid.translatesAutoresizingMaskIntoConstraints = false

        var idx = 0
        while idx < views.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.alignment = .top
            row.spacing = spacing
            row.translatesAutoresizingMaskIntoConstraints = false

            for _ in 0..<cols {
                if idx < views.count {
                    row.addArrangedSubview(views[idx])
                    idx += 1
                } else {
                    let spacer = NSView()
                    spacer.translatesAutoresizingMaskIntoConstraints = false
                    row.addArrangedSubview(spacer)
                }
            }
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        return grid
    }

    private func presentInWindowSignIn() {
        guard signInOverlay == nil else { return }
        let host = glassView.body
        let overlay = InWindowSignInOverlay(palette: palette) { [weak self] in
            self?.dismissInWindowSignIn()
        } onSignedIn: { [weak self] in
            LikedSongsManager.shared.refreshSignInStatus()
            self?.updateAccountCard()
            self?.dismissInWindowSignIn()
            if self?.activeTab == .explore {
                self?.ensureDiscoverLoaded(force: true)
            }
        }
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.alphaValue = 0.0
        host.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: host.topAnchor, constant: 28),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -16),
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
        ])
        signInOverlay = overlay
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            overlay.animator().alphaValue = 1.0
        }
    }

    private func dismissInWindowSignIn() {
        guard let overlay = signInOverlay else { return }
        signInOverlay = nil
        overlay.tearDownWebView()
        LikedSongsManager.shared.refreshSignInStatus()
        updateAccountCard()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            overlay.animator().alphaValue = 0.0
        }, completionHandler: {
            overlay.removeFromSuperview()
        })
    }

    /// Left-aligned square artwork grid sized from the available Home pane width.
    private func makeFixedSquareGrid(views: [NSView], tileWidth: CGFloat = LiquidGlassDockWindowController.cardTileWidth, spacing: CGFloat = 14) -> NSView {
        let avail = availableContentWidth
        let cols = exploreGridColumnOverride ?? max(1, Int((avail + spacing) / (tileWidth + spacing)))

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = spacing + 4
        grid.translatesAutoresizingMaskIntoConstraints = false

        var idx = 0
        while idx < views.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .gravityAreas
            row.alignment = .top
            row.spacing = spacing
            row.translatesAutoresizingMaskIntoConstraints = false

            for _ in 0..<cols where idx < views.count {
                let v = views[idx]
                v.translatesAutoresizingMaskIntoConstraints = false
                row.addArrangedSubview(v)
                idx += 1
            }
            let spacer = NSView()
            spacer.translatesAutoresizingMaskIntoConstraints = false
            spacer.setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
            row.addArrangedSubview(spacer)

            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        return grid
    }

    /// Apple Music / Kaset style inline Gallery: Backstage horizontal shelf with smooth axis-locked motion
    /// and larger fixed square artwork tiles from row 2 onward.
    private func makeHorizontalShelf(views: [NSView], tileWidth: CGFloat = LiquidGlassDockWindowController.cardTileWidth, spacing: CGFloat = 14) -> NSView {
        let shelfScroll = BackstageShelfScrollView()
        shelfScroll.drawsBackground = false
        shelfScroll.hasHorizontalScroller = false
        shelfScroll.hasVerticalScroller = false
        shelfScroll.borderType = .noBorder
        shelfScroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedStackContainerView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.wantsLayer = true
            stack.addArrangedSubview(v)
        }
        doc.addSubview(stack)
        shelfScroll.documentView = doc
        shelfScroll.attachMotionStack(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -4),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.heightAnchor.constraint(equalTo: shelfScroll.contentView.heightAnchor),
        ])
        let container = KasetShelfContainerView(scrollView: shelfScroll, height: tileWidth + 46, arrowYOffset: -20, palette: palette)
        return container
    }

    // MARK: - Content Routing

    private func clearStack() {
        for v in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    private func reloadContent(preserveScroll: Bool = false) {
        let t0 = CACurrentMediaTime()
        let savedOrigin = preserveScroll ? scrollView.contentView.bounds.origin : .zero
        updateSidebarCounts()
        updateAccountCard()
        updateHeaderVisuals()
        clearStack()

        // History and Equalizer sit on top of the current tab, so a background
        // refresh or resize must rebuild them rather than the tab underneath.
        if showingHistory || showingEqualizer {
            headerTitleLabel.stringValue = showingHistory ? "History" : "10-band Equalizer"
            headerSubtitleLabel.stringValue = showingHistory
                ? "Recently played tracks"
                : "Parametric peaking EQ & preamp for online and local playback"
            if showingHistory { buildHistoryView() } else { buildEqualizerView() }
            if preserveScroll {
                scrollView.layoutSubtreeIfNeeded()
                let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, savedOrigin.y), maxY)))
            } else {
                scrollView.contentView.scroll(to: .zero)
            }
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }

        switch activeTab {
        case .explore:
            buildExploreView()
        case .playlists:
            if let pl = selectedPlaylist {
                buildPlaylistDetail(pl)
            } else {
                buildPlaylistsGrid()
            }
        case .downloads:
            buildDownloadsView()
        case .settings:
            buildSettingsHub()
        case .quickApps:
            buildQuickAppsView()
        }

        if preserveScroll {
            scrollView.layoutSubtreeIfNeeded()
            let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - scrollView.contentView.bounds.height)
            let clamped = NSPoint(x: 0, y: min(max(0, savedOrigin.y), maxY))
            scrollView.contentView.scroll(to: clamped)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        let buildMs = (CACurrentMediaTime() - t0) * 1000.0
        let tabVal = activeTab.rawValue
        let itemCount = contentStack.arrangedSubviews.count
        let glassStats = Self.countGlassViews(in: window?.contentView)
        BridgeIssueLogger.shared.info("HUB_PERF", String(format: "RELOAD tab=%d preserve=%@ build=%.1fms sections=%d glass=%d interactiveGlass=%d savedY=%.1f", tabVal, preserveScroll ? "true" : "false", buildMs, itemCount, glassStats.total, glassStats.interactive, savedOrigin.y))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let clip = self.scrollView.contentView.bounds
            let docFrame = self.scrollView.documentView?.frame ?? .zero
            let stackFrame = self.contentStack.frame
            let canScrollY = docFrame.height > clip.height + 1
            BridgeIssueLogger.shared.info("HUB_SCROLL", String(format: "LAYOUT_GEOM tab=%d clip=%@ doc=%@ stack=%@ canScrollY=%@ hasVScroller=%@", tabVal, Self.fmtRect(clip), Self.fmtRect(docFrame), Self.fmtRect(stackFrame), canScrollY ? "true" : "false", self.scrollView.hasVerticalScroller ? "true" : "false"))
        }
    }

    /// Short lists keep the grouped card; long ones are virtualized to save memory.
    private func addTrackList(title: String, count: Int, makeRow: @escaping (Int) -> NSView) {
        if count <= 60 {
            addFullWidth(makeGroupedSection(title: title, rows: (0..<count).map(makeRow)))
            return
        }
        addFullWidth(makeSectionHeader(title))
        addFullWidth(VirtualRowListView(count: count, makeRow: makeRow))
    }

    private func addFullWidth(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    // MARK: - Explore / Discover (Live YTM Shelves + Moods + Recently Played)

    private func ensureDiscoverLoaded(force: Bool) {
        let rev = RecommendationEngine.shared.tasteRevision
        let tasteChanged = rev != lastDiscoverTasteRevision
        if !force, !tasteChanged, let last = lastDiscoverLoadAt, Date().timeIntervalSince(last) < 180, !discoverShelves.isEmpty {
            return
        }
        guard !isLoadingDiscover else { return }
        lastDiscoverTasteRevision = rev
        RecommendationEngine.shared.suggestions(force: force || tasteChanged) { [weak self] tracks in
            guard let self, self.suggestedTracks.map(\.videoId) != tracks.map(\.videoId) else { return }
            self.suggestedTracks = tracks
            if self.activeTab == .explore && !self.isYouTubeMode && self.selectedMoodIndex == 0
                && self.selectedArtist == nil && self.searchQuery.isEmpty {
                self.scheduleDebouncedReload(preserveScroll: true)
            }
        }
        isLoadingDiscover = true
        if force {
            homeContinuation = nil
            exploreContinuation = nil
            discoverFallbackSeedIndex = (discoverFallbackSeedIndex + 1) % max(1, discoverFallbackTopics.count)
            seenDiscoverShelfTitles.removeAll()
            discoverShelves.removeAll()
            previousMusicVideoIds = Set(musicVideos.map(\.videoId))
            loadMoreMusicVideos(reset: true)
            if activeTab == .explore {
                reloadContent(preserveScroll: false)
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        } else if lastDiscoverLoadAt != nil && !musicVideos.isEmpty {
            previousMusicVideoIds = Set(musicVideos.map(\.videoId))
            loadMoreMusicVideos(reset: true)
        } else if musicVideos.isEmpty {
            loadMoreMusicVideos(reset: false)
        }

        let group = DispatchGroup()
        var homeShelves: [DiscoverShelf] = []
        var exploreShelves: [DiscoverShelf] = []
        var liveMoodChips: [(label: String, query: String?)] = []
        var liveMoodParams: [String: String] = [:]
        var nextHomeCont: String?
        var nextExploreCont: String?
        var fallbackTracks: [YTMClient.Track] = []

        group.enter()
        YTMClient.shared.browse(browseId: "FEmusic_explore") { result in
            if case .success(let json) = result {
                exploreShelves = Self.parseDiscoverShelves(from: json, maxShelves: 4, maxItemsPerShelf: 8)
                nextExploreCont = Self.extractDiscoverContinuation(from: json)
            }
            group.leave()
        }

        group.enter()
        YTMClient.shared.browse(browseId: "FEmusic_home") { result in
            if case .success(let json) = result {
                let allShelves = Self.parseDiscoverShelves(from: json, maxShelves: 20, maxItemsPerShelf: 9)
                let dial = ["speed dial", "listen again", "quick picks"].lazy
                    .compactMap { name in allShelves.first { $0.title.lowercased().contains(name) } }
                    .first
                DispatchQueue.main.async { self.ytSpeedDial = dial?.items ?? [] }
                homeShelves = Array(allShelves.filter { $0.title != dial?.title }.prefix(4))
                nextHomeCont = Self.extractDiscoverContinuation(from: json)
                let parsed = Self.parseLiveMoodChips(from: json)
                liveMoodChips = parsed.chips
                liveMoodParams = parsed.paramsByLabel
            }
            group.leave()
        }

        group.enter()
        let trendingTopic = force
            ? discoverFallbackTopics[discoverFallbackSeedIndex % discoverFallbackTopics.count]
            : "trending top songs \(Self.currentRegionName)"
        YTMClient.shared.searchTracks(query: trendingTopic, filter: .songs, limit: 12) { result in
            if case .success(let tracks) = result {
                fallbackTracks = force ? tracks.shuffled() : tracks
            }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.isLoadingDiscover = false
            self.lastDiscoverLoadAt = Date()
            self.homeContinuation = nextHomeCont
            self.exploreContinuation = nextExploreCont

            if !liveMoodParams.isEmpty {
                self.moodChipParams = liveMoodParams
            }
            if liveMoodChips.count >= 3 {
                var merged: [(label: String, query: String?)] = [("For You", nil)]
                var seen = Set<String>(["for you"])
                for chip in (liveMoodChips + Self.defaultRegionalMoods()) {
                    let key = chip.label.lowercased()
                    if !key.isEmpty && seen.insert(key).inserted {
                        merged.append(chip)
                    }
                    if merged.count >= 12 { break }
                }
                self.discoverMoods = merged
            }

            var combined: [DiscoverShelf] = []
            var seenTitles = Set<String>()
            for s in (exploreShelves + homeShelves) {
                let key = s.title.lowercased()
                if !s.items.isEmpty && !seenTitles.contains(key) {
                    seenTitles.insert(key)
                    let items = force ? s.items.shuffled() : s.items
                    combined.append(DiscoverShelf(title: s.title, items: items))
                }
            }
            if force {
                combined.shuffle()
            }
            if !fallbackTracks.isEmpty && (combined.isEmpty || force) {
                let title = force
                    ? discoverFallbackTopics[discoverFallbackSeedIndex % discoverFallbackTopics.count].capitalized
                    : "Trending in \(Self.currentRegionName)"
                if seenTitles.insert(title.lowercased()).inserted {
                    combined.insert(DiscoverShelf(title: title, items: fallbackTracks), at: min(1, combined.count))
                }
            }
            self.discoverShelves = combined
            self.seenDiscoverShelfTitles = seenTitles
            BridgeIssueLogger.shared.info("HUB_DISCOVER", "INITIAL force=\(force) region=\(Self.currentRegionCode) moods=\(self.discoverMoods.count) shelves=\(combined.count) homeCont=\(nextHomeCont != nil) exploreCont=\(nextExploreCont != nil)")
            if self.activeTab == .explore {
                self.reloadContent(preserveScroll: !force)
            }
            if force {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Home feed refreshed")
            }
        }
    }

    /// Parses YouTube Music's live regional/personalized `chipCloudRenderer` chips from `FEmusic_home`,
    /// preserving each chip's real `browseEndpoint.params` so Podcasts / Focus / Relax load native YTM feeds.
    private static func parseLiveMoodChips(from root: [String: Any]) -> (chips: [(label: String, query: String?)], paramsByLabel: [String: String]) {
        var chips: [(String, String?)] = []
        var paramsByLabel: [String: String] = [:]
        var seen = Set<String>()
        let regionName = currentRegionName
        func extractText(_ node: Any?) -> String {
            guard let dict = node as? [String: Any] else { return "" }
            if let runs = dict["runs"] as? [[String: Any]] {
                return runs.compactMap { $0["text"] as? String }.joined()
            }
            return (dict["simpleText"] as? String) ?? ""
        }
        func walk(_ obj: Any) {
            if let dict = obj as? [String: Any] {
                if let cloud = dict["chipCloudRenderer"] as? [String: Any],
                   let items = cloud["chips"] as? [[String: Any]] {
                    for item in items {
                        if let chip = item["chipCloudChipRenderer"] as? [String: Any] {
                            let label = extractText(chip["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
                            let key = label.lowercased()
                            if !label.isEmpty && label.count <= 24 && seen.insert(key).inserted {
                                if let params = ((chip["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["params"] as? String,
                                   !params.isEmpty {
                                    paramsByLabel[key] = params
                                }
                                let fallbackQuery = key.contains("podcast")
                                    ? "popular podcast episodes \(regionName)"
                                    : "\(label) music \(regionName)"
                                chips.append((label, fallbackQuery))
                            }
                        }
                    }
                    return
                }
                for (_, v) in dict { walk(v) }
            } else if let arr = obj as? [Any] {
                for el in arr { walk(el) }
            }
        }
        walk(root)
        return (chips, paramsByLabel)
    }

    /// Kaset-style infinite Discover pagination: appends new shelves directly to `contentStack`
    /// without rebuilding existing views or jumping scroll position.
    private func maybeTriggerInfiniteDiscover() {
        guard activeTab == .explore,
              selectedMoodIndex == 0,
              searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !isLoadingDiscover,
              !isLoadingMoreDiscover,
              discoverShelves.count < 24 else { return }
        let clip = scrollView.contentView.bounds
        let docH = scrollView.documentView?.frame.height ?? 0
        guard docH > clip.height + 40 else { return }
        let remaining = docH - (clip.origin.y + clip.height)
        if remaining <= 260 {
            loadMoreDiscoverShelves()
        }
    }

    private func loadMoreDiscoverShelves() {
        guard !isLoadingMoreDiscover, discoverShelves.count < 24 else { return }
        isLoadingMoreDiscover = true
        showDiscoverLoadMoreFooter()

        let finish: ([DiscoverShelf], String?, String?, String) -> Void = { [weak self] newShelves, newHomeCont, newExploreCont, source in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoadingMoreDiscover = false
                self.removeDiscoverLoadMoreFooter()
                if let newHomeCont { self.homeContinuation = (newHomeCont == self.homeContinuation) ? nil : newHomeCont }
                if let newExploreCont { self.exploreContinuation = (newExploreCont == self.exploreContinuation) ? nil : newExploreCont }

                var appended: [DiscoverShelf] = []
                for s in newShelves {
                    let key = s.title.lowercased()
                    if !s.items.isEmpty && !self.seenDiscoverShelfTitles.contains(key) {
                        self.seenDiscoverShelfTitles.insert(key)
                        self.discoverShelves.append(s)
                        appended.append(s)
                    }
                }
                BridgeIssueLogger.shared.info("HUB_DISCOVER", "LOAD_MORE src=\(source) added=\(appended.count) total=\(self.discoverShelves.count)")
                if self.activeTab == .explore && self.selectedMoodIndex == 0 && self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    for shelf in appended {
                        self.appendDiscoverShelfViews(shelf)
                    }
                    self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                }
                // If continuation page produced no unique shelves, seamlessly fall back to a fresh curated query.
                if appended.isEmpty && source != "seed" && self.discoverFallbackSeedIndex < self.discoverFallbackTopics.count {
                    self.loadFallbackDiscoverSeedShelf()
                }
            }
        }

        if let cont = homeContinuation {
            homeContinuation = nil
            YTMClient.shared.browse(browseId: "FEmusic_home", continuation: cont) { result in
                if case .success(let json) = result {
                    let shelves = Self.parseDiscoverShelves(from: json, maxShelves: 4, maxItemsPerShelf: 8)
                    let next = Self.extractDiscoverContinuation(from: json)
                    finish(shelves, next, nil, "home_cont")
                } else {
                    finish([], nil, nil, "home_cont_err")
                }
            }
            return
        }

        if let cont = exploreContinuation {
            exploreContinuation = nil
            YTMClient.shared.browse(browseId: "FEmusic_explore", continuation: cont) { result in
                if case .success(let json) = result {
                    let shelves = Self.parseDiscoverShelves(from: json, maxShelves: 4, maxItemsPerShelf: 8)
                    let next = Self.extractDiscoverContinuation(from: json)
                    finish(shelves, nil, next, "explore_cont")
                } else {
                    finish([], nil, nil, "explore_cont_err")
                }
            }
            return
        }

        isLoadingMoreDiscover = false
        removeDiscoverLoadMoreFooter()
        loadFallbackDiscoverSeedShelf()
    }

    private func loadFallbackDiscoverSeedShelf() {
        guard !isLoadingMoreDiscover, discoverFallbackSeedIndex < discoverFallbackTopics.count else { return }
        let topic = discoverFallbackTopics[discoverFallbackSeedIndex]
        discoverFallbackSeedIndex += 1
        isLoadingMoreDiscover = true
        showDiscoverLoadMoreFooter()

        YTMClient.shared.searchTracks(query: topic, filter: .songs, limit: 10) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoadingMoreDiscover = false
                self.removeDiscoverLoadMoreFooter()
                guard case .success(let tracks) = result, !tracks.isEmpty else {
                    BridgeIssueLogger.shared.info("HUB_DISCOVER", "LOAD_MORE src=seed topic='\(topic)' empty")
                    return
                }
                let title = topic.replacingOccurrences(of: " 2026", with: "").capitalized
                let key = title.lowercased()
                guard !self.seenDiscoverShelfTitles.contains(key) else { return }
                self.seenDiscoverShelfTitles.insert(key)
                let shelf = DiscoverShelf(title: title, items: tracks)
                self.discoverShelves.append(shelf)
                BridgeIssueLogger.shared.info("HUB_DISCOVER", "LOAD_MORE src=seed topic='\(title)' items=\(tracks.count) total=\(self.discoverShelves.count)")
                if self.activeTab == .explore && self.selectedMoodIndex == 0 && self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.appendDiscoverShelfViews(shelf)
                    self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                }
            }
        }
    }

    private func appendDiscoverShelfViews(_ shelf: DiscoverShelf) {
        let tileWidth = responsiveArtworkTileWidth(for: availableContentWidth)
        let cards = shelf.items.map { track in
            makeTrackCard(title: track.title, subtitle: track.artist, artworkUrl: track.artworkUrl, duration: track.duration, videoId: track.videoId, tileWidth: tileWidth) {
                PlaylistManager.shared.playOnlineVideo(
                    videoId: track.videoId,
                    overrideTitle: track.title,
                    overrideArtist: track.artist,
                    overrideDuration: Self.parseDuration(track.duration)
                )
            }
        }
        addFullWidth(makeSectionHeader(shelf.title.uppercased()))
        addFullWidth(makeHorizontalShelf(views: cards, tileWidth: tileWidth, spacing: 14))
    }

    private func showDiscoverLoadMoreFooter() {
        guard discoverLoadMoreView == nil, activeTab == .explore, selectedMoodIndex == 0 else { return }
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let lbl = NSTextField(labelWithString: "Discovering more songs…")
        lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        lbl.textColor = palette.textSecondary
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(spinner)
        footer.addArrangedSubview(lbl)
        footer.addArrangedSubview(NSView())
        footer.heightAnchor.constraint(equalToConstant: 44).isActive = true
        addFullWidth(footer)
        discoverLoadMoreView = footer
    }

    private func removeDiscoverLoadMoreFooter() {
        guard let v = discoverLoadMoreView else { return }
        contentStack.removeArrangedSubview(v)
        v.removeFromSuperview()
        discoverLoadMoreView = nil
    }

    /// Extracts InnerTube sectionList continuation token using Kaset's `nextContinuationData` pattern.
    private static func extractDiscoverContinuation(from root: [String: Any]) -> String? {
        func findInContinuations(_ node: Any?) -> String? {
            guard let list = node as? [[String: Any]] else { return nil }
            for entry in list {
                if let next = entry["nextContinuationData"] as? [String: Any],
                   let token = next["continuation"] as? String, !token.isEmpty {
                    return token
                }
            }
            return nil
        }

        var found: String?
        func walk(_ obj: Any) {
            if found != nil { return }
            if let dict = obj as? [String: Any] {
                if let sec = dict["sectionListRenderer"] as? [String: Any],
                   let tok = findInContinuations(sec["continuations"]) {
                    found = tok
                    return
                }
                if let sec = dict["sectionListContinuation"] as? [String: Any],
                   let tok = findInContinuations(sec["continuations"]) {
                    found = tok
                    return
                }
                if let tok = findInContinuations(dict["continuations"]) {
                    found = tok
                    return
                }
                for (_, val) in dict { walk(val) }
            } else if let arr = obj as? [Any] {
                for el in arr { walk(el) }
            }
        }
        walk(root)
        return found
    }

    private func performRichSearch(query: String) {
        let token = UUID()
        moodRequestToken = token
        isLoadingDiscover = true
        reloadContent()

        let group = DispatchGroup()
        var topArtist: YTMClient.ArtistSummary?
        var topTrack: YTMClient.Track?
        var rawArtists: [YTMClient.ArtistSummary] = []
        var filteredArtists: [YTMClient.ArtistSummary] = []
        var songs: [YTMClient.Track] = []
        var videos: [YTMClient.Track] = []

        group.enter()
        YTMClient.shared.searchRaw(query: query) { result in
            if case .success(let json) = result {
                let parsed = Self.parseRichSearchTopAndArtists(from: json)
                topArtist = parsed.topArtist
                topTrack = parsed.topTrack
                rawArtists = parsed.artists
            }
            group.leave()
        }

        group.enter()
        YTMClient.shared.searchArtists(query: query, limit: 8) { result in
            if case .success(let list) = result { filteredArtists = list }
            group.leave()
        }

        group.enter()
        YTMClient.shared.searchTracks(query: query, filter: .songs, limit: 12) { result in
            if case .success(let list) = result { songs = list }
            group.leave()
        }

        group.enter()
        YTMClient.shared.searchTracks(query: query, filter: .videos, limit: 10) { result in
            if case .success(let list) = result { videos = list }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self, self.moodRequestToken == token else { return }
            self.isLoadingDiscover = false
            self.searchTopArtist = topArtist
            self.searchTopTrack = topTrack ?? songs.first
            self.moodTracks = songs

            var seenVids = Set<String>()
            var dedupVideos: [YTMClient.Track] = []
            for v in videos where !v.videoId.isEmpty && seenVids.insert(v.videoId).inserted {
                dedupVideos.append(v)
            }
            self.searchVideos = dedupVideos

            var seenBids = Set<String>()
            var seenNames = Set<String>()
            var dedupArtists: [YTMClient.ArtistSummary] = []
            for a in (rawArtists + filteredArtists) {
                let nm = a.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !a.browseId.isEmpty, !nm.isEmpty, !seenBids.contains(a.browseId), !seenNames.contains(nm) else { continue }
                seenBids.insert(a.browseId)
                seenNames.insert(nm)
                dedupArtists.append(a)
                if dedupArtists.count >= 8 { break }
            }
            self.searchArtists = dedupArtists

            BridgeIssueLogger.shared.info("HUB_SEARCH", "query='\(query)' topArtist=\(topArtist?.name ?? "-") artists=\(dedupArtists.count) songs=\(songs.count) videos=\(dedupVideos.count)")
            if self.activeTab == .explore {
                self.reloadContent()
            }
        }
    }

    private func openArtistPage(_ artist: YTMClient.ArtistSummary) {
        let token = UUID()
        artistRequestToken = token
        selectedArtist = artist
        artistSongs = []
        artistVideos = []
        isLoadingArtist = true
        updateHeaderVisuals()
        reloadContent()

        let group = DispatchGroup()
        var songs: [YTMClient.Track] = []
        var videos: [YTMClient.Track] = []

        group.enter()
        YTMClient.shared.searchTracks(query: artist.name, filter: .songs, limit: 12) { result in
            if case .success(let list) = result { songs = list }
            group.leave()
        }

        group.enter()
        YTMClient.shared.searchTracks(query: artist.name, filter: .videos, limit: 10) { result in
            if case .success(let list) = result { videos = list }
            group.leave()
        }

        group.notify(queue: .main) { [weak self] in
            guard let self, self.artistRequestToken == token, self.selectedArtist?.browseId == artist.browseId else { return }
            self.isLoadingArtist = false
            self.artistSongs = songs
            var seen = Set<String>()
            self.artistVideos = videos.filter { !$0.videoId.isEmpty && seen.insert($0.videoId).inserted }
            if self.activeTab == .explore {
                self.reloadContent()
            }
        }
    }

    private static func parseRichSearchTopAndArtists(from root: [String: Any]) -> (topArtist: YTMClient.ArtistSummary?, topTrack: YTMClient.Track?, artists: [YTMClient.ArtistSummary]) {
        func extractRuns(_ node: Any?) -> String {
            guard let dict = node as? [String: Any] else { return "" }
            if let runs = dict["runs"] as? [[String: Any]] {
                return runs.compactMap { $0["text"] as? String }.joined()
            }
            if let simple = dict["simpleText"] as? String { return simple }
            return ""
        }
        func extractThumb(_ node: Any?) -> String {
            guard let dict = node as? [String: Any] else { return "" }
            let t = (dict["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any]
                ?? dict["thumbnail"] as? [String: Any]
            return ((t?["thumbnails"] as? [[String: Any]])?.last?["url"] as? String) ?? ""
        }

        var topArtist: YTMClient.ArtistSummary?
        var topTrack: YTMClient.Track?
        var artists: [YTMClient.ArtistSummary] = []
        var seenBids = Set<String>()

        func walk(_ obj: Any) {
            if let dict = obj as? [String: Any] {
                if let card = dict["musicCardShelfRenderer"] as? [String: Any] {
                    let title = extractRuns(card["title"])
                    let sub = extractRuns(card["subtitle"]).replacingOccurrences(of: " • ", with: " · ")
                    let art = extractThumb(card["thumbnail"])
                    let onTap = card["onTap"] as? [String: Any]
                    if let bid = (onTap?["browseEndpoint"] as? [String: Any])?["browseId"] as? String,
                       (bid.hasPrefix("UC") || bid.hasPrefix("FEmusic_artist")), !title.isEmpty {
                        topArtist = YTMClient.ArtistSummary(browseId: bid, name: title, subtitle: sub.isEmpty ? "Artist" : sub, artworkUrl: art)
                        if seenBids.insert(bid).inserted {
                            artists.insert(topArtist!, at: 0)
                        }
                    } else if let vid = (onTap?["watchEndpoint"] as? [String: Any])?["videoId"] as? String, !vid.isEmpty, !title.isEmpty {
                        topTrack = YTMClient.Track(videoId: vid, title: title, artist: sub, album: "", artworkUrl: art, duration: "")
                    }
                    // Also check card subtitle links or inline buttons for Artist browseId
                    if topArtist == nil, let subRuns = (card["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] {
                        for r in subRuns {
                            if let bid = ((r["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String,
                               (bid.hasPrefix("UC") || bid.hasPrefix("FEmusic_artist")),
                               let aName = r["text"] as? String, !aName.isEmpty, seenBids.insert(bid).inserted {
                                artists.append(YTMClient.ArtistSummary(browseId: bid, name: aName, subtitle: "Artist", artworkUrl: art))
                            }
                        }
                    }
                }
                if let rend = dict["musicResponsiveListItemRenderer"] as? [String: Any],
                   let bid = ((rend["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String,
                   (bid.hasPrefix("UC") || bid.hasPrefix("FEmusic_artist")),
                   !seenBids.contains(bid) {
                    let cols = rend["flexColumns"] as? [[String: Any]] ?? []
                    let name = cols.indices.contains(0) ? extractRuns((cols[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : ""
                    let sub = cols.indices.contains(1) ? extractRuns((cols[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : "Artist"
                    let art = extractThumb(rend["thumbnail"])
                    if !name.isEmpty {
                        seenBids.insert(bid)
                        artists.append(YTMClient.ArtistSummary(browseId: bid, name: name, subtitle: sub.isEmpty ? "Artist" : sub, artworkUrl: art))
                    }
                }
                for (_, val) in dict { walk(val) }
            } else if let arr = obj as? [Any] {
                for el in arr { walk(el) }
            }
        }
        walk(root)
        return (topArtist, topTrack, artists)
    }

    private func loadMoodSelection(label: String, query: String) {
        let token = UUID()
        moodRequestToken = token
        isLoadingDiscover = true
        moodShelves = []
        moodTracks = []
        reloadContent()

        let key = label.lowercased()
        let isPodcast = key.contains("podcast")

        let fallbackSearch: () -> Void = { [weak self] in
            let filter: YTMClient.SearchFilter = isPodcast ? .episodes : .songs
            let q = isPodcast ? "popular podcasts \(Self.currentRegionName)" : query
            YTMClient.shared.searchTracks(query: q, filter: filter, limit: 16) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.moodRequestToken == token else { return }
                    self.isLoadingDiscover = false
                    if case .success(let tracks) = result {
                        self.moodTracks = tracks
                    } else {
                        self.moodTracks = []
                    }
                    if self.activeTab == .explore {
                        self.reloadContent()
                    }
                }
            }
        }

        if let chipParams = moodChipParams[key], !chipParams.isEmpty {
            YTMClient.shared.browse(browseId: "FEmusic_home", params: chipParams) { [weak self] result in
                if case .success(let json) = result {
                    let shelves = Self.parseDiscoverShelves(from: json, maxShelves: 8, maxItemsPerShelf: 10)
                    if !shelves.isEmpty {
                        DispatchQueue.main.async {
                            guard let self, self.moodRequestToken == token else { return }
                            self.isLoadingDiscover = false
                            self.moodShelves = shelves
                            BridgeIssueLogger.shared.info("HUB_DISCOVER", "CHIP_BROWSE label='\(label)' shelves=\(shelves.count)")
                            if self.activeTab == .explore {
                                self.reloadContent()
                            }
                        }
                        return
                    }
                }
                fallbackSearch()
            }
        } else {
            fallbackSearch()
        }
    }

    private func loadMoodTracks(query: String) {
        loadMoodSelection(label: "", query: query)
    }

    private func buildExploreView() {
        let contentWidth = availableContentWidth
        lastExploreGridColumnCount = exploreGridColumnOverride ?? exploreGridColumnCount(for: contentWidth)
        let artworkTileWidth = responsiveArtworkTileWidth(for: contentWidth)
        let videoTileWidth = responsiveVideoTileWidth(for: contentWidth)
        lastExploreArtworkTileWidth = artworkTileWidth
        lastExploreVideoTileWidth = videoTileWidth

        // Mood & genre filter pills (scrollable horizontally with smooth axis-locked forwarding)
        let moodScroll = BackstageShelfScrollView()
        moodScroll.drawsBackground = false
        moodScroll.hasHorizontalScroller = false
        moodScroll.hasVerticalScroller = false
        moodScroll.horizontalScrollElasticity = .allowed
        moodScroll.verticalScrollElasticity = .none
        moodScroll.usesPredominantAxisScrolling = true
        moodScroll.borderType = .noBorder
        moodScroll.translatesAutoresizingMaskIntoConstraints = false
        moodScroll.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let moodStack = NSStackView()
        moodStack.orientation = .horizontal
        moodStack.spacing = 8
        moodStack.translatesAutoresizingMaskIntoConstraints = false
        for (idx, mood) in discoverMoods.enumerated() {
            let selected = (idx == selectedMoodIndex && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            let chip = MoodChipButton(title: mood.label, selected: selected, palette: palette) { [weak self] in
                guard let self else { return }
                self.selectedMoodIndex = idx
                self.searchQuery = ""
                self.searchField.stringValue = ""
                self.searchClearButton.isHidden = true
                if let q = mood.query {
                    self.loadMoodSelection(label: mood.label, query: q)
                } else {
                    self.moodTracks = []
                    self.moodShelves = []
                    self.ensureDiscoverLoaded(force: false)
                    self.reloadContent()
                }
            }
            moodStack.addArrangedSubview(chip)
        }
        moodScroll.documentView = moodStack
        NSLayoutConstraint.activate([
            moodStack.topAnchor.constraint(equalTo: moodScroll.contentView.topAnchor),
            moodStack.bottomAnchor.constraint(equalTo: moodScroll.contentView.bottomAnchor),
            moodStack.leadingAnchor.constraint(equalTo: moodScroll.contentView.leadingAnchor),
        ])
        addFullWidth(moodScroll)

        // If user clicked an Artist card, show full native Artist view (avatar, Top Songs, Music Videos)
        if let artist = selectedArtist {
            buildArtistDetailSection(artist)
            return
        }

        // If user typed a search query, show native YouTube Music-style Top Result + Artists + Top Songs + Music Videos
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            if isLoadingDiscover {
                addFullWidth(makeLoadingCard(title: "Searching YouTube Music…"))
                return
            }
            if searchTopArtist == nil && searchTopTrack == nil && searchArtists.isEmpty && moodTracks.isEmpty && searchVideos.isEmpty {
                addFullWidth(makeEmptyCard(icon: "magnifyingglass", title: "No results found", subtitle: "Try searching another song, artist, or video."))
                return
            }

            if let topArtist = searchTopArtist {
                addFullWidth(makeSectionHeader("TOP RESULT"))
                addFullWidth(makeTopResultArtistCard(topArtist))
            } else if let topTrack = searchTopTrack {
                addFullWidth(makeSectionHeader("TOP RESULT"))
                addFullWidth(makeTopResultTrackCard(topTrack))
            }

            if !searchArtists.isEmpty {
                addFullWidth(makeSectionHeader("ARTISTS"))
                let artistCards = searchArtists.map { makeArtistAvatarCard($0) }
                addFullWidth(makeHorizontalShelf(views: artistCards, tileWidth: 118, spacing: 16))
            }

            if !moodTracks.isEmpty {
                addFullWidth(makeSectionHeader("TOP SONGS"))
                addFullWidth(makeTwoColumnTrackRows(moodTracks))
            }

            if !searchVideos.isEmpty {
                addFullWidth(makeSectionHeader("MUSIC VIDEOS"))
                addFullWidth(makeStaticMusicVideoShelf(videos: searchVideos))
            }
            return
        }

        // Mood / Podcasts chip selection: prefers real YTM `browse(params:)` shelves, falls back to grid
        if selectedMoodIndex > 0 {
            let activeLabel = discoverMoods[selectedMoodIndex].label
            let isPodcast = activeLabel.lowercased().contains("podcast")
            let heading = activeLabel.uppercased()
            if isLoadingDiscover {
                addFullWidth(makeLoadingCard(title: isPodcast ? "Loading podcasts…" : "Discovering \(activeLabel)…"))
                return
            }
            if !moodShelves.isEmpty {
                for shelf in moodShelves {
                    let cards = shelf.items.map { track in
                        makeTrackCard(title: track.title, subtitle: track.artist, artworkUrl: track.artworkUrl, duration: track.duration, videoId: track.videoId, tileWidth: artworkTileWidth) {
                            PlaylistManager.shared.playOnlineVideo(
                                videoId: track.videoId,
                                overrideTitle: track.title,
                                overrideArtist: track.artist,
                                overrideDuration: Self.parseDuration(track.duration)
                            )
                        }
                    }
                    addFullWidth(makeSectionHeader(shelf.title.uppercased()))
                    addFullWidth(makeHorizontalShelf(views: cards, tileWidth: artworkTileWidth, spacing: 14))
                }
                return
            }
            if moodTracks.isEmpty {
                addFullWidth(makeEmptyCard(icon: isPodcast ? "mic" : "magnifyingglass", title: isPodcast ? "No podcasts found" : "No tracks found", subtitle: "Try picking another mood pill."))
                return
            }
            let cards = moodTracks.map { track in
                makeTrackCard(title: track.title, subtitle: track.artist, artworkUrl: track.artworkUrl, duration: track.duration, videoId: track.videoId, tileWidth: artworkTileWidth) {
                    PlaylistManager.shared.playOnlineVideo(videoId: track.videoId, overrideTitle: track.title, overrideArtist: track.artist, overrideDuration: Self.parseDuration(track.duration))
                }
            }
            addFullWidth(makeSectionHeader(heading))
            addFullWidth(makeFixedSquareGrid(views: cards, tileWidth: artworkTileWidth, spacing: 14))
            return
        }

        // 1. Endless HD Music Videos shelf (16:9 maxresdefault artwork, zero duplicates, click opens fullscreen directly)
        let recent = HistoryManager.shared.fetchHistory(limit: 12)
        if !musicVideos.isEmpty {
            let mvScroll = makeMusicVideoShelf(videos: musicVideos, tileWidth: videoTileWidth)
            addFullWidth(makeSectionHeader("MUSIC VIDEOS"))
            addFullWidth(mvScroll)
        } else if isLoadingMusicVideos {
            addFullWidth(makeSectionHeader("MUSIC VIDEOS"))
            addFullWidth(makeLoadingCard(title: "Loading official music videos…"))
        }

        // 2. Recently Played (horizontal Coverflow reel of square tiles)
        if !recent.isEmpty {
            // A step smaller than the other shelves.
            let recentTileWidth = floor(artworkTileWidth * 0.74)
            let recentCards = recent.map { item in
                makeTrackCard(
                    title: item.title,
                    subtitle: item.artist.isEmpty ? "Recently Played" : item.artist,
                    artworkUrl: item.artworkUrl,
                    duration: item.duration > 0 ? formatTime(item.duration) : "",
                    videoId: item.ytVideoId ?? "",
                    tileWidth: recentTileWidth
                ) {
                    HistoryManager.shared.playHistoryItem(item)
                }
            }
            addFullWidth(makeSectionHeader("RECENTLY PLAYED", trailingText: "View All", onTrailingTap: { [weak self] in
                self?.selectTab(.playlists)
            }))
            addFullWidth(makeHorizontalShelf(views: recentCards, tileWidth: recentTileWidth, spacing: 14))
        }

        if !suggestedTracks.isEmpty {
            let cards = suggestedTracks.filter { !RecommendationEngine.shared.isHidden(videoId: $0.videoId) }.map { track in
                makeTrackCard(title: track.title, subtitle: track.artist, artworkUrl: track.artworkUrl, duration: track.duration, videoId: track.videoId, tileWidth: artworkTileWidth) {
                    PlaylistManager.shared.playOnlineVideo(videoId: track.videoId, overrideTitle: track.title, overrideArtist: track.artist, overrideDuration: Self.parseDuration(track.duration))
                }
            }
            addFullWidth(makeSectionHeader("SUGGESTED FOR YOU"))
            addFullWidth(makeHorizontalShelf(views: cards, tileWidth: artworkTileWidth, spacing: 14))
        }

        // 3. Speed Dial 9-grid using Android Mooziac's YouTubeTasteStore algorithm:
        //    exponential recency decay (0.93^index) + repeat frequency + max 2 tracks per artist + fresh Discover fill.
        let historyPool = HistoryManager.shared.fetchHistory(limit: 120)
        let discoverPool = discoverShelves.flatMap(\.items)
        let jumpTracks: [(videoId: String, title: String, artist: String, artworkUrl: String, duration: String, play: () -> Void)]
        if ytSpeedDial.isEmpty {
            jumpTracks = computeSpeedDial(history: historyPool, discover: discoverPool, limit: 9)
        } else {
            jumpTracks = ytSpeedDial.map { t in
                (videoId: t.videoId, title: t.title, artist: t.artist, artworkUrl: t.artworkUrl, duration: t.duration.isEmpty ? "—" : t.duration, play: {
                    PlaylistManager.shared.playOnlineVideo(videoId: t.videoId, overrideTitle: t.title, overrideArtist: t.artist)
                })
            }
        }

        if !jumpTracks.isEmpty {
            addFullWidth(makeSectionHeader("SPEED DIAL"))
            let colsRow = NSStackView()
            colsRow.orientation = .horizontal
            colsRow.distribution = .fillEqually
            colsRow.alignment = .top
            colsRow.spacing = 12
            colsRow.translatesAutoresizingMaskIntoConstraints = false

            let columnCount = exploreGridColumnOverride ?? exploreGridColumnCount(for: availableContentWidth)
            let columns: [NSStackView] = (0..<columnCount).map { _ in
                let column = NSStackView()
                column.orientation = .vertical
                column.spacing = 4
                column.translatesAutoresizingMaskIntoConstraints = false
                return column
            }

            for (i, tr) in jumpTracks.enumerated() {
                let rowView = makeNumberedTrackRow(index: i + 1, title: tr.title, artist: tr.artist, artworkUrl: tr.artworkUrl, duration: tr.duration, videoId: tr.videoId, compact: true, onTap: tr.play)
                rowView.translatesAutoresizingMaskIntoConstraints = false
                let column = columns[i % columnCount]
                column.addArrangedSubview(rowView)
                rowView.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            }
            columns.forEach { colsRow.addArrangedSubview($0) }
            addFullWidth(colsRow)
        }

        // 4. Live Discover Shelves from YouTube Music
        if isLoadingDiscover && discoverShelves.isEmpty {
            addFullWidth(makeLoadingCard(title: "Loading Discover shelves from YouTube Music…"))
        } else if !discoverShelves.isEmpty {
            for shelf in discoverShelves {
                let cards = shelf.items.map { track in
                    makeTrackCard(title: track.title, subtitle: track.artist, artworkUrl: track.artworkUrl, duration: track.duration, videoId: track.videoId, tileWidth: artworkTileWidth) {
                        PlaylistManager.shared.playOnlineVideo(
                            videoId: track.videoId,
                            overrideTitle: track.title,
                            overrideArtist: track.artist,
                            overrideDuration: Self.parseDuration(track.duration)
                        )
                    }
                }
                addFullWidth(makeSectionHeader(shelf.title.uppercased()))
                addFullWidth(makeHorizontalShelf(views: cards, tileWidth: artworkTileWidth, spacing: 14))
            }
        } else if musicVideos.isEmpty && recent.isEmpty {
            addFullWidth(makeEmptyCard(icon: "sparkles", title: "Ready to discover", subtitle: "Pick a mood chip above to load fresh songs."))
        }
    }

    private static func timeOfDayGreeting() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5...11: return "Good morning"
        case 12...16: return "Good afternoon"
        case 17...21: return "Good evening"
        default: return "Good night"
        }
    }

    /// Port of Android Mooziac's `YouTubeTasteStore` recommendation & seed algorithm:
    /// - Exponential recency decay (`0.93^index`) over recent history
    /// - Frequency & artist affinity boost
    /// - Strict dedup + max 2 songs per artist so one binge never floods the 9-grid
    /// - Smooth fallback fill from live Discover shelves for brand-new users
    private func computeSpeedDial(
        history: [HistoryRecord],
        discover: [YTMClient.Track],
        limit: Int
    ) -> [(videoId: String, title: String, artist: String, artworkUrl: String, duration: String, play: () -> Void)] {
        struct Candidate {
            let key: String
            let artistKey: String
            let videoId: String
            let title: String
            let artist: String
            let artworkUrl: String
            let duration: String
            var score: Double
            let play: () -> Void
        }

        var artistWeight: [String: Double] = [:]
        var keywordWeight: [String: Double] = [:]
        var byKey: [String: Candidate] = [:]

        for (index, item) in history.enumerated() {
            let artistNorm = item.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let titleNorm = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !titleNorm.isEmpty else { continue }
            let key = "\(titleNorm)|\(artistNorm)"
            let decay = pow(0.93, Double(index))
            let base = (item.duration > 30 ? 1.0 : 0.45) * decay

            if !artistNorm.isEmpty {
                artistWeight[artistNorm, default: 0] += base
            }
            for tok in titleNorm.components(separatedBy: CharacterSet.alphanumerics.inverted) where tok.count >= 3 {
                keywordWeight[tok, default: 0] += base * 0.35
            }

            if var existing = byKey[key] {
                existing.score += base + 0.35 // repeat play boost
                byKey[key] = existing
            } else {
                byKey[key] = Candidate(
                    key: key,
                    artistKey: artistNorm,
                    videoId: item.ytVideoId ?? "",
                    title: item.title,
                    artist: item.artist.isEmpty ? "Unknown Artist" : item.artist,
                    artworkUrl: item.artworkUrl,
                    duration: item.duration > 0 ? formatTime(item.duration) : "—",
                    score: base + 1.0,
                    play: { HistoryManager.shared.playHistoryItem(item) }
                )
            }
        }

        // Fold in channel + keyword affinity (Android YouTubeTasteStore.affinity formula)
        for (k, var cand) in byKey {
            if let aw = artistWeight[cand.artistKey] {
                cand.score += min(1.5, aw) * 0.6
            }
            var kwHit = 0.0
            for tok in cand.title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) where tok.count >= 3 {
                kwHit += keywordWeight[tok] ?? 0
            }
            cand.score += min(1.0, kwHit / 3.0) * 0.5
            byKey[k] = cand
        }

        // Add live Discover candidates scored by taste affinity so grid always stays fresh & full
        for t in discover {
            let artistNorm = t.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let titleNorm = t.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !titleNorm.isEmpty else { continue }
            let key = "\(titleNorm)|\(artistNorm)"
            if byKey[key] != nil { continue }
            var affinity = 0.15
            if let aw = artistWeight[artistNorm] {
                affinity += min(1.5, aw) * 0.6
            }
            var kwHit = 0.0
            for tok in titleNorm.components(separatedBy: CharacterSet.alphanumerics.inverted) where tok.count >= 3 {
                kwHit += keywordWeight[tok] ?? 0
            }
            affinity += min(1.0, kwHit / 3.0) * 0.5
            byKey[key] = Candidate(
                key: key,
                artistKey: artistNorm,
                videoId: t.videoId,
                title: t.title,
                artist: t.artist.isEmpty ? "Unknown Artist" : t.artist,
                artworkUrl: t.artworkUrl,
                duration: t.duration.isEmpty ? "—" : t.duration,
                score: affinity,
                play: {
                    PlaylistManager.shared.playOnlineVideo(
                        videoId: t.videoId,
                        overrideTitle: t.title,
                        overrideArtist: t.artist,
                        overrideDuration: Self.parseDuration(t.duration)
                    )
                }
            )
        }

        let sorted = byKey.values.sorted { $0.score > $1.score }
        var perArtist: [String: Int] = [:]
        var picked: [Candidate] = []
        var usedKeys = Set<String>()

        // Pass 1: diversity cap — max 2 songs per artist (exact YouTubeTasteStore rule)
        for cand in sorted where picked.count < limit {
            if !cand.artistKey.isEmpty && (perArtist[cand.artistKey] ?? 0) >= 2 { continue }
            perArtist[cand.artistKey, default: 0] += 1
            usedKeys.insert(cand.key)
            picked.append(cand)
        }
        // Pass 2: fill any remaining slots if history had few unique artists
        if picked.count < limit {
            for cand in sorted where picked.count < limit && !usedKeys.contains(cand.key) {
                picked.append(cand)
            }
        }
        return picked.map { ($0.videoId, $0.title, $0.artist, $0.artworkUrl, $0.duration, $0.play) }
    }

    private func buildArtistDetailSection(_ artist: YTMClient.ArtistSummary) {
        addFullWidth(makeTopResultArtistCard(artist, isHeroHeader: true))
        if isLoadingArtist {
            addFullWidth(makeLoadingCard(title: "Loading songs & videos for \(artist.name)…"))
            return
        }
        if !artistSongs.isEmpty {
            addFullWidth(makeSectionHeader("TOP SONGS"))
            addFullWidth(makeTwoColumnTrackRows(artistSongs))
        }
        if !artistVideos.isEmpty {
            addFullWidth(makeSectionHeader("MUSIC VIDEOS"))
            addFullWidth(makeStaticMusicVideoShelf(videos: artistVideos))
        }
        if artistSongs.isEmpty && artistVideos.isEmpty {
            addFullWidth(makeEmptyCard(icon: "music.mic", title: "Nothing found for \(artist.name)", subtitle: "Go back and try another search."))
        }
    }

    private func makeTopResultArtistCard(_ artist: YTMClient.ArtistSummary, isHeroHeader: Bool = false) -> NSView {
        let card = OpticalGlassCardView(cornerRadius: 18)
        card.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: palette.isLight ? 0.14 : 0.14)
        card.translatesAutoresizingMaskIntoConstraints = false
        let h: CGFloat = isHeroHeader ? 112 : 98
        card.heightAnchor.constraint(equalToConstant: h).isActive = true
        let host = card.body

        let avatarSize: CGFloat = isHeroHeader ? 80 : 68
        let avatar = AspectFillArtworkView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = avatarSize * 0.5
        avatar.layer?.masksToBounds = true
        avatar.layer?.backgroundColor = palette.pillFill.cgColor
        avatar.identifier = NSUserInterfaceItemIdentifier(artist.artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        host.addSubview(avatar)
        if !artist.artworkUrl.isEmpty {
            Self.loadArtwork(urlString: artist.artworkUrl, into: avatar)
        }

        let badge = NSTextField(labelWithString: isHeroHeader ? "ARTIST" : "TOP ARTIST")
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = NSFont.systemFont(ofSize: 9.8, weight: .bold)
        badge.textColor = palette.accent
        host.addSubview(badge)

        let title = NSTextField(labelWithString: artist.name)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: isHeroHeader ? 22 : 18, weight: .bold)
        title.textColor = palette.textPrimary
        title.lineBreakMode = .byTruncatingTail
        host.addSubview(title)

        let sub = NSTextField(labelWithString: artist.subtitle.isEmpty ? "Artist" : artist.subtitle)
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        sub.textColor = palette.textSecondary
        sub.lineBreakMode = .byTruncatingTail
        host.addSubview(sub)

        let cta = ActionPillButton(title: isHeroHeader ? "Play Top" : "View Artist", symbol: isHeroHeader ? "play.fill" : "chevron.right", filled: true)
        cta.translatesAutoresizingMaskIntoConstraints = false
        cta.applyPalette(palette)
        let ctaTint = palette.accent
        cta.onTap = { [weak self] in
            guard let self else { return }
            triggerGooeyPlayEffect(on: cta, tint: ctaTint)
            if isHeroHeader, let first = self.artistSongs.first {
                PlaylistManager.shared.playOnlineVideo(videoId: first.videoId, overrideTitle: first.title, overrideArtist: first.artist, overrideDuration: Self.parseDuration(first.duration))
            } else {
                self.openArtistPage(artist)
            }
        }
        host.addSubview(cta)

        if !isHeroHeader {
            let click = ClickOverlayView { [weak self] in self?.openArtistPage(artist) }
            click.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(click)
            NSLayoutConstraint.activate([
                click.topAnchor.constraint(equalTo: host.topAnchor),
                click.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                click.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                click.trailingAnchor.constraint(equalTo: cta.leadingAnchor, constant: -8),
            ])
        }

        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
            avatar.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: avatarSize),

            badge.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 16),
            badge.topAnchor.constraint(equalTo: avatar.topAnchor, constant: isHeroHeader ? 6 : 2),

            title.leadingAnchor.constraint(equalTo: badge.leadingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: cta.leadingAnchor, constant: -12),
            title.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 2),

            sub.leadingAnchor.constraint(equalTo: badge.leadingAnchor),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: cta.leadingAnchor, constant: -12),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),

            cta.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),
            cta.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        return card
    }

    private func makeTopResultTrackCard(_ track: YTMClient.Track) -> NSView {
        let card = OpticalGlassCardView(cornerRadius: 18)
        card.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: palette.isLight ? 0.14 : 0.14)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let host = card.body

        let art = AspectFillArtworkView()
        art.translatesAutoresizingMaskIntoConstraints = false
        art.wantsLayer = true
        art.layer?.cornerRadius = 10
        art.layer?.masksToBounds = true
        art.layer?.backgroundColor = palette.pillFill.cgColor
        art.identifier = NSUserInterfaceItemIdentifier(track.artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        host.addSubview(art)
        if !track.artworkUrl.isEmpty {
            Self.loadArtwork(urlString: track.artworkUrl, into: art)
        }

        let badge = NSTextField(labelWithString: "TOP SONG")
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = NSFont.systemFont(ofSize: 9.8, weight: .bold)
        badge.textColor = palette.accent
        host.addSubview(badge)

        let title = NSTextField(labelWithString: track.title)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        title.textColor = palette.textPrimary
        title.lineBreakMode = .byTruncatingTail
        host.addSubview(title)

        let sub = NSTextField(labelWithString: track.artist.isEmpty ? "Song" : track.artist)
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        sub.textColor = palette.textSecondary
        sub.lineBreakMode = .byTruncatingTail
        host.addSubview(sub)

        let playBtn = ActionPillButton(title: "Play", symbol: "play.fill", filled: true)
        playBtn.translatesAutoresizingMaskIntoConstraints = false
        playBtn.applyPalette(palette)
        let tint = palette.accent
        let topPlay: () -> Void = {
            triggerGooeyPlayEffect(on: playBtn, tint: tint)
            PlaylistManager.shared.playOnlineVideo(videoId: track.videoId, overrideTitle: track.title, overrideArtist: track.artist, overrideDuration: Self.parseDuration(track.duration))
        }
        playBtn.onTap = topPlay
        host.addSubview(playBtn)

        let click = ClickOverlayView(onTap: topPlay)
        click.onContextMenu = { [weak click] event in
            guard let click else { return }
            Self.showTrackContextMenu(
                videoId: track.videoId,
                title: track.title,
                artist: track.artist.isEmpty ? "Song" : track.artist,
                artworkUrl: track.artworkUrl,
                durationText: track.duration,
                in: click,
                event: event,
                onPlayNow: topPlay
            )
        }
        click.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(click)

        NSLayoutConstraint.activate([
            art.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 14),
            art.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            art.widthAnchor.constraint(equalToConstant: 68),
            art.heightAnchor.constraint(equalToConstant: 68),

            badge.leadingAnchor.constraint(equalTo: art.trailingAnchor, constant: 14),
            badge.topAnchor.constraint(equalTo: art.topAnchor, constant: 2),

            title.leadingAnchor.constraint(equalTo: badge.leadingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: playBtn.leadingAnchor, constant: -12),
            title.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 2),

            sub.leadingAnchor.constraint(equalTo: badge.leadingAnchor),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: playBtn.leadingAnchor, constant: -12),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),

            playBtn.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -18),
            playBtn.centerYAnchor.constraint(equalTo: host.centerYAnchor),

            click.topAnchor.constraint(equalTo: host.topAnchor),
            click.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            click.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            click.trailingAnchor.constraint(equalTo: playBtn.leadingAnchor, constant: -8),
        ])
        return card
    }

    private func makeArtistAvatarCard(_ artist: YTMClient.ArtistSummary) -> NSView {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.widthAnchor.constraint(equalToConstant: 118).isActive = true
        card.heightAnchor.constraint(equalToConstant: 156).isActive = true

        let avatar = AspectFillArtworkView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = 52
        avatar.layer?.masksToBounds = true
        avatar.layer?.backgroundColor = palette.pillFill.cgColor
        avatar.identifier = NSUserInterfaceItemIdentifier(artist.artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        card.addSubview(avatar)
        if !artist.artworkUrl.isEmpty {
            Self.loadArtwork(urlString: artist.artworkUrl, into: avatar)
        }

        let name = NSTextField(labelWithString: artist.name)
        name.translatesAutoresizingMaskIntoConstraints = false
        name.font = NSFont.systemFont(ofSize: 12.2, weight: .semibold)
        name.textColor = palette.textPrimary
        name.alignment = .center
        name.lineBreakMode = .byTruncatingTail
        card.addSubview(name)

        let sub = NSTextField(labelWithString: "Artist")
        sub.translatesAutoresizingMaskIntoConstraints = false
        sub.font = NSFont.systemFont(ofSize: 10.6, weight: .regular)
        sub.textColor = palette.textSecondary
        sub.alignment = .center
        card.addSubview(sub)

        let click = ClickOverlayView { [weak self] in self?.openArtistPage(artist) }
        click.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(click)

        NSLayoutConstraint.activate([
            avatar.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            avatar.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 104),
            avatar.heightAnchor.constraint(equalToConstant: 104),

            name.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 8),
            name.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 2),
            name.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -2),

            sub.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            sub.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            sub.trailingAnchor.constraint(equalTo: name.trailingAnchor),

            click.topAnchor.constraint(equalTo: card.topAnchor),
            click.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            click.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            click.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func makeTwoColumnTrackRows(_ tracks: [YTMClient.Track]) -> NSView {
        let colsRow = NSStackView()
        colsRow.orientation = .horizontal
        colsRow.distribution = .fillEqually
        colsRow.alignment = .top
        colsRow.spacing = 12
        colsRow.translatesAutoresizingMaskIntoConstraints = false

        let left = NSStackView()
        left.orientation = .vertical
        left.spacing = 4
        left.translatesAutoresizingMaskIntoConstraints = false

        let right = NSStackView()
        right.orientation = .vertical
        right.spacing = 4
        right.translatesAutoresizingMaskIntoConstraints = false

        for (i, tr) in tracks.enumerated() {
            let row = makeNumberedTrackRow(
                index: i + 1,
                title: tr.title,
                artist: tr.artist.isEmpty ? "Unknown Artist" : tr.artist,
                artworkUrl: tr.artworkUrl,
                duration: tr.duration.isEmpty ? "—" : tr.duration,
                videoId: tr.videoId
            ) {
                PlaylistManager.shared.playOnlineVideo(
                    videoId: tr.videoId,
                    overrideTitle: tr.title,
                    overrideArtist: tr.artist,
                    overrideDuration: Self.parseDuration(tr.duration)
                )
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            if i % 2 == 0 {
                left.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true
            } else {
                right.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true
            }
        }
        colsRow.addArrangedSubview(left)
        if tracks.count > 1 { colsRow.addArrangedSubview(right) }
        return colsRow
    }

    private func makeStaticMusicVideoShelf(videos: [YTMClient.Track]) -> NSView {
        let shelfScroll = BackstageShelfScrollView()
        shelfScroll.drawsBackground = false
        shelfScroll.hasHorizontalScroller = false
        shelfScroll.hasVerticalScroller = false
        shelfScroll.borderType = .noBorder
        shelfScroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedStackContainerView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        for v in videos {
            let card = makeMusicVideoCard(video: v)
            card.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(card)
        }
        doc.addSubview(stack)
        shelfScroll.documentView = doc
        shelfScroll.attachMotionStack(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -4),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.heightAnchor.constraint(equalTo: shelfScroll.contentView.heightAnchor),
        ])
        return KasetShelfContainerView(scrollView: shelfScroll, height: 181, arrowYOffset: 0, palette: palette)
    }

    private static func normalizedVideoDedupKey(title: String, artist: String) -> String {
        func clean(_ s: String) -> String {
            var out = s.lowercased()
            let junk = ["(official video)", "(official music video)", "[official video]", "[official music video]",
                        "(4k)", "[4k]", "(hd)", "[hd]", "official music video", "official video", "full video",
                        " - topic", "vevo", "|"]
            for j in junk { out = out.replacingOccurrences(of: j, with: " ") }
            let words = out.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
            return words.prefix(6).joined(separator: " ")
        }
        return "\(clean(title))|\(clean(artist))"
    }

    private func loadMoreMusicVideos(reset: Bool) {
        if reset {
            musicVideos.removeAll()
            seenMusicVideoIds.removeAll()
            seenMusicVideoKeys.removeAll()
            // Rotate query on every refresh & across launches instead of always resetting to query #0
            musicVideoQueryIndex = (musicVideoQueryIndex + 1) % max(1, musicVideoQueries.count)
            UserDefaults.standard.set(musicVideoQueryIndex, forKey: "MooziacBridgeLab_MVQueryIdx")
        }
        guard !isLoadingMusicVideos, musicVideos.count < 60 else { return }
        let query = musicVideoQueries[musicVideoQueryIndex % musicVideoQueries.count]
        musicVideoQueryIndex = (musicVideoQueryIndex + 1) % max(1, musicVideoQueries.count)
        UserDefaults.standard.set(musicVideoQueryIndex, forKey: "MooziacBridgeLab_MVQueryIdx")
        isLoadingMusicVideos = true

        YTMClient.shared.searchTracks(query: query, filter: .videos, limit: 15) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoadingMusicVideos = false
                guard case .success(let tracks) = result, !tracks.isEmpty else {
                    BridgeIssueLogger.shared.info("HUB_DISCOVER", "MV_LOAD query='\(query)' empty")
                    return
                }
                let candidates = reset ? tracks.shuffled() : tracks
                // Prefer videos not shown in the immediately previous refresh
                let preferred = reset ? candidates.filter { !self.previousMusicVideoIds.contains($0.videoId) } : candidates
                let pool = preferred.count >= 5 ? preferred : candidates

                var added: [YTMClient.Track] = []
                for t in pool {
                    guard !t.videoId.isEmpty, !self.seenMusicVideoIds.contains(t.videoId) else { continue }
                    let key = Self.normalizedVideoDedupKey(title: t.title, artist: t.artist)
                    guard key != "|", !self.seenMusicVideoKeys.contains(key) else { continue }
                    self.seenMusicVideoIds.insert(t.videoId)
                    self.seenMusicVideoKeys.insert(key)
                    self.musicVideos.append(t)
                    added.append(t)
                }
                BridgeIssueLogger.shared.info("HUB_DISCOVER", "MV_LOAD query='\(query)' reset=\(reset) added=\(added.count) total=\(self.musicVideos.count)")
                if !added.isEmpty && self.activeTab == .explore && self.selectedMoodIndex == 0 && self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !reset, let stack = self.musicVideoShelfStack {
                        for v in added {
                            let card = self.makeMusicVideoCard(video: v)
                            card.translatesAutoresizingMaskIntoConstraints = false
                            stack.addArrangedSubview(card)
                        }
                        if let sv = self.musicVideoShelfScroll {
                            sv.reflectScrolledClipView(sv.contentView)
                            sv.onScrollChanged?()
                        }
                    } else {
                        self.reloadContent(preserveScroll: !reset)
                    }
                }
            }
        }
    }

    private func makeMusicVideoShelf(videos: [YTMClient.Track], tileWidth: CGFloat) -> NSView {
        currentMusicVideoTileWidth = tileWidth
        if let obs = musicVideoBoundsObserver {
            NotificationCenter.default.removeObserver(obs)
            musicVideoBoundsObserver = nil
        }

        let shelfScroll = BackstageShelfScrollView()
        shelfScroll.drawsBackground = false
        shelfScroll.hasHorizontalScroller = false
        shelfScroll.hasVerticalScroller = false
        shelfScroll.borderType = .noBorder
        shelfScroll.translatesAutoresizingMaskIntoConstraints = false

        let doc = FlippedStackContainerView()
        doc.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        for v in videos {
            let card = makeMusicVideoCard(video: v, tileWidth: tileWidth)
            card.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(card)
        }
        doc.addSubview(stack)
        shelfScroll.documentView = doc
        shelfScroll.attachMotionStack(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -4),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.heightAnchor.constraint(equalTo: shelfScroll.contentView.heightAnchor),
        ])

        shelfScroll.contentView.postsBoundsChangedNotifications = true
        musicVideoShelfScroll = shelfScroll
        musicVideoShelfStack = stack
        musicVideoBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: shelfScroll.contentView,
            queue: .main
        ) { [weak self, weak shelfScroll] _ in
            guard let self, let sv = shelfScroll else { return }
            let clip = sv.contentView.bounds
            let docW = sv.documentView?.frame.width ?? 0
            let maxX = max(0, docW - clip.width)
            if maxX > 10 && (maxX - clip.origin.x) <= 340 {
                self.loadMoreMusicVideos(reset: false)
            }
        }
        return KasetShelfContainerView(scrollView: shelfScroll, height: tileWidth * 9 / 16 + 10, arrowYOffset: 0, palette: palette)
    }

    private func makeMusicVideoCard(video: YTMClient.Track, tileWidth: CGFloat? = nil) -> NSView {
        let width = tileWidth ?? currentMusicVideoTileWidth
        let height = width * 9 / 16
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.65
        card.layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.16)).cgColor
        card.layer?.backgroundColor = palette.glassFill.cgColor
        card.widthAnchor.constraint(equalToConstant: width).isActive = true
        card.heightAnchor.constraint(equalToConstant: height).isActive = true

        let art = AspectFillArtworkView()
        art.translatesAutoresizingMaskIntoConstraints = false
        art.identifier = NSUserInterfaceItemIdentifier("mv:\(video.videoId)")
        card.addSubview(art)
        Self.loadHighResVideoArtwork(videoId: video.videoId, fallbackUrl: video.artworkUrl, into: art)

        let scrim = GradientOverlayView()
        scrim.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scrim)

        let pillText = video.duration.isEmpty ? "VIDEO" : "VIDEO · \(video.duration)"
        let badge = NSTextField(labelWithString: "  \(pillText)  ")
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = NSFont.monospacedDigitSystemFont(ofSize: 9.2, weight: .bold)
        badge.textColor = .white
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 6
        badge.layer?.masksToBounds = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.56).cgColor
        card.addSubview(badge)

        let t = NSTextField(labelWithString: video.title)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.font = NSFont.systemFont(ofSize: 13.0, weight: .bold)
        t.textColor = .white
        t.lineBreakMode = .byTruncatingTail
        card.addSubview(t)

        let s = NSTextField(labelWithString: video.artist.isEmpty ? "Music Video" : video.artist)
        s.translatesAutoresizingMaskIntoConstraints = false
        s.font = NSFont.systemFont(ofSize: 10.8, weight: .medium)
        s.textColor = NSColor.white.withAlphaComponent(0.82)
        s.lineBreakMode = .byTruncatingTail
        card.addSubview(s)

        let playTint = palette.accent
        let play = PlayCircleButton(diameter: 32, symbolSize: 10.5, fill: palette.accent, tint: palette.onAccent, rippleTint: playTint)
        play.translatesAutoresizingMaskIntoConstraints = false

        let playAction: () -> Void = {
            HeroVideoOverlayView.HeroStageMode.current = .video
            PlaylistManager.shared.playOnlineVideo(
                videoId: video.videoId,
                overrideTitle: video.title,
                overrideArtist: video.artist,
                overrideDuration: Self.parseDuration(video.duration)
            )
            HeroVideoOverlayView.shared.presentFullscreen(preferLyricsStage: false, videoId: video.videoId)
        }
        play.onTap = playAction

        let click = ClickOverlayView(onTap: {
            triggerGooeyPlayEffect(on: play, tint: playTint)
            playAction()
        })
        click.onContextMenu = { [weak click] event in
            guard let click else { return }
            Self.showTrackContextMenu(
                videoId: video.videoId,
                title: video.title,
                artist: video.artist.isEmpty ? "Music Video" : video.artist,
                artworkUrl: video.artworkUrl,
                durationText: video.duration,
                in: click,
                event: event,
                onPlayNow: playAction
            )
        }
        click.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(click)
        card.addSubview(play)

        NSLayoutConstraint.activate([
            art.topAnchor.constraint(equalTo: card.topAnchor),
            art.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            art.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            scrim.topAnchor.constraint(equalTo: card.topAnchor),
            scrim.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            scrim.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            badge.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            badge.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            badge.heightAnchor.constraint(equalToConstant: 18),

            play.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            play.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            play.widthAnchor.constraint(equalToConstant: 32),
            play.heightAnchor.constraint(equalToConstant: 32),

            t.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            t.trailingAnchor.constraint(lessThanOrEqualTo: play.leadingAnchor, constant: -10),
            t.bottomAnchor.constraint(equalTo: s.topAnchor, constant: -2),

            s.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            s.trailingAnchor.constraint(lessThanOrEqualTo: play.leadingAnchor, constant: -10),
            s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),

            click.topAnchor.constraint(equalTo: card.topAnchor),
            click.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            click.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            click.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func makeFeaturedBannerCard(title: String, subtitle: String, artworkUrl: String, isPrimary: Bool, onTap: @escaping () -> Void) -> NSView {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.65
        card.layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.14)).cgColor
        card.layer?.backgroundColor = palette.glassFill.cgColor
        card.heightAnchor.constraint(equalToConstant: 164).isActive = true

        let art = AspectFillArtworkView()
        art.translatesAutoresizingMaskIntoConstraints = false
        art.identifier = NSUserInterfaceItemIdentifier(artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        card.addSubview(art)
        if !artworkUrl.isEmpty {
            Self.loadArtwork(urlString: artworkUrl, into: art)
        }

        let scrim = CAGradientLayer()
        scrim.colors = [NSColor.black.withAlphaComponent(0.82).cgColor, NSColor.black.withAlphaComponent(0.28).cgColor, NSColor.clear.cgColor]
        scrim.locations = [0.0, 0.55, 1.0]
        scrim.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrim.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrim.frame = CGRect(x: 0, y: 0, width: 400, height: 164)
        scrim.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        card.layer?.addSublayer(scrim)

        let t = NSTextField(labelWithString: title)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.font = NSFont.systemFont(ofSize: 13.0, weight: .bold)
        t.textColor = .white
        t.lineBreakMode = .byTruncatingTail
        card.addSubview(t)

        let s = NSTextField(labelWithString: subtitle)
        s.translatesAutoresizingMaskIntoConstraints = false
        s.font = NSFont.systemFont(ofSize: 10.8, weight: .medium)
        s.textColor = NSColor.white.withAlphaComponent(0.76)
        s.lineBreakMode = .byTruncatingTail
        card.addSubview(s)

        let playTint: NSColor = isPrimary ? palette.accent : .white
        let play = PlayCircleButton(diameter: 30, symbolSize: 10, fill: isPrimary ? palette.accent : NSColor.white.withAlphaComponent(0.24), tint: isPrimary ? palette.onAccent : .white, rippleTint: playTint)
        play.translatesAutoresizingMaskIntoConstraints = false
        play.onTap = onTap

        let click = ClickOverlayView(onTap: {
            triggerGooeyPlayEffect(on: play, tint: playTint)
            onTap()
        })
        click.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(click)
        card.addSubview(play)

        NSLayoutConstraint.activate([
            art.topAnchor.constraint(equalTo: card.topAnchor),
            art.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            art.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: card.trailingAnchor),

            play.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            play.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            play.widthAnchor.constraint(equalToConstant: 30),
            play.heightAnchor.constraint(equalToConstant: 30),

            t.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            t.trailingAnchor.constraint(lessThanOrEqualTo: play.leadingAnchor, constant: -10),
            t.bottomAnchor.constraint(equalTo: s.topAnchor, constant: -2),

            s.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            s.trailingAnchor.constraint(lessThanOrEqualTo: play.leadingAnchor, constant: -10),
            s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),

            click.topAnchor.constraint(equalTo: card.topAnchor),
            click.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            click.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            click.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func makeNumberedTrackRow(index: Int, title: String, artist: String, artworkUrl: String, duration: String, videoId: String, compact: Bool = false, onTap: @escaping () -> Void) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.wantsLayer = true
        row.layer?.cornerRadius = 10
        row.heightAnchor.constraint(equalToConstant: 50).isActive = true

        let num = NSTextField(labelWithString: "\(index)")
        num.translatesAutoresizingMaskIntoConstraints = false
        num.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        num.textColor = palette.textTertiary
        num.alignment = .center
        num.isHidden = compact
        row.addSubview(num)

        let art = AspectFillArtworkView()
        art.translatesAutoresizingMaskIntoConstraints = false
        art.wantsLayer = true
        art.layer?.cornerRadius = 6
        art.layer?.masksToBounds = true
        art.layer?.backgroundColor = palette.pillFill.cgColor
        art.identifier = NSUserInterfaceItemIdentifier(artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        row.addSubview(art)
        if !artworkUrl.isEmpty {
            Self.loadArtwork(urlString: artworkUrl, into: art)
        }

        let t = NSTextField(labelWithString: title)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.font = NSFont.systemFont(ofSize: 12.6, weight: .semibold)
        t.textColor = palette.textPrimary
        t.lineBreakMode = .byTruncatingTail
        // Let long titles truncate instead of forcing the window wider than the screen.
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addSubview(t)

        let a = NSTextField(labelWithString: artist)
        a.translatesAutoresizingMaskIntoConstraints = false
        a.font = NSFont.systemFont(ofSize: 10.8, weight: .regular)
        a.textColor = palette.textSecondary
        a.lineBreakMode = .byTruncatingTail
        a.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addSubview(a)

        let dur = NSTextField(labelWithString: duration)
        dur.translatesAutoresizingMaskIntoConstraints = false
        dur.font = NSFont.monospacedDigitSystemFont(ofSize: 10.8, weight: .medium)
        dur.textColor = palette.textTertiary
        row.addSubview(dur)

        let isRowLiked = !videoId.isEmpty && LikedSongsManager.shared.isLiked(videoId: videoId)
        let likeBtn = ActionPillButton(title: "", symbol: isRowLiked ? "heart.fill" : "heart", filled: false)
        likeBtn.translatesAutoresizingMaskIntoConstraints = false
        likeBtn.widthAnchor.constraint(equalToConstant: 24).isActive = true
        likeBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
        likeBtn.layer?.backgroundColor = NSColor.clear.cgColor
        likeBtn.layer?.borderWidth = 0
        likeBtn.contentTintColor = palette.textSecondary
        likeBtn.toolTip = "Like Song"
        likeBtn.isEnabled = !videoId.isEmpty
        likeBtn.isHidden = compact
        likeBtn.onTap = { [weak likeBtn] in
            let liked = !LikedSongsManager.shared.isLiked(videoId: videoId)
            Self.setLiked(liked, videoId: videoId, title: title, artist: artist, artworkUrl: artworkUrl, duration: Self.parseDuration(duration))
            likeBtn?.image = NSImage(systemSymbolName: liked ? "heart.fill" : "heart", accessibilityDescription: "Like")
        }
        row.addSubview(likeBtn)

        let playlistBtn = ActionPillButton(title: "", symbol: "plus.circle", filled: false)
        playlistBtn.translatesAutoresizingMaskIntoConstraints = false
        playlistBtn.widthAnchor.constraint(equalToConstant: 24).isActive = true
        playlistBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
        playlistBtn.layer?.backgroundColor = NSColor.clear.cgColor
        playlistBtn.layer?.borderWidth = 0
        playlistBtn.contentTintColor = palette.textSecondary
        playlistBtn.toolTip = "Options (Play Next, Queue, Add to Playlist)"
        playlistBtn.onTap = { [weak playlistBtn] in
            guard let playlistBtn else { return }
            Self.showTrackContextMenu(
                videoId: videoId,
                title: title,
                artist: artist,
                artworkUrl: artworkUrl,
                durationText: duration == "—" ? "" : duration,
                in: playlistBtn,
                event: nil,
                onPlayNow: onTap
            )
        }
        row.addSubview(playlistBtn)

        let click = ClickOverlayView(onTap: onTap)
        click.onContextMenu = { [weak click] event in
            guard let click else { return }
            Self.showTrackContextMenu(
                videoId: videoId,
                title: title,
                artist: artist,
                artworkUrl: artworkUrl,
                durationText: duration == "—" ? "" : duration,
                in: click,
                event: event,
                onPlayNow: onTap
            )
        }
        click.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(click)

        NSLayoutConstraint.activate([
            num.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 6),
            num.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            num.widthAnchor.constraint(equalToConstant: compact ? 0 : 20),

            art.leadingAnchor.constraint(equalTo: num.trailingAnchor, constant: compact ? 0 : 6),
            art.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            art.widthAnchor.constraint(equalToConstant: 36),
            art.heightAnchor.constraint(equalToConstant: 36),

            playlistBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
            playlistBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            likeBtn.trailingAnchor.constraint(equalTo: playlistBtn.leadingAnchor, constant: -4),
            likeBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            dur.trailingAnchor.constraint(equalTo: (compact ? playlistBtn : likeBtn).leadingAnchor, constant: -8),
            dur.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            t.leadingAnchor.constraint(equalTo: art.trailingAnchor, constant: 10),
            t.trailingAnchor.constraint(lessThanOrEqualTo: dur.leadingAnchor, constant: -8),
            t.topAnchor.constraint(equalTo: row.topAnchor, constant: 9),

            a.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            a.trailingAnchor.constraint(lessThanOrEqualTo: dur.leadingAnchor, constant: -8),
            a.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),

            click.topAnchor.constraint(equalTo: row.topAnchor),
            click.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            click.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            click.trailingAnchor.constraint(equalTo: dur.trailingAnchor),
        ])
        return row
    }

    /// Lightweight recursive parser pulling titled shelves + playable videoId cards from
    /// YouTube Music's `FEmusic_explore` / `FEmusic_home` InnerTube browse JSON.
    private static func parseDiscoverShelves(from root: [String: Any], maxShelves: Int, maxItemsPerShelf: Int) -> [DiscoverShelf] {
        var shelves: [DiscoverShelf] = []

        func extractRunsText(_ node: Any?) -> String {
            guard let dict = node as? [String: Any] else { return "" }
            if let runs = dict["runs"] as? [[String: Any]] {
                return runs.compactMap { $0["text"] as? String }.joined()
            }
            if let simple = dict["simpleText"] as? String { return simple }
            return ""
        }

        func extractThumb(_ node: Any?) -> String {
            guard let dict = node as? [String: Any] else { return "" }
            let thumbs = (dict["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any]
                ?? dict["thumbnail"] as? [String: Any]
            guard let list = thumbs?["thumbnails"] as? [[String: Any]] else { return "" }
            return (list.last?["url"] as? String) ?? ""
        }

        func extractTrack(from item: [String: Any]) -> YTMClient.Track? {
            if let twoRow = item["musicTwoRowItemRenderer"] as? [String: Any] {
                let nav = twoRow["navigationEndpoint"] as? [String: Any]
                let watch = nav?["watchEndpoint"] as? [String: Any]
                guard let vid = watch?["videoId"] as? String, !vid.isEmpty else { return nil }
                let title = extractRunsText(twoRow["title"])
                let sub = extractRunsText(twoRow["subtitle"]).replacingOccurrences(of: " • ", with: " · ")
                let art = extractThumb(twoRow["thumbnailRenderer"])
                guard !title.isEmpty else { return nil }
                return YTMClient.Track(videoId: vid, title: title, artist: sub, album: "", artworkUrl: art, duration: "")
            }
            if let resp = item["musicResponsiveListItemRenderer"] as? [String: Any] {
                let pid = (resp["playlistItemData"] as? [String: Any])?["videoId"] as? String
                let navVid = ((resp["overlay"] as? [String: Any])?["musicItemThumbnailOverlayRenderer"] as? [String: Any])
                    .flatMap { ($0["content"] as? [String: Any])?["musicPlayButtonRenderer"] as? [String: Any] }
                    .flatMap { ($0["playNavigationEndpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any] }
                    .flatMap { $0["videoId"] as? String }
                guard let vid = pid ?? navVid, !vid.isEmpty else { return nil }
                let cols = resp["flexColumns"] as? [[String: Any]] ?? []
                let title = cols.indices.contains(0) ? extractRunsText((cols[0]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : ""
                let artist = cols.indices.contains(1) ? extractRunsText((cols[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) : ""
                let art = extractThumb(resp["thumbnail"])
                guard !title.isEmpty else { return nil }
                return YTMClient.Track(videoId: vid, title: title, artist: artist, album: "", artworkUrl: art, duration: YTMClient.durationText(in: resp))
            }
            return nil
        }

        func walk(_ obj: Any) {
            if shelves.count >= maxShelves { return }
            if let dict = obj as? [String: Any] {
                if let shelf = dict["musicCarouselShelfRenderer"] as? [String: Any] {
                    let header = (shelf["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
                    let title = extractRunsText(header?["title"])
                    let contents = shelf["contents"] as? [[String: Any]] ?? []
                    var seen = Set<String>()
                    var items: [YTMClient.Track] = []
                    for c in contents {
                        if let t = extractTrack(from: c), !seen.contains(t.videoId) {
                            seen.insert(t.videoId)
                            items.append(t)
                            if items.count >= maxItemsPerShelf { break }
                        }
                    }
                    if !title.isEmpty && !items.isEmpty {
                        shelves.append(DiscoverShelf(title: title, items: items))
                    }
                    return
                }
                for (_, val) in dict { walk(val) }
            } else if let arr = obj as? [Any] {
                for el in arr { walk(el) }
            }
        }

        walk(root)
        return shelves
    }

    // MARK: - Playlists (Nice Artwork Card Grid!)

    private func buildPlaylistsGrid() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let autoAll = PlaylistManager.shared.fetchSmartPlaylists()
        let userAll = PlaylistManager.shared.fetchPlaylists()
        let autoPicks = q.isEmpty ? autoAll : autoAll.filter { $0.name.lowercased().contains(q) }
        let user = q.isEmpty ? userAll : userAll.filter { $0.name.lowercased().contains(q) }

        if autoPicks.isEmpty && user.isEmpty {
            addFullWidth(makeEmptyCard(
                icon: q.isEmpty ? "music.note.list" : "magnifyingglass",
                title: q.isEmpty ? "No playlists yet" : "No matching playlists",
                subtitle: q.isEmpty ? "Click New Playlist, Import File (.m3u8, .m3u, .json), or Import Link above." : "Try a different search term."
            ))
            return
        }

        if !autoPicks.isEmpty {
            addFullWidth(makeSectionHeader("AUTO PICKS"))
            let cards = autoPicks.map { makePlaylistCard($0) }
            addFullWidth(makeFixedSquareGrid(views: cards, tileWidth: Self.cardTileWidth, spacing: 14))
        }
        if !user.isEmpty {
            addFullWidth(makeSectionHeader("YOUR PLAYLISTS"))
            let cards = user.map { makePlaylistCard($0) }
            addFullWidth(makeFixedSquareGrid(views: cards, tileWidth: Self.cardTileWidth, spacing: 14))
        }
    }

    private func makePlaylistCard(_ pl: PlaylistRecord) -> NSView {
        // Resolve icons, badges, and real song artworks for Auto Picks and user playlists (no solid color cards!).
        let smartSymbol: String
        let smartSubtitle: String
        let smartBadge: String?
        switch pl.id {
        case "smart_liked_songs":
            smartSymbol = "heart.fill"
            smartSubtitle = "\(pl.itemCount) \(pl.itemCount == 1 ? "liked song" : "liked songs")"
            smartBadge = "LIKED"
        case "smart_recently_added":
            smartSymbol = "clock.badge.plus"
            smartSubtitle = "\(pl.itemCount) \(pl.itemCount == 1 ? "song" : "songs") · Auto"
            smartBadge = "NEW"
        case "smart_recently_played":
            smartSymbol = "clock.arrow.circlepath"
            smartSubtitle = "\(pl.itemCount) \(pl.itemCount == 1 ? "song" : "songs") · Auto"
            smartBadge = nil
        case "smart_offline_ready":
            smartSymbol = "arrow.down.circle.fill"
            smartSubtitle = "\(pl.itemCount) \(pl.itemCount == 1 ? "song" : "songs") · Local"
            smartBadge = nil
        default:
            smartSymbol = pl.isSmart ? "sparkles" : "music.note.list"
            smartSubtitle = "\(pl.itemCount) \(pl.itemCount == 1 ? "song" : "songs")" + (pl.isSmart ? " · Smart" : "")
            smartBadge = pl.synced ? "SYNCED" : nil
        }

        // Collect unique full-quality song artwork URLs (explicit cover art takes priority).
        var uniqueArtUrls: [String] = []
        if !pl.artworkPath.isEmpty {
            uniqueArtUrls = [pl.artworkPath]
        } else {
            var seen = Set<String>()
            let items = PlaylistManager.shared.fetchPlaylistItems(playlistID: pl.id)
            for item in items {
                let candidate: String
                if !item.artworkUrl.isEmpty {
                    candidate = item.artworkUrl
                } else if let vid = item.ytVideoId, !vid.isEmpty {
                    candidate = "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
                } else {
                    candidate = ""
                }
                if !candidate.isEmpty && seen.insert(candidate).inserted {
                    uniqueArtUrls.append(candidate)
                    if uniqueArtUrls.count == 4 { break }
                }
            }
        }
        let firstArtUrl = uniqueArtUrls.first ?? ""
        let collageUrls = uniqueArtUrls.count >= 4 ? uniqueArtUrls : []

        let card = MediaArtworkCard(
            title: pl.name,
            subtitle: smartSubtitle,
            fallbackSymbol: smartSymbol,
            artworkUrl: firstArtUrl,
            badgeText: smartBadge,
            isSmartGradient: false,
            palette: palette,
            onTap: { [weak self] in
                guard let self else { return }
                self.activeTab = .playlists
                self.selectedPlaylist = pl
                self.searchQuery = ""
                self.searchField.stringValue = ""
                self.searchClearButton.isHidden = true
                self.reloadContent()
            },
            onPlayTap: {
                PlaylistManager.shared.startPlaylist(playlistID: pl.id, startingAt: nil, shuffle: false)
            },
            collageArtworkUrls: collageUrls
        )
        return card
    }

    private func makeTrackCard(title: String, subtitle: String, artworkUrl: String, duration: String, videoId: String, tileWidth: CGFloat? = nil, onTap: @escaping () -> Void) -> NSView {
        let card = MediaArtworkCard(
            title: title,
            subtitle: subtitle,
            fallbackSymbol: "music.note",
            artworkUrl: artworkUrl,
            badgeText: duration.isEmpty ? nil : duration,
            isSmartGradient: false,
            palette: palette,
            tileWidth: tileWidth ?? Self.cardTileWidth,
            onTap: onTap,
            onPlayTap: onTap
        )
        card.onContextMenu = { [weak card] event in
            guard let card else { return }
            Self.showTrackContextMenu(
                videoId: videoId,
                title: title,
                artist: subtitle,
                artworkUrl: artworkUrl,
                durationText: duration,
                in: card,
                event: event,
                onPlayNow: onTap
            )
        }
        return card
    }

    private static func setLiked(_ liked: Bool, videoId: String, title: String, artist: String, artworkUrl: String, duration: Double) {
        if NowPlayingManager.shared.currentState.videoId == videoId {
            // The playing song goes through the player so its own heart stays in step.
            NowPlayingManager.shared.toggleLike()
        } else {
            LikedSongsManager.shared.recordOnlineLikeToggle(desiredLiked: liked, videoId: videoId, title: title, artist: artist,
                                                            album: "", artworkUrl: artworkUrl, duration: duration)
        }
    }

    static func showTrackContextMenu(
        videoId: String,
        title: String,
        artist: String,
        artworkUrl: String,
        durationText: String,
        in view: NSView,
        event: NSEvent?,
        onPlayNow: @escaping () -> Void
    ) {
        let cleanVid = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false

        let header = NSMenuItem(title: artist.isEmpty ? title : "\(title) — \(artist)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let playNow = MenuClosureItem(title: "Play Now", symbol: "play.fill") {
            onPlayNow()
        }
        menu.addItem(playNow)

        let query = StreamQuery(
            videoId: cleanVid,
            title: title,
            artist: artist,
            durationSec: parseDurationSeconds(durationText)
        )

        let playNextItem = MenuClosureItem(title: "Play Next", symbol: "text.insert") {
            BridgePlayerEngine.shared.insertPlayNext(query)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "⏭ Play Next: \(title)")
        }
        menu.addItem(playNextItem)

        let addToQueueItem = MenuClosureItem(title: "Add to Queue", symbol: "text.append") {
            BridgePlayerEngine.shared.appendToQueue(query)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "➕ Added to Queue: \(title)")
        }
        menu.addItem(addToQueueItem)

        menu.addItem(.separator())

        let addPlaylistItem = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
        addPlaylistItem.image = NSImage(systemSymbolName: "plus.rectangle.on.folder", accessibilityDescription: nil)
        let sub = NSMenu(title: "Add to Playlist")
        let playlists = PlaylistManager.shared.fetchPlaylists().filter { !$0.isSmart }
        if playlists.isEmpty {
            let empty = NSMenuItem(title: "No playlists yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            for pl in playlists {
                let plItem = MenuClosureItem(title: pl.name, symbol: "music.note.list") {
                    let record = PlaylistItemRecord(
                        id: UUID().uuidString,
                        playlistID: pl.id,
                        sortOrder: pl.itemCount,
                        refType: "yt",
                        refID: cleanVid,
                        ytVideoId: cleanVid.isEmpty ? nil : cleanVid,
                        ytSetVideoId: nil,
                        title: title,
                        artist: artist,
                        artworkUrl: artworkUrl,
                        duration: durationText,
                        isLiked: false,
                        dateAdded: Date().timeIntervalSince1970
                    )
                    PlaylistManager.shared.appendPlaylistItem(record, to: pl.id)
                    BridgeIssueLogger.shared.info("QUEUE", "ADD_TO_PLAYLIST '\(title)' (vid=\(cleanVid)) -> '\(pl.name)'")
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Added to \(pl.name)")
                }
                sub.addItem(plItem)
            }
        }
        addPlaylistItem.submenu = sub
        menu.addItem(addPlaylistItem)

        menu.addItem(.separator())
        if !cleanVid.isEmpty {
            let liked = LikedSongsManager.shared.isLiked(videoId: cleanVid)
            menu.addItem(MenuClosureItem(title: liked ? "Remove from Liked Songs" : "Like", symbol: liked ? "heart.slash" : "heart") {
                Self.setLiked(!liked, videoId: cleanVid, title: title, artist: artist, artworkUrl: artworkUrl, duration: Self.parseDurationSeconds(durationText))
            })
        }
        let historyIDs = HistoryManager.shared.historyIDs(videoId: cleanVid, title: title, artist: artist)
        if !historyIDs.isEmpty {
            menu.addItem(MenuClosureItem(title: "Remove from History", symbol: "clock.badge.xmark") {
                historyIDs.forEach { HistoryManager.shared.deleteHistoryItem(id: $0) }
            })
        }
        if !cleanVid.isEmpty {
            menu.addItem(MenuClosureItem(title: "Not Interested", symbol: "hand.thumbsdown") {
                RecommendationEngine.shared.hide(videoId: cleanVid)
                // Home reloads on this notification.
                NotificationCenter.default.post(name: HistoryManager.historyUpdatedNotification, object: nil)
            })
        }

        if let event {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else {
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
        }
    }

    static func showLocalTrackContextMenu(
        track: LocalTrack,
        in view: NSView,
        event: NSEvent?,
        onPlayNow: @escaping () -> Void
    ) {
        let menu = NSMenu(title: track.title)
        menu.autoenablesItems = false

        let header = NSMenuItem(title: track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(MenuClosureItem(title: "Play Now", symbol: "play.fill") {
            onPlayNow()
        })
        menu.addItem(MenuClosureItem(title: "Play Next", symbol: "text.insert") {
            NativeAudioPlayer.shared.playNext(track: track)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "⏭ Play Next: \(track.title)")
        })
        menu.addItem(MenuClosureItem(title: "Add to Queue", symbol: "text.append") {
            NativeAudioPlayer.shared.appendToQueue(track: track)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "➕ Added to Queue: \(track.title)")
        })

        menu.addItem(.separator())
        let addPlaylistItem = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
        addPlaylistItem.image = NSImage(systemSymbolName: "plus.rectangle.on.folder", accessibilityDescription: nil)
        let sub = NSMenu(title: "Add to Playlist")
        let playlists = PlaylistManager.shared.fetchPlaylists().filter { !$0.isSmart }
        if playlists.isEmpty {
            let empty = NSMenuItem(title: "No playlists yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            let mins = Int(track.duration) / 60
            let secs = Int(track.duration) % 60
            let durStr = track.duration > 0 ? String(format: "%d:%02d", mins, secs) : ""
            for pl in playlists {
                sub.addItem(MenuClosureItem(title: pl.name, symbol: "music.note.list") {
                    let record = PlaylistItemRecord(
                        id: UUID().uuidString,
                        playlistID: pl.id,
                        sortOrder: pl.itemCount,
                        refType: "local",
                        refID: track.fileURL.path,
                        ytVideoId: track.ytVideoId,
                        ytSetVideoId: nil,
                        title: track.title,
                        artist: track.artist,
                        artworkUrl: "",
                        duration: durStr,
                        isLiked: false,
                        dateAdded: Date().timeIntervalSince1970
                    )
                    PlaylistManager.shared.appendPlaylistItem(record, to: pl.id)
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Added to \(pl.name)")
                })
            }
        }
        addPlaylistItem.submenu = sub
        menu.addItem(addPlaylistItem)

        // Tracks cut from one album file (CUE) share that file, so it must not be trashed.
        if track.cueStartTime <= 0 && track.cueEndTime <= 0 {
            menu.addItem(.separator())
            menu.addItem(MenuClosureItem(title: "Move to Trash…", symbol: "trash") {
                let alert = NSAlert()
                alert.messageText = "Move “\(track.title)” to the Trash?"
                alert.informativeText = "The song leaves your library. Its lyrics file is deleted permanently."
                alert.addButton(withTitle: "Move to Trash")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                do {
                    try FileManager.default.trashItem(at: track.fileURL, resultingItemURL: nil)
                } catch {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Could not move file to Trash")
                    return
                }
                // The file is gone, so this only clears lyrics, cache and the library entry.
                LocalLibraryManager.shared.deleteTrack(track)
            })
        }

        if let event {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else {
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
        }
    }

    private static func parseDurationSeconds(_ text: String) -> Double {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }

    private func buildPlaylistDetail(_ pl: PlaylistRecord) {
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let playAll = ActionPillButton(title: "Play All", symbol: "play.fill", filled: true)
        playAll.applyPalette(palette)
        playAll.onTap = { PlaylistManager.shared.startPlaylist(playlistID: pl.id, startingAt: nil, shuffle: false) }

        let shuffle = ActionPillButton(title: "Shuffle", symbol: "shuffle", filled: false)
        shuffle.applyPalette(palette)
        shuffle.onTap = { PlaylistManager.shared.startPlaylist(playlistID: pl.id, startingAt: nil, shuffle: true) }

        bar.addArrangedSubview(playAll)
        bar.addArrangedSubview(shuffle)

        if !pl.isSmart {
            let del = ActionPillButton(title: "Delete", symbol: "trash", filled: false, customTint: NSColor(calibratedRed: 1.0, green: 0.34, blue: 0.37, alpha: 1.0))
            del.applyPalette(palette)
            del.onTap = { [weak self] in
                PlaylistManager.shared.deletePlaylist(id: pl.id)
                self?.selectedPlaylist = nil
                self?.reloadContent()
            }
            bar.addArrangedSubview(del)
        }
        bar.addArrangedSubview(NSView())
        addFullWidth(bar)

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allItems = PlaylistManager.shared.fetchPlaylistItems(playlistID: pl.id)
        let items = q.isEmpty ? allItems : allItems.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
        if items.isEmpty {
            addFullWidth(makeEmptyCard(
                icon: q.isEmpty ? "music.note" : "magnifyingglass",
                title: q.isEmpty ? "Empty playlist" : "No matching songs",
                subtitle: q.isEmpty ? "Add songs from search or the miniplayer." : "Try a different filter."
            ))
            return
        }
        let palette = self.palette
        let makeRow: (Int) -> NSView = { index in
            let item = items[index]
            var durText = YTMClient.isDurationText(item.duration) ? item.duration : ""
            if durText.isEmpty, case .local(let track) = PlaylistManager.shared.resolve(item) {
                durText = PlaylistManager.formattedDuration(track.duration)
            }
            let row = InteractiveMediaRow(
                icon: "music.note",
                title: item.title,
                subtitle: item.artist.isEmpty ? "Unknown Artist" : item.artist,
                artworkUrl: item.artworkUrl,
                trailingText: durText,
                showPlayButton: false,
                palette: palette,
                onTap: { PlaylistManager.shared.startPlaylist(playlistID: pl.id, startingAt: item.id, shuffle: false) },
                onPlayTap: nil
            )
            row.onContextMenu = { [weak row] event in
                guard let row else { return }
                let playNow = { PlaylistManager.shared.startPlaylist(playlistID: pl.id, startingAt: item.id, shuffle: false) }
                if case .local(let track) = PlaylistManager.shared.resolve(item) {
                    Self.showLocalTrackContextMenu(track: track, in: row, event: event, onPlayNow: playNow)
                } else {
                    let vid = item.ytVideoId ?? (item.refType == "yt" ? item.refID : "")
                    Self.showTrackContextMenu(
                        videoId: vid,
                        title: item.title,
                        artist: item.artist.isEmpty ? "Unknown Artist" : item.artist,
                        artworkUrl: item.artworkUrl,
                        durationText: durText,
                        in: row,
                        event: event,
                        onPlayNow: playNow
                    )
                }
            }
            return row
        }
        addTrackList(title: "TRACKS · \(items.count)", count: items.count, makeRow: makeRow)
    }

    // MARK: - Downloads

    private func buildDownloadsView() {
        // Quick Library Actions bar
        let actionBar = NSStackView()
        actionBar.orientation = .horizontal
        actionBar.spacing = 8
        actionBar.alignment = .centerY
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        actionBar.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let importBtn = ActionPillButton(title: "Import Audio", symbol: "square.and.arrow.down", filled: true)
        importBtn.applyPalette(palette)
        importBtn.onTap = { StatusItemManager.shared?.importAudioFilesFromMenu() }

        let folderBtn = ActionPillButton(title: "Add Folder Playlist", symbol: "folder.badge.plus", filled: false)
        folderBtn.applyPalette(palette)
        folderBtn.onTap = { StatusItemManager.shared?.addLocalFolderPlaylistFromMenu() }

        let locationBtn = ActionPillButton(title: "Folder", symbol: "folder", filled: false)
        locationBtn.applyPalette(palette)
        locationBtn.onTap = { StatusItemManager.shared?.selectDownloadLocationFromMenu() }

        actionBar.addArrangedSubview(importBtn)
        actionBar.addArrangedSubview(folderBtn)
        actionBar.addArrangedSubview(locationBtn)
        actionBar.addArrangedSubview(NSView())
        addFullWidth(actionBar)

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allTracks = LocalLibraryManager.shared.allTracks
        let tracks = q.isEmpty ? allTracks : allTracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }

        if tracks.isEmpty {
            addFullWidth(makeEmptyCard(
                icon: q.isEmpty ? "arrow.down.circle" : "magnifyingglass",
                title: q.isEmpty ? "No offline downloads yet" : "No matching downloads",
                subtitle: q.isEmpty ? "Import audio files or download songs to listen offline." : "Try a different search term."
            ))
            return
        }

        let palette = self.palette
        let makeRow: (Int) -> NSView = { [weak self] index in
            let track = tracks[index]
            let playNow: () -> Void = {
                if let vid = track.ytVideoId, !vid.isEmpty {
                    PlaylistManager.shared.playOnlineVideo(
                        videoId: vid,
                        overrideTitle: track.title,
                        overrideArtist: track.artist,
                        overrideDuration: track.duration
                    )
                } else {
                    NativeAudioPlayer.shared.play(track: track)
                }
            }
            let durText = self?.formatTime(track.duration) ?? ""
            let row = InteractiveMediaRow(
                icon: "waveform",
                title: track.title,
                subtitle: track.artist,
                artworkUrl: "",
                trailingText: durText,
                showPlayButton: false,
                palette: palette,
                onTap: playNow,
                onPlayTap: nil
            )
            row.onContextMenu = { [weak row] event in
                guard let row else { return }
                if let vid = track.ytVideoId, !vid.isEmpty {
                    Self.showTrackContextMenu(
                        videoId: vid,
                        title: track.title,
                        artist: track.artist,
                        artworkUrl: "",
                        durationText: durText,
                        in: row,
                        event: event,
                        onPlayNow: playNow
                    )
                } else {
                    Self.showLocalTrackContextMenu(track: track, in: row, event: event, onPlayNow: playNow)
                }
            }
            return row
        }
        addTrackList(title: "OFFLINE LIBRARY", count: tracks.count, makeRow: makeRow)
    }

    private func buildHistoryView() {
        let items = HistoryManager.shared.fetchHistory(limit: 100)
        if items.isEmpty {
            addFullWidth(makeEmptyCard(icon: "clock", title: "No history yet", subtitle: "Songs you play will appear here."))
            return
        }
        let rows: [NSView] = items.map { item in
            let sub = item.artist.isEmpty ? "Unknown Artist" : item.artist
            let durStr = item.duration > 0 ? formatTime(item.duration) : ""
            let playNow = { HistoryManager.shared.playHistoryItem(item) }
            let row = InteractiveMediaRow(
                icon: "music.note",
                title: item.title,
                subtitle: sub,
                artworkUrl: item.artworkUrl,
                trailingText: durStr,
                showPlayButton: false,
                palette: palette,
                onTap: playNow,
                onPlayTap: nil
            )
            row.onContextMenu = { [weak row] event in
                guard let row else { return }
                Self.showTrackContextMenu(
                    videoId: item.ytVideoId ?? "",
                    title: item.title,
                    artist: sub,
                    artworkUrl: item.artworkUrl,
                    durationText: durStr,
                    in: row,
                    event: event,
                    onPlayNow: playNow
                )
            }
            return row
        }
        addFullWidth(makeGroupedSection(title: "RECENTLY PLAYED", rows: rows))
    }

    // MARK: - 10-Band Equalizer (RoidMooziac EqualizerScreen.kt Port)

    private func buildEqualizerView() {
        let eq = EqualizerEngine.shared

        // 0. Live Audio & Pipeline Card + Instant Multi-Addon Switcher
        addFullWidth(makeSectionHeader("AUDIO & PIPELINE"))
        addFullWidth(makeAudioPipelineCard())

        // 1. Master Enable + Reset Card
        addFullWidth(makeSectionHeader("10-BAND EQUALIZER"))
        let headerCard = OpticalGlassCardView(cornerRadius: 16)
        headerCard.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: 0.14)
        headerCard.translatesAutoresizingMaskIntoConstraints = false
        headerCard.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        iconView.contentTintColor = eq.isEnabled ? palette.accent : palette.textTertiary
        headerCard.body.addSubview(iconView)

        let titleLbl = NSTextField(labelWithString: "Equalizer · vDSP 64-bit")
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLbl.textColor = palette.textPrimary
        headerCard.body.addSubview(titleLbl)

        let autoName = eq.activeParametricName
        let activeDesc = autoName != nil
            ? "AutoEQ: \(autoName!) (\(eq.parametricFilterCount) filters)"
            : "Active · Shelf + Peaking · Drag curve to shape sound"
        let subLbl = NSTextField(labelWithString: eq.isEnabled ? activeDesc : "Bypassed · Toggle on to enable live audio EQ")
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subLbl.textColor = palette.textSecondary
        headerCard.body.addSubview(subLbl)

        let importBtn = ActionPillButton(title: "AutoEQ…", symbol: "square.and.arrow.down", filled: false)
        importBtn.applyPalette(palette)
        importBtn.translatesAutoresizingMaskIntoConstraints = false
        headerCard.body.addSubview(importBtn)

        let resetBtn = ActionPillButton(title: "Reset", symbol: "arrow.counterclockwise", filled: false)
        resetBtn.applyPalette(palette)
        resetBtn.translatesAutoresizingMaskIntoConstraints = false
        headerCard.body.addSubview(resetBtn)

        let toggle = AndroidStyleSwitch(isOn: eq.isEnabled, palette: palette) { _ in }
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 38).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 22).isActive = true
        headerCard.body.addSubview(toggle)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: headerCard.body.leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: headerCard.body.centerYAnchor),
            titleLbl.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleLbl.topAnchor.constraint(equalTo: headerCard.body.topAnchor, constant: 13),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 2),
        ])
        addFullWidth(headerCard)

        // 2. Presets Strip (12 Android Presets)
        addFullWidth(makeSectionHeader("PRESETS"))
        let presetScroll = NSScrollView()
        presetScroll.translatesAutoresizingMaskIntoConstraints = false
        presetScroll.drawsBackground = false
        presetScroll.hasHorizontalScroller = false
        presetScroll.hasVerticalScroller = false
        presetScroll.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let presetStack = NSStackView()
        presetStack.orientation = .horizontal
        presetStack.spacing = 8
        presetStack.alignment = .centerY
        presetStack.translatesAutoresizingMaskIntoConstraints = false
        presetScroll.documentView = presetStack

        // 3. Interactive Curve Graph Card (matching EqualizerScreen.kt EqPlot)
        addFullWidth(presetScroll)
        addFullWidth(makeSectionHeader("FREQUENCY CURVE (31 Hz – 16 kHz)"))

        let graphCard = OpticalGlassCardView(cornerRadius: 18)
        graphCard.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: 0.14)
        graphCard.translatesAutoresizingMaskIntoConstraints = false
        graphCard.heightAnchor.constraint(equalToConstant: 268).isActive = true

        let curveView = EqualizerCurveView(
            gains: eq.gains,
            enabled: eq.isEnabled,
            palette: palette
        )
        curveView.translatesAutoresizingMaskIntoConstraints = false
        graphCard.body.addSubview(curveView)
        NSLayoutConstraint.activate([
            curveView.topAnchor.constraint(equalTo: graphCard.body.topAnchor, constant: 14),
            curveView.bottomAnchor.constraint(equalTo: graphCard.body.bottomAnchor, constant: -14),
            curveView.leadingAnchor.constraint(equalTo: graphCard.body.leadingAnchor, constant: 14),
            curveView.trailingAnchor.constraint(equalTo: graphCard.body.trailingAnchor, constant: -14),
        ])
        addFullWidth(graphCard)

        // Build preset pills referencing curveView
        var presetButtons: [(String, ActionPillButton)] = []
        let activePreset = eq.activePresetName
        func updatePresetStyles(_ selectedName: String?) {
            for (name, btn) in presetButtons {
                let isSel = (name == selectedName)
                btn.layer?.backgroundColor = (isSel ? palette.accent : palette.pillFill).cgColor
                btn.contentTintColor = isSel ? palette.onAccent : palette.textPrimary
            }
        }
        for preset in EqualizerEngine.presets {
            let isSel = (preset.name == activePreset)
            let btn = ActionPillButton(title: preset.name, symbol: "", filled: isSel)
            btn.applyPalette(palette)
            btn.onTap = {
                EqualizerEngine.shared.applyPreset(preset)
                curveView.updateGains(preset.gains, enabled: EqualizerEngine.shared.isEnabled)
                updatePresetStyles(preset.name)
            }
            presetStack.addArrangedSubview(btn)
            presetButtons.append((preset.name, btn))
        }
        presetStack.leadingAnchor.constraint(equalTo: presetScroll.contentView.leadingAnchor).isActive = true
        presetStack.centerYAnchor.constraint(equalTo: presetScroll.contentView.centerYAnchor).isActive = true
        updatePresetStyles(activePreset)

        curveView.onGainsChanged = { updated in
            EqualizerEngine.shared.applyGains(updated, presetName: nil)
            updatePresetStyles(nil)
        }

        // 4. Preamp Card (-12 dB to +12 dB)
        addFullWidth(makeSectionHeader("PREAMP"))
        let preampCard = OpticalGlassCardView(cornerRadius: 16)
        preampCard.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: 0.14)
        preampCard.translatesAutoresizingMaskIntoConstraints = false
        preampCard.heightAnchor.constraint(equalToConstant: 62).isActive = true

        let preLbl = NSTextField(labelWithString: "Preamp Gain")
        preLbl.translatesAutoresizingMaskIntoConstraints = false
        preLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        preLbl.textColor = palette.textPrimary
        preampCard.body.addSubview(preLbl)

        let preValLbl = NSTextField(labelWithString: String(format: "%+.1f dB", eq.preampDB))
        preValLbl.translatesAutoresizingMaskIntoConstraints = false
        preValLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        preValLbl.textColor = palette.accent
        preampCard.body.addSubview(preValLbl)

        let preSlider = ClosureSlider(min: -12, max: 12, value: Double(eq.preampDB)) { val in
            let rounded = (val * 2.0).rounded() / 2.0
            EqualizerEngine.shared.preampDB = Float(rounded)
            preValLbl.stringValue = String(format: "%+.1f dB", rounded)
        }
        preSlider.translatesAutoresizingMaskIntoConstraints = false
        preampCard.body.addSubview(preSlider)

        NSLayoutConstraint.activate([
            preLbl.leadingAnchor.constraint(equalTo: preampCard.body.leadingAnchor, constant: 16),
            preLbl.topAnchor.constraint(equalTo: preampCard.body.topAnchor, constant: 10),
            preValLbl.trailingAnchor.constraint(equalTo: preampCard.body.trailingAnchor, constant: -16),
            preValLbl.centerYAnchor.constraint(equalTo: preLbl.centerYAnchor),
            preSlider.leadingAnchor.constraint(equalTo: preampCard.body.leadingAnchor, constant: 16),
            preSlider.trailingAnchor.constraint(equalTo: preampCard.body.trailingAnchor, constant: -16),
            preSlider.bottomAnchor.constraint(equalTo: preampCard.body.bottomAnchor, constant: -10),
        ])
        addFullWidth(preampCard)

        // Wire toggle & reset callbacks
        toggle.removeFromSuperview()
        let liveToggle = AndroidStyleSwitch(isOn: eq.isEnabled, palette: palette) { [weak self] on in
            EqualizerEngine.shared.isEnabled = on
            guard let self else { return }
            iconView.contentTintColor = on ? self.palette.accent : self.palette.textTertiary
            let pName = EqualizerEngine.shared.activeParametricName
            subLbl.stringValue = on
                ? (pName != nil ? "AutoEQ: \(pName!) (\(EqualizerEngine.shared.parametricFilterCount) filters)" : "Active · Shelf + Peaking · Drag curve to shape sound")
                : "Bypassed · Toggle on to enable live audio EQ"
            curveView.updateGains(EqualizerEngine.shared.gains, enabled: on)
        }
        liveToggle.translatesAutoresizingMaskIntoConstraints = false
        headerCard.body.addSubview(liveToggle)
        NSLayoutConstraint.activate([
            liveToggle.widthAnchor.constraint(equalToConstant: 38),
            liveToggle.heightAnchor.constraint(equalToConstant: 22),
            liveToggle.trailingAnchor.constraint(equalTo: headerCard.body.trailingAnchor, constant: -16),
            liveToggle.centerYAnchor.constraint(equalTo: headerCard.body.centerYAnchor),
            resetBtn.trailingAnchor.constraint(equalTo: liveToggle.leadingAnchor, constant: -8),
            resetBtn.centerYAnchor.constraint(equalTo: headerCard.body.centerYAnchor),
            importBtn.trailingAnchor.constraint(equalTo: resetBtn.leadingAnchor, constant: -8),
            importBtn.centerYAnchor.constraint(equalTo: headerCard.body.centerYAnchor),
        ])
        importBtn.onTap = { [weak self] in
            let panel = NSOpenPanel()
            panel.title = "Import AutoEQ / EqualizerAPO ParametricEQ.txt"
            panel.allowedContentTypes = [.plainText]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            guard panel.runModal() == .OK, let fileURL = panel.url,
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
            let profileName = fileURL.deletingPathExtension().lastPathComponent
            let count = EqualizerEngine.shared.importParametricEQ(text: text, name: profileName)
            guard count > 0 else {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "No valid AutoEQ filters found")
                return
            }
            subLbl.stringValue = "AutoEQ: \(profileName) (\(count) filters)"
            iconView.contentTintColor = self?.palette.accent ?? .controlAccentColor
            curveView.updateGains(EqualizerEngine.shared.gains, enabled: true)
            preSlider.doubleValue = Double(EqualizerEngine.shared.preampDB)
            preValLbl.stringValue = String(format: "%+.1f dB", EqualizerEngine.shared.preampDB)
            updatePresetStyles(nil)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ AutoEQ: \(profileName) (\(count) filters)")
        }
        resetBtn.onTap = {
            EqualizerEngine.shared.reset()
            subLbl.stringValue = EqualizerEngine.shared.isEnabled ? "Active · Shelf + Peaking · Drag curve to shape sound" : "Bypassed · Toggle on to enable live audio EQ"
            curveView.updateGains(EqualizerEngine.shared.gains, enabled: EqualizerEngine.shared.isEnabled)
            preSlider.doubleValue = 0
            preValLbl.stringValue = "+0.0 dB"
            updatePresetStyles("Flat")
        }
        addFullWidth(makeToggleRow(
            icon: "waveform.path.ecg",
            title: "Auto Headroom (anti-clip preamp)",
            subtitle: "Off: punchier loudness with soft-knee limiter · On: exact gain reduction",
            isOn: eq.autoHeadroomEnabled
        ) { on in
            EqualizerEngine.shared.autoHeadroomEnabled = on
        })

        // 5. Audio Effects (Speed, Pitch Shift, Reverb, Bass Boost, Muffle/LPF, Spatial Width, 8D Orbit)
        addFullWidth(makeSectionHeader("AUDIO EFFECTS"))
        let fxPresetScroll = NSScrollView()
        fxPresetScroll.translatesAutoresizingMaskIntoConstraints = false
        fxPresetScroll.drawsBackground = false
        fxPresetScroll.hasHorizontalScroller = false
        fxPresetScroll.hasVerticalScroller = false
        fxPresetScroll.heightAnchor.constraint(equalToConstant: 36).isActive = true

        let fxPresetStack = NSStackView()
        fxPresetStack.orientation = .horizontal
        fxPresetStack.spacing = 8
        fxPresetStack.alignment = .centerY
        fxPresetStack.translatesAutoresizingMaskIntoConstraints = false
        fxPresetScroll.documentView = fxPresetStack

        for presetName in EqualizerEngine.effectPresetNames {
            let btn = ActionPillButton(title: presetName, symbol: "", filled: false)
            btn.applyPalette(palette)
            btn.onTap = { [weak self] in
                EqualizerEngine.shared.applyEffectPreset(name: presetName)
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ FX Preset: \(presetName)")
                self?.reloadContent(preserveScroll: true)
            }
            fxPresetStack.addArrangedSubview(btn)
        }
        fxPresetStack.leadingAnchor.constraint(equalTo: fxPresetScroll.contentView.leadingAnchor).isActive = true
        fxPresetStack.centerYAnchor.constraint(equalTo: fxPresetScroll.contentView.centerYAnchor).isActive = true
        addFullWidth(fxPresetScroll)

        var fxRows: [NSView] = []
        fxRows.append(makeEffectSliderRow(
            title: "Playback Speed",
            valueText: String(format: "%.2fx", eq.playbackSpeed),
            min: 0.5, max: 2.0, value: Double(eq.playbackSpeed),
            format: { String(format: "%.2fx", ($0 * 20).rounded() / 20) },
            onChange: { EqualizerEngine.shared.playbackSpeed = Float(($0 * 20).rounded() / 20) }
        ))
        fxRows.append(makeToggleRow(
            icon: "link",
            title: "Link Pitch to Speed (Slowed / Nightcore)",
            subtitle: "On: varispeed natural pitch · Off: adjust pitch shift independently",
            isOn: eq.linkPitchToSpeed
        ) { [weak self] on in
            EqualizerEngine.shared.linkPitchToSpeed = on
            self?.reloadContent(preserveScroll: true)
        })
        if !eq.linkPitchToSpeed {
            fxRows.append(makeEffectSliderRow(
                title: "Pitch Shift",
                valueText: String(format: "%+.1f st", eq.pitchShiftSemitones),
                min: -12, max: 12, value: Double(eq.pitchShiftSemitones),
                format: { String(format: "%+.1f st", ($0 * 2).rounded() / 2) },
                onChange: { EqualizerEngine.shared.pitchShiftSemitones = Float(($0 * 2).rounded() / 2) }
            ))
        }
        fxRows.append(makeEffectSliderRow(
            title: "Reverb",
            valueText: "\(Int((eq.reverbMix * 100).rounded()))%",
            min: 0, max: 1, value: Double(eq.reverbMix),
            format: { "\(Int(($0 * 100).rounded()))%" },
            onChange: { EqualizerEngine.shared.reverbMix = Float($0) }
        ))
        fxRows.append(makeEffectSliderRow(
            title: "Bass Boost (60 Hz shelf)",
            valueText: String(format: "+%.1f dB", eq.bassBoostDB),
            min: 0, max: 12, value: Double(eq.bassBoostDB),
            format: { String(format: "+%.1f dB", ($0 * 2).rounded() / 2) },
            onChange: { EqualizerEngine.shared.bassBoostDB = Float(($0 * 2).rounded() / 2) }
        ))
        fxRows.append(makeEffectSliderRow(
            title: "Muffle (Low-Pass Filter)",
            valueText: "\(Int((eq.muffleAmount * 100).rounded()))%",
            min: 0, max: 1, value: Double(eq.muffleAmount),
            format: { "\(Int(($0 * 100).rounded()))%" },
            onChange: { EqualizerEngine.shared.muffleAmount = Float($0) }
        ))
        fxRows.append(makeToggleRow(
            icon: "wave.3.left.circle",
            title: "Stereo Spatial Width",
            subtitle: "Widens the mid/side soundstage across headphones and speakers",
            isOn: eq.spatialEnabled
        ) { on in
            EqualizerEngine.shared.spatialEnabled = on
        })
        if eq.spatialEnabled {
            fxRows.append(makeEffectSliderRow(
                title: "Spatial Width",
                valueText: "\(Int((eq.spatialWidth * 100).rounded()))%",
                min: 0, max: 1, value: Double(eq.spatialWidth),
                format: { "\(Int(($0 * 100).rounded()))%" },
                onChange: { EqualizerEngine.shared.spatialWidth = Float($0) }
            ))
        }
        fxRows.append(makeToggleRow(
            icon: "dot.radiowaves.left.and.right",
            title: "8D Orbit Audio",
            subtitle: "Smooth equal-power stereo rotation around your head",
            isOn: eq.eightDEnabled
        ) { [weak self] on in
            EqualizerEngine.shared.eightDEnabled = on
            self?.reloadContent(preserveScroll: true)
        })
        if eq.eightDEnabled {
            fxRows.append(makeEffectSliderRow(
                title: "8D Orbit Speed",
                valueText: String(format: "%.2f Hz", eq.eightDSpeed),
                min: 0.05, max: 0.5, value: Double(eq.eightDSpeed),
                format: { String(format: "%.2f Hz", $0) },
                onChange: { EqualizerEngine.shared.eightDSpeed = Float($0) }
            ))
        }
        addFullWidth(makeGroupedSection(title: "EFFECT CONTROLS", rows: fxRows))

        // 6. Saved Custom Presets (Persists EQ + All Effect Sliders)
        var savedRows: [NSView] = [
            makeActionRow(
                icon: "square.and.arrow.down.on.square",
                title: "Save Current Preset…",
                subtitle: "Saves 10-band EQ, preamp, speed, pitch, reverb, muffle & 8D settings",
                actionTitle: "Save Preset"
            ) { [weak self] in
                self?.promptSaveAudioPreset()
            }
        ]
        for saved in eq.savedPresets {
            var details: [String] = []
            if abs(saved.playbackSpeed - 1.0) > 0.01 { details.append(String(format: "%.2fx", saved.playbackSpeed)) }
            if saved.reverbMix > 0.01 { details.append("Rev \(Int((saved.reverbMix * 100).rounded()))%") }
            if saved.muffleAmount > 0.01 { details.append("Muffle \(Int((saved.muffleAmount * 100).rounded()))%") }
            if saved.eightDEnabled { details.append("8D") }
            if saved.bassBoostDB > 0.1 { details.append(String(format: "Bass +%.0fdB", saved.bassBoostDB)) }
            let sub = details.isEmpty ? "10-Band EQ + Preamp" : details.joined(separator: " · ")
            savedRows.append(makeSavedPresetRow(saved, subtitle: sub))
        }
        addFullWidth(makeGroupedSection(title: "SAVED PRESETS", rows: savedRows))
    }

    private func makeEffectSliderRow(
        title: String,
        valueText: String,
        min: Double,
        max: Double,
        value: Double,
        format: @escaping (Double) -> String,
        onChange: @escaping (Double) -> Void
    ) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 56).isActive = true

        let lbl = NSTextField(labelWithString: title)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.font = NSFont.systemFont(ofSize: 12.8, weight: .medium)
        lbl.textColor = palette.textPrimary
        row.addSubview(lbl)

        let valLbl = NSTextField(labelWithString: valueText)
        valLbl.translatesAutoresizingMaskIntoConstraints = false
        valLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        valLbl.textColor = palette.accent
        row.addSubview(valLbl)

        let slider = ClosureSlider(min: min, max: max, value: value) { v in
            valLbl.stringValue = format(v)
            onChange(v)
        }
        slider.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(slider)

        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            lbl.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
            valLbl.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            valLbl.centerYAnchor.constraint(equalTo: lbl.centerYAnchor),
            slider.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            slider.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            slider.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -8),
        ])
        return row
    }

    private func makeSavedPresetRow(_ preset: EqualizerEngine.SavedAudioPreset, subtitle: String) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 50).isActive = true

        let titleLbl = NSTextField(labelWithString: preset.name)
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLbl.textColor = palette.textPrimary
        row.addSubview(titleLbl)

        let subLbl = NSTextField(labelWithString: subtitle)
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 11.2, weight: .regular)
        subLbl.textColor = palette.textSecondary
        row.addSubview(subLbl)

        let applyBtn = ActionPillButton(title: "Apply", symbol: "play.fill", filled: false)
        applyBtn.applyPalette(palette)
        applyBtn.translatesAutoresizingMaskIntoConstraints = false
        applyBtn.onTap = { [weak self] in
            EqualizerEngine.shared.applySavedPreset(preset)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Applied preset: \(preset.name)")
            self?.reloadContent(preserveScroll: true)
        }
        row.addSubview(applyBtn)

        let delBtn = ActionPillButton(title: "Delete", symbol: "trash", filled: false, customTint: NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0))
        delBtn.applyPalette(palette)
        delBtn.translatesAutoresizingMaskIntoConstraints = false
        delBtn.onTap = { [weak self] in
            EqualizerEngine.shared.deleteSavedPreset(id: preset.id)
            self?.reloadContent(preserveScroll: true)
        }
        row.addSubview(delBtn)

        NSLayoutConstraint.activate([
            titleLbl.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            titleLbl.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 1.5),
            delBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            delBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            applyBtn.trailingAnchor.constraint(equalTo: delBtn.leadingAnchor, constant: -8),
            applyBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func promptSaveAudioPreset() {
        let alert = NSAlert()
        alert.messageText = "Save Audio Preset"
        alert.informativeText = "Saves your current 10-band EQ curve, preamp, and all audio effects."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "e.g. Late Night Bass"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        EqualizerEngine.shared.saveCurrentPreset(name: name)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Saved preset: \(name)")
        reloadContent(preserveScroll: true)
    }

    /// Detailed Liquid Glass Audio & Pipeline panel + instant source/multi-addon switcher.
    private func makeAudioPipelineCard() -> NSView {
        let card = OpticalGlassCardView(cornerRadius: 18)
        card.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: 0.14)
        card.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.body.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.body.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.body.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: card.body.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.body.trailingAnchor, constant: -16),
        ])

        let stream = BridgePlayerEngine.shared.activeStream
        let np = NowPlayingManager.shared.currentState
        let trackTitle = (stream?.matchedTitle.isEmpty == false ? stream!.matchedTitle : np.title)
        let trackArtist = (stream?.matchedArtist.isEmpty == false ? stream!.matchedArtist : np.artist)
        let titleLbl = NSTextField(labelWithString: trackTitle.isEmpty ? "No Track Playing" : trackTitle)
        titleLbl.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        titleLbl.textColor = palette.textPrimary
        titleLbl.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(titleLbl)

        let sourceName = stream?.activeSourceDisplayName ?? (np.engineMode == .offline ? "Local File" : "Idle")
        let qualityText = stream.map { "\($0.qualityTier) · \($0.qualitySummary)" } ?? (np.engineMode == .offline ? "Offline Playback" : "Play a track to inspect live pipeline")
        let subText = [trackArtist.isEmpty ? nil : trackArtist, sourceName, qualityText].compactMap { $0 }.joined(separator: "  ·  ")
        let subLbl = NSTextField(labelWithString: subText)
        subLbl.font = NSFont.systemFont(ofSize: 11.8, weight: .medium)
        subLbl.textColor = palette.accent
        subLbl.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(subLbl)

        let fallbackNote = (stream?.fallbackReason.isEmpty == false ? stream!.fallbackReason : StreamBridgeResolver.shared.lastFallbackReason)
        if !fallbackNote.isEmpty {
            let warnLbl = NSTextField(wrappingLabelWithString: "⚠ Fallback: \(fallbackNote)")
            warnLbl.font = NSFont.systemFont(ofSize: 11.2, weight: .medium)
            warnLbl.textColor = NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.25, alpha: 1.0)
            stack.addArrangedSubview(warnLbl)
        }

        // Multi-addon & instant source switcher pills
        let pillScroll = NSScrollView()
        pillScroll.translatesAutoresizingMaskIntoConstraints = false
        pillScroll.drawsBackground = false
        pillScroll.hasHorizontalScroller = false
        pillScroll.hasVerticalScroller = false
        pillScroll.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let pillRow = NSStackView()
        pillRow.orientation = .horizontal
        pillRow.spacing = 6
        pillRow.translatesAutoresizingMaskIntoConstraints = false
        pillScroll.documentView = pillRow

        let prefAddonId = AddonStreamProvider.shared.preferredAddonId
        let activeMode = StreamBridgeResolver.shared.routingMode
        var pills: [(key: String, label: String, selected: Bool)] = [
            ("auto", "Auto", prefAddonId == nil && activeMode == .auto)
        ]
        for addon in AddonStreamProvider.shared.addons where addon.enabled {
            let isSel = (prefAddonId == addon.id) || (stream?.addonId == addon.id && prefAddonId == nil && activeMode == .auto)
            pills.append(("addon:\(addon.id)", String(addon.name.prefix(18)), isSel))
        }
        if StreamBridgeResolver.shared.isJioSaavnEnabled {
            pills.append(("saavn", "JioSaavn", prefAddonId == nil && activeMode == .jioSaavnFirst))
        }
        pills.append(("ytm", "YouTube", prefAddonId == nil && activeMode == .innerTubeFirst))

        for pill in pills {
            let btn = ActionPillButton(title: pill.label, symbol: "", filled: pill.selected)
            btn.applyPalette(palette)
            btn.onTap = { [weak self] in
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "↻ Switching audio → \(pill.label)…")
                BridgePlayerEngine.shared.switchStreamSource(pill.key) { next, fb in
                    if let next {
                        let msg = fb.isEmpty ? "✓ \(next.activeSourceDisplayName) · \(next.qualitySummary)" : "⚠ Fallback → \(next.activeSourceDisplayName)"
                        FloatingHUDWindowController.shared.showCustomTextOverlay(text: msg)
                    }
                    self?.reloadContent(preserveScroll: true)
                }
            }
            pillRow.addArrangedSubview(btn)
        }
        pillRow.leadingAnchor.constraint(equalTo: pillScroll.contentView.leadingAnchor).isActive = true
        pillRow.centerYAnchor.constraint(equalTo: pillScroll.contentView.centerYAnchor).isActive = true
        stack.addArrangedSubview(pillScroll)
        pillScroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // 6-stage signal pipeline rows
        let tapFmt = EqualizerEngine.shared.liveTapFormat
        let outRate = AudioRouteMonitor.shared.currentOutputSampleRateHz
        let inRate = tapFmt.sampleRateHz > 0 ? tapFmt.sampleRateHz : (stream?.sampleRateHz ?? 0)
        let host = stream?.url.host ?? "—"
        let latencyNote = (stream?.resolveLatencyMs ?? 0) > 0 ? " · \(stream!.resolveLatencyMs) ms" : ""
        let sourceStage = "\(sourceName) (\(host))\(latencyNote)"
        let qualityStage = stream.map {
            "\($0.qualityTier) · \($0.displayCodec)\($0.bitDepth > 0 ? " · \($0.bitDepth)-bit" : "")\($0.sampleRateHz > 0 ? String(format: " · %gkHz", Double($0.sampleRateHz) / 1000.0) : "")\(Int($0.effectiveKbps.rounded()) > 0 ? " · \(Int($0.effectiveKbps.rounded())) kbps" : "")"
        } ?? "Waiting for stream"
        let decoderStage = "AVFoundation / CoreAudio · \(tapFmt.isFloat ? "Float32" : "Int\(tapFmt.bitsPerChannel)")\(tapFmt.channels > 0 ? " · \(tapFmt.channels) ch" : "")"
        let resamplerStage: String = {
            if inRate > 0 && outRate > 0 {
                return inRate == outRate ? "Direct / Bypass (\(inRate) Hz)" : "\(inRate) Hz → \(outRate) Hz"
            }
            return outRate > 0 ? "Output \(outRate) Hz" : "CoreAudio Automatic"
        }()
        let dspStage = "vDSP 64-bit · \(EqualizerEngine.shared.activeDspSummary())"
        let outStage = "\(AudioRouteMonitor.shared.currentOutputDeviceName) · \(AudioRouteMonitor.shared.currentOutputTransportLabel)\(outRate > 0 ? " · \(outRate) Hz" : "")"

        let stages: [(String, String)] = [
            ("1 · Source", sourceStage),
            ("2 · Quality", qualityStage),
            ("3 · Decoder", decoderStage),
            ("4 · Resampler", resamplerStage),
            ("5 · DSP", dspStage),
            ("6 · Output", outStage),
        ]
        for (k, v) in stages {
            let line = NSStackView()
            line.orientation = .horizontal
            line.alignment = .firstBaseline
            line.spacing = 10
            let keyLbl = NSTextField(labelWithString: k)
            keyLbl.font = NSFont.monospacedSystemFont(ofSize: 10.8, weight: .semibold)
            keyLbl.textColor = palette.textTertiary
            keyLbl.setContentHuggingPriority(.required, for: .horizontal)
            keyLbl.widthAnchor.constraint(equalToConstant: 96).isActive = true

            let valLbl = NSTextField(labelWithString: v)
            valLbl.font = NSFont.systemFont(ofSize: 11.4, weight: .regular)
            valLbl.textColor = palette.textPrimary
            valLbl.lineBreakMode = .byTruncatingMiddle

            line.addArrangedSubview(keyLbl)
            line.addArrangedSubview(valLbl)
            stack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return card
    }

    // MARK: - Stream Audio Cache (Android StreamCache parity)

    private func streamCacheEntries() -> [SettingEntry] {
        let cache = StreamAudioCache.shared
        let section = "STREAM AUDIO CACHE"
        let words = "cache disk storage limit clear offline flac space size mb"
        var out: [SettingEntry] = []
        out.append(SettingEntry(category: .audio, sectionTitle: section, title: "Audio Cache Storage", subtitle: cache.formattedSummary, keywords: words, makeView: { [weak self] in
            self?.makeActionRow(icon: "internaldrive", title: "Cached Audio", subtitle: cache.formattedSummary, actionTitle: "Clear Cache") {
                cache.clear()
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Stream audio cache cleared")
                self?.reloadContent(preserveScroll: true)
            } ?? NSView()
        }))
        out.append(SettingEntry(category: .audio, sectionTitle: section, title: "Cache Limit", subtitle: "\(cache.limitMiB) MB", keywords: words, makeView: { [weak self] in
            self?.makeActionRow(icon: "slider.horizontal.3", title: "Cache Limit", subtitle: "Current: \(cache.limitMiB) MB (LRU auto-evict)", actionTitle: "Change…") {
                let alert = NSAlert()
                alert.messageText = "Stream Audio Cache Limit"
                alert.informativeText = "Oldest played songs are automatically removed when this limit is reached."
                for mb in StreamAudioCache.limitOptionsMiB {
                    alert.addButton(withTitle: mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB")
                }
                alert.addButton(withTitle: "Cancel")
                let resp = alert.runModal()
                let idx = resp.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                if idx >= 0 && idx < StreamAudioCache.limitOptionsMiB.count {
                    cache.limitMiB = StreamAudioCache.limitOptionsMiB[idx]
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Cache limit: \(cache.limitMiB) MB")
                    self?.reloadContent(preserveScroll: true)
                }
            } ?? NSView()
        }))
        return out
    }

    // MARK: - Streaming Source Addons

    private func addonEntries() -> [SettingEntry] {
        let provider = AddonStreamProvider.shared
        let section = "STREAMING SOURCE ADDONS"
        let words = "addon source url stream lossless flac server manifest"
        func entry(_ title: String, _ make: @escaping () -> NSView?) -> SettingEntry {
            SettingEntry(category: .audio, sectionTitle: section, title: title, subtitle: "Your own streaming source URLs", keywords: words, makeView: { make() ?? NSView() })
        }

        var out = [entry("Use Addon Sources") { [weak self] in
            self?.makeToggleRow(icon: "antenna.radiowaves.left.and.right", title: "Use Addon Sources", subtitle: "Try your addons in priority order before normal sources", isOn: provider.isEnabled) { on in
                provider.isEnabled = on
                StreamBridgeResolver.shared.clearCaches()
                BridgePlayerEngine.shared.applyAddonChange()
            }
        }]
        out.append(entry("Strict Addon Priority") { [weak self] in
            self?.makeToggleRow(icon: "shield.lefthalf.filled", title: "Strict Addon Priority", subtitle: "Skip JioSaavn fallback when addons are enabled (addons → YouTube)", isOn: provider.strictAddonOnly) { on in
                provider.strictAddonOnly = on
                StreamBridgeResolver.shared.clearCaches()
                BridgePlayerEngine.shared.applyAddonChange()
            }
        })
        let list = provider.addons
        for (idx, addon) in list.enumerated() {
            out.append(entry("Addon: \(addon.name)") { [weak self] in
                self?.makeAudioAddonPriorityRow(addon: addon, index: idx, total: list.count)
            })
        }
        out.append(entry("Add Addon URL") { [weak self] in
            self?.makeActionRow(icon: "plus.circle", title: "Add Addon URL…", subtitle: "manifest.json, /a/<token>/, or server base URL", actionTitle: "Add…") {
                self?.promptAddAddon()
            }
        })
        return out
    }

    private func makeAudioAddonPriorityRow(addon: AudioAddon, index: Int, total: Int) -> NSView {
        let provider = AddonStreamProvider.shared
        let st = provider.runtimeStatus(for: addon)
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true

        let badge = NSTextField(labelWithString: "#\(index + 1)")
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        badge.textColor = st.isPreferred ? palette.accent : palette.textTertiary
        row.addSubview(badge)

        let titleLbl = NSTextField(labelWithString: "\(addon.name)\(st.isPreferred ? " · Selected" : "")")
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLbl.textColor = palette.textPrimary
        row.addSubview(titleLbl)

        var metaParts = [st.host, addon.enabled ? "On" : "Off"]
        if st.latencyMs > 0 { metaParts.append("\(st.latencyMs) ms") }
        if st.cooldownRemainingSec > 0 { metaParts.append("cooldown \(st.cooldownRemainingSec)s") }
        if !st.lastError.isEmpty { metaParts.append("Err: \(st.lastError)") }
        else if !st.lastStatus.isEmpty { metaParts.append(st.lastStatus) }
        let subLbl = NSTextField(labelWithString: metaParts.joined(separator: " · "))
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 10.8, weight: .regular)
        subLbl.textColor = !st.lastError.isEmpty ? NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.25, alpha: 1.0) : palette.textSecondary
        subLbl.lineBreakMode = .byTruncatingTail
        row.addSubview(subLbl)

        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.spacing = 6
        controls.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(controls)

        if index > 0 {
            let up = ActionPillButton(title: "↑", symbol: "", filled: false)
            up.applyPalette(palette)
            up.onTap = { [weak self] in
                provider.moveUp(id: addon.id)
                StreamBridgeResolver.shared.clearCaches()
                self?.reloadContent(preserveScroll: true)
            }
            controls.addArrangedSubview(up)
        }
        if index + 1 < total {
            let down = ActionPillButton(title: "↓", symbol: "", filled: false)
            down.applyPalette(palette)
            down.onTap = { [weak self] in
                provider.moveDown(id: addon.id)
                StreamBridgeResolver.shared.clearCaches()
                self?.reloadContent(preserveScroll: true)
            }
            controls.addArrangedSubview(down)
        }
        let useBtn = ActionPillButton(title: st.isPreferred ? "Active" : "Use", symbol: "", filled: st.isPreferred)
        useBtn.applyPalette(palette)
        useBtn.onTap = { [weak self] in
            BridgePlayerEngine.shared.switchStreamSource("addon:\(addon.id)") { next, fb in
                if let next {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: fb.isEmpty ? "✓ Using \(next.activeSourceDisplayName)" : "⚠ \(fb)")
                }
                self?.reloadContent(preserveScroll: true)
            }
        }
        controls.addArrangedSubview(useBtn)

        let manageBtn = ActionPillButton(title: "Manage", symbol: "", filled: false)
        manageBtn.applyPalette(palette)
        manageBtn.onTap = { [weak self] in
            self?.manageAddon(addon)
        }
        controls.addArrangedSubview(manageBtn)

        let toggle = AndroidStyleSwitch(isOn: addon.enabled, palette: palette) { [weak self] on in
            provider.setEnabled(id: addon.id, enabled: on)
            StreamBridgeResolver.shared.clearCaches()
            BridgePlayerEngine.shared.applyAddonChange()
            self?.reloadContent(preserveScroll: true)
        }
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 38).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 22).isActive = true
        controls.addArrangedSubview(toggle)

        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            badge.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 24),
            titleLbl.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            titleLbl.topAnchor.constraint(equalTo: row.topAnchor, constant: 11),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -10),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 2),
            subLbl.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -10),
            subLbl.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -11),
            controls.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            controls.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func manageAddon(_ addon: AudioAddon) {
        let provider = AddonStreamProvider.shared
        let alert = NSAlert()
        alert.messageText = addon.name
        let host = URL(string: addon.url)?.host ?? ""
        alert.informativeText = provider.lastStatus.isEmpty ? host : "\(host)\nLast result: \(provider.lastStatus)"
        alert.addButton(withTitle: addon.enabled ? "Turn Off" : "Turn On")
        alert.addButton(withTitle: "Test")
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            var list = provider.addons
            if let i = list.firstIndex(where: { $0.id == addon.id }) { list[i].enabled.toggle() }
            provider.save(list)
        case .alertSecondButtonReturn:
            Task { @MainActor in
                do {
                    let ms = try await provider.test(addon)
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ \(addon.name): \(ms) ms")
                } catch {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
                }
            }
            return
        case .alertThirdButtonReturn:
            provider.remove(id: addon.id)
        default:
            return
        }
        StreamBridgeResolver.shared.clearCaches()
        BridgePlayerEngine.shared.applyAddonChange()
        reloadContent(preserveScroll: true)
    }

    private func promptAddAddon() {
        let alert = NSAlert()
        alert.messageText = "Add Streaming Addon"
        alert.informativeText = "Only add servers you trust. Token fields are optional."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")

        // Frame-based fields: an accessory view in NSAlert keeps the frame it is given.
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        let url = NSTextField(frame: NSRect(x: 0, y: 96, width: 320, height: 24))
        let token = NSSecureTextField(frame: NSRect(x: 0, y: 64, width: 320, height: 24))
        let header = NSTextField(frame: NSRect(x: 0, y: 32, width: 320, height: 24))
        let param = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        url.placeholderString = "https://host/manifest.json"
        token.placeholderString = "Token / API key (optional)"
        header.placeholderString = "Auth header name, e.g. X-API-Key (optional)"
        param.placeholderString = "Auth query parameter, e.g. api_key (optional)"
        [url, token, header, param].forEach { box.addSubview($0) }
        alert.accessoryView = box
        alert.window.initialFirstResponder = url
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rawURL = trim(url.stringValue), secret = trim(token.stringValue)
        let headerName = trim(header.stringValue), paramName = trim(param.stringValue)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Checking addon…")
        Task { @MainActor [weak self] in
            do {
                let addon = try await AddonStreamProvider.shared.inspect(rawURL: rawURL, token: secret, header: headerName, queryParam: paramName)
                AddonStreamProvider.shared.add(addon, token: secret)
                StreamBridgeResolver.shared.clearCaches()
                BridgePlayerEngine.shared.applyAddonChange()
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Added \(addon.name)")
                self?.reloadContent(preserveScroll: true)
            } catch {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Stream Source Switcher & Addons Management Rows

    private func makeStreamSourceRow() -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 78).isActive = true

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium))
        icon.contentTintColor = palette.textSecondary
        row.addSubview(icon)

        let titleLbl = NSTextField(labelWithString: "Stream Source")
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLbl.textColor = palette.textPrimary
        row.addSubview(titleLbl)

        let stream = BridgePlayerEngine.shared.activeStream
        let activeBadge = stream.map { "\($0.activeSourceDisplayName) (\($0.qualitySummary))" } ?? "None"
        let subLbl = NSTextField(labelWithString: "Active: \(activeBadge) · Instant seek-preserving switch with automatic fallback")
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 11.2, weight: .regular)
        subLbl.textColor = palette.textSecondary
        row.addSubview(subLbl)

        let pillRow = NSStackView()
        pillRow.orientation = .horizontal
        pillRow.spacing = 6
        pillRow.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(pillRow)

        let prefAddonId = AddonStreamProvider.shared.preferredAddonId
        let activeMode = StreamBridgeResolver.shared.routingMode
        var items: [(key: String, label: String, selected: Bool)] = [
            ("auto", "Auto", prefAddonId == nil && activeMode == .auto)
        ]
        for addon in AddonStreamProvider.shared.addons where addon.enabled {
            items.append(("addon:\(addon.id)", String(addon.name.prefix(16)), prefAddonId == addon.id))
        }
        if StreamBridgeResolver.shared.isJioSaavnEnabled {
            items.append(("saavn", "JioSaavn", prefAddonId == nil && activeMode == .jioSaavnFirst))
        }
        items.append(("ytm", "YouTube", prefAddonId == nil && activeMode == .innerTubeFirst))

        var buttons: [(String, ActionPillButton)] = []
        func refreshButtons(_ activeKey: String) {
            for (k, btn) in buttons {
                let isSel = (k == activeKey)
                btn.layer?.backgroundColor = (isSel ? palette.accent : palette.pillFill).cgColor
                btn.contentTintColor = isSel ? palette.onAccent : palette.textPrimary
            }
        }
        for item in items {
            let btn = ActionPillButton(title: item.label, symbol: "", filled: item.selected)
            btn.applyPalette(palette)
            btn.onTap = { [weak self] in
                refreshButtons(item.key)
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "↻ Switching stream → \(item.label)…")
                BridgePlayerEngine.shared.switchStreamSource(item.key) { next, fb in
                    if let next {
                        subLbl.stringValue = "Active: \(next.activeSourceDisplayName) (\(next.qualitySummary))\(fb.isEmpty ? "" : " · ⚠ \(fb)")"
                        FloatingHUDWindowController.shared.showCustomTextOverlay(text: fb.isEmpty ? "✓ \(next.activeSourceDisplayName)" : "⚠ \(fb)")
                    }
                    self?.reloadContent(preserveScroll: true)
                }
            }
            pillRow.addArrangedSubview(btn)
            buttons.append((item.key, btn))
        }

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            icon.topAnchor.constraint(equalTo: row.topAnchor, constant: 16),
            icon.widthAnchor.constraint(equalToConstant: 18),
            titleLbl.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            titleLbl.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 2),
            pillRow.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            pillRow.topAnchor.constraint(equalTo: subLbl.bottomAnchor, constant: 8),
            pillRow.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12),
        ])
        return row
    }

    @available(macOS 15.4, *)
    private func makeAddonRow(ext: ManagedExtension) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = NSImage(systemSymbolName: "puzzlepiece.extension.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium))
        icon.contentTintColor = ext.isEnabled ? palette.accent : palette.textTertiary
        row.addSubview(icon)

        let titleLbl = NSTextField(labelWithString: ext.name)
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLbl.textColor = palette.textPrimary
        row.addSubview(titleLbl)

        let isBuiltIn = (ext.id == "ublock-origin-lite")
        let subLbl = NSTextField(labelWithString: "v\(ext.version) · \(isBuiltIn ? "Built-in" : "Installed addon")")
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 11.2, weight: .regular)
        subLbl.textColor = palette.textSecondary
        row.addSubview(subLbl)

        let toggle = AndroidStyleSwitch(isOn: ext.isEnabled, palette: palette) { [weak self] _ in
            Task { @MainActor in
                await WebExtensionManager.shared.toggleExtension(id: ext.id)
                self?.reloadContent(preserveScroll: true)
            }
        }
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 38).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addSubview(toggle)

        var constraints: [NSLayoutConstraint] = [
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            titleLbl.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            titleLbl.topAnchor.constraint(equalTo: row.topAnchor, constant: 9),
            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 1.5),
            toggle.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            toggle.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ]

        if !isBuiltIn {
            let removeBtn = ActionPillButton(title: "Remove", symbol: "trash", filled: false, customTint: NSColor(calibratedRed: 1.0, green: 0.34, blue: 0.37, alpha: 1.0))
            removeBtn.applyPalette(palette)
            removeBtn.translatesAutoresizingMaskIntoConstraints = false
            removeBtn.onTap = { [weak self] in
                Task { @MainActor in
                    await WebExtensionManager.shared.removeExtension(id: ext.id)
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Removed addon: \(ext.name)")
                    self?.reloadContent(preserveScroll: true)
                }
            }
            row.addSubview(removeBtn)
            constraints.append(removeBtn.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -10))
            constraints.append(removeBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor))
        }

        NSLayoutConstraint.activate(constraints)
        return row
    }

    private func onInstallAddonClicked() {
        guard #available(macOS 15.4, *) else {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Addons require macOS 15.4 or newer")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Install Addon"
        panel.message = "Select an unpacked WebExtension folder containing manifest.json."
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let folderURL = panel.url else { return }
            Task { @MainActor in
                do {
                    let ext = try await WebExtensionManager.shared.installExtension(from: folderURL)
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✓ Installed addon: \(ext.name) v\(ext.version)")
                    self?.reloadContent(preserveScroll: true)
                } catch {
                    FloatingHUDWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
                }
            }
        }
        if let win = window {
            panel.beginSheetModal(for: win, completionHandler: handler)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: handler)
        }
    }

    // MARK: - Quick Apps Category (Icon + Name Launcher Grid)

    private func buildQuickAppsView() {
        let items: [(group: String, symbol: String, title: String, subtitle: String, tint: NSColor?, action: () -> Void)] = [
            ("APPS & MODES", "play.rectangle.fill", "YouTube Mode", "Open embedded YouTube inside this window", nil, { [weak self] in self?.enterYouTubeMode() }),

            ("DEVICES & CONTROLS", "hifispeaker.2", "Remote Control", "Control Mooziac from your phone (Connect)", nil, { StatusItemManager.shared?.openConnectWindow() }),
            ("DEVICES & CONTROLS", "tv", "Cast to Device", "Stream playback to speakers or TVs", nil, { StatusItemManager.shared?.openCastWindow() }),
            ("DEVICES & CONTROLS", "keyboard", "Customize Shortcuts", "Edit global media & lyrics hotkeys", nil, { StatusItemManager.shared?.openKeyboardShortcutsWindow() }),
            ("DEVICES & CONTROLS", "sparkles.rectangle.stack", "Gesture Tutorial", "Visual guide for trackpad edge gestures", nil, { StatusItemManager.shared?.showGestureTutorialFromMenu() }),

            ("SYSTEM & COMMUNITY", "arrow.down.app", "Check for Updates", "Look for newer Mooziac builds", nil, { StatusItemManager.shared?.checkForUpdatesFromMenu() }),
            ("SYSTEM & COMMUNITY", "questionmark.circle", "Support", "Open Mooziac documentation & help", nil, { StatusItemManager.shared?.openSupportFromMenu() }),
            ("SYSTEM & COMMUNITY", "bubble.left.and.bubble.right", "Join Discord", "Community updates & feedback", nil, { StatusItemManager.shared?.openDiscordFromMenu() }),
            ("SYSTEM & COMMUNITY", "power", "Quit Mooziac", "Stop playback and exit cleanly", NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0), { StatusItemManager.shared?.quitFromMenu() }),
        ]

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty ? items : items.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) || $0.group.lowercased().contains(q)
        }
        if filtered.isEmpty {
            addFullWidth(makeEmptyCard(icon: "square.grid.2x2", title: "No matching quick apps", subtitle: "Try searching \"YouTube\", \"Cast\", \"Shortcuts\", or \"Discord\"."))
            return
        }

        var order: [String] = []
        var grouped: [String: [(group: String, symbol: String, title: String, subtitle: String, tint: NSColor?, action: () -> Void)]] = [:]
        for item in filtered {
            if grouped[item.group] == nil {
                order.append(item.group)
                grouped[item.group] = []
            }
            grouped[item.group]?.append(item)
        }

        for groupTitle in order {
            guard let list = grouped[groupTitle] else { continue }
            let rows: [NSView] = list.map { entry in
                SettingsCategoryCard(
                    symbol: entry.symbol,
                    title: entry.title,
                    subtitle: entry.subtitle,
                    countText: "",
                    palette: palette,
                    accentOverride: entry.tint,
                    onTap: entry.action
                )
            }
            addFullWidth(makeGroupedSection(title: groupTitle, rows: rows))
        }
    }

    // MARK: - Settings Hub (100% of ContextMenu.swift reorganized!)

    private func allSettingEntries() -> [SettingEntry] {
        var entries: [SettingEntry] = []
        let sim = StatusItemManager.shared
        let signedIn = LikedSongsManager.shared.isSignedIn
        let identity = AccountSessionManager.shared.displayIdentity ?? (signedIn ? "Signed In" : "Not Signed In")

        // 1. ACCOUNT & SYNC
        entries += [
            SettingEntry(category: .account, sectionTitle: "GOOGLE ACCOUNT (YOUTUBE & YTM)", title: signedIn ? "Google Account" : "Sign In with Google", subtitle: signedIn ? "Signed in as \(identity)" : "Sync playlists, likes & YouTube Mode", keywords: "google account login signin signout youtube ytm", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(
                    icon: signedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle.badge.plus",
                    title: signedIn ? "Google Account (\(identity))" : "Sign In with Google",
                    subtitle: signedIn ? "Shared across YouTube Music & YouTube Mode" : "Authenticate once for Music Player & YouTube Mode",
                    actionTitle: signedIn ? "Sign Out" : "Sign In",
                    actionTint: signedIn ? NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0) : self.palette.accent
                ) {
                    if signedIn {
                        StatusItemManager.shared?.confirmResetLoginFromMenu()
                    } else {
                        StatusItemManager.shared?.signInGoogleFromMenu()
                    }
                }
            }),
            SettingEntry(category: .account, sectionTitle: "YOUTUBE MUSIC SYNC", title: "Sync Playlists & Liked Songs", subtitle: signedIn ? "Pull latest playlists and likes from YouTube Music" : "Sign in to enable YouTube Music sync", keywords: "sync playlists liked songs refresh youtube music", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "arrow.triangle.2.circlepath", title: "Sync Playlists & Liked Songs", subtitle: signedIn ? "Sync now with your YouTube Music library" : "Requires Google sign-in", actionTitle: "Sync Now") {
                    StatusItemManager.shared?.syncNowFromMenu()
                }
            }),
        ]

        // Scrobbling (Last.fm & ListenBrainz)
        for provider in ScrobbleProvider.allCases {
            let mgr = ScrobbleManager.shared
            let connected = mgr.isConnected(provider)
            let user = mgr.username(for: provider).map { "@\($0)" } ?? "Not connected"
            entries.append(
                SettingEntry(category: .account, sectionTitle: "SCROBBLING", title: "\(provider.displayName) Scrobbling", subtitle: connected ? "Connected as \(user)" : "Connect account to scrobble plays", keywords: "scrobble \(provider.displayName.lowercased()) lastfm listenbrainz", makeView: { [weak self] in
                    guard let self else { return NSView() }
                    return self.makeToggleRow(icon: "music.quarternote.3", title: "Scrobble to \(provider.displayName)", subtitle: connected ? "Connected (\(user))" : "Will prompt to connect first", isOn: mgr.isEnabled(provider)) { on in
                        if on && !mgr.isConnected(provider) {
                            ScrobbleConnectUI.connect(provider)
                            return
                        }
                        mgr.setEnabled(on, for: provider)
                        FloatingHUDWindowController.shared.showCustomTextOverlay(
                            text: on ? "✓ \(provider.displayName) Scrobbling: On" : "\(provider.displayName) Scrobbling: Off"
                        )
                    }
                })
            )
            entries.append(
                SettingEntry(category: .account, sectionTitle: "SCROBBLING", title: connected ? "Disconnect \(provider.displayName)" : "Connect \(provider.displayName)", subtitle: connected ? "Linked account: \(user)" : "Link your \(provider.displayName) account", keywords: "connect disconnect \(provider.displayName.lowercased()) scrobble account", makeView: { [weak self] in
                    guard let self else { return NSView() }
                    return self.makeActionRow(
                        icon: connected ? "person.badge.minus" : "person.badge.plus",
                        title: connected ? "Disconnect \(provider.displayName)" : "Connect \(provider.displayName)…",
                        subtitle: connected ? "Signed in as \(user)" : "Open connection prompt",
                        actionTitle: connected ? "Disconnect" : "Connect",
                        actionTint: connected ? NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0) : self.palette.accent
                    ) { [weak self] in
                        if connected {
                            mgr.disconnect(provider)
                            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(provider.displayName) disconnected")
                        } else {
                            ScrobbleConnectUI.connect(provider)
                        }
                        self?.reloadContent(preserveScroll: true)
                    }
                })
            )
        }

        // 2. AUDIO & PLAYBACK
        entries += [
            SettingEntry(category: .audio, sectionTitle: "AUDIO & PIPELINE", title: "Live Audio Pipeline", subtitle: "Active source, codec, bitrate, sample rate, decoder, resampler, DSP & output", keywords: "pipeline source codec bitrate sample rate decoder resampler dsp output flac", makeView: { [weak self] in
                self?.makeAudioPipelineCard() ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "STREAMING & MIXING", title: "Stream Source", subtitle: "Switch between Auto, any enabled Addon, JioSaavn, or YouTube Music", keywords: "stream source routing switch addon jiosaavn innertube youtube", makeView: { [weak self] in
                self?.makeStreamSourceRow() ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "STREAMING & MIXING", title: "Enable JioSaavn (320k AAC)", subtitle: "⚠ May change song version · Off by default", keywords: "jiosaavn saavn 320 bitrate audio stream", makeView: { [weak self] in
                self?.makeToggleRow(icon: "waveform", title: "Enable JioSaavn (320k AAC)", subtitle: "⚠ May change song version · Off by default", isOn: StreamBridgeResolver.shared.isJioSaavnEnabled) { on in
                    StreamBridgeResolver.shared.isJioSaavnEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "STREAMING & MIXING", title: "AutoMix (5s Equal-Power Crossfade)", subtitle: "Smooth cosine/sine dual-player blend between tracks (active)", keywords: "automix crossfade transition blend", makeView: { [weak self] in
                self?.makeToggleRow(icon: "slider.horizontal.below.rectangle", title: "AutoMix (5s Equal-Power Crossfade)", subtitle: "Smooth cosine/sine dual-player blend between tracks", isOn: BridgePlayerEngine.shared.isAutoMixEnabled) { on in
                    BridgePlayerEngine.shared.isAutoMixEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "STREAMING & MIXING", title: "Auto-Suggest Next (Smart Radio)", subtitle: "Keep playing matching tracks automatically", keywords: "autosuggest radio smart next queue", makeView: { [weak self] in
                self?.makeToggleRow(icon: "sparkles", title: "Auto-Suggest Next (Smart Radio)", subtitle: "Keep playing matching tracks automatically", isOn: BridgePlayerEngine.shared.isAutoSuggestEnabled) { on in
                    BridgePlayerEngine.shared.isAutoSuggestEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "STREAMING & MIXING", title: "Focus Audio (App-Only Volume)", subtitle: "Adjust Mooziac volume independently of system audio", keywords: "focus volume app only mixer", makeView: { [weak self] in
                self?.makeToggleRow(icon: "headphones", title: "Focus Audio (App-Only Volume)", subtitle: "Adjust Mooziac volume independently of system audio", isOn: AppVolumeManager.shared.isAppVolumeOnly) { on in
                    AppVolumeManager.shared.isAppVolumeOnly = on
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "PLAYBACK BEHAVIOR", title: "Auto-Pause on Output Disconnect", subtitle: "Pause playback when headphones unplug or disconnect", keywords: "auto pause headphones bluetooth disconnect", makeView: { [weak self] in
                self?.makeToggleRow(icon: "beats.headphones", title: "Auto-Pause on Output Disconnect", subtitle: "Pause playback when headphones unplug or disconnect", isOn: AudioRouteMonitor.shared.isAutoPauseOnDisconnectEnabled) { on in
                    AudioRouteMonitor.shared.isAutoPauseOnDisconnectEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "PLAYBACK BEHAVIOR", title: "Prevent Wake Auto-Play", subtitle: "Stop playback from resuming automatically after Mac wake", keywords: "prevent wake autoplay sleep resume", makeView: { [weak self] in
                self?.makeToggleRow(icon: "moon.zzz", title: "Prevent Wake Auto-Play", subtitle: "Stop playback from resuming automatically after Mac wake", isOn: NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled) { on in
                    NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled = on
                    FloatingHUDWindowController.shared.showCustomTextOverlay(
                        text: on ? "✓ Prevent Wake Auto-Play: On" : "Prevent Wake Auto-Play: Off"
                    )
                } ?? NSView()
            }),
            SettingEntry(category: .audio, sectionTitle: "ENGINE", title: "Reload Player Engine", subtitle: "Reload the audio engine if playback stalls", keywords: "reload player engine restart refresh", makeView: { [weak self] in
                self?.makeActionRow(icon: "arrow.clockwise.circle", title: "Reload Player Engine…", subtitle: "Playback may pause briefly while reloading", actionTitle: "Reload") {
                    StatusItemManager.shared?.confirmReloadFromMenu()
                } ?? NSView()
            }),
        ]

        // 3. VIDEO & HERO MODE
        entries += [
            SettingEntry(category: .video, sectionTitle: "MUSIC HERO STAGE", title: "Video Quality Cap", subtitle: "Max resolution for music video playback in Hero mode", keywords: "hero video quality cap 1080 720 4k", makeView: { [weak self] in
                self?.makeVideoQualityRow() ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "MUSIC HERO STAGE", title: "Hero Mode Default", subtitle: "Open expanded player in Lyrics or Video mode", keywords: "hero mode default lyrics video stage", makeView: { [weak self] in
                self?.makeHeroModeRow() ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "MUSIC HERO STAGE", title: "Fullscreen Stage", subtitle: "Launch fullscreen Lyrics / Video stage now", keywords: "fullscreen stage lyrics video", makeView: { [weak self] in
                self?.makeActionRow(icon: "arrow.up.left.and.arrow.down.right", title: "Fullscreen (Lyrics / Video)", subtitle: "Toggle fullscreen immersive playback stage", actionTitle: "Open") {
                    HeroVideoOverlayView.shared.toggleFullscreen()
                } ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "YouTube Video Quality", subtitle: "Preferred resolution when watching inside YouTube Mode", keywords: "youtube video quality 4k 1440 1080 720", makeView: { [weak self] in
                self?.makeYouTubeQualityRow() ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "YouTube Playback Speed", subtitle: "Default playback speed for YouTube Mode", keywords: "youtube playback speed rate 1.25 1.5 2x", makeView: { [weak self] in
                self?.makeYouTubeSpeedRow() ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "Distraction-Free Mode", subtitle: "Hide clutter and recommendations in YouTube Mode", keywords: "youtube distraction free clean hide clutter", makeView: { [weak self] in
                self?.makeToggleRow(icon: "eye.slash", title: "Distraction-Free Mode", subtitle: "Hide clutter and sidebar distractions in YouTube Mode", isOn: YouTubeSettings.shared.isDistractionFreeEnabled) { on in
                    YouTubeSettings.shared.isDistractionFreeEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "Theater Mode by Default", subtitle: "Open YouTube videos in wide theater layout automatically", keywords: "youtube theater mode wide default", makeView: { [weak self] in
                self?.makeToggleRow(icon: "rectangle.expand.vertical", title: "Theater Mode by Default", subtitle: "Start YouTube videos in wide theater mode", isOn: YouTubeSettings.shared.isTheaterModeDefault) { on in
                    YouTubeSettings.shared.isTheaterModeDefault = on
                } ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "PiP Across Spaces", subtitle: "Keep Picture-in-Picture video visible across macOS Spaces", keywords: "youtube pip picture in picture spaces float", makeView: { [weak self] in
                self?.makeToggleRow(icon: "pip.enter", title: "Keep PiP Across Spaces", subtitle: "Keep Picture-in-Picture floating across all desktop Spaces", isOn: YouTubeSettings.shared.isPiPKeepAcrossSpaces) { on in
                    YouTubeSettings.shared.isPiPKeepAcrossSpaces = on
                } ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE MODE", title: "Native Glass YouTube Interface", subtitle: "Use Mooziac's native glass feed instead of classic youtube.com", keywords: "youtube native glass ui interface classic", makeView: { [weak self] in
                self?.makeToggleRow(icon: "sparkles", title: "Native Glass YouTube Interface", subtitle: "Use the themed native feed instead of the classic webpage", isOn: YouTubeSettings.shared.isNativeUIEnabled) { on in
                    YouTubeSettings.shared.isNativeUIEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .video, sectionTitle: "YOUTUBE TRACKPAD GESTURES", title: "YouTube Gesture Mappings", subtitle: "Active trackpad gesture actions inside YouTube Mode", keywords: "youtube trackpad gesture swipe scroll pinch", makeView: { [weak self] in
                let summary = GestureType.allCases
                    .map { "\($0.displayName): \(GestureMappingManager.shared.getYouTubeAction(for: $0).displayName)" }
                    .joined(separator: " · ")
                return self?.makeActionRow(icon: "hand.draw", title: "YouTube Gesture Mappings", subtitle: summary, actionTitle: "Customize…") {
                    self?.selectedSettingsCategory = .gestures
                    self?.reloadContent()
                } ?? NSView()
            }),
        ]

        // 4. LYRICS
        entries += [
            SettingEntry(category: .lyrics, sectionTitle: "LYRICS DISPLAY", title: "Menu Bar Centered Lyrics", subtitle: "Show the live synced lyric line in your menu bar", keywords: "menu bar centered lyrics overlay", makeView: { [weak self] in
                self?.makeToggleRow(icon: "text.bubble", title: "Menu Bar Centered Lyrics", subtitle: "Show the live synced lyric line in your menu bar", isOn: CenteredMenuBarLyricsWindowController.shared.isEnabled) { on in
                    CenteredMenuBarLyricsWindowController.shared.isEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .lyrics, sectionTitle: "LYRICS DISPLAY", title: "Fullscreen Video Single-Line Lyrics", subtitle: "Overlay a clean synced lyric line on fullscreen video", keywords: "fullscreen video single line lyrics", makeView: { [weak self] in
                self?.makeToggleRow(icon: "captions.bubble", title: "Fullscreen Video Single-Line Lyrics", subtitle: "Overlay a clean synced lyric line on fullscreen video", isOn: UserDefaults.standard.bool(forKey: "MooziacBridgeLab_FullscreenVideoLyrics")) { on in
                    UserDefaults.standard.set(on, forKey: "MooziacBridgeLab_FullscreenVideoLyrics")
                } ?? NSView()
            }),
        ]

        // 5. APPEARANCE & WINDOW
        entries += [
            SettingEntry(category: .appearance, sectionTitle: "THEME & GLASS", title: "Player Theme", subtitle: "Adaptive, OLED Dark, Pure Crystal Glass, or Watery", keywords: "theme appearance oled adaptive crystal glass watery", makeView: { [weak self] in
                self?.makeThemeRow() ?? NSView()
            }),
            SettingEntry(category: .appearance, sectionTitle: "WINDOW & STARTUP", title: "Pin Player on Top", subtitle: "Keep the floating miniplayer above other windows", keywords: "pin player on top floating", makeView: { [weak self] in
                self?.makeToggleRow(icon: "pin", title: "Pin Player on Top", subtitle: "Keep the floating miniplayer above other windows", isOn: sim?.isPinnedOnTop ?? false) { on in
                    StatusItemManager.shared?.setPinnedOnTop(on)
                } ?? NSView()
            }),
            SettingEntry(category: .appearance, sectionTitle: "WINDOW & STARTUP", title: "Launch at Login", subtitle: "Start Mooziac automatically when you log in", keywords: "launch at login startup boot", makeView: { [weak self] in
                self?.makeToggleRow(icon: "sunrise", title: "Launch at Login", subtitle: "Start Mooziac automatically when you log in", isOn: LaunchAtLoginManager.isEnabled) { on in
                    if let error = LaunchAtLoginManager.setEnabled(on) {
                        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Launch at Login failed: \(error)")
                    } else {
                        FloatingHUDWindowController.shared.showCustomTextOverlay(text: on ? "✓ Launch at Login: On" : "Launch at Login: Off")
                    }
                } ?? NSView()
            }),
            SettingEntry(category: .appearance, sectionTitle: "NOTIFICATIONS & DISCORD", title: "Up Next Alerts", subtitle: "Brief preview of the upcoming song near the menu bar", keywords: "up next alerts notifications", makeView: { [weak self] in
                self?.makeToggleRow(icon: "bell", title: "Up Next Alerts", subtitle: "Brief preview of the upcoming song near the menu bar", isOn: UpNextAlertManager.shared.isEnabled) { on in
                    UpNextAlertManager.shared.isEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .appearance, sectionTitle: "NOTIFICATIONS & DISCORD", title: "Hide Mooziac Branding (Discord)", subtitle: "Hide the Mooziac label in Discord Rich Presence", keywords: "hide mooziac branding discord rich presence rpc", makeView: { [weak self] in
                self?.makeToggleRow(icon: "eye.slash", title: "Hide Mooziac Branding (Discord)", subtitle: "Hide the Mooziac label in Discord Rich Presence", isOn: DiscordRPCManager.shared.isBrandingHidden) { on in
                    DiscordRPCManager.shared.isBrandingHidden = on
                    FloatingHUDWindowController.shared.showCustomTextOverlay(
                        text: on ? "✓ Mooziac Branding: Hidden" : "Mooziac Branding: Visible"
                    )
                } ?? NSView()
            }),
        ]

        // 6. PRIVACY & BLOCKING
        entries += [
            SettingEntry(category: .privacy, sectionTitle: "BLOCKING", title: "Ad Blocker", subtitle: "Block ads in embedded YouTube Music & YouTube Mode", keywords: "ad blocker ads privacy", makeView: { [weak self] in
                self?.makeToggleRow(icon: "hand.raised", title: "Ad Blocker", subtitle: "Block ads in embedded YouTube Music & YouTube Mode", isOn: YouTubeSettings.shared.isAdBlockEnabled) { on in
                    YouTubeSettings.shared.isAdBlockEnabled = on
                    if #available(macOS 15.4, *) {
                        Task { @MainActor in
                            await WebExtensionManager.shared.setAdBlockExtensionsEnabled(on)
                        }
                    }
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: on ? "✓ Ad Blocker: Enabled" : "Ad Blocker: Disabled")
                } ?? NSView()
            }),
            SettingEntry(category: .privacy, sectionTitle: "BLOCKING", title: "SponsorBlock (Auto-Skip)", subtitle: "Automatically skip sponsor segments in YouTube videos", keywords: "sponsorblock skip sponsors youtube", makeView: { [weak self] in
                self?.makeToggleRow(icon: "forward.end", title: "SponsorBlock (Auto-Skip)", subtitle: "Automatically skip sponsor segments in YouTube videos", isOn: YouTubeSettings.shared.isSponsorBlockEnabled) { on in
                    YouTubeSettings.shared.isSponsorBlockEnabled = on
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: on ? "✓ SponsorBlock: Enabled" : "SponsorBlock: Disabled")
                } ?? NSView()
            }),
            SettingEntry(category: .privacy, sectionTitle: "ADDONS & EXTENSIONS", title: "Install Addon Folder", subtitle: "Load an unpacked WebExtension addon (Manifest V3) into YouTube Mode", keywords: "addon extension plugin install ublock", makeView: { [weak self] in
                self?.makeActionRow(icon: "puzzlepiece.extension", title: "Install Addon / Extension…", subtitle: "Choose an unpacked WebExtension folder (manifest.json)", actionTitle: "Install…") {
                    self?.onInstallAddonClicked()
                } ?? NSView()
            }),
        ]

        // Dynamically list installed addons/extensions with enable/disable toggle & remove option
        if #available(macOS 15.4, *) {
            for ext in WebExtensionManager.shared.installedExtensions {
                entries.append(SettingEntry(
                    category: .privacy,
                    sectionTitle: "ADDONS & EXTENSIONS",
                    title: ext.name,
                    subtitle: "v\(ext.version) · \(ext.id == "ublock-origin-lite" ? "Built-in" : "Installed addon")",
                    keywords: "addon extension \(ext.name.lowercased())",
                    makeView: { [weak self] in
                        self?.makeAddonRow(ext: ext) ?? NSView()
                    }
                ))
            }
        }

        // 7. SHORTCUTS, CONNECT & CAST
        entries += [
            SettingEntry(category: .shortcuts, sectionTitle: "KEYBOARD SHORTCUTS", title: "Global Shortcuts", subtitle: "Control Mooziac from anywhere on macOS", keywords: "global shortcuts hotkeys keyboard", makeView: { [weak self] in
                self?.makeToggleRow(icon: "command", title: "Global Shortcuts", subtitle: "Control Mooziac from anywhere on macOS", isOn: GlobalHotKeyManager.shared.isEnabled) { on in
                    GlobalHotKeyManager.shared.isEnabled = on
                    FloatingHUDWindowController.shared.showCustomTextOverlay(
                        text: on ? "✓ Global Shortcuts: Enabled" : "Global Shortcuts: Disabled"
                    )
                } ?? NSView()
            }),
            SettingEntry(category: .shortcuts, sectionTitle: "KEYBOARD SHORTCUTS", title: "Customize Shortcuts", subtitle: "Remap media, lyrics & player keyboard shortcuts", keywords: "customize shortcuts keybindings", makeView: { [weak self] in
                self?.makeActionRow(icon: "keyboard", title: "Customize Shortcuts…", subtitle: "Open the keyboard shortcuts editor", actionTitle: "Open") {
                    StatusItemManager.shared?.openKeyboardShortcutsWindow()
                } ?? NSView()
            }),
            SettingEntry(category: .shortcuts, sectionTitle: "DEVICES & CAST", title: "Remote Control (Connect)", subtitle: "Control Mooziac from your phone over local Wi-Fi", keywords: "remote control connect phone local", makeView: { [weak self] in
                self?.makeActionRow(icon: "hifispeaker.2", title: "Remote Control (Connect)…", subtitle: "Pair mobile devices with Mooziac Connect", actionTitle: "Open") {
                    StatusItemManager.shared?.openConnectWindow()
                } ?? NSView()
            }),
            SettingEntry(category: .shortcuts, sectionTitle: "DEVICES & CAST", title: "Cast to Device", subtitle: "Stream playback to compatible speakers or TVs", keywords: "cast device tv speaker airplay", makeView: { [weak self] in
                self?.makeActionRow(icon: "tv", title: "Cast to Device…", subtitle: "Choose an external cast target", actionTitle: "Open") {
                    StatusItemManager.shared?.openCastWindow()
                } ?? NSView()
            }),
        ]

        // 8. TRACKPAD GESTURES
        entries += [
            SettingEntry(category: .gestures, sectionTitle: "GESTURE CONTROLS", title: "Trackpad Gestures (Master)", subtitle: "Enable edge volume swipes and corner taps", keywords: "trackpad gestures master edge corner", makeView: { [weak self] in
                self?.makeToggleRow(icon: "hand.draw", title: "Trackpad Gestures (Master)", subtitle: "Enable edge volume swipes and corner taps", isOn: EdgeVolumeEngine.shared.isEnabled) { [weak self] on in
                    EdgeVolumeEngine.shared.isEnabled = on
                    self?.reloadContent(preserveScroll: true)
                } ?? NSView()
            }),
            SettingEntry(category: .gestures, sectionTitle: "GESTURE CONTROLS", title: "Right Edge Volume Swipe", subtitle: "Slide along the right trackpad edge to adjust volume", keywords: "right edge volume swipe trackpad", makeView: { [weak self] in
                self?.makeToggleRow(icon: "speaker.wave.2", title: "Right Edge Volume Swipe", subtitle: "Slide along the right trackpad edge to adjust volume", isOn: EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled) { on in
                    EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .gestures, sectionTitle: "GESTURE CONTROLS", title: "Bottom-Right Corner Taps", subtitle: "Tap the bottom-right corner for quick playback actions", keywords: "bottom right corner taps", makeView: { [weak self] in
                self?.makeToggleRow(icon: "hand.tap", title: "Bottom-Right Corner Taps", subtitle: "Tap the bottom-right corner for quick playback actions", isOn: EdgeVolumeEngine.shared.isRightCornerTapsEnabled) { on in
                    EdgeVolumeEngine.shared.isRightCornerTapsEnabled = on
                } ?? NSView()
            }),
            SettingEntry(category: .gestures, sectionTitle: "GESTURE CONTROLS", title: "Bottom-Left Corner Taps", subtitle: "Tap the bottom-left corner for quick playback actions", keywords: "bottom left corner taps", makeView: { [weak self] in
                self?.makeToggleRow(icon: "hand.tap.fill", title: "Bottom-Left Corner Taps", subtitle: "Tap the bottom-left corner for quick playback actions", isOn: EdgeVolumeEngine.shared.isLeftCornerTapsEnabled) { on in
                    EdgeVolumeEngine.shared.isLeftCornerTapsEnabled = on
                } ?? NSView()
            }),
        ]

        entries += addonEntries()
        entries += streamCacheEntries()

        for gesture in GestureType.allCases {
            entries.append(
                SettingEntry(category: .gestures, sectionTitle: "CUSTOM GESTURE MAPPINGS", title: gesture.displayName, subtitle: "Assign an action for \(gesture.displayName.lowercased())", keywords: "gesture mapping \(gesture.displayName.lowercased())", makeView: { [weak self] in
                    self?.makeGestureMappingRow(for: gesture) ?? NSView()
                })
            )
        }
        entries.append(
            SettingEntry(category: .gestures, sectionTitle: "TUTORIAL", title: "Show Gesture Tutorial", subtitle: "Interactive visual guide for trackpad gestures", keywords: "gesture tutorial help guide", makeView: { [weak self] in
                self?.makeActionRow(icon: "sparkles.rectangle.stack", title: "Show Gesture Tutorial", subtitle: "Launch the interactive gesture walkthrough", actionTitle: "Launch") {
                    StatusItemManager.shared?.showGestureTutorialFromMenu()
                } ?? NSView()
            })
        )

        // 9. LIBRARY & DOWNLOADS
        let locTitle = StatusItemManager.shared?.currentDownloadLocationTitle() ?? LocalLibraryManager.shared.musicFolderURL.path
        entries += [
            SettingEntry(category: .library, sectionTitle: "DOWNLOAD LOCATION", title: "Current Folder", subtitle: locTitle, keywords: "download location folder path", makeView: { [weak self] in
                self?.makeActionRow(icon: "folder", title: "Download Location", subtitle: locTitle, actionTitle: "Change…") { [weak self] in
                    StatusItemManager.shared?.selectDownloadLocationFromMenu()
                    self?.reloadContent(preserveScroll: true)
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "DOWNLOAD LOCATION", title: "Reset to Default Location", subtitle: "Restore Mooziac's default Music folder", keywords: "reset default download location", makeView: { [weak self] in
                self?.makeActionRow(icon: "arrow.uturn.backward", title: "Reset to Default Location", subtitle: "Points back to \(LocalLibraryManager.shared.defaultMusicFolderURL.lastPathComponent)", actionTitle: "Reset") { [weak self] in
                    StatusItemManager.shared?.resetDownloadLocationFromMenu()
                    self?.reloadContent(preserveScroll: true)
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "IMPORT", title: "Import Audio Files to Location", subtitle: "Copy local MP3, M4A, FLAC or WAV files into Downloads", keywords: "import audio files mp3 flac local", makeView: { [weak self] in
                self?.makeActionRow(icon: "square.and.arrow.down", title: "Import Audio Files to Location…", subtitle: "Add local audio files to your offline library", actionTitle: "Import…") {
                    StatusItemManager.shared?.importAudioFilesFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "IMPORT", title: "Add Local Songs Folder as Playlist", subtitle: "Turn a local music folder straight into a playlist", keywords: "add local folder playlist", makeView: { [weak self] in
                self?.makeActionRow(icon: "folder.badge.plus", title: "Add Local Songs Folder as Playlist…", subtitle: "Scan a folder and create a Mooziac playlist", actionTitle: "Choose…") {
                    StatusItemManager.shared?.addLocalFolderPlaylistFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "IMPORT", title: "Import Playlist File (.m3u8, .json)", subtitle: "Load an exported playlist file from disk", keywords: "import playlist file m3u8 m3u json", makeView: { [weak self] in
                self?.makeActionRow(icon: "doc.badge.plus", title: "Import Playlist File… (.m3u8, .json)", subtitle: "Create a playlist from a local playlist file", actionTitle: "Import…") {
                    StatusItemManager.shared?.importPlaylistFileFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "IMPORT", title: "Import Playlist from Link", subtitle: "YouTube Music, YouTube, or SoundCloud playlist URL", keywords: "import playlist link url youtube soundcloud", makeView: { [weak self] in
                self?.makeActionRow(icon: "link", title: "Import Playlist from Link…", subtitle: "Paste a YouTube Music or SoundCloud playlist URL", actionTitle: "Paste…") {
                    StatusItemManager.shared?.importPlaylistFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .library, sectionTitle: "HISTORY", title: "Clear Listening History", subtitle: "Remove recently played items permanently", keywords: "clear listening history reset delete", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "trash", title: "Clear Listening History", subtitle: "Cannot be undone", actionTitle: "Clear", actionTint: NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0)) {
                    StatusItemManager.shared?.clearListeningHistoryFromMenu()
                }
            }),
        ]

        // 10. UPDATES, SUPPORT & DIAGNOSTICS
        entries += [
            SettingEntry(category: .updates, sectionTitle: "UPDATES & HELP", title: "Check for Updates", subtitle: "Check if a newer build of Mooziac is available", keywords: "updates version check", makeView: { [weak self] in
                self?.makeActionRow(icon: "arrow.down.app", title: "Check for Updates…", subtitle: "Manually check for the latest Mooziac release", actionTitle: "Check") {
                    StatusItemManager.shared?.checkForUpdatesFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .updates, sectionTitle: "UPDATES & HELP", title: "Help & Support", subtitle: "Open the Mooziac support guide in your browser", keywords: "help support docs faq", makeView: { [weak self] in
                self?.makeActionRow(icon: "questionmark.circle", title: "Help & Support", subtitle: "mooziac.pages.dev/support.html", actionTitle: "Open") {
                    StatusItemManager.shared?.openSupportFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .updates, sectionTitle: "UPDATES & HELP", title: "Join Discord", subtitle: "Community updates, bug reports & feedback", keywords: "discord community chat join", makeView: { [weak self] in
                self?.makeActionRow(icon: "bubble.left.and.bubble.right", title: "Join Discord", subtitle: "Chat with the Mooziac community", actionTitle: "Join") {
                    StatusItemManager.shared?.openDiscordFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .updates, sectionTitle: "APPS & DIAGNOSTICS", title: "Open YTMusic", subtitle: "Jump to the YouTube Music web browser inside Mooziac", keywords: "open ytmusic browser", makeView: { [weak self] in
                self?.makeActionRow(icon: "music.note", title: "Open YTMusic", subtitle: "Show the embedded YouTube Music interface", actionTitle: "Open") {
                    StatusItemManager.shared?.openMusicFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .updates, sectionTitle: "APPS & DIAGNOSTICS", title: "Open YouTube", subtitle: "Switch to YouTube Video Mode", keywords: "open youtube video mode", makeView: { [weak self] in
                self?.makeActionRow(icon: "play.rectangle.fill", title: "Open YouTube", subtitle: "Launch Mooziac YouTube video window", actionTitle: "Open") {
                    StatusItemManager.shared?.openYouTubeFromMenu()
                } ?? NSView()
            }),
            SettingEntry(category: .updates, sectionTitle: "APP", title: "Quit Mooziac", subtitle: "Stop playback and close Mooziac completely", keywords: "quit exit close app", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "power", title: "Quit Mooziac", subtitle: "Closes the menu bar app cleanly", actionTitle: "Quit", actionTint: NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0)) {
                    StatusItemManager.shared?.quitFromMenu()
                }
            }),
        ]

        // 11. LASTWAVE-PARITY ENHANCEMENTS (Strictly inside Liquid Glass Settings Hub)
        entries += [
            SettingEntry(category: .audio, sectionTitle: "AUTOEQ HEADPHONES", title: "AutoEQ Headphone Preset", subtitle: "Reference, AirPods Pro 2, Sony XM4/XM5, Vocal Clarity & Late Night", keywords: "autoeq headphone preset eq harman airpods sony vocal", makeView: { [weak self] in
                guard let self else { return NSView() }
                let savedId = UserDefaults.standard.string(forKey: "mooziac.autoeq.preset") ?? "flat"
                let current = AutoEqPreset.builtIn.first { $0.id == savedId } ?? AutoEqPreset.builtIn[0]
                return self.makeActionRow(icon: "headphones", title: "AutoEQ Preset", subtitle: "Current: \(current.name)", actionTitle: "Choose…") { [weak self] in
                    let alert = NSAlert()
                    alert.messageText = "AutoEQ Headphone Preset"
                    alert.informativeText = "Applies a 10-band correction curve directly to EqualizerEngine."
                    for p in AutoEqPreset.builtIn { alert.addButton(withTitle: p.name) }
                    alert.addButton(withTitle: "Cancel")
                    let resp = alert.runModal()
                    let idx = resp.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                    if idx >= 0 && idx < AutoEqPreset.builtIn.count {
                        let chosen = AutoEqPreset.builtIn[idx]
                        UserDefaults.standard.set(chosen.id, forKey: "mooziac.autoeq.preset")
                        for (band, gain) in chosen.gainsDb10Band.enumerated() {
                            EqualizerEngine.shared.setBand(band, gainDB: gain, notify: band == chosen.gainsDb10Band.count - 1)
                        }
                        self?.reloadContent()
                    }
                }
            }),
            SettingEntry(category: .lyrics, sectionTitle: "LIVE LYRICS", title: "Romanize Non-Latin Lyrics", subtitle: "Offline transliteration for Hindi, Japanese, Korean & Cyrillic", keywords: "romanize transliterate lyrics hindi japanese korean offline", makeView: { [weak self] in
                guard let self else { return NSView() }
                let isOn = UserDefaults.standard.bool(forKey: "mooziac.lyrics.romanize")
                return self.makeToggleRow(icon: "character.book.closed", title: "Romanize Non-Latin Lyrics", subtitle: "Uses built-in offline CoreFoundation transliteration", isOn: isOn) { on in
                    UserDefaults.standard.set(on, forKey: "mooziac.lyrics.romanize")
                }
            }),
            SettingEntry(category: .library, sectionTitle: "IMPORT", title: "Import Apple Music Playlist", subtitle: "Fetch a public music.apple.com playlist via plain HTTP", keywords: "apple music playlist import url", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "music.note.list", title: "Import Apple Music Playlist…", subtitle: "Paste a public music.apple.com/playlist/ link", actionTitle: "Import…") {
                    let alert = NSAlert()
                    alert.messageText = "Import Apple Music Playlist"
                    alert.informativeText = "Paste a public Apple Music playlist URL:"
                    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
                    field.placeholderString = "https://music.apple.com/..."
                    alert.accessoryView = field
                    alert.addButton(withTitle: "Import")
                    alert.addButton(withTitle: "Cancel")
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    let raw = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        if let imported = try? await AppleMusicPlaylistImporter.fetchPlaylist(urlString: raw) {
                            await MainActor.run {
                                let info = NSAlert()
                                info.messageText = "Imported \"\(imported.title)\""
                                info.informativeText = "Parsed \(imported.tracks.count) tracks via HTTP JSON-LD."
                                info.runModal()
                            }
                        }
                    }
                }
            }),
            SettingEntry(category: .library, sectionTitle: "BACKUP & RESTORE", title: "Export Settings Backup (JSON)", subtitle: "Save non-secret preferences & excluded songs to a JSON file", keywords: "backup export json settings excluded", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "square.and.arrow.up", title: "Export Settings Backup", subtitle: "Skips cookies, tokens & auth secrets", actionTitle: "Export…") {
                    guard let data = try? SettingsBackupManager.exportJSON() else { return }
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "mooziac-settings-backup.json"
                    panel.allowedContentTypes = [.json]
                    if panel.runModal() == .OK, let url = panel.url {
                        try? data.write(to: url, options: .atomic)
                    }
                }
            }),
            SettingEntry(category: .library, sectionTitle: "BACKUP & RESTORE", title: "Import Settings Backup (JSON)", subtitle: "Restore preferences & excluded songs from a backup file", keywords: "backup restore import json settings", makeView: { [weak self] in
                guard let self else { return NSView() }
                return self.makeActionRow(icon: "square.and.arrow.down", title: "Import Settings Backup", subtitle: "Only restores safe non-secret preferences", actionTitle: "Import…") { [weak self] in
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
                        try? SettingsBackupManager.importJSON(data)
                        self?.reloadContent()
                    }
                }
            }),
        ]

        return entries
    }

    private func buildSettingsHub() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = allSettingEntries()

        // Search across ALL settings & categories instantly
        if !q.isEmpty {
            let matches = all.filter { entry in
                entry.title.lowercased().contains(q)
                    || entry.subtitle.lowercased().contains(q)
                    || entry.keywords.contains(q)
                    || entry.sectionTitle.lowercased().contains(q)
                    || entry.category.title.lowercased().contains(q)
            }
            if matches.isEmpty {
                addFullWidth(makeEmptyCard(icon: "magnifyingglass", title: "No matching settings", subtitle: "Try searching \"saavn\", \"gesture\", \"ad block\", \"discord\", \"sync\", or \"theme\"."))
                return
            }
            renderGroupedEntries(matches)
            return
        }

        // Inside a selected category -> Android-style grouped 18pt cards with inset dividers
        if let cat = selectedSettingsCategory {
            let catEntries = all.filter { $0.category == cat }
            renderGroupedEntries(catEntries)
            return
        }

        // Root Settings Hub: sleek Apple System Settings grouped list (zero bulky pill-tubes!)
        addFullWidth(makeAccountHeroCard())

        let groups: [(title: String, cats: [SettingsCategory])] = [
            ("PLAYBACK & APPEARANCE", [.audio, .video, .lyrics, .appearance]),
            ("CONTROLS & PRIVACY", [.privacy, .shortcuts, .gestures]),
            ("ACCOUNT & SYSTEM", [.account, .library, .updates]),
        ]

        for group in groups {
            let rows: [NSView] = group.cats.map { cat in
                SettingsCategoryCard(
                    symbol: cat.symbol,
                    title: cat.title,
                    subtitle: cat.subtitle,
                    countText: "",
                    palette: palette,
                    accentOverride: cat.tintColor
                ) { [weak self] in
                    guard let self else { return }
                    self.selectedSettingsCategory = cat
                    self.reloadContent()
                }
            }
            addFullWidth(makeGroupedSection(title: group.title, rows: rows))
        }
    }

    private func renderGroupedEntries(_ entries: [SettingEntry]) {
        var order: [String] = []
        var buckets: [String: [SettingEntry]] = [:]
        for e in entries {
            if buckets[e.sectionTitle] == nil {
                order.append(e.sectionTitle)
                buckets[e.sectionTitle] = []
            }
            buckets[e.sectionTitle]?.append(e)
        }
        for key in order {
            guard let items = buckets[key] else { continue }
            addFullWidth(makeGroupedSection(title: key, rows: items.map { $0.makeView() }))
        }
    }

    private func makeAccountHeroCard() -> NSView {
        let signedIn = LikedSongsManager.shared.isSignedIn
        let identity = AccountSessionManager.shared.displayIdentity ?? (signedIn ? "Signed In" : "Not Signed In")

        let card = makeAppleSurfaceCard(cornerRadius: 12)
        card.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let host = card

        let avatar = NSImageView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.image = NSImage(systemSymbolName: signedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle.fill", accessibilityDescription: "Account")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 34, weight: .regular))
        avatar.contentTintColor = signedIn ? NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.50, alpha: 1.0) : palette.textSecondary
        host.addSubview(avatar)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: signedIn ? identity : "Sign in to Google")
        title.font = NSFont.systemFont(ofSize: 15.5, weight: .bold)
        title.textColor = palette.textPrimary

        let sub = NSTextField(labelWithString: signedIn ? "Shared Google session active across YouTube Music & YouTube Mode" : "One sign-in unlocks synced playlists, liked songs & personalized Explore")
        sub.font = NSFont.systemFont(ofSize: 11.6, weight: .regular)
        sub.textColor = palette.textSecondary
        sub.lineBreakMode = .byTruncatingTail

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(sub)
        host.addSubview(stack)

        let btnStack = NSStackView()
        btnStack.orientation = .horizontal
        btnStack.spacing = 8
        btnStack.translatesAutoresizingMaskIntoConstraints = false

        if signedIn {
            let syncBtn = ActionPillButton(title: "Sync", symbol: "arrow.triangle.2.circlepath", filled: false)
            syncBtn.applyPalette(palette)
            syncBtn.onTap = { StatusItemManager.shared?.syncNowFromMenu() }
            btnStack.addArrangedSubview(syncBtn)

            let signOutBtn = ActionPillButton(title: "Sign Out", symbol: "rectangle.portrait.and.arrow.right", filled: false, customTint: NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.38, alpha: 1.0))
            signOutBtn.applyPalette(palette)
            signOutBtn.onTap = { StatusItemManager.shared?.confirmResetLoginFromMenu() }
            btnStack.addArrangedSubview(signOutBtn)
        } else {
            let signInBtn = ActionPillButton(title: "Sign In", symbol: "person.badge.plus", filled: true)
            signInBtn.applyPalette(palette)
            signInBtn.onTap = { [weak self] in self?.presentInWindowSignIn() }
            btnStack.addArrangedSubview(signInBtn)
        }
        host.addSubview(btnStack)

        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 18),
            avatar.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),

            stack.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: btnStack.leadingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: host.centerYAnchor),

            btnStack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
            btnStack.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        return card
    }

    // MARK: - Section & Row Helpers

    private func makeSectionHeader(_ text: String, trailingText: String? = nil, onTrailingTap: (() -> Void)? = nil) -> NSView {
        let wrap = NSView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let lbl = NSTextField(labelWithString: text)
        lbl.font = NSFont.systemFont(ofSize: 10.6, weight: .bold)
        lbl.textColor = palette.textTertiary
        lbl.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(lbl)

        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 6),
            lbl.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
        ])

        if let trailingText {
            if let onTrailingTap {
                let btn = TextActionButton(title: trailingText, tint: palette.accent, onTap: onTrailingTap)
                btn.translatesAutoresizingMaskIntoConstraints = false
                wrap.addSubview(btn)
                NSLayoutConstraint.activate([
                    btn.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -6),
                    btn.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
                ])
            } else {
                let t = NSTextField(labelWithString: trailingText)
                t.font = NSFont.monospacedDigitSystemFont(ofSize: 10.4, weight: .semibold)
                t.textColor = palette.textTertiary
                t.translatesAutoresizingMaskIntoConstraints = false
                wrap.addSubview(t)
                NSLayoutConstraint.activate([
                    t.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -6),
                    t.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
                ])
            }
        }
        return wrap
    }

    /// Sleek flat translucent Apple System Settings surface (`cornerRadius: 12`, subtle 0.5pt rim, zero nested glass lag).
    private func makeAppleSurfaceCard(cornerRadius: CGFloat = 12) -> NSView {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = cornerRadius
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.layer?.backgroundColor = (palette.isLight
            ? NSColor.black.withAlphaComponent(0.035)
            : NSColor.white.withAlphaComponent(0.055)).cgColor
        card.layer?.borderWidth = 0.5
        card.layer?.borderColor = (palette.isLight
            ? NSColor.black.withAlphaComponent(0.09)
            : NSColor.white.withAlphaComponent(0.10)).cgColor
        return card
    }

    private func makeGroupedSection(title: String, rows: [NSView]) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 6
        container.translatesAutoresizingMaskIntoConstraints = false

        let header = makeSectionHeader(title)
        container.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        let card = makeAppleSurfaceCard(cornerRadius: 12)
        let host = card

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)

        for (index, row) in rows.enumerated() {
            if index > 0 {
                let divWrap = NSView()
                divWrap.translatesAutoresizingMaskIntoConstraints = false
                let line = NSView()
                line.translatesAutoresizingMaskIntoConstraints = false
                line.wantsLayer = true
                line.layer?.backgroundColor = palette.divider.cgColor
                divWrap.addSubview(line)
                NSLayoutConstraint.activate([
                    divWrap.heightAnchor.constraint(equalToConstant: 0.5),
                    line.leadingAnchor.constraint(equalTo: divWrap.leadingAnchor, constant: 54),
                    line.trailingAnchor.constraint(equalTo: divWrap.trailingAnchor, constant: -14),
                    line.topAnchor.constraint(equalTo: divWrap.topAnchor),
                    line.bottomAnchor.constraint(equalTo: divWrap.bottomAnchor),
                ])
                stack.addArrangedSubview(divWrap)
                divWrap.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: host.topAnchor),
            stack.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])

        container.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        return container
    }

    private func makeRowBase(icon: String, title: String, subtitle: String?, trailingView: NSView, minHeight: CGFloat = 50) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight).isActive = true

        let iconBox = NSView()
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 6
        iconBox.layer?.backgroundColor = (palette.isLight
            ? NSColor.black.withAlphaComponent(0.06)
            : NSColor.white.withAlphaComponent(0.09)).cgColor
        row.addSubview(iconBox)

        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold))
        iv.contentTintColor = palette.textPrimary.withAlphaComponent(0.86)
        iconBox.addSubview(iv)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.5
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 13.0, weight: .medium)
        titleLbl.textColor = palette.textPrimary
        titleLbl.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(titleLbl)

        if let subtitle, !subtitle.isEmpty {
            let subLbl = NSTextField(labelWithString: subtitle)
            subLbl.font = NSFont.systemFont(ofSize: 11.2, weight: .regular)
            subLbl.textColor = palette.textSecondary
            subLbl.lineBreakMode = .byTruncatingTail
            textStack.addArrangedSubview(subLbl)
        }
        row.addSubview(textStack)

        trailingView.translatesAutoresizingMaskIntoConstraints = false
        trailingView.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingView.setContentHuggingPriority(.required, for: .horizontal)
        row.addSubview(trailingView)

        NSLayoutConstraint.activate([
            iconBox.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            iconBox.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 26),
            iconBox.heightAnchor.constraint(equalToConstant: 26),

            iv.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingView.leadingAnchor, constant: -14),
            textStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -8),

            trailingView.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            trailingView.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func makeToggleRow(icon: String, title: String, subtitle: String?, isOn: Bool, onChange: @escaping (Bool) -> Void) -> NSView {
        let toggle = AndroidStyleSwitch(isOn: isOn, palette: palette, onToggle: onChange)
        NSLayoutConstraint.activate([
            toggle.widthAnchor.constraint(equalToConstant: 38),
            toggle.heightAnchor.constraint(equalToConstant: 22),
        ])
        return makeRowBase(icon: icon, title: title, subtitle: subtitle, trailingView: toggle)
    }

    private func makeActionRow(icon: String, title: String, subtitle: String?, actionTitle: String, actionTint: NSColor? = nil, onTap: @escaping () -> Void) -> NSView {
        let btn = TextActionButton(title: actionTitle, tint: actionTint ?? palette.accent, onTap: onTap)
        return makeRowBase(icon: icon, title: title, subtitle: subtitle, trailingView: btn)
    }

    private func makeVideoQualityRow() -> NSView {
        let pop = NSPopUpButton(frame: .zero, pullsDown: false)
        pop.controlSize = .regular
        let cases = InnerTubeStreamProvider.HeroVideoQuality.allCases
        for q in cases { pop.addItem(withTitle: q.displayName) }
        if let idx = cases.firstIndex(of: InnerTubeStreamProvider.HeroVideoQuality.current) { pop.selectItem(at: idx) }
        pop.target = self
        pop.action = #selector(onQualityChanged(_:))
        pop.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return makeRowBase(icon: "film", title: "Video Quality Cap", subtitle: "Max resolution for music video playback in Hero mode", trailingView: pop)
    }

    @objc private func onQualityChanged(_ sender: NSPopUpButton) {
        let cases = InnerTubeStreamProvider.HeroVideoQuality.allCases
        if cases.indices.contains(sender.indexOfSelectedItem) {
            InnerTubeStreamProvider.HeroVideoQuality.current = cases[sender.indexOfSelectedItem]
            HeroVideoOverlayView.shared.reloadForQualityChange()
        }
    }

    private func makeYouTubeQualityRow() -> NSView {
        let pop = NSPopUpButton(frame: .zero, pullsDown: false)
        pop.controlSize = .regular
        let cases: [VideoQuality] = [.auto, .uhd2160, .qhd1440, .fhd1080, .hd720]
        for q in cases { pop.addItem(withTitle: q.displayName) }
        let cur = VideoPlayerCoordinator.shared.currentState.currentQuality
        if let idx = cases.firstIndex(of: cur) { pop.selectItem(at: idx) }
        pop.target = self
        pop.action = #selector(onYTQualityChanged(_:))
        pop.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return makeRowBase(icon: "tv", title: "YouTube Video Quality", subtitle: "Preferred resolution when watching inside YouTube Mode", trailingView: pop)
    }

    @objc private func onYTQualityChanged(_ sender: NSPopUpButton) {
        let cases: [VideoQuality] = [.auto, .uhd2160, .qhd1440, .fhd1080, .hd720]
        if cases.indices.contains(sender.indexOfSelectedItem) {
            let q = cases[sender.indexOfSelectedItem]
            VideoPlayerCoordinator.shared.setQuality(q)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Quality: \(q.displayName)")
        }
    }

    private func makeYouTubeSpeedRow() -> NSView {
        let speeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let pop = NSPopUpButton(frame: .zero, pullsDown: false)
        pop.controlSize = .regular
        for sp in speeds {
            pop.addItem(withTitle: sp == 1.0 ? "1.0× (Normal)" : String(format: "%.2f×", sp))
        }
        let cur = VideoPlayerCoordinator.shared.currentState.playbackRate
        if let idx = speeds.firstIndex(where: { abs($0 - cur) < 0.05 }) { pop.selectItem(at: idx) }
        pop.target = self
        pop.action = #selector(onYTSpeedChanged(_:))
        pop.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return makeRowBase(icon: "speedometer", title: "YouTube Playback Speed", subtitle: "Default playback speed for YouTube Mode", trailingView: pop)
    }

    @objc private func onYTSpeedChanged(_ sender: NSPopUpButton) {
        let speeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        if speeds.indices.contains(sender.indexOfSelectedItem) {
            let sp = speeds[sender.indexOfSelectedItem]
            VideoPlayerCoordinator.shared.setPlaybackSpeed(sp)
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: String(format: "Speed: %.2f×", sp))
        }
    }

    private func makeHeroModeRow() -> NSView {
        let seg = NSSegmentedControl(labels: ["Lyrics", "Video"], trackingMode: .selectOne, target: self, action: #selector(onHeroModeChanged(_:)))
        seg.controlSize = .regular
        seg.selectedSegment = HeroVideoOverlayView.HeroStageMode.current == .video ? 1 : 0
        seg.widthAnchor.constraint(equalToConstant: 136).isActive = true
        return makeRowBase(icon: "sparkles.tv", title: "Hero Mode Default", subtitle: "Open expanded player in Lyrics or Video mode", trailingView: seg)
    }

    @objc private func onHeroModeChanged(_ sender: NSSegmentedControl) {
        let mode: HeroVideoOverlayView.HeroStageMode = sender.selectedSegment == 1 ? .video : .song
        HeroVideoOverlayView.HeroStageMode.current = mode
        if HeroVideoOverlayView.shared.isFullscreen {
            HeroVideoOverlayView.shared.setFullscreenLyricsMode(mode == .song)
        }
        StatusItemManager.shared?.mainViewController.dynamicIslandPlayer.updateVisualStageContent(state: NowPlayingManager.shared.currentState)
    }

    private func makeThemeRow() -> NSView {
        let pop = NSPopUpButton(frame: .zero, pullsDown: false)
        pop.controlSize = .regular
        let all = PlayerDesign.allCases
        for d in all { pop.addItem(withTitle: d.rawValue) }
        if let idx = all.firstIndex(of: PlayerDesign.current) { pop.selectItem(at: idx) }
        pop.target = self
        pop.action = #selector(onThemeChanged(_:))
        pop.widthAnchor.constraint(equalToConstant: 196).isActive = true
        return makeRowBase(icon: "paintbrush", title: "Player Theme", subtitle: "Adaptive, OLED Dark, Pure Crystal Glass, or Watery", trailingView: pop)
    }

    @objc private func onThemeChanged(_ sender: NSPopUpButton) {
        let all = PlayerDesign.allCases
        if all.indices.contains(sender.indexOfSelectedItem) {
            PlayerDesign.current = all[sender.indexOfSelectedItem]
        }
    }

    private func makeGestureMappingRow(for gesture: GestureType) -> NSView {
        let pop = NSPopUpButton(frame: .zero, pullsDown: false)
        pop.controlSize = .regular
        let actions = GestureAction.allCases
        for a in actions { pop.addItem(withTitle: a.displayName) }
        let current = GestureMappingManager.shared.getAction(for: gesture)
        if let idx = actions.firstIndex(of: current) { pop.selectItem(at: idx) }
        pop.identifier = NSUserInterfaceItemIdentifier(gesture.rawValue)
        pop.target = self
        pop.action = #selector(onGestureMappingChanged(_:))
        pop.widthAnchor.constraint(equalToConstant: 175).isActive = true
        return makeRowBase(icon: "slider.horizontal.3", title: gesture.displayName, subtitle: "Default: \(gesture.defaultAction.displayName)", trailingView: pop)
    }

    @objc private func onGestureMappingChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.identifier?.rawValue,
              let gesture = GestureType(rawValue: raw) else { return }
        let actions = GestureAction.allCases
        if actions.indices.contains(sender.indexOfSelectedItem) {
            let action = actions[sender.indexOfSelectedItem]
            GestureMappingManager.shared.setAction(action, for: gesture)
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(gesture.displayName): \(action.displayName)")
        }
    }

    private func makeLoadingCard(title: String) -> NSView {
        let card = OpticalGlassCardView(cornerRadius: 18)
        card.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: palette.isLight ? 0.14 : 0.13)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(equalToConstant: 120).isActive = true

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimation(nil)

        let lbl = NSTextField(labelWithString: title)
        lbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        lbl.textColor = palette.textSecondary
        lbl.translatesAutoresizingMaskIntoConstraints = false

        let host = card.body
        host.addSubview(spinner)
        host.addSubview(lbl)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -12),
            lbl.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 10),
            lbl.centerXAnchor.constraint(equalTo: host.centerXAnchor),
        ])
        return card
    }

    private func makeEmptyCard(icon: String, title: String, subtitle: String) -> NSView {
        let card = OpticalGlassCardView(cornerRadius: 18)
        card.applyStyle(fill: palette.glassFill, isDark: !palette.isLight, borderAlpha: palette.isLight ? 0.14 : 0.13)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.heightAnchor.constraint(equalToConstant: 190).isActive = true

        let img = NSImageView()
        img.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 30, weight: .light))
        img.contentTintColor = palette.textTertiary
        img.translatesAutoresizingMaskIntoConstraints = false

        let t = NSTextField(labelWithString: title)
        t.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        t.textColor = palette.textPrimary
        t.alignment = .center
        t.translatesAutoresizingMaskIntoConstraints = false

        let s = NSTextField(labelWithString: subtitle)
        s.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        s.textColor = palette.textSecondary
        s.alignment = .center
        s.translatesAutoresizingMaskIntoConstraints = false

        let host = card.body
        host.addSubview(img)
        host.addSubview(t)
        host.addSubview(s)
        NSLayoutConstraint.activate([
            img.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            img.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -24),
            t.topAnchor.constraint(equalTo: img.bottomAnchor, constant: 10),
            t.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            s.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 4),
            s.centerXAnchor.constraint(equalTo: host.centerXAnchor),
        ])
        return card
    }

    private static func upgradeArtworkURL(_ raw: String, target: String = "w720-h720") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("googleusercontent.com") || trimmed.contains("ggpht.com") {
            if let regex = try? NSRegularExpression(pattern: "=w\\d+-h\\d+[^?]*|=s\\d+[^?]*") {
                let range = NSRange(trimmed.startIndex..., in: trimmed)
                let replaced = regex.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "=\(target)-l90-rj")
                if replaced != trimmed { return replaced }
            }
        }
        return trimmed
    }

    /// Loads razor-sharp 16:9 HD video thumbnails (`maxresdefault` 1280×720 → `sddefault` → `hqdefault` → fallback).
    /// Checks image width > 200 to skip YouTube's tiny 120×90 gray placeholder when `maxresdefault` is absent.
    fileprivate static func loadHighResVideoArtwork(videoId: String, fallbackUrl: String, into view: AspectFillArtworkView) {
        let cacheKey = "mv:\(videoId)" as NSString
        if let cached = artworkCache.object(forKey: cacheKey) {
            HubPerfLogger.recordArtworkCacheHit()
            view.setImage(cached)
            return
        }
        let upgradedFallback = upgradeArtworkURL(fallbackUrl, target: "w1280-h720")
        var candidates: [String] = []
        if !videoId.isEmpty {
            candidates.append("https://i.ytimg.com/vi/\(videoId)/maxresdefault.jpg")
            candidates.append("https://i.ytimg.com/vi/\(videoId)/sddefault.jpg")
            candidates.append("https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
        }
        if !upgradedFallback.isEmpty && !candidates.contains(upgradedFallback) {
            candidates.append(upgradedFallback)
        }
        func tryIndex(_ idx: Int) {
            guard idx < candidates.count, let url = URL(string: candidates[idx]) else { return }
            URLSession.shared.dataTask(with: url) { data, resp, _ in
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if status == 200, let data, let img = NSImage(data: data), img.size.width >= 320 || idx == candidates.count - 1 {
                    Self.artworkCache.setObject(img, forKey: cacheKey)
                    DispatchQueue.main.async {
                        if view.identifier?.rawValue == "mv:\(videoId)" {
                            view.setImage(img)
                        }
                    }
                } else {
                    tryIndex(idx + 1)
                }
            }.resume()
        }
        tryIndex(0)
    }

    private static func decodeDownsampledImage(data: Data, maxPixelSize: CGFloat = 384) -> (image: NSImage, cost: Int)? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return nil }
        let cost = max(1, cg.bytesPerRow * cg.height)
        return (NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), cost)
    }

    private static func decodeDownsampledImage(fileURL: URL, maxPixelSize: CGFloat = 384) -> (image: NSImage, cost: Int)? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, opts as CFDictionary) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return nil }
        let cost = max(1, cg.bytesPerRow * cg.height)
        return (NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), cost)
    }

    fileprivate static func loadArtwork(urlString: String, into view: AspectFillArtworkView) {
        let rawTrimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTrimmed.isEmpty else {
            view.setImage(nil)
            return
        }
        let trimmed = rawTrimmed.hasPrefix("http") ? upgradeArtworkURL(rawTrimmed) : rawTrimmed
        if let cached = artworkCache.object(forKey: trimmed as NSString) {
            HubPerfLogger.recordArtworkCacheHit()
            view.setImage(cached)
            return
        }
        // Async downsampled local file artwork decode (never blocks main thread).
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("file://") {
            let fileURL = trimmed.hasPrefix("file://") ? (URL(string: trimmed) ?? URL(fileURLWithPath: trimmed)) : URL(fileURLWithPath: trimmed)
            let key = trimmed as NSString
            artworkDecodeQueue.async {
                guard let decoded = decodeDownsampledImage(fileURL: fileURL) else {
                    // Not an image file: read the cover embedded in the audio file.
                    DispatchQueue.main.async {
                        let modified = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        let track = LocalTrack(
                            title: fileURL.deletingPathExtension().lastPathComponent,
                            artist: "",
                            fileURL: fileURL,
                            dateAdded: modified ?? Date(timeIntervalSince1970: 0)
                        )
                        AppArtworkHelper.shared.loadThumbnail(for: track, targetSize: 256) { image in
                            if view.identifier?.rawValue == rawTrimmed || view.identifier?.rawValue == trimmed {
                                view.setImage(image)
                            }
                        }
                    }
                    return
                }
                artworkCache.setObject(decoded.image, forKey: key, cost: decoded.cost)
                DispatchQueue.main.async {
                    if view.identifier?.rawValue == rawTrimmed || view.identifier?.rawValue == trimmed {
                        view.setImage(decoded.image)
                    }
                }
            }
            return
        }
        guard let url = URL(string: trimmed) else { return }
        let target = WeakArtworkTarget(view, raw: rawTrimmed, normalized: trimmed)
        inFlightLock.lock()
        if inFlightArtwork[trimmed] != nil {
            inFlightArtwork[trimmed]?.append(target)
            inFlightLock.unlock()
            return
        }
        inFlightArtwork[trimmed] = [target]
        inFlightLock.unlock()

        let key = trimmed as NSString
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let t0 = CACurrentMediaTime()
            let decoded: (image: NSImage, cost: Int)?
            if let data {
                decoded = decodeDownsampledImage(data: data) ?? NSImage(data: data).map { ($0, data.count * 4) }
            } else {
                decoded = nil
            }
            inFlightLock.lock()
            let targets = inFlightArtwork.removeValue(forKey: trimmed) ?? []
            inFlightLock.unlock()
            guard let decoded else { return }
            let decodeMs = (CACurrentMediaTime() - t0) * 1000.0
            Self.artworkCache.setObject(decoded.image, forKey: key, cost: decoded.cost)
            HubPerfLogger.recordArtworkDecode(bytes: data?.count ?? 0, size: decoded.image.size, decodeMs: decodeMs)
            DispatchQueue.main.async {
                for t in targets {
                    guard let v = t.view else { continue }
                    if v.identifier?.rawValue == t.expectedRaw || v.identifier?.rawValue == t.expectedNormalized {
                        v.setImage(decoded.image)
                    }
                }
            }
        }.resume()
    }

    private static func fmtRect(_ r: NSRect) -> String {
        String(format: "(%.0f,%.0f %.0fx%.0f)", r.origin.x, r.origin.y, r.size.width, r.size.height)
    }

    private static func countGlassViews(in root: NSView?) -> (total: Int, interactive: Int) {
        guard let root else { return (0, 0) }
        var total = 0
        var interactive = 0
        func walk(_ v: NSView) {
            if #available(macOS 26.0, *), let g = v as? NSGlassEffectView {
                total += 1
                if #available(macOS 27.0, *), g.effectIsInteractive {
                    interactive += 1
                }
            }
            for s in v.subviews { walk(s) }
        }
        walk(root)
        return (total, interactive)
    }

    private func formatTime(_ sec: Double) -> String {
        guard sec.isFinite && sec > 0 else { return "" }
        let s = Int(sec)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private static func parseDuration(_ str: String) -> Double {
        let parts = str.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }
}

// MARK: - Android MooziacTheme Palette Tokens

private struct GlassPalette {
    let isLight: Bool
    let isLiquidFluid: Bool
    let isOled: Bool
    let accent: NSColor
    let onAccent: NSColor
    let canvasTint: NSColor
    let sidebarFill: NSColor
    let glassFill: NSColor
    let pillFill: NSColor
    let navSelectedFill: NSColor
    let fieldFill: NSColor
    let textPrimary: NSColor
    let textSecondary: NSColor
    let textTertiary: NSColor
    let divider: NSColor
    let switchOnTrack: NSColor
    let switchOnKnob: NSColor
    let switchOffTrack: NSColor
    let switchOffBorder: NSColor
    let switchOffKnob: NSColor
    let hoverFill: NSColor
    let material: NSVisualEffectView.Material
    let appearanceName: NSAppearance.Name

    private static func luminance(of color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.deviceRGB) else { return 0 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }

    private static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let l1 = luminance(of: a), l2 = luminance(of: b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private static func ensureContrast(fg: NSColor, bg: NSColor, minRatio: CGFloat = 4.2) -> NSColor {
        if contrast(fg, bg) >= minRatio { return fg }
        let target: NSColor = luminance(of: bg) < 0.45 ? .white : NSColor(calibratedRed: 0.04, green: 0.04, blue: 0.05, alpha: 1.0)
        for step in 1...10 {
            let t = CGFloat(step) / 10.0
            if let blended = fg.blended(withFraction: t, of: target), contrast(blended, bg) >= minRatio {
                return blended
            }
        }
        return target
    }

    static func make(for design: PlayerDesign, ambientColor: NSColor?) -> GlassPalette {
        switch design {
        case .adaptive:
            let dom = ambientColor?.usingColorSpace(.deviceRGB)
            let rawAccent: NSColor
            if let dom, luminance(of: dom) > 0.12 {
                rawAccent = NSColor(
                    calibratedRed: min(1.0, max(0.28, dom.redComponent * 1.15)),
                    green: min(1.0, max(0.24, dom.greenComponent * 1.12)),
                    blue: min(1.0, max(0.24, dom.blueComponent * 1.12)),
                    alpha: 1.0
                )
            } else {
                rawAccent = NSColor(calibratedRed: 0.98, green: 0.18, blue: 0.28, alpha: 1.0)
            }
            let bgBase: NSColor
            if let dom {
                let scale = min(1.0, 0.18 / max(0.01, luminance(of: dom)))
                bgBase = NSColor(
                    calibratedRed: min(0.14, max(0.04, dom.redComponent * scale * 0.45)),
                    green: min(0.14, max(0.04, dom.greenComponent * scale * 0.45)),
                    blue: min(0.18, max(0.06, dom.blueComponent * scale * 0.52)),
                    alpha: 0.80
                )
            } else {
                bgBase = NSColor(calibratedRed: 0.05, green: 0.055, blue: 0.08, alpha: 0.78)
            }
            let cardSurface = NSColor(calibratedRed: 0.08, green: 0.085, blue: 0.12, alpha: 1.0)
            let accent = ensureContrast(fg: rawAccent, bg: cardSurface, minRatio: 4.2)
            let onAccent: NSColor = contrast(.black, accent) >= contrast(.white, accent) ? NSColor(calibratedWhite: 0.06, alpha: 1.0) : .white

            return GlassPalette(
                isLight: false, isLiquidFluid: false, isOled: false,
                accent: accent, onAccent: onAccent, canvasTint: bgBase,
                sidebarFill: NSColor.white.withAlphaComponent(0.055),
                glassFill: NSColor.white.withAlphaComponent(0.07),
                pillFill: NSColor.white.withAlphaComponent(0.11),
                navSelectedFill: NSColor.white.withAlphaComponent(0.16),
                fieldFill: NSColor.white.withAlphaComponent(0.075),
                textPrimary: .white,
                textSecondary: NSColor.white.withAlphaComponent(0.76),
                textTertiary: NSColor.white.withAlphaComponent(0.50),
                divider: NSColor.white.withAlphaComponent(0.11),
                switchOnTrack: accent,
                switchOnKnob: onAccent == .white ? .white : NSColor(calibratedWhite: 0.96, alpha: 1.0),
                switchOffTrack: NSColor.white.withAlphaComponent(0.14),
                switchOffBorder: NSColor.white.withAlphaComponent(0.18),
                switchOffKnob: NSColor.white.withAlphaComponent(0.90),
                hoverFill: NSColor.white.withAlphaComponent(0.07),
                material: .hudWindow, appearanceName: .darkAqua
            )

        case .darkMode:
            return GlassPalette(
                isLight: false, isLiquidFluid: false, isOled: true,
                accent: .white, onAccent: .black,
                canvasTint: NSColor(calibratedWhite: 0.01, alpha: 0.90),
                sidebarFill: NSColor(calibratedRed: 0.035, green: 0.035, blue: 0.048, alpha: 0.88),
                glassFill: NSColor(calibratedRed: 0.04, green: 0.04, blue: 0.055, alpha: 0.84),
                pillFill: NSColor.white.withAlphaComponent(0.12),
                navSelectedFill: NSColor.white.withAlphaComponent(0.16),
                fieldFill: NSColor.white.withAlphaComponent(0.075),
                textPrimary: .white,
                textSecondary: NSColor.white.withAlphaComponent(0.72),
                textTertiary: NSColor.white.withAlphaComponent(0.50),
                divider: NSColor.white.withAlphaComponent(0.11),
                switchOnTrack: NSColor(calibratedRed: 0x55/255.0, green: 0x55/255.0, blue: 0x5C/255.0, alpha: 1.0),
                switchOnKnob: NSColor(calibratedRed: 0xE5/255.0, green: 0xE5/255.0, blue: 0xEA/255.0, alpha: 1.0),
                switchOffTrack: NSColor(calibratedRed: 0x16/255.0, green: 0x16/255.0, blue: 0x18/255.0, alpha: 1.0),
                switchOffBorder: NSColor(calibratedRed: 0x38/255.0, green: 0x38/255.0, blue: 0x3C/255.0, alpha: 1.0),
                switchOffKnob: NSColor(calibratedRed: 0x77/255.0, green: 0x77/255.0, blue: 0x7E/255.0, alpha: 1.0),
                hoverFill: NSColor.white.withAlphaComponent(0.065),
                material: .hudWindow, appearanceName: .darkAqua
            )

        case .glassMode:
            let ink = NSColor(calibratedRed: 0x0A/255.0, green: 0x0A/255.0, blue: 0x0A/255.0, alpha: 1.0)
            return GlassPalette(
                isLight: true, isLiquidFluid: false, isOled: false,
                accent: ink, onAccent: .white,
                canvasTint: NSColor(calibratedRed: 0xE7/255.0, green: 0xEC/255.0, blue: 0xE9/255.0, alpha: 0.72),
                sidebarFill: NSColor(calibratedRed: 0xEF/255.0, green: 0xF2/255.0, blue: 0xF0/255.0, alpha: 0.76),
                glassFill: NSColor(calibratedRed: 0xEF/255.0, green: 0xF2/255.0, blue: 0xF0/255.0, alpha: 0.80),
                pillFill: NSColor.black.withAlphaComponent(0.075),
                navSelectedFill: NSColor.black.withAlphaComponent(0.11),
                fieldFill: NSColor.black.withAlphaComponent(0.05),
                textPrimary: .black,
                textSecondary: NSColor(calibratedRed: 0x39/255.0, green: 0x3E/255.0, blue: 0x40/255.0, alpha: 1.0),
                textTertiary: NSColor(calibratedRed: 0x50/255.0, green: 0x56/255.0, blue: 0x59/255.0, alpha: 1.0),
                divider: NSColor.black.withAlphaComponent(0.10),
                switchOnTrack: ink, switchOnKnob: .white,
                switchOffTrack: NSColor.black.withAlphaComponent(0.10),
                switchOffBorder: NSColor.black.withAlphaComponent(0.16),
                switchOffKnob: .white,
                hoverFill: NSColor.black.withAlphaComponent(0.05),
                material: .popover, appearanceName: .aqua
            )

        case .liquidFluid:
            let dark = SystemAppearanceHelper.isDarkSystemAppearance
            if dark {
                return GlassPalette(
                    isLight: false, isLiquidFluid: true, isOled: false,
                    accent: .white, onAccent: .black,
                    canvasTint: NSColor.black.withAlphaComponent(0.28),
                    sidebarFill: NSColor.white.withAlphaComponent(0.06),
                    glassFill: NSColor.white.withAlphaComponent(0.065),
                    pillFill: NSColor.white.withAlphaComponent(0.11),
                    navSelectedFill: NSColor.white.withAlphaComponent(0.18),
                    fieldFill: NSColor.white.withAlphaComponent(0.08),
                    textPrimary: .white,
                    textSecondary: NSColor.white.withAlphaComponent(0.78),
                    textTertiary: NSColor.white.withAlphaComponent(0.54),
                    divider: NSColor.white.withAlphaComponent(0.12),
                    switchOnTrack: NSColor(calibratedWhite: 0.90, alpha: 1.0),
                    switchOnKnob: NSColor(calibratedWhite: 0.12, alpha: 1.0),
                    switchOffTrack: NSColor.white.withAlphaComponent(0.14),
                    switchOffBorder: NSColor.white.withAlphaComponent(0.22),
                    switchOffKnob: .white,
                    hoverFill: NSColor.white.withAlphaComponent(0.075),
                    material: .underWindowBackground, appearanceName: .darkAqua
                )
            } else {
                let ink = NSColor(calibratedWhite: 0.08, alpha: 1.0)
                return GlassPalette(
                    isLight: true, isLiquidFluid: true, isOled: false,
                    accent: ink, onAccent: .white,
                    canvasTint: NSColor.white.withAlphaComponent(0.24),
                    sidebarFill: NSColor.white.withAlphaComponent(0.32),
                    glassFill: NSColor.white.withAlphaComponent(0.38),
                    pillFill: NSColor.black.withAlphaComponent(0.075),
                    navSelectedFill: NSColor.white.withAlphaComponent(0.65),
                    fieldFill: NSColor.black.withAlphaComponent(0.05),
                    textPrimary: ink,
                    textSecondary: NSColor.black.withAlphaComponent(0.64),
                    textTertiary: NSColor.black.withAlphaComponent(0.46),
                    divider: NSColor.black.withAlphaComponent(0.10),
                    switchOnTrack: ink, switchOnKnob: .white,
                    switchOffTrack: NSColor.black.withAlphaComponent(0.11),
                    switchOffBorder: NSColor.black.withAlphaComponent(0.18),
                    switchOffKnob: .white,
                    hoverFill: NSColor.black.withAlphaComponent(0.045),
                    material: .underWindowBackground, appearanceName: .aqua
                )
            }
        }
    }
}

// MARK: - Active-Locked Glass Backdrop & Cards (NSVisualEffectView state = .active so colors never shift when unfocused)

/// Designer SF Pro Rounded "Mooziac" wordmark with subtle optical sheen.
private final class MooziacLogoView: NSView {
    private var isLightTheme: Bool = false
    var onTap: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        if let onTap {
            onTap()
        } else {
            super.mouseDown(with: event)
        }
    }

    func applyPalette(_ p: GlassPalette) {
        isLightTheme = p.isLight
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let baseFont = NSFont.systemFont(ofSize: 26, weight: .heavy)
        let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
        let font = NSFont(descriptor: roundedDesc, size: 26) ?? baseFont

        let word = "Mooziac" as NSString
        let drawOrigin = NSPoint(x: 5, y: 5)
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: -0.9,
        ]
        let wordSize = word.size(withAttributes: baseAttrs)
        let wordRect = NSRect(origin: drawOrigin, size: wordSize)

        // Subtle embossed drop shadow + vertical optical gradient sheen for Liquid Glass depth
        let textImg = NSImage(size: NSSize(width: ceil(wordSize.width + 8), height: ceil(wordSize.height + 8)), flipped: false) { _ in
            let fillAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
                .kern: -0.9,
            ]
            word.draw(at: NSPoint(x: 4, y: 4), withAttributes: fillAttrs)
            let topColor: NSColor = self.isLightTheme
                ? NSColor(calibratedWhite: 0.06, alpha: 1.0)
                : NSColor(calibratedWhite: 1.0, alpha: 1.0)
            let botColor: NSColor = self.isLightTheme
                ? NSColor(calibratedWhite: 0.24, alpha: 0.96)
                : NSColor(calibratedWhite: 0.84, alpha: 0.94)
            let grad = NSGradient(starting: botColor, ending: topColor)
            NSGraphicsContext.current?.compositingOperation = .sourceIn
            grad?.draw(in: NSRect(x: 0, y: 0, width: wordSize.width + 8, height: wordSize.height + 8), angle: 90)
            return true
        }

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = isLightTheme ? 2.0 : 4.0
        shadow.shadowColor = NSColor.black.withAlphaComponent(isLightTheme ? 0.14 : 0.28)
        shadow.set()
        textImg.draw(at: NSPoint(x: wordRect.origin.x - 4, y: wordRect.origin.y - 4), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }
}

private final class OpticalGlassBackdropView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    let body = NSView()
    private let ambientLayer = CALayer()
    private let tintLayer = CALayer()
    private var visualEffect: NSVisualEffectView

    override init(frame frameRect: NSRect) {
        let vev = NSVisualEffectView(frame: NSRect(origin: .zero, size: frameRect.size))
        self.visualEffect = vev
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 18
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        vev.autoresizingMask = [.width, .height]
        vev.blendingMode = .behindWindow
        // Keep blur & theme color strictly identical even when the user clicks another window.
        vev.state = .active
        vev.material = .hudWindow
        vev.wantsLayer = true
        vev.layer?.cornerRadius = 18
        vev.layer?.cornerCurve = .continuous
        vev.layer?.masksToBounds = true
        addSubview(vev)

        tintLayer.cornerRadius = 18
        tintLayer.cornerCurve = .continuous
        tintLayer.masksToBounds = true
        layer?.addSublayer(tintLayer)

        ambientLayer.contentsGravity = .resizeAspectFill
        ambientLayer.opacity = 0.0
        ambientLayer.cornerRadius = 18
        ambientLayer.cornerCurve = .continuous
        ambientLayer.masksToBounds = true
        layer?.addSublayer(ambientLayer)

        body.frame = bounds
        body.autoresizingMask = [.width, .height]
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor.clear.cgColor
        body.layer?.cornerRadius = 18
        body.layer?.cornerCurve = .continuous
        body.layer?.masksToBounds = true
        addSubview(body)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setAmbientImage(_ cg: CGImage?) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        ambientLayer.contents = cg
        ambientLayer.opacity = (cg == nil) ? 0.0 : 0.14
        CATransaction.commit()
    }

    func applyPalette(_ p: GlassPalette, animated: Bool) {
        let app = NSAppearance(named: p.appearanceName)
        appearance = app
        visualEffect.appearance = app
        visualEffect.material = p.material
        visualEffect.state = .active
        visualEffect.isHidden = p.isOled

        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if p.isOled {
            layer?.backgroundColor = NSColor(calibratedWhite: 0.02, alpha: 0.96).cgColor
            tintLayer.backgroundColor = NSColor(calibratedWhite: 0.02, alpha: 0.96).cgColor
            ambientLayer.opacity = 0.0
        } else if p.isLiquidFluid {
            layer?.backgroundColor = NSColor.clear.cgColor
            tintLayer.backgroundColor = (p.isLight
                ? NSColor.white.withAlphaComponent(0.18)
                : NSColor.black.withAlphaComponent(0.24)).cgColor
            ambientLayer.opacity = 0.0
        } else if p.isLight {
            layer?.backgroundColor = p.canvasTint.withAlphaComponent(0.92).cgColor
            tintLayer.backgroundColor = NSColor(calibratedRed: 0xEF/255.0, green: 0xF2/255.0, blue: 0xF0/255.0, alpha: 0.78).cgColor
            ambientLayer.opacity = (ambientLayer.contents == nil) ? 0.0 : 0.08
        } else {
            layer?.backgroundColor = p.canvasTint.withAlphaComponent(0.92).cgColor
            tintLayer.backgroundColor = p.canvasTint.withAlphaComponent(0.84).cgColor
            ambientLayer.opacity = (ambientLayer.contents == nil) ? 0.0 : 0.18
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        ambientLayer.frame = bounds.insetBy(dx: -30, dy: -30)
        CATransaction.commit()
    }
}

private class OpticalGlassCardView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    let body = NSView()
    private let cornerRadius: CGFloat

    init(cornerRadius: CGFloat, isInteractive: Bool = false) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        body.translatesAutoresizingMaskIntoConstraints = false
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor.clear.cgColor
        body.layer?.cornerRadius = cornerRadius
        body.layer?.cornerCurve = .continuous
        body.layer?.masksToBounds = true

        super.addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: topAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyStyle(fill: NSColor, isDark: Bool, borderAlpha: CGFloat) {
        // Explicit layer color never shifts when the window resigns key/main focus.
        layer?.backgroundColor = fill.cgColor
        layer?.borderWidth = 0.65
        layer?.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(borderAlpha * 0.72)
            : NSColor.black.withAlphaComponent(borderAlpha * 0.55)).cgColor
    }

    func setHoverHighlight(_ active: Bool, isDark: Bool) {
        layer?.backgroundColor = (active
            ? (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.06))
            : (isDark ? NSColor.white.withAlphaComponent(0.07) : NSColor.white.withAlphaComponent(0.42))).cgColor
    }
}

// MARK: - Rich Card Components (Account, Artwork Cards, Settings Categories)

private final class AccountSidebarCard: OpticalGlassCardView {
    var onTap: (() -> Void)?
    private let avatarView = NSImageView()
    private let statusDot = NSView()
    private let titleLbl = NSTextField(labelWithString: "Sign In")
    private let subLbl = NSTextField(labelWithString: "Google & YTM")
    private let chevron = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var baseFill: NSColor = .clear
    private var hoverFill: NSColor = .clear

    private var isDarkTheme = true

    init(isInteractive: Bool = true) {
        super.init(cornerRadius: 14, isInteractive: isInteractive)
        let host = body

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.wantsLayer = true
        avatarView.layer?.cornerRadius = 15
        avatarView.layer?.masksToBounds = true
        avatarView.imageScaling = .scaleProportionallyUpOrDown
        avatarView.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: "Account")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 26, weight: .regular))
        host.addSubview(avatarView)

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4.5
        statusDot.layer?.borderWidth = 1.2
        statusDot.layer?.borderColor = NSColor.black.withAlphaComponent(0.6).cgColor
        host.addSubview(statusDot)

        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 12.2, weight: .semibold)
        titleLbl.lineBreakMode = .byTruncatingTail
        host.addSubview(titleLbl)

        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.font = NSFont.systemFont(ofSize: 10.4, weight: .regular)
        subLbl.lineBreakMode = .byTruncatingTail
        host.addSubview(subLbl)

        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold))
        host.addSubview(chevron)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            avatarView.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 30),
            avatarView.heightAnchor.constraint(equalToConstant: 30),

            statusDot.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 1),
            statusDot.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: -1),
            statusDot.widthAnchor.constraint(equalToConstant: 9),
            statusDot.heightAnchor.constraint(equalToConstant: 9),

            titleLbl.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 9),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -4),
            titleLbl.topAnchor.constraint(equalTo: host.topAnchor, constant: 12),

            subLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            subLbl.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -4),
            subLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 1),

            chevron.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),
            chevron.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(signedIn: Bool, identity: String?, avatarImage: NSImage? = nil, palette: GlassPalette) {
        self.baseFill = palette.pillFill
        self.hoverFill = palette.navSelectedFill
        self.isDarkTheme = !palette.isLight
        applyStyle(fill: baseFill, isDark: isDarkTheme, borderAlpha: palette.isLight ? 0.12 : 0.14)
        if let avatarImage {
            avatarView.image = avatarImage
            avatarView.contentTintColor = nil
        } else {
            avatarView.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: "Account")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 26, weight: .regular))
            avatarView.contentTintColor = signedIn ? palette.textPrimary : palette.textSecondary
        }
        statusDot.layer?.borderColor = (palette.isLight ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.6)).cgColor
        statusDot.layer?.backgroundColor = (signedIn ? NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.50, alpha: 1.0) : NSColor.systemOrange).cgColor
        titleLbl.stringValue = signedIn ? (identity ?? "Signed In") : "Sign In"
        titleLbl.textColor = palette.textPrimary
        subLbl.stringValue = signedIn ? "Google Connected" : "Tap to sign in"
        subLbl.textColor = palette.textSecondary
        chevron.contentTintColor = palette.textTertiary
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        setHoverHighlight(true, isDark: isDarkTheme)
    }

    override func mouseExited(with event: NSEvent) {
        applyStyle(fill: baseFill, isDark: isDarkTheme, borderAlpha: isDarkTheme ? 0.14 : 0.12)
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }
}

/// CALayer-backed aspect-fill artwork view with ZERO intrinsic size so high-res
/// YouTube Music / local images NEVER stretch or blow up Auto Layout.
private final class AspectFillArtworkView: NSView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ image: NSImage?) {
        guard let image else {
            layer?.contents = nil
            return
        }
        var rect = CGRect(origin: .zero, size: image.size)
        if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            layer?.contents = cg
        } else {
            layer?.contents = image
        }
    }
}

/// Apple Music / Kaset style frameless square 1:1 artwork tile:
/// crisp rounded artwork + subtle shadow + hover play pill + clean 2-line caption underneath.
private final class MediaArtworkCard: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private let onTap: () -> Void
    private let onPlayTap: () -> Void
    private let palette: GlassPalette
    private let artBox = NSView()
    private let playOverlay = HandCursorButton()
    private var trackingArea: NSTrackingArea?
    private var pendingSingleTap: DispatchWorkItem?
    private var didOpenMenuOnDown = false
    private var didDragShelf = false
    var onContextMenu: ((NSEvent?) -> Void)?

    init(title: String, subtitle: String, fallbackSymbol: String, artworkUrl: String, badgeText: String?, isSmartGradient: Bool, palette: GlassPalette, tileWidth: CGFloat = LiquidGlassDockWindowController.cardTileWidth, onTap: @escaping () -> Void, onPlayTap: @escaping () -> Void, customGradientColors: [NSColor]? = nil, iconTintOverride: NSColor? = nil, collageArtworkUrls: [String] = []) {
        self.onTap = onTap
        self.onPlayTap = onPlayTap
        self.palette = palette
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        artBox.translatesAutoresizingMaskIntoConstraints = false
        artBox.wantsLayer = true
        artBox.layer?.cornerRadius = 10
        artBox.layer?.masksToBounds = true
        artBox.layer?.borderWidth = 0.5
        artBox.layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.12)).cgColor
        let grad = CAGradientLayer()
        if let customGradientColors, customGradientColors.count >= 2 {
            grad.colors = customGradientColors.map(\.cgColor)
            grad.startPoint = CGPoint(x: 0, y: 1)
            grad.endPoint = CGPoint(x: 1, y: 0)
        } else {
            grad.colors = [
                (palette.isLight ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.10)).cgColor,
                (palette.isLight ? NSColor.black.withAlphaComponent(0.03) : NSColor.white.withAlphaComponent(0.04)).cgColor,
            ]
        }
        grad.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        grad.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        artBox.layer?.addSublayer(grad)
        addSubview(artBox)

        let fallbackIcon = NSImageView()
        fallbackIcon.translatesAutoresizingMaskIntoConstraints = false
        let iconPointSize: CGFloat = iconTintOverride != nil ? 44 : 28
        let iconWeight: NSFont.Weight = iconTintOverride != nil ? .medium : .light
        fallbackIcon.image = NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: iconPointSize, weight: iconWeight))
        fallbackIcon.contentTintColor = iconTintOverride ?? (palette.isLight ? NSColor.black.withAlphaComponent(0.38) : NSColor.white.withAlphaComponent(0.50))
        artBox.addSubview(fallbackIcon)

        let artView = AspectFillArtworkView()
        artView.translatesAutoresizingMaskIntoConstraints = false
        artView.identifier = NSUserInterfaceItemIdentifier(artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        artBox.addSubview(artView)
        if collageArtworkUrls.count >= 4 {
            // Razor-sharp 2x2 high-res collage of the playlist's first 4 unique song artworks
            artView.isHidden = true
            let grid = NSView()
            grid.translatesAutoresizingMaskIntoConstraints = false
            grid.wantsLayer = true
            artBox.addSubview(grid)
            NSLayoutConstraint.activate([
                grid.topAnchor.constraint(equalTo: artBox.topAnchor),
                grid.leadingAnchor.constraint(equalTo: artBox.leadingAnchor),
                grid.trailingAnchor.constraint(equalTo: artBox.trailingAnchor),
                grid.bottomAnchor.constraint(equalTo: artBox.bottomAnchor),
            ])
            var tiles: [AspectFillArtworkView] = []
            for idx in 0..<4 {
                let tile = AspectFillArtworkView()
                tile.translatesAutoresizingMaskIntoConstraints = false
                let url = collageArtworkUrls[idx]
                tile.identifier = NSUserInterfaceItemIdentifier(url.trimmingCharacters(in: .whitespacesAndNewlines))
                grid.addSubview(tile)
                tiles.append(tile)
                LiquidGlassDockWindowController.loadArtwork(urlString: url, into: tile)
            }
            NSLayoutConstraint.activate([
                tiles[0].topAnchor.constraint(equalTo: grid.topAnchor),
                tiles[0].leadingAnchor.constraint(equalTo: grid.leadingAnchor),
                tiles[0].widthAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 0.5),
                tiles[0].heightAnchor.constraint(equalTo: grid.heightAnchor, multiplier: 0.5),

                tiles[1].topAnchor.constraint(equalTo: grid.topAnchor),
                tiles[1].trailingAnchor.constraint(equalTo: grid.trailingAnchor),
                tiles[1].widthAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 0.5),
                tiles[1].heightAnchor.constraint(equalTo: grid.heightAnchor, multiplier: 0.5),

                tiles[2].bottomAnchor.constraint(equalTo: grid.bottomAnchor),
                tiles[2].leadingAnchor.constraint(equalTo: grid.leadingAnchor),
                tiles[2].widthAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 0.5),
                tiles[2].heightAnchor.constraint(equalTo: grid.heightAnchor, multiplier: 0.5),

                tiles[3].bottomAnchor.constraint(equalTo: grid.bottomAnchor),
                tiles[3].trailingAnchor.constraint(equalTo: grid.trailingAnchor),
                tiles[3].widthAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 0.5),
                tiles[3].heightAnchor.constraint(equalTo: grid.heightAnchor, multiplier: 0.5),
            ])
        } else if !artworkUrl.isEmpty {
            LiquidGlassDockWindowController.loadArtwork(urlString: artworkUrl, into: artView)
        }

        if let badgeText, !badgeText.isEmpty {
            let badge = NSTextField(labelWithString: " \(badgeText) ")
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.font = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .bold)
            badge.textColor = .white
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.60).cgColor
            badge.layer?.cornerRadius = 4
            badge.layer?.masksToBounds = true
            artBox.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.leadingAnchor.constraint(equalTo: artBox.leadingAnchor, constant: 6),
                badge.bottomAnchor.constraint(equalTo: artBox.bottomAnchor, constant: -6),
            ])
        }

        playOverlay.translatesAutoresizingMaskIntoConstraints = false
        playOverlay.isBordered = false
        playOverlay.wantsLayer = true
        playOverlay.layer?.cornerRadius = 14
        playOverlay.layer?.backgroundColor = palette.accent.cgColor
        playOverlay.layer?.shadowColor = NSColor.black.cgColor
        playOverlay.layer?.shadowOpacity = 0.30
        playOverlay.layer?.shadowRadius = 4
        playOverlay.layer?.shadowPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 28, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil)
        playOverlay.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .bold))
        playOverlay.contentTintColor = palette.onAccent
        playOverlay.target = self
        playOverlay.action = #selector(onPlayFired)
        playOverlay.alphaValue = 0.0
        artBox.addSubview(playOverlay)

        let t = NSTextField(labelWithString: title)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.font = NSFont.systemFont(ofSize: 12.2, weight: .semibold)
        t.textColor = palette.textPrimary
        t.lineBreakMode = .byTruncatingTail
        addSubview(t)

        let s = NSTextField(labelWithString: subtitle)
        s.translatesAutoresizingMaskIntoConstraints = false
        s.font = NSFont.systemFont(ofSize: 10.8, weight: .regular)
        s.textColor = palette.textSecondary
        s.lineBreakMode = .byTruncatingTail
        addSubview(s)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: tileWidth),
            heightAnchor.constraint(equalToConstant: tileWidth + 42),

            artBox.topAnchor.constraint(equalTo: topAnchor),
            artBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            artBox.widthAnchor.constraint(equalToConstant: tileWidth),
            artBox.heightAnchor.constraint(equalToConstant: tileWidth),

            fallbackIcon.centerXAnchor.constraint(equalTo: artBox.centerXAnchor),
            fallbackIcon.centerYAnchor.constraint(equalTo: artBox.centerYAnchor),

            artView.topAnchor.constraint(equalTo: artBox.topAnchor),
            artView.bottomAnchor.constraint(equalTo: artBox.bottomAnchor),
            artView.leadingAnchor.constraint(equalTo: artBox.leadingAnchor),
            artView.trailingAnchor.constraint(equalTo: artBox.trailingAnchor),

            playOverlay.trailingAnchor.constraint(equalTo: artBox.trailingAnchor, constant: -7),
            playOverlay.bottomAnchor.constraint(equalTo: artBox.bottomAnchor, constant: -7),
            playOverlay.widthAnchor.constraint(equalToConstant: 28),
            playOverlay.heightAnchor.constraint(equalToConstant: 28),

            t.topAnchor.constraint(equalTo: artBox.bottomAnchor, constant: 6),
            t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),

            s.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
            s.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            s.trailingAnchor.constraint(equalTo: t.trailingAnchor),
            s.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func onPlayFired() {
        triggerGooeyPlayEffect(on: playOverlay, tint: palette.accent)
        onPlayTap()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            self.playOverlay.animator().alphaValue = 1.0
            self.artBox.animator().alphaValue = 0.90
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            self.playOverlay.animator().alphaValue = 0.0
            self.artBox.animator().alphaValue = 1.0
        }
    }

    override func mouseDown(with event: NSEvent) {
        didOpenMenuOnDown = false
        didDragShelf = false
        if event.modifierFlags.contains(.control), let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            didOpenMenuOnDown = true
            onContextMenu(event)
            return
        }
        enclosingShelfScrollView()?.beginCardDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let shelf = enclosingShelfScrollView(), shelf.continueCardDrag(with: event) {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            didDragShelf = true
            return
        }
        super.mouseDragged(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        pendingSingleTap?.cancel()
        pendingSingleTap = nil
        if let onContextMenu {
            onContextMenu(event)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didOpenMenuOnDown { didOpenMenuOnDown = false; return }
        if didDragShelf {
            didDragShelf = false
            enclosingShelfScrollView()?.endCardDrag()
            return
        }
        enclosingShelfScrollView()?.endCardDrag()
        if BackstageShelfScrollView.isSuppressingClick { return }
        let ptInPlay = playOverlay.convert(event.locationInWindow, from: nil)
        if playOverlay.bounds.contains(ptInPlay) {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            // If button didn't intercept because it was fading in, handle cleanly anyway.
            if playOverlay.alphaValue < 0.25 { onPlayFired() }
            return
        }
        if event.clickCount >= 2, let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            onContextMenu(event)
            return
        }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            if onContextMenu != nil {
                pendingSingleTap?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingSingleTap = nil
                    triggerGooeyPlayEffect(on: self.playOverlay, tint: self.palette.accent)
                    self.onTap()
                }
                pendingSingleTap = work
                DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.22), execute: work)
            } else {
                triggerGooeyPlayEffect(on: playOverlay, tint: palette.accent)
                onTap()
            }
        }
    }
}

/// Authentic Apple macOS System Settings row (squircle icon badge, clean typography, delicate chevron — zero glass tube clutter).
private final class SettingsCategoryCard: NSView {
    private let onTap: () -> Void
    private let palette: GlassPalette
    private var trackingArea: NSTrackingArea?
    /// Inset rounded hover highlight, so it never shows as a sharp rectangle inside the card.
    private let highlight = NSView()

    init(symbol: String, title: String, subtitle: String, countText: String, palette: GlassPalette, accentOverride: NSColor? = nil, onTap: @escaping () -> Void) {
        self.onTap = onTap
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 52).isActive = true

        highlight.translatesAutoresizingMaskIntoConstraints = false
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 9
        highlight.layer?.cornerCurve = .continuous
        addSubview(highlight)
        NSLayoutConstraint.activate([
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            highlight.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            highlight.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            highlight.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])

        let badgeColor = accentOverride ?? palette.accent
        let iconBox = NSView()
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7
        iconBox.layer?.backgroundColor = badgeColor.cgColor
        addSubview(iconBox)

        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        iv.contentTintColor = .white
        iconBox.addSubview(iv)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.0
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let t = NSTextField(labelWithString: title)
        t.font = NSFont.systemFont(ofSize: 13.0, weight: .medium)
        t.textColor = palette.textPrimary
        t.lineBreakMode = .byTruncatingTail

        let s = NSTextField(labelWithString: subtitle)
        s.font = NSFont.systemFont(ofSize: 11.0, weight: .regular)
        s.textColor = palette.textSecondary
        s.lineBreakMode = .byTruncatingTail
        s.maximumNumberOfLines = 1

        textStack.addArrangedSubview(t)
        textStack.addArrangedSubview(s)
        addSubview(textStack)

        let chev = NSImageView()
        chev.translatesAutoresizingMaskIntoConstraints = false
        chev.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        chev.contentTintColor = palette.textTertiary
        addSubview(chev)

        NSLayoutConstraint.activate([
            iconBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 26),
            iconBox.heightAnchor.constraint(equalToConstant: 26),

            iv.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: chev.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            chev.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chev.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        highlight.layer?.backgroundColor = palette.hoverFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        highlight.layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseUp(with event: NSEvent) {
        if BackstageShelfScrollView.isSuppressingClick { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap() }
    }
}

// MARK: - Supporting Controls

/// Always uses the floating scroller. With "Show scroll bars: Always" (or a mouse attached)
/// macOS switches to a solid scroller that takes ~15pt and cuts off the right edge of cards.
private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}

private final class FlippedStackContainerView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class GradientOverlayView: NSView {
    private let grad = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        grad.colors = [
            NSColor.black.withAlphaComponent(0.72).cgColor,
            NSColor.black.withAlphaComponent(0.20).cgColor,
            NSColor.clear.cgColor,
        ]
        grad.locations = [0.0, 0.42, 0.85]
        grad.startPoint = CGPoint(x: 0.5, y: 0.0)
        grad.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer?.addSublayer(grad)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grad.frame = bounds
        CATransaction.commit()
    }
}

private final class ClickOverlayView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private let onTap: () -> Void
    private var pendingSingleTap: DispatchWorkItem?
    private var didOpenMenuOnDown = false
    private var didDragShelf = false
    var onContextMenu: ((NSEvent?) -> Void)?

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
    override func mouseDown(with event: NSEvent) {
        didOpenMenuOnDown = false
        didDragShelf = false
        if event.modifierFlags.contains(.control), let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            didOpenMenuOnDown = true
            onContextMenu(event)
            return
        }
        enclosingShelfScrollView()?.beginCardDrag(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        if let shelf = enclosingShelfScrollView(), shelf.continueCardDrag(with: event) {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            didDragShelf = true
            return
        }
        super.mouseDragged(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        pendingSingleTap?.cancel()
        pendingSingleTap = nil
        if let onContextMenu {
            onContextMenu(event)
        } else {
            super.rightMouseDown(with: event)
        }
    }
    override func mouseUp(with event: NSEvent) {
        if didOpenMenuOnDown { didOpenMenuOnDown = false; return }
        if didDragShelf {
            didDragShelf = false
            enclosingShelfScrollView()?.endCardDrag()
            return
        }
        enclosingShelfScrollView()?.endCardDrag()
        if BackstageShelfScrollView.isSuppressingClick { return }
        if event.clickCount >= 2, let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            onContextMenu(event)
            return
        }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            if onContextMenu != nil {
                pendingSingleTap?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingSingleTap = nil
                    self.onTap()
                }
                pendingSingleTap = work
                DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.22), execute: work)
            } else {
                onTap()
            }
        }
    }
}

/// GPU-only gooey/flick spring scale bounce + expanding liquid halo ring when play controls are pressed.
/// Uses a center-pivot `CATransform3D` animation so `anchorPoint` and Auto Layout constraints never shift.
private func triggerGooeyPlayEffect(on target: NSView, tint: NSColor) {
    target.wantsLayer = true
    guard let layer = target.layer else { return }
    let b = target.bounds
    guard b.width > 4, b.height > 4 else { return }

    let cx = b.midX
    let cy = b.midY
    func pivotedScale(_ s: CGFloat) -> NSValue {
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, s, s, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return NSValue(caTransform3D: t)
    }

    let bounce = CAKeyframeAnimation(keyPath: "transform")
    bounce.values = [pivotedScale(1.0), pivotedScale(0.76), pivotedScale(1.24), pivotedScale(0.92), pivotedScale(1.06), pivotedScale(1.0)]
    bounce.keyTimes = [0.0, 0.16, 0.42, 0.66, 0.84, 1.0]
    bounce.duration = 0.42
    bounce.timingFunctions = (0..<5).map { _ in CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0) }
    layer.removeAnimation(forKey: "gooeyBounce")
    layer.add(bounce, forKey: "gooeyBounce")

    guard let hostLayer = target.superview?.layer else { return }
    let ring = CALayer()
    let side = max(b.width, b.height)
    let centerInHost = target.superview?.convert(NSPoint(x: b.midX, y: b.midY), from: target) ?? NSPoint(x: target.frame.midX, y: target.frame.midY)
    ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
    ring.position = centerInHost
    ring.cornerRadius = side * 0.5
    ring.backgroundColor = tint.withAlphaComponent(0.28).cgColor
    ring.borderWidth = 1.6
    ring.borderColor = tint.withAlphaComponent(0.62).cgColor
    hostLayer.insertSublayer(ring, below: layer)

    CATransaction.begin()
    CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
    let scale = CABasicAnimation(keyPath: "transform.scale")
    scale.fromValue = 0.85
    scale.toValue = 2.1
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0.85
    fade.toValue = 0.0
    let group = CAAnimationGroup()
    group.animations = [scale, fade]
    group.duration = 0.44
    group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
    group.fillMode = .forwards
    group.isRemovedOnCompletion = false
    ring.add(group, forKey: "gooeyRipple")
    CATransaction.commit()
}

private final class PlayCircleButton: HandCursorButton {
    var onTap: (() -> Void)?
    private let rippleTint: NSColor

    init(diameter: CGFloat, symbolSize: CGFloat, fill: NSColor, tint: NSColor, rippleTint: NSColor) {
        self.rippleTint = rippleTint
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = diameter * 0.5
        layer?.backgroundColor = fill.cgColor
        image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .bold))
        contentTintColor = tint
        target = self
        action = #selector(fired)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func fired() {
        triggerGooeyPlayEffect(on: self, tint: rippleTint)
        onTap?()
    }
}

/// Wide desktop in-window Google Sign-In overlay sharing `WKWebsiteDataStore.default()`
/// so cookies immediately sync with LikedSongsManager, YTMClient, and WebViewTokenBridge.
private final class InWindowSignInOverlay: NSView, WKNavigationDelegate {
    private let webView: WKWebView
    private let statusLabel = NSTextField(labelWithString: "Desktop sign-in synced with Mooziac")
    private let onClose: () -> Void
    private let onSignedIn: () -> Void
    private var didFinishSignIn = false

    init(palette: GlassPalette, onClose: @escaping () -> Void, onSignedIn: @escaping () -> Void) {
        self.onClose = onClose
        self.onSignedIn = onSignedIn

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        self.webView = WKWebView(frame: .zero, configuration: config)

        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        layer?.backgroundColor = (palette.isLight ? NSColor.white : NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.09, alpha: 0.98)).cgColor
        layer?.borderWidth = 0.8
        layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.16)).cgColor

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.wantsLayer = true
        header.layer?.backgroundColor = palette.pillFill.cgColor
        addSubview(header)

        let title = NSTextField(labelWithString: "Sign in with Google")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        title.textColor = palette.textPrimary
        header.addSubview(title)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = palette.textSecondary
        statusLabel.lineBreakMode = .byTruncatingTail
        header.addSubview(statusLabel)

        let reloadBtn = ActionPillButton(title: "Reload", symbol: "arrow.clockwise", filled: false)
        reloadBtn.translatesAutoresizingMaskIntoConstraints = false
        reloadBtn.applyPalette(palette)
        reloadBtn.onTap = { [weak self] in self?.webView.reload() }
        header.addSubview(reloadBtn)

        let doneBtn = ActionPillButton(title: "Done", symbol: "checkmark", filled: true)
        doneBtn.translatesAutoresizingMaskIntoConstraints = false
        doneBtn.applyPalette(palette)
        doneBtn.onTap = { [weak self] in self?.onClose() }
        header.addSubview(doneBtn)

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        addSubview(webView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 54),

            title.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: header.topAnchor, constant: 11),

            statusLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            statusLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: reloadBtn.leadingAnchor, constant: -12),

            doneBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -14),
            doneBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            reloadBtn.trailingAnchor.constraint(equalTo: doneBtn.leadingAnchor, constant: -8),
            reloadBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            webView.topAnchor.constraint(equalTo: header.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func tearDownWebView() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let host = webView.url?.host?.lowercased() else { return }
        if host.contains("music.youtube.com") && !didFinishSignIn {
            statusLabel.stringValue = "Checking session…"
            LikedSongsManager.shared.refreshSignInStatus()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, !self.didFinishSignIn else { return }
                if LikedSongsManager.shared.isSignedIn {
                    self.didFinishSignIn = true
                    self.statusLabel.stringValue = "Signed in! Returning to Mooziac…"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                        self?.onSignedIn()
                    }
                } else {
                    self.statusLabel.stringValue = "Connected to YouTube Music · Click Done when ready"
                }
            }
        }
    }
}

/// Kaset-style axis-locked horizontal shelf scroll view:
/// - Locks gesture axis once on `.began` / dominant initial delta (no mid-gesture jitter)
/// - Keeps vertical scroll completely effortless over any horizontal shelf
/// - Passes edge/zero-delta phase-end events cleanly so AppKit momentum never stalls
private extension NSView {
    func enclosingShelfScrollView() -> BackstageShelfScrollView? {
        var cur = superview
        while let v = cur {
            if let s = v as? BackstageShelfScrollView { return s }
            cur = v.superview
        }
        return nil
    }
}

/// Kaset / Apple Music style wrapper around `BackstageShelfScrollView` with sleek circular
/// Liquid Glass left/right arrows that stay hidden until hover or horizontal scrolling, and
/// only show in directions with remaining content.
private final class KasetShelfContainerView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    let shelfScroll: BackstageShelfScrollView
    private let leftButton: ShelfArrowButton
    private let rightButton: ShelfArrowButton
    private var trackingArea: NSTrackingArea?
    private var boundsObserver: NSObjectProtocol?
    private var hideTimer: Timer?
    private var isHovered = false
    private var isActivelyScrolling = false

    init(scrollView: BackstageShelfScrollView, height: CGFloat, arrowYOffset: CGFloat, palette: GlassPalette) {
        self.shelfScroll = scrollView
        self.leftButton = ShelfArrowButton(symbol: "chevron.left", palette: palette)
        self.rightButton = ShelfArrowButton(symbol: "chevron.right", palette: palette)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        leftButton.translatesAutoresizingMaskIntoConstraints = false
        rightButton.translatesAutoresizingMaskIntoConstraints = false
        leftButton.alphaValue = 0
        rightButton.alphaValue = 0
        leftButton.isHidden = true
        rightButton.isHidden = true

        leftButton.onTap = { [weak self] in self?.stepScroll(direction: -1) }
        rightButton.onTap = { [weak self] in self?.stepScroll(direction: 1) }

        addSubview(leftButton)
        addSubview(rightButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            leftButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            leftButton.centerYAnchor.constraint(equalTo: centerYAnchor, constant: arrowYOffset),
            leftButton.widthAnchor.constraint(equalToConstant: 32),
            leftButton.heightAnchor.constraint(equalToConstant: 32),

            rightButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            rightButton.centerYAnchor.constraint(equalTo: centerYAnchor, constant: arrowYOffset),
            rightButton.widthAnchor.constraint(equalToConstant: 32),
            rightButton.heightAnchor.constraint(equalToConstant: 32),
        ])

        scrollView.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.handleHorizontalActivity()
        }
        scrollView.onScrollChanged = { [weak self] in
            self?.handleHorizontalActivity()
        }
    }

    deinit {
        hideTimer?.invalidate()
        if let boundsObserver {
            NotificationCenter.default.removeObserver(boundsObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingArea != nil { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateArrows(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateArrows(animated: true)
    }

    private func handleHorizontalActivity() {
        isActivelyScrolling = true
        updateArrows(animated: true)
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.isActivelyScrolling = false
            self.updateArrows(animated: true)
        }
    }

    private func stepScroll(direction: CGFloat) {
        let clip = shelfScroll.contentView
        let docW = shelfScroll.documentView?.frame.width ?? 0
        let maxX = max(0, docW - clip.bounds.width)
        guard maxX > 1 else { return }
        let step = max(180, floor(clip.bounds.width * 0.78))
        let targetX = min(max(0, clip.bounds.origin.x + direction * step), maxX)
        let targetOrigin = NSPoint(x: targetX, y: clip.bounds.origin.y)

        BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
        isActivelyScrolling = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(targetOrigin)
        }, completionHandler: { [weak self] in
            self?.shelfScroll.reflectScrolledClipView(clip)
            self?.updateArrows(animated: true)
        })
    }

    func updateArrows(animated: Bool) {
        let clip = shelfScroll.contentView.bounds
        let docW = shelfScroll.documentView?.frame.width ?? 0
        let maxX = max(0, docW - clip.width)
        let shouldShow = (isHovered || isActivelyScrolling) && maxX > 2
        let showLeft = shouldShow && clip.origin.x > 2
        let showRight = shouldShow && clip.origin.x < maxX - 2

        applyVisibility(leftButton, visible: showLeft, animated: animated)
        applyVisibility(rightButton, visible: showRight, animated: animated)
    }

    private func applyVisibility(_ button: NSView, visible: Bool, animated: Bool) {
        if visible && button.isHidden {
            button.alphaValue = 0
            button.isHidden = false
        }
        let target: CGFloat = visible ? 1.0 : 0.0
        if !animated {
            button.alphaValue = target
            button.isHidden = !visible
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            button.animator().alphaValue = target
        }, completionHandler: {
            if !visible { button.isHidden = true }
        })
    }
}

private final class ShelfArrowButton: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    var onTap: (() -> Void)?
    private let icon = NSImageView()
    private var trackingArea: NSTrackingArea?
    private let palette: GlassPalette

    init(symbol: String, palette: GlassPalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.24)).cgColor

        let vev = NSVisualEffectView(frame: .zero)
        vev.translatesAutoresizingMaskIntoConstraints = false
        vev.material = .hudWindow
        vev.blendingMode = .withinWindow
        vev.state = .active
        vev.appearance = NSAppearance(named: palette.appearanceName)
        addSubview(vev)
        NSLayoutConstraint.activate([
            vev.topAnchor.constraint(equalTo: topAnchor),
            vev.bottomAnchor.constraint(equalTo: bottomAnchor),
            vev.leadingAnchor.constraint(equalTo: leadingAnchor),
            vev.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        layer?.backgroundColor = (palette.isLight ? NSColor.white.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(0.45)).cgColor

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .bold))
        icon.contentTintColor = palette.textPrimary
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingArea != nil { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = (palette.isLight ? NSColor.white.withAlphaComponent(0.82) : NSColor.black.withAlphaComponent(0.68)).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = (palette.isLight ? NSColor.white.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(0.45)).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        // Swallow so it never drags the window
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            triggerGooeyPlayEffect(on: self, tint: palette.accent)
            onTap?()
        }
    }
}

private final class BackstageShelfScrollView: NSScrollView {
    override var mouseDownCanMoveWindow: Bool { false }
    private enum GestureAxis { case undecided, horizontal, vertical }
    private weak var motionStack: NSStackView?
    private var lockedAxis: GestureAxis = .undecided
    private var lastMomentumAxis: GestureAxis = .horizontal
    private var isDraggingShelf = false
    private var dragStartX: CGFloat = 0
    private var dragStartOriginX: CGFloat = 0
    var onScrollChanged: (() -> Void)?
    static var lastDragTime: CFTimeInterval = 0
    static var isSuppressingClick: Bool {
        CACurrentMediaTime() - lastDragTime < 0.25
    }

    func attachMotionStack(_ stack: NSStackView) {
        self.motionStack = stack
        horizontalScrollElasticity = .allowed
        verticalScrollElasticity = .none
        usesPredominantAxisScrolling = true
    }

    func beginCardDrag(with event: NSEvent) {
        isDraggingShelf = false
        dragStartX = convert(event.locationInWindow, from: nil).x
        dragStartOriginX = contentView.bounds.origin.x
    }

    @discardableResult
    func continueCardDrag(with event: NSEvent) -> Bool {
        let curX = convert(event.locationInWindow, from: nil).x
        let deltaX = curX - dragStartX
        if !isDraggingShelf && abs(deltaX) > 4 {
            isDraggingShelf = true
        }
        guard isDraggingShelf else { return false }
        let docW = documentView?.frame.width ?? 0
        let maxX = max(0, docW - contentView.bounds.width)
        guard maxX > 1 else { return false }
        BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
        let targetX = min(max(0, dragStartOriginX - deltaX), maxX)
        contentView.scroll(to: NSPoint(x: targetX, y: contentView.bounds.origin.y))
        reflectScrolledClipView(contentView)
        onScrollChanged?()
        NSCursor.closedHand.set()
        return true
    }

    func endCardDrag() {
        if isDraggingShelf {
            isDraggingShelf = false
            BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        beginCardDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if continueCardDrag(with: event) { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingShelf {
            endCardDrag()
            return
        }
        super.mouseUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        // Shift + vertical mouse wheel scrolls horizontally
        if event.modifierFlags.contains(.shift) && !event.hasPreciseScrollingDeltas && abs(event.scrollingDeltaY) > 0.01 && abs(event.scrollingDeltaX) < 0.01 {
            let docW = documentView?.frame.width ?? 0
            let maxX = max(0, docW - contentView.bounds.width)
            if maxX > 1 {
                let targetX = min(max(0, contentView.bounds.origin.x - event.scrollingDeltaY * 14), maxX)
                contentView.scroll(to: NSPoint(x: targetX, y: contentView.bounds.origin.y))
                reflectScrolledClipView(contentView)
                BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
                onScrollChanged?()
                return
            }
        }
        // Discrete mouse horizontal wheel (non-precise, no gesture phase): scroll directly without axis-lock jitter
        if !event.hasPreciseScrollingDeltas && event.phase.isEmpty && event.momentumPhase.isEmpty {
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if abs(dx) > 0.01 && abs(dx) >= abs(dy) {
                let docW = documentView?.frame.width ?? 0
                let maxX = max(0, docW - contentView.bounds.width)
                if maxX > 1 {
                    let targetX = min(max(0, contentView.bounds.origin.x - dx * 14), maxX)
                    contentView.scroll(to: NSPoint(x: targetX, y: contentView.bounds.origin.y))
                    reflectScrolledClipView(contentView)
                    BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
                    onScrollChanged?()
                    return
                }
            }
            nextResponder?.scrollWheel(with: event)
            return
        }
        // Momentum events stay strictly on whichever axis owned the gesture.
        if !event.momentumPhase.isEmpty {
            let routeSelf = (lastMomentumAxis == .horizontal)
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                lockedAxis = .undecided
            }
            if routeSelf {
                super.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
            return
        }

        let phase = event.phase
        if phase.isEmpty || phase.contains(.began) || phase.contains(.mayBegin) {
            lockedAxis = .undecided
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            let prev = lockedAxis
            lockedAxis = .undecided
            if prev == .vertical {
                nextResponder?.scrollWheel(with: event)
            } else {
                super.scrollWheel(with: event)
            }
            return
        }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if abs(dx) > 0.5 || abs(dy) > 0.5 {
            BackstageShelfScrollView.lastDragTime = CACurrentMediaTime()
        }
        let adx = abs(dx)
        let ady = abs(dy)

        if lockedAxis == .undecided && (adx > 0.25 || ady > 0.25) {
            if adx > ady * 1.15 {
                let clip = contentView.bounds
                let docW = documentView?.frame.width ?? 0
                let maxX = max(0, docW - clip.width)
                let canScrollHorizontally = maxX > 1 && (
                    (dx > 0 && clip.origin.x > 0.5) ||
                    (dx < 0 && clip.origin.x < maxX - 0.5)
                )
                lockedAxis = (canScrollHorizontally || ady < 0.25) ? .horizontal : .vertical
            } else {
                lockedAxis = .vertical
            }
            lastMomentumAxis = lockedAxis
        }

        let routeSelf = (lockedAxis == .horizontal)
        HubPerfLogger.logShelfScroll(
            scrollView: self,
            dx: dx,
            dy: dy,
            phase: phase.rawValue,
            momentum: event.momentumPhase.rawValue,
            precise: event.hasPreciseScrollingDeltas,
            routedToSelf: routeSelf,
            nextRespType: String(describing: type(of: nextResponder as AnyObject))
        )
        if routeSelf {
            super.scrollWheel(with: event)
        } else if lockedAxis == .vertical {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// Lightweight, throttled UI/scroll/hitch profiler writing directly to bridge_debug.log.
private enum HubPerfLogger {
    private static var lastMainScrollLog: CFTimeInterval = 0
    private static var lastMainOrigin: NSPoint = .zero
    private static var mainScrollEvents = 0
    private static var lastShelfLog: CFTimeInterval = 0
    private static var trackingRebuilds = 0
    private static var trackingWindowStart: CFTimeInterval = CACurrentMediaTime()
    private static var artCacheHits = 0
    private static var artDecodes = 0
    private static var artLastLog: CFTimeInterval = CACurrentMediaTime()
    private static var hitchTimer: Timer?
    private static var lastTickAt: CFTimeInterval = 0

    static func startHitchMonitor() {
        stopHitchMonitor()
    }

    static func stopHitchMonitor() {
        hitchTimer?.invalidate()
        hitchTimer = nil
    }

    static func recordTrackingAreaRebuild(_ owner: String) {
        trackingRebuilds += 1
        let now = CACurrentMediaTime()
        let elapsed = now - trackingWindowStart
        if elapsed >= 1.0 {
            if trackingRebuilds >= 8 {
                BridgeIssueLogger.shared.warn("HUB_PERF", String(format: "TRACKING_CHURN %d rebuilds in %.2fs (last=%@)", trackingRebuilds, elapsed, owner))
            }
            trackingRebuilds = 0
            trackingWindowStart = now
        }
    }

    static func recordArtworkCacheHit() {
        artCacheHits += 1
    }

    static func recordArtworkDecode(bytes: Int, size: NSSize, decodeMs: Double) {
        artDecodes += 1
        let now = CACurrentMediaTime()
        if decodeMs >= 12.0 || now - artLastLog >= 2.0 {
            BridgeIssueLogger.shared.info("HUB_ART", String(format: "DECODE %.1fms bytes=%dKB img=%.0fx%.0f totalDecodes=%d cacheHits=%d", decodeMs, bytes / 1024, size.width, size.height, artDecodes, artCacheHits))
            artLastLog = now
        }
    }

    static func logMainScroll(scrollView: NSScrollView, tab: Int) {
        mainScrollEvents += 1
        let now = CACurrentMediaTime()
        let clip = scrollView.contentView.bounds
        let doc = scrollView.documentView?.frame ?? .zero
        let dy = clip.origin.y - lastMainOrigin.y
        lastMainOrigin = clip.origin
        if now - lastMainScrollLog >= 0.25 {
            let maxY = max(0, doc.height - clip.height)
            BridgeIssueLogger.shared.info("HUB_SCROLL", String(format: "MAIN_SCROLL tab=%d y=%.1f/%.1f dy=%.1f events=%d clip=%.0fx%.0f doc=%.0fx%.0f tracking=%d", tab, clip.origin.y, maxY, dy, mainScrollEvents, clip.width, clip.height, doc.width, doc.height, trackingRebuilds))
            lastMainScrollLog = now
            mainScrollEvents = 0
        }
    }

    static func logShelfScroll(scrollView: NSScrollView, dx: CGFloat, dy: CGFloat, phase: UInt, momentum: UInt, precise: Bool, routedToSelf: Bool, nextRespType: String) {
        let now = CACurrentMediaTime()
        if now - lastShelfLog >= 0.20 || phase == 1 || phase == 4 {
            let clip = scrollView.contentView.bounds
            let doc = scrollView.documentView?.frame ?? .zero
            let maxX = max(0, doc.width - clip.width)
            BridgeIssueLogger.shared.info("HUB_SCROLL", String(format: "SHELF_WHEEL dx=%.2f dy=%.2f phase=%lu mom=%lu precise=%@ route=%@ x=%.1f/%.1f doc=%.0fx%.0f next=%@", dx, dy, phase, momentum, precise ? "1" : "0", routedToSelf ? "SELF" : "NEXT", clip.origin.x, maxX, doc.width, doc.height, nextRespType))
            lastShelfLog = now
        }
    }
}

private final class MoodChipButton: NSButton {
    private let onTap: () -> Void

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: ceil(base.width + 26), height: 30)
    }

    init(title: String, selected: Bool, palette: GlassPalette, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 15
        font = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        if selected {
            layer?.backgroundColor = palette.accent.cgColor
            contentTintColor = palette.onAccent
            layer?.borderWidth = 0
        } else {
            layer?.backgroundColor = palette.pillFill.cgColor
            contentTintColor = palette.textPrimary
            layer?.borderWidth = 0.6
            layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.12)).cgColor
        }
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        target = self
        action = #selector(fired)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
    @objc private func fired() { onTap() }
}

private final class AndroidStyleSwitch: NSControl {
    private var isOn: Bool
    private let palette: GlassPalette
    private let onToggle: (Bool) -> Void
    private let trackLayer = CALayer()
    private let knobLayer = CALayer()

    init(isOn: Bool, palette: GlassPalette, onToggle: @escaping (Bool) -> Void) {
        self.isOn = isOn
        self.palette = palette
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: 38, height: 22))
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        trackLayer.frame = CGRect(x: 0, y: 0, width: 38, height: 22)
        trackLayer.cornerRadius = 11
        trackLayer.borderWidth = 0.85
        layer?.addSublayer(trackLayer)

        knobLayer.frame = CGRect(x: 3, y: 3, width: 16, height: 16)
        knobLayer.cornerRadius = 8
        knobLayer.shadowColor = NSColor.black.cgColor
        knobLayer.shadowOpacity = 0.24
        knobLayer.shadowOffset = CGSize(width: 0, height: 1)
        knobLayer.shadowRadius = 1.6
        layer?.addSublayer(knobLayer)

        updateVisuals(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateVisuals(animated: Bool) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0))
        } else {
            CATransaction.setDisableActions(true)
        }
        trackLayer.backgroundColor = (isOn ? palette.switchOnTrack : palette.switchOffTrack).cgColor
        trackLayer.borderColor = (isOn ? NSColor.clear : palette.switchOffBorder).cgColor
        knobLayer.backgroundColor = (isOn ? palette.switchOnKnob : palette.switchOffKnob).cgColor
        knobLayer.frame.origin.x = isOn ? 19 : 3
        CATransaction.commit()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        isOn.toggle()
        updateVisuals(animated: true)
        onToggle(isOn)
    }
}

/// Aesthetic 1:1 square docked miniplayer card living cleanly at the bottom of the left sidebar.
/// Keeps album artwork sharp up top while wrapping the metadata, progress scrubber, and
/// transport controls inside a frosted Liquid Glass deck so everything stays super legible & easy to grab.
private final class SquareMiniPlayerCard: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    var onOpenMiniPlayer: (() -> Void)?
    private let artBox = NSView()
    private let artView = AspectFillArtworkView()
    private let fallbackIcon = NSImageView()
    private let titleLbl = NSTextField(labelWithString: "Nothing Playing")
    private let artistLbl = NSTextField(labelWithString: "Play something you love")
    private let prevBtn = HandCursorButton()
    private let playPauseBtn = HandCursorButton()
    private let nextBtn = HandCursorButton()
    private let seekBar = MiniSeekBar()
    private var currentDuration: Double = 0
    private var lastArtworkUrl: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Click to open miniplayer"
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor

        artBox.translatesAutoresizingMaskIntoConstraints = false
        artBox.toolTip = "Click to open fullscreen (Lyrics / Video)"
        artBox.wantsLayer = true
        artBox.layer?.cornerRadius = 10
        artBox.layer?.masksToBounds = true
        artBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        addSubview(artBox)

        fallbackIcon.translatesAutoresizingMaskIntoConstraints = false
        fallbackIcon.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .light))
        fallbackIcon.contentTintColor = NSColor.white.withAlphaComponent(0.35)
        artBox.addSubview(fallbackIcon)

        artView.translatesAutoresizingMaskIntoConstraints = false
        artBox.addSubview(artView)

        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.font = NSFont.systemFont(ofSize: 12.2, weight: .bold)
        titleLbl.textColor = .white
        titleLbl.lineBreakMode = .byTruncatingTail
        addSubview(titleLbl)

        artistLbl.translatesAutoresizingMaskIntoConstraints = false
        artistLbl.font = NSFont.systemFont(ofSize: 10.6, weight: .regular)
        artistLbl.textColor = NSColor.white.withAlphaComponent(0.68)
        artistLbl.lineBreakMode = .byTruncatingTail
        addSubview(artistLbl)

        seekBar.translatesAutoresizingMaskIntoConstraints = false
        seekBar.onSeek = { [weak self] fraction in
            guard let self, self.currentDuration > 0 else { return }
            NowPlayingManager.shared.seekRemote(to: fraction * self.currentDuration)
        }
        addSubview(seekBar)

        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 16
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)

        configureIconBtn(prevBtn, symbol: "backward.fill", size: 9.5, action: #selector(onPrev))
        configureIconBtn(nextBtn, symbol: "forward.fill", size: 9.5, action: #selector(onNext))

        playPauseBtn.translatesAutoresizingMaskIntoConstraints = false
        playPauseBtn.isBordered = false
        playPauseBtn.wantsLayer = true
        playPauseBtn.layer?.cornerRadius = 13
        playPauseBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
        playPauseBtn.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play/Pause")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold))
        playPauseBtn.contentTintColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        playPauseBtn.target = self
        playPauseBtn.action = #selector(onPlayPause)

        for b in [prevBtn, playPauseBtn, nextBtn] {
            controls.addArrangedSubview(b)
        }

        NSLayoutConstraint.activate([
            artBox.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            artBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            artBox.widthAnchor.constraint(equalToConstant: 46),
            artBox.heightAnchor.constraint(equalToConstant: 46),

            fallbackIcon.centerXAnchor.constraint(equalTo: artBox.centerXAnchor),
            fallbackIcon.centerYAnchor.constraint(equalTo: artBox.centerYAnchor),

            artView.topAnchor.constraint(equalTo: artBox.topAnchor),
            artView.bottomAnchor.constraint(equalTo: artBox.bottomAnchor),
            artView.leadingAnchor.constraint(equalTo: artBox.leadingAnchor),
            artView.trailingAnchor.constraint(equalTo: artBox.trailingAnchor),

            titleLbl.leadingAnchor.constraint(equalTo: artBox.trailingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            titleLbl.topAnchor.constraint(equalTo: artBox.topAnchor, constant: 6),

            artistLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
            artistLbl.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            artistLbl.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 2),

            seekBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            seekBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            seekBar.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -6),
            seekBar.heightAnchor.constraint(equalToConstant: 12),

            playPauseBtn.widthAnchor.constraint(equalToConstant: 26),
            playPauseBtn.heightAnchor.constraint(equalToConstant: 26),

            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            controls.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureIconBtn(_ btn: NSButton, symbol: String, size: CGFloat, action: Selector) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.isBordered = false
        btn.wantsLayer = true
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold))
        btn.contentTintColor = NSColor.white.withAlphaComponent(0.82)
        btn.target = self
        btn.action = action
        btn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    func update(state: PlaybackState, fallbackArtwork: NSImage?, palette: GlassPalette) {
        layer?.backgroundColor = palette.glassFill.cgColor
        layer?.borderColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.14)).cgColor
        artBox.layer?.backgroundColor = (palette.isLight ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.10)).cgColor
        fallbackIcon.contentTintColor = palette.textTertiary

        titleLbl.stringValue = state.title.isEmpty ? "Nothing Playing" : state.title
        titleLbl.textColor = palette.textPrimary
        artistLbl.stringValue = state.artist.isEmpty ? "Play something you love" : state.artist
        artistLbl.textColor = palette.textSecondary

        let symbolName = state.isPlaying ? "pause.fill" : "play.fill"
        playPauseBtn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold))
        playPauseBtn.layer?.backgroundColor = palette.accent.cgColor
        playPauseBtn.contentTintColor = palette.onAccent

        prevBtn.contentTintColor = palette.textPrimary
        nextBtn.contentTintColor = palette.textPrimary

        currentDuration = state.duration
        let progress = state.duration > 0 ? min(max(0, state.getAccurateTime() / state.duration), 1) : 0
        seekBar.update(progress: CGFloat(progress), trackColor: palette.textTertiary.withAlphaComponent(palette.isLight ? 0.22 : 0.28), fillColor: palette.accent)

        let url = state.artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            if url != lastArtworkUrl {
                lastArtworkUrl = url
                artView.identifier = NSUserInterfaceItemIdentifier(url)
                LiquidGlassDockWindowController.loadArtwork(urlString: url, into: artView)
            }
        } else if let fallbackArtwork {
            lastArtworkUrl = ""
            artView.identifier = nil
            artView.setImage(fallbackArtwork)
        } else {
            lastArtworkUrl = ""
            artView.identifier = nil
            artView.setImage(nil)
        }
    }

    @objc private func onPlayPause() {
        triggerGooeyPlayEffect(on: playPauseBtn, tint: playPauseBtn.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)) ?? .white)
        NowPlayingManager.shared.togglePlayPause()
    }
    private func animateSkipButton(_ btn: NSButton, direction: CGFloat) {
        guard let layer = btn.layer else { return }
        let bounce = CAKeyframeAnimation(keyPath: "transform.scale")
        bounce.values = [1.0, 0.80, 1.12, 1.0]
        bounce.keyTimes = [0, 0.25, 0.65, 1.0]
        bounce.duration = 0.28
        bounce.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let nudge = CAKeyframeAnimation(keyPath: "transform.translation.x")
        nudge.values = [0, direction * 4.5, 0]
        nudge.keyTimes = [0, 0.35, 1.0]
        nudge.duration = 0.28
        nudge.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let group = CAAnimationGroup()
        group.animations = [bounce, nudge]
        group.duration = 0.28
        layer.add(group, forKey: "skipPulse")
    }

    @objc private func onPrev() {
        animateSkipButton(prevBtn, direction: -1)
        NowPlayingManager.shared.previousTrack()
    }
    @objc private func onNext() {
        animateSkipButton(nextBtn, direction: 1)
        NowPlayingManager.shared.nextTrack()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard bounds.contains(pt) else { return }
        let interactiveControls: [NSView] = [seekBar, prevBtn, playPauseBtn, nextBtn]
        for ctrl in interactiveControls {
            let pInCtrl = ctrl.convert(event.locationInWindow, from: nil)
            if ctrl.bounds.contains(pInCtrl) { return }
        }
        let pInArt = artBox.convert(event.locationInWindow, from: nil)
        if artBox.bounds.contains(pInArt) {
            HeroVideoOverlayView.shared.toggleFullscreen()
            return
        }
        onOpenMiniPlayer?()
    }
}

private final class MiniSeekBar: NSView {
    var onSeek: ((Double) -> Void)?
    private var progress: CGFloat = 0
    private var trackColor: NSColor = NSColor.white.withAlphaComponent(0.22)
    private var fillColor: NSColor = .white
    private var isHovered = false
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func update(progress: CGFloat, trackColor: NSColor, fillColor: NSColor) {
        if !isDragging {
            self.progress = min(max(0, progress), 1)
        }
        self.trackColor = trackColor
        self.fillColor = fillColor
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        updateProgress(with: event, commit: false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        updateProgress(with: event, commit: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        updateProgress(with: event, commit: true)
    }

    private func updateProgress(with event: NSEvent, commit: Bool) {
        let pt = convert(event.locationInWindow, from: nil)
        let frac = bounds.width > 0 ? min(max(0, pt.x / bounds.width), 1) : 0
        progress = frac
        needsDisplay = true
        if commit {
            onSeek?(Double(frac))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let h: CGFloat = (isHovered || isDragging) ? 4.5 : 3.0
        let y = (bounds.height - h) / 2.0
        let trackRect = NSRect(x: 0, y: y, width: bounds.width, height: h)
        let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: h / 2.0, yRadius: h / 2.0)
        trackColor.setFill()
        trackPath.fill()

        let fillW = max(progress > 0 ? h : 0, bounds.width * progress)
        if fillW > 0 {
            let fillRect = NSRect(x: 0, y: y, width: min(fillW, bounds.width), height: h)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: h / 2.0, yRadius: h / 2.0)
            fillColor.setFill()
            fillPath.fill()
        }
    }
}

private class HandCursorButton: NSButton {
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

private final class SidebarActionButton: NSView {
    var actionTag: Int = 0
    private let onTap: () -> Void
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let customTint: NSColor?
    private var trackingArea: NSTrackingArea?
    private var currentPalette: GlassPalette?

    init(symbol: String, title: String, tint: NSColor? = nil, height: CGFloat = 32, onTap: @escaping () -> Void) {
        self.onTap = onTap
        self.customTint = tint
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold))
        iconView.contentTintColor = tint ?? NSColor.labelColor.withAlphaComponent(0.78)
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 13.0, weight: .medium)
        titleLabel.textColor = tint ?? NSColor.labelColor.withAlphaComponent(0.86)
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingArea != nil { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func applyPalette(_ p: GlassPalette) {
        self.currentPalette = p
        iconView.contentTintColor = customTint ?? p.textSecondary
        titleLabel.textColor = customTint ?? p.textPrimary
    }

    override func mouseEntered(with event: NSEvent) {
        if let customTint {
            layer?.backgroundColor = customTint.withAlphaComponent(0.12).cgColor
        } else {
            layer?.backgroundColor = (currentPalette?.hoverFill ?? NSColor.black.withAlphaComponent(0.08)).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseUp(with event: NSEvent) {
        if BackstageShelfScrollView.isSuppressingClick { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onTap()
        }
    }
}

private final class SidebarNavButton: NSView {
    let tab: LiquidGlassDockWindowController.Tab
    private let onSelect: (LiquidGlassDockWindowController.Tab) -> Void
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isSelected = false
    private var isHovered = false
    private var currentPalette: GlassPalette?

    init(tab: LiquidGlassDockWindowController.Tab, onSelect: @escaping (LiquidGlassDockWindowController.Tab) -> Void) {
        self.tab = tab
        self.onSelect = onSelect
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 34).isActive = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = tab.title
        titleLabel.font = NSFont.systemFont(ofSize: 13.2, weight: .semibold)
        addSubview(titleLabel)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        badgeLabel.isHidden = true
        addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeLabel.leadingAnchor, constant: -6),

            badgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setBadge(_ text: String?) {
        if let text, !text.isEmpty {
            badgeLabel.stringValue = text
            badgeLabel.isHidden = false
        } else {
            badgeLabel.isHidden = true
        }
    }

    func updateStyle(selected: Bool, palette: GlassPalette) {
        self.isSelected = selected
        self.currentPalette = palette
        applyBackground()
        let tint = selected ? palette.textPrimary : palette.textSecondary
        iconView.contentTintColor = selected ? palette.accent : tint
        titleLabel.textColor = tint
        badgeLabel.textColor = selected ? palette.textSecondary : palette.textTertiary
    }

    private func applyBackground() {
        guard let p = currentPalette else { return }
        if isSelected {
            layer?.backgroundColor = p.navSelectedFill.cgColor
            layer?.borderWidth = 0.65
            layer?.borderColor = (p.isLight ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.14)).cgColor
        } else if isHovered {
            layer?.backgroundColor = p.hoverFill.cgColor
            layer?.borderWidth = 0
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyBackground()
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect(tab) }
    }
}

private final class SidebarIconButton: NSButton {
    var onTap: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var baseFill: NSColor = .clear
    private var hoverFill: NSColor = .clear

    init(symbol: String, tooltip: String) {
        super.init(frame: .zero)
        title = ""
        toolTip = tooltip
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.borderWidth = 0.6
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 36).isActive = true
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        target = self
        action = #selector(fired)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyPalette(_ p: GlassPalette, customTint: NSColor? = nil) {
        baseFill = p.pillFill
        hoverFill = p.navSelectedFill
        layer?.backgroundColor = baseFill.cgColor
        layer?.borderColor = (p.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.12)).cgColor
        contentTintColor = customTint ?? p.textPrimary
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = hoverFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = baseFill.cgColor
    }

    @objc private func fired() { onTap?() }
}

private final class ActionPillButton: NSButton {
    var onTap: (() -> Void)?
    private let filled: Bool
    private let customTint: NSColor?
    private let hasText: Bool

    override var intrinsicContentSize: NSSize {
        if !hasText {
            // Fixed square so icon-only buttons are always pixel-perfect circles, never ovals.
            return NSSize(width: 28, height: 28)
        }
        let base = super.intrinsicContentSize
        // Generous horizontal padding so AppKit borderless image+title buttons NEVER clip text.
        return NSSize(width: max(68, ceil(base.width + 26)), height: 28)
    }

    override var alignmentRectInsets: NSEdgeInsets {
        hasText ? super.alignmentRectInsets : NSEdgeInsetsZero
    }

    override func layout() {
        super.layout()
        if !hasText {
            let side = min(bounds.width, bounds.height)
            layer?.cornerCurve = .circular
            layer?.cornerRadius = side / 2.0
            layer?.masksToBounds = true
        }
    }

    init(title: String, symbol: String, filled: Bool, customTint: NSColor? = nil) {
        self.filled = filled
        self.customTint = customTint
        self.hasText = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = hasText ? .rounded : .shadowlessSquare
        wantsLayer = true
        layer?.cornerCurve = hasText ? .continuous : .circular
        layer?.cornerRadius = hasText ? 8 : 14
        layer?.masksToBounds = true
        font = NSFont.systemFont(ofSize: 12.0, weight: .medium)
        imagePosition = hasText ? .imageLeading : .imageOnly
        imageScaling = .scaleProportionallyDown
        imageHugsTitle = hasText
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        if !hasText {
            setContentHuggingPriority(.required, for: .vertical)
            setContentCompressionResistancePriority(.required, for: .vertical)
        }
        if hasText {
            heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        target = self
        action = #selector(fired)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyPalette(_ p: GlassPalette) {
        let fg: NSColor
        if filled {
            layer?.backgroundColor = p.accent.cgColor
            layer?.borderWidth = 0
            fg = p.onAccent
        } else {
            layer?.backgroundColor = p.pillFill.cgColor
            layer?.borderWidth = 0.65
            layer?.borderColor = (p.isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor.white.withAlphaComponent(0.14)).cgColor
            fg = customTint ?? p.textPrimary
        }
        contentTintColor = fg
        if hasText {
            let f = font ?? NSFont.systemFont(ofSize: 12.0, weight: .medium)
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: fg,
                .font: f,
            ])
        }
    }

    @objc private func fired() { onTap?() }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

private final class TextActionButton: NSButton {
    private let onTap: () -> Void

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: ceil(base.width + 8), height: max(22, ceil(base.height + 2)))
    }

    init(title: String, tint: NSColor, onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        contentTintColor = tint
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        target = self
        action = #selector(fired)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
    @objc private func fired() { onTap() }
}

private final class InteractiveMediaRow: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    private let onTap: () -> Void
    private let onPlayTap: (() -> Void)?
    private let palette: GlassPalette
    private var trackingArea: NSTrackingArea?
    private let playButton: HandCursorButton?
    private var pendingSingleTap: DispatchWorkItem?
    private var didOpenMenuOnDown = false
    var onContextMenu: ((NSEvent?) -> Void)?

    init(icon: String, title: String, subtitle: String, artworkUrl: String, trailingText: String?, showPlayButton: Bool, palette: GlassPalette, onTap: @escaping () -> Void, onPlayTap: (() -> Void)?) {
        self.onTap = onTap
        self.onPlayTap = onPlayTap
        self.palette = palette
        if showPlayButton {
            let b = HandCursorButton()
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 14
            b.layer?.backgroundColor = palette.pillFill.cgColor
            b.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold))
            b.contentTintColor = palette.textPrimary
            b.translatesAutoresizingMaskIntoConstraints = false
            self.playButton = b
        } else {
            self.playButton = nil
        }
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 48).isActive = true

        let thumbBox = NSView()
        thumbBox.translatesAutoresizingMaskIntoConstraints = false
        thumbBox.wantsLayer = true
        thumbBox.layer?.cornerRadius = 6
        thumbBox.layer?.masksToBounds = true
        thumbBox.layer?.backgroundColor = palette.pillFill.cgColor
        addSubview(thumbBox)

        let iv = NSImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        iv.contentTintColor = palette.textSecondary
        thumbBox.addSubview(iv)

        let artView = AspectFillArtworkView()
        artView.translatesAutoresizingMaskIntoConstraints = false
        artView.identifier = NSUserInterfaceItemIdentifier(artworkUrl.trimmingCharacters(in: .whitespacesAndNewlines))
        thumbBox.addSubview(artView)
        if !artworkUrl.isEmpty {
            LiquidGlassDockWindowController.loadArtwork(urlString: artworkUrl, into: artView)
        }

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1.5
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let t = NSTextField(labelWithString: title)
        t.font = NSFont.systemFont(ofSize: 13.4, weight: .medium)
        t.textColor = palette.textPrimary
        t.lineBreakMode = .byTruncatingTail
        let s = NSTextField(labelWithString: subtitle)
        s.font = NSFont.systemFont(ofSize: 11.4, weight: .regular)
        s.textColor = palette.textSecondary
        s.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(t)
        textStack.addArrangedSubview(s)
        addSubview(textStack)

        var trailingRef: NSLayoutXAxisAnchor = trailingAnchor
        var trailingConst: CGFloat = -14
        if let pb = playButton {
            pb.target = self
            pb.action = #selector(onPlayFired)
            addSubview(pb)
            NSLayoutConstraint.activate([
                pb.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
                pb.centerYAnchor.constraint(equalTo: centerYAnchor),
                pb.widthAnchor.constraint(equalToConstant: 28),
                pb.heightAnchor.constraint(equalToConstant: 28),
            ])
            trailingRef = pb.leadingAnchor
            trailingConst = -10
        } else if let trailingText, !trailingText.isEmpty {
            let dur = NSTextField(labelWithString: trailingText)
            dur.font = NSFont.monospacedDigitSystemFont(ofSize: 11.2, weight: .medium)
            dur.textColor = palette.textTertiary
            dur.translatesAutoresizingMaskIntoConstraints = false
            addSubview(dur)
            NSLayoutConstraint.activate([
                dur.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15),
                dur.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            trailingRef = dur.leadingAnchor
            trailingConst = -10
        }

        NSLayoutConstraint.activate([
            thumbBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            thumbBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbBox.widthAnchor.constraint(equalToConstant: 36),
            thumbBox.heightAnchor.constraint(equalToConstant: 36),

            iv.centerXAnchor.constraint(equalTo: thumbBox.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: thumbBox.centerYAnchor),

            artView.topAnchor.constraint(equalTo: thumbBox.topAnchor),
            artView.bottomAnchor.constraint(equalTo: thumbBox.bottomAnchor),
            artView.leadingAnchor.constraint(equalTo: thumbBox.leadingAnchor),
            artView.trailingAnchor.constraint(equalTo: thumbBox.trailingAnchor),

            textStack.leadingAnchor.constraint(equalTo: thumbBox.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingRef, constant: trailingConst),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func onPlayFired() {
        if let pb = playButton {
            triggerGooeyPlayEffect(on: pb, tint: palette.accent)
        }
        onPlayTap?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // `.inVisibleRect` automatically tracks scroll clipping — installing once eliminates 550+/s churn!
        if trackingArea != nil { return }
        HubPerfLogger.recordTrackingAreaRebuild(String(describing: type(of: self)))
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = palette.hoverFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) {
        didOpenMenuOnDown = false
        if event.modifierFlags.contains(.control), let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            didOpenMenuOnDown = true
            onContextMenu(event)
            return
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        pendingSingleTap?.cancel()
        pendingSingleTap = nil
        if let onContextMenu {
            onContextMenu(event)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didOpenMenuOnDown { didOpenMenuOnDown = false; return }
        let pt = convert(event.locationInWindow, from: nil)
        if let pb = playButton, pb.frame.contains(pt) { return }
        if event.clickCount >= 2, let onContextMenu {
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
            onContextMenu(event)
            return
        }
        if bounds.contains(pt) {
            if onContextMenu != nil {
                pendingSingleTap?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingSingleTap = nil
                    self.onTap()
                }
                pendingSingleTap = work
                DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.22), execute: work)
            } else {
                onTap()
            }
        }
    }
}

private final class MenuClosureItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
        if let symbol {
            self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() {
        handler()
    }
}

// MARK: - Interactive 10-Band EQ Curve Canvas & Preamp Slider (RoidMooziac EqPlot Port)

private final class ClosureSlider: NSSlider {
    private let handler: (Double) -> Void

    init(min: Double, max: Double, value: Double, onChange: @escaping (Double) -> Void) {
        self.handler = onChange
        super.init(frame: .zero)
        minValue = min
        maxValue = max
        doubleValue = value
        isContinuous = true
        target = self
        action = #selector(valueChanged)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func valueChanged() {
        handler(doubleValue)
    }
}

private final class EqualizerCurveView: NSView {
    var onGainsChanged: (([Float]) -> Void)?
    private var gains: [Float]
    private var isEQEnabled: Bool
    private var palette: GlassPalette
    private var lastBandIndex: Int = -1
    private var activeBandIndex: Int = -1

    private let plotTopInset: CGFloat = 20
    private let plotBottomInset: CGFloat = 40

    init(gains: [Float], enabled: Bool, palette: GlassPalette) {
        self.gains = gains
        self.isEQEnabled = enabled
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateGains(_ newGains: [Float], enabled: Bool) {
        self.gains = newGains
        self.isEQEnabled = enabled
        needsDisplay = true
    }

    private func bandStep() -> CGFloat {
        max(1, bounds.width) / CGFloat(EqualizerEngine.bandCount)
    }

    private func plotHeight() -> CGFloat {
        max(1, bounds.height - plotTopInset - plotBottomInset)
    }

    private func bandX(_ idx: Int) -> CGFloat {
        bandStep() * (CGFloat(idx) + 0.5)
    }

    private func yForDB(_ db: Float) -> CGFloat {
        // Non-flipped AppKit coordinates: +12 dB at top, -12 dB at bottom
        let frac = CGFloat((db + EqualizerEngine.maxDB) / (2.0 * EqualizerEngine.maxDB))
        return plotBottomInset + plotHeight() * min(max(0, frac), 1)
    }

    private func dbForY(_ y: CGFloat) -> Float {
        let frac = Float((y - plotBottomInset) / plotHeight())
        let clamped = min(max(0, frac), 1)
        let raw = (clamped * 2.0 - 1.0) * EqualizerEngine.maxDB
        return (raw * 2.0).rounded() / 2.0
    }

    private func bandForX(_ x: CGFloat) -> Int {
        let idx = Int(x / bandStep())
        return min(max(0, idx), EqualizerEngine.bandCount - 1)
    }

    private func smoothCurveY(at x: CGFloat) -> CGFloat {
        let index = min(max(0, x / bandStep() - 0.5), CGFloat(gains.count - 1))
        let left = Int(index)
        let right = min(left + 1, gains.count - 1)
        let t = Float(index - CGFloat(left))
        let smooth = t * t * (3.0 - 2.0 * t)
        let interp = gains[left] + (gains[right] - gains[left]) * smooth
        return yForDB(interp)
    }

    private func handlePointer(_ event: NSEvent, isStart: Bool) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = bandForX(pt.x)
        let gain = dbForY(pt.y)
        if !isStart && lastBandIndex >= 0 && abs(idx - lastBandIndex) > 1 {
            // Interpolate intermediate bands during fast horizontal strokes (matches Android EqPlot.stroke)
            let startGain = gains[lastBandIndex]
            let lo = min(lastBandIndex, idx)
            let hi = max(lastBandIndex, idx)
            for i in (lo + 1)..<hi {
                let frac = Float(i - lastBandIndex) / Float(idx - lastBandIndex)
                gains[i] = ((startGain + (gain - startGain) * frac) * 2.0).rounded() / 2.0
            }
        }
        gains[idx] = gain
        lastBandIndex = idx
        activeBandIndex = idx
        needsDisplay = true
        onGainsChanged?(gains)
    }

    override func mouseDown(with event: NSEvent) {
        handlePointer(event, isStart: true)
    }

    override func mouseDragged(with event: NSEvent) {
        handlePointer(event, isStart: false)
    }

    override func mouseUp(with event: NSEvent) {
        lastBandIndex = -1
        activeBandIndex = -1
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 10, bounds.height > 60 else { return }

        let accent = isEQEnabled ? palette.accent : palette.textTertiary
        let gridColor = palette.divider

        // 1. Horizontal dB guide lines (+12, +6, 0, -6, -12)
        for db in [Float(12), 6, 0, -6, -12] {
            let y = yForDB(db)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: y))
            line.line(to: NSPoint(x: bounds.width, y: y))
            line.lineWidth = (db == 0) ? 1.0 : 0.6
            (db == 0 ? palette.textTertiary.withAlphaComponent(0.35) : gridColor).setStroke()
            line.stroke()
        }

        // 2. Vertical subtle stems at each band
        for i in 0..<EqualizerEngine.bandCount {
            let x = bandX(i)
            let stem = NSBezierPath()
            stem.move(to: NSPoint(x: x, y: plotBottomInset))
            stem.line(to: NSPoint(x: x, y: bounds.height - plotTopInset))
            stem.lineWidth = 0.5
            gridColor.withAlphaComponent(0.45).setStroke()
            stem.stroke()
        }

        // 3. Build smooth curve + filled area down to 0 dB center line
        let curve = NSBezierPath()
        let fill = NSBezierPath()
        let zeroY = yForDB(0)
        let samples = max(80, Int(bounds.width / 3))
        for s in 0...samples {
            let x = bounds.width * CGFloat(s) / CGFloat(samples)
            let y = smoothCurveY(at: x)
            if s == 0 {
                curve.move(to: NSPoint(x: x, y: y))
                fill.move(to: NSPoint(x: x, y: zeroY))
                fill.line(to: NSPoint(x: x, y: y))
            } else {
                curve.line(to: NSPoint(x: x, y: y))
                fill.line(to: NSPoint(x: x, y: y))
            }
        }
        fill.line(to: NSPoint(x: bounds.width, y: zeroY))
        fill.close()

        let grad = NSGradient(starting: accent.withAlphaComponent(isEQEnabled ? 0.30 : 0.12), ending: accent.withAlphaComponent(0.02))
        grad?.draw(in: fill, angle: -90)

        curve.lineWidth = 2.6
        curve.lineCapStyle = .round
        curve.lineJoinStyle = .round
        accent.setStroke()
        curve.stroke()

        // 4. Draggable band nodes + frequency / dB labels
        let freqAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: palette.textSecondary,
        ]
        let dbAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: isEQEnabled ? palette.textPrimary : palette.textTertiary,
        ]
        for i in 0..<EqualizerEngine.bandCount {
            let x = bandX(i)
            let y = yForDB(gains[i])
            let isHot = (i == activeBandIndex)
            let r: CGFloat = isHot ? 8.0 : 6.0

            if isHot {
                let halo = NSBezierPath(ovalIn: NSRect(x: x - 14, y: y - 14, width: 28, height: 28))
                accent.withAlphaComponent(0.24).setFill()
                halo.fill()
            }

            let dot = NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            accent.setFill()
            dot.fill()

            let innerR = r * 0.45
            let inner = NSBezierPath(ovalIn: NSRect(x: x - innerR, y: y - innerR, width: innerR * 2, height: innerR * 2))
            (palette.isLight ? NSColor.white : NSColor(calibratedWhite: 0.10, alpha: 1.0)).setFill()
            inner.fill()

            let fStr = NSAttributedString(string: EqualizerEngine.labels[i], attributes: freqAttrs)
            let fSz = fStr.size()
            fStr.draw(at: NSPoint(x: x - fSz.width / 2, y: 18))

            let gText = String(format: "%+.0f", gains[i])
            let gStr = NSAttributedString(string: gText == "+0" || gText == "-0" ? "0" : gText, attributes: dbAttrs)
            let gSz = gStr.size()
            gStr.draw(at: NSPoint(x: x - gSz.width / 2, y: 3))
        }
    }
}
