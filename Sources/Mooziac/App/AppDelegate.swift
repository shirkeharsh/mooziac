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
        MooziacConnectServer.shared.start()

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

        // Standalone Desktop Bridge Lab: open the OFFICIAL Mooziac miniplayer only (open Lab via Menu Bar ⌘B)
        BridgeIssueLogger.shared.info("APP", "Launched hookEnabled=\(StreamBridgeResolver.shared.isHookEnabled) mode=\(StreamBridgeResolver.shared.routingMode.rawValue)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if let sim = StatusItemManager.shared, let btn = sim.statusItem.button {
                sim.showPanel(btn)
            }
        }

        setupAutoSync()

        // Track session for non-intrusive support prompt milestones
        RatingPromptManager.shared.recordAppLaunch()

        // Show one-time first-launch Discord community prompt after launch animation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            DiscordInviteManager.shared.presentFirstLaunchPopupIfNeeded()
        }

        // Check for updates in background (throttled to once every 24h)
        DispatchQueue.global().asyncAfter(deadline: .now() + 6.0) {
            UpdateManager.shared.checkForUpdates(userInitiated: false)
        }

        // Cache-first Replay '26 preparation (swaps menubar icon to animated gift once ready)
        ReplayCacheManager.shared.scheduleBackgroundPrepare(delay: 5.5)

        // One-time fail-silent Happy New Year 2027 notification (Jan 1–7, 2027 local time)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            NewYearGreetingNotifier.shared.maybeSend()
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

        // App menu (gives macOS a real menu bar when YouTube window uses .regular activation policy)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Mooziac")
        appMenu.addItem(withTitle: "About Mooziac", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Mooziac", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthersItem = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Mooziac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu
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

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let fsItem = windowMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fsItem.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if StatusItemManager.shared?.currentMode == .youtube {
            MainVideoWindowController.shared.restoreWindowFromMinimizeOrHidden()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let info = ListenTogetherManager.extractInviteLinkInfo(from: url.absoluteString) {
                let handleJoin: () -> Void = {
                    Task { @MainActor in
                        let preview = await ListenTogetherManager.shared.fetchRoomPreview(code: info.code)
                        // A link can come from anywhere, so ask before joining a room.
                        NSApp.activate(ignoringOtherApps: true)
                        let alert = NSAlert()
                        alert.messageText = "Join Listen Along room \(info.code)?"
                        alert.informativeText = Self.buildInviteConfirmationText(info: info, preview: preview)
                        alert.addButton(withTitle: "Join")
                        alert.addButton(withTitle: "Cancel")
                        guard alert.runModal() == .alertFirstButtonReturn else { return }
                        StatusItemManager.shared?.presentDynamicIslandForListenTogether()
                        ListenTogetherManager.shared.joinRoom(code: info.code)
                    }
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

    private static func buildInviteConfirmationText(
        info: ListenTogetherManager.JamInviteLinkInfo,
        preview: JamRoomState?
    ) -> String {
        var lines: [String] = []
        let hostName = preview?.participants.first(where: { $0.isHost })?.displayName

        if let hostName, !hostName.isEmpty {
            lines.append("Host: \(hostName)")
        } else {
            lines.append("Host: Unavailable (room offline or unreachable)")
        }

        if let sharedBy = info.sharedBy {
            if let hostName, sharedBy == hostName {
                lines.append("Shared by: \(sharedBy) (Host)")
            } else if preview?.participants.contains(where: { $0.displayName == sharedBy }) == true {
                lines.append("Shared by: \(sharedBy) (in room)")
            } else {
                lines.append("Shared by: \(sharedBy) (from link)")
            }
        }

        if let track = preview?.currentTrack, !track.title.isEmpty {
            let trackLabel = track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)"
            lines.append("Playing: \(trackLabel)")
        }

        lines.append("")
        lines.append("Only join rooms from people you trust.")
        return lines.joined(separator: "\n")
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
