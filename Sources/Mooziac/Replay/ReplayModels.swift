import AppKit
import Foundation
import Metal

public struct ReplayRankedItem: Codable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let artworkUrl: String
    public let plays: Int
}

public enum ReplayPersonality: String, Codable {
    case nightOwl = "NIGHT_OWL"
    case earlyBird = "EARLY_BIRD"
    case goldenHour = "GOLDEN_HOUR"
    case daytime = "DAYTIME"
    case allDay = "ALL_DAY"

    public var title: String {
        switch self {
        case .nightOwl: return "Night Owl"
        case .earlyBird: return "Early Bird"
        case .goldenHour: return "Golden Hour"
        case .daytime: return "Daytime Listener"
        case .allDay: return "All-Day Explorer"
        }
    }

    public var tagline: String {
        switch self {
        case .nightOwl: return "Your best songs hit hardest after dark."
        case .earlyBird: return "Morning melodies set the tone every day."
        case .goldenHour: return "Sunset sessions define your soundtrack."
        case .daytime: return "Music carried you straight through the day."
        case .allDay: return "From sunrise to midnight, music never stopped."
        }
    }
}

public struct ReplaySnapshot: Codable, Equatable {
    public let year: Int
    public let totalPlays: Int
    public let totalMinutes: Int
    public let uniqueSongs: Int
    public let peakMonthLabel: String
    public let peakMonthPlays: Int
    public let personality: ReplayPersonality
    public let topTracks: [ReplayRankedItem]
    public let topArtists: [ReplayRankedItem]
    public let generatedAtMs: Int64

    public var isEmpty: Bool { totalPlays == 0 || topTracks.isEmpty }
}

public enum ReplayBadgeState: Equatable {
    case hidden
    case unopenedGift
    case opened
}

extension Notification.Name {
    public static let mooziacReplayStateDidChange = Notification.Name("Mooziac_ReplayStateDidChange")
}

/// Cache-first Replay '26 engine for macOS.
/// Aggregates history strictly on a `.utility` background queue, pre-caches artwork,
/// and writes `ready.flag` atomically LAST before turning the menubar icon into a gift.
public final class ReplayCacheManager {
    public static let shared = ReplayCacheManager()

    private let defaultsOpenedKey = "Mooziac_ReplayOpenedYear"
    private let refreshIntervalMs: Int64 = 6 * 60 * 60 * 1000
    private let queue = DispatchQueue(label: "app.mooziac.replay.cache", qos: .utility)

    public private(set) var snapshot: ReplaySnapshot?
    public private(set) var badgeState: ReplayBadgeState = .hidden
    internal var preloadedFlashback: FlashbackPreloadedPayload?
    internal var loadedScript: FlashbackScript?
    private var isBuilding = false

    /// Checks whether this Mac supports Metal 120 Hz Flashback rendering (Apple Silicon or Intel Metal GPU).
    public static func isFlashbackSupportedOnThisMac() -> Bool {
        if #unavailable(macOS 13.0) { return false }
        return MTLCreateSystemDefaultDevice() != nil
    }

    private init() {}

    public var currentYear: Int {
        Calendar.current.component(.year, from: Date())
    }

