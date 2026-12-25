import AppKit
import Foundation

/// One-time post-update Merry Christmas prompt wishing listeners well and offering
/// an optional "Send a Gift" link (separate from the updater so updated users see it).
public final class ChristmasGiftPrompt {
    public static let shared = ChristmasGiftPrompt()

    private let keyHasShown = "Mooziac_shownChristmasGift_1_3_3"
    private init() {}

    public func presentIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: keyHasShown) else { return }
        UserDefaults.standard.set(true, forKey: keyHasShown)
        ChristmasGiftWindowController.shared.showPrompt()
    }
}

public final class ChristmasGiftWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = ChristmasGiftWindowController()

    private let windowWidth: CGFloat = 350
    private let windowHeight: CGFloat = 278

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 350, height: 278),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Merry Christmas from Mooziac"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.level = .floating
        window.center()

        super.init(window: window)
        window.delegate = self
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let window = window else { return }

        let visualEffect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 22
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 1.0
        visualEffect.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.image = Self.makeFestiveIcon(size: 52)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52)
        ])

        let titleLabel = NSTextField(labelWithString: "Merry Christmas!")
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center

        let descLabel = NSTextField(wrappingLabelWithString: "Thanks for updating to Mooziac \(UpdateManager.shared.currentVersion)! Wishing you a cozy holiday full of great music. If you enjoy Mooziac, feel free to send a holiday gift.")
        descLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        descLabel.textColor = .secondaryLabelColor
        descLabel.alignment = .center
        descLabel.maximumNumberOfLines = 4
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        descLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 292).isActive = true

        let giftButton = NSButton(title: "Send a Gift", target: self, action: #selector(handleGiftTapped))
        giftButton.bezelStyle = .rounded
        giftButton.wantsLayer = true
        giftButton.isBordered = false
        giftButton.layer?.backgroundColor = NSColor(srgbRed: 0.90, green: 0.22, blue: 0.27, alpha: 1.0).cgColor
        giftButton.layer?.cornerRadius = 10
        giftButton.attributedTitle = NSAttributedString(
            string: "Send a Gift",
            attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
            ]
        )
        giftButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            giftButton.widthAnchor.constraint(equalToConstant: 220),
            giftButton.heightAnchor.constraint(equalToConstant: 34)
        ])

        let laterButton = NSButton(title: "Maybe Later", target: self, action: #selector(handleDismissTapped))
        laterButton.bezelStyle = .inline
        laterButton.isBordered = false
        laterButton.attributedTitle = NSAttributedString(
            string: "Maybe Later",
            attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .medium)
            ]
        )

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(descLabel)
        stack.addArrangedSubview(giftButton)
        stack.addArrangedSubview(laterButton)

        visualEffect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: visualEffect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: visualEffect.centerYAnchor, constant: 4),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: visualEffect.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: visualEffect.trailingAnchor, constant: -22)
        ])

        window.contentView = visualEffect
    }

    private static func makeFestiveIcon(size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let appIcon = NSApp.applicationIconImage ?? Bundle.main.image(forResource: "MenuBarIcon")
            appIcon?.draw(in: NSRect(x: 4, y: 2, width: size - 12, height: size - 12))
            StatusItemManager.drawMiniSantaCap(origin: NSPoint(x: size * 0.42, y: size * 0.62), scale: size / 18.0 * 0.55)
            return true
        }
        img.isTemplate = false
        return img
    }

    public func showPrompt() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func handleGiftTapped() {
        if let url = URL(string: "https://buymeacoffee.com/shirkeharsh") {
            NSWorkspace.shared.open(url)
        }
        close()
    }

    @objc private func handleDismissTapped() {
        close()
    }
}
