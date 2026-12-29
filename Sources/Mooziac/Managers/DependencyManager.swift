import Foundation
import AppKit

public final class DependencyManager: NSObject, URLSessionDownloadDelegate {
    public let binDirectory: URL
    public let ytDlpExecutableURL: URL

    private var currentDownloadTask: URLSessionDownloadTask?
    private var progressCallback: ((Double) -> Void)?
    private var completionCallback: ((Bool, String?) -> Void)?
    private var isInstalling: Bool = false
    private let lastHelperUpdateCheckKey = "Mooziac_lastHelperUpdateCheckTimestamp"

    public override init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let mooziacDir = appSupport.appendingPathComponent("Mooziac", isDirectory: true)
        self.binDirectory = mooziacDir.appendingPathComponent("bin", isDirectory: true)
        self.ytDlpExecutableURL = binDirectory.appendingPathComponent("yt-dlp")
        super.init()

        do {
            try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        } catch {
            Log.general.error("Failed to create bin directory: \(error.localizedDescription)")
        }
    }

    public var isHelperInstalled: Bool {
        return FileManager.default.isExecutableFile(atPath: ytDlpExecutableURL.path)
    }

    public func installHelper(
        force: Bool = false,
        progress: ((Double) -> Void)? = nil,
        completion: @escaping (Bool, String?) -> Void
    ) {
        if isInstalling {
            completion(false, "Helper installation already in progress")
            return
        }

        if !force && isHelperInstalled {
            completion(true, nil)
            return
        }

        self.isInstalling = true
        self.progressCallback = progress
        self.completionCallback = completion

        // Standalone Universal binary for macOS (runs on Intel and Apple Silicon with zero dependencies)
        let downloadURLString = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos"
        guard let url = URL(string: downloadURLString) else {
            self.isInstalling = false
            completion(false, "Invalid helper URL")
            return
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)

        let task = session.downloadTask(with: url)
        self.currentDownloadTask = task
        task.resume()
    }

    public func forceUpdateHelper(
        progress: ((Double) -> Void)? = nil,
        completion: @escaping (Bool, String?) -> Void
    ) {
        installHelper(force: true, progress: progress, completion: completion)
    }

    /// Checks the helper binary age once on launch. If the binary is older than 7 days,
    /// it refreshes to the latest release in the background. Strictly one-shot (no recurring timer).
    public func updateHelperIfNeededOnLaunch() {
        guard !isInstalling else { return }
        guard isHelperInstalled else { return }

        let lastCheck = UserDefaults.standard.double(forKey: lastHelperUpdateCheckKey)
        let now = Date().timeIntervalSince1970

        if lastCheck > 0 && (now - lastCheck) < (7 * 86400) {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: ytDlpExecutableURL.path),
               let modDate = attrs[.modificationDate] as? Date,
               Date().timeIntervalSince(modDate) < (7 * 86400) {
                Log.download.debug("Helper binary is fresh (checked within 7 days).")
                return
            }
        }

        Log.download.info("Helper binary is older than 7 days; updating in background on launch...")
        UserDefaults.standard.set(now, forKey: lastHelperUpdateCheckKey)

        forceUpdateHelper { success, error in
            if success {
                Log.download.info("Helper binary successfully refreshed on launch.")
            } else {
                Log.download.warning("Helper binary background refresh on launch failed: \(error ?? "unknown error")")
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        progressCallback?(fraction)
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)

            // An error page or cut-off download must never replace a working helper.
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            let size = (try FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.intValue ?? 0
            guard status == 200, size > 1_000_000 else {
                self.isInstalling = false
                completionCallback?(false, "Helper download failed (HTTP \(status), \(size) bytes)")
                return
            }

            if FileManager.default.fileExists(atPath: ytDlpExecutableURL.path) {
                _ = try FileManager.default.replaceItemAt(ytDlpExecutableURL, withItemAt: location)
            } else {
                try FileManager.default.moveItem(at: location, to: ytDlpExecutableURL)
            }

            // Set POSIX permissions to rwxr-xr-x (0o755)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: ytDlpExecutableURL.path
            )

            // Strip quarantine attribute if macOS added it (best effort)
            let xattrProcess = Process()
            xattrProcess.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattrProcess.arguments = ["-d", "com.apple.quarantine", ytDlpExecutableURL.path]
            try? xattrProcess.run()
            xattrProcess.waitUntilExit()

            self.isInstalling = false
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastHelperUpdateCheckKey)
            completionCallback?(true, nil)
        } catch {
            self.isInstalling = false
            completionCallback?(false, error.localizedDescription)
        }
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error = error {
            self.isInstalling = false
            completionCallback?(false, error.localizedDescription)
        }
    }
}
