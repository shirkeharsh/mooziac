import AppKit
import Foundation

public final class HistoryManager {
    public static let shared = HistoryManager()

    public static let historyUpdatedNotification = Notification.Name("Mooziac_historyUpdated")

    private var pendingTrackKey: String = ""
    private var pendingArtworkUrl: String = ""
    private var pendingDuration: Double = 0
    private var pendingStartTime: CFAbsoluteTime = 0
    private var pendingRecord: HistoryRecord?
    private var hasCommittedCurrentPending = false
    private var commitTimer: Timer?
    private var hasSeededInitialHistory = false

    private init() {}

    // MARK: - Track Playback Logging

    /// Tracks online track playback with deduplication.
    public func trackDidStartOnline(
        title: String,
        artist: String,
        album: String,
        artworkUrl: String,
        videoId: String,
        duration: Double
    ) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, trimmedTitle != "Not Playing" else { return }

        let trackKey = "\(trimmedTitle.lowercased())__\(artist.lowercased())__\(videoId)"

        // Artwork and duration often arrive after the first "playing" event,
        // so update the same track once they do, but don't re-log it otherwise.
        if trackKey == pendingTrackKey {
            let gainedArtwork = pendingArtworkUrl.isEmpty && !artworkUrl.isEmpty
            let gainedDuration = pendingDuration <= 0 && duration > 0
            if !gainedArtwork && !gainedDuration { return }
        } else {
            pendingTrackKey = trackKey
            pendingArtworkUrl = ""
            pendingDuration = 0
        }
        if !artworkUrl.isEmpty { pendingArtworkUrl = artworkUrl }
        if duration > 0 { pendingDuration = duration }

        let record = HistoryRecord(
            title: trimmedTitle,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            album: album.trimmingCharacters(in: .whitespacesAndNewlines),
            artworkUrl: pendingArtworkUrl,
            ytVideoId: videoId.isEmpty ? nil : videoId,
            filePath: nil,
            playedAt: Date().timeIntervalSince1970,
            duration: pendingDuration,
            sourceType: "online"
        )

