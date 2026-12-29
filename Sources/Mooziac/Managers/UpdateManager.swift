import AppKit
import Foundation

public final class UpdateManager: NSObject, URLSessionDownloadDelegate {
    public static let shared = UpdateManager()

    /// Public GitHub repository for release updates
    public var repositoryOwner: String = "shirkeharsh"
    public var repositoryName: String = "mooziac"

    private let lastCheckKey = "Mooziac_lastUpdateCheckTimestamp"
    private var isChecking = false

    private var activeDownloadTask: URLSessionDownloadTask?
    private var progressWindow: NSWindow?
    private var progressIndicator: NSProgressIndicator?
    private var statusLabel: NSTextField?
    private var percentLabel: NSTextField?
    private var pendingNewVersion: String = ""
    private var pendingFallbackURL: URL?
    private var pendingWebURL: URL?
    private var updatePromptWindowController: UpdatePromptWindowController?

    public override init() {
        super.init()
    }

    public var currentVersion: String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.7"
    }

    private var releasesAPIURL: URL? {
        return URL(string: "https://api.github.com/repos/\(repositoryOwner)/\(repositoryName)/releases?per_page=10")
    }

    /// Check for updates from GitHub Releases (runs on every app launch and user request)
    /// - Parameter userInitiated: If true, shows alerts even if already up to date or on network failure.
    public func checkForUpdates(userInitiated: Bool = false) {
        guard !isChecking else { return }

        guard let url = releasesAPIURL else { return }

        isChecking = true
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10.0)
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        request.setValue("Mooziac-Updater/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            defer { self.isChecking = false }

            if let error = error {
                if userInitiated {
                    DispatchQueue.main.async {
                        self.showAlert(
                            title: "Update Check Failed",
                            message: "Unable to check for updates: \(error.localizedDescription)\n\nPlease check your internet connection.",
                            style: .warning
                        )
                    }
                }
                return
            }

            guard let data = data else {
                if userInitiated {
                    DispatchQueue.main.async {
                        self.showAlert(
                            title: "Update Check Failed",
                            message: "No response data received from GitHub.",
                            style: .warning
                        )
                    }
                }
                return
            }

            do {
                let rawObj = try JSONSerialization.jsonObject(with: data)
                let selected: [String: Any]?
                if let list = rawObj as? [[String: Any]] {
                    selected = list.first { rel in
                        if (rel["draft"] as? Bool) == true || (rel["prerelease"] as? Bool) == true { return false }
                        let tag = ((rel["tag_name"] as? String) ?? "").lowercased()
                        if tag.hasPrefix("win-") || tag.hasPrefix("android-") { return false }
                        let assets = (rel["assets"] as? [[String: Any]]) ?? []
                        return assets.contains { a in
                            let n = ((a["name"] as? String) ?? "").lowercased()
                            return n == "mooziac.zip" || n.hasSuffix(".dmg")
                        }
                    }
                    if selected == nil {
                        if userInitiated {
                            DispatchQueue.main.async {
                                self.showAlert(
                                    title: "You're up to date!",
                                    message: "Mooziac \(self.currentVersion) is currently the newest version available.",
                                    style: .informational
                                )
                            }
                        }
                        return
                    }
                } else {
                    selected = rawObj as? [String: Any]
                }
                guard let json = selected else {
                    throw NSError(domain: "UpdateError", code: -1, userInfo: [NSLocalizedDescriptionKey: "Malformed response payload"])
                }
                self.processReleasePayload(json: json, userInitiated: userInitiated)
            } catch {
                Log.general.error("Failed to parse GitHub update release payload: \(error.localizedDescription)")
                if userInitiated {
                    DispatchQueue.main.async {
                        self.showAlert(
                            title: "Update Check Failed",
                            message: "Received an invalid response from GitHub.",
                            style: .warning
                        )
                    }
                }
            }
        }
        task.resume()
    }

    private func processReleasePayload(json: [String: Any], userInitiated: Bool) {
        // Check if error message returned
        if let message = json["message"] as? String, message.lowercased().contains("not found") {
            if userInitiated {
                DispatchQueue.main.async {
                    self.showAlert(
                        title: "You're up to date!",
                        message: "Mooziac \(self.currentVersion) is currently the newest version available.",
                        style: .informational
                    )
                }
            }
            return
        }

        // Support both GitHub tag_name and Cloudflare version/tag_name
        guard let tagName = (json["tag_name"] as? String) ?? (json["version"] as? String) else {
            if userInitiated {
                DispatchQueue.main.async {
                    self.showAlert(
                        title: "You're up to date!",
                        message: "Mooziac \(self.currentVersion) is currently the newest version available.",
                        style: .informational
                    )
                }
            }
            return
        }

        let releaseNotes = (json["body"] as? String) ?? (json["release_notes"] as? String) ?? (json["releaseNotes"] as? String) ?? "No release notes provided."
        let releasePageURL = (json["html_url"] as? String).flatMap { URL(string: $0) } ?? URL(string: "https://github.com/\(repositoryOwner)/\(repositoryName)/releases/latest")

        // Find direct ZIP and DMG download URLs
        var zipDownloadURL: URL? = (json["zip_url"] as? String).flatMap { URL(string: $0) }
        var dmgDownloadURL: URL? = (json["dmg_url"] as? String).flatMap { URL(string: $0) } ?? (json["downloadUrl"] as? String).flatMap { URL(string: $0) }

        if let assets = json["assets"] as? [[String: Any]] {
            for asset in assets {
                if let name = asset["name"] as? String,
                   let downloadStr = asset["browser_download_url"] as? String,
                   let assetURL = URL(string: downloadStr) {
                    if name.hasSuffix(".zip") {
                        zipDownloadURL = assetURL
                    } else if name.hasSuffix(".dmg") {
                        dmgDownloadURL = assetURL
                    }
                }
            }
        }

        let hasMacBinary = (zipDownloadURL != nil || dmgDownloadURL != nil)
        let isNewer = hasMacBinary && self.isVersion(tagName, newerThan: self.currentVersion)

        DispatchQueue.main.async {
            if isNewer {
                self.showUpdateAvailableAlert(
                    newVersion: tagName,
                    releaseNotes: releaseNotes,
                    zipURL: zipDownloadURL,
                    dmgURL: dmgDownloadURL ?? releasePageURL,
                    webURL: releasePageURL
                )
            } else if userInitiated {
                self.showAlert(
                    title: "You're up to date!",
                    message: "Mooziac \(self.currentVersion) is currently the newest version available.",
                    style: .informational
                )
            }
        }
    }

    /// Compare semantic versions (e.g. "mac-v1.3.2" or "v1.0.1" vs "1.0.0")
    public func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let normalize: (String) -> String = { raw in
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.lowercased().hasPrefix("mac-") { s = String(s.dropFirst(4)) }
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        }
        let cleanRemote = normalize(remote)
        let cleanLocal = normalize(local)

        let remoteParts = cleanRemote.split(separator: ".").compactMap { Int($0) }
        let localParts = cleanLocal.split(separator: ".").compactMap { Int($0) }

        let maxCount = max(remoteParts.count, localParts.count)
        for i in 0..<maxCount {
            let r = i < remoteParts.count ? remoteParts[i] : 0
            let l = i < localParts.count ? localParts[i] : 0
            if r > l { return true }
            if r < l { return false }
        }
        return false
    }

    private static func extractPlatformSection(_ raw: String, platform: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        let hasPlatformHeadings = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            return (t.hasPrefix("## ") || t.hasPrefix("### "))
                && (t.contains("macos") || t.contains("windows") || t.contains("android"))
        }
        guard hasPlatformHeadings else { return raw }

        var picked: [String] = []
        var inTarget = false
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            if t.hasPrefix("## ") || t.hasPrefix("### ") {
                if t.contains(platform) {
                    inTarget = true
                    continue
                } else if inTarget {
                    break
                }
            } else if inTarget {
                picked.append(line)
            }
        }
        return picked.isEmpty ? raw : picked.joined(separator: "\n")
    }

    private func formatCompactReleaseNotes(_ raw: String) -> String {
        let scoped = Self.extractPlatformSection(raw, platform: "macos")
        var filteredLines: [String] = []
        var skippingCreditsSection = false

        for rawLine in scoped.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.starts(with: "#") {
                let lower = line.lowercased()
                skippingCreditsSection = lower.contains("special thanks")
                    || lower.contains("contributors")
                    || lower.contains("full changelog")
                continue
            }
            if skippingCreditsSection { continue }
            guard !line.isEmpty,
                  !line.starts(with: "---"),
                  !line.starts(with: "|"),
                  !line.contains("Minimum System Requirements"),
                  !line.lowercased().contains("buymeacoffee.com"),
                  !line.lowercased().hasPrefix("versioncode:") else {
                continue
            }
            filteredLines.append(line)
        }

        let bulletLines = filteredLines.map { line -> String in
            var l = line
            if l.starts(with: "- ") {
                l = "• " + l.dropFirst(2)
            } else if l.starts(with: "* ") {
                l = "• " + l.dropFirst(2)
            } else if !l.starts(with: "•") {
                l = "• " + l
            }
            return l
        }
        if bulletLines.isEmpty {
            return "• Performance improvements and bug fixes."
        }
        return bulletLines.joined(separator: "\n")
    }

    private func showUpdateAvailableAlert(newVersion: String, releaseNotes: String, zipURL: URL?, dmgURL: URL?, webURL: URL?) {
        self.pendingWebURL = webURL
        let formattedNotes = formatCompactReleaseNotes(releaseNotes)
        let controller = UpdatePromptWindowController(
            currentVersion: currentVersion,
            newVersion: newVersion,
            formattedNotes: formattedNotes,
            onUpdate: { [weak self] in
                guard let self = self else { return }
                if let zipURL = zipURL {
                    self.startInAppDownloadAndInstall(newVersion: newVersion, zipURL: zipURL, fallbackURL: dmgURL ?? webURL)
                } else if let downloadURL = dmgURL {
                    NSWorkspace.shared.open(downloadURL)
                }
            },
            onStar: { [weak self] in
                self?.starOnGitHubClicked(self as Any)
            }
        )
        self.updatePromptWindowController = controller
        controller.showPrompt()
    }

    static func makeFestiveUpdateIcon(size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let appIcon = NSApp.applicationIconImage ?? Bundle.main.image(forResource: "MenuBarIcon")
            appIcon?.draw(in: NSRect(x: 1, y: 1, width: size - 2, height: size - 2))
            return true
        }
        img.isTemplate = false
        return img
    }

    @objc private func starOnGitHubClicked(_ sender: Any) {
        if let githubURL = self.pendingWebURL ?? URL(string: "https://github.com/\(repositoryOwner)/\(repositoryName)") {
            NSWorkspace.shared.open(githubURL)
        }
    }

    // MARK: - In-App Seamless Download & Installation

    public func startInAppDownloadAndInstall(newVersion: String, zipURL: URL, fallbackURL: URL?) {
        self.pendingNewVersion = newVersion
        self.pendingFallbackURL = fallbackURL

        showProgressUI(version: newVersion)

        let sessionConfig = URLSessionConfiguration.default
        let session = URLSession(configuration: sessionConfig, delegate: self, delegateQueue: OperationQueue.main)
        let task = session.downloadTask(with: zipURL)
        self.activeDownloadTask = task
        task.resume()
    }

    private func showProgressUI(version: String) {
        if progressWindow != nil {
            progressWindow?.close()
        }

        let width: CGFloat = 360
        let height: CGFloat = 130
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Updating Mooziac"
        window.center()
        window.isReleasedWhenClosed = false
        window.level = .floating

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        contentView.wantsLayer = true

        let iconView = NSImageView(frame: NSRect(x: 18, y: height - 58, width: 44, height: 44))
        if let appIcon = NSImage(named: NSImage.applicationIconName) {
            iconView.image = appIcon
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 32, weight: .regular)
            iconView.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Updating")?.withSymbolConfiguration(config)
        }
        contentView.addSubview(iconView)

        let titleLabel = NSTextField(labelWithString: "Downloading Mooziac \(version)...")
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.frame = NSRect(x: 72, y: height - 36, width: width - 88, height: 18)
        contentView.addSubview(titleLabel)
        self.statusLabel = titleLabel

        let pIndicator = NSProgressIndicator(frame: NSRect(x: 72, y: height - 62, width: width - 148, height: 14))
        pIndicator.isIndeterminate = false
        pIndicator.minValue = 0.0
        pIndicator.maxValue = 100.0
        pIndicator.doubleValue = 0.0
        contentView.addSubview(pIndicator)
        self.progressIndicator = pIndicator

        let pctLabel = NSTextField(labelWithString: "0%")
        pctLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pctLabel.alignment = .right
        pctLabel.textColor = NSColor.secondaryLabelColor
        pctLabel.frame = NSRect(x: width - 70, y: height - 64, width: 52, height: 16)
        contentView.addSubview(pctLabel)
        self.percentLabel = pctLabel

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelDownload))
        cancelButton.bezelStyle = .rounded
        cancelButton.frame = NSRect(x: width - 90, y: 12, width: 74, height: 26)
        contentView.addSubview(cancelButton)

        window.contentView = contentView
        self.progressWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        progressWindow?.close()
        progressWindow = nil
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let percent = Int(progress * 100)

        DispatchQueue.main.async { [weak self] in
            self?.progressIndicator?.doubleValue = progress * 100.0
            self?.percentLabel?.stringValue = "\(percent)%"
        }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        DispatchQueue.main.async { [weak self] in
            self?.statusLabel?.stringValue = "Installing update & restarting..."
            self?.progressIndicator?.isIndeterminate = true
            self?.progressIndicator?.startAnimation(nil)
            self?.percentLabel?.stringValue = ""
        }

        let tempZipURL = URL(fileURLWithPath: "/tmp/mooziac_update_\(UUID().uuidString).zip")
        let extractDir = URL(fileURLWithPath: "/tmp/mooziac_extract_\(UUID().uuidString)")

        do {
            if FileManager.default.fileExists(atPath: tempZipURL.path) {
                try FileManager.default.removeItem(at: tempZipURL)
            }
            if FileManager.default.fileExists(atPath: extractDir.path) {
                try FileManager.default.removeItem(at: extractDir)
            }
            try FileManager.default.copyItem(at: location, to: tempZipURL)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            // Extract using macOS ditto to preserve attributes & code signature
            let unzipProcess = Process()
            unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzipProcess.arguments = ["-xk", tempZipURL.path, extractDir.path]
            try unzipProcess.run()
            unzipProcess.waitUntilExit()

            guard unzipProcess.terminationStatus == 0 else {
                throw NSError(domain: "UpdateError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to extract update package."])
            }

            // Locate Mooziac.app inside the extracted directory
            let extractedAppURL = extractDir.appendingPathComponent("Mooziac.app")
            guard FileManager.default.fileExists(atPath: extractedAppURL.path) else {
                throw NSError(domain: "UpdateError", code: 2, userInfo: [NSLocalizedDescriptionKey: "Extracted update is missing Mooziac.app bundle."])
            }

            // Determine target installation path
            var targetAppPath = Bundle.main.bundleURL.path
            if !targetAppPath.hasSuffix(".app") || targetAppPath.contains("/.build/") || targetAppPath.contains("/var/folders/") {
                targetAppPath = (NSHomeDirectory() as NSString).appendingPathComponent("Applications/Mooziac.app")
            }

            // Generate relaunch helper script
            let scriptPath = "/tmp/mooziac_relaunch.sh"
            let scriptContent = """
            #!/bin/bash
            sleep 0.8
            rm -rf "\(targetAppPath)"
            cp -R "\(extractedAppURL.path)" "\(targetAppPath)"
            xattr -d -r com.apple.quarantine "\(targetAppPath)" 2>/dev/null || true
            open "\(targetAppPath)"
            rm -rf "\(extractDir.path)" "\(tempZipURL.path)" "\(scriptPath)"
            """

            try scriptContent.write(toFile: scriptPath, atomically: true, encoding: .utf8)
            let chmodProcess = Process()
            chmodProcess.executableURL = URL(fileURLWithPath: "/bin/chmod")
            chmodProcess.arguments = ["+x", scriptPath]
            try chmodProcess.run()
            chmodProcess.waitUntilExit()

            // Run detached relaunch script & terminate current app
            DispatchQueue.main.async { [weak self] in
                self?.progressWindow?.close()
                self?.progressWindow = nil

                let relaunchProcess = Process()
                relaunchProcess.executableURL = URL(fileURLWithPath: "/bin/bash")
                relaunchProcess.arguments = [scriptPath]

                do {
                    try relaunchProcess.run()
                    NSApp.terminate(nil)
                } catch {
                    Log.general.error("Failed to execute update relaunch script: \(error.localizedDescription)")
                    self?.handleUpdateFailure(error: error)
                }
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.progressWindow?.close()
                self?.progressWindow = nil
                self?.handleUpdateFailure(error: error)
            }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        // Ignore user cancellation
        if (error as NSError).code == NSURLErrorCancelled { return }

        DispatchQueue.main.async { [weak self] in
            self?.progressWindow?.close()
            self?.progressWindow = nil
            self?.handleUpdateFailure(error: error)
        }
    }

    private func handleUpdateFailure(error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "In-App Update Failed"
        alert.informativeText = "Unable to install update automatically: \(error.localizedDescription)\n\nWould you like to open the release on GitHub instead?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open on GitHub")
        alert.addButton(withTitle: "Cancel")

        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn, let fallback = pendingFallbackURL {
            NSWorkspace.shared.open(fallback)
        }
    }

    private func showAlert(title: String, message: String, style: NSAlert.Style) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Lightweight, zero-lag native update prompt window (replaces NSAlert frame-hacking + CAEmitterLayer).
