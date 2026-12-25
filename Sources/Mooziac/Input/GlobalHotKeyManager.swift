import AppKit
import Carbon
import ApplicationServices

public enum HotKeyAction: String, CaseIterable, Codable {
    case playPause
    case nextTrack
    case previousTrack
    case likeTrack

    public var carbonId: UInt32 {
        switch self {
        case .playPause: return 1
        case .nextTrack: return 2
        case .previousTrack: return 3
        case .likeTrack: return 4
        }
    }

    public init?(carbonId: UInt32) {
        switch carbonId {
        case 1: self = .playPause
        case 2: self = .nextTrack
        case 3: self = .previousTrack
        case 4: self = .likeTrack
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next Track"
        case .previousTrack: return "Previous Track"
        case .likeTrack: return "Like Track"
        }
    }

    public var defaultBinding: HotKeyBinding {
        // Default strictly to Control + Option so standard macOS text-editing
        // shortcuts (like Cmd + Shift + Left/Right Arrow) are never intercepted.
        let safeMods = UInt32(controlKey | optionKey)
        switch self {
        case .playPause:
            return HotKeyBinding(keyCode: 49, modifiers: safeMods, isEnabled: true)  // ⌃⌥ Space
        case .nextTrack:
            return HotKeyBinding(keyCode: 124, modifiers: safeMods, isEnabled: true) // ⌃⌥ →
        case .previousTrack:
            return HotKeyBinding(keyCode: 123, modifiers: safeMods, isEnabled: true) // ⌃⌥ ←
        case .likeTrack:
            return HotKeyBinding(keyCode: 37, modifiers: safeMods, isEnabled: true)  // ⌃⌥ L
        }
    }
}

public struct HotKeyBinding: Codable, Equatable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // Carbon modifier mask: controlKey, optionKey, shiftKey, cmdKey
    public var isEnabled: Bool

    public init(keyCode: UInt32, modifiers: UInt32, isEnabled: Bool = true) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isEnabled = isEnabled
    }

    public var displayString: String {
        guard isEnabled else { return "Disabled" }
        var parts = ""
        if (modifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        let key = Self.keyName(for: keyCode)
        return parts.isEmpty ? key : "\(parts) \(key)"
    }

    public var conflictWarning: String? {
        guard isEnabled else { return nil }
        let hasCmd = (modifiers & UInt32(cmdKey)) != 0
        let hasShift = (modifiers & UInt32(shiftKey)) != 0
        let hasCtrl = (modifiers & UInt32(controlKey)) != 0
        let hasOpt = (modifiers & UInt32(optionKey)) != 0

        if hasCmd && hasShift && !hasCtrl && !hasOpt {
            if [123, 124, 125, 126].contains(keyCode) {
                return "Conflicts with macOS text selection"
            }
            if keyCode == 49 {
                return "May conflict with launchers / input switching"
            }
            if keyCode == 37 {
                return "May conflict with browsers / editors"
            }
        }
        if hasCmd && !hasShift && !hasCtrl && !hasOpt {
            if [0, 6, 7, 8, 9, 12, 13, 48, 49, 123, 124, 125, 126].contains(keyCode) {
                return "Conflicts with a standard macOS shortcut"
            }
        }
        return nil
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let clean = flags.intersection(.deviceIndependentFlagsMask)
        var out: UInt32 = 0
        if clean.contains(.control) { out |= UInt32(controlKey) }
        if clean.contains(.option) { out |= UInt32(optionKey) }
        if clean.contains(.shift) { out |= UInt32(shiftKey) }
        if clean.contains(.command) { out |= UInt32(cmdKey) }
        return out
    }

    public static func keyName(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
            26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
            34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
            43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space",
            50: "`", 51: "Delete", 53: "Esc",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
            103: "F11", 105: "F13", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
            118: "F4", 119: "End", 120: "F2", 121: "PgDn", 122: "F1",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        return map[keyCode] ?? "Key \(keyCode)"
    }
}

public final class GlobalHotKeyManager {
    public static let shared = GlobalHotKeyManager()

    public static let didChangeStateNotification = Notification.Name("GlobalHotKeyManagerDidChangeState")

    private let enabledKey = "YTM_globalShortcutsEnabled"
    private let bindingsKey = "YTM_customHotKeysV1"
    private let signature = OSType(0x4D4F4F5A) // 'MOOZ'

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandler: EventHandlerRef?
    private var isSuspendedForRecording = false
    private var bindings: [HotKeyAction: HotKeyBinding] = [:]