        LocalDatabaseManager.shared.recordHistoryItem(record)
        RecommendationEngine.shared.bumpTasteRevision()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: HistoryManager.historyUpdatedNotification, object: nil)
        }
    }

    /// Tracks offline track playback with deduplication.
    public func trackDidStartOffline(_ track: LocalTrack) {
        let trackKey = "local__\(track.id)__\(track.fileURL.path)"

        if trackKey == pendingTrackKey {
            return
        }
        pendingTrackKey = trackKey

        let record = HistoryRecord(
            title: track.title,
            artist: track.artist,
            album: track.album,
            artworkUrl: track.fileURL.path,
            ytVideoId: track.ytVideoId,
            filePath: track.fileURL.path,
            playedAt: Date().timeIntervalSince1970,
            duration: track.duration,
            sourceType: "local"
        )

        LocalDatabaseManager.shared.recordHistoryItem(record)
        RecommendationEngine.shared.bumpTasteRevision()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: HistoryManager.historyUpdatedNotification, object: nil)
        }
    }

    // MARK: - Query & Management

    public func fetchHistory(limit: Int = 200, offset: Int = 0) -> [HistoryRecord] {
        var records = LocalDatabaseManager.shared.fetchHistory(limit: limit, offset: offset)
        if records.isEmpty && !hasSeededInitialHistory {
            hasSeededInitialHistory = true
            // Seed with currently playing track if available
            let state = NowPlayingManager.shared.currentState
            let title = !state.title.isEmpty && state.title != "Not Playing" ? state.title : (UserDefaults.standard.string(forKey: "YTM_lastTitle") ?? "")
            let artist = !state.artist.isEmpty && state.artist != "YouTube Music" ? state.artist : (UserDefaults.standard.string(forKey: "YTM_lastArtist") ?? "")
            let videoId = !state.videoId.isEmpty ? state.videoId : (UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? "")
            let artworkUrl = !state.artworkUrl.isEmpty ? state.artworkUrl : (UserDefaults.standard.string(forKey: "YTM_lastArtwork") ?? "")
            let duration = state.duration > 0 ? state.duration : UserDefaults.standard.double(forKey: "YTM_lastDuration")
            
            if !title.isEmpty && title != "Not Playing" {
                let initialRecord = HistoryRecord(
                    title: title,
                    artist: artist,
                    album: "",
                    artworkUrl: artworkUrl,
                    ytVideoId: videoId.isEmpty ? nil : videoId,
                    filePath: nil,
                    playedAt: Date().timeIntervalSince1970,
                    duration: duration,
                    sourceType: "online"
                )
                LocalDatabaseManager.shared.recordHistoryItem(initialRecord)
                records = [initialRecord]
            }
        }
        // Fall back to the YouTube thumbnail when no usable artwork was stored.
        return records.map { item in
            guard let vid = item.ytVideoId, !vid.isEmpty else { return item }
            let art = item.artworkUrl
            let missingFile = art.hasPrefix("/") && !FileManager.default.fileExists(atPath: art)
            guard art.isEmpty || missingFile else { return item }
            return HistoryRecord(
                id: item.id,
                title: item.title,
                artist: item.artist,
                album: item.album,
                artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg",
                ytVideoId: item.ytVideoId,
                filePath: item.filePath,
                playedAt: item.playedAt,
                duration: item.duration,
                sourceType: item.sourceType
            )
        }
    }

    @discardableResult
    public func deleteHistoryItem(id: String) -> Bool {
        let success = LocalDatabaseManager.shared.deleteHistoryItem(id: id)
        if success {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: HistoryManager.historyUpdatedNotification, object: nil)
            }
        }
        return success
    }

    /// History entries matching a song, by video ID or by title and artist.
    public func historyIDs(videoId: String, title: String, artist: String) -> [String] {
        fetchHistory(limit: 5000).filter {
            (!videoId.isEmpty && $0.ytVideoId == videoId)
                || ($0.title.caseInsensitiveCompare(title) == .orderedSame
                    && $0.artist.caseInsensitiveCompare(artist) == .orderedSame)
        }.map(\.id)
    }

    @discardableResult
    public func clearHistory() -> Bool {
        let success = LocalDatabaseManager.shared.clearHistory()
        pendingTrackKey = ""
        if success {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: HistoryManager.historyUpdatedNotification, object: nil)
            }
        }
        return success
    }

    public func fetchHistoryCount() -> Int {
        return LocalDatabaseManager.shared.fetchHistoryCount()
    }

    // MARK: - Playback Routing

    public func playHistoryItem(_ item: HistoryRecord) {
        if item.sourceType == "local", let path = item.filePath, FileManager.default.fileExists(atPath: path) {
            let localTrack: LocalTrack
            if let existing = LocalLibraryManager.shared.allTracks.first(where: { $0.fileURL.path == path }) {
                localTrack = existing
            } else {
                localTrack = LocalTrack(
                    id: item.id,
                    title: item.title,
                    artist: item.artist,
                    album: item.album,
                    duration: item.duration,
                    fileURL: URL(fileURLWithPath: path),
                    isLiked: LocalDatabaseManager.shared.isLiked(filePath: path)
                )
            }
            NowPlayingManager.shared.playOfflineTrack(localTrack, in: [localTrack])
        } else if let vid = item.ytVideoId, !vid.isEmpty {
            NowPlayingManager.shared.switchToOnlineMode()
            PlaylistManager.shared.playOnlineVideo(videoId: vid)
        } else {
            // Fallback online search or playback
            NowPlayingManager.shared.switchToOnlineMode()
            let query = "\(item.title) \(item.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                DispatchQueue.main.async {
                    StatusItemManager.shared?.mainViewController.playSearchQuery(query)
                }
            }
        }
    }
}

/// "Suggested for you": blends YouTube Music radios seeded from recent and liked songs.
public final class RecommendationEngine {
    public static let shared = RecommendationEngine()

    private var cached: [YTMClient.Track] = []
    private var cachedAt: Date?
    private var cachedRevision: Int = -1
    private var seedCursor: Int = 0
    private var recentlyShownIds: [String] = []
    private var isLoading = false

    public private(set) var tasteRevision: Int = 0

    public func bumpTasteRevision() {
        tasteRevision += 1
    }

    private init() {}

    private let hiddenKey = "MooziacHiddenSuggestions"

