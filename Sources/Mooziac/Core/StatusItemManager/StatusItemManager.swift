import AppKit
import WebKit
import MediaPlayer

public enum AppPlaybackMode {
    case music
    case youtube
}

class StatusItemManager: NSObject {
    public static weak var shared: StatusItemManager?
    
    public private(set) var statusItem: NSStatusItem!
    var panel: StatusItemPanel!
    let mainViewController = MainViewController()
    public private(set) var isDraggedFromDock: Bool = false
    public private(set) var isPinnedOnTop: Bool = UserDefaults.standard.bool(forKey: "YTM_isPlayerPinnedOnTop")
    public private(set) var currentMode: AppPlaybackMode = .music
    private var needsPlayerEngineReloadOnResume: Bool = false
    
    private static let pinnedDefaultsKey = "YTM_isPlayerPinnedOnTop"
    
    private var globalEventMonitor: Any?
    private var localEventMonitor: Any?
    private var keyEventMonitor: Any?
    private var scrollGlobalMonitor: Any?
    private var scrollLocalMonitor: Any?
    private var trackpadScrollAccumulator: CGFloat = 0.0
    private var lastScrollTimestamp: TimeInterval = 0
    
    public var statusButtonCenterInScreen: CGPoint? {
        guard let button = statusItem?.button else { return nil }
        
        if let window = button.window {
            let windowFrame = window.frame
            if windowFrame.width > 0 && windowFrame.height > 0 && windowFrame.minY > 0 {
                return CGPoint(x: windowFrame.midX, y: windowFrame.midY)
            }
            
            let rectInWindow = button.convert(button.bounds, to: nil)
            let screenRect = window.convertToScreen(rectInWindow)
            if screenRect.minY > 0 {
                return CGPoint(x: screenRect.midX, y: screenRect.midY)
            }
        }
        return nil
    }
    
    private let displayManager: DisplayManager

    init(displayManager: DisplayManager = DisplayManager()) {
        self.displayManager = displayManager
        super.init()
        StatusItemManager.shared = self
        setupStatusItem()
        setupPanel()
        observeEngineModeChanges()
        observeListenTogetherReactions()
    }

    private func observeListenTogetherReactions() {
        NotificationCenter.default.addObserver(
            forName: ListenTogetherManager.reactionReceivedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.shakeMenuBarIconIfDocked()
        }
    }