private final class UpdatePromptWindowController: NSWindowController {
    private let onUpdate: () -> Void
    private let onStar: () -> Void

    init(currentVersion: String, newVersion: String, formattedNotes: String, onUpdate: @escaping () -> Void, onStar: @escaping () -> Void) {
        self.onUpdate = onUpdate
        self.onStar = onStar

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 390),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mooziac Update"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        super.init(window: window)

        buildUI(currentVersion: currentVersion, newVersion: newVersion, formattedNotes: formattedNotes)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildUI(currentVersion: String, newVersion: String, formattedNotes: String) {
        guard let cv = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 20, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 10

        let iconView = NSImageView()
        iconView.image = UpdateManager.makeFestiveUpdateIcon(size: 36)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36)
        ])

        let title = NSTextField(labelWithString: "New Update Available (\(newVersion))")
        title.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        title.textColor = .labelColor

        header.addArrangedSubview(iconView)
        header.addArrangedSubview(title)

        let subtitle = NSTextField(labelWithString: "You are currently running Mooziac \(currentVersion).")
        subtitle.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitle.textColor = .secondaryLabelColor

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55)
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 10
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let pStyle = NSMutableParagraphStyle()
        pStyle.lineSpacing = 4.0
        let attr = NSAttributedString(
            string: formattedNotes,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: pStyle
            ]
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 492, height: 220))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.textStorage?.setAttributedString(attr)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.translatesAutoresizingMaskIntoConstraints = false

        let starBtn = NSButton(title: "Star on GitHub", target: self, action: #selector(handleStar))
        starBtn.bezelStyle = .rounded

        let coffeeBtn = NSButton(title: "Buy a Coffee", target: self, action: #selector(handleCoffee))
        coffeeBtn.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let laterBtn = NSButton(title: "Later", target: self, action: #selector(handleLater))
        laterBtn.bezelStyle = .rounded

        let updateBtn = NSButton(title: "Update Now (In-App)", target: self, action: #selector(handleUpdate))
        updateBtn.bezelStyle = .rounded
        updateBtn.keyEquivalent = "\r"

        footer.addArrangedSubview(starBtn)
        footer.addArrangedSubview(coffeeBtn)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(laterBtn)
        footer.addArrangedSubview(updateBtn)

        root.addArrangedSubview(header)
        root.addArrangedSubview(subtitle)
        root.addArrangedSubview(scrollView)
        root.addArrangedSubview(footer)

        cv.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: cv.topAnchor),
            root.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
            scrollView.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 210),
            footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -48)
        ])
    }

    func showPrompt() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func handleStar() {
        onStar()
    }

    @objc private func handleCoffee() {
        if let url = URL(string: "https://buymeacoffee.com/shirkeharsh") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func handleLater() {
        close()
    }

    @objc private func handleUpdate() {
        close()
        onUpdate()
    }
}