    public func isHidden(videoId: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []).contains(videoId)
    }

    /// "Not Interested": the song is never suggested again.
    public func hide(videoId: String) {
        guard !videoId.isEmpty, !isHidden(videoId: videoId) else { return }
        let hidden = UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []
        UserDefaults.standard.set(hidden + [videoId], forKey: hiddenKey)
        tasteRevision += 1
    }

    /// Call on the main thread; `completion` also runs on the main thread.
    /// Mirrors Android RoidMooziac's tasteRevision + rotating seedCursor so Home stays fresh.
    public func suggestions(force: Bool, limit: Int = 20, completion: @escaping ([YTMClient.Track]) -> Void) {
        let rev = tasteRevision
        if !force, cachedRevision == rev, !cached.isEmpty,
           let cachedAt, Date().timeIntervalSince(cachedAt) < 180 {
            completion(cached)
            return
        }
        guard !isLoading else { return }

        // Build a pool of up to 20 recent unique-artist tracks + liked songs, rotating via seedCursor.
        let history = HistoryManager.shared.fetchHistory(limit: 120)
        var historyPool: [String] = []
        var seedArtists = Set<String>()
        for item in history {
            guard let id = item.ytVideoId, id.count == 11,
                  seedArtists.insert(item.artist.lowercased()).inserted else { continue }
            historyPool.append(id)
            if historyPool.count >= 20 { break }
        }
        let likedPool = LikedSongsManager.shared.fetchLikedSongs()
            .map(\.videoId)
            .filter { $0.count == 11 && !historyPool.contains($0) }

        var seeds: [String] = []
        if !historyPool.isEmpty {
            let start = seedCursor % historyPool.count
            for offset in 0..<min(3, historyPool.count) {
                seeds.append(historyPool[(start + offset) % historyPool.count])
            }
        }
        if !likedPool.isEmpty {
            let likedStart = seedCursor % likedPool.count
            seeds.append(likedPool[likedStart])
        }
        guard !seeds.isEmpty else {
            completion([])
            return
        }
        seedCursor = (seedCursor + 1) % max(1, max(historyPool.count, likedPool.count))

        isLoading = true
        let group = DispatchGroup()
        var radios: [[YTMClient.Track]] = []
        for seed in seeds {
            group.enter()
            YTMClient.shared.radioTracks(seedVideoId: seed) { tracks in
                DispatchQueue.main.async {
                    radios.append(tracks)
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            self.isLoading = false

            // Songs ranked high, or suggested by several seeds, score highest.
            // Soft-penalize recently shown suggestions so every refresh brings new picks.
            let played = Set(history.prefix(40).compactMap { $0.ytVideoId })
            let recentSet = Set(self.recentlyShownIds)
            var scores: [String: Double] = [:]
            var tracks: [String: YTMClient.Track] = [:]
            for radio in radios {
                for (rank, track) in radio.enumerated() where !played.contains(track.videoId) && !self.isHidden(videoId: track.videoId) {
                    var weight = 1.0 / Double(rank + 3)
                    if recentSet.contains(track.videoId) { weight *= 0.35 }
                    scores[track.videoId, default: 0] += weight
                    tracks[track.videoId] = track
                }
            }

            // No repeated titles and at most two songs per artist.
            var picked: [YTMClient.Track] = []
            var titles = Set<String>()
            var perArtist: [String: Int] = [:]
            for (id, _) in scores.sorted(by: { $0.value > $1.value }) {
                guard let track = tracks[id],
                      perArtist[track.artist.lowercased(), default: 0] < 2,
                      titles.insert(track.title.lowercased()).inserted else { continue }
                perArtist[track.artist.lowercased(), default: 0] += 1
                picked.append(track)
                if picked.count == limit { break }
            }

            // A failed fetch keeps the previous list and retries next time.
            if !picked.isEmpty {
                self.cached = picked
                self.cachedAt = Date()
                self.cachedRevision = rev
                self.recentlyShownIds.append(contentsOf: picked.map(\.videoId))
                if self.recentlyShownIds.count > 60 {
                    self.recentlyShownIds.removeFirst(self.recentlyShownIds.count - 60)
                }
            }
            completion(self.cached)
        }
    }
}
