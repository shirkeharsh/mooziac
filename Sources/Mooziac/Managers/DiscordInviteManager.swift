import AppKit
import Foundation

/// Fetches the live Discord invite link from GitHub README.md (with built-in fallback)
/// and presents the one-time first-launch Discord community prompt.
public final class DiscordInviteManager {
    public static let shared = DiscordInviteManager()

    private let readmeRawURL = URL(string: "https://raw.githubusercontent.com/shirkeharsh/mooziac/main/README.md")!
    private let fallbackURL = URL(string: "https://discord.gg/hUYKMwc6pr")!
    private let keyHasShownPopup = "YTM_discord_hasShownFirstLaunchPopup"
    private var cachedURL: URL?

    private init() {}

    public func fetchInviteURL(completion: @escaping (URL) -> Void) {
        if let cached = cachedURL {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        var request = URLRequest(url: readmeRawURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5.0)
        request.setValue("Mooziac-macOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self = self else { return }
            let resolved = Self.extractDiscordURL(from: data) ?? self.fallbackURL
            self.cachedURL = resolved
            DispatchQueue.main.async {
                completion(resolved)
            }
        }.resume()
    }

    public func openDiscordInvite() {
        fetchInviteURL { url in
            NSWorkspace.shared.open(url)
        }
    }

    public func presentFirstLaunchPopupIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: keyHasShownPopup) else { return }
        UserDefaults.standard.set(true, forKey: keyHasShownPopup)
        DiscordPromptWindowController.shared.showPrompt()
    }

    private static func extractDiscordURL(from data: Data?) -> URL? {
        guard let data = data,
              let text = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #"https://(?:discord\.gg|discord\.com/invite)/[A-Za-z0-9_-]+"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else {
            return nil
        }
        return URL(string: String(text[range]))
    }
}

/// Sleek one-time first-launch Discord invite window matching Mooziac's frosted HUD aesthetic.
public final class DiscordPromptWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = DiscordPromptWindowController()

    private let windowWidth: CGFloat = 340
    private let windowHeight: CGFloat = 250

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 250),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Join Mooziac Discord"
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
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let badgeView = NSView()
        badgeView.wantsLayer = true
        badgeView.layer?.backgroundColor = NSColor(srgbRed: 0.345, green: 0.396, blue: 0.949, alpha: 0.22).cgColor
        badgeView.layer?.cornerRadius = 16
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            badgeView.widthAnchor.constraint(equalToConstant: 48),
            badgeView.heightAnchor.constraint(equalToConstant: 48)
        ])

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: "Discord")
        icon.contentTintColor = NSColor(srgbRed: 0.345, green: 0.396, blue: 0.949, alpha: 1.0)
        icon.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24)
        ])

        let titleLabel = NSTextField(labelWithString: "Join the Mooziac Discord")
        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center

        let descLabel = NSTextField(wrappingLabelWithString: "Get release alerts, share feedback, and hang out with other Mooziac listeners.")
        descLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        descLabel.textColor = .secondaryLabelColor
        descLabel.alignment = .center
        descLabel.maximumNumberOfLines = 3
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        descLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true

        let joinButton = NSButton(title: "Join Discord Server", target: self, action: #selector(handleJoinTapped))
        joinButton.bezelStyle = .rounded
        joinButton.wantsLayer = true
        joinButton.isBordered = false
        joinButton.layer?.backgroundColor = NSColor(srgbRed: 0.345, green: 0.396, blue: 0.949, alpha: 1.0).cgColor
        joinButton.layer?.cornerRadius = 10
        joinButton.contentTintColor = .white
        joinButton.attributedTitle = NSAttributedString(
            string: "Join Discord Server",
            attributes: [
                .foregroundColor: NSColor.white,
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
            ]
        )
        joinButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            joinButton.widthAnchor.constraint(equalToConstant: 220),
            joinButton.heightAnchor.constraint(equalToConstant: 34)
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

        stack.addArrangedSubview(badgeView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(descLabel)
        stack.addArrangedSubview(joinButton)
        stack.addArrangedSubview(laterButton)

        visualEffect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: visualEffect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: visualEffect.centerYAnchor)
        ])

        window.contentView = visualEffect
    }

    public func showPrompt() {
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
    }

    @objc private func handleJoinTapped() {
        DiscordInviteManager.shared.openDiscordInvite()
        close()
    }

    @objc private func handleDismissTapped() {
        close()
    }
}
