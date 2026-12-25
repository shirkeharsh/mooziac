import AppKit

/// Standalone dark Chromecast picker window opened from Right-click menu bar -> Cast to Device…
public final class MooziacCastWindowController: NSWindowController {
    public static let shared = MooziacCastWindowController()
    private let statusLabel = NSTextField(labelWithString: "Searching for Chromecast devices…")
    private let devicesStack = NSStackView()
    private let toggleBtn = NSButton(title: "Play / Pause", target: nil, action: nil)
    private let stopBtn = NSButton(title: "Disconnect", target: nil, action: nil)

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 280),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Cast to Device"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.07, blue: 0.11, alpha: 0.98)
        win.isReleasedWhenClosed = false
        win.level = .floating
        super.init(window: win)
        buildUI(in: win)
        MooziacCastClient.shared.onChanged = { [weak self] in self?.refresh() }
    }

    required init?(coder: NSCoder) { fatalError() }

    public func showWindow() {
        MooziacCastClient.shared.startDiscovery()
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

        let title = NSTextField(labelWithString: "Cast to Device")
        title.font = .systemFont(ofSize: 18, weight: .bold)
        title.textColor = .white

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = NSColor(white: 1, alpha: 0.72)

        devicesStack.orientation = .vertical
        devicesStack.alignment = .leading
        devicesStack.spacing = 6

        toggleBtn.target = self
        toggleBtn.action = #selector(toggleCast)
        stopBtn.target = self
        stopBtn.action = #selector(stopCast)

        let btnRow = NSStackView(views: [toggleBtn, stopBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 10

        [title, statusLabel, devicesStack, btnRow].forEach { stack.addArrangedSubview($0) }
        guard let cv = win.contentView else { return }
        cv.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 34),
            stack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -22)
        ])
    }

    private func refresh() {
        let client = MooziacCastClient.shared
        if let dev = client.connectedDevice {
            statusLabel.stringValue = "Connected to \(dev.name) · \(client.statusText)"
            toggleBtn.isHidden = false
            stopBtn.isHidden = false
        } else {
            statusLabel.stringValue = client.devices.isEmpty
                ? "Searching for Chromecast devices on Wi-Fi…"
                : "Select a device to cast:"
            toggleBtn.isHidden = true
            stopBtn.isHidden = true
        }
        devicesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (idx, dev) in client.devices.enumerated() {
            let b = NSButton(title: dev.name, target: self, action: #selector(pickDevice(_:)))
            b.tag = idx
            b.bezelStyle = .rounded
            devicesStack.addArrangedSubview(b)
        }
    }

    @objc private func pickDevice(_ sender: NSButton) {
        let list = MooziacCastClient.shared.devices
        guard sender.tag >= 0 && sender.tag < list.count else { return }
        let dev = list[sender.tag]
        let st = NowPlayingManager.shared.currentState
        let mediaURL = st.artworkUrl // fallback placeholder; desktop uses direct LAN proxy when wired
        MooziacCastClient.shared.cast(
            device: dev,
            mediaURL: mediaURL,
            mimeType: "audio/mp4",
            title: st.title,
            artist: st.artist,
            artworkURL: st.artworkUrl
        )
    }

    @objc private func toggleCast() {
        MooziacCastClient.shared.togglePlayPause()
    }

    @objc private func stopCast() {
        MooziacCastClient.shared.disconnect()
    }
}
