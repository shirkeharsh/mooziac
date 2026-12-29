import AppKit
import UniformTypeIdentifiers

final class MenuCapsuleToggleRowView: NSView {
    let titleLabel: NSTextField
    let toggle: NativeCapsuleToggleView
    var onToggle: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?
    
    private(set) var isHighlighted: Bool = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            titleLabel.textColor = isHighlighted ? .selectedMenuItemTextColor : .labelColor
            needsDisplay = true
        }
    }
    
    init(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        self.toggle = NativeCapsuleToggleView(frame: NSRect(x: 236, y: 4, width: 32, height: 18))
        self.toggle.isMenuContext = true
        self.titleLabel = NSTextField(labelWithString: title)
        
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        
        autoresizingMask = [.width]
        
        titleLabel.font = NSFont.menuFont(ofSize: 0)
        titleLabel.textColor = .labelColor
        titleLabel.isBezeled = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.drawsBackground = false
        titleLabel.lineBreakMode = .byTruncatingTail
        
        toggle.isOn = isOn
        toggle.updateVisuals(animated: false)
        toggle.onToggle = { [weak self] state in
            self?.onToggle?(state)
        }
        
        addSubview(titleLabel)
        addSubview(toggle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        // Standard macOS menu text margin is 14pt (aligned with standard NSMenuItem)
        let leftMargin: CGFloat = 14.0
        let rightMargin: CGFloat = 14.0
        let toggleWidth: CGFloat = 32.0
        let toggleHeight: CGFloat = 18.0
        
        let toggleX = bounds.width - rightMargin - toggleWidth
        let toggleY = round((bounds.height - toggleHeight) / 2.0)
        toggle.frame = NSRect(x: max(leftMargin + 60, toggleX), y: toggleY, width: toggleWidth, height: toggleHeight)
        
        let labelHeight: CGFloat = 18.0
        let labelY = round((bounds.height - labelHeight) / 2.0)
        let labelWidth = max(0, toggle.frame.minX - leftMargin - 10.0)
        titleLabel.frame = NSRect(x: leftMargin, y: labelY, width: labelWidth, height: labelHeight)
    }
    
    override var intrinsicContentSize: NSSize {
        let textWidth = titleLabel.attributedStringValue.size().width
        let minWidth: CGFloat = 14.0 + textWidth + 16.0 + 32.0 + 14.0
        return NSSize(width: max(280, minWidth), height: 26)
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHighlighted = true
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHighlighted = false
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isHighlighted = false
        }
    }
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isHighlighted {
            let highlightRect = NSRect(x: 5, y: 1, width: bounds.width - 10, height: bounds.height - 2)
            let path = NSBezierPath(roundedRect: highlightRect, xRadius: 4.5, yRadius: 4.5)
            NSColor.selectedContentBackgroundColor.setFill()
            path.fill()
        }
    }
    
    override func hitTest(_ point: NSPoint) -> NSView? {
        if bounds.contains(point) {
            return self
        }
        return nil
    }
    
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        toggle.isOn.toggle()
        toggle.updateVisuals(animated: true)
        onToggle?(toggle.isOn)
    }
}

extension StatusItemManager {
    private func makeCapsuleToggleMenuItem(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) -> (menuItem: NSMenuItem, toggleView: NativeCapsuleToggleView) {
        let rowView = MenuCapsuleToggleRowView(title: title, isOn: isOn, onToggle: onToggle)
        let menuItem = NSMenuItem()
        menuItem.view = rowView
        return (menuItem, rowView.toggle)
    }

    // MARK: Scrobbling (Quick Controls)

