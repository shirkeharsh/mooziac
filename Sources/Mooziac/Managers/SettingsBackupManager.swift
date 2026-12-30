import Foundation

/// Versioned JSON backup/restore for non-secret Mooziac preferences and excluded songs.
/// Used exclusively inside Liquid Glass Settings (`Tab.settings`), never the mini-player.
public enum SettingsBackupManager {
    public struct BackupPayload: Codable {
        public let schemaVersion: Int
        public let exportedAtISO: String
        public let excludedSongIds: [String]
        public let excludedArtists: [String]
        public let preferences: [String: String]
    }

    private static let excludedSongsKey = "mooziac.excludedSongIds"
    private static let excludedArtistsKey = "mooziac.excludedArtists"
    private static let blockedKeyFragments = ["token", "cookie", "secret", "password", "auth", "sapisid"]

    public static func excludedSongIds() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: excludedSongsKey) ?? [])
    }

    public static func setExcludedSongIds(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids).sorted(), forKey: excludedSongsKey)
    }

    public static func excludedArtists() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: excludedArtistsKey) ?? [])
    }

    public static func isExcluded(videoId: String, artist: String) -> Bool {
        if excludedSongIds().contains(videoId) { return true }
        let lowerArtist = artist.lowercased()
        return excludedArtists().contains { !$0.isEmpty && lowerArtist.contains($0.lowercased()) }
    }

    public static func exportJSON() throws -> Data {
        var safePrefs: [String: String] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() {
            let lower = key.lowercased()
            guard lower.hasPrefix("mooziac") else { continue }
            guard !blockedKeyFragments.contains(where: { lower.contains($0) }) else { continue }
            if let str = value as? String { safePrefs[key] = str }
            else if let bool = value as? Bool { safePrefs[key] = bool ? "true" : "false" }
            else if let num = value as? NSNumber { safePrefs[key] = num.stringValue }
        }
        let payload = BackupPayload(
            schemaVersion: 1,
            exportedAtISO: ISO8601DateFormatter().string(from: Date()),
            excludedSongIds: Array(excludedSongIds()).sorted(),
            excludedArtists: Array(excludedArtists()).sorted(),
            preferences: safePrefs
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    public static func importJSON(_ data: Data) throws {
        let payload = try JSONDecoder().decode(BackupPayload.self, from: data)
        setExcludedSongIds(Set(payload.excludedSongIds))
        UserDefaults.standard.set(Array(Set(payload.excludedArtists)).sorted(), forKey: excludedArtistsKey)
        for (key, raw) in payload.preferences {
            let lower = key.lowercased()
            guard lower.hasPrefix("mooziac"),
                  !blockedKeyFragments.contains(where: { lower.contains($0) }) else { continue }
            if raw == "true" { UserDefaults.standard.set(true, forKey: key) }
            else if raw == "false" { UserDefaults.standard.set(false, forKey: key) }
            else { UserDefaults.standard.set(raw, forKey: key) }
        }
    }
}
