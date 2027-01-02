import AppKit
import QuartzCore
import ImageIO

protocol DynamicIslandPlayerViewDelegate: AnyObject {
    func dynamicIslandDidSearch(query: String)
    func dynamicIslandDidSelectTrack(videoId: String, title: String, artist: String)
    func dynamicIslandDidTapPlayPause()
    func dynamicIslandDidTapNext()
    func dynamicIslandDidTapPrevious()
    func dynamicIslandDidTapShuffle()
    func dynamicIslandDidTapRepeat()
    func dynamicIslandDidSeek(to seconds: Double)
    func dynamicIslandDidTapWebBrowser()
    func dynamicIslandDidTapResetPosition()
    func dynamicIslandDidTapOfflineLibrary()
    func dynamicIslandDidTapPlaylistLibrary(playlistID: String?)
    func dynamicIslandDidToggleExpanded(expanded: Bool)
    func dynamicIslandDidToggleVisualStage(isActive: Bool, hostView: NSView?)
    func dynamicIslandDidToggleHeroIdle(isIdle: Bool)
}

class DynamicIslandPlayerView: NSView, NSSearchFieldDelegate, NSControlTextEditingDelegate {
    /// Height of the expanded artwork / video / lyrics frame (width stays the full 360 pt pill).
    /// Lower = shorter frame, more of the video's top/bottom black bars are cropped.
    /// Everything that sizes the window for the expanded view derives from this one value.
    static let heroVisualHeight: CGFloat = 164
    /// Height of everything below the frame (title, waveform, controls) while controls are visible.
    static let heroControlsExtraHeight: CGFloat = 128

    weak var delegate: DynamicIslandPlayerViewDelegate?
    
    let containerPill = PillContainerView()
    
    let heroVisualContainer = NSView()
    let heroAmbientImageView = NSImageView()
    let heroWebHostView = NSView()
    let heroOverlayView = ViewOnlyOverlayView()
    let heroLyricsView = HeroLyricsView()
    let heroModeToggleIconButton = ReactiveIconButton()
    let heroFullscreenIconButton = ReactiveIconButton()
    let heroTrimmerOverlay = HeroArtworkTrimmerOverlay()
    private var lastLyricsTrackKey: String = ""

    var collapsedHeroConstraints: [NSLayoutConstraint] = []
    var expandedHeroConstraints: [NSLayoutConstraint] = []
    public var isHeroArtworkExpanded: Bool = false
    public var isHeroTrimmerActive: Bool = false
    public private(set) var isHeroControlsHidden: Bool = false
    private var heroIdleTimer: Timer?
    private var heroTrackingArea: NSTrackingArea?
    private var heroExpandedBottomConstraint: NSLayoutConstraint?
    private var heroIdleBottomConstraint: NSLayoutConstraint?
    private var lastMouseScreenLocation: NSPoint = .zero

    let artworkImageView = InteractiveArtworkImageView()
    let titleLabel = NSTextField(labelWithString: "Not Playing")
    let artistLabel = NSTextField(labelWithString: "YouTube Music")
    let textStack = NSStackView()
    let jamBadgeButton = ReactiveIconButton()
    let jamTopButton = ReactiveIconButton()
    let hqBadgeLabel = NSTextField(labelWithString: "HQ")
    
    let addToPlaylistButton = ReactiveIconButton()
    let previousButton = ReactiveIconButton()
    let playPauseButton = ReactiveIconButton()
    let nextButton = ReactiveIconButton()
    let repeatButton = ReactiveIconButton()
    let likeButton = ReactiveIconButton()
    let searchIconButton = ReactiveIconButton()
    let downloadButton = CircularProgressDownloadButton()
    let hubWindowButton = ReactiveIconButton()
    let browserButton = ReactiveIconButton()
    let fullScreenButton = ReactiveIconButton()
    let topRightStack = NSStackView()
    let visualEffectBackdrop = NSVisualEffectView()
    let glassSheenLayer = CAGradientLayer()
    let cylindricalLensLayer = CAGradientLayer()
    var isLiked: Bool = false
    var repeatMode: RepeatMode = .off

    public enum ActiveSettingsMode {
        case preferences
        case playlist
        case search
        case visual
    }
    public var activeSettingsMode: ActiveSettingsMode = .preferences

    public enum LibraryTab: Int, CaseIterable {
        case playlists = 0
        case likedSongs = 1
        case history = 2
        case upNext = 3
        case listenAlong = 4

        public var title: String {
            switch self {
            case .playlists: return "Playlists"
            case .likedSongs: return "Liked Songs"
            case .history: return "History"
            case .upNext: return "Up Next"
            case .listenAlong: return "Lounge"
            }
        }

        public var symbol: String {
            switch self {
            case .playlists: return "music.note"
            case .likedSongs: return "heart"
            case .history: return "clock"
            case .upNext: return "list.bullet"
            case .listenAlong: return "headphones"
            }
        }
    }

    public enum HistorySubTab: Int {
        case history = 0
        case downloads = 1
    }

    public var activeLibraryTab: LibraryTab = .playlists
    public var activeHistorySubTab: HistorySubTab = .history

    var containerPillBottomCollapsedConstraint: NSLayoutConstraint?
    var containerPillBottomSettingsConstraint: NSLayoutConstraint?
    var settingsContainerHeightConstraint: NSLayoutConstraint?

    var isSettingsExpanded: Bool = false
    let settingsContainerView = NSView()
    let settingsHeaderLabel = NSTextField(labelWithString: "SETTINGS & OPTIONS")

    let themeSlider = LiquidGlassSegmentedSlider()

    let themeSectionLabel = NSTextField(labelWithString: "PLAYER THEME")
    let playlistSectionLabel = NSTextField(labelWithString: "ADD CURRENT TRACK TO PLAYLIST")
    let libraryNavContainer = NSView()
    let libraryNavStack = NSStackView()
    var libraryNavButtons: [LibraryNavButton] = []
    let librarySectionHeaderLabel = NSTextField(labelWithString: "YOUR PLAYLISTS")
    var playlistCreateFooterButton: NSButton?
    var isPlaylistCreateOpen: Bool = false
    var playlistSearchWidthAnchor: NSLayoutConstraint?
    var playlistCreateWidthAnchor: NSLayoutConstraint?
    let downloadsPlayAllButton = ReactiveIconButton()
    let downloadsShuffleButton = ReactiveIconButton()
    let likedPlayAllButton = ReactiveIconButton()
    let likedShuffleButton = ReactiveIconButton()
    let historyPlayAllButton = ReactiveIconButton()
    let historyShuffleButton = ReactiveIconButton()
    let upNextJamButton = ReactiveIconButton()
    let upNextSaveButton = ReactiveIconButton()
    let upNextRadioButton = ReactiveIconButton()
    var upNextEntries: [UpNextEntry] = []
    var upNextRenderedSignature: String = ""
    var upNextLoadToken: Int = 0
    var upNextTimer: Timer?
    var isJamSetupExpanded: Bool = false
    var isJamCreatingRoom: Bool = false
    var jamSetupErrorText: String? = nil
    weak var jamJoinInputField: NSTextField?
    weak var jamNameInputField: NSTextField?
    weak var jamQueueSearchField: NSTextField?
    var jamQueueSearchQuery: String = ""
    var jamQueueSearchResults: [YTMClient.Track] = []
    var jamQueueSearchDebounce: DispatchWorkItem?
    var jamQueueSearchRequest: YTMClient.RequestToken?
    var jamQueueSearchToken: Int = 0
    let loungeFooterBar = NSView()
    let loungeFooterStack = NSStackView()
    let loungePinnedHeaderStack = NSStackView()
    var loungeFooterSkipButton: NSButton?
    var playlistScrollBottomToSubView: NSLayoutConstraint?
    var playlistScrollBottomToFooter: NSLayoutConstraint?
    let playlistsStackView = NSStackView()
    let detailStackView = NSStackView()
    let playlistDetailBackButton = ReactiveIconButton()
    let playlistDetailPlayAllButton = ReactiveIconButton()
    let playlistDetailShuffleButton = ReactiveIconButton()
    let playlistDetailDownloadAllButton = ReactiveIconButton()
    let playlistDetailCreateButton = ReactiveIconButton()
    let playlistImportButton = ReactiveIconButton()
    let playlistDetailExportButton = ReactiveIconButton()
    let playlistDetailRenameButton = ReactiveIconButton()
    let playlistDetailDeleteButton = ReactiveIconButton()
    let playlistDetailAddButton = ReactiveIconButton()
    let playlistSearchToggleButton = ReactiveIconButton()
    let playlistBulkDeleteButton = ReactiveIconButton()
    let playlistSelectionDoneButton = ReactiveIconButton()
    var isPlaylistSelectionMode: Bool = false
    var selectedPlaylistIDs: Set<String> = []
    var isPlaylistSearchActive: Bool = false
    var searchFieldStateToken: Int = 0
    var searchDebounce: DispatchWorkItem?
    var searchResultsToken = 0
    var liveSearchRequest: YTMClient.RequestToken?
    var searchResultsStack: NSStackView?
    var searchResultsStatusLabel: NSTextField?
    var createFieldStateToken: Int = 0
    var playlistBuildToken = 0
    var pendingRowBuilders: [() -> NSView] = []
    var pendingRowItemIDs: [String] = []
    var playlistBuildStack: NSStackView?
    var playlistBuildChunkIndex = 0
    var playlistsStackTopConstraint: NSLayoutConstraint?
    var detailStackTopConstraint: NSLayoutConstraint?
    var playlistActiveStackTopConstraint: NSLayoutConstraint?
    var playlistWindowHeightConstraint: NSLayoutConstraint?
    var playlistMountedRows: [Int: NSView] = [:]
    var playlistRowHeight: CGFloat = 40
    var playlistWindowBuffer: CGFloat = 1.0
    var playlistIsReordering = false
    let inlineCreateContainer = NSView()
    let inlineCreateTextField = NSTextField()
    var playlistSearchField: GlassSearchField?
    var playlistScrollView: NSScrollView?
    var playlistActionRowStack: NSStackView?
    var playlistDedicatedActionRow: NSView?
    var playlistHeaderStack: NSStackView?
    var playlistDetailMode: PlaylistRecord?
    var playlistAddMode: Bool = false
    let featuresSectionLabel = NSTextField(labelWithString: "FEATURES")
    let settingsDivider = NSView()
    var featureIconViews: [NSImageView] = []
    var featureTitleLabels: [NSTextField] = []
    var featureDescLabels: [NSTextField] = []
    var featureChevronViews: [NSImageView] = []
    var featureRowContainers: [NSView] = []

    var masterGesturesToggle = NativeCapsuleToggleView()
    var loudnessToggle = NativeCapsuleToggleView()
    var appVolumeToggle: NativeCapsuleToggleView { loudnessToggle }
    var lyricsToggle = NativeCapsuleToggleView()
    var discordToggle = NativeCapsuleToggleView()
    var settingsVersionLabel: NSTextField?
    var settingsRateButton: SettingsLinkButton?
    var settingsSupportButton: SettingsLinkButton?
    var loungeLobbyUtilityBar: NSView?
    var loungeVersionLabel: NSTextField?
    var loungeRateButton: SettingsLinkButton?
    var loungeSupportButton: SettingsLinkButton?
    var themeToggle = NativeCapsuleStepToggleView()
    var progressToggle = NativeCapsuleStepToggleView()
    var progressDescLabel: NSTextField?
    var themeDescLabel: NSTextField?

    // Gesture Mapping Sub-View
    var gestureMappingSubView: NSView?
    var gestureMappingRows: [GestureMappingRowView] = []
    var gestureMappingSectionLabel: NSTextField?
    var gestureMappingBackButton: NSButton?
    var gestureMappingResetButton: NSButton?
    var gestureMappingStackView: NSStackView?
    var gestureMappingScrollView: NSScrollView?

