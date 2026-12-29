import AppKit
import AVFoundation

/// The whole native YouTube experience: gradient backdrop, glass sidebar, top bar with
/// search, and the feed. Video playback itself still happens in the web player.
final class NativeShellView: NSView {
    // MARK: Callbacks (wired up by MainVideoWindowController)
    var onOpenVideo: ((NativeVideo) -> Void)?
    var onOpenWebURL: ((URL) -> Void)?
    var onOpenShorts: (() -> Void)?
    var onAvatarTap: ((NSView) -> Void)?
    var onNavigationStateChange: (() -> Void)?
    var onWillNavigateNative: (() -> Void)?
    var onWillOpenLocalPlayer: (() -> Void)?

    // MARK: State
    private enum Source: Equatable {
        case browse(String)
        case channel(id: String, name: String, params: String?, fallbackURL: URL?)
        case search(String)
        case downloads
        case watchHistory
        case library(playlistId: String?)

        var continuationEndpoint: String {
            switch self {
            case .browse, .channel, .downloads, .watchHistory, .library: return "browse"
            case .search: return "search"
            }
        }
    }

    private let backdrop = GradientBackdropView()
    private let sidebar = NativeSidebarView()
    private let topBar = NativeTopBarView()
    private let browse = NativeBrowseView()
    private let localPlayer = NativeLocalPlayerView()
    let contentArea = NSView()
    private var localDownloads: [NativeVideo] = []
    private var currentLocalIndex: Int = -1
    var isLocalPlayerVisible: Bool { !localPlayer.isHidden }
    var isBrowseVisible: Bool { !browse.isHidden && !isLocalPlayerVisible }
    var isSearchFieldFocused: Bool { topBar.isSearchFieldFocused }

    func activeLocalTrimContext() -> ActiveTrimContext? {
        guard isLocalPlayerVisible else { return nil }
        return localPlayer.activeTrimContext()
    }

    func seekLocalPlayer(to seconds: Double) {
        guard isLocalPlayerVisible else { return }
        localPlayer.seekToTrimSeconds(seconds)
    }

    func localPlayerCurrentTime() -> Double {
        return localPlayer.currentTrimPlayheadTime()
    }

    func setLocalPlayerTrimmerPaused(_ paused: Bool) {
        guard isLocalPlayerVisible else { return }
        localPlayer.setTrimmerPlaybackPaused(paused)
    }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private var sidebarWidth: NSLayoutConstraint!
    private var contentTopToSidebar: NSLayoutConstraint!
    private var contentTopToEdge: NSLayoutConstraint!
    private var contentLeadingToSidebar: NSLayoutConstraint!
    private var contentLeadingToEdge: NSLayoutConstraint!
    private var contentLeadingFlush: NSLayoutConstraint!
    private var browseLeadingToSidebar: NSLayoutConstraint!
    private var browseLeadingToEdge: NSLayoutConstraint!
    private var browseTopToSidebar: NSLayoutConstraint!
    private var browseTopToEdge: NSLayoutConstraint!
    private var contentTrailingNormal: NSLayoutConstraint!
    private var contentTrailingFlush: NSLayoutConstraint!
    private var contentBottomNormal: NSLayoutConstraint!
    private var contentBottomFlush: NSLayoutConstraint!
    private var isSidebarCollapsed = false
    private var isEmbeddedMode = false

    private var current: Source?
    private var history: [Source] = []
    private var searchParams: String?
    private var searchParamsQuery = ""
    private var searchFilters: [NativeSearchFilterGroup] = []
    private var currentChannelHeader: NativeChannelHeader?
    private var currentChannelTabs: [NativeChannelTab] = []
    private var historyObserver: NSObjectProtocol?
    private var playlistsObserver: NSObjectProtocol?
    private var chips: [NativeChip] = []
    private var selectedChip: String?
    private var continuation: String?
    private var continuationEndpoint = "browse"
    private var seenIDs = Set<String>()
    private var isLoadingMore = false
    private var generation = 0
    private var hasLoadedOnce = false
    private var lastLoadDate = Date.distantPast
    private var loadedAvatarURL: URL?
    private var avatarTask: URLSessionDataTask?

    private static let homeID = NativeDestination.home.browseId ?? "FEwhat_to_watch"

    var canGoBack: Bool { history.count > 1 }

    // MARK: Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true

        [backdrop, topBar, sidebar, contentArea, browse].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        contentArea.wantsLayer = true
        contentArea.layer?.cornerRadius = 22
        contentArea.layer?.masksToBounds = true

