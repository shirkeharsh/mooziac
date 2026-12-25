import AppKit

/// Native dark standalone window opened from Right-click menu bar -> Remote Control (Connect)…
/// Keeps DynamicIslandPlayerView untouched.
public final class MooziacConnectWindowController: NSWindowController {
    public static let shared = MooziacConnectWindowController()

    private let enableCheckbox = NSButton(checkboxWithTitle: "Enable Remote Control", target: nil, action: nil)
    private let pinLabel = NSTextField(labelWithString: "------")
    private let endpointLabel = NSTextField(labelWithString: "Server is stopped")
    private let clientsLabel = NSTextField(labelWithString: "No phones connected")
    private var lastConnectedCount = 0

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 290),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Mooziac Connect"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.07, blue: 0.11, alpha: 0.98)
        win.isReleasedWhenClosed = false
        win.level = .floating
        super.init(window: win)
        buildUI(in: win)

        MooziacConnectServer.shared.onStatusChanged = { [weak self] in
            self?.refresh()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func showWindow() {
        refresh()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildUI(in win: NSWindow) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Remote Control (Connect)")
        title.font = .systemFont(ofSize: 18, weight: .bold)
        title.textColor = .white

        let sub = NSTextField(wrappingLabelWithString: "Control this Mac from Mooziac on Android over local Wi-Fi (AES-256-GCM encrypted).")
        sub.font = .systemFont(ofSize: 12)
        sub.textColor = NSColor(white: 1, alpha: 0.72)

        enableCheckbox.target = self
        enableCheckbox.action = #selector(toggleEnabled)
        enableCheckbox.font = .systemFont(ofSize: 13, weight: .semibold)

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        card.layer?.cornerRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false

        let pinCap = NSTextField(labelWithString: "PAIRING PIN")
        pinCap.font = .systemFont(ofSize: 10, weight: .bold)
        pinCap.textColor = NSColor(white: 1, alpha: 0.55)

        pinLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        pinLabel.textColor = .white

        endpointLabel.font = .systemFont(ofSize: 11.5)
        endpointLabel.textColor = NSColor(white: 1, alpha: 0.75)

        let cardStack = NSStackView(views: [pinCap, pinLabel, endpointLabel])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 4
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            card.widthAnchor.constraint(equalToConstant: 316)
        ])

        clientsLabel.font = .systemFont(ofSize: 12)
        clientsLabel.textColor = NSColor(white: 1, alpha: 0.8)

        let regenBtn = NSButton(title: "New PIN", target: self, action: #selector(regenPin))
        regenBtn.bezelStyle = .rounded

        let closeBtn = NSButton(title: "Close", target: self, action: #selector(closeSelf))
        closeBtn.bezelStyle = .rounded

        let btnRow = NSStackView(views: [regenBtn, closeBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 10

        [title, sub, enableCheckbox, card, clientsLabel, btnRow].forEach { stack.addArrangedSubview($0) }

        guard let content = win.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 34),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22)
        ])
    }

    @objc private func toggleEnabled() {
        MooziacConnectServer.shared.setEnabled(enableCheckbox.state == .on)
    }

    @objc private func regenPin() {
        MooziacConnectServer.shared.regeneratePin()
    }

    @objc private func closeSelf() {
        window?.close()
    }

    private func refresh() {
        let srv = MooziacConnectServer.shared
        enableCheckbox.state = srv.isRunning ? .on : .off
        pinLabel.stringValue = srv.pin
        endpointLabel.stringValue = srv.isRunning
            ? "\(srv.localIPAddress()):\(MooziacConnectServer.controlPort) · \(srv.deviceName)"
            : "Server is stopped"
        clientsLabel.stringValue = srv.connectedCount == 0
            ? "No phones connected"
            : "\(srv.connectedCount) phone(s) connected"
        if srv.connectedCount > lastConnectedCount, window?.isVisible == true {
            window?.close()
        }
        lastConnectedCount = srv.connectedCount
    }
}