    private func addScrobbleToggle(for provider: ScrobbleProvider, to menu: NSMenu) {
        let manager = ScrobbleManager.shared
        let connected = manager.isConnected(provider)

        let toggleRes = makeCapsuleToggleMenuItem(
            title: "\(provider.displayName) Scrobble",
            isOn: connected && manager.isEnabled(provider),
            onToggle: { enabled in
                if enabled && !manager.isConnected(provider) {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: "Connect \(provider.displayName) first"
                    )
                    ScrobbleConnectUI.connect(provider)
                    return
                }
                manager.setEnabled(enabled, for: provider)
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled ? "✓ \(provider.displayName) Scrobbling: On" : "\(provider.displayName) Scrobbling: Off"
                )
            }
        )
        menu.addItem(toggleRes.menuItem)
    }

    private func addScrobbleAccountItems(for provider: ScrobbleProvider, to menu: NSMenu) {
        let manager = ScrobbleManager.shared
        let connected = manager.isConnected(provider)

        if connected {
            let name = manager.username(for: provider).map { " (@\($0))" } ?? ""
            let status = NSMenuItem(title: "\(provider.displayName): Connected\(name)", action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)

            let disconnect = NSMenuItem(title: "Disconnect \(provider.displayName)", action: #selector(disconnectScrobbleProviderFromMenu(_:)), keyEquivalent: "")
            disconnect.target = self
            disconnect.representedObject = provider.rawValue
            menu.addItem(disconnect)
        } else {
            let connect = NSMenuItem(title: "Connect \(provider.displayName)…", action: #selector(connectScrobbleProviderFromMenu(_:)), keyEquivalent: "")
            connect.target = self
            connect.representedObject = provider.rawValue
            menu.addItem(connect)
        }
    }

    @objc private func connectScrobbleProviderFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = ScrobbleProvider(rawValue: raw) else { return }
        ScrobbleConnectUI.connect(provider)
    }

    @objc private func disconnectScrobbleProviderFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let provider = ScrobbleProvider(rawValue: raw) else { return }
        ScrobbleManager.shared.disconnect(provider)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(provider.displayName) disconnected")
    }
    
    private func makeGestureMappingMenuItem(for gesture: GestureType) -> NSMenuItem {
        let parentItem = NSMenuItem(title: gesture.displayName, action: nil, keyEquivalent: "")
        let subMenu = NSMenu(title: gesture.displayName)
        
        let currentAction = GestureMappingManager.shared.getAction(for: gesture)
        
        for action in GestureAction.allCases {
            let item = NSMenuItem(title: action.displayName, action: #selector(didSelectGestureMapping(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [
                "gestureRaw": gesture.rawValue,
                "actionRaw": action.rawValue
            ]
            item.state = (action == currentAction) ? .on : .off
            subMenu.addItem(item)
        }
        
        parentItem.submenu = subMenu
        return parentItem
    }
    
    @objc private func didSelectGestureMapping(_ sender: NSMenuItem) {
        guard let dict = sender.representedObject as? [String: String],
              let gRaw = dict["gestureRaw"], let aRaw = dict["actionRaw"],
              let gesture = GestureType(rawValue: gRaw),
              let action = GestureAction(rawValue: aRaw) else { return }
        
        GestureMappingManager.shared.setAction(action, for: gesture)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "\(gesture.displayName): \(action.displayName)")
    }

    func showContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Reload Player Engine…", action: #selector(confirmReloadFromMenu), keyEquivalent: "r"))
        if ReplayCacheManager.shared.snapshot != nil {
            let replayItem = NSMenuItem(title: "View Replay '\(ReplayCacheManager.shared.currentYear % 100)…", action: #selector(openReplayFromMenu), keyEquivalent: "")
            menu.addItem(replayItem)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "u"))
        menu.addItem(NSMenuItem(title: "Help & Support", action: #selector(openSupportFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Join Discord", action: #selector(openDiscordFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Buy Me a Coffee", action: #selector(openBuyMeACoffeeFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Subscribe Us", action: #selector(openSubscribeUsFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Mooziac", action: #selector(quitFromMenu), keyEquivalent: "q"))

        for item in menu.items {
            if item.target == nil {
                item.target = self
            }
        }

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc func openBuyMeACoffeeFromMenu() {
        if let url = URL(string: "https://buymeacoffee.com/shirkeharsh") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openSubscribeUsFromMenu() {
        if let url = URL(string: "https://www.youtube.com/@threetenmooziac") {
            NSWorkspace.shared.open(url)
        }
    }

    // Kept for legacy internal callers; right-click menu is intentionally minimal.
    private func buildLegacyUnusedContextMenuPlaceholder() {
        let menu = NSMenu()
        let gestureMenu = NSMenu()
        var volumeSwipeToggle: NativeCapsuleToggleView?
        var rightCornerToggle: NativeCapsuleToggleView?
        var leftCornerToggle: NativeCapsuleToggleView?
        let masterGestureRes = makeCapsuleToggleMenuItem(
            title: "Trackpad Gestures (Master)",
            isOn: EdgeVolumeEngine.shared.isEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isEnabled = enabled
                volumeSwipeToggle?.isOn = enabled
                rightCornerToggle?.isOn = enabled
                leftCornerToggle?.isOn = enabled
            }
        )
        gestureMenu.addItem(masterGestureRes.menuItem)
        
        gestureMenu.addItem(NSMenuItem.separator())
        
        let volumeSwipeRes = makeCapsuleToggleMenuItem(
            title: "Right Edge Volume Swipe",
            isOn: EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled = enabled
            }
        )
        volumeSwipeToggle = volumeSwipeRes.toggleView
        gestureMenu.addItem(volumeSwipeRes.menuItem)
        
        let rightCornerRes = makeCapsuleToggleMenuItem(
            title: "Bottom-Right Corner Taps",
            isOn: EdgeVolumeEngine.shared.isRightCornerTapsEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isRightCornerTapsEnabled = enabled
            }
        )
        rightCornerToggle = rightCornerRes.toggleView
        gestureMenu.addItem(rightCornerRes.menuItem)
        
        let leftCornerRes = makeCapsuleToggleMenuItem(
            title: "Bottom-Left Corner Taps",
            isOn: EdgeVolumeEngine.shared.isLeftCornerTapsEnabled,
            onToggle: { enabled in
                EdgeVolumeEngine.shared.isLeftCornerTapsEnabled = enabled
            }
        )
        leftCornerToggle = leftCornerRes.toggleView
        gestureMenu.addItem(leftCornerRes.menuItem)
        
        gestureMenu.addItem(NSMenuItem.separator())
        
        let mappingParent = NSMenuItem(title: "Custom Gesture Mappings", action: nil, keyEquivalent: "")
        let mappingMenu = NSMenu(title: "Custom Gesture Mappings")
        
        for gesture in GestureType.allCases {
            mappingMenu.addItem(makeGestureMappingMenuItem(for: gesture))
        }
        
        mappingParent.submenu = mappingMenu
        gestureMenu.addItem(mappingParent)
        
        gestureMenu.addItem(NSMenuItem.separator())
        let showTutorialItem = NSMenuItem(title: "Show Gesture Tutorial", action: #selector(showGestureTutorialFromMenu), keyEquivalent: "t")
        showTutorialItem.target = self
        gestureMenu.addItem(showTutorialItem)
        
        let quickMenu = NSMenu(title: "Quick Controls")
        let playbackMenu = NSMenu(title: "Playback & Options")
        let accountMenu = NSMenu(title: "Account & Sync")
        let playerMenu = NSMenu(title: "Player")

        let vqSubmenu = NSMenu(title: "Video Quality")
        let currentVQ = InnerTubeStreamProvider.HeroVideoQuality.current
        for q in InnerTubeStreamProvider.HeroVideoQuality.allCases {
            let item = NSMenuItem(title: q.displayName, action: #selector(selectBridgeVideoQualityFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = q.rawValue
            item.state = (q == currentVQ) ? .on : .off
            vqSubmenu.addItem(item)
        }
        vqSubmenu.addItem(NSMenuItem.separator())
        let fsItem = NSMenuItem(title: "Fullscreen (Lyrics / Video)", action: #selector(openBridgeFullscreenFromMenu), keyEquivalent: "f")
        fsItem.target = self
        vqSubmenu.addItem(fsItem)
        let vqParent = NSMenuItem(title: "Video Quality (\(currentVQ.displayName))", action: nil, keyEquivalent: "")
        vqParent.submenu = vqSubmenu
        menu.addItem(vqParent)

        let saavnRes = makeCapsuleToggleMenuItem(
            title: "Enable JioSaavn (320k Audio)",
            isOn: StreamBridgeResolver.shared.isJioSaavnEnabled,
            onToggle: { enabled in
                StreamBridgeResolver.shared.isJioSaavnEnabled = enabled
                BridgeIssueLogger.shared.info("SAAVN", "Menu bar Enable JioSaavn → \(enabled)")
            }
        )
        menu.addItem(saavnRes.menuItem)

        let autoMixRes = makeCapsuleToggleMenuItem(
            title: "AutoMix (Smooth Crossfade)",
            isOn: BridgePlayerEngine.shared.isAutoMixEnabled,
            onToggle: { enabled in
                BridgePlayerEngine.shared.isAutoMixEnabled = enabled
            }
        )
        menu.addItem(autoMixRes.menuItem)

        let autoSuggestRes = makeCapsuleToggleMenuItem(
            title: "Auto-Suggest Next (Smart Radio)",
            isOn: BridgePlayerEngine.shared.isAutoSuggestEnabled,
            onToggle: { enabled in
                BridgePlayerEngine.shared.isAutoSuggestEnabled = enabled
            }
        )
        menu.addItem(autoSuggestRes.menuItem)

        let glassDockRes = makeCapsuleToggleMenuItem(
            title: "Liquid Glass Dock Menu (3-dots)",
            isOn: LiquidGlassDockWindowController.isEnabled,
            onToggle: { enabled in
                LiquidGlassDockWindowController.isEnabled = enabled
                if !enabled {
                    LiquidGlassDockWindowController.shared.undockAndClose()
                }
            }
        )
        menu.addItem(glassDockRes.menuItem)

        let pinRes = makeCapsuleToggleMenuItem(
            title: "Pin Player on Top",
            isOn: isPinnedOnTop,
            onToggle: { [weak self] enabled in
                self?.setPinnedOnTop(enabled)
            }
        )
        quickMenu.addItem(pinRes.menuItem)

        let focusAudioRes = makeCapsuleToggleMenuItem(
            title: "Focus Audio",
            isOn: AppVolumeManager.shared.isAppVolumeOnly,
            onToggle: { enabled in
                AppVolumeManager.shared.isAppVolumeOnly = enabled
            }
        )
        quickMenu.addItem(focusAudioRes.menuItem)

        let shortcutsRes = makeCapsuleToggleMenuItem(
            title: "Global Shortcuts",
            isOn: GlobalHotKeyManager.shared.isEnabled,
            onToggle: { enabled in
                GlobalHotKeyManager.shared.isEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled ? "✓ Global Shortcuts: Enabled" : "Global Shortcuts: Disabled"
                )
            }
        )
        quickMenu.addItem(shortcutsRes.menuItem)

        let customizeShortcutsItem = NSMenuItem(
            title: "Customize Shortcuts…",
            action: #selector(openKeyboardShortcutsWindow),
            keyEquivalent: ""
        )
        customizeShortcutsItem.target = self
        if let img = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Keyboard Shortcuts") {
            customizeShortcutsItem.image = img
        }
        quickMenu.addItem(customizeShortcutsItem)

        let connectItem = NSMenuItem(
            title: "Remote Control (Connect)…",
            action: #selector(openConnectWindow),
            keyEquivalent: ""
        )
        connectItem.target = self
        if let img = NSImage(systemSymbolName: "hifispeaker.2", accessibilityDescription: "Remote Control") {
            connectItem.image = img
        }
        quickMenu.addItem(connectItem)

        let castItem = NSMenuItem(
            title: "Cast to Device…",
            action: #selector(openCastWindow),
            keyEquivalent: ""
        )
        castItem.target = self
        if let img = NSImage(systemSymbolName: "tv", accessibilityDescription: "Cast to Device") {
            castItem.image = img
        }
        quickMenu.addItem(castItem)

        let launchRes = makeCapsuleToggleMenuItem(
            title: "Launch at Login",
            isOn: LaunchAtLoginManager.isEnabled,
            onToggle: { enabled in
                if let error = LaunchAtLoginManager.setEnabled(enabled) {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: "Launch at Login failed: \(error)"
                    )
                } else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                        text: enabled ? "✓ Launch at Login: On" : "Launch at Login: Off"
                    )
                }
            }
        )
        quickMenu.addItem(launchRes.menuItem)

        quickMenu.addItem(NSMenuItem.separator())
        let adBlockRes = makeCapsuleToggleMenuItem(
            title: "Ad Blocker",
            isOn: YouTubeSettings.shared.isAdBlockEnabled,
            onToggle: { enabled in
                YouTubeSettings.shared.isAdBlockEnabled = enabled
                if #available(macOS 15.4, *) {
                    Task { @MainActor in
                        await WebExtensionManager.shared.setAdBlockExtensionsEnabled(enabled)
                    }
                }
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled ? "✓ Ad Blocker: Enabled" : "Ad Blocker: Disabled"
                )
            }
        )
        quickMenu.addItem(adBlockRes.menuItem)

        quickMenu.addItem(NSMenuItem.separator())
        addScrobbleToggle(for: .lastFM, to: quickMenu)
        addScrobbleToggle(for: .listenBrainz, to: quickMenu)
        quickMenu.addItem(NSMenuItem.separator())

        let wakeRes = makeCapsuleToggleMenuItem(
            title: "Prevent Wake Auto-Play",
            isOn: NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled,
            onToggle: { enabled in
                NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled ? "✓ Prevent Wake Auto-Play: Enabled" : "Prevent Wake Auto-Play: Disabled"
                )
            }
        )
        playbackMenu.addItem(wakeRes.menuItem)

        let discordBrandingRes = makeCapsuleToggleMenuItem(
            title: "Hide Mooziac Branding",
            isOn: DiscordRPCManager.shared.isBrandingHidden,
            onToggle: { enabled in
                DiscordRPCManager.shared.isBrandingHidden = enabled
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
                    text: enabled ? "✓ Mooziac Branding: Hidden" : "Mooziac Branding: Visible"
                )
            }
        )
        playbackMenu.addItem(discordBrandingRes.menuItem)

        let upNextRes = makeCapsuleToggleMenuItem(
            title: "Up Next Alerts",
            isOn: UpNextAlertManager.shared.isEnabled,
            onToggle: { enabled in UpNextAlertManager.shared.isEnabled = enabled }
        )
        playbackMenu.addItem(upNextRes.menuItem)
        let playbackParent = NSMenuItem(title: "Playback & Options", action: nil, keyEquivalent: "")
        playbackParent.submenu = playbackMenu
        quickMenu.addItem(playbackParent)
        let quickParent = NSMenuItem(title: "Quick Controls", action: nil, keyEquivalent: "")
        quickParent.submenu = quickMenu
        menu.addItem(quickParent)

        menu.addItem(NSMenuItem.separator())

        let gestureParent = NSMenuItem(title: "Trackpad Gestures", action: nil, keyEquivalent: "")
        gestureParent.submenu = gestureMenu
        menu.addItem(gestureParent)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem.separator())

        let settingsParent = NSMenuItem(title: "Library & Downloads", action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu(title: "Library & Downloads")

        settingsMenu.addItem(NSMenuItem(title: "Download Location", action: nil, keyEquivalent: ""))
        let downloadLocationItem = NSMenuItem(title: currentDownloadLocationTitle(), action: nil, keyEquivalent: "")
        downloadLocationItem.isEnabled = false
        settingsMenu.addItem(downloadLocationItem)
        settingsMenu.addItem(NSMenuItem.separator())
        let selectLocationItem = NSMenuItem(title: "Select Download Location…", action: #selector(selectDownloadLocationFromMenu), keyEquivalent: "")
        selectLocationItem.target = self
        settingsMenu.addItem(selectLocationItem)
        let importAudioItem = NSMenuItem(title: "Import Audio Files to Location…", action: #selector(importAudioFilesFromMenu), keyEquivalent: "")
        importAudioItem.target = self
        settingsMenu.addItem(importAudioItem)
        let addFolderPlaylistItem = NSMenuItem(title: "Add Local Songs Folder as Playlist…", action: #selector(addLocalFolderPlaylistFromMenu), keyEquivalent: "")
        addFolderPlaylistItem.target = self
        settingsMenu.addItem(addFolderPlaylistItem)
        let importPlaylistFileItem = NSMenuItem(title: "Import Playlist File… (.m3u8, .json)", action: #selector(importPlaylistFileFromMenu), keyEquivalent: "")
        importPlaylistFileItem.target = self
        settingsMenu.addItem(importPlaylistFileItem)
        let importPlaylistMenuItem = NSMenuItem(title: "Import Playlist from Link…", action: #selector(importPlaylistFromMenu), keyEquivalent: "i")
        importPlaylistMenuItem.target = self
        settingsMenu.addItem(importPlaylistMenuItem)
        let resetLocationItem = NSMenuItem(title: "Reset to Default Location", action: #selector(resetDownloadLocationFromMenu), keyEquivalent: "")
        resetLocationItem.target = self
        settingsMenu.addItem(resetLocationItem)
        settingsMenu.addItem(NSMenuItem.separator())
        let clearHistoryItem = NSMenuItem(title: "Clear Listening History", action: #selector(clearListeningHistoryFromMenu), keyEquivalent: "")
        clearHistoryItem.target = self
        settingsMenu.addItem(clearHistoryItem)
        settingsMenu.addItem(NSMenuItem.separator())
        let settingsUpdateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "u")
        settingsUpdateItem.target = self
        settingsMenu.addItem(settingsUpdateItem)
        let settingsSupportItem = NSMenuItem(title: "Help & Support", action: #selector(openSupportFromMenu), keyEquivalent: "")
        settingsSupportItem.target = self
        settingsMenu.addItem(settingsSupportItem)
        settingsMenu.removeItem(settingsUpdateItem)
        settingsMenu.removeItem(settingsSupportItem)
        settingsParent.submenu = settingsMenu
        menu.addItem(settingsParent)

        let isSignedIn = LikedSongsManager.shared.isSignedIn
        let identitySuffix = AccountSessionManager.shared.displayIdentity.map { " (\($0))" } ?? ""
        let signInLabel = isSignedIn ? "Signed In\(identitySuffix)" : "Not Signed In"

        let activeHeader = NSMenuItem(title: "Google Account (YouTube & YTM)", action: nil, keyEquivalent: "")
        activeHeader.isEnabled = false
        accountMenu.addItem(activeHeader)

        let accountStatusItem = NSMenuItem(title: signInLabel, action: nil, keyEquivalent: "")
        accountStatusItem.isEnabled = false
        accountMenu.addItem(accountStatusItem)

        if !isSignedIn {
            let signInItem = NSMenuItem(title: "Sign In with Google…", action: #selector(signInGoogleFromMenu), keyEquivalent: "")
            signInItem.target = self
            accountMenu.addItem(signInItem)
        } else {
            let signOutItem = NSMenuItem(title: "Sign Out…", action: #selector(confirmResetLoginFromMenu), keyEquivalent: "")
            signOutItem.target = self
            accountMenu.addItem(signOutItem)
        }

        accountMenu.addItem(NSMenuItem.separator())

        let syncHeader = NSMenuItem(title: "YouTube Music Sync", action: nil, keyEquivalent: "")
        syncHeader.isEnabled = false
        accountMenu.addItem(syncHeader)

        let syncItem = NSMenuItem(title: "Sync Playlists & Liked Songs", action: #selector(syncNowFromMenu), keyEquivalent: "")
        syncItem.isEnabled = isSignedIn
        syncItem.target = self
        accountMenu.addItem(syncItem)

        accountMenu.addItem(NSMenuItem.separator())

        let scrobbleParent = NSMenuItem(title: "Scrobbling", action: nil, keyEquivalent: "")
        let scrobbleMenu = NSMenu(title: "Scrobbling")
        addScrobbleAccountItems(for: .lastFM, to: scrobbleMenu)
        scrobbleMenu.addItem(NSMenuItem.separator())
        addScrobbleAccountItems(for: .listenBrainz, to: scrobbleMenu)
        scrobbleParent.submenu = scrobbleMenu
        accountMenu.addItem(scrobbleParent)

        let accountParent = NSMenuItem(title: "Account & Sync", action: nil, keyEquivalent: "")
        accountParent.submenu = accountMenu
        menu.addItem(accountParent)

        let reloadItem = NSMenuItem(title: "Reload Player Engine…", action: #selector(confirmReloadFromMenu), keyEquivalent: "r")
        reloadItem.target = self
        playerMenu.addItem(reloadItem)
        let playerParent = NSMenuItem(title: "Player", action: nil, keyEquivalent: "")
        playerParent.submenu = playerMenu
        menu.addItem(playerParent)
        _ = menu
    }

    @objc func confirmResetLoginFromMenu() {
        let alert = NSAlert()
        alert.messageText = "Sign Out of Google?"
        alert.informativeText = "This clears your saved Google login across both YouTube Music and YouTube Mode."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Sign Out")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { resetLoginFromMenu() }
    }

    @objc func confirmReloadFromMenu() {
        let alert = NSAlert()
        alert.messageText = "Reload the Player Engine?"
        alert.informativeText = "Playback may pause briefly while the player reloads."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Reload")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { reloadFromMenu() }
    }
    
    @objc func showGestureTutorialFromMenu() {
        NativeGestureTutorialWindowController.shared.showTutorial()
    }



    @objc private func selectBridgeVideoQualityFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let q = InnerTubeStreamProvider.HeroVideoQuality(rawValue: raw) else { return }
        InnerTubeStreamProvider.HeroVideoQuality.current = q
        HeroVideoOverlayView.shared.reloadForQualityChange()
        BridgeIssueLogger.shared.info("HERO_VIDEO", "Menu bar quality → \(q.displayName)")
    }

    @objc func openBridgeFullscreenFromMenu() {
        HeroVideoOverlayView.shared.toggleFullscreen()
    }

    func currentDownloadLocationTitle() -> String {
        let custom = UserDefaults.standard.string(forKey: "YTM_downloadsFolder")
        let folder = LocalLibraryManager.shared.musicFolderURL
        if let custom = custom, !custom.isEmpty {
            return "\(folder.path)"
        }
        return "Default — \(LocalLibraryManager.shared.defaultMusicFolderURL.path)"
    }

    @objc func selectDownloadLocationFromMenu() {
        let panel = NSOpenPanel()
        panel.title = "Select Download Location"
        panel.message = "Choose where Mooziac should save downloaded songs. Files already downloaded stay in their current folder."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"
        panel.directoryURL = LocalLibraryManager.shared.musicFolderURL

        panel.begin { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            LocalLibraryManager.shared.setMusicFolder(url)
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "Download location set to \(url.lastPathComponent)")
            if self.panel.isVisible {
                self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
            }
        }
    }

    @objc func resetDownloadLocationFromMenu() {
        LocalLibraryManager.shared.resetMusicFolderToDefault()
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "Download location reset to default")
        if panel.isVisible {
            mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
        }
    }

    @objc func importAudioFilesFromMenu() {
        let panel = NSOpenPanel()
        panel.title = "Import Audio Files to Download Location"
        panel.prompt = "Import Music"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mp3]
        panel.directoryURL = LocalLibraryManager.shared.musicFolderURL

        panel.begin { [weak self] response in
            guard let self = self, response == .OK else { return }
            LocalLibraryManager.shared.importLocalItems(from: panel.urls) { result in
                DispatchQueue.main.async {
                    if let first = result.createdPlaylists.first {
                        let extra = result.createdPlaylists.count > 1 ? " (+\(result.createdPlaylists.count - 1) more)" : ""
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Added playlist \"\(first.name)\"\(extra)")
                    } else {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Imported \(result.importedDownloadFiles) audio track(s)")
                    }
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                        self.mainViewController.dynamicIslandPlayer.updateDownloadButtonState()
                    }
                }
            }
        }
    }

    @objc func addLocalFolderPlaylistFromMenu() {
        let panel = NSOpenPanel()
        panel.title = "Add Local Songs Folder as Playlist"
        panel.prompt = "Add Folder as Playlist"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self = self, response == .OK else { return }
            LocalLibraryManager.shared.importLocalItems(from: panel.urls) { result in
                DispatchQueue.main.async {
                    if let first = result.createdPlaylists.first {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Added playlist \"\(first.name)\" (\(first.trackCount) songs)")
                    } else {
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "No audio files found in selected folder")
                    }
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                    }
                }
            }
        }
    }

    @objc func clearListeningHistoryFromMenu() {
        let alert = NSAlert()
        alert.messageText = "Clear Listening History?"
        alert.informativeText = "Are you sure you want to clear your listening history? This action cannot be undone."
        alert.alertStyle = .warning
        let delBtn = alert.addButton(withTitle: "Clear History")
        delBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            HistoryManager.shared.clearHistory()
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "Listening history cleared")
            if panel.isVisible {
                mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
            }
        }
    }

    @objc private func toggleMasterGestures() {
        EdgeVolumeEngine.shared.isEnabled.toggle()
    }
    
    @objc private func toggleAutoPauseOnDisconnect() {
        AudioRouteMonitor.shared.isAutoPauseOnDisconnectEnabled.toggle()
    }
    
    @objc private func toggleRightEdgeVolume() {
        EdgeVolumeEngine.shared.isRightEdgeVolumeEnabled.toggle()
    }
    
    @objc private func toggleRightCornerTaps() {
        EdgeVolumeEngine.shared.isRightCornerTapsEnabled.toggle()
    }
    
    @objc private func toggleLeftCornerTaps() {
        EdgeVolumeEngine.shared.isLeftCornerTapsEnabled.toggle()
    }
    
    @objc func openReplayFromMenu() {
        ReplayPlayerWindowController.shared.present()
    }

    @objc func checkForUpdatesFromMenu() {
        UpdateManager.shared.checkForUpdates(userInitiated: true)
    }

    @objc func openSupportFromMenu() {
        if let url = URL(string: "https://mooziac.pages.dev/support.html") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openDiscordFromMenu() {
        DiscordInviteManager.shared.openDiscordInvite()
    }

    @objc func importPlaylistFileFromMenu() {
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

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let fileURL = panel.url else { return }
            do {
                let data = try Data(contentsOf: fileURL)
                let result = try PlaylistFileCodec.decode(data, from: fileURL)
                guard !result.document.tracks.isEmpty else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ No local tracks found in playlist")
                    return
                }
                guard let _ = PlaylistManager.shared.importPlaylistFile(result.document) else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✕ Couldn't create playlist")
                    return
                }
                let skippedNote = result.skippedEntryCount > 0 ? " (\(result.skippedEntryCount) skipped)" : ""
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Imported \"\(result.document.name)\" (\(result.document.tracks.count) tracks)\(skippedNote)")
                if self?.panel.isVisible == true {
                    self?.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                }
            } catch {
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✕ \(error.localizedDescription)")
            }
        }
    }

    @objc func importPlaylistFromMenu() {
        let alert = NSAlert()
        alert.window.level = .statusBar + 1
        alert.messageText = "Import Playlist from Link"
        alert.informativeText = "Paste a Spotify, YouTube Music, YouTube, or SoundCloud playlist link:"
        alert.alertStyle = .informational

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.placeholderString = "Spotify, YouTube Music, or SoundCloud URL..."
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           clip.contains("list=") || clip.hasPrefix("PL") || clip.hasPrefix("RD") || SpotifyPlaylistImporter.isSpotifyURL(clip) || SoundCloudPlaylistImporter.isSoundCloudURL(clip) {
            textField.stringValue = clip
        }
        alert.accessoryView = textField
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = textField

        if alert.runModal() == .alertFirstButtonReturn {
            let url = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { return }

            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⏳ Fetching playlist tracks...")
            PlaylistManager.shared.importPlaylist(from: url) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .failure(let error):
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ \(error.localizedDescription)")
                case .success(let info):
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Imported: \"\(info.title)\" (\(info.trackCount) tracks)")
                    if self.panel.isVisible {
                        self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
                    }
                }
            }
        }
    }

    // MARK: - YouTube Mode Integration
    @objc func openMusicFromMenu() {
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
        mainViewController.dynamicIslandDidTapWebBrowser()
    }

    @objc func openYouTubeFromMenu() {
        presentYouTubeWindow()
    }

    @objc func switchToMusicPlayerFromMenu() {
        MainVideoWindowController.shared.closeYouTubeAndReturnToMooziac()
    }

    func showYouTubeContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Reload Player Engine…", action: #selector(confirmReloadFromMenu), keyEquivalent: "r"))
        if ReplayCacheManager.shared.snapshot != nil {
            let replayItem = NSMenuItem(title: "View Replay '\(ReplayCacheManager.shared.currentYear % 100)…", action: #selector(openReplayFromMenu), keyEquivalent: "")
            menu.addItem(replayItem)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "u"))
        menu.addItem(NSMenuItem(title: "Help & Support", action: #selector(openSupportFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Join Discord", action: #selector(openDiscordFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Buy Me a Coffee", action: #selector(openBuyMeACoffeeFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Subscribe Us", action: #selector(openSubscribeUsFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Mooziac", action: #selector(quitFromMenu), keyEquivalent: "q"))

        for item in menu.items {
            if item.target == nil {
                item.target = self
            }
        }

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleYouTubeAdBlockerFromMenu(_ sender: NSMenuItem) {
        let newState = !YouTubeSettings.shared.isAdBlockEnabled
        YouTubeSettings.shared.isAdBlockEnabled = newState
        sender.state = newState ? .on : .off
        if #available(macOS 15.4, *) {
            Task { @MainActor in
                await WebExtensionManager.shared.setAdBlockExtensionsEnabled(newState)
            }
        }
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: newState ? "Ad Blocker: Enabled" : "Ad Blocker: Disabled")
        MainVideoWindowController.shared.reconfigureAndReload()
    }

    @objc private func toggleYouTubeSponsorBlockFromMenu(_ sender: NSMenuItem) {
        let newState = !YouTubeSettings.shared.isSponsorBlockEnabled
        YouTubeSettings.shared.isSponsorBlockEnabled = newState
        sender.state = newState ? .on : .off
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: newState ? "SponsorBlock: Enabled" : "SponsorBlock: Disabled")
        MainVideoWindowController.shared.reconfigureAndReload()
    }

    @objc private func selectYouTubeQualityFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let quality = VideoQuality(rawValue: raw) else { return }
        VideoPlayerCoordinator.shared.setQuality(quality)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Quality: \(quality.displayName)")
    }

    @objc private func selectYouTubeSpeedFromMenu(_ sender: NSMenuItem) {
        guard let speed = sender.representedObject as? Double else { return }
        VideoPlayerCoordinator.shared.setPlaybackSpeed(speed)
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: String(format: "Speed: %.2f×", speed))
    }

    @objc private func toggleYouTubeGlobalShortcutsFromMenu(_ sender: NSMenuItem) {
        let newState = !GlobalHotKeyManager.shared.isEnabled
        GlobalHotKeyManager.shared.isEnabled = newState
        sender.state = newState ? .on : .off
        FloatingHUDWindowController.shared.showCustomTextOverlay(text: newState ? "Global Shortcuts: Enabled" : "Global Shortcuts: Disabled")
    }

    @objc func openKeyboardShortcutsWindow() {
        KeyboardShortcutsWindowController.shared.showWindow()
    }

    @objc func openConnectWindow() {
        MooziacConnectWindowController.shared.showWindow()
    }

    @objc func openCastWindow() {
        MooziacCastWindowController.shared.showWindow()
    }
}