    private func shakeMenuBarIconIfDocked() {
        guard !panel.isVisible || panel.alphaValue <= 0.5 else { return }
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        layer.removeAnimation(forKey: "jamReactionShake")
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0.0, -2.5, 2.5, -2.0, 2.0, -1.0, 1.0, 0.0]
        anim.keyTimes = [0.0, 0.14, 0.28, 0.42, 0.56, 0.72, 0.86, 1.0]
        anim.duration = 0.42
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        anim.isRemovedOnCompletion = true
        layer.add(anim, forKey: "jamReactionShake")
    }

    private func observeEngineModeChanges() {
        NotificationCenter.default.addObserver(
            forName: Notification.Name("Mooziac_EngineModeChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let mode =
                notification.userInfo?["mode"] as? String
            else { return }

            self?.updateEngineModeIndicator(mode: mode)
        }
    }

    private func updateEngineModeIndicator(mode: String) {
        let isOnline = (mode == "online")
        guard let button = statusItem?.button else { return }

        button.toolTip = isOnline
            ? "Mooziac Music Player (Scroll to adjust volume)"
            : "Mooziac Music Player — Offline Mode (Scroll to adjust volume)"

        if isOnline {
            restoreDefaultIcon(button)
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            if let image = NSImage(systemSymbolName: "wifi.slash", accessibilityDescription: "Mooziac Offline")?.withSymbolConfiguration(config) {
                image.isTemplate = true
                button.image = image
            } else {
                restoreDefaultIcon(button)
            }
        }
    }
    
    public func playLaunchPopAnimation() {
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true
        button.alphaValue = 0.0
        button.layer?.transform = CATransform3DMakeScale(0.4, 0.4, 1.0)
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.38
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            button.animator().alphaValue = 1.0
            button.layer?.transform = CATransform3DIdentity
        }
    }
    
    deinit {
        stopEventMonitors()
        stopScrollMonitors()
    }
    
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        if let button = statusItem.button {
            button.alphaValue = 0.0
            restoreDefaultIcon(button)
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Mooziac Music Player (Scroll to adjust volume)"
        }
        
        setupScrollMonitors()

        NotificationCenter.default.addObserver(
            forName: AudioRouteMonitor.outputDeviceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let button = self.statusItem?.button else { return }
            if !ListenTogetherManager.shared.isInRoom {
                self.restoreDefaultIcon(button)
            }
        }

        NotificationCenter.default.addObserver(
            forName: .mooziacReplayStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let button = self.statusItem?.button else { return }
            guard !ListenTogetherManager.shared.isInRoom else { return }
            self.restoreDefaultIcon(button)
            if ReplayCacheManager.shared.badgeState == .unopenedGift {
                button.toolTip = "Your Replay '\(ReplayCacheManager.shared.currentYear % 100) is ready! Click to unwrap"
                ReplayGiftBadge.animateDrop(on: button)
            } else {
                button.toolTip = "Mooziac Music Player (Scroll to adjust volume)"
            }
        }
    }
    
    private func restoreDefaultIcon(_ button: NSStatusBarButton) {
        if ReplayCacheManager.shared.badgeState == .unopenedGift {
            button.image = ReplayGiftBadge.makeMenuBarImage(size: 18)
            return
        }
        if let symbolName = AudioRouteMonitor.shared.currentEarphoneSymbolName {
            if symbolName != "airpodsmax" {
                button.image = Self.makeAndroidBudsMenuBarImage()
                return
            }
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            if let icon = (NSImage(systemSymbolName: symbolName, accessibilityDescription: "Mooziac")
                ?? NSImage(systemSymbolName: "airpods", accessibilityDescription: "Mooziac")
                ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: "Mooziac"))?.withSymbolConfiguration(config) {
                icon.isTemplate = true
                button.image = icon
                return
            }
        }
        if let customIcon = Bundle.main.image(forResource: "MenuBarIcon") ?? Bundle.main.image(forResource: "MOOZIAC_transparent") {
            let size = NSSize(width: 18, height: 18)
            let resized = NSImage(size: size, flipped: false) { _ in
                customIcon.draw(in: NSRect(x: 1, y: 1, width: 16, height: 16))
                return true
            }
            resized.isTemplate = true
            button.image = resized
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            if let image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Mooziac")?.withSymbolConfiguration(config) {
                image.isTemplate = true
                button.image = image
            }
        }
    }

    func updateMenuBarListenTogetherIcon(isInRoom: Bool) {
        guard let button = statusItem.button else { return }
        guard isInRoom else {
            restoreDefaultIcon(button)
            return
        }
        let size = NSSize(width: 18, height: 16)
        let composite = NSImage(size: size, flipped: false) { _ in
            if let baseIcon = Bundle.main.image(forResource: "MenuBarIcon") ?? Bundle.main.image(forResource: "MOOZIAC_transparent") {
                let iconRect = NSRect(x: 3, y: 1, width: 12, height: 12)
                baseIcon.draw(in: iconRect)
            }
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let band = NSBezierPath()
            band.lineWidth = 1.6
            band.lineCapStyle = .round
            band.appendArc(withCenter: NSPoint(x: 9, y: 8), radius: 7.0, startAngle: 15, endAngle: 165)
            band.stroke()
            NSBezierPath(roundedRect: NSRect(x: 0.5, y: 4.0, width: 2.6, height: 5.2), xRadius: 1.1, yRadius: 1.1).fill()
            NSBezierPath(roundedRect: NSRect(x: 14.9, y: 4.0, width: 2.6, height: 5.2), xRadius: 1.1, yRadius: 1.1).fill()
            return true
        }
        composite.isTemplate = true
        button.image = composite
    }

    /// Renders the exact Android `ic_output_buds.xml` vector as a crisp macOS template menu bar icon.
    private static func makeAndroidBudsMenuBarImage() -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let paths = [
            "M12.6367 22.0122C12.6367 22.7154 12.1875 23.0962 11.4453 23.0962L10.459 23.0962C9.7168 23.0962 9.25781 22.7154 9.25781 22.0122L9.25781 14.3491C10.6901 14.2393 11.749 13.9978 12.6367 13.6655ZM26.8359 14.3491L26.8359 22.0122C26.8359 22.7154 26.377 23.0962 25.6348 23.0962L24.6484 23.0962C23.9062 23.0962 23.457 22.7154 23.457 22.0122L23.457 13.6655C24.3448 13.9978 25.4036 14.2393 26.8359 14.3491Z",
            "M17.168 6.12355C17.168 8.85793 15.5273 10.8111 13.4082 11.9829C12.5075 12.4801 11.527 12.855 9.98236 13.0443C10.2255 12.4658 10.3613 11.7979 10.3613 11.0454C10.3613 8.54269 8.31913 6.03995 5.50116 5.597C5.73334 5.13479 5.97932 4.7512 6.15234 4.53176C7.68555 2.26613 10.0977 1.18215 12.2656 1.21144C15.0098 1.24074 17.168 3.05715 17.168 6.12355ZM29.9414 4.53176C30.1144 4.7512 30.3604 5.13479 30.5926 5.597C27.7746 6.03996 25.7324 8.54269 25.7324 11.0454C25.7324 11.7979 25.8682 12.4658 26.1114 13.0443C24.5667 12.855 23.5863 12.4801 22.6855 11.9829C20.5664 10.8111 18.9258 8.85793 18.9258 6.12355C18.9258 3.05715 21.084 1.24074 23.8281 1.21144C25.9961 1.18215 28.4082 2.26613 29.9414 4.53176ZM13.8477 4.00441L12.0605 5.50832C11.8164 5.7134 11.7871 6.06496 11.9824 6.29934C12.1875 6.55324 12.5488 6.57277 12.7734 6.37746L14.5898 4.87355C14.834 4.66848 14.8438 4.31691 14.6387 4.08254C14.4531 3.82863 14.0918 3.79934 13.8477 4.00441ZM21.4551 4.08254C21.25 4.31691 21.2598 4.66848 21.5039 4.87355L23.3203 6.37746C23.5449 6.57277 23.9062 6.55324 24.1113 6.29934C24.3066 6.06496 24.2773 5.7134 24.0332 5.50832L22.2461 4.00441C22.002 3.79934 21.6406 3.82863 21.4551 4.08254Z",
            "M5.63477 14.5904C7.57812 14.5904 9.19922 13.3794 9.19922 11.0454C9.19922 8.89699 7.20703 6.68996 4.59961 6.68996C2.45117 6.68996 1.16211 8.36965 1.16211 10.1861C1.16211 12.8032 3.38867 14.5904 5.63477 14.5904ZM5.03906 12.7837C4.6875 13.0864 4.0918 12.7739 3.36914 11.895C2.65625 11.0357 2.46094 10.4204 2.80273 10.1177C3.16406 9.81496 3.75 10.1177 4.47266 10.9966C5.17578 11.8853 5.38086 12.4907 5.03906 12.7837ZM30.459 14.5904C32.7051 14.5904 34.9316 12.8032 34.9316 10.1861C34.9316 8.36965 33.6426 6.68996 31.4941 6.68996C28.8867 6.68996 26.8945 8.89699 26.8945 11.0454C26.8945 13.3794 28.5156 14.5904 30.459 14.5904ZM31.0547 12.7837C30.7129 12.4907 30.918 11.8853 31.6211 10.9966C32.3438 10.1177 32.9297 9.81496 33.291 10.1177C33.6328 10.4204 33.4375 11.0357 32.7246 11.895C32.0117 12.7739 31.4062 13.0864 31.0547 12.7837Z",
        ]
        let bounds = NSRect(x: 1.16211, y: 1.18215, width: 33.7695, height: 21.9141)
        let image = NSImage(size: size, flipped: true) { _ in
            let padX: CGFloat = 1.5
            let padY: CGFloat = 1.8
            let scale = min((size.width - padX * 2) / bounds.width, (size.height - padY * 2) / bounds.height)
            let tx = (size.width - bounds.width * scale) * 0.5 - bounds.minX * scale
            let ty = (size.height - bounds.height * scale) * 0.5 - bounds.minY * scale
            let transform = NSAffineTransform()
            transform.translateX(by: tx, yBy: ty)
            transform.scale(by: scale)
            transform.concat()
            NSColor.black.setFill()
            for d in paths {
                Self.bezierPath(fromSvgPath: d).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func bezierPath(fromSvgPath d: String) -> NSBezierPath {
        let path = NSBezierPath()
        let chars = Array(d)
        var i = 0
        var cmd: Character = " "
        func skipSep() {
            while i < chars.count && (chars[i].isWhitespace || chars[i] == ",") { i += 1 }
        }
        func readFloat() -> CGFloat {
            skipSep()
            let start = i
            if i < chars.count && (chars[i] == "-" || chars[i] == "+") { i += 1 }
            while i < chars.count && (chars[i].isNumber || chars[i] == ".") { i += 1 }
            let s = String(chars[start..<i])
            return CGFloat(Double(s) ?? 0)
        }
        while i < chars.count {
            skipSep()
            guard i < chars.count else { break }
            if chars[i].isLetter {
                cmd = chars[i]
                i += 1
            }
            switch cmd {
            case "M":
                let x = readFloat(), y = readFloat()
                path.move(to: NSPoint(x: x, y: y))
                cmd = "L"
            case "L":
                let x = readFloat(), y = readFloat()
                path.line(to: NSPoint(x: x, y: y))
            case "C":
                let x1 = readFloat(), y1 = readFloat()
                let x2 = readFloat(), y2 = readFloat()
                let x3 = readFloat(), y3 = readFloat()
                path.curve(
                    to: NSPoint(x: x3, y: y3),
                    controlPoint1: NSPoint(x: x1, y: y1),
                    controlPoint2: NSPoint(x: x2, y: y2)
                )
            case "Z", "z":
                path.close()
            default:
                i += 1
            }
        }
        return path
    }

    func presentDynamicIslandForListenTogether() {
        if let btn = statusItem.button, !panel.isVisible {
            showPanel(btn)
        }
        mainViewController.dynamicIslandPlayer.expandUpNextForJamRoom()
    }
    
    private func setupPanel() {
        panel = StatusItemPanel(contentViewController: mainViewController)
        
        // Always start docked directly under the status item on launch
        self.isDraggedFromDock = false
        UserDefaults.standard.set(false, forKey: "YTM_isDraggedFromDock")
        panel.level = preferredPanelLevel()
        mainViewController.dynamicIslandPlayer.setResetPositionButtonHidden(true)
        mainViewController.dynamicIslandPlayer.updatePinButtonState(isPinned: isPinnedOnTop)
        
        mainViewController.onChangeSize = { [weak self] width, height in
            guard let self = self else { return }
            self.positionPanel(width: width, height: height, animated: false)
        }
        
        mainViewController.onChangeSizeAnimated = { [weak self] width, height, animated in
            guard let self = self else { return }
            self.positionPanel(width: width, height: height, animated: animated)
        }
        
        mainViewController.onResetPosition = { [weak self] in
            guard let self = self else { return }
            self.isDraggedFromDock = false
            UserDefaults.standard.set(false, forKey: "YTM_isDraggedFromDock")
            self.panel.level = self.preferredPanelLevel()
            let width = self.panel.frame.width
            let height = self.panel.frame.height
            self.positionPanel(width: width, height: height)
            self.mainViewController.dynamicIslandPlayer.setResetPositionButtonHidden(true)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(panelDidMove), name: NSWindow.didMoveNotification, object: panel)
        
        // Handle connected display changes (reconnect, disconnect, resolution change)
        displayManager.onDisplayConfigurationChanged = { [weak self] in
            self?.handleDisplayConfigurationChanged()
        }
    }
    
    @objc private func handleDisplayConfigurationChanged() {
        guard panel != nil else { return }
        
        let size = mainViewController.view.frame.size
        if isDraggedFromDock {
            let savedX = CGFloat(UserDefaults.standard.double(forKey: "YTM_playerFrameX"))
            let savedY = CGFloat(UserDefaults.standard.double(forKey: "YTM_playerFrameY"))
            let savedIDRaw = UserDefaults.standard.object(forKey: "YTM_savedDisplayID") as? UInt32
            let savedID = savedIDRaw != nil ? CGDirectDisplayID(savedIDRaw!) : nil
            
            guard let targetScreen = displayManager.findScreen(forSavedID: savedID, fallbackOrigin: CGPoint(x: savedX, y: savedY)) else { return }
            let unconstrainedFrame = NSRect(x: savedX, y: savedY, width: size.width, height: size.height)
            let clampedFrame = displayManager.clampFrameToVisibleBounds(unconstrainedFrame, on: targetScreen, margin: 12)
            
            panel.setFrame(clampedFrame, display: true, animate: true)
        } else {
            positionPanel(width: size.width, height: size.height)
        }
        
        // Also update lyrics positioning for display change
        CenteredMenuBarLyricsWindowController.shared.repositionInCenter(contentWidth: 280)
    }
    
    private var isProgrammaticallyPositioning: Bool = false
    private var dragDebounceTimer: Timer?
    
    @objc private func panelDidMove() {
        guard !isProgrammaticallyPositioning else { return }
        guard panel != nil, let button = statusItem.button, let buttonWindow = button.window else { return }
        
        // Strictly ignore resize animations & only track when user is actively mouse-dragging the player
        guard !mainViewController.isBrowserMode, !mainViewController.isOfflineLibraryMode else { return }
        guard panel.frame.width <= 400.0 else { return }
        guard NSEvent.pressedMouseButtons & 1 != 0 || NSApp.currentEvent?.type == .leftMouseDragged else { return }
        
        guard let screen = panel.screen ?? buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let screenFrame = screen.frame
        let buttonBoundsInWindow = button.convert(button.bounds, to: nil)
        let buttonScreenFrame = buttonWindow.convertToScreen(buttonBoundsInWindow)
        
        var targetX: CGFloat
        var targetY: CGFloat
        let isValidPosition = buttonScreenFrame.origin.x > 50 && buttonScreenFrame.origin.x < (screenFrame.width - 5)
        
        let currentWidth = panel.frame.width
        let currentHeight = panel.frame.height
        
        if isValidPosition {
            let desiredX = buttonScreenFrame.midX - (currentWidth / 2.0)
            targetX = max(screen.visibleFrame.minX + 8, min(desiredX, screen.visibleFrame.maxX - currentWidth - 8))
            targetY = buttonScreenFrame.minY - currentHeight
        } else {
            targetX = screen.visibleFrame.maxX - currentWidth - 8
            let menuBarHeight = max(24, screenFrame.maxY - screen.visibleFrame.maxY)
            targetY = screenFrame.maxY - menuBarHeight - currentHeight
        }
        
        let currentPos = panel.frame.origin
        let distanceX = abs(currentPos.x - targetX)
        let distanceY = abs(currentPos.y - targetY)
        
        let isDragged = distanceX > 20 || distanceY > 20
        if isDragged != self.isDraggedFromDock {
            self.isDraggedFromDock = isDragged
            if !isDragged {
                UserDefaults.standard.set(false, forKey: "YTM_isDraggedFromDock")
            }
            mainViewController.dynamicIslandPlayer.setResetPositionButtonHidden(!isDragged)
            panel.level = preferredPanelLevel()
        }
        
        dragDebounceTimer?.invalidate()
        dragDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
            guard let self = self, self.isDraggedFromDock else { return }
            let currentFrame = self.panel.frame
            let clampedFrame = self.displayManager.clampFrameToVisibleBounds(currentFrame, on: screen, margin: 8)
            if currentFrame != clampedFrame {
                self.isProgrammaticallyPositioning = true
                self.panel.setFrame(clampedFrame, display: true, animate: true)
                self.isProgrammaticallyPositioning = false
            }
            
            let topY = clampedFrame.origin.y + clampedFrame.height
            UserDefaults.standard.set(true, forKey: "YTM_isDraggedFromDock")
            UserDefaults.standard.set(Double(clampedFrame.origin.x), forKey: "YTM_playerFrameX")
            UserDefaults.standard.set(Double(clampedFrame.origin.y), forKey: "YTM_playerFrameY")
            UserDefaults.standard.set(Double(topY), forKey: "YTM_playerTopY")
            UserDefaults.standard.set(Double(clampedFrame.midX), forKey: "YTM_playerMidX")
            if let displayID = self.displayManager.displayID(for: screen) {
                UserDefaults.standard.set(displayID, forKey: "YTM_savedDisplayID")
            }
        }
    }
    
    func positionPanel(width: CGFloat, height: CGFloat, animated: Bool = false) {
        positionCustomWindow(panel, width: width, height: height, animated: animated)
    }
    
    func positionCustomWindow(_ targetWindow: NSWindow, width: CGFloat, height: CGFloat, animated: Bool = false) {
        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }
        
        isProgrammaticallyPositioning = true
        defer { isProgrammaticallyPositioning = false }
        
        let defaultScreen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first!
        let screen = defaultScreen
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        
        // Exact status button frame in screen coordinates
        let buttonScreenFrame: NSRect
        if buttonWindow.frame.width > 0 && buttonWindow.frame.height > 0 && buttonWindow.frame.minY > 100 {
            buttonScreenFrame = buttonWindow.frame
        } else {
            let buttonBoundsInWindow = button.convert(button.bounds, to: nil)
            buttonScreenFrame = buttonWindow.convertToScreen(buttonBoundsInWindow)
        }
        
        // Floating (dragged / pinned) player: every view (player, browser, libraries) opens and closes
        // in place around the spot the user left it, instead of snapping back under the menu bar icon.
        if isDraggedFromDock,
           UserDefaults.standard.object(forKey: "YTM_playerFrameX") != nil {
            let savedX = CGFloat(UserDefaults.standard.double(forKey: "YTM_playerFrameX"))
            let savedTopY = CGFloat(UserDefaults.standard.double(forKey: "YTM_playerTopY"))
            let effectiveWidth = width
            let effectiveHeight = height
            
            let playerMidX: CGFloat = (UserDefaults.standard.object(forKey: "YTM_playerMidX") != nil)
                ? CGFloat(UserDefaults.standard.double(forKey: "YTM_playerMidX"))
                : savedX + (360.0 / 2.0)
            let desiredX = playerMidX - (effectiveWidth / 2.0)
            let currentTopY = targetWindow.frame.origin.y + targetWindow.frame.height
            let effectiveTopY = savedTopY > 0 ? savedTopY : (currentTopY > 0 ? currentTopY : CGFloat(UserDefaults.standard.double(forKey: "YTM_playerFrameY")) + height)
            let effectiveY = effectiveTopY - effectiveHeight
            
            let savedIDRaw = UserDefaults.standard.object(forKey: "YTM_savedDisplayID") as? UInt32
            let savedID = savedIDRaw != nil ? CGDirectDisplayID(savedIDRaw!) : nil
            
            guard let targetScreen = displayManager.findScreen(forSavedID: savedID, fallbackOrigin: CGPoint(x: desiredX, y: effectiveY)) else { return }
            let rawFrame = NSRect(x: desiredX, y: effectiveY, width: effectiveWidth, height: effectiveHeight)
            let clampedFrame = displayManager.clampFrameToVisibleBounds(rawFrame, on: targetScreen, margin: 8)
            
            targetWindow.setFrame(clampedFrame, display: true, animate: animated)
            return
        }
        
        var targetX: CGFloat
        var targetY: CGFloat
        
        let isValidPosition = buttonScreenFrame.origin.x > 50 && buttonScreenFrame.origin.x < (screenFrame.width - 5) && buttonScreenFrame.minY > 100
        
        if isValidPosition {
            // Center horizontally on the status button so every window size
            // (360 pill / 380 library / 800 browser) opens anchored under the icon
            let desiredX = buttonScreenFrame.midX - (width / 2.0)
            targetX = max(visibleFrame.minX + 8, min(desiredX, visibleFrame.maxX - width - 8))
            targetY = buttonScreenFrame.minY - height
        } else {
            targetX = visibleFrame.maxX - width - 8
            let menuBarHeight = max(24, screenFrame.maxY - visibleFrame.maxY)
            targetY = screenFrame.maxY - menuBarHeight - height
        }
        
        let rawFrame = NSRect(x: targetX, y: targetY, width: width, height: height)
        let clampedFrame = displayManager.clampFrameToVisibleBounds(rawFrame, on: screen, margin: 0)
        targetWindow.setFrame(clampedFrame, display: true, animate: animated)
    }
    
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if currentMode == .youtube {
            if event?.type == .rightMouseUp || event?.type == .rightMouseDown {
                showYouTubeContextMenu(sender)
            } else {
                let winController = MainVideoWindowController.shared
                if let win = winController.window, win.isVisible && !win.isMiniaturized && win.alphaValue > 0.01 {
                    // Window is currently visible on screen: toggle it OFF (hide)
                    if winController.isPiPActive {
                        winController.performMinimize()
                    } else {
                        win.orderOut(nil)
                        KeyboardShortcutHandler.shared.stopMonitoring()
                    }
                    NSApp.presentationOptions = []
                } else {
                    // Window is hidden or miniaturized: toggle it ON (show and bring to front)
                    winController.restoreWindowFromMinimizeOrHidden()
                }
            }
            return
        }

        if event?.type == .rightMouseUp || event?.type == .rightMouseDown {
            showContextMenu(sender)
        } else {
            // NSStatusBarButton sends a second action for a double-click. Treat
            // that as part of the first click so a double-click can't undo the
            // hide/show toggle.
            if event?.clickCount == 2 { return }
            if ReplayCacheManager.shared.badgeState == .unopenedGift {
                ReplayPlayerWindowController.shared.present()
                return
            }
            togglePanel(sender)
        }
    }

    public func animateMenuBarIcon(to mode: AppPlaybackMode) {
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        
        let targetAngle: CGFloat = (mode == .youtube) ? (.pi / 2.0) : 0.0
        
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setCompletionBlock {
            layer.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
            layer.removeAnimation(forKey: "menuBarLogoRotation")
        }
        
        let bounds = layer.bounds
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        
        let rotationAnim = CABasicAnimation(keyPath: "transform.rotation.z")
        rotationAnim.fromValue = (mode == .youtube) ? 0.0 : (.pi / 2.0)
        rotationAnim.toValue = targetAngle
        rotationAnim.duration = 0.35
        rotationAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        rotationAnim.fillMode = .forwards
        rotationAnim.isRemovedOnCompletion = false
        layer.add(rotationAnim, forKey: "menuBarLogoRotation")
        
        CATransaction.commit()
        
        button.toolTip = (mode == .youtube)
            ? "Mooziac YouTube Player (Click to toggle, Right-click for options)"
            : "Mooziac Music Player (Scroll to adjust volume)"
    }

    public func presentYouTubeWindow() {
        let winController = MainVideoWindowController.shared
        winController.ensureWebView()

        guard currentMode != .youtube else {
            winController.showWindow(nil)
            winController.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // 1. Suspend Mooziac Player completely to eliminate all resource usage
        suspendMooziacForYouTube()

        // 2. Switch mode and animate icon smoothly to vertical
        currentMode = .youtube
        animateMenuBarIcon(to: .youtube)

        // 3. Keep .accessory activation policy in windowed YouTube mode so Mooziac stays out of
        // the Dock; MainVideoWindowController temporarily enables .regular only during fullscreen.
        NSApp.setActivationPolicy(.accessory)

        // 4. Precompile ad rules & show YouTube window
        YouTubeAdBlocker.precompileRules()
        if #available(macOS 15.4, *) {
            Task {
                await WebExtensionManager.shared.loadAllExtensions()
            }
        }

        let defaultFrame = MainVideoWindowController.calculateDefaultFrame()
        winController.window?.setFrame(defaultFrame, display: true)
        winController.showWindow(nil)
        winController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var wasPanelVisibleBeforeYouTube = false
    private var savedPanelFrameBeforeYouTube: NSRect?

    public func markPlayerEngineNeedsReloadOnResume() {
        needsPlayerEngineReloadOnResume = true
    }

    public func suspendMooziacForYouTube() {
        // Remember where the player was located and whether it was open
        wasPanelVisibleBeforeYouTube = panel.isVisible
        savedPanelFrameBeforeYouTube = panel.isVisible ? panel.frame : nil

        // Pause all music playback and immediately sync UI play/pause state to paused
        NativeAudioPlayer.shared.pause()
        NowPlayingManager.shared.pause()
        NowPlayingManager.shared.applyOptimisticPlayState(false)

        // Close music panel
        if panel.isVisible {
            closePanel()
        }

        // Suppress audio output in WebKit to trigger App Nap
        mainViewController.webViewContainer.webView.evaluateJavaScript("""
            window.__mooziacPlaybackSuppressed = true;
            (function() {
                var v = document.querySelector('video');
                if (v) v.pause();
            })();
        """, completionHandler: nil)

        if #available(macOS 12.0, *) {
            mainViewController.webViewContainer.webView.pauseAllMediaPlayback()
        }

        // A stale "typing in a text box" flag from the music panel would silently disable YouTube shortcuts
        NowPlayingManager.shared.isWebTextFieldFocused = false

        // Clear Now Playing info so Control Center / media keys pass to YouTube
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    public func resumeMooziacFromYouTube() {
        currentMode = .music

        // Animate icon smoothly back to horizontal
        animateMenuBarIcon(to: .music)

        // Switch activation policy back to accessory (cleans up macOS Dock)
        NSApp.setActivationPolicy(.accessory)

        // Un-suppress playback flags and ensure play/pause button reflects paused state
        mainViewController.webViewContainer.webView.evaluateJavaScript("window.__mooziacPlaybackSuppressed = false; window.__mooziacBlockAutoplay = false;", completionHandler: nil)
        NowPlayingManager.shared.applyOptimisticPlayState(false)

        if needsPlayerEngineReloadOnResume {
            needsPlayerEngineReloadOnResume = false
            if NowPlayingManager.shared.engineMode == .online {
                mainViewController.webViewContainer.reloadPlayerEngine(forceHome: false)
            }
        }

        // Restore player at the exact location it was in when YouTube was opened
        if wasPanelVisibleBeforeYouTube, let button = statusItem.button {
            let savedFrame = savedPanelFrameBeforeYouTube
            wasPanelVisibleBeforeYouTube = false
            savedPanelFrameBeforeYouTube = nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.showPanel(button)
                if let savedFrame, self.isDraggedFromDock {
                    self.panel.setFrameOrigin(savedFrame.origin)
                }
            }
        } else {
            wasPanelVisibleBeforeYouTube = false
            savedPanelFrameBeforeYouTube = nil
        }
    }
    
    private func preferredPanelLevel() -> NSWindow.Level {
        if isTextEditing {
            return .floating
        }
        if isPinnedOnTop {
            return .statusBar
        }
        return isDraggedFromDock ? .normal : .statusBar
    }

    public func togglePinOnTop() {
        setPinnedOnTop(!isPinnedOnTop)
    }

    public func setPinnedOnTop(_ pinned: Bool) {
        isPinnedOnTop = pinned
        UserDefaults.standard.set(pinned, forKey: Self.pinnedDefaultsKey)
        if let panel = panel {
            panel.level = preferredPanelLevel()
            if pinned && !panel.isVisible, let button = statusItem?.button {
                showPanel(button)
            } else if pinned && panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
        mainViewController.dynamicIslandPlayer.updatePinButtonState(isPinned: pinned)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(
            text: pinned ? "📌 Player Pinned on Top" : "Player Unpinned"
        )
    }

    public func dockBackToMenuBar() {
        isDraggedFromDock = false
        UserDefaults.standard.set(false, forKey: "YTM_isDraggedFromDock")
        UserDefaults.standard.removeObject(forKey: "YTM_playerFrameX")
        UserDefaults.standard.removeObject(forKey: "YTM_playerFrameY")
        UserDefaults.standard.removeObject(forKey: "YTM_playerTopY")
        UserDefaults.standard.removeObject(forKey: "YTM_playerMidX")
        panel.level = preferredPanelLevel()
        let size = mainViewController.view.frame.size
        positionCustomWindow(panel, width: size.width, height: size.height)
        mainViewController.dynamicIslandPlayer.setResetPositionButtonHidden(true)
    }

    private var isTextEditing = false

    /// Dynamically lowers the panel level to .floating while editing text,
    /// so the macOS Accent Picker and Chinese/Japanese IME candidate popups appear in front of the panel.
    public func setEditingMode(_ isEditing: Bool) {
        guard let panel = panel else { return }
        guard isTextEditing != isEditing else { return }
        isTextEditing = isEditing
        panel.level = preferredPanelLevel()
        if isEditing {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func togglePanel(_ sender: NSStatusBarButton) {
        if LiquidGlassDockWindowController.shared.isOpen {
            LiquidGlassDockWindowController.shared.undockAndClose(restoreMenuBar: false)
            showPanel(sender)
            return
        }
        if panel.isVisible && panel.alphaValue > 0.5 {
            closePanel()
        } else {
            showPanel(sender)
        }
    }
    
    func showPanel(_ sender: NSStatusBarButton) {
        let size = mainViewController.view.frame.size
        positionPanel(width: size.width, height: size.height)
        panel.level = preferredPanelLevel()
        
        panel.alphaValue = 0.0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
        
        NowPlayingManager.shared.setPanelVisibility(true)
        startEventMonitors()
    }
    
    func closePanel() {
        if LiquidGlassDockWindowController.shared.isDocked {
            LiquidGlassDockWindowController.shared.undockAndClose()
        }
        NowPlayingManager.shared.setPanelVisibility(false)
        if !mainViewController.dynamicIslandPlayer.isListenAlongVisible {
            mainViewController.dynamicIslandPlayer.collapseSettings()
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
            self?.stopEventMonitors()
        })
    }
    
    private func isClickInsidePanelOrStatusButton(mouseLoc: NSPoint) -> Bool {
        guard let panel = self.panel else { return false }
        
        // 0. If any modal window or alert sheet is currently active, do not dismiss panel
        if NSApp.modalWindow != nil {
            return true
        }
        
        // 1. Check if inside the main popup panel frame
        if panel.frame.contains(mouseLoc) {
            return true
        }
        
        // 2. Check if inside the status bar item button or its window
        if isMouseOverStatusButton(mouseLoc: mouseLoc) {
            return true
        }
        
        // 3. Check any child/attached windows (like NSMenu popups, alert sheets, etc.)
        for child in panel.childWindows ?? [] {
            if child.frame.contains(mouseLoc) {
                return true
            }
        }
        
        // 4. Check any visible window belonging to our application (NSAlert, NSOpenPanel, sheet, popup, etc.)
        for window in NSApp.windows where window.isVisible {
            if window.frame.contains(mouseLoc) {
                return true
            }
        }
        
        return false
    }
    
    private func startEventMonitors() {
        stopEventMonitors()
        
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return event }
            if self.isDraggedFromDock || self.isPinnedOnTop || LiquidGlassDockWindowController.shared.isDocked { return event }
            if NSApp.modalWindow != nil { return event }
            
            let mouseLoc = NSEvent.mouseLocation
            if self.isClickInsidePanelOrStatusButton(mouseLoc: mouseLoc) {
                return event
            }
            
            self.closePanel()
            return event
        }
        
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.panel.isVisible else { return event }
            
            // 1. If focus is on any native text input/editor, let the event pass through untouched
            if let responder = self.panel.firstResponder {
                if responder is NSText || responder is NSTextView || responder is NSTextField || responder is NSSearchField {
                    return event
                }
            }

            // 1b. If focus is on an editable element *inside* the embedded YouTube Music
            // WKWebView (e.g. its search bar), AppKit reports the WKWebView itself as
            // firstResponder, not a text-field type, so the check above misses it.
            // NowPlayingManager tracks that case via a JS focusin/focusout bridge.
            if NowPlayingManager.shared.isWebTextFieldFocused {
                return event
            }

            // 1c. If the mini-player's search field is currently active, pass through untouched
            if self.mainViewController.dynamicIslandPlayer.isSearchFieldActive {
                return event
            }

            if KeyboardCommandHandler.handle(keyCode: event.keyCode,
                                             modifierFlags: event.modifierFlags,
                                             isRepeat: event.isARepeat,
                                             showOverlay: { text in
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: text)
            }) {
                return nil
            }
            return event
        }
        
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.panel.isVisible else { return }
            if self.isDraggedFromDock || self.isPinnedOnTop || LiquidGlassDockWindowController.shared.isDocked { return }
            if NSApp.modalWindow != nil { return }
            
            let mouseLoc = NSEvent.mouseLocation
            if self.isClickInsidePanelOrStatusButton(mouseLoc: mouseLoc) {
                return
            }
            
            self.closePanel()
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(appDidResignActive), name: NSApplication.didResignActiveNotification, object: nil)
    }
    
    func stopEventMonitors() {
        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
            globalEventMonitor = nil
        }
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
        NotificationCenter.default.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
    }
    
    // MARK: - Menu Bar Scroll-to-Volume Monitors
    public func isMouseOverStatusButton(mouseLoc: NSPoint = NSEvent.mouseLocation) -> Bool {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }
        
        let windowFrame = buttonWindow.frame
        if windowFrame.width > 0 && windowFrame.height > 0 {
            let paddedWindow = windowFrame.insetBy(dx: -4, dy: -4)
            if paddedWindow.contains(mouseLoc) {
                return true
            }
        }
        
        let rectInWindow = button.convert(button.bounds, to: nil)
        let screenRect = buttonWindow.convertToScreen(rectInWindow)
        if screenRect.width > 0 && screenRect.height > 0 {
            let paddedScreen = screenRect.insetBy(dx: -4, dy: -4)
            if paddedScreen.contains(mouseLoc) {
                return true
            }
        }
        
        return false
    }
    
    @discardableResult
    func handleScrollEvent(_ event: NSEvent) -> Bool {
        let mouseLoc = NSEvent.mouseLocation
        guard isMouseOverStatusButton(mouseLoc: mouseLoc) else {
            trackpadScrollAccumulator = 0.0
            return false
        }
        
        // Deduplicate identical event timestamps
        if abs(event.timestamp - lastScrollTimestamp) < 0.001 {
            return true
        }
        lastScrollTimestamp = event.timestamp
        
        let delta: Float
        if event.hasPreciseScrollingDeltas {
            // Trackpad / Magic Mouse continuous scrolling
            // Ignore momentum scrolling to prevent volume overshoot after fingers lift
            if !event.momentumPhase.isEmpty {
                trackpadScrollAccumulator = 0.0
                return true
            }
            
            let dy = event.scrollingDeltaY
            trackpadScrollAccumulator += dy
            
            // Require 6 points of trackpad scroll per 2% volume step
            let stepThreshold: CGFloat = 6.0
            if abs(trackpadScrollAccumulator) >= stepThreshold {
                let steps = Int(trackpadScrollAccumulator / stepThreshold)
                trackpadScrollAccumulator -= CGFloat(steps) * stepThreshold
                delta = Float(steps) * 0.02
            } else {
                return true
            }
            
            if event.phase == .ended || event.phase == .cancelled {
                trackpadScrollAccumulator = 0.0
            }
        } else {
            // Discrete mouse wheel notch
            let dy = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
            guard abs(dy) >= 0.1 else { return false }
            delta = dy > 0 ? 0.04 : -0.04
        }
        
        if currentMode == .youtube {
            let currentVol = VideoPlayerCoordinator.shared.currentState.volume
            let newVol = max(0.0, min(1.0, currentVol + delta))
            VideoPlayerCoordinator.shared.setVolume(newVol)
            let percent = Int(round(newVol * 100))
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Volume: \(percent)%")
            return true
        }

        let currentVol = AppVolumeManager.shared.getEffectiveVolume()
        let newVol = max(0.0, min(1.0, currentVol + delta))
        AppVolumeManager.shared.setEffectiveVolume(newVol)
        return true
    }
    
    private func setupScrollMonitors() {
        stopScrollMonitors()
        
        // 1. Global monitor: captures scroll events when another application is active (background)
        scrollGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            _ = self?.handleScrollEvent(event)
        }
        
        // 2. Local monitor: captures scroll events when Mooziac is active (foreground)
        scrollLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            if let handled = self?.handleScrollEvent(event), handled {
                return nil // Consume event so underlying views don't scroll
            }
            return event
        }
    }
    
    private func stopScrollMonitors() {
        if let monitor = scrollGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            scrollGlobalMonitor = nil
        }
        if let monitor = scrollLocalMonitor {
            NSEvent.removeMonitor(monitor)
            scrollLocalMonitor = nil
        }
    }
    
    @objc private func appDidResignActive() {
        guard panel.isVisible && !isDraggedFromDock && !isPinnedOnTop else { return }
        if NSApp.modalWindow != nil { return }
        let mouseLoc = NSEvent.mouseLocation
        if isClickInsidePanelOrStatusButton(mouseLoc: mouseLoc) {
            return
        }
        closePanel()
    }
    @objc private func toggleFromMenu() {
        if let button = statusItem.button {
            togglePanel(button)
        }
    }
    
    @objc private func toggleCenteredLyricsFromMenu() {
        CenteredMenuBarLyricsWindowController.shared.toggleOverlay()
    }
    
    @objc func resetLoginFromMenu() {
        AccountSessionManager.shared.clearSharedSession { [weak self] in
            guard let self = self else { return }
            UserDefaults.standard.set(false, forKey: "YTM_hasLoggedInOnce")
            NowPlayingManager.shared.flushSessionState(keepCookies: false)
            self.mainViewController.setBrowserVisible(false)
            self.mainViewController.webViewContainer.loadMusicHome(autoPlayRandom: false)
            MainVideoWindowController.shared.teardownWebView()
            LikedSongsManager.shared.refreshSignInStatus()
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Signed Out")
        }
    }

    @objc func signInGoogleFromMenu() {
        if LiquidGlassDockWindowController.shared.isOpen {
            LiquidGlassDockWindowController.shared.undockAndClose(restoreMenuBar: false)
        }
        if let btn = statusItem.button, (!panel.isVisible || panel.alphaValue < 0.5) {
            showPanel(btn)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.mainViewController.setBrowserVisible(true)
            self.mainViewController.webViewContainer.loadGoogleSignIn()
        }
    }
    
    @objc func reloadFromMenu() {
        mainViewController.webViewContainer.reloadPlayerEngine(forceHome: false)
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Reloaded Player Engine")
    }

    @objc func syncNowFromMenu() {
        guard PlaylistSyncManager.shared.isSignedIn else {
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ Sign in to sync with YouTube Music")
            return
        }
        if PlaylistSyncManager.shared.isSyncInProgress {
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⟳ Sync already in progress")
            return
        }
        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⟳ Syncing with YouTube Music…")
        PlaylistSyncManager.shared.syncNow { [weak self] count, error in
            if let error = error {
                if case YTMClient.YTMError.notSignedIn = error {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ Not logged in to YouTube Music")
                } else {
                    CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "⚠️ Sync failed — try reloading Music Player")
                }
                return
            }
            if let self = self, self.panel.isVisible {
                self.mainViewController.dynamicIslandPlayer.refreshPlaylistsSection()
            }
            CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "✓ Synced \(count) playlist(s) from YouTube Music")
        }
    }
    
    @objc func quitFromMenu() {
        // Stop audio playback immediately
        NativeAudioPlayer.shared.pause()
        NowPlayingManager.shared.pause()
        
        // Hide panels immediately
        panel.orderOut(nil)
        CenteredMenuBarLyricsWindowController.shared.window?.orderOut(nil)
        
        // Smooth fadeout animation of status bar icon before clean exit
        if let button = statusItem?.button {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                button.animator().alphaValue = 0.0
                button.animator().layer?.transform = CATransform3DMakeScale(0.7, 0.7, 1.0)
            }, completionHandler: {
                NSApplication.shared.terminate(nil)
                exit(0)
            })
        } else {
            NSApplication.shared.terminate(nil)
            exit(0)
        }
    }
}
