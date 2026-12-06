import AppKit

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemManager: StatusItemManager?
    private var signInObserver: NSObjectProtocol?
    private let backgroundMediaController = BackgroundMediaController.shared
    private var launchAnimationController: LaunchAnimationController?

    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--generate-screenshots") {
            VisualMatrixSnapshotGenerator.run()
            exit(0)
        }
        if CommandLine.arguments.contains("--generate-video") {
            VisualMatrixVideoGenerator.run { url in
                if let u = url {
                    NSWorkspace.shared.open(u)
                }
            }
            exit(0)
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run in menu bar mode without cluttering the macOS Dock
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        
        // Purge legacy v1/v2 settings keys so clean v3 keys default to OFF
        let legacyKeys = [
            "YTM_isEdgeEngineEnabled", "YTM_isCenteredLyricsEnabled",
            "YTM_isRightEdgeVolumeEnabled", "YTM_isRightCornerTapsEnabled",
            "YTM_isLeftCornerTapsEnabled", "YTM_hasInitializedDefaultSettingsV2",
            "YTM_isDraggedFromDock", "YTM_playerFrameX", "YTM_playerFrameY", "YTM_playerTopY", "YTM_playerMidX",
            "MooziacVoiceAssistantEnabled", "Mooziac_AI_enabled"
        ]
        for key in legacyKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        
        // Prevent sleep ONLY during active audio/video playback to preserve battery
        backgroundMediaController.startMonitoring()

        // Initialize Trackpad Right-Edge Volume Control (0.01mm edge)
        EdgeVolumeEngine.shared.start()

        // Start "Up Next" menu bar alerts (shown shortly before a song ends)
        UpNextAlertManager.shared.start()

        // Start Audio Route & Lock Auto-Pause Monitor
        AudioRouteMonitor.shared.startMonitoring()

        // Resume any downloads that were still queued when the app quit
        DownloadManager.shared.resumePendingDownloadsFromDisk()

        // Start Real-time Network Monitoring
        NetworkMonitor.shared.startMonitoring()

        // Start Discord Rich Presence
        DiscordRPCManager.shared.startReconnectLoop()
        DiscordRPCManager.shared.tryConnect()

        // Start Last.fm / ListenBrainz scrobbling
        ScrobbleManager.shared.start()

        // Initialize menu bar status item & webview popover
        statusItemManager = StatusItemManager()

        if let urlIdx = CommandLine.arguments.firstIndex(of: "--youtube-url"),
           urlIdx + 1 < CommandLine.arguments.count,
           let targetURL = URL(string: CommandLine.arguments[urlIdx + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                StatusItemManager.shared?.presentYouTubeWindow()
                MainVideoWindowController.shared.loadURL(targetURL)
            }
        } else if CommandLine.arguments.contains("--open-youtube") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                StatusItemManager.shared?.presentYouTubeWindow()
            }
        }
        
        // Play visual launch animation (haptic feedback & sound disabled)
        let animationController = LaunchAnimationController()
        animationController.play()
        self.launchAnimationController = animationController

        setupAutoSync()

        // Track session for non-intrusive support prompt milestones
        RatingPromptManager.shared.recordAppLaunch()

        // Check for updates in background (throttled to once every 24h)
        DispatchQueue.global().asyncAfter(deadline: .now() + 6.0) {
            UpdateManager.shared.checkForUpdates(userInitiated: false)
        }

        // Check helper binary once on launch (if older than 7 days, no recurring timer)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10.0) {
            DownloadManager.shared.updateHelperIfNeededOnLaunch()
        }
    }

    /// Auto-sync the library with the YouTube Music account once the session is
    /// available. Runs on cold start if already signed in, and again whenever the
    /// sign-in status flips to signed-in. Purely additive to the local DB; the
    /// rest of the app is untouched.
    private func setupAutoSync() {
        LikedSongsManager.shared.refreshSignInStatus()

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard self != nil, PlaylistSyncManager.shared.isSignedIn else { return }
            PlaylistSyncManager.shared.syncNow()
        }

        signInObserver = NotificationCenter.default.addObserver(
            forName: LikedSongsManager.signInStatusChangedNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard LikedSongsManager.shared.isSignedIn else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                PlaylistSyncManager.shared.syncNow()
            }
        }
    }
    
    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let code = ListenTogetherManager.extractRoomCode(from: url.absoluteString) {
                let handleJoin = {
                    StatusItemManager.shared?.presentDynamicIslandForListenTogether()
                    ListenTogetherManager.shared.joinRoom(code: code)
                }
                if StatusItemManager.shared != nil {
                    handleJoin()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: handleJoin)
                }
                break
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ListenTogetherManager.shared.leaveRoom()
        backgroundMediaController.stopMonitoring()
        if let observer = signInObserver {
            NotificationCenter.default.removeObserver(observer)
            signInObserver = nil
        }
    }
}
