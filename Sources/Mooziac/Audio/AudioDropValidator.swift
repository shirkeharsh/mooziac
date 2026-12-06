import AppKit
import UniformTypeIdentifiers

/// Validates local audio file drops for the popped-out Dynamic Island player.
public enum AudioDropValidator {
    public static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "wav", "flac", "aac", "alac", "aiff", "aif", "m4r", "ogg", "opus"
    ]

    public static func isSupportedAudioURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) { return true }
        if let utType = UTType(filenameExtension: ext), utType.conforms(to: .audio) {
            return true
        }
        return false
    }

    public static func extractAudioURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }
        return urls.filter { isSupportedAudioURL($0) }
    }
}