        localPlayer.translatesAutoresizingMaskIntoConstraints = false
        localPlayer.isHidden = true
        contentArea.addSubview(localPlayer)
        NSLayoutConstraint.activate([
            localPlayer.topAnchor.constraint(equalTo: contentArea.topAnchor),
            localPlayer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
            localPlayer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            localPlayer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor)
        ])

        sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: 224)
        contentTopToSidebar = contentArea.topAnchor.constraint(equalTo: sidebar.topAnchor)
        contentTopToEdge = contentArea.topAnchor.constraint(equalTo: topAnchor)
        contentLeadingToSidebar = contentArea.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 14)
        contentLeadingToEdge = contentArea.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        contentLeadingFlush = contentArea.leadingAnchor.constraint(equalTo: leadingAnchor)
        browseLeadingToSidebar = browse.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 8)
        browseLeadingToEdge = browse.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0)
        browseTopToSidebar = browse.topAnchor.constraint(equalTo: sidebar.topAnchor)
        browseTopToEdge = browse.topAnchor.constraint(equalTo: topAnchor)
        contentTrailingNormal = contentArea.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        contentTrailingFlush = contentArea.trailingAnchor.constraint(equalTo: trailingAnchor)
        contentBottomNormal = contentArea.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        contentBottomFlush = contentArea.bottomAnchor.constraint(equalTo: bottomAnchor)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),

            topBar.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 54),

            sidebar.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            sidebar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            sidebarWidth,

            contentTopToSidebar,
            contentLeadingToSidebar,
            contentTrailingNormal,
            contentBottomNormal,

            browseTopToSidebar,
            browseLeadingToSidebar,
            browse.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            browse.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        sidebar.setSelected(.home)

        sidebar.onSelect = { [weak self] destination in self?.select(destination) }
        topBar.onToggleSidebar = { [weak self] in self?.toggleSidebar() }
        topBar.onLogoTap = { [weak self] in self?.select(.home) }
        topBar.onSearch = { [weak self] query in self?.search(query) }
        sidebar.onSelectFilter = { [weak self] params in self?.applySearchFilter(params) }
        topBar.onAvatarTap = { [weak self] view in self?.onAvatarTap?(view) }

        browse.onOpen = { [weak self] video in
            guard let self else { return }
            if let localURL = video.localFileURL {
                self.openLocalVideo(video, url: localURL)
            } else {
                self.onOpenVideo?(video)
            }
        }
        browse.onOpenChannel = { [weak self] video in
            self?.openChannel(for: video)
        }
        browse.onSelectChannelTab = { [weak self] tab in
            self?.selectChannelTab(tab)
        }
        browse.onToggleSubscribe = { [weak self] header in
            self?.toggleSubscribe(header: header)
        }
        browse.onOpenChannelWeb = { [weak self] header in
            if let url = URL(string: "https://www.youtube.com/channel/\(header.channelId)") {
                self?.onOpenWebURL?(url)
            }
        }
        browse.onRevealInFinder = { video in
            if let url = video.localFileURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        browse.onDeleteLocal = { [weak self] video in
            guard let self, let url = video.localFileURL else { return }
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            self.loadDownloads()
        }
        browse.onRemoveFromHistory = { video in
            YouTubeDatabaseManager.shared.deleteHistory(videoId: video.id)
        }
        browse.onClearHistory = { [weak self] in
            self?.confirmClearHistory()
        }
        browse.onAddToPlaylist = { video, playlistId in
            let ok = YouTubeDatabaseManager.shared.addVideoToPlaylist(
                playlistId: playlistId,
                videoId: video.id,
                title: video.title,
                channel: video.channel,
                duration: 0
            )
            FloatingHUDWindowController.shared.showCustomTextOverlay(
                text: ok ? "Saved to Library" : "Already in playlist"
            )
        }
        browse.onCreatePlaylistAndAdd = { [weak self] video in
            self?.promptCreatePlaylist(adding: video)
        }
        browse.onRemoveFromPlaylist = { [weak self] video, playlistId in
            YouTubeDatabaseManager.shared.removeVideoFromPlaylist(playlistId: playlistId, videoId: video.id)
            if case .library(let pid)? = self?.current {
                self?.loadLibrary(playlistId: pid)
            }
        }
        browse.onSelectChip = { [weak self] chip in self?.selectChip(chip) }
        browse.onNeedMore = { [weak self] in self?.loadMore() }
        browse.onRetry = { [weak self] in self?.reloadCurrent() }

        localPlayer.onClose = { [weak self] in self?.closeLocalPlayer() }
        localPlayer.onPlayNext = { [weak self] in self?.playAdjacentLocal(offset: 1) }
        localPlayer.onPlayPrevious = { [weak self] in self?.playAdjacentLocal(offset: -1) }
        localPlayer.onProgressUpdated = { [weak self] _, _ in
            if self?.current == .downloads, self?.localPlayer.isHidden == true {
                self?.loadDownloads()
            }
        }

        historyObserver = NotificationCenter.default.addObserver(
            forName: YouTubeDatabaseManager.historyDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.current == .watchHistory, !self.browse.isHidden else { return }
            self.loadWatchHistory()
        }
        playlistsObserver = NotificationCenter.default.addObserver(
            forName: YouTubeDatabaseManager.playlistsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, case .library(let pid)? = self.current, !self.browse.isHidden else { return }
            self.loadLibrary(playlistId: pid)
        }
    }

    deinit {
        if let historyObserver {
            NotificationCenter.default.removeObserver(historyObserver)
        }
        if let playlistsObserver {
            NotificationCenter.default.removeObserver(playlistsObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Public

    /// Called every time the shell becomes visible. Loads Home the first time.
    func activate() {
        if hasLoadedOnce {
            // Coming back after a while: refresh so the feed isn't stale.
            if Date().timeIntervalSince(lastLoadDate) > 15 * 60 { reloadCurrent() }
            return
        }
        hasLoadedOnce = true
        history = [.browse(Self.homeID)]
        load(.browse(Self.homeID))
    }

    func setLoadingIndicator(_ loading: Bool) {
        browse.setLoading(loading)
    }

    func reloadCurrent() {
        guard let current else { activate(); return }
        load(current)
    }

    /// Sign-in state changed: drop the hidden session so the next load uses the new account.
    func accountDidChange() {
        generation += 1 // ignore answers to requests made for the old account
        loadedAvatarURL = nil
        avatarTask?.cancel()
        topBar.setAvatarImage(nil)
        topBar.setPremium(false)
        InnerTubeClient.shared.shutdown()
        guard hasLoadedOnce else { return }
        reloadCurrent()
    }

    func refreshAvatar(signedIn: Bool) {
        guard signedIn else {
            loadedAvatarURL = nil
            avatarTask?.cancel()
            topBar.setAvatarImage(nil)
            topBar.setPremium(false)
            return
        }
        InnerTubeClient.shared.fetchAccountInfo { [weak self] url, isPremium in
            guard let self else { return }
            self.topBar.setPremium(isPremium)
            guard let url, url != self.loadedAvatarURL else { return }
            self.avatarTask?.cancel()
            let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let self, let data, let image = NSImage(data: data) else { return }
                DispatchQueue.main.async {
                    self.loadedAvatarURL = url
                    self.topBar.setAvatarImage(image)
                }
            }
            self.avatarTask = task
            task.resume()
        }
    }

    func focusSearch() {
        window?.makeFirstResponder(topBar.searchField)
        topBar.searchField.selectText(nil)
    }

    func hideSearchSuggestions() {
        topBar.hideSuggestions()
    }

    func goBack() {
        guard history.count > 1 else { return }
        history.removeLast()
        if let previous = history.last { load(previous) }
    }

    // MARK: Navigation

    func setEmbeddedMode(_ embedded: Bool) {
        isEmbeddedMode = embedded
        backdrop.isHidden = embedded
        topBar.isHidden = embedded
        sidebar.isHidden = embedded || !browse.isHidden
        if embedded {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentArea.layer?.backgroundColor = NSColor.clear.cgColor
            browse.layer?.backgroundColor = NSColor.clear.cgColor
        }
        browseTopToSidebar.isActive = !embedded
        browseTopToEdge.isActive = embedded
        if embedded {
            contentTopToSidebar.isActive = false
            contentTopToEdge.isActive = true
        } else {
            contentTopToEdge.isActive = false
            contentTopToSidebar.isActive = true
        }
        syncSidebarLeadingConstraints()
        layoutSubtreeIfNeeded()
    }

    func applyHostTheme(
        isLight: Bool,
        accent: NSColor,
        glassFill: NSColor? = nil,
        glassStrongFill: NSColor? = nil,
        glassBorder: NSColor? = nil,
        textPrimary: NSColor? = nil,
        textSecondary: NSColor? = nil
    ) {
        appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        NativeTheme.apply(
            isLight: isLight,
            accent: accent,
            glassFill: glassFill,
            glassStrongFill: glassStrongFill,
            glassBorder: glassBorder,
            textPrimary: textPrimary,
            textSecondary: textSecondary
        )
        layer?.backgroundColor = NSColor.clear.cgColor
        contentArea.layer?.backgroundColor = NSColor.clear.cgColor
        browse.refreshTheme(isLight: isLight)
        needsDisplay = true
    }

    func selectDestination(_ destination: NativeDestination) {
        select(destination)
    }

    func performExternalSearch(_ query: String) {
        search(query)
    }

    private func syncSidebarLeadingConstraints() {
        let showSidebar = !isEmbeddedMode && !sidebar.isHidden
        contentLeadingToEdge.isActive = false
        contentLeadingToSidebar.isActive = false
        contentLeadingToSidebar.isActive = showSidebar
        contentLeadingToEdge.isActive = !showSidebar

        browseLeadingToEdge.isActive = false
        browseLeadingToSidebar.isActive = false
        browseLeadingToSidebar.isActive = showSidebar
        browseLeadingToEdge.isActive = !showSidebar
    }

    func setLocalPlayerFullscreen(_ fullscreen: Bool) {
        if fullscreen { hideSearchSuggestions() }
        topBar.isHidden = fullscreen || isEmbeddedMode
        sidebar.isHidden = fullscreen || isEmbeddedMode || !browse.isHidden
        contentArea.layer?.cornerRadius = fullscreen ? 0 : 22
        if fullscreen || isEmbeddedMode {
            contentTopToSidebar.isActive = false
            contentLeadingToSidebar.isActive = false
            contentLeadingToEdge.isActive = false
            contentTrailingNormal.isActive = false
            contentBottomNormal.isActive = false

            contentTopToEdge.isActive = true
            contentLeadingFlush.isActive = true
            contentTrailingFlush.isActive = true
            contentBottomFlush.isActive = true
        } else {
            contentTopToEdge.isActive = false
            contentLeadingFlush.isActive = false
            contentTrailingFlush.isActive = false
            contentBottomFlush.isActive = false

            contentTopToSidebar.isActive = true
            contentTrailingNormal.isActive = true
            contentBottomNormal.isActive = true
            syncSidebarLeadingConstraints()
        }
        localPlayer.setFullscreenUI(fullscreen)
        layoutSubtreeIfNeeded()
    }

    func setBrowseVisible(_ visible: Bool) {
        browse.isHidden = !visible
        if visible {
            topBar.isHidden = isEmbeddedMode
            sidebarWidth.constant = isSidebarCollapsed ? 76 : 224
            sidebar.setCollapsed(isSidebarCollapsed)
        }
        // Give the web player full width when watching a video when not on Home.
        sidebar.isHidden = isEmbeddedMode || !visible
        syncSidebarLeadingConstraints()
        layoutSubtreeIfNeeded()
    }

    func closeLocalPlayer() {
        guard !localPlayer.isHidden else { return }
        localPlayer.stop()
        localPlayer.isHidden = true
        setBrowseVisible(true)
        if current == .downloads { loadDownloads() }
        onNavigationStateChange?()
    }

    private func openLocalVideo(_ video: NativeVideo, url: URL) {
        onWillOpenLocalPlayer?()
        if MPVLibrary.shared.isAvailable {
            self.currentLocalIndex = self.localDownloads.firstIndex(where: { $0.id == video.id }) ?? -1
            self.setBrowseVisible(false)
            self.localPlayer.isHidden = false
            self.contentArea.layoutSubtreeIfNeeded()
            let hasPrev = self.currentLocalIndex > 0
            let hasNext = self.currentLocalIndex >= 0 && self.currentLocalIndex + 1 < self.localDownloads.count
            self.localPlayer.play(url: url, title: video.title, hasNext: hasNext, hasPrevious: hasPrev, useMPV: true)
            self.onNavigationStateChange?()
            return
        }

        let ext = url.pathExtension.lowercased()
        let asset = AVURLAsset(url: url)
        Task { @MainActor in
            let playable = (try? await asset.load(.isPlayable)) ?? false
            let videoTracks = try? await asset.loadTracks(withMediaType: .video)
            var videoDecodable = true
            if let vTrack = videoTracks?.first {
                videoDecodable = (try? await vTrack.load(.isDecodable)) ?? false
            }
            let useNativeAV = playable && videoDecodable && ext != "webm" && ext != "mkv"
            self.currentLocalIndex = self.localDownloads.firstIndex(where: { $0.id == video.id }) ?? -1
            self.setBrowseVisible(false)
            self.localPlayer.isHidden = false
            self.contentArea.layoutSubtreeIfNeeded()
            let hasPrev = self.currentLocalIndex > 0
            let hasNext = self.currentLocalIndex >= 0 && self.currentLocalIndex + 1 < self.localDownloads.count
            self.localPlayer.play(url: url, title: video.title, hasNext: hasNext, hasPrevious: hasPrev, useWebFallback: !useNativeAV)
            self.onNavigationStateChange?()
        }
    }

    private func playAdjacentLocal(offset: Int) {
        let nextIndex = currentLocalIndex + offset
        guard nextIndex >= 0, nextIndex < localDownloads.count else { return }
        let video = localDownloads[nextIndex]
        if let url = video.localFileURL {
            openLocalVideo(video, url: url)
        }
    }

    private func loadWatchHistory() {
        current = .watchHistory
        generation += 1
        let gen = generation
        resetPagination()
        selectedChip = nil
        chips = []
        browse.isHistoryMode = true
        sidebar.setSelected(.watchHistory)
        browse.clearForLoading()
        browse.setLoading(true)
        onNavigationStateChange?()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let records = YouTubeDatabaseManager.shared.fetchHistory(limit: 100)
            let items: [NativeVideo] = records.map { record in
                let durStr = Self.formatDuration(record.duration)
                let progress: Double = record.duration > 0
                    ? min(max(record.lastPosition / record.duration, 0), 1)
                    : 0
                return NativeVideo(
                    id: record.videoId,
                    kind: .video,
                    title: record.title,
                    channel: record.channel.isEmpty ? "YouTube" : record.channel,
                    meta: "Watched \(record.relativePlayedTimeString)",
                    duration: durStr,
                    thumbnailURL: URL(string: record.artworkUrl),
                    isLive: false,
                    progress: progress,
                    localFileURL: nil
                )
            }

            DispatchQueue.main.async {
                guard let self, self.current == .watchHistory, self.generation == gen else { return }
                self.browse.setLoading(false)
                if items.isEmpty {
                    self.browse.showMessage("No watch history yet.\nVideos you watch in Mooziac will appear here.", canRetry: false)
                } else {
                    self.browse.setContent(hero: nil, videos: items, chips: [], selectedChip: nil)
                }
            }
        }
    }

    private func loadDownloads() {
        current = .downloads
        generation += 1
        let gen = generation
        resetPagination()
        selectedChip = nil
        chips = []
        browse.isHistoryMode = false
        sidebar.setSelected(.downloads)
        browse.clearForLoading()
        browse.setLoading(true)
        onNavigationStateChange?()

        let dir = YouTubeDownloadService.shared.downloadsDir
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let exts = Set(["mp4", "mov", "m4v", "webm", "mkv", "m4a", "mp3"])
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )) ?? []

            let mediaURLs = urls
                .filter { url in
                    let ext = url.pathExtension.lowercased()
                    guard exts.contains(ext) else { return false }
                    // Skip yt-dlp intermediate unmerged stream files like *.f251.webm, *.f616.mp4
                    let stem = url.deletingPathExtension().lastPathComponent
                    if stem.range(of: #"\.f\d+(-\d+)?$"#, options: .regularExpression) != nil {
                        return false
                    }
                    return true
                }
                .sorted {
                    let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return d1 > d2
                }

            var items: [NativeVideo] = []
            for url in mediaURLs {
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
                let bytes = Int64(vals?.fileSize ?? 0)
                let sizeStr = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)

                let asset = AVURLAsset(url: url)
                let sec = CMTimeGetSeconds(asset.duration)
                let durStr = (sec.isFinite && sec > 0)
                    ? Self.formatDuration(sec)
                    : url.pathExtension.uppercased()

                var resLabel = ""
                if let track = asset.tracks(withMediaType: .video).first {
                    let sz = track.naturalSize.applying(track.preferredTransform)
                    let h = Int(min(abs(sz.width), abs(sz.height)))
                    if h >= 2160 { resLabel = "4K" }
                    else if h >= 1440 { resLabel = "1440p" }
                    else if h >= 1080 { resLabel = "1080p" }
                    else if h >= 720 { resLabel = "720p" }
                    else if h > 0 { resLabel = "\(h)p" }
                }
                let meta = [resLabel, sizeStr].filter { !$0.isEmpty }.joined(separator: " · ")
                let progress = NativeLocalPlayerView.savedProgress(for: url)
                let title = url.deletingPathExtension().lastPathComponent
                items.append(NativeVideo(
                    id: url.path,
                    kind: .video,
                    title: title,
                    channel: "Downloaded",
                    meta: meta,
                    duration: durStr,
                    thumbnailURL: url,
                    isLive: false,
                    progress: progress,
                    localFileURL: url
                ))
            }

            DispatchQueue.main.async {
                guard let self, self.current == .downloads, self.generation == gen else { return }
                self.browse.setLoading(false)
                self.localDownloads = items
                if items.isEmpty {
                    self.browse.showMessage("No downloaded videos yet.\nDownload any video from YouTube to watch it in 4K here.", canRetry: false)
                } else {
                    self.browse.setContent(hero: nil, videos: items, chips: [], selectedChip: nil)
                }
            }
        }
    }

    private static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds > 0 else { return "" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private func confirmClearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear Watch History?"
        alert.informativeText = "This will remove all locally stored watch history records. This action cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            YouTubeDatabaseManager.shared.clearHistory()
        }
    }

    private func loadLibrary(playlistId: String?) {
        current = .library(playlistId: playlistId)
        generation += 1
        let gen = generation
        resetPagination()
        browse.isHistoryMode = false
        browse.activeLibraryPlaylistId = playlistId
        sidebar.setSelected(.library)
        browse.clearForLoading()
        browse.setLoading(true)
        onNavigationStateChange?()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let playlists = YouTubeDatabaseManager.shared.fetchPlaylists()
            var libChips: [NativeChip] = [NativeChip(title: "All Saved", token: "lib:all", isSelected: playlistId == nil)]
            for pl in playlists {
                libChips.append(NativeChip(title: "\(pl.name) (\(pl.itemCount))", token: "lib:\(pl.id)", isSelected: playlistId == pl.id))
            }
            libChips.append(NativeChip(title: "+ New Playlist", token: "lib:new", isSelected: false))

            let records: [LocalPlaylistItemRecord]
            let activeTitle: String
            if let pid = playlistId, let pl = playlists.first(where: { $0.id == pid }) {
                records = YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pid)
                activeTitle = "\(pl.name) (\(pl.itemCount))"
            } else {
                var seen = Set<String>()
                var all: [LocalPlaylistItemRecord] = []
                for pl in playlists {
                    for item in YouTubeDatabaseManager.shared.fetchPlaylistVideos(playlistId: pl.id) {
                        if seen.insert(item.videoId).inserted {
                            all.append(item)
                        }
                    }
                }
                records = all
                activeTitle = "All Saved"
            }

            let items: [NativeVideo] = records.map { r in
                NativeVideo(
                    id: r.videoId,
                    kind: .video,
                    title: r.title,
                    channel: r.channel.isEmpty ? "YouTube" : r.channel,
                    meta: "Saved in Library",
                    duration: Self.formatDuration(r.duration),
                    thumbnailURL: URL(string: r.artworkUrl.isEmpty ? "https://i.ytimg.com/vi/\(r.videoId)/hqdefault.jpg" : r.artworkUrl),
                    isLive: false,
                    progress: 0,
                    localFileURL: nil
                )
            }

            DispatchQueue.main.async {
                guard let self, case .library = self.current, self.generation == gen else { return }
                self.browse.setLoading(false)
                self.chips = libChips
                self.selectedChip = activeTitle
                if items.isEmpty {
                    self.browse.setContent(hero: nil, videos: [], chips: libChips, selectedChip: activeTitle)
                    self.browse.showMessage("No saved videos here yet.\nRight-click any video to save it to your Library or a playlist.", canRetry: false, preserveChips: true)
                } else {
                    self.browse.setContent(hero: nil, videos: items, chips: libChips, selectedChip: activeTitle)
                }
            }
        }
    }

    private func promptCreatePlaylist(adding video: NativeVideo?) {
        let alert = NSAlert()
        alert.messageText = "New YouTube Playlist"
        alert.informativeText = "Enter a name for your playlist."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "Watch Later"
        alert.accessoryView = input
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let pid = YouTubeDatabaseManager.shared.createPlaylist(name: name)
            if let video {
                _ = YouTubeDatabaseManager.shared.addVideoToPlaylist(
                    playlistId: pid,
                    videoId: video.id,
                    title: video.title,
                    channel: video.channel,
                    duration: 0
                )
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Saved to \(name)")
            } else {
                loadLibrary(playlistId: pid)
            }
        }
    }

    private func select(_ destination: NativeDestination) {
        updateFilters([])
        closeLocalPlayer()
        if destination == .library {
            onWillNavigateNative?()
            topBar.setQuery("")
            let src = Source.library(playlistId: nil)
            if history.last != src { history.append(src) }
            loadLibrary(playlistId: nil)
            return
        }
        if destination == .downloads {
            onWillNavigateNative?()
            topBar.setQuery("")
            history = [.downloads]
            loadDownloads()
            return
        }
        if destination == .watchHistory {
            onWillNavigateNative?()
            topBar.setQuery("")
            history = [.watchHistory]
            loadWatchHistory()
            return
        }
        guard let id = destination.browseId else {
            onOpenShorts?()
            return
        }
        onWillNavigateNative?()
        topBar.setQuery("")
        history = [.browse(id)]
        load(.browse(id))
    }

    private func search(_ query: String) {
        onWillNavigateNative?()
        let source = Source.search(query)
        if history.last != source { history.append(source) }
        load(source)
    }

    private func updateFilters(_ groups: [NativeSearchFilterGroup]) {
        searchFilters = groups
        sidebar.setFilters(groups, isFiltering: searchParams != nil)
    }

    /// The same filters as a menu, for the Mooziac window's left panel.
    func presentSearchFilterMenu(from anchor: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func addLabel(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if searchFilters.isEmpty {
            addLabel("Search for something first")
        }
        for group in searchFilters {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            addLabel(group.title)
            for filter in group.filters {
                let item = NSMenuItem(title: filter.title, action: #selector(onFilterMenuItem(_:)), keyEquivalent: "")
                item.target = self
                item.indentationLevel = 1
                item.state = filter.isSelected ? .on : .off
                item.representedObject = filter.params
                item.isEnabled = !filter.isSelected
                menu.addItem(item)
            }
        }
        if searchParams != nil {
            menu.addItem(.separator())
            let clear = NSMenuItem(title: "Clear filters", action: #selector(onFilterMenuItem(_:)), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.maxX, y: anchor.bounds.midY), in: anchor)
    }

    @objc private func onFilterMenuItem(_ sender: NSMenuItem) {
        if !isBrowseVisible { onWillNavigateNative?() }
        applySearchFilter(sender.representedObject as? String)
    }

    private func applySearchFilter(_ params: String?) {
        guard let source = current, case .search(let query) = source else { return }
        searchParams = params
        searchParamsQuery = query
        load(source)
    }

    private func openChannel(for video: NativeVideo) {
        onWillNavigateNative?()
        if let channelId = video.channelBrowseId, !channelId.isEmpty {
            currentChannelHeader = nil
            currentChannelTabs = []
            let source = Source.channel(id: channelId, name: video.channel, params: nil, fallbackURL: video.channelURL)
            if history.last != source { history.append(source) }
            load(source)
            return
        }
        if !video.channel.isEmpty {
            search(video.channel)
            return
        }
        if let url = video.channelURL {
            onOpenWebURL?(url)
        }
    }

    private func selectChannelTab(_ tab: NativeChannelTab) {
        guard case .channel(_, let name, _, let fallbackURL)? = current else { return }
        currentChannelTabs = currentChannelTabs.map {
            NativeChannelTab(title: $0.title, browseId: $0.browseId, params: $0.params, isSelected: $0.title == tab.title && $0.params == tab.params)
        }
        let source = Source.channel(id: tab.browseId, name: name, params: tab.params, fallbackURL: fallbackURL)
        if history.last != source { history.append(source) }
        load(source)
    }

    private func toggleSubscribe(header: NativeChannelHeader) {
        guard header.canSubscribe else {
            let alert = NSAlert()
            alert.messageText = "Sign in to subscribe"
            alert.informativeText = "Click the profile icon in the top-right corner to sign in to YouTube."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        let targetState = !header.isSubscribed
        var optimistic = header
        optimistic.isSubscribed = targetState
        currentChannelHeader = optimistic
        browse.updateChannelHeader(optimistic, tabs: currentChannelTabs)

        let params = targetState ? header.subscribeParams : header.unsubscribeParams
        InnerTubeClient.shared.setChannelSubscribed(targetState, channelId: header.channelId, params: params) { [weak self] result in
            guard let self else { return }
            if case .failure = result {
                var reverted = optimistic
                reverted.isSubscribed = !targetState
                self.currentChannelHeader = reverted
                self.browse.updateChannelHeader(reverted, tabs: self.currentChannelTabs)
            }
        }
    }

    private func toggleSidebar() {
        if browse.isHidden {
            sidebar.isHidden.toggle()
            syncSidebarLeadingConstraints()
            layoutSubtreeIfNeeded()
            return
        }
        isSidebarCollapsed.toggle()
        sidebar.isHidden = false
        sidebar.setCollapsed(isSidebarCollapsed)
        sidebarWidth.constant = isSidebarCollapsed ? 76 : 224
        syncSidebarLeadingConstraints()
        layoutSubtreeIfNeeded()
    }

    private func selectChip(_ chip: NativeChip) {
        if let token = chip.token, token.hasPrefix("lib:") {
            let id = String(token.dropFirst(4))
            if id == "new" {
                promptCreatePlaylist(adding: nil)
            } else if id == "all" {
                loadLibrary(playlistId: nil)
            } else {
                loadLibrary(playlistId: id)
            }
            return
        }
        selectedChip = chip.title
        let activeSource = current ?? .browse(Self.homeID)
        // The first chip ("All") has no token: it simply means reloading the active feed.
        guard let token = chip.token else {
            load(activeSource, keepChips: true)
            return
        }

        generation += 1
        let gen = generation
        resetPagination()
        browse.clearForLoading()
        browse.setLoading(true)

        InnerTubeClient.shared.continuation(endpoint: "browse", token: token) { [weak self] result in
            guard let self, gen == self.generation else { return }
            self.browse.setLoading(false)
            switch result {
            case .failure(let error):
                self.browse.showMessage(error.localizedDescription, canRetry: true)
            case .success(let page):
                self.finishPage(page, source: activeSource, showHero: false, keepChips: true)
            }
        }
    }

    // MARK: Loading

    private func resetPagination() {
        continuation = nil
        seenIDs.removeAll()
        isLoadingMore = false
    }

    private func load(_ source: Source, keepChips: Bool = false) {
        // Filters belong to one search: drop them when moving to anything else.
        if source != .search(searchParamsQuery) {
            searchParams = nil
            searchParamsQuery = ""
        }
        if source != current { updateFilters([]) }
        current = source
        generation += 1
        let gen = generation
        resetPagination()
        if !keepChips { selectedChip = nil }

        switch source {
        case .browse(let id):
            browse.isHistoryMode = false
            browse.activeLibraryPlaylistId = nil
            sidebar.setSelected(NativeDestination.allCases.first { $0.browseId == id })
        case .channel:
            browse.isHistoryMode = false
            browse.activeLibraryPlaylistId = nil
            sidebar.setSelected(nil)
            topBar.setQuery("")
        case .search(let query):
            browse.isHistoryMode = false
            browse.activeLibraryPlaylistId = nil
            sidebar.setSelected(nil)
            topBar.setQuery(query)
        case .downloads:
            browse.activeLibraryPlaylistId = nil
            loadDownloads()
            return
        case .watchHistory:
            browse.activeLibraryPlaylistId = nil
            loadWatchHistory()
            return
        case .library(let playlistId):
            loadLibrary(playlistId: playlistId)
            return
        }

        browse.clearForLoading()
        browse.setLoading(true)
        onNavigationStateChange?()

        let handler: (Result<NativeFeedPage, Error>) -> Void = { [weak self] result in
            guard let self, gen == self.generation else { return }
            self.browse.setLoading(false)
            switch result {
            case .failure(let error):
                self.browse.showMessage("Couldn't load YouTube.\n\(error.localizedDescription)", canRetry: true)
            case .success(let page):
                let isHome = (source == .browse(Self.homeID))
                if isHome && page.videos.isEmpty {
                    self.loadLoggedOutHomeFallback(generation: gen, keepChips: keepChips)
                    return
                }
                if case .channel(let id, let name, let params, let fallbackURL) = source,
                   params == nil, page.videos.isEmpty {
                    if let hdr = page.channelHeader { self.currentChannelHeader = hdr }
                    if !page.channelTabs.isEmpty { self.currentChannelTabs = page.channelTabs }
                    self.loadChannelFallback(id: id, name: name, fallbackURL: fallbackURL, generation: gen)
                    return
                }
                self.finishPage(page, source: source, showHero: isHome && self.isAllChipSelected(for: page), keepChips: keepChips)
            }
        }

        switch source {
        case .browse(let id): InnerTubeClient.shared.browse(id: id, completion: handler)
        case .channel(let id, _, let params, _):
            InnerTubeClient.shared.browse(id: id, params: params, completion: handler)
        case .search(let query): InnerTubeClient.shared.search(query: query, params: searchParams, completion: handler)
        case .downloads, .watchHistory, .library: break
        }
    }

    private func loadChannelFallback(id: String, name: String, fallbackURL: URL?, generation gen: Int) {
        browse.setLoading(true)
        let videosTabParam = id.hasPrefix("UC") ? "EgZ2aWRlb3PyBgQKAjoA" : nil
        InnerTubeClient.shared.browse(id: id, params: videosTabParam) { [weak self] result in
            guard let self, gen == self.generation else { return }
            self.browse.setLoading(false)
            if case .success(let page) = result, !page.videos.isEmpty {
                self.finishPage(page, source: .channel(id: id, name: name, params: videosTabParam, fallbackURL: fallbackURL), showHero: false, keepChips: false)
                return
            }
            if let header = self.currentChannelHeader {
                self.browse.setContent(
                    hero: nil,
                    channelHeader: header,
                    channelTabs: self.currentChannelTabs,
                    videos: [],
                    chips: [],
                    selectedChip: nil
                )
                self.onNavigationStateChange?()
            } else if !name.isEmpty {
                self.search(name)
            } else if let fallbackURL {
                self.onOpenWebURL?(fallbackURL)
            } else {
                self.browse.showMessage(self.emptyMessage(for: .channel(id: id, name: name, params: nil, fallbackURL: fallbackURL)), canRetry: true)
            }
        }
    }

    private func loadLoggedOutHomeFallback(generation gen: Int, keepChips: Bool) {
        browse.setLoading(true)
        InnerTubeClient.shared.browse(id: "FEtrending") { [weak self] result in
            guard let self, gen == self.generation else { return }
            if case .success(let page) = result, !page.videos.isEmpty {
                self.browse.setLoading(false)
                self.finishPage(page, source: .browse(Self.homeID), showHero: true, keepChips: keepChips)
                return
            }
            InnerTubeClient.shared.search(query: "trending") { [weak self] searchResult in
                guard let self, gen == self.generation else { return }
                self.browse.setLoading(false)
                switch searchResult {
                case .success(let page):
                    self.finishPage(page, source: .search("trending"), showHero: true, keepChips: false)
                case .failure:
                    self.browse.showMessage(self.emptyMessage(for: .browse(Self.homeID)), canRetry: true)
                }
            }
        }
    }

    private func isAllChipSelected(for page: NativeFeedPage) -> Bool {
        guard let selected = selectedChip else { return true }
        return selected == (page.chips.first?.title ?? chips.first?.title)
    }

    private func finishPage(_ page: NativeFeedPage, source: Source, showHero: Bool, keepChips: Bool) {
        lastLoadDate = Date()
        continuation = page.continuation
        continuationEndpoint = source.continuationEndpoint
        page.videos.forEach { seenIDs.insert($0.id) }

        let isChannel: Bool
        if case .channel = source { isChannel = true } else { isChannel = false }

        if isChannel {
            if let hdr = page.channelHeader { currentChannelHeader = hdr }
            if !page.channelTabs.isEmpty { currentChannelTabs = page.channelTabs }
        } else {
            currentChannelHeader = nil
            currentChannelTabs = []
        }

        if case .search = source, source == current {
            updateFilters(page.searchFilters)
            BridgeIssueLogger.shared.info("YT_SEARCH", "filter groups received: \(page.searchFilters.count)")
        }

        guard !page.videos.isEmpty || currentChannelHeader != nil else {
            browse.showMessage(emptyMessage(for: source), canRetry: true)
            return
        }

        if source == .browse(Self.homeID) || isChannel {
            if !keepChips || chips.isEmpty { chips = page.chips }
            if selectedChip == nil {
                selectedChip = chips.first(where: { $0.isSelected })?.title
            }
        } else {
            chips = []
        }

        // Home shows the last played video in the large banner, falling back to the feed's first video.
        let lastPlayed = showHero ? lastPlayedVideo() : nil
        let hero = showHero ? (lastPlayed ?? page.videos.first) : nil
        let grid = showHero ? page.videos.filter { $0.id != hero?.id } : page.videos
        browse.setContent(
            hero: hero,
            channelHeader: currentChannelHeader,
            channelTabs: currentChannelTabs,
            videos: grid,
            chips: chips,
            selectedChip: selectedChip
        )
        onNavigationStateChange?()
        DispatchQueue.main.async { [weak self] in
            self?.browse.checkNeedMore()
        }
    }

    /// Read from the saved watch history, so it survives app restarts.
    private func lastPlayedVideo() -> NativeVideo? {
        guard let record = YouTubeDatabaseManager.shared.fetchHistory(limit: 1).first else { return nil }
        let position = record.lastPosition
        let finished = record.duration > 0 && position >= record.duration * 0.95
        let resume = (position > 5 && !finished) ? Int(position) : 0
        var video = NativeVideo(
            id: record.videoId,
            kind: .video,
            title: record.title,
            channel: record.channel.isEmpty ? "YouTube" : record.channel,
            meta: resume > 0 ? "Continue from \(Self.formatDuration(position))" : "Watched \(record.relativePlayedTimeString)",
            duration: Self.formatDuration(record.duration),
            thumbnailURL: URL(string: record.artworkUrl),
            isLive: false,
            progress: record.duration > 0 ? min(max(position / record.duration, 0), 1) : 0
        )
        video.resumeSeconds = resume
        return video
    }

    private func emptyMessage(for source: Source) -> String {
        switch source {
        case .search(let q): return "No results for “\(q)”."
        case .downloads: return "No downloaded videos yet."
        case .library: return "No saved videos yet.\nRight-click any video to save it to your Library or a playlist."
        case .watchHistory: return "No watch history yet."
        case .browse(let id):
            if id == Self.homeID { return "Nothing to show yet.\nTry again in a moment." }
            return "Nothing here yet.\nIf you expected videos, sign in with the profile button."
        case .channel(_, let name, _, _):
            return name.isEmpty ? "No videos found for this channel." : "No videos found for \(name)."
        }
    }

    private func loadMore(emptyRetries: Int = 0) {
        guard !isLoadingMore, let token = continuation else { return }
        isLoadingMore = true
        let gen = generation
        InnerTubeClient.shared.continuation(endpoint: continuationEndpoint, token: token) { [weak self] result in
            guard let self, gen == self.generation else { return }
            self.isLoadingMore = false
            guard case .success(let page) = result else { return }
            self.continuation = (page.continuation == token) ? nil : page.continuation
            let fresh = page.videos.filter { self.seenIDs.insert($0.id).inserted }
            if fresh.isEmpty {
                if self.continuation != nil, emptyRetries < 3 {
                    self.loadMore(emptyRetries: emptyRetries + 1)
                }
                return
            }
            self.browse.append(videos: fresh)
        }
    }
}