    public var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            guard isEnabled != newValue else { return }
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            reloadHotKeys()
            NotificationCenter.default.post(name: GlobalHotKeyManager.didChangeStateNotification, object: nil)
        }
    }

    private init() {
        loadBindings()
    }

    private func loadBindings() {
        var loaded: [HotKeyAction: HotKeyBinding] = [:]
        if let data = UserDefaults.standard.data(forKey: bindingsKey),
           let decoded = try? JSONDecoder().decode([String: HotKeyBinding].self, from: data) {
            for action in HotKeyAction.allCases {
                if let b = decoded[action.rawValue] {
                    loaded[action] = b
                }
            }
        }
        for action in HotKeyAction.allCases where loaded[action] == nil {
            loaded[action] = action.defaultBinding
        }
        bindings = loaded
    }

    private func saveBindings() {
        var raw: [String: HotKeyBinding] = [:]
        for (action, binding) in bindings {
            raw[action.rawValue] = binding
        }
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: bindingsKey)
        }
    }

    public func binding(for action: HotKeyAction) -> HotKeyBinding {
        bindings[action] ?? action.defaultBinding
    }

    public func setBinding(_ binding: HotKeyBinding, for action: HotKeyAction) {
        bindings[action] = binding
        saveBindings()
        reloadHotKeys()
        NotificationCenter.default.post(name: GlobalHotKeyManager.didChangeStateNotification, object: nil)
    }

    public func setActionEnabled(_ enabled: Bool, for action: HotKeyAction) {
        var b = binding(for: action)
        b.isEnabled = enabled
        setBinding(b, for: action)
    }

    public func resetBinding(for action: HotKeyAction) {
        setBinding(action.defaultBinding, for: action)
    }

    public func resetToDefaults() {
        var fresh: [HotKeyAction: HotKeyBinding] = [:]
        for action in HotKeyAction.allCases {
            fresh[action] = action.defaultBinding
        }
        bindings = fresh
        saveBindings()
        reloadHotKeys()
        NotificationCenter.default.post(name: GlobalHotKeyManager.didChangeStateNotification, object: nil)
    }

    public func suspendForRecording(_ suspend: Bool) {
        guard isSuspendedForRecording != suspend else { return }
        isSuspendedForRecording = suspend
        if suspend {
            unregisterHotKeyRefs()
        } else {
            reloadHotKeys()
        }
    }

    public func startMonitoring() {
        reloadHotKeys()
    }

    public func stopMonitoring() {
        unregisterHotKeyRefs()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }

    private func reloadHotKeys() {
        unregisterHotKeyRefs()
        guard isEnabled, !isSuspendedForRecording else { return }
        ensureCarbonHandlerInstalled()

        for action in HotKeyAction.allCases {
            let b = binding(for: action)
            guard b.isEnabled else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: signature, id: action.carbonId)
            let status = RegisterEventHotKey(b.keyCode, b.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref {
                hotKeyRefs.append(ref)
            } else {
                Log.general.debug("Failed to register hotkey \(action.rawValue) (\(b.displayString)): OSStatus \(status)")
            }
        }
        Log.general.debug("Global shortcuts registered via native Carbon events (\(self.hotKeyRefs.count) active)")
    }

    private func unregisterHotKeyRefs() {
        for ref in hotKeyRefs {
            if let ref = ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
    }

    private func ensureCarbonHandlerInstalled() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            guard let event = event else { return noErr }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamName(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr, hotKeyID.signature == OSType(0x4D4F4F5A) else { return noErr }
            guard let action = HotKeyAction(carbonId: hotKeyID.id) else { return noErr }

            DispatchQueue.main.async {
                GlobalHotKeyManager.shared.perform(action)
            }
            return noErr
        }, 1, &eventType, nil, &eventHandler)
    }

    private func perform(_ action: HotKeyAction) {
        if GestureMappingManager.shared.isYouTubeMode {
            switch action {
            case .playPause:
                VideoPlayerCoordinator.shared.togglePlayPause()
            case .nextTrack:
                VideoPlayerCoordinator.shared.seekBy(seconds: 10)
            case .previousTrack:
                VideoPlayerCoordinator.shared.seekBy(seconds: -10)
            case .likeTrack:
                break
            }
            return
        }

        switch action {
        case .playPause:
            NowPlayingManager.shared.togglePlayPause()
        case .nextTrack:
            NowPlayingManager.shared.nextTrack()
        case .previousTrack:
            NowPlayingManager.shared.previousTrack()
        case .likeTrack:
            NowPlayingManager.shared.toggleLike()
        }
    }
}