    func updateRepeatButtonColor() {
        let iconName = (repeatMode == .one) ? "repeat.1" : "repeat"
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold)
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Repeat")?.withSymbolConfiguration(iconConfig) {
            repeatButton.image = image
        }

        let isLight = (PlayerDesign.current == .glassMode || (PlayerDesign.current == .liquidFluid && !SystemAppearanceHelper.isDarkSystemAppearance))

        if repeatMode != .off {
            if isLight {
                repeatButton.contentTintColor = NSColor.lightThemeSelector
            } else {
                repeatButton.contentTintColor = NSColor.darkThemeSelector
            }
        } else {
            repeatButton.contentTintColor = SystemAppearanceHelper.controlButtonTint(for: PlayerDesign.current)
        }
    }
    public static var sharedAmbientBgColor: CGColor?
    public static var sharedAmbientAccentColor: NSColor?
    var lastAmbientBgColor: CGColor?
    var lastAmbientBorderColor: CGColor?
    var lastAmbientAccentColor: NSColor?
    var glowCalculationGeneration: UInt64 = 0
    
    var controlsStackCenterX: NSLayoutConstraint?
    var controlsStackLeading: NSLayoutConstraint?
    
    let controlsStack = NSStackView()
    let searchField = GlassSearchField()
    let timeLabel = NSTextField(labelWithString: "0:00 / 0:00")
    let waveformProgressView = InteractiveWaveformProgressView()
    
    var lastArtworkUrl = ""
    var lastArtworkTrackID = ""
    var currentArtworkDataTask: URLSessionDataTask?
    var lastTrackTitle = ""
    var lastTrackArtist = ""


    
    let toastView = NSView()
    let toastLabel = NSTextField(labelWithString: "")
    var toastDismissTimer: Timer?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        restoreSavedState()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: NSNotification.Name("YTM_playerDesignChanged"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(appearanceChangedNotification), name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(networkStatusChanged(_:)), name: NetworkMonitor.statusChangedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherStateChanged), name: ListenTogetherManager.stateDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherReaction(_:)), name: ListenTogetherManager.reactionReceivedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherToast(_:)), name: ListenTogetherManager.toastNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleBridgeQueueUpdated), name: BridgePlayerEngine.queueDidChangeNotification, object: nil)
        applyTheme()
        registerLyricsObserver()
        checkPostUpdateNotice()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        restoreSavedState()
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: NSNotification.Name("YTM_playerDesignChanged"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(appearanceChangedNotification), name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(networkStatusChanged(_:)), name: NetworkMonitor.statusChangedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherStateChanged), name: ListenTogetherManager.stateDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherReaction(_:)), name: ListenTogetherManager.reactionReceivedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleListenTogetherToast(_:)), name: ListenTogetherManager.toastNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleBridgeQueueUpdated), name: BridgePlayerEngine.queueDidChangeNotification, object: nil)
        applyTheme()
        registerLyricsObserver()
        checkPostUpdateNotice()
    }
    
    @objc private func handleBridgeQueueUpdated() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isUpNextVisible else { return }
            self.reloadUpNext(force: true, preserveScroll: true)
        }
    }

    private var lyricsObserverRegistered = false
    private func registerLyricsObserver() {
        guard !lyricsObserverRegistered else { return }
        lyricsObserverRegistered = true
        LyricsManager.shared.addLyricsObserver { [weak self] videoId, trackKey, _, lines in
            DispatchQueue.main.async {
                guard let self else { return }
                let state = NowPlayingManager.shared.currentState
                let curVid = !state.videoId.isEmpty ? state.videoId : state.trackID
                if !videoId.isEmpty && !curVid.isEmpty && videoId != curVid { return }
                guard !lines.isEmpty else { return }
                self.lastLyricsTrackKey = trackKey
                let existing = self.heroLyricsView.currentLines
                if existing.count != lines.count || existing.first?.text != lines.first?.text {
                    self.heroLyricsView.setLyrics(lines)
                    if self.isHeroArtworkExpanded {
                        self.heroLyricsView.updateTime(state.getAccurateTime())
                    }
                    self.updateVisualStageContent(state: state)
                }
            }
        }
    }

    private func checkPostUpdateNotice() {
        let currentVer = UpdateManager.shared.currentVersion
        let lastNotifiedVer = UserDefaults.standard.string(forKey: "Mooziac_LastNotifiedVersion") ?? ""
        if lastNotifiedVer != currentVer {
            UserDefaults.standard.set(currentVer, forKey: "Mooziac_LastNotifiedVersion")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showToastBanner(message: "✨ Updated to Mooziac \(currentVer)")
            }
        }
    }
    
    func restoreSavedState() {
        if let savedVideoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId"), !savedVideoId.isEmpty {
            lastArtworkTrackID = savedVideoId
        }
        if let savedTitle = UserDefaults.standard.string(forKey: "YTM_lastTitle"), !savedTitle.isEmpty {
            titleLabel.stringValue = savedTitle
        }
        if let savedArtist = UserDefaults.standard.string(forKey: "YTM_lastArtist"), !savedArtist.isEmpty {
            artistLabel.stringValue = savedArtist
        }
        if let savedArt = UserDefaults.standard.string(forKey: "YTM_lastArtwork"), !savedArt.isEmpty {
            lastArtworkUrl = savedArt
            loadArtwork(urlStr: savedArt, trackKey: lastArtworkTrackID)
        }
        
        let savedIsLiked = UserDefaults.standard.bool(forKey: "YTM_lastIsLiked")
        self.isLiked = savedIsLiked
        let iconName = savedIsLiked ? "heart.fill" : "heart"
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Like")?.withSymbolConfiguration(iconConfig) {
            likeButton.image = image
        }
        updateLikeButtonColor()
    }
    
    public func updatePinButtonState(isPinned: Bool) {
        // Reserved for header pin button
    }
    
    func updateLikeButtonColor() {
        if isLiked {
            likeButton.contentTintColor = NSColor(red: 0.98, green: 0.25, blue: 0.35, alpha: 1.0)
        } else {
            likeButton.contentTintColor = SystemAppearanceHelper.controlButtonTint(for: PlayerDesign.current)
        }
    }
    
    func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        NotificationCenter.default.addObserver(forName: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil, queue: .main) { [weak self] _ in
            self?.refreshPlaylistsSection()
            self?.updateDownloadButtonState()
        }

        NotificationCenter.default.addObserver(forName: HistoryManager.historyUpdatedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.isSettingsExpanded && self.activeSettingsMode == .playlist && self.activeLibraryTab == .history && self.playlistDetailMode == nil {
                self.refreshPlaylistsSection(filterQuery: self.playlistSearchField?.stringValue ?? "")
            }
        }

        NotificationCenter.default.addObserver(forName: LikedSongsManager.likedSongsUpdatedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.isSettingsExpanded && self.activeSettingsMode == .playlist && self.activeLibraryTab == .likedSongs && self.playlistDetailMode == nil {
                self.refreshPlaylistsSection(filterQuery: self.playlistSearchField?.stringValue ?? "")
            }
        }

        NotificationCenter.default.addObserver(forName: DownloadManager.progressNotification, object: nil, queue: .main) { [weak self] notif in
            self?.updateDownloadButtonState()
            guard let self = self, let info = notif.userInfo else { return }
            let remaining = info["remaining"] as? Int ?? 0
            let total = info["total"] as? Int ?? 0
            let idx = info["index"] as? Int ?? 0
            let eta = info["eta"] as? String ?? ""
            let pct = info["progress"] as? Double ?? 0.0

            if remaining > 0 {
                let etaStr = eta.isEmpty ? "" : " • ETA \(eta)"
                self.playlistDetailDownloadAllButton.toolTip = "Queue (\(idx)/\(total)) • \(Int(pct * 100))%\(etaStr)"
            } else {
                self.playlistDetailDownloadAllButton.toolTip = "Download All Tracks"
            }
        }

        NotificationCenter.default.addObserver(forName: DownloadManager.queueNotification, object: nil, queue: .main) { [weak self] notif in
            self?.updateDownloadButtonState()
            guard let self = self, let info = notif.userInfo else { return }
            let remaining = info["remaining"] as? Int ?? 0
            let total = info["total"] as? Int ?? 0
            let idx = info["index"] as? Int ?? 0
            let eta = info["eta"] as? String ?? ""
            let pct = info["progress"] as? Double ?? 0.0

            if remaining > 0 {
                let etaStr = eta.isEmpty ? "" : " • ETA \(eta)"
                self.playlistDetailDownloadAllButton.toolTip = "Queue (\(idx)/\(total)) • \(Int(pct * 100))%\(etaStr)"
            } else {
                self.playlistDetailDownloadAllButton.toolTip = "Download All Tracks"
            }
        }
        
        containerPill.translatesAutoresizingMaskIntoConstraints = false
        containerPill.wantsLayer = true
        containerPill.layer?.backgroundColor = NSColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 0.98).cgColor
        containerPill.layer?.cornerRadius = 20
        containerPill.layer?.masksToBounds = true
        containerPill.layer?.borderWidth = 1.0
        containerPill.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
        containerPill.layer?.allowsEdgeAntialiasing = true
        containerPill.layer?.edgeAntialiasingMask = [.layerLeftEdge, .layerRightEdge, .layerTopEdge, .layerBottomEdge]
        containerPill.onBackgroundClick = { [weak self] in
            self?.collapseSettingsForOutsideClick()
        }
        containerPill.onMouseMove = { [weak self] in
            self?.handleHeroMouseActivity()
        }
        containerPill.onAudioFilesDropped = { [weak self] urls in
            self?.handleDroppedAudioFiles(urls)
        }
        registerForDraggedTypes([.fileURL])

        visualEffectBackdrop.translatesAutoresizingMaskIntoConstraints = false
        visualEffectBackdrop.material = .underWindowBackground
        visualEffectBackdrop.blendingMode = .behindWindow
        visualEffectBackdrop.state = .active
        visualEffectBackdrop.wantsLayer = true
        visualEffectBackdrop.layer?.cornerRadius = 20
        visualEffectBackdrop.layer?.masksToBounds = true
        visualEffectBackdrop.isHidden = true
        containerPill.addSubview(visualEffectBackdrop, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            visualEffectBackdrop.topAnchor.constraint(equalTo: containerPill.topAnchor),
            visualEffectBackdrop.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor),
            visualEffectBackdrop.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor),
            visualEffectBackdrop.bottomAnchor.constraint(equalTo: containerPill.bottomAnchor),
        ])

        glassSheenLayer.colors = [
            NSColor(white: 1.0, alpha: 0.14).cgColor,
            NSColor(white: 1.0, alpha: 0.03).cgColor,
            NSColor(white: 1.0, alpha: 0.00).cgColor
        ]
        glassSheenLayer.locations = [0.0, 0.45, 1.0]
        glassSheenLayer.cornerRadius = 20
        glassSheenLayer.masksToBounds = true
        glassSheenLayer.isHidden = true
        containerPill.layer?.addSublayer(glassSheenLayer)

        cylindricalLensLayer.cornerRadius = 20
        cylindricalLensLayer.masksToBounds = true
        cylindricalLensLayer.isHidden = true
        containerPill.layer?.addSublayer(cylindricalLensLayer)
        
        heroVisualContainer.translatesAutoresizingMaskIntoConstraints = false
        heroVisualContainer.wantsLayer = true
        heroVisualContainer.layer?.backgroundColor = NSColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 0.98).cgColor
        heroVisualContainer.layer?.cornerRadius = 8
        heroVisualContainer.layer?.masksToBounds = true
        heroVisualContainer.layer?.borderWidth = 0.0
        heroVisualContainer.layer?.borderColor = NSColor.clear.cgColor

        heroAmbientImageView.translatesAutoresizingMaskIntoConstraints = false
        heroAmbientImageView.wantsLayer = true
        heroAmbientImageView.layer?.cornerRadius = 20
        heroAmbientImageView.layer?.masksToBounds = true
        heroAmbientImageView.layer?.contentsGravity = .resizeAspectFill
        heroAmbientImageView.imageScaling = .scaleAxesIndependently
        heroAmbientImageView.alphaValue = 0.88
        heroAmbientImageView.isHidden = true
        heroAmbientImageView.unregisterDraggedTypes()
        heroVisualContainer.addSubview(heroAmbientImageView)

        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        artworkImageView.wantsLayer = true
        artworkImageView.layer?.cornerRadius = 8
        artworkImageView.layer?.masksToBounds = true
        artworkImageView.layer?.contentsGravity = .resizeAspect
        artworkImageView.imageScaling = .scaleProportionallyUpOrDown
        artworkImageView.image = AppArtworkHelper.defaultArtwork
        artworkImageView.toolTip = "Click: Expand Artwork · Right-Click: Trim & Download · 2-Finger Tap: Smart Trimmer"
        artworkImageView.unregisterDraggedTypes()
        artworkImageView.onClick = { [weak self] in
            self?.handleArtworkTapped()
        }
        artworkImageView.onTwoFingerTap = { [weak self] in
            self?.expandTrimmerMode()
        }
        artworkImageView.onRightClick = { [weak self] event in
            self?.showArtworkContextMenu(event: event)
        }
        artworkImageView.onMouseMove = { [weak self] in
            self?.handleHeroMouseActivity()
        }
        heroVisualContainer.addSubview(artworkImageView)

        heroLyricsView.translatesAutoresizingMaskIntoConstraints = false
        heroLyricsView.isHidden = true
        heroVisualContainer.addSubview(heroLyricsView)

        heroWebHostView.translatesAutoresizingMaskIntoConstraints = false
        heroWebHostView.wantsLayer = true
        heroWebHostView.layer?.cornerRadius = 14
        heroWebHostView.layer?.masksToBounds = true
        heroWebHostView.isHidden = true
        heroVisualContainer.addSubview(heroWebHostView)

        heroOverlayView.translatesAutoresizingMaskIntoConstraints = false
        heroOverlayView.wantsLayer = true
        heroOverlayView.isHidden = true
        heroOverlayView.onClick = { [weak self] in
            self?.handleArtworkTapped()
        }
        heroOverlayView.onTwoFingerTap = { [weak self] in
            self?.expandTrimmerMode()
        }
        heroOverlayView.onMouseMove = { [weak self] in
            self?.handleHeroMouseActivity()
        }
        heroVisualContainer.addSubview(heroOverlayView)

        heroTrimmerOverlay.translatesAutoresizingMaskIntoConstraints = false
        heroTrimmerOverlay.wantsLayer = true
        heroTrimmerOverlay.isHidden = true
        heroTrimmerOverlay.onClose = { [weak self] in
            self?.collapseHeroStage()
        }
        heroTrimmerOverlay.onStatusMessage = { [weak self] msg in
            self?.showToastBanner(message: msg)
        }
        heroVisualContainer.addSubview(heroTrimmerOverlay)

        heroAmbientImageView.layer?.zPosition = 2
        heroWebHostView.layer?.zPosition = 4
        artworkImageView.layer?.zPosition = 5
        heroLyricsView.layer?.zPosition = 6
        heroOverlayView.layer?.zPosition = 20
        heroTrimmerOverlay.layer?.zPosition = 25

        NSLayoutConstraint.activate([
            heroAmbientImageView.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            heroAmbientImageView.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            heroAmbientImageView.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            heroAmbientImageView.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),

            artworkImageView.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            artworkImageView.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),

            heroLyricsView.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            heroLyricsView.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            heroLyricsView.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            heroLyricsView.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),

            heroWebHostView.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            heroWebHostView.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            heroWebHostView.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            heroWebHostView.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),

            heroOverlayView.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            heroOverlayView.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            heroOverlayView.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            heroOverlayView.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),

            heroTrimmerOverlay.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor),
            heroTrimmerOverlay.leadingAnchor.constraint(equalTo: heroVisualContainer.leadingAnchor),
            heroTrimmerOverlay.trailingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor),
            heroTrimmerOverlay.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor),
        ])
        
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        titleLabel.textColor = NSColor.white
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.isScrollable = false
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.refusesFirstResponder = true
        titleLabel.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        titleLabel.setContentHuggingPriority(.init(240), for: .horizontal)
        
        artistLabel.translatesAutoresizingMaskIntoConstraints = false
        artistLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        artistLabel.textColor = NSColor(white: 0.70, alpha: 1.0)
        artistLabel.maximumNumberOfLines = 1
        artistLabel.usesSingleLineMode = true
        artistLabel.lineBreakMode = .byTruncatingTail
        artistLabel.cell?.isScrollable = false
        artistLabel.cell?.truncatesLastVisibleLine = true
        artistLabel.isEditable = false
        artistLabel.isSelectable = false
        artistLabel.refusesFirstResponder = true
        artistLabel.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        artistLabel.setContentHuggingPriority(.init(240), for: .horizontal)
        
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(artistLabel)
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        textStack.setContentHuggingPriority(.init(240), for: .horizontal)
        
        setupIconButton(addToPlaylistButton, systemName: "text.badge.plus", toolTip: "Add to Playlist", action: #selector(addToPlaylistButtonTapped), pointSize: 13.5)
        setupIconButton(repeatButton, systemName: "repeat", toolTip: "Repeat Track / Playlist", action: #selector(repeatTapped), pointSize: 14.0)
        setupIconButton(previousButton, systemName: "backward.fill", toolTip: "Previous", action: #selector(previousTapped), pointSize: 14.3)
        setupIconButton(playPauseButton, systemName: "play.fill", toolTip: "Play/Pause", action: #selector(playPauseTapped), pointSize: 16.0)
        setupIconButton(nextButton, systemName: "forward.fill", toolTip: "Next", action: #selector(nextTapped), pointSize: 14.3)
        setupIconButton(likeButton, systemName: "heart", toolTip: "Like Track", action: #selector(likeTapped), pointSize: 16.0)
        setupIconButton(searchIconButton, systemName: "magnifyingglass", toolTip: "Search YouTube Music", action: #selector(searchIconTapped), pointSize: 16.0)

        downloadButton.translatesAutoresizingMaskIntoConstraints = false
        downloadButton.isBordered = false
        downloadButton.target = self
        downloadButton.action = #selector(downloadCurrentTrackTapped)
        downloadButton.toolTip = "Download Song"
        downloadButton.isHidden = true

        setupIconButton(hubWindowButton, systemName: "music.note", toolTip: "Open Mooziac Hub (Liquid Glass)", action: #selector(hubWindowTapped), pointSize: 12.2)
        if let menuBarLogo = Bundle.main.image(forResource: "MenuBarIcon") ?? Bundle.main.image(forResource: "MOOZIAC_transparent") {
            let canvas = NSSize(width: 15, height: 15)
            let centered = NSImage(size: canvas, flipped: false) { rect in
                let srcSize = menuBarLogo.size
                let scale = min((rect.width - 1) / max(srcSize.width, 1), (rect.height - 1) / max(srcSize.height, 1))
                let w = srcSize.width * scale
                let h = srcSize.height * scale
                // The source mark has slightly more transparent padding below the glyph;
                // lift it one point so it optically centers with the adjacent SF Symbols.
                let dst = NSRect(x: (rect.width - w) * 0.5, y: (rect.height - h) * 0.5 + 1.0, width: w, height: h)
                menuBarLogo.draw(in: dst, from: .zero, operation: .sourceOver, fraction: 1.0)
                return true
            }
            centered.isTemplate = true
            hubWindowButton.image = centered
            hubWindowButton.imagePosition = .imageOnly
            hubWindowButton.imageScaling = .scaleNone
        }
        hubWindowButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        setupIconButton(jamTopButton, systemName: "headphones.circle.fill", toolTip: "Listen Together", action: #selector(jamTopButtonTapped), pointSize: 12.2)
        setupIconButton(fullScreenButton, systemName: "play.rectangle.fill", toolTip: "Open YouTube", action: #selector(fullScreenTapped), pointSize: 12.0)
        fullScreenButton.image = Self.makeCurvyYouTubeIcon()
        setupIconButton(browserButton, systemName: "ellipsis.circle.fill", toolTip: "Classic Player Settings & Options", action: #selector(browserTapped), pointSize: 12.2)
        
        playPauseButton.contentTintColor = NSColor.white
        previousButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        nextButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        addToPlaylistButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        repeatButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        likeButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        searchIconButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        jamTopButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        fullScreenButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        browserButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        
        let heroIconCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        heroModeToggleIconButton.image = NSImage(systemSymbolName: "film", accessibilityDescription: "Switch Song / Video")?.withSymbolConfiguration(heroIconCfg)
        heroModeToggleIconButton.isBordered = false
        heroModeToggleIconButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        heroModeToggleIconButton.toolTip = "Switch between Song (Lyrics) and Video"
        heroModeToggleIconButton.target = self
        heroModeToggleIconButton.action = #selector(toggleHeroStageModeTapped)
        heroModeToggleIconButton.isHidden = true
        heroModeToggleIconButton.translatesAutoresizingMaskIntoConstraints = false

        heroFullscreenIconButton.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Fullscreen")?.withSymbolConfiguration(heroIconCfg)
        heroFullscreenIconButton.isBordered = false
        heroFullscreenIconButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        heroFullscreenIconButton.toolTip = "Fullscreen (Lyrics / Video)"
        heroFullscreenIconButton.target = self
        heroFullscreenIconButton.action = #selector(openHeroFullscreenTapped)
        heroFullscreenIconButton.isHidden = true
        heroFullscreenIconButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heroModeToggleIconButton.widthAnchor.constraint(equalToConstant: 24),
            heroModeToggleIconButton.heightAnchor.constraint(equalToConstant: 24),
            heroFullscreenIconButton.widthAnchor.constraint(equalToConstant: 24),
            heroFullscreenIconButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        controlsStack.setViews([addToPlaylistButton, heroModeToggleIconButton, repeatButton, previousButton, playPauseButton, nextButton, likeButton, heroFullscreenIconButton, searchIconButton], in: .center)
        controlsStack.orientation = .horizontal
        controlsStack.spacing = 7
        controlsStack.alignment = .centerY
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        
        [addToPlaylistButton, repeatButton, previousButton, playPauseButton, nextButton, likeButton, searchIconButton, hubWindowButton, jamTopButton, downloadButton, fullScreenButton, browserButton].forEach { btn in
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.setContentHuggingPriority(.required, for: .horizontal)
        }
        
        hqBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        hqBadgeLabel.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        hqBadgeLabel.textColor = NSColor(white: 0.95, alpha: 0.95)
        hqBadgeLabel.backgroundColor = NSColor(white: 1.0, alpha: 0.14)
        hqBadgeLabel.drawsBackground = true
        hqBadgeLabel.wantsLayer = true
        hqBadgeLabel.layer?.cornerRadius = 4
        hqBadgeLabel.layer?.masksToBounds = true
        hqBadgeLabel.layer?.borderWidth = 0.5
        hqBadgeLabel.layer?.borderColor = NSColor(white: 1.0, alpha: 0.25).cgColor
        hqBadgeLabel.alignment = .center
        hqBadgeLabel.isEditable = false
        hqBadgeLabel.isSelectable = false
        hqBadgeLabel.refusesFirstResponder = true
        hqBadgeLabel.isHidden = true
        NSLayoutConstraint.activate([
            hqBadgeLabel.widthAnchor.constraint(equalToConstant: 24),
            hqBadgeLabel.heightAnchor.constraint(equalToConstant: 16)
        ])

        jamBadgeButton.translatesAutoresizingMaskIntoConstraints = false
        jamBadgeButton.isBordered = false
        jamBadgeButton.wantsLayer = true
        jamBadgeButton.layer?.cornerRadius = 8
        jamBadgeButton.layer?.masksToBounds = true
        jamBadgeButton.layer?.borderWidth = 0.5
        jamBadgeButton.layer?.borderColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.45).cgColor
        jamBadgeButton.layer?.backgroundColor = NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.16).cgColor
        jamBadgeButton.font = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .bold)
        jamBadgeButton.contentTintColor = NSColor(red: 0.55, green: 0.93, blue: 1.0, alpha: 1.0)
        jamBadgeButton.target = self
        jamBadgeButton.action = #selector(jamBadgeTapped)
        jamBadgeButton.isHidden = true
        jamBadgeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        jamBadgeButton.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            jamBadgeButton.heightAnchor.constraint(equalToConstant: 16),
            jamBadgeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32)
        ])
        
        topRightStack.setViews([jamBadgeButton, hqBadgeLabel, hubWindowButton, jamTopButton, browserButton], in: .center)
        fullScreenButton.isHidden = true
        topRightStack.orientation = .horizontal
        topRightStack.spacing = 6
        topRightStack.alignment = .centerY
        topRightStack.translatesAutoresizingMaskIntoConstraints = false
        topRightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        topRightStack.setContentHuggingPriority(.required, for: .horizontal)
        
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Search songs..."
        searchField.delegate = self
        searchField.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        searchField.alphaValue = 0.0
        searchField.isHidden = true
        searchField.onFocusChange = { [weak self] isFocused in
            if isFocused {
                self?.keepSearchFieldOpenAfterCancel = false
                StatusItemManager.shared?.setEditingMode(true)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self = self else { return }
                    if self.keepSearchFieldOpenAfterCancel { return }
                    // NEVER collapse if the search field has text or if IME composition/marked text is active
                    if !self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return
                    }
                    if let editor = self.searchField.currentEditor() as? NSTextView, editor.hasMarkedText() {
                        return
                    }
                    if let firstResponder = self.window?.firstResponder as? NSView {
                        if firstResponder.isDescendant(of: self.searchField) || firstResponder == self.searchField {
                            return
                        }
                    }
                    self.collapseSearchField()
                }
            }
        }
        searchField.onCancelButtonClick = { [weak self] in
            guard let self = self else { return }
            self.keepSearchFieldOpenAfterCancel = true
            self.cancelLiveSearch()
            self.hideSearchResultsPanel()
            if self.isSettingsExpanded && self.activeSettingsMode == .search {
                self.collapseSettings()
            }
            self.window?.makeFirstResponder(nil)
            StatusItemManager.shared?.setEditingMode(false)
            NSCursor.arrow.set()
        }
        
        waveformProgressView.translatesAutoresizingMaskIntoConstraints = false
        waveformProgressView.onSeek = { [weak self] ratio in
            if ListenTogetherManager.shared.isGuestControlLocked {
                self?.showToastBanner(message: "🎧 Locked in Lounge · Leave room to seek")
                return
            }
            self?.handleHeroMouseActivity(force: true)
            let duration = NowPlayingManager.shared.currentState.duration
            if duration > 0 {
                self?.delegate?.dynamicIslandDidSeek(to: ratio * duration)
            }
        }
        
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        timeLabel.textColor = NSColor(white: 0.60, alpha: 1.0)
        timeLabel.alignment = .right
        timeLabel.isEditable = false
        timeLabel.isSelectable = false
        timeLabel.refusesFirstResponder = true
        
        toastView.wantsLayer = true
        toastView.layer?.backgroundColor = NSColor(red: 0.12, green: 0.12, blue: 0.15, alpha: 0.96).cgColor
        toastView.layer?.cornerRadius = 10
        toastView.layer?.borderWidth = 1.0
        toastView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.20).cgColor
        toastView.alphaValue = 0.0
        toastView.isHidden = true
        toastView.translatesAutoresizingMaskIntoConstraints = false
        
        toastLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.isEditable = false
        toastLabel.isSelectable = false
        toastLabel.refusesFirstResponder = true
        
        toastView.addSubview(toastLabel)
        
        setupSettingsContainerView()
        
        containerPill.addSubview(heroVisualContainer)
        containerPill.addSubview(textStack)
        containerPill.addSubview(topRightStack)
        containerPill.addSubview(controlsStack)
        containerPill.addSubview(searchField)
        containerPill.addSubview(waveformProgressView)
        containerPill.addSubview(timeLabel)
        containerPill.addSubview(settingsContainerView)
        containerPill.addSubview(toastView)
        
        addSubview(containerPill)
        
        let controlsCenterX = controlsStack.centerXAnchor.constraint(equalTo: containerPill.centerXAnchor)
        let controlsLeading = controlsStack.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 16)
        
        self.controlsStackCenterX = controlsCenterX
        self.controlsStackLeading = controlsLeading
        
        controlsCenterX.isActive = true // Default centered state!
        
        let collapsedBottom = containerPill.bottomAnchor.constraint(equalTo: waveformProgressView.bottomAnchor, constant: 12)
        let settingsConstraint = containerPill.bottomAnchor.constraint(equalTo: settingsContainerView.bottomAnchor, constant: 12)
        let settingsHeight = settingsContainerView.heightAnchor.constraint(equalToConstant: 292)
        
        self.containerPillBottomCollapsedConstraint = collapsedBottom
        self.containerPillBottomSettingsConstraint = settingsConstraint
        self.settingsContainerHeightConstraint = settingsHeight

        self.collapsedHeroConstraints = [
            heroVisualContainer.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 16),
            heroVisualContainer.topAnchor.constraint(equalTo: containerPill.topAnchor, constant: 12),
            heroVisualContainer.widthAnchor.constraint(equalToConstant: 44),
            heroVisualContainer.heightAnchor.constraint(equalToConstant: 44),

            textStack.leadingAnchor.constraint(equalTo: heroVisualContainer.trailingAnchor, constant: 12),
            textStack.topAnchor.constraint(equalTo: heroVisualContainer.topAnchor, constant: 2),
            textStack.trailingAnchor.constraint(equalTo: topRightStack.leadingAnchor, constant: -8),
            textStack.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            controlsStack.topAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor, constant: 10),

            waveformProgressView.topAnchor.constraint(equalTo: controlsStack.bottomAnchor, constant: 12),

            collapsedBottom
        ]

        let expandedBottom = containerPill.bottomAnchor.constraint(equalTo: controlsStack.bottomAnchor, constant: 14)
        let idleBottom = containerPill.bottomAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor, constant: 0)
        self.heroExpandedBottomConstraint = expandedBottom
        self.heroIdleBottomConstraint = idleBottom

        self.expandedHeroConstraints = [
            heroVisualContainer.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 0),
            heroVisualContainer.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: 0),
            heroVisualContainer.topAnchor.constraint(equalTo: containerPill.topAnchor, constant: 0),
            heroVisualContainer.heightAnchor.constraint(equalToConstant: DynamicIslandPlayerView.heroVisualHeight),

            textStack.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 16),
            textStack.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: -16),
            textStack.topAnchor.constraint(equalTo: heroVisualContainer.bottomAnchor, constant: 12),

            waveformProgressView.topAnchor.constraint(equalTo: textStack.bottomAnchor, constant: 8),

            controlsStack.topAnchor.constraint(equalTo: waveformProgressView.bottomAnchor, constant: 10)
        ]

        NSLayoutConstraint.activate(collapsedHeroConstraints)
        settingsConstraint.isActive = false
        
        NSLayoutConstraint.activate([
            containerPill.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            containerPill.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            containerPill.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            containerPill.widthAnchor.constraint(equalToConstant: 360),
            
            // Toast Notification Banner
            toastView.centerXAnchor.constraint(equalTo: containerPill.centerXAnchor),
            toastView.topAnchor.constraint(equalTo: containerPill.topAnchor, constant: 6),
            toastView.heightAnchor.constraint(equalToConstant: 24),
            
            toastLabel.leadingAnchor.constraint(equalTo: toastView.leadingAnchor, constant: 12),
            toastLabel.trailingAnchor.constraint(equalTo: toastView.trailingAnchor, constant: -12),
            toastLabel.centerYAnchor.constraint(equalTo: toastView.centerYAnchor),
            
            // ROW 1: Top Right Actions (Like, Theme, Browser) Aligned with Song Name
            topRightStack.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: -16),
            topRightStack.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            
            // ROW 2: Expandable Search Bar (Positioned directly after search icon, leaving all buttons intact!)
            searchField.leadingAnchor.constraint(equalTo: controlsStack.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: -16),
            searchField.centerYAnchor.constraint(equalTo: controlsStack.centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 24),
            
            // ROW 3: Waveform Progress Bar Aligned with Left Edge & Artwork
            waveformProgressView.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 16),
            waveformProgressView.trailingAnchor.constraint(equalTo: timeLabel.leadingAnchor, constant: -10),
            waveformProgressView.heightAnchor.constraint(equalToConstant: 12),
            
            // ROW 3: Timestamp Label Baseline Aligned with Waveform
            timeLabel.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: -16),
            timeLabel.centerYAnchor.constraint(equalTo: waveformProgressView.centerYAnchor),

            // ROW 4: Settings & Options Container
            settingsContainerView.topAnchor.constraint(equalTo: waveformProgressView.bottomAnchor, constant: 12),
            settingsContainerView.leadingAnchor.constraint(equalTo: containerPill.leadingAnchor, constant: 12),
            settingsContainerView.trailingAnchor.constraint(equalTo: containerPill.trailingAnchor, constant: -12),
            settingsHeight
        ])
    }
    
    func setupIconButton(_ button: NSButton, systemName: String, toolTip: String, action: Selector, pointSize: CGFloat) {
        button.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: toolTip)?.withSymbolConfiguration(config) {
            button.image = image
        } else {
            button.title = toolTip
        }
        button.bezelStyle = .inline
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = toolTip
    }
    
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            searchSubmitted()
            return true
        }
        return false
    }
    
    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === jamQueueSearchField {
            handleJamQueueSearchTextChanged(field.stringValue)
            return
        }
        if let field = obj.object as? NSTextField, field === jamNameInputField {
            let raw = field.stringValue
            if raw.count > 24 {
                field.stringValue = String(raw.prefix(24))
            }
            return
        }
        if let field = obj.object as? NSTextField, field === jamJoinInputField {
            let raw = field.stringValue
            if !raw.contains("://") && !raw.contains("/") {
                let trimmed = String(raw.uppercased().prefix(6))
                if trimmed != raw {
                    field.stringValue = trimmed
                }
            }
            return
        }
        guard let field = obj.object as? NSSearchField, field == searchField else { return }
        searchTextChanged()
    }
    
    private var lastPlayPauseIcon: String = ""
    private var lastLikeState: Bool? = nil

    func updateState(_ state: PlaybackState) {
        var trackChanged = false
        if !state.title.isEmpty && state.title != "Not Playing" {
            trackChanged = (state.title != lastTrackTitle || state.artist != lastTrackArtist)
            if trackChanged {
                lastTrackTitle = state.title
                lastTrackArtist = state.artist
                if isHeroArtworkExpanded && isHeroControlsHidden {
                    setHeroControlsHidden(false, animated: true)
                    startHeroIdleTimer()
                }
            }
        }
        
        guard let window = self.window, window.isVisible else { return }

        if !state.title.isEmpty && state.title != "Not Playing" {
            let cleanT = LyricsManager.cleanSongInfo(state.title)
            let displayT = cleanT.isEmpty ? state.title : cleanT
            let cleanA = LyricsManager.cleanSongInfo(state.artist)
            let displayA = cleanA.isEmpty ? state.artist : cleanA

            if titleLabel.stringValue != displayT {
                titleLabel.stringValue = displayT
                titleLabel.toolTip = state.title
            }
            if artistLabel.stringValue != displayA {
                artistLabel.stringValue = displayA
                artistLabel.toolTip = state.artist
            }
        } else {
            if titleLabel.stringValue != "Not Playing" {
                titleLabel.stringValue = "Not Playing"
                titleLabel.toolTip = nil
            }
            if artistLabel.stringValue != "YouTube Music" {
                artistLabel.stringValue = "YouTube Music"
                artistLabel.toolTip = nil
            }
        }

        // 🛡️ Real-Time Audio Quality HQ Badge
        let showHQ = state.isHighQualityStream && state.isPlaying
        if hqBadgeLabel.isHidden == showHQ {
            hqBadgeLabel.isHidden = !showHQ
        }
        if showHQ {
            hqBadgeLabel.toolTip = state.currentAudioQuality
        } else {
            hqBadgeLabel.toolTip = nil
        }

        let playIcon = state.isPlaying ? "pause.fill" : "play.fill"
        if lastPlayPauseIcon != playIcon {
            lastPlayPauseIcon = playIcon
            let config = NSImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
            if let image = NSImage(systemSymbolName: playIcon, accessibilityDescription: "Play/Pause")?.withSymbolConfiguration(config) {
                playPauseButton.image = image
            }
        }

        waveformProgressView.isPlaying = state.isPlaying
        waveformProgressView.duration = state.duration
        if isHeroTrimmerActive {
            heroTrimmerOverlay.refreshIfTrackChanged()
        }

        if !waveformProgressView.isUserScrubbing {
            let accurateTime = state.getAccurateTime()
            if state.duration > 0 && accurateTime >= 0 {
                let ratio = max(0.0, min(1.0, accurateTime / state.duration))
                waveformProgressView.progress = ratio
                let timeStr = "\(formatTime(accurateTime)) / \(formatTime(state.duration))"
                if timeLabel.stringValue != timeStr {
                    timeLabel.stringValue = timeStr
                }
            } else {
                waveformProgressView.progress = 0.0
                if timeLabel.stringValue != "0:00 / 0:00" {
                    timeLabel.stringValue = "0:00 / 0:00"
                }
            }
        }

        if NowPlayingManager.shared.engineMode == .offline {
            if let offlineTrack = NativeAudioPlayer.shared.activeDisplayTrack {
                if let cached = AppArtworkHelper.shared.getCachedThumbnail(for: offlineTrack) {
                    if self.artworkImageView.image != cached {
                        self.artworkImageView.image = cached
                        self.artworkImageView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
                        if let cg = cached.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                            self.updateAmbientGlow(cgImage: cg)
                        }
                        self.updateVisualStageContent(state: state)
                    }
                } else {
                    let targetID = offlineTrack.id
                    AppArtworkHelper.shared.loadThumbnail(for: offlineTrack) { [weak self] img in
                        guard let self = self, NativeAudioPlayer.shared.currentTrack?.id == targetID else { return }
                        let resolved = img ?? AppArtworkHelper.defaultArtwork
                        if self.artworkImageView.image != resolved {
                            self.artworkImageView.image = resolved
                            self.artworkImageView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
                            if let cg = resolved.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                                self.updateAmbientGlow(cgImage: cg)
                            }
                            self.updateVisualStageContent(state: state)
                        }
                    }
                }
            } else if self.artworkImageView.image != AppArtworkHelper.defaultArtwork {
                self.artworkImageView.image = AppArtworkHelper.defaultArtwork
            }
        } else {
            // Online Mode (YouTube Music)
            // Key artwork loading by the track (videoId), not the URL —
            // YTM rotates its signed thumbnail URLs, so the URL string
            // changes even when the image is identical.
            if !state.artworkUrl.isEmpty {
                let trackKey = state.videoId.isEmpty ? state.artworkUrl : state.videoId
                if trackKey != lastArtworkTrackID || state.artworkUrl != lastArtworkUrl || self.artworkImageView.image == nil {
                    let isNew = (trackKey != lastArtworkTrackID)
                    lastArtworkTrackID = trackKey
                    lastArtworkUrl = state.artworkUrl
                    loadArtwork(urlStr: state.artworkUrl, trackKey: trackKey, isNewTrack: isNew)
                }
            } else if self.artworkImageView.image == nil {
                self.artworkImageView.image = AppArtworkHelper.defaultArtwork
            }
        }
        
        if lastLikeState != state.isLiked {
            lastLikeState = state.isLiked
            self.isLiked = state.isLiked
            let iconName = state.isLiked ? "heart.fill" : "heart"
            let iconConfig = NSImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
            if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Like")?.withSymbolConfiguration(iconConfig) {
                likeButton.image = image
            }
            updateLikeButtonColor()
        }

        if state.isRepeatOn && self.repeatMode == .off {
            self.repeatMode = .one
            updateRepeatButtonColor()
        } else if !state.isRepeatOn && self.repeatMode != .one {
            self.repeatMode = .off
            updateRepeatButtonColor()
        }

        updateDownloadButtonState()

        if !state.title.isEmpty && state.title != "Not Playing" {
            // Use clean title/artist when Bridge is active (avoid decorated ' · SAAVN 320k' breaking LRCLib!)
            let lyricTitle: String = {
                if StreamBridgeResolver.shared.isHookEnabled {
                    if let qt = BridgePlayerEngine.shared.activeQuery?.title, !qt.isEmpty { return qt }
                    if let mt = BridgePlayerEngine.shared.activeStream?.matchedTitle, !mt.isEmpty { return mt }
                }
                return state.title
            }()
            let lyricArtist: String = {
                if StreamBridgeResolver.shared.isHookEnabled {
                    if let qa = BridgePlayerEngine.shared.activeQuery?.artist, !qa.isEmpty { return qa }
                    if let ma = BridgePlayerEngine.shared.activeStream?.matchedArtist, !ma.isEmpty { return ma }
                }
                return state.artist
            }()
            let effVid = state.videoId.isEmpty ? state.trackID : state.videoId
            let cleanTitle = LyricsManager.cleanSongInfo(lyricTitle).lowercased()
            let cleanArtist = LyricsManager.cleanSongInfo(lyricArtist).lowercased()
            let trackKey = !effVid.isEmpty ? "VID:\(effVid)" : "TRACK:\(cleanTitle)|\(cleanArtist)"
            
            if trackKey != lastLyricsTrackKey {
                lastLyricsTrackKey = trackKey
                let requestKey = trackKey
                
                // Zero-latency instant check from unified LyricsManager active session or cache
                if let instant = LyricsManager.shared.currentLRCLinesFor(videoId: state.videoId.isEmpty ? nil : state.videoId, trackID: state.trackID, title: lyricTitle, artist: lyricArtist, duration: state.duration), !instant.isEmpty {
                    heroLyricsView.setLyrics(instant)
                } else {
                    heroLyricsView.clear()
                }
                
                LyricsManager.shared.fetchLyrics(
                    artist: lyricArtist,
                    title: lyricTitle,
                    duration: state.duration,
                    trackID: state.trackID,
                    videoId: state.videoId.isEmpty ? nil : state.videoId
                ) { [weak self] _, lrcLines in
                    DispatchQueue.main.async {
                        guard let self = self, self.lastLyricsTrackKey == requestKey else { return }
                        self.heroLyricsView.setLyrics(lrcLines)
                        self.updateVisualStageContent(state: NowPlayingManager.shared.currentState)
                    }
                }
            } else {
                if !heroLyricsView.hasLyrics,
                   let shared = LyricsManager.shared.currentLRCLinesFor(videoId: state.videoId.isEmpty ? nil : state.videoId, trackID: state.trackID, title: lyricTitle, artist: lyricArtist, duration: state.duration),
                   !shared.isEmpty {
                    heroLyricsView.setLyrics(shared)
                    updateVisualStageContent(state: state)
                }
                if isHeroArtworkExpanded {
                    heroLyricsView.updateTime(state.getAccurateTime())
                }
            }
        } else {
            if !lastLyricsTrackKey.isEmpty {
                lastLyricsTrackKey = ""
                heroLyricsView.clear()
            }
        }

        updateVisualStageContent(state: state)
    }
    
    func formatTime(_ seconds: Double) -> String {
        guard !seconds.isNaN && !seconds.isInfinite else { return "0:00" }
        let sec = Int(seconds)
        let mins = sec / 60
        let secs = sec % 60
        return String(format: "%d:%02d", mins, secs)
    }

    @objc func addToPlaylistButtonTapped() {
        addToPlaylistButton.animatePop()
        if isSettingsExpanded && activeSettingsMode == .playlist {
            collapseSettings()
        } else {
            expandAddToPlaylist()
        }
    }

    @objc func hubWindowTapped() {
        hubWindowButton.animatePop()
        if isSettingsExpanded {
            collapseSettings()
        }
        LiquidGlassDockWindowController.shared.toggleDock()
    }

    @objc func browserTapped() {
        browserButton.animatePop()
        if isSettingsExpanded && activeSettingsMode == .preferences {
            collapseSettings()
        } else {
            expandPreferences()
        }
    }

    private func showArtworkContextMenu(event: NSEvent) {
        let menu = NSMenu()
        let trimItem = NSMenuItem(title: "Smart Trimmer", action: #selector(artworkMenuTrimTapped), keyEquivalent: "")
        trimItem.target = self
        if let img = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Smart Trimmer") {
            trimItem.image = img
        }
        menu.addItem(trimItem)

        let dlTitle: String
        let dlSymbol: String
        var dlEnabled = true
        switch downloadButton.downloadState {
        case .completed:
            dlTitle = "Downloaded (Available Offline)"
            dlSymbol = "checkmark.circle.fill"
            dlEnabled = false
        case .queued:
            dlTitle = "Cancel Queued Download"
            dlSymbol = "xmark.circle"
        case .downloading(let progress, _):
            dlTitle = "Cancel Download (\(Int(round(progress * 100)))%)"
            dlSymbol = "xmark.circle"
        case .unavailable:
            dlTitle = "Download Unavailable"
            dlSymbol = "arrow.down.circle"
            dlEnabled = false
        case .idleDownload:
            dlTitle = "Download Song"
            dlSymbol = "arrow.down.circle"
        }
        let dlItem = NSMenuItem(title: dlTitle, action: #selector(artworkMenuDownloadTapped), keyEquivalent: "")
        dlItem.target = self
        dlItem.isEnabled = dlEnabled
        if let img = NSImage(systemSymbolName: dlSymbol, accessibilityDescription: dlTitle) {
            dlItem.image = img
        }
        menu.addItem(dlItem)

        menu.addItem(NSMenuItem.separator())
        let expandItem = NSMenuItem(title: "Expand Artwork", action: #selector(artworkMenuExpandTapped), keyEquivalent: "")
        expandItem.target = self
        if let img = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Expand Artwork") {
            expandItem.image = img
        }
        menu.addItem(expandItem)

        NSMenu.popUpContextMenu(menu, with: event, for: artworkImageView)
    }

    @objc private func artworkMenuTrimTapped() {
        expandTrimmerMode()
    }

    @objc private func artworkMenuDownloadTapped() {
        downloadCurrentTrackTapped()
    }

    @objc private func artworkMenuExpandTapped() {
        handleArtworkTapped()
    }

    public func collapseSettings() {
        guard isSettingsExpanded else {
            if !settingsContainerView.isHidden {
                settingsContainerView.isHidden = true
            }
            return
        }
        isSettingsExpanded = false
        stopUpNextPolling()
        if activeSettingsMode == .preferences {
            browserButton.animatePop()
        }
        updateArtworkHighlight()
        updateBrowserButtonColor()
        updateAddToPlaylistButtonColor()

        settingsContainerView.isHidden = true
        if activeSettingsMode == .search { hideSearchResultsPanel() }
        containerPillBottomSettingsConstraint?.isActive = false
        containerPillBottomCollapsedConstraint?.isActive = true
        delegate?.dynamicIslandDidToggleExpanded(expanded: false)
    }

    private func collapseSettingsForOutsideClick() {
        if isSettingsExpanded && activeSettingsMode == .preferences {
            collapseSettings()
        }
    }

    @objc func handleArtworkTapped() {
        if isHeroArtworkExpanded {
            collapseHeroStage()
        } else {
            expandVisualStage()
        }
    }

    public func expandVisualStage() {
        guard !isHeroArtworkExpanded else { return }
        if isSettingsExpanded {
            collapseSettings()
        }
        if isSearchFieldActive || !searchField.isHidden {
            collapseSearchField()
            searchField.isHidden = true
            searchField.alphaValue = 0.0
            window?.makeFirstResponder(nil)
        }
        cancelLiveSearch()
        hideSearchResultsPanel()

        isHeroArtworkExpanded = true
        isHeroControlsHidden = false
        activeSettingsMode = .visual
        settingsContainerView.isHidden = true

        // Clean & fast hero player: hide top-right stack, library and search buttons
        topRightStack.isHidden = true
        addToPlaylistButton.isHidden = true
        searchIconButton.isHidden = true
        controlsStack.spacing = 16

        textStack.alphaValue = 1.0
        waveformProgressView.alphaValue = 1.0
        controlsStack.alphaValue = 1.0

        let current = NowPlayingManager.shared.currentState
        if !heroLyricsView.hasLyrics && !current.title.isEmpty {
            let lyricTitle = (StreamBridgeResolver.shared.isHookEnabled ? (BridgePlayerEngine.shared.activeQuery?.title.isEmpty == false ? BridgePlayerEngine.shared.activeQuery?.title : BridgePlayerEngine.shared.activeStream?.matchedTitle) : nil) ?? current.title
            let lyricArtist = (StreamBridgeResolver.shared.isHookEnabled ? (BridgePlayerEngine.shared.activeQuery?.artist.isEmpty == false ? BridgePlayerEngine.shared.activeQuery?.artist : BridgePlayerEngine.shared.activeStream?.matchedArtist) : nil) ?? current.artist
            if let shared = LyricsManager.shared.currentLRCLinesFor(videoId: current.videoId.isEmpty ? nil : current.videoId, trackID: current.trackID, title: lyricTitle, artist: lyricArtist, duration: current.duration), !shared.isEmpty {
                heroLyricsView.setLyrics(shared)
            } else {
                LyricsManager.shared.fetchLyrics(
                    artist: lyricArtist,
                    title: lyricTitle,
                    duration: current.duration,
                    trackID: current.trackID,
                    videoId: current.videoId.isEmpty ? nil : current.videoId
                ) { [weak self] _, lines in
                    DispatchQueue.main.async {
                        guard let self, !lines.isEmpty else { return }
                        self.heroLyricsView.setLyrics(lines)
                        self.updateVisualStageContent(state: NowPlayingManager.shared.currentState)
                    }
                }
            }
        }

        updateVisualStageContent(state: current)
        delegate?.dynamicIslandDidToggleExpanded(expanded: true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            NSLayoutConstraint.deactivate(self.collapsedHeroConstraints)
            NSLayoutConstraint.activate(self.expandedHeroConstraints)
            self.heroIdleBottomConstraint?.isActive = false
            self.heroExpandedBottomConstraint?.isActive = true

            self.heroVisualContainer.animator().layer?.cornerRadius = 20
            self.containerPill.layoutSubtreeIfNeeded()
        }

        updateArtworkHighlight()
        lastMouseScreenLocation = NSEvent.mouseLocation
        startHeroIdleTimer()
    }

    public func collapseHeroStage() {
        guard isHeroArtworkExpanded else { return }
        isHeroArtworkExpanded = false
        isHeroTrimmerActive = false
        heroTrimmerOverlay.isHidden = true
        heroTrimmerOverlay.deactivate()
        stopHeroIdleTimer()
        if isHeroControlsHidden {
            isHeroControlsHidden = false
            self.heroIdleBottomConstraint?.isActive = false
        }
        self.textStack.alphaValue = 1.0
        self.waveformProgressView.alphaValue = 1.0
        self.controlsStack.alphaValue = 1.0

        heroLyricsView.stopTimer()
        activeSettingsMode = .preferences

        // Ensure search bar and live search results are cleanly reset
        if isSearchFieldActive || !searchField.isHidden {
            collapseSearchField()
            searchField.isHidden = true
            searchField.alphaValue = 0.0
        }
        hideSearchResultsPanel()

        // Restore secondary buttons for compact pill player
        topRightStack.isHidden = false
        addToPlaylistButton.isHidden = false
        searchIconButton.isHidden = false
        controlsStack.spacing = 7

        delegate?.dynamicIslandDidToggleVisualStage(isActive: false, hostView: nil)
        delegate?.dynamicIslandDidToggleExpanded(expanded: false)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            NSLayoutConstraint.deactivate(self.expandedHeroConstraints)
            self.heroExpandedBottomConstraint?.isActive = false
            self.heroIdleBottomConstraint?.isActive = false
            NSLayoutConstraint.activate(self.collapsedHeroConstraints)

            self.heroVisualContainer.animator().layer?.cornerRadius = 8
            self.updateVisualStageContent(state: NowPlayingManager.shared.currentState)
            self.containerPill.layoutSubtreeIfNeeded()
        }

        updateArtworkHighlight()
    }

    public func startHeroIdleTimer() {
        stopHeroIdleTimer()
        guard isHeroArtworkExpanded, !isHeroTrimmerActive else { return }
        let timer = Timer(timeInterval: 10.0, repeats: false) { [weak self] _ in
            guard let self = self, self.isHeroArtworkExpanded else { return }
            if self.isPointerOverHeroControls() {
                self.startHeroIdleTimer()
                return
            }
            self.setHeroControlsHidden(true, animated: true)
        }
        heroIdleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func isPointerOverHeroControls() -> Bool {
        guard let window else { return false }
        let mouseScreen = NSEvent.mouseLocation
        let mouseWin = window.convertPoint(fromScreen: mouseScreen)
        let mouseInSelf = convert(mouseWin, from: nil)
        let activeZones: [NSView] = [controlsStack, waveformProgressView]
        return activeZones.contains { view in
            !view.isHidden && view.alphaValue > 0.1 && view.frame.insetBy(dx: -10, dy: -10).contains(mouseInSelf)
        }
    }

    public func stopHeroIdleTimer() {
        heroIdleTimer?.invalidate()
        heroIdleTimer = nil
    }

    public func resetHeroIdleTimer() {
        guard isHeroArtworkExpanded else { return }
        startHeroIdleTimer()
    }

    public func setHeroControlsHidden(_ hidden: Bool, animated: Bool) {
        guard isHeroArtworkExpanded else { return }
        guard isHeroControlsHidden != hidden else { return }
        isHeroControlsHidden = hidden

        let duration: TimeInterval = animated ? 0.28 : 0.0

        if hidden {
            self.lastMouseScreenLocation = NSEvent.mouseLocation
            self.heroExpandedBottomConstraint?.isActive = false
            self.heroIdleBottomConstraint?.isActive = true
        } else {
            self.heroIdleBottomConstraint?.isActive = false
            self.heroExpandedBottomConstraint?.isActive = true
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            let targetAlpha: CGFloat = hidden ? 0.0 : 1.0
            self.textStack.animator().alphaValue = targetAlpha
            self.waveformProgressView.animator().alphaValue = targetAlpha
            self.controlsStack.animator().alphaValue = targetAlpha

            self.containerPill.layoutSubtreeIfNeeded()
        }

        delegate?.dynamicIslandDidToggleHeroIdle(isIdle: hidden)
    }

    func handleHeroMouseActivity(force: Bool = false) {
        guard isHeroArtworkExpanded else { return }
        let currentMouse = NSEvent.mouseLocation
        let dx = abs(currentMouse.x - lastMouseScreenLocation.x)
        let dy = abs(currentMouse.y - lastMouseScreenLocation.y)

        if !force {
            guard dx > 1.0 || dy > 1.0 else { return }
        }
        lastMouseScreenLocation = currentMouse

        if isHeroControlsHidden {
            setHeroControlsHidden(false, animated: true)
        }
        startHeroIdleTimer()
    }

    func updateArtworkHighlight() {
        let isActive = isHeroArtworkExpanded
        if isActive {
            heroVisualContainer.layer?.borderColor = NSColor.clear.cgColor
            heroVisualContainer.layer?.borderWidth = 0.0
            containerPill.layer?.borderWidth = 0.0
            containerPill.layer?.borderColor = NSColor.clear.cgColor
        } else {
            heroVisualContainer.layer?.borderColor = NSColor.clear.cgColor
            heroVisualContainer.layer?.borderWidth = 0.0
            containerPill.layer?.borderWidth = 1.0
            containerPill.layer?.borderColor = NSColor(white: 1.0, alpha: 0.15).cgColor
        }
    }

    public func expandPreferences() {
        if isHeroArtworkExpanded {
            collapseHeroStage()
        }
        activeSettingsMode = .preferences
        updateArtworkHighlight()
        settingsContainerHeightConstraint?.constant = 272
        showMainSettingsView()
        expandSettingsPanel()
    }

    public func expandAddToPlaylist() {
        if isHeroArtworkExpanded {
            collapseHeroStage()
        }
        activeSettingsMode = .playlist
        updateArtworkHighlight()
        settingsContainerHeightConstraint?.constant = 305
        showAddToPlaylistSubView()
        expandSettingsPanel()
        if activeLibraryTab == .upNext {
            ensureUpNextLive()
        }
    }

    public func expandUpNextForJamRoom() {
        playlistDetailMode = nil
        playlistAddMode = false
        if activeLibraryTab != .listenAlong {
            selectLibraryTab(.listenAlong)
        } else {
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
        }
        expandAddToPlaylist()
    }

    @objc func jamTopButtonTapped() {
        jamTopButton.animatePop()
        if isListenAlongVisible {
            collapseSettings()
            return
        }
        if ListenTogetherManager.shared.isInRoom {
            isJamSetupExpanded = false
            expandUpNextForJamRoom()
            if let code = ListenTogetherManager.shared.connectionState.activeCode {
                showToastBanner(message: "🎧 Room \(code)")
            }
        } else {
            isJamSetupExpanded = true
            jamSetupErrorText = nil
            expandUpNextForJamRoom()
        }
    }

    @objc func jamBadgeTapped() {
        jamBadgeButton.animatePop()
        ListenTogetherManager.shared.forceResyncNow()
        showToastBanner(message: "🎧 Synced with room")
        if !isListenAlongVisible {
            expandUpNextForJamRoom()
        } else {
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
        }
    }

    @objc func handleListenTogetherStateChanged() {
        if ListenTogetherManager.shared.isInRoom {
            isJamSetupExpanded = false
            isJamCreatingRoom = false
            jamSetupErrorText = nil
        } else if case .failed(let msg) = ListenTogetherManager.shared.connectionState {
            isJamCreatingRoom = false
            isJamSetupExpanded = true
            jamSetupErrorText = msg
        }
        updateJamBadge()
        updateLoungeFooterBarState()
        if isListenAlongVisible {
            refreshPlaylistsSection(filterQuery: playlistSearchField?.stringValue ?? "")
        }
        if isUpNextVisible {
            reloadUpNext(force: true, preserveScroll: true)
        }
    }

    func enqueueIntoLoungeIfLocked(videoId: String, title: String, artist: String, artworkUrl: String = "", duration: Double = 0) -> Bool {
        guard ListenTogetherManager.shared.isGuestControlLocked else { return false }
        guard !videoId.isEmpty else {
            showToastBanner(message: "🎧 Locked in Lounge · Only online songs can be queued")
            return true
        }
        let jamTrack = JamTrackInfo(
            videoId: videoId,
            title: title,
            artist: artist,
            artworkUrl: artworkUrl,
            duration: duration,
            addedBy: ListenTogetherManager.shared.preferredDisplayName
        )
        ListenTogetherManager.shared.enqueueTrack(jamTrack)
        showToastBanner(message: "🎧 Added to Lounge queue")
        return true
    }

    @objc func handleListenTogetherReaction(_ notification: Notification) {
        let info = notification.userInfo ?? [:]
        let emoji = info["emoji"] as? String ?? "❤️"
        let kind = info["kind"] as? String ?? "emoji"
        let fromName = info["fromName"] as? String ?? "Listener"
        spawnFloatingReactions(emoji: emoji, kind: kind, fromName: fromName)
    }

    @objc func handleListenTogetherToast(_ notification: Notification) {
        guard let info = notification.userInfo,
              let message = info["message"] as? String, !message.isEmpty else { return }
        let isWarning = (info["isWarning"] as? Bool) ?? false
        showToastBanner(message: message, isWarning: isWarning)
    }

    func spawnFloatingReactions(emoji: String, kind: String, fromName: String) {
        if kind == "nudge" {
            let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
            pulse.values = [1.0, 1.08, 1.0]
            pulse.keyTimes = [0.0, 0.4, 1.0]
            pulse.duration = 0.35
            artworkImageView.wantsLayer = true
            artworkImageView.layer?.add(pulse, forKey: "jamNudgePulse")
            showToastBanner(message: "👋 \(fromName) nudged the room")
        }
        let hostView = containerPill
        let count = (kind == "like" || kind == "nudge") ? 9 : 8
        let pillWidth = hostView.bounds.width
        let startOriginX = min(max(pillWidth * 0.5, 60), pillWidth - 40)
        let halfSpread = max(56, pillWidth * 0.38)
        let startOriginY: CGFloat = 22

        for i in 0..<count {
            let symbol: String
            if kind == "like" {
                symbol = (i % 2 == 0) ? "❤️" : "✨"
            } else if kind == "nudge" {
                symbol = (i % 2 == 0) ? "✨" : "👋"
            } else {
                symbol = emoji
            }

            let label = NSTextField(labelWithString: symbol)
            label.font = NSFont.systemFont(ofSize: CGFloat.random(in: 14...20))
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.isSelectable = false
            label.refusesFirstResponder = true
            label.wantsLayer = true
            label.sizeToFit()
            let xJitter = CGFloat.random(in: -halfSpread...halfSpread)
            let clampedX = min(max(startOriginX + xJitter, 16), max(24, pillWidth - 30))
            label.frame.origin = NSPoint(x: clampedX, y: startOriginY)
            label.alphaValue = 0
            hostView.addSubview(label)

            guard let layer = label.layer else {
                label.removeFromSuperview()
                continue
            }

            let delay = Double(i) * 0.08
            let dur = Double.random(in: 1.45...1.95)
            let riseY = CGFloat.random(in: 68...124)
            let swayX = CGFloat.random(in: -38...38)

            let posAnim = CAKeyframeAnimation(keyPath: "position")
            let p0 = layer.position
            let p1 = NSPoint(x: p0.x + swayX * 0.6, y: p0.y + riseY * 0.35)
            let p2 = NSPoint(x: p0.x - swayX * 0.5, y: p0.y + riseY * 0.7)
            let p3 = NSPoint(x: p0.x + swayX * 0.3, y: p0.y + riseY)
            posAnim.values = [NSValue(point: p0), NSValue(point: p1), NSValue(point: p2), NSValue(point: p3)]
            posAnim.keyTimes = [0.0, 0.33, 0.66, 1.0]

            let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
            opacityAnim.values = [0.0, 0.72, 0.62, 0.0]
            opacityAnim.keyTimes = [0.0, 0.14, 0.72, 1.0]

            let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
            scaleAnim.values = [0.5, 1.15, 1.0, 0.85]
            scaleAnim.keyTimes = [0.0, 0.18, 0.6, 1.0]

            let group = CAAnimationGroup()
            group.animations = [posAnim, opacityAnim, scaleAnim]
            group.duration = dur
            group.beginTime = CACurrentMediaTime() + delay
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false
            group.fillMode = .forwards
            layer.add(group, forKey: "floatReaction")

            DispatchQueue.main.asyncAfter(deadline: .now() + delay + dur + 0.08) {
                label.removeFromSuperview()
            }
        }
    }

    func updateJamBadge() {
        let manager = ListenTogetherManager.shared
        let inRoom = manager.isInRoom
        let locked = manager.isGuestControlLocked
        jamBadgeButton.isHidden = true

        playPauseButton.alphaValue = locked ? 0.38 : 1.0
        previousButton.alphaValue = locked ? 0.38 : 1.0
        nextButton.alphaValue = locked ? 0.38 : 1.0
        waveformProgressView.alphaValue = locked ? 0.45 : 1.0

        playPauseButton.toolTip = locked ? "Listening in Lounge · Leave room to control" : "Play/Pause"
        previousButton.toolTip = locked ? "Listening in Lounge · Leave room to control" : "Previous"
        nextButton.toolTip = locked ? "Listening in Lounge · Leave room to control" : "Next"

        [jamTopButton, upNextJamButton].forEach { btn in
            btn.wantsLayer = true
            btn.layer?.removeAnimation(forKey: "jamHeartbeat")
            btn.layer?.removeAnimation(forKey: "jamGlowPulse")
            btn.layer?.shadowOpacity = 0
        }

        StatusItemManager.shared?.updateMenuBarListenTogetherIcon(isInRoom: inRoom)
    }

    public func expandTrimmerMode() {
        guard let ctx = SmartTrimmerCoordinator.shared.currentMusicContext() else {
            showToastBanner(message: "Play a track first to open Smart Trimmer")
            return
        }
        isHeroTrimmerActive = true
        if isHeroArtworkExpanded {
            stopHeroIdleTimer()
            if isHeroControlsHidden {
                setHeroControlsHidden(false, animated: true)
            }
            delegate?.dynamicIslandDidToggleVisualStage(isActive: false, hostView: nil)
            updateVisualStageContent(state: NowPlayingManager.shared.currentState)
            heroTrimmerOverlay.isHidden = false
            heroTrimmerOverlay.activate(with: ctx)
            return
        }

        if isSettingsExpanded {
            collapseSettings()
        }
        if isSearchFieldActive || !searchField.isHidden {
            collapseSearchField()
            searchField.isHidden = true
            searchField.alphaValue = 0.0
            window?.makeFirstResponder(nil)
        }
        cancelLiveSearch()
        hideSearchResultsPanel()

        isHeroArtworkExpanded = true
        isHeroControlsHidden = false
        activeSettingsMode = .visual
        settingsContainerView.isHidden = true

        topRightStack.isHidden = true
        addToPlaylistButton.isHidden = true
        searchIconButton.isHidden = true
        controlsStack.spacing = 16

        textStack.alphaValue = 1.0
        waveformProgressView.alphaValue = 1.0
        controlsStack.alphaValue = 1.0

        updateVisualStageContent(state: NowPlayingManager.shared.currentState)
        heroTrimmerOverlay.isHidden = false
        heroTrimmerOverlay.activate(with: ctx)
        delegate?.dynamicIslandDidToggleExpanded(expanded: true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true

            NSLayoutConstraint.deactivate(self.collapsedHeroConstraints)
            NSLayoutConstraint.activate(self.expandedHeroConstraints)
            self.heroIdleBottomConstraint?.isActive = false
            self.heroExpandedBottomConstraint?.isActive = true

            self.heroVisualContainer.animator().layer?.cornerRadius = 20
            self.containerPill.layoutSubtreeIfNeeded()
        }

        updateArtworkHighlight()
    }

    func expandSettingsPanel() {
        if isSettingsExpanded {
            updateArtworkHighlight()
            updateBrowserButtonColor()
            updateAddToPlaylistButtonColor()
            updateSettingsThemeHighlight()
            delegate?.dynamicIslandDidToggleExpanded(expanded: true)
            return
        }
        isSettingsExpanded = true
        updateArtworkHighlight()
        updateBrowserButtonColor()
        updateAddToPlaylistButtonColor()
        updateSettingsThemeHighlight()
        
        containerPillBottomCollapsedConstraint?.isActive = false
        containerPillBottomSettingsConstraint?.isActive = true
        delegate?.dynamicIslandDidToggleExpanded(expanded: true)
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, self.isSettingsExpanded else { return }
            self.settingsContainerView.isHidden = false
        }
    }

    func flashGlowOnButton() {
        guard let layer = addToPlaylistButton.layer else { return }
        let baseColor = (PlayerDesign.current == .glassMode) ? NSColor.black : NSColor.white
        let glow = CABasicAnimation(keyPath: "shadowOpacity")
        glow.fromValue = 0.0
        glow.toValue = 0.9
        glow.duration = 0.18
        glow.autoreverses = true
        glow.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let radius = CABasicAnimation(keyPath: "shadowRadius")
        radius.fromValue = 0.0
        radius.toValue = 7.0
        radius.duration = 0.18
        radius.autoreverses = true

        layer.shadowColor = baseColor.cgColor
        layer.shadowOffset = CGSize.zero
        layer.shadowOpacity = 0.0
        layer.add(glow, forKey: "glowOpacity")
        layer.add(radius, forKey: "glowRadius")

        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 1.25
        pulse.duration = 0.12
        pulse.autoreverses = true
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: "glowPulse")
    }

    @objc func repeatTapped() {
        handleHeroMouseActivity(force: true)
        repeatButton.animatePop()
        repeatMode = (repeatMode == .off) ? .one : .off
        updateRepeatButtonColor()
        NowPlayingManager.shared.setRepeatMode(repeatMode)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: repeatMode.displayName)
    }

    @objc func previousTapped() {
        if ListenTogetherManager.shared.isGuestControlLocked {
            showToastBanner(message: "🎧 Locked in Lounge · Leave room to control")
            return
        }
        handleHeroMouseActivity(force: true)
        previousButton.animateBounce(direction: -1.0)
        delegate?.dynamicIslandDidTapPrevious()
    }
    
    @objc func nextTapped() {
        if ListenTogetherManager.shared.isGuestControlLocked {
            showToastBanner(message: "🎧 Locked in Lounge · Leave room to control")
            return
        }
        handleHeroMouseActivity(force: true)
        nextButton.animateBounce(direction: 1.0)
        delegate?.dynamicIslandDidTapNext()
    }
    
    
    @objc func searchIconTapped() {
        if searchField.isHidden || searchField.alphaValue < 0.5 {
            expandSearchField()
        } else {
            collapseSearchField()
        }
    }
    
    public var isSearchFieldActive: Bool {
        return !searchField.isHidden && searchField.alphaValue > 0.05
    }

    func expandSearchField() {
        guard searchField.isHidden || searchField.alphaValue < 0.5 else { return }
        StatusItemManager.shared?.setEditingMode(true)
        
        let xConfig = NSImage.SymbolConfiguration(pointSize: 14.3, weight: .bold)
        if let image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Search")?.withSymbolConfiguration(xConfig) {
            searchIconButton.image = image
        }
        searchIconButton.toolTip = "Close Search"
        
        searchField.alphaValue = 0.0
        searchField.isHidden = false
        
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            
            self.controlsStackCenterX?.isActive = false
            self.controlsStackLeading?.isActive = true
            self.containerPill.layoutSubtreeIfNeeded()
            
            self.searchField.animator().alphaValue = 1.0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.window?.makeFirstResponder(self.searchField)
        })
    }
    
    var isCollapsingSearch = false
    var keepSearchFieldOpenAfterCancel = false
    
    func collapseSearchField() {
        guard !isCollapsingSearch && (!searchField.isHidden || searchField.alphaValue > 0.05) else { return }
        isCollapsingSearch = true
        cancelLiveSearch()
        if isSettingsExpanded && activeSettingsMode == .search { collapseSettings() }
        
        let searchConfig = NSImage.SymbolConfiguration(pointSize: 16.0, weight: .semibold)
        if let image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search YouTube Music")?.withSymbolConfiguration(searchConfig) {
            searchIconButton.image = image
        }
        searchIconButton.toolTip = "Search YouTube Music"
        
        // AppKit may make the shared field editor, rather than the search field,
        // first responder. Resign either one before hiding the field.
        if let window = window {
            let responder = window.firstResponder
            let fieldEditor = searchField.currentEditor()
            if responder === searchField || (fieldEditor != nil && responder === fieldEditor) {
                window.makeFirstResponder(nil)
            }
        }
        StatusItemManager.shared?.setEditingMode(false)
        
        // 2. Fade out searchField quickly (0.10s) so it dissolves BEFORE controlsStack moves
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.searchField.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.searchField.isHidden = true
            self.window?.invalidateCursorRects(for: self.searchField)
            NSCursor.arrow.set()
            
            // 3. Now animate controlsStack back to center smoothly without search field squishing
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                
                self.controlsStackLeading?.isActive = false
                self.controlsStackCenterX?.isActive = true
                self.containerPill.layoutSubtreeIfNeeded()
            }, completionHandler: { [weak self] in
                self?.isCollapsingSearch = false
            })
        })
    }
    
    @objc func networkStatusChanged(_ note: Notification) {
        let isReachable = note.userInfo?["isReachable"] as? Bool ?? true
        if !isReachable {
            if isSearchFieldActive && !searchField.stringValue.isEmpty {
                cancelLiveSearch()
                showSearchPanelStatus("You're offline. Connect to search YouTube Music.")
            }
            showToastBanner(message: "⚡ Offline Mode - No Internet Connection", isWarning: true)
        } else {
            showToastBanner(message: "🟢 Internet Connection Restored!", isWarning: false)
        }
    }

    public func showToastBanner(message: String, isWarning: Bool = false) {
        // Never disturb the player with track playback or queue notifications
        if !isWarning {
            let lower = message.lowercased()
            if message.hasPrefix("▶") || lower.contains("playing") || lower.contains("shuffling") {
                return
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.toastDismissTimer?.invalidate()
            
            self.toastLabel.stringValue = message
            self.toastView.layer?.borderColor = isWarning ?
                NSColor(red: 1.0, green: 0.40, blue: 0.40, alpha: 0.70).cgColor :
                NSColor(white: 1.0, alpha: 0.25).cgColor
            
            self.toastView.isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.toastView.animator().alphaValue = 1.0
            }
            
            self.toastDismissTimer = Timer.scheduledTimer(withTimeInterval: 2.8, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.25
                    self.toastView.animator().alphaValue = 0.0
                }, completionHandler: {
                    self.toastView.isHidden = true
                })
            }
        }
    }
    
    @objc func searchSubmitted() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if URLFilter.containsLink(query) {
            searchField.stringValue = ""
            showToastBanner(message: "⚠️ Links/URLs are not allowed in search", isWarning: true)
            return
        }
        if !query.isEmpty && !NetworkMonitor.shared.isReachable {
            showToastBanner(message: "⚡ Offline: Internet connection required to search", isWarning: true)
            return
        }
        searchField.stringValue = ""
        collapseSearchField()
        window?.makeFirstResponder(nil)
        if !query.isEmpty {
            delegate?.dynamicIslandDidSearch(query: query)
        }
    }
    
    @objc func playPauseTapped() {
        if ListenTogetherManager.shared.isGuestControlLocked {
            showToastBanner(message: "🎧 Locked in Lounge · Leave room to control")
            return
        }
        handleHeroMouseActivity(force: true)
        playPauseButton.animatePop()
        let isPlaying = NowPlayingManager.shared.currentState.isPlaying
        let nextPlayState = !isPlaying
        let playIcon = nextPlayState ? "pause.fill" : "play.fill"
        lastPlayPauseIcon = playIcon
        let config = NSImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        if let image = NSImage(systemSymbolName: playIcon, accessibilityDescription: "Play/Pause")?.withSymbolConfiguration(config) {
            playPauseButton.image = image
        }
        delegate?.dynamicIslandDidTapPlayPause()
    }
    
    @objc func likeTapped() {
        handleHeroMouseActivity(force: true)
        let nextLiked = !NowPlayingManager.shared.currentState.isLiked
        isLiked = nextLiked
        lastLikeState = nextLiked
        likeButton.animateHeartPop()
        let iconName = isLiked ? "heart.fill" : "heart"
        let config = NSImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Like")?.withSymbolConfiguration(config) {
            likeButton.image = image
        }
        updateLikeButtonColor()
        NowPlayingManager.shared.toggleLike()
        if isLiked && ListenTogetherManager.shared.isInRoom {
            ListenTogetherManager.shared.sendReaction(emoji: "❤️", kind: "like")
        }
    }
    
    public func updateDownloadButtonState() {
        let state = NowPlayingManager.shared.currentState
        guard !state.title.isEmpty, state.title != "Not Playing" else {
            downloadButton.downloadState = .idleDownload
            downloadButton.toolTip = "Download Song"
            return
        }

        if NowPlayingManager.shared.engineMode == .offline {
            downloadButton.downloadState = .completed
            downloadButton.toolTip = "Downloaded (Available Offline)"
            return
        }

        let cleanT = LyricsManager.cleanSongInfo(state.title)
        let cleanA = LyricsManager.cleanSongInfo(state.artist)
        let vid = state.videoId.isEmpty ? DownloadManager.extractVideoID(from: state.pageUrl) : state.videoId

        let isAlreadyDownloaded = LocalLibraryManager.shared.allTracks.contains { track in
            if let v = vid, let tv = track.ytVideoId, !tv.isEmpty, tv == v {
                return true
            }
            let matchTitle = track.title.lowercased() == cleanT.lowercased() || track.cleanTitle.lowercased() == cleanT.lowercased()
            let matchArtist = cleanA.isEmpty || track.artist.lowercased() == cleanA.lowercased() || track.cleanArtist.lowercased() == cleanA.lowercased()
            return matchTitle && (cleanA.isEmpty || matchArtist)
        }

        if isAlreadyDownloaded {
            downloadButton.downloadState = .completed
            downloadButton.toolTip = "Downloaded (Available Offline)"
            return
        }

        let idToLookup = vid ?? cleanT
        if let taskInfo = DownloadManager.shared.statusFor(id: idToLookup, videoId: vid) {
            switch taskInfo.status {
            case .queued:
                downloadButton.downloadState = .queued
            case .downloading(let progress, let eta, _):
                downloadButton.downloadState = .downloading(progress: progress, eta: eta)
            case .completed:
                downloadButton.downloadState = .completed
            case .failed:
                downloadButton.downloadState = .idleDownload
            }
        } else {
            downloadButton.downloadState = .idleDownload
        }
    }

    @objc func downloadCurrentTrackTapped() {
        downloadButton.animatePop()
        let state = NowPlayingManager.shared.currentState
        guard !state.title.isEmpty, state.title != "Not Playing" else {
            showToastBanner(message: "⚠️ Nothing playing right now", isWarning: true)
            return
        }

        if NowPlayingManager.shared.engineMode == .offline {
            showToastBanner(message: "✓ Currently playing offline track")
            return
        }

        let cleanT = LyricsManager.cleanSongInfo(state.title)
        let cleanA = LyricsManager.cleanSongInfo(state.artist)
        let vid = state.videoId.isEmpty ? (DownloadManager.extractVideoID(from: state.pageUrl) ?? "") : state.videoId
        let idToUse = vid.isEmpty ? "\(cleanT)_\(cleanA)" : vid

        switch downloadButton.downloadState {
        case .queued, .downloading:
            DownloadManager.shared.cancelTask(id: idToUse)
            downloadButton.downloadState = .idleDownload
        case .completed:
            break
        case .idleDownload, .unavailable:
            DownloadManager.shared.queueTrack(
                id: idToUse,
                urlOrVideoId: vid.isEmpty ? state.pageUrl : vid,
                title: state.title,
                artist: state.artist,
                artworkUrl: state.artworkUrl
            ) { [weak self] success, message in
                DispatchQueue.main.async {
                    if !success {
                        self?.showToastBanner(message: message, isWarning: true)
                    }
                    self?.updateDownloadButtonState()
                }
            }
            updateDownloadButtonState()
        }
    }

    @objc func offlineLibraryTapped() {
        if isHeroArtworkExpanded {
            collapseHeroStage()
        }
        collapseSettings()
        delegate?.dynamicIslandDidTapOfflineLibrary()
    }

    private static func makeCurvyYouTubeIcon() -> NSImage {
        let size = NSSize(width: 14.5, height: 10.5)
        let img = NSImage(size: size, flipped: false) { rect in
            let outer = NSBezierPath(roundedRect: rect, xRadius: 3.6, yRadius: 3.6)
            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: rect.minX + 5.6, y: rect.minY + 2.8))
            tri.line(to: NSPoint(x: rect.minX + 5.6, y: rect.maxY - 2.8))
            tri.line(to: NSPoint(x: rect.minX + 9.8, y: rect.midY))
            tri.close()
            outer.append(tri)
            outer.windingRule = .evenOdd
            NSColor.black.setFill()
            outer.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    @objc func fullScreenTapped() {
        fullScreenButton.animatePop()
        if isHeroArtworkExpanded {
            collapseHeroStage()
        }
        collapseSettings()
        StatusItemManager.shared?.presentYouTubeWindow()
    }
    
    func updateBrowserButtonColor() {
        let isLight = (PlayerDesign.current == .glassMode || (PlayerDesign.current == .liquidFluid && !SystemAppearanceHelper.isDarkSystemAppearance))
        let activeTint = isLight ? NSColor.lightThemeSelector : NSColor.darkThemeSelector
        let baseTint: NSColor
        switch PlayerDesign.current {
        case .glassMode:
            baseTint = NSColor(red: 0.082, green: 0.082, blue: 0.082, alpha: 1.0)
        case .liquidFluid:
            baseTint = SystemAppearanceHelper.controlButtonTint(for: .liquidFluid)
        case .adaptive:
            baseTint = NSColor(white: 0.80, alpha: 1.0)
        case .darkMode:
            baseTint = NSColor(white: 0.85, alpha: 1.0)
        }

        if isSettingsExpanded && activeSettingsMode == .preferences {
            browserButton.contentTintColor = activeTint
        } else {
            browserButton.contentTintColor = baseTint
        }
        jamTopButton.contentTintColor = isListenAlongVisible ? activeTint : baseTint
    }

    func updateAddToPlaylistButtonColor() {
        if isSettingsExpanded && activeSettingsMode == .playlist {
            let isLight = (PlayerDesign.current == .glassMode || (PlayerDesign.current == .liquidFluid && !SystemAppearanceHelper.isDarkSystemAppearance))
            addToPlaylistButton.contentTintColor = isLight ? NSColor.lightThemeSelector : NSColor.darkThemeSelector
        } else {
            switch PlayerDesign.current {
            case .glassMode:
                addToPlaylistButton.contentTintColor = NSColor(red: 0.082, green: 0.082, blue: 0.082, alpha: 1.0)
            case .liquidFluid:
                addToPlaylistButton.contentTintColor = SystemAppearanceHelper.controlButtonTint(for: .liquidFluid)
            case .adaptive:
                addToPlaylistButton.contentTintColor = NSColor(white: 0.80, alpha: 1.0)
            case .darkMode:
                addToPlaylistButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
            }
        }
    }

    public func setResetPositionButtonHidden(_ isHidden: Bool) {}

    public override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func mouseDown(with event: NSEvent) {
        handleHeroMouseActivity(force: true)
        if event.clickCount == 2 {
            if isSettingsExpanded && activeSettingsMode == .preferences {
                collapseSettings()
            } else {
                expandPreferences()
            }
            return
        }
        if isSettingsExpanded {
            let location = convert(event.locationInWindow, from: nil)
            let settingsFrame = convert(settingsContainerView.bounds, from: settingsContainerView)
            let buttonFrame = convert(browserButton.bounds, from: browserButton)
            let playlistButtonFrame = convert(addToPlaylistButton.bounds, from: addToPlaylistButton)
            if settingsFrame.contains(location) {
                super.mouseDown(with: event)
                return
            }
            if !buttonFrame.contains(location) && !playlistButtonFrame.contains(location) {
                collapseSettings()
                return
            }
        }
        let localPoint = convert(event.locationInWindow, from: nil)
        let hit = hitTest(localPoint)
        if hit == self || hit == containerPill {
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = heroTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        heroTrackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        handleHeroMouseActivity()
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        handleHeroMouseActivity()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if isHeroArtworkExpanded && !isHeroControlsHidden {
            startHeroIdleTimer()
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        handleHeroMouseActivity(force: true)
    }

    public override var acceptsFirstResponder: Bool {
        return true
    }

    public override func keyDown(with event: NSEvent) {
        if let responder = window?.firstResponder {
            if responder is NSText || responder is NSTextView || responder is NSTextField || responder is NSSearchField {
                super.keyDown(with: event)
                return
            }
        }

        // Same as StatusItemManager's guard: focus on an editable element inside
        // the embedded YouTube Music WKWebView reports firstResponder as the
        // WKWebView itself, so check the JS-tracked flag too.
        if NowPlayingManager.shared.isWebTextFieldFocused || isSearchFieldActive {
            super.keyDown(with: event)
            return
        }

        if KeyboardCommandHandler.handle(keyCode: event.keyCode,
                                         modifierFlags: event.modifierFlags,
                                         isRepeat: event.isARepeat,
                                         showOverlay: { text in
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: text)
        }) {
            return
        }
        super.keyDown(with: event)
    }

    override func layout() {
        super.layout()
        glassSheenLayer.frame = containerPill.bounds
        cylindricalLensLayer.frame = containerPill.bounds
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
        updateSettingsThemeHighlight()
    }

    @objc func appearanceChangedNotification() {
        applyTheme()
        updateSettingsThemeHighlight()
    }

    // MARK: - Drag-and-Drop Audio Playback on Popped-Out Player

    private func handleDroppedAudioFiles(_ urls: [URL]) {
        guard let firstURL = urls.first else { return }
        NowPlayingManager.shared.playEphemeralDroppedFile(url: firstURL)
        let title = firstURL.deletingPathExtension().lastPathComponent
        showToastBanner(message: "▶ \(title)")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return containerPill.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return containerPill.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        containerPill.draggingExited(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        containerPill.draggingEnded(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return containerPill.performDragOperation(sender)
    }
}

final class PillContainerView: NSView {
    var onBackgroundClick: (() -> Void)?
    var onMouseMove: (() -> Void)?
    var onAudioFilesDropped: (([URL]) -> Void)?
    private var trackingArea: NSTrackingArea?
    private var savedBorderWidth: CGFloat = 1.0
    private var savedBorderColor: CGColor?
    private var isDragHighlightActive: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    private func setDropHighlight(_ active: Bool) {
        guard isDragHighlightActive != active else { return }
        isDragHighlightActive = active
        if active {
            savedBorderWidth = layer?.borderWidth ?? 1.0
            savedBorderColor = layer?.borderColor
            layer?.borderWidth = 2.0
            layer?.borderColor = NSColor(red: 0.98, green: 0.25, blue: 0.35, alpha: 0.95).cgColor
        } else {
            layer?.borderWidth = savedBorderWidth
            layer?.borderColor = savedBorderColor ?? NSColor(white: 1.0, alpha: 0.15).cgColor
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = AudioDropValidator.extractAudioURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return [] }
        setDropHighlight(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = AudioDropValidator.extractAudioURLs(from: sender.draggingPasteboard)
        return urls.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setDropHighlight(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setDropHighlight(false)
        let urls = AudioDropValidator.extractAudioURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onAudioFilesDropped?(urls)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseMove?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMove?()
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        onMouseMove?()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseMove?()
        let localPoint = convert(event.locationInWindow, from: nil)
        if hitTest(localPoint) == self {
            onBackgroundClick?()
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}
