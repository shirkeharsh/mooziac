import Foundation

/// No-op logger retained so existing Stream Bridge call sites stay unchanged
/// without creating debug log files on disk.
public final class BridgeIssueLogger {
    public static let shared = BridgeIssueLogger()

    public let logFileURL: URL

    private init() {
        self.logFileURL = URL(fileURLWithPath: "/dev/null")
    }

    public func info(_ tag: String, _ message: String) {}
    public func warn(_ tag: String, _ message: String) {}
    public func error(_ tag: String, _ message: String) {}
    public func clear() {}
}