    public var cacheDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("Mooziac", isDirectory: true)
            .appendingPathComponent("Replay2026", isDirectory: true)
    }

    public var artworkDirectory: URL {
        cacheDirectory.appendingPathComponent("art", isDirectory: true)
    }

    public var exportsDirectory: URL {
        cacheDirectory.appendingPathComponent("exports", isDirectory: true)
    }

    private var snapshotURL: URL { cacheDirectory.appendingPathComponent("replay_2026.json") }
    private var readyFlagURL: URL { cacheDirectory.appendingPathComponent("ready.flag") }

    public func cachedArtworkURL(for id: String) -> URL {
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return artworkDirectory.appendingPathComponent("\(safe).jpg")
    }

    public func hasOpened(year: Int? = nil) -> Bool {
        let y = year ?? currentYear
        return UserDefaults.standard.integer(forKey: defaultsOpenedKey) == y
    }

    public func markOpened(year: Int? = nil) {
        let y = year ?? currentYear
        UserDefaults.standard.set(y, forKey: defaultsOpenedKey)
        if snapshot != nil {
            updateState(.opened)
        }
    }

    public func scheduleBackgroundPrepare(delay: TimeInterval = 5.0) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.prepareIfNeeded(force: false)
        }
    }

    public func prepareIfNeeded(force: Bool = false) {
        guard !isBuilding else { return }
        // Only run background prep & expose the gift badge on Metal-capable Macs
        guard Self.isFlashbackSupportedOnThisMac() else {
            DispatchQueue.main.async { self.updateState(.hidden) }
            return
        }
        isBuilding = true
        defer { isBuilding = false }

        let year = currentYear
        let fm = FileManager.default
        let records = HistoryManager.shared.fetchHistory(limit: 2500)
        let fresh = Self.aggregate(records: records, year: year)
        guard !fresh.isEmpty else {
            DispatchQueue.main.async {
                if self.snapshot == nil { self.updateState(.hidden) }
            }
            return
        }

        // Load script, preload ALL tracks + artwork + matched audio clips silently in background
        guard let script = ReplayPlayerWindowController.loadFilteredScript() else {
            DispatchQueue.main.async { self.updateState(.hidden) }
            return
        }
        let payload = FlashbackController.preloadSilently(script: script)

        do {
            try fm.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)

            // Ensure exports directory exists; MP4 is exported on-demand when user clicks Share
            // (never block MainActor with a 71-second 1080x1920 Metal render on app launch).
            let encoded = try JSONEncoder().encode(fresh)
            let tmp = cacheDirectory.appendingPathComponent("replay_2026.json.tmp")
            try encoded.write(to: tmp, options: .atomic)
            _ = try? fm.replaceItemAt(snapshotURL, withItemAt: tmp)
            if !fm.fileExists(atPath: snapshotURL.path) {
                try? fm.moveItem(at: tmp, to: snapshotURL)
            }
            // Write ready.flag strictly LAST — gift badge ONLY drops once everything + MP4 is ready!
            try Data("\(fresh.generatedAtMs)".utf8).write(to: readyFlagURL, options: .atomic)

            DispatchQueue.main.async {
                self.snapshot = fresh
                self.loadedScript = script
                self.preloadedFlashback = payload
                self.updateState(self.hasOpened(year: year) ? .opened : .unopenedGift)
            }
        } catch {
            // Fail silently — never surface half-built Replay UI
        }
    }

    private func updateState(_ next: ReplayBadgeState) {
        let changed = badgeState != next
        badgeState = next
        if changed {
            NotificationCenter.default.post(name: .mooziacReplayStateDidChange, object: next)
        }
    }

    private static func aggregate(records: [HistoryRecord], year: Int) -> ReplaySnapshot {
        let cal = Calendar.current
        let thisYear = records.filter { cal.component(.year, from: Date(timeIntervalSince1970: $0.playedAt)) == year }
        let source = thisYear.isEmpty ? records : thisYear

        var totalSeconds: Double = 0
        var monthCounts = Array(repeating: 0, count: 12)
        var hourCounts = Array(repeating: 0, count: 24)
        var trackMap: [String: (item: ReplayRankedItem, plays: Int)] = [:]
        var artistMap: [String: (item: ReplayRankedItem, plays: Int)] = [:]

        for rec in source {
            let trimmed = rec.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let dur = rec.duration > 10 ? rec.duration : 210
            totalSeconds += dur

            let date = Date(timeIntervalSince1970: rec.playedAt)
            let m = max(0, min(11, cal.component(.month, from: date) - 1))
            let h = max(0, min(23, cal.component(.hour, from: date)))
            monthCounts[m] += 1
            hourCounts[h] += 1

            let trackId = rec.ytVideoId?.isEmpty == false ? rec.ytVideoId! : "\(trimmed.lowercased())_\(rec.artist.lowercased())"
            let rawArtist = rec.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayArtist = rawArtist.isEmpty ? "Unknown Artist" : rawArtist
            if let prev = trackMap[trackId] {
                let art = prev.item.artworkUrl.isEmpty ? rec.artworkUrl : prev.item.artworkUrl
                trackMap[trackId] = (ReplayRankedItem(id: trackId, title: prev.item.title, subtitle: prev.item.subtitle, artworkUrl: art, plays: prev.plays + 1), prev.plays + 1)
            } else {
                trackMap[trackId] = (ReplayRankedItem(id: trackId, title: trimmed, subtitle: displayArtist, artworkUrl: rec.artworkUrl, plays: 1), 1)
            }

            let primary = displayArtist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? displayArtist
            let aKey = primary.lowercased()
            if let prev = artistMap[aKey] {
                let art = prev.item.artworkUrl.isEmpty ? rec.artworkUrl : prev.item.artworkUrl
                artistMap[aKey] = (ReplayRankedItem(id: aKey, title: prev.item.title, subtitle: primary, artworkUrl: art, plays: prev.plays + 1), prev.plays + 1)
            } else {
                artistMap[aKey] = (ReplayRankedItem(id: aKey, title: primary, subtitle: primary, artworkUrl: rec.artworkUrl, plays: 1), 1)
            }
        }

        let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        var peakIdx = 0
        for i in 1..<12 where monthCounts[i] > monthCounts[peakIdx] { peakIdx = i }

        let topTracks = trackMap.values.sorted { $0.plays > $1.plays }.prefix(5).map(\.item)
        let topArtists = artistMap.values.sorted { $0.plays > $1.plays }.prefix(5).map(\.item)

        return ReplaySnapshot(
            year: year,
            totalPlays: source.count,
            totalMinutes: max(source.isEmpty ? 0 : 1, Int((totalSeconds / 60.0).rounded())),
            uniqueSongs: trackMap.count,
            peakMonthLabel: monthNames[peakIdx],
            peakMonthPlays: monthCounts[peakIdx],
            personality: resolvePersonality(hours: hourCounts),
            topTracks: topTracks,
            topArtists: topArtists,
            generatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    private static func resolvePersonality(hours: [Int]) -> ReplayPersonality {
        let total = Double(hours.reduce(0, +))
        guard total > 0 else { return .allDay }
        func share(_ indices: [Int]) -> Double {
            Double(indices.reduce(0) { $0 + hours[$1] }) / total
        }
        if share([22, 23, 0, 1, 2, 3]) >= 0.30 { return .nightOwl }
        if share([5, 6, 7, 8, 9]) >= 0.30 { return .earlyBird }
        if share([17, 18, 19, 20, 21]) >= 0.40 { return .goldenHour }
        if share([10, 11, 12, 13, 14, 15, 16]) >= 0.50 { return .daytime }
        return .allDay
    }
}
