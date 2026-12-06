import Foundation
import SQLite3

/// Source media category for a saved or active Smart Trimmer cut.
public enum SmartTrimMediaKind: String, Codable, Sendable {
    case localAudio
    case onlineMusic
    case localVideo
    case onlineYouTube
}

/// Built-in one-tap Smart Trimmer presets.
public enum SmartTrimPreset: String, CaseIterable, Codable, Sendable {
    case chorusHook = "Chorus Hook"
    case ringtone30s = "30s Ringtone"
    case cleanIntroOutro = "Clean Intro/Outro"
    case bestMoment = "Best Moment"
    case vertical9x16 = "9:16 Vertical"
    case custom = "Custom"
}

/// Normalized [0...1] crop region inside a video frame (origin top-left in UI coordinates).
public struct NormalizedCropRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = max(0.0, min(1.0, x))
        self.y = max(0.0, min(1.0, y))
        self.width = max(0.05, min(1.0 - self.x, width))
        self.height = max(0.05, min(1.0 - self.y, height))
    }

    /// Centered 9:16 vertical crop rect relative to a landscape source aspect ratio (defaults to 16:9).
    public static func centeredVertical9x16(sourceAspectRatio: Double = 16.0 / 9.0) -> NormalizedCropRect {
        let targetAspect = 9.0 / 16.0
        let safeSource = max(0.2, sourceAspectRatio)
        if safeSource > targetAspect {
            let normWidth = min(1.0, targetAspect / safeSource)
            return NormalizedCropRect(x: (1.0 - normWidth) * 0.5, y: 0.0, width: normWidth, height: 1.0)
        } else {
            let normHeight = min(1.0, safeSource / targetAspect)
            return NormalizedCropRect(x: 0.0, y: (1.0 - normHeight) * 0.5, width: 1.0, height: normHeight)
        }
    }
}

/// Non-destructive cut, fade, loop, and optional video crop settings persisted per track or video.
public struct TrimCutRecord: Codable, Equatable, Sendable {
    public let mediaKey: String
    public var mediaKind: SmartTrimMediaKind
    public var title: String
    public var startTime: Double
    public var endTime: Double
    public var fadeInDuration: Double
    public var fadeOutDuration: Double
    public var isLoopEnabled: Bool
    public var isPlaybackActive: Bool
    public var presetName: String
    public var cropRect: NormalizedCropRect?
    public var updatedAt: Double

    public var duration: Double {
        max(0.0, endTime - startTime)
    }

    public init(
        mediaKey: String,
        mediaKind: SmartTrimMediaKind,
        title: String = "",
        startTime: Double,
        endTime: Double,
        fadeInDuration: Double = 0.35,
        fadeOutDuration: Double = 0.50,
        isLoopEnabled: Bool = false,
        isPlaybackActive: Bool = true,
        presetName: String = SmartTrimPreset.custom.rawValue,
        cropRect: NormalizedCropRect? = nil,
        updatedAt: Double = Date().timeIntervalSince1970
    ) {
        let safeStart = max(0.0, startTime)
        let safeEnd = max(safeStart + 0.2, endTime)
        self.mediaKey = mediaKey
        self.mediaKind = mediaKind
        self.title = title
        self.startTime = safeStart
        self.endTime = safeEnd
        self.fadeInDuration = max(0.0, min(5.0, fadeInDuration))
        self.fadeOutDuration = max(0.0, min(5.0, fadeOutDuration))
        self.isLoopEnabled = isLoopEnabled
        self.isPlaybackActive = isPlaybackActive
        self.presetName = presetName
        self.cropRect = cropRect
        self.updatedAt = updatedAt
    }

    /// Canonical key builder matching Mooziac's track and video identifiers.
    public static func makeMediaKey(
        videoId: String? = nil,
        trackId: String? = nil,
        fileURL: URL? = nil,
        title: String = "",
        artist: String = ""
    ) -> String {
        if let vid = videoId?.trimmingCharacters(in: .whitespacesAndNewlines), !vid.isEmpty {
            return "VID_\(vid)"
        }
        if let tid = trackId?.trimmingCharacters(in: .whitespacesAndNewlines), !tid.isEmpty {
            return "LOCAL_\(tid)"
        }
        if let path = fileURL?.path, !path.isEmpty {
            return "PATH_\(path)"
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "META_\(cleanTitle)_\(cleanArtist)"
    }
}

/// Shared SQLite persistence helper used by both `LocalDatabaseManager` (`track_cuts`)
/// and `YouTubeDatabaseManager` (`video_cuts`) without duplicating SQL bindings.
enum TrimCutSQLiteStore {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func createTableSQL(tableName: String) -> String {
        """
        CREATE TABLE IF NOT EXISTS \(tableName) (
            media_key TEXT PRIMARY KEY,
            media_kind TEXT NOT NULL,
            title TEXT NOT NULL DEFAULT '',
            start_time REAL NOT NULL,
            end_time REAL NOT NULL,
            fade_in REAL NOT NULL DEFAULT 0.35,
            fade_out REAL NOT NULL DEFAULT 0.50,
            is_loop_enabled INTEGER NOT NULL DEFAULT 0,
            is_playback_active INTEGER NOT NULL DEFAULT 1,
            preset_name TEXT NOT NULL DEFAULT 'Custom',
            crop_json TEXT,
            updated_at REAL NOT NULL
        );
        """
    }

