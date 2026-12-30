import Foundation

/// Loads sidecar `.lrc` synced lyrics placed next to local audio files.
public enum LocalLrcLoader {
    public static func loadSidecarLrc(forAudioURL audioURL: URL) -> String? {
        let baseURL = audioURL.deletingPathExtension()
        for ext in ["lrc", "LRC"] {
            let candidate = baseURL.appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: candidate.path),
               let content = try? String(contentsOf: candidate, encoding: .utf8),
               !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return content
            }
        }
        return nil
    }
}
