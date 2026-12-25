import AppKit
import Carbon

/// Native macOS window for customizing Mooziac global keyboard shortcuts.
/// Opened exclusively from the menu bar right-click menu so the Dynamic Island player stays minimal.
public final class KeyboardShortcutsWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = KeyboardShortcutsWindowController()

    private let masterSwitch = NSSwitch()
    private let rowsStack = NSStackView()
    private var recordingAction: HotKeyAction?
    private var keyMonitor: Any?
    private var stateObserver: NSObjectProtocol?

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 390),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Keyboard Shortcuts"
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
        win.center()
        super.init(window: win)
        win.delegate = self
        buildUI()
        stateObserver = NotificationCenter.default.addObserver(
            forName: GlobalHotKeyManager.didChangeStateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshUI()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopRecording()
        if let obs = stateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    public func showWindow() {
        refreshUI()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        stopRecording()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])

        // Title + Subtitle
        let titleLbl = NSTextField(labelWithString: "Global Keyboard Shortcuts")
        titleLbl.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        titleLbl.textColor = .white

        let subLbl = NSTextField(wrappingLabelWithString: "Control playback from any app. Defaults use ⌃⌥ (Control + Option) so macOS text selection (⌘⇧ ←/→) is never interrupted.")
        subLbl.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        subLbl.textColor = NSColor.white.withAlphaComponent(0.65)

        // Master Toggle Card
        let masterCard = makeCard()
        let masterTitle = NSTextField(labelWithString: "Enable Global Hotkeys")
        masterTitle.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        masterTitle.textColor = .white
        let masterDesc = NSTextField(labelWithString: "Turn all system-wide shortcuts on or off")
        masterDesc.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        masterDesc.textColor = NSColor.white.withAlphaComponent(0.6)

        let masterText = NSStackView(views: [masterTitle, masterDesc])
        masterText.orientation = .vertical
        masterText.alignment = .leading
        masterText.spacing = 2

        masterSwitch.target = self
        masterSwitch.action = #selector(toggleMaster(_:))

        let masterRow = NSStackView(views: [masterText, NSView(), masterSwitch])
        masterRow.orientation = .horizontal
        masterRow.alignment = .centerY
        masterRow.translatesAutoresizingMaskIntoConstraints = false
        masterCard.addSubview(masterRow)
        NSLayoutConstraint.activate([
            masterCard.heightAnchor.constraint(equalToConstant: 56),
            masterRow.leadingAnchor.constraint(equalTo: masterCard.leadingAnchor, constant: 14),
            masterRow.trailingAnchor.constraint(equalTo: masterCard.trailingAnchor, constant: -14),
            masterRow.centerYAnchor.constraint(equalTo: masterCard.centerYAnchor)
        ])

        // Action Rows
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 8
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        // Footer
        let hintLbl = NSTextField(labelWithString: "Click any key badge to record · Press Esc to cancel")
        hintLbl.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        hintLbl.textColor = NSColor.white.withAlphaComponent(0.5)

        let resetBtn = NSButton(title: "Reset Defaults", target: self, action: #selector(handleResetAll))
        resetBtn.bezelStyle = .rounded

        let footer = NSStackView(views: [hintLbl, NSView(), resetBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        root.addArrangedSubview(titleLbl)
        root.addArrangedSubview(subLbl)
        root.addArrangedSubview(masterCard)
        root.addArrangedSubview(rowsStack)
        root.addArrangedSubview(NSView())
        root.addArrangedSubview(footer)

        masterCard.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        rowsStack.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeCard() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.cornerRadius = 10
        v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.1).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }

    private func refreshUI() {
        let masterOn = GlobalHotKeyManager.shared.isEnabled
        masterSwitch.state = masterOn ? .on : .off

        rowsStack.arrangedSubviews.forEach {
            rowsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        rowsStack.alphaValue = masterOn ? 1.0 : 0.55

        for action in HotKeyAction.allCases {
            let binding = GlobalHotKeyManager.shared.binding(for: action)
            let isRec = (recordingAction == action)
            let card = makeCard()

            let titleLbl = NSTextField(labelWithString: action.title)
            titleLbl.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            titleLbl.textColor = .white

            let subLbl = NSTextField(labelWithString: "")
            subLbl.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            if isRec {
                subLbl.stringValue = "Listening for keys… (Esc cancels)"
                subLbl.textColor = NSColor.systemCyan
            } else if !binding.isEnabled {
                subLbl.stringValue = "Disabled individually"
                subLbl.textColor = NSColor.white.withAlphaComponent(0.45)
            } else if let warning = binding.conflictWarning {
                subLbl.stringValue = "⚠ \(warning)"
                subLbl.textColor = NSColor.systemOrange
            } else {
                let def = action.defaultBinding
                subLbl.stringValue = (binding.keyCode == def.keyCode && binding.modifiers == def.modifiers)
                    ? "Default shortcut" : "Custom shortcut"
                subLbl.textColor = NSColor.white.withAlphaComponent(0.55)
            }

            let textStack = NSStackView(views: [titleLbl, subLbl])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1

            let recordBtn = NSButton(title: isRec ? "Press Keys…" : (binding.isEnabled ? binding.displayString : "Off"),
                                     target: self, action: #selector(handleRecordTapped(_:)))
            recordBtn.tag = Int(action.carbonId)
            recordBtn.bezelStyle = .inline
            recordBtn.isBordered = false
            recordBtn.wantsLayer = true
            recordBtn.layer?.cornerRadius = 6
            recordBtn.layer?.borderWidth = 1
            recordBtn.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
            if isRec {
                recordBtn.contentTintColor = .systemCyan
                recordBtn.layer?.borderColor = NSColor.systemCyan.cgColor
                recordBtn.layer?.backgroundColor = NSColor.systemCyan.withAlphaComponent(0.16).cgColor
            } else if binding.conflictWarning != nil && binding.isEnabled {
                recordBtn.contentTintColor = .white
                recordBtn.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.8).cgColor
                recordBtn.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.16).cgColor
            } else {
                recordBtn.contentTintColor = binding.isEnabled ? .white : NSColor.white.withAlphaComponent(0.45)
                recordBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
                recordBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(binding.isEnabled ? 0.09 : 0.02).cgColor
            }
            recordBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
            recordBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true

            let toggle = NSSwitch()
            toggle.tag = Int(action.carbonId)
            toggle.state = binding.isEnabled ? .on : .off
            toggle.target = self
            toggle.action = #selector(handleActionToggle(_:))
            toggle.controlSize = .small

            let row = NSStackView(views: [textStack, NSView(), recordBtn, toggle])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)

            NSLayoutConstraint.activate([
                card.heightAnchor.constraint(equalToConstant: 50),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
                row.centerYAnchor.constraint(equalTo: card.centerYAnchor)
            ])

            rowsStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
    }

    @objc private func toggleMaster(_ sender: NSSwitch) {
        stopRecording()
        GlobalHotKeyManager.shared.isEnabled = (sender.state == .on)
    }

    @objc private func handleActionToggle(_ sender: NSSwitch) {
        guard let action = HotKeyAction(carbonId: UInt32(sender.tag)) else { return }
        stopRecording()
        GlobalHotKeyManager.shared.setActionEnabled(sender.state == .on, for: action)
    }

    @objc private func handleRecordTapped(_ sender: NSButton) {
        guard let action = HotKeyAction(carbonId: UInt32(sender.tag)) else { return }
        if recordingAction == action {
            stopRecording()
            return
        }
        stopRecording()
        recordingAction = action
        GlobalHotKeyManager.shared.suspendForRecording(true)
        refreshUI()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let active = self.recordingAction else { return event }
            if event.keyCode == 53 { // Escape cancels
                self.stopRecording()
                return nil
            }
            let carbonMods = HotKeyBinding.carbonModifiers(from: event.modifierFlags)
            let hasPrimary = (carbonMods & UInt32(controlKey | optionKey | cmdKey)) != 0
            guard hasPrimary else {
                NSSound.beep()
                return nil
            }
            let updated = HotKeyBinding(keyCode: UInt32(event.keyCode), modifiers: carbonMods, isEnabled: true)
            self.stopRecording()
            GlobalHotKeyManager.shared.setBinding(updated, for: active)
            return nil
        }
    }

    private func stopRecording() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if recordingAction != nil {
            recordingAction = nil
            GlobalHotKeyManager.shared.suspendForRecording(false)
            refreshUI()
        }
    }

    @objc private func handleResetAll() {
        stopRecording()
        GlobalHotKeyManager.shared.resetToDefaults()
    }
}