    @discardableResult
    static func upsert(_ record: TrimCutRecord, into db: OpaquePointer?, tableName: String) -> Bool {
        guard let db = db, !record.mediaKey.isEmpty else { return false }
        let sql = """
        INSERT OR REPLACE INTO \(tableName)
        (media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        var success = false
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (record.mediaKey as NSString).utf8String, -1, transient)
            sqlite3_bind_text(stmt, 2, (record.mediaKind.rawValue as NSString).utf8String, -1, transient)
            sqlite3_bind_text(stmt, 3, (record.title as NSString).utf8String, -1, transient)
            sqlite3_bind_double(stmt, 4, record.startTime)
            sqlite3_bind_double(stmt, 5, record.endTime)
            sqlite3_bind_double(stmt, 6, record.fadeInDuration)
            sqlite3_bind_double(stmt, 7, record.fadeOutDuration)
            sqlite3_bind_int(stmt, 8, record.isLoopEnabled ? 1 : 0)
            sqlite3_bind_int(stmt, 9, record.isPlaybackActive ? 1 : 0)
            sqlite3_bind_text(stmt, 10, (record.presetName as NSString).utf8String, -1, transient)
            if let crop = record.cropRect,
               let data = try? JSONEncoder().encode(crop),
               let jsonStr = String(data: data, encoding: .utf8) {
                sqlite3_bind_text(stmt, 11, (jsonStr as NSString).utf8String, -1, transient)
            } else {
                sqlite3_bind_null(stmt, 11)
            }
            sqlite3_bind_double(stmt, 12, record.updatedAt)
            success = (sqlite3_step(stmt) == SQLITE_DONE)
        }
        sqlite3_finalize(stmt)
        return success
    }

    static func fetch(mediaKey: String, from db: OpaquePointer?, tableName: String) -> TrimCutRecord? {
        guard let db = db, !mediaKey.isEmpty else { return nil }
        let sql = """
        SELECT media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at
        FROM \(tableName) WHERE media_key = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        var result: TrimCutRecord?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (mediaKey as NSString).utf8String, -1, transient)
            if sqlite3_step(stmt) == SQLITE_ROW {
                result = decodeRow(stmt)
            }
        }
        sqlite3_finalize(stmt)
        return result
    }

    static func fetchAll(from db: OpaquePointer?, tableName: String) -> [TrimCutRecord] {
        guard let db = db else { return [] }
        let sql = """
        SELECT media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at
        FROM \(tableName) ORDER BY updated_at DESC;
        """
        var stmt: OpaquePointer?
        var results: [TrimCutRecord] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let rec = decodeRow(stmt) {
                    results.append(rec)
                }
            }
        }
        sqlite3_finalize(stmt)
        return results
    }

    @discardableResult
    static func delete(mediaKey: String, from db: OpaquePointer?, tableName: String) -> Bool {
        guard let db = db, !mediaKey.isEmpty else { return false }
        let sql = "DELETE FROM \(tableName) WHERE media_key = ?;"
        var stmt: OpaquePointer?
        var success = false
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (mediaKey as NSString).utf8String, -1, transient)
            success = (sqlite3_step(stmt) == SQLITE_DONE)
        }
        sqlite3_finalize(stmt)
        return success
    }

    private static func decodeRow(_ stmt: OpaquePointer?) -> TrimCutRecord? {
        guard let keyC = sqlite3_column_text(stmt, 0) else { return nil }
        let mediaKey = String(cString: keyC)
        let kindStr = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? SmartTrimMediaKind.localAudio.rawValue
        let kind = SmartTrimMediaKind(rawValue: kindStr) ?? .localAudio
        let title = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
        let startTime = sqlite3_column_double(stmt, 3)
        let endTime = sqlite3_column_double(stmt, 4)
        let fadeIn = sqlite3_column_double(stmt, 5)
        let fadeOut = sqlite3_column_double(stmt, 6)
        let isLoop = sqlite3_column_int(stmt, 7) != 0
        let isPlaybackActive = sqlite3_column_int(stmt, 8) != 0
        let presetName = sqlite3_column_text(stmt, 9).map { String(cString: $0) } ?? SmartTrimPreset.custom.rawValue
        var cropRect: NormalizedCropRect?
        if let cropC = sqlite3_column_text(stmt, 10) {
            let jsonStr = String(cString: cropC)
            if let data = jsonStr.data(using: .utf8) {
                cropRect = try? JSONDecoder().decode(NormalizedCropRect.self, from: data)
            }
        }
        let updatedAt = sqlite3_column_double(stmt, 11)

        return TrimCutRecord(
            mediaKey: mediaKey,
            mediaKind: kind,
            title: title,
            startTime: startTime,
            endTime: endTime,
            fadeInDuration: fadeIn,
            fadeOutDuration: fadeOut,
            isLoopEnabled: isLoop,
            isPlaybackActive: isPlaybackActive,
            presetName: presetName,
            cropRect: cropRect,
            updatedAt: updatedAt
        )
    }
}
