import AppKit

public final class KeyboardShortcutHandler {
    public static let shared = KeyboardShortcutHandler()

    private var localMonitor: Any?
    private var keyUpMonitor: Any?
    /// Key codes whose keyDown we consumed. Their keyUp must be swallowed too, otherwise
    /// YouTube (which toggles on Space keyup) toggles playback a second time.
    private var consumedKeyCodes = Set<UInt16>()

    private init() {}

    public func startMonitoring() {
        stopMonitoring()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.handleKeyDown(event: event) == true {
                self?.consumedKeyCodes.insert(event.keyCode)
                return nil // Handled, suppress further propagation
            }
            return event
        }

        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            if self?.consumedKeyCodes.remove(event.keyCode) != nil {
                return nil
            }
            return event
        }
    }

    public func stopMonitoring() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        if let monitor = keyUpMonitor {
            NSEvent.removeMonitor(monitor)
            keyUpMonitor = nil
        }
        consumedKeyCodes.removeAll()
    }

    private func handleKeyDown(event: NSEvent) -> Bool {
        // Crucial Focus Guard: ONLY intercept keystrokes when the YouTube window is active and key!
        // Never steal keystrokes when user is typing in YouTube Music or another window.
        guard let window = MainVideoWindowController.shared.window,
              window.isKeyWindow,
              MainVideoWindowController.isWindowVisible else {
            return false
        }

        // If focus is inside YouTube Music or an AppKit text field, never steal keys
        if NowPlayingManager.shared.isWebTextFieldFocused {
            return false
        }

        // If the mini-player's search field is active, never steal keys
        if let mainVC = StatusItemManager.shared?.mainViewController,
           mainVC.dynamicIslandPlayer.isSearchFieldActive {
            return false
        }

        // If an AppKit modal sheet is presented (e.g. Download sheet), don't intercept keys
        if window.attachedSheet != nil || NSApp.keyWindow?.attachedSheet != nil {
            return false
        }

        let isPlayerFullscreen = MainVideoWindowController.shared.isPlayerFullscreen

        // When in player fullscreen, the video takes over the entire display (no text inputs are visible).
        // Only guard against text field typing when NOT in player fullscreen mode.
        if !isPlayerFullscreen {
            // If the user is currently typing in an input field (like YouTube's search bar), do not steal keystrokes
            if VideoPlayerCoordinator.shared.isTypingInTextField {
                if event.keyCode == 53 { // Escape: reset typing focus
                    VideoPlayerCoordinator.shared.isTypingInTextField = false
                }
                return false
            }

            // If a native AppKit field editor is currently focused or marked text is active, do not steal keystrokes
            if let responder = NSApp.keyWindow?.firstResponder {
                if responder is NSTextView || responder is NSText || responder is NSTextField || responder is NSSearchField {
                    return false
                }
            }
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isCmd = flags.contains(.command)
        let isShift = flags.contains(.shift)
        let isCtrl = flags.contains(.control)

        // Command + Control shortcuts
        if isCmd && isCtrl {
            switch event.keyCode {
            case 3: // Ctrl + Cmd + F -> Toggle Window Full Screen
                MainVideoWindowController.shared.toggleWindowFullscreen()
                return true
            default:
                break
            }
        }

        // Command + Shift shortcuts
        if isCmd && isShift {
            switch event.keyCode {
            case 11: // Cmd + Shift + B -> Toggle Ad Blocker
                let newState = !AppSettings.shared.isAdBlockEnabled
                AppSettings.shared.isAdBlockEnabled = newState
                let text = newState ? "Ad Blocker: Enabled" : "Ad Blocker: Disabled"
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: text)
                MainVideoWindowController.shared.reconfigureAndReload()
                return true

            case 1: // Cmd + Shift + S -> Toggle SponsorBlock
                let newState = !AppSettings.shared.isSponsorBlockEnabled
                AppSettings.shared.isSponsorBlockEnabled = newState
                let text = newState ? "SponsorBlock: Enabled" : "SponsorBlock: Disabled"
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: text)
                MainVideoWindowController.shared.reconfigureAndReload()
                return true

            case 3: // Cmd + Shift + F -> Toggle Distraction-Free Focus Mode
                VideoPlayerCoordinator.shared.toggleDistractionFreeMode()
                return true

            case 8: // Cmd + Shift + C -> Copy Video Link with Timestamp
                VideoPlayerCoordinator.shared.copyVideoURL(includeTimestamp: true)
                return true

            default:
                break
            }
        }

        // Command shortcuts
        if isCmd {
            // The native browse screen and local video player handle their own controls without web video shortcuts
            if (MainVideoWindowController.shared.isNativeBrowseVisible || MainVideoWindowController.shared.isLocalPlayerVisible), [2, 8, 124, 123].contains(event.keyCode) {
                return false
            }
            switch event.keyCode {
            case 2: // Cmd + D -> Download Video / Audio
                MainVideoWindowController.shared.presentDownloadSheet()
                return true

            case 8: // Cmd + C -> Copy Clean Video Link (when not copying text in input field)
                VideoPlayerCoordinator.shared.copyVideoURL(includeTimestamp: false)
                return true

            case 124: // Cmd + Right Arrow -> Next Video
                VideoPlayerCoordinator.shared.nextVideo()
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Next Video")
                return true

            case 123: // Cmd + Left Arrow -> Previous Video
                VideoPlayerCoordinator.shared.previousVideo()
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Previous Video")
                return true

            case 15: // Cmd + R -> Reload
                MainVideoWindowController.shared.reload()
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Reloading...")
                return true

            case 37, 40: // Cmd + L or Cmd + K -> Focus Omnibar
                MainVideoWindowController.shared.focusSearch()
                return true

            case 33: // Cmd + [ -> Back
                MainVideoWindowController.shared.goBack()
                return true

            case 30: // Cmd + ] -> Forward
                MainVideoWindowController.shared.goForward()
                return true

            case 46: // Cmd + M -> Minimize Window
                MainVideoWindowController.shared.performMinimize()
                return true

            case 13: // Cmd + W -> Close Window and return to Mooziac
                MainVideoWindowController.shared.closeYouTubeAndReturnToMooziac()
                return true

            default:
                return false
            }
        }

        // Plain keys (Space, K, arrows...) would control a hidden web player on native browse or conflict with local player
        if MainVideoWindowController.shared.isNativeBrowseVisible || MainVideoWindowController.shared.isLocalPlayerVisible { return false }

        // Shift shortcuts (without Cmd)
        if isShift && !isCmd {
            switch event.keyCode {
            case 43: // Shift + , (<) -> Slower Playback Speed
                VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: -0.25)
                return true

            case 47: // Shift + . (>) -> Faster Playback Speed
                VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: 0.25)
                return true

            default:
                break
            }
        }

        // Dedicated single-key shortcuts (when not in search / text field)
        if !isCmd && !isShift && flags.intersection([.control, .option]).isEmpty {
            switch event.keyCode {
            case 49, 40: // Spacebar or K -> Toggle Play / Pause
                // Holding the key must not keep flipping playback
                if !event.isARepeat {
                    VideoPlayerCoordinator.shared.togglePlayPause()
                }
                return true

            case 38: // J -> Seek Backward 10 Seconds
                VideoPlayerCoordinator.shared.seekBy(seconds: -10)
                return true

            case 37: // L -> Seek Forward 10 Seconds
                VideoPlayerCoordinator.shared.seekBy(seconds: 10)
                return true

            case 123: // Left Arrow -> Seek Backward 5 Seconds
                VideoPlayerCoordinator.shared.seekBy(seconds: -5)
                return true

            case 124: // Right Arrow -> Seek Forward 5 Seconds
                VideoPlayerCoordinator.shared.seekBy(seconds: 5)
                return true

            case 126: // Up Arrow -> Volume Up 5%
                VideoPlayerCoordinator.shared.adjustVolume(by: 0.05)
                return true

            case 125: // Down Arrow -> Volume Down 5%
                VideoPlayerCoordinator.shared.adjustVolume(by: -0.05)
                return true

            case 46: // M -> Toggle Mute
                VideoPlayerCoordinator.shared.toggleMute()
                return true

            case 3: // F -> Toggle Fullscreen
                VideoPlayerCoordinator.shared.toggleFullscreen()
                return true

            case 17: // T -> Toggle Theater Mode
                VideoPlayerCoordinator.shared.toggleTheaterMode()
                return true

            case 33: // [ -> Slower Playback Speed (-0.25x)
                VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: -0.25)
                return true

            case 30: // ] -> Faster Playback Speed (+0.25x)
                VideoPlayerCoordinator.shared.adjustPlaybackSpeed(by: 0.25)
                return true

            case 8: // C -> Toggle Captions / Subtitles
                VideoPlayerCoordinator.shared.toggleSubtitles()
                return true

            case 53: // Escape -> Exit Fullscreen if active
                if MainVideoWindowController.shared.window?.styleMask.contains(.fullScreen) == true {
                    if MainVideoWindowController.shared.isPlayerFullscreen {
                        MainVideoWindowController.shared.handleBridgeFullscreenRequest(wantsFullscreen: false)
                    } else {
                        MainVideoWindowController.shared.toggleWindowFullscreen()
                    }
                    return true
                }
                return false

            default:
                break
            }
        }

        return false
    }
}
