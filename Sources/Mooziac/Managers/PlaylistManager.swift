import AppKit
import Foundation

public struct PlaylistLibraryIndex {
    public let byFilePath: [String: LocalTrack]
    public let byVideoId: [String: LocalTrack]
    public let byId: [String: LocalTrack]

    public init(tracks: [LocalTrack]) {
        var paths: [String: LocalTrack] = [:]
        var vids: [String: LocalTrack] = [:]
        var ids: [String: LocalTrack] = [:]
        for track in tracks {
            paths[track.fileURL.path] = track
            ids[track.id] = track
            if let vid = track.ytVideoId, !vid.isEmpty {
                vids[vid] = track
            }
        }
        byFilePath = paths
        byVideoId = vids
        byId = ids
    }
}

public enum PlaylistSortMode: String, CaseIterable {
    case custom
    case title
    case artist
    case duration
    case dateAdded

    public var displayName: String {
        switch self {
        case .custom: return "Custom Order"
        case .title: return "Title (A–Z)"
        case .artist: return "Artist (A–Z)"
        case .duration: return "Duration"
        case .dateAdded: return "Date Added (Newest)"
        }
    }
}

public final class PlaylistManager: NSObject {

    public static let shared = PlaylistManager()

    public enum PlaylistItemSource {
        case local(LocalTrack)
        case online(videoId: String)
        case unavailable
    }

    public struct PlaylistPlayResult {
        public let started: Bool
        public let localCount: Int
        public let onlineOnlyCount: Int
        public let unavailableCount: Int
        public let message: String
    }

    public static func metaFor(playlistName: String) -> (emoji: String, icon: String, color: NSColor) {
        return ("", "music.note.list", NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0))
    }

    public static func iconAndColorFor(playlistName: String) -> (icon: String, color: NSColor) {
        return ("music.note.list", NSColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0))
    }

    private var _libraryIndex: PlaylistLibraryIndex?
    private let indexLock = NSLock()
    private var summaryCache: [String: (countText: String, durationText: String)] = [:]
    private let summaryCacheLock = NSLock()

    private func libraryIndex() -> PlaylistLibraryIndex {
        indexLock.lock()
        defer { indexLock.unlock() }
        if let idx = _libraryIndex { return idx }
        let idx = PlaylistLibraryIndex(tracks: LocalLibraryManager.shared.allTracks)
        _libraryIndex = idx
        return idx
    }

    private func invalidateLibraryIndex() {
        indexLock.lock()
        _libraryIndex = nil
        indexLock.unlock()
    }

    public func invalidateSummary(for playlistID: String) {
        summaryCacheLock.lock()
        summaryCache.removeValue(forKey: playlistID)
        summaryCacheLock.unlock()
    }

    public func invalidateAllSummariesPublic() {
        invalidateAllSummaries()
    }

    public func handleAccountDidChange() {
        invalidateAllSummaries()
    }

    private func invalidateAllSummaries() {
        summaryCacheLock.lock()
        summaryCache.removeAll()
        summaryCacheLock.unlock()
    }

    /// Marks a playlist as needing a push if it is linked to a YouTube Music
    /// playlist. Pure local playlists are left untouched.
    private func markSyncedDirtyIfNeeded(playlistID: String) {
        guard let pl = LocalDatabaseManager.shared.fetchPlaylists().first(where: { $0.id == playlistID }),
              pl.ytPlaylistId != nil else { return }
        LocalDatabaseManager.shared.markPlaylistDirty(playlistID: playlistID)
    }

    private override init() {
        super.init()
        cleanPresetPlaylistsOnceIfNeeded()
        NotificationCenter.default.addObserver(forName: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil, queue: .main) { [weak self] _ in
            self?.invalidateLibraryIndex()
            self?.invalidateAllSummaries()
        }
    }

    private func cleanPresetPlaylistsOnceIfNeeded() {
        let key = "Mooziac_CleanedPresetPlaylists_v1"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            let presetNames: Set<String> = [
                "chill vibes", "workout & gym", "night drive", "deep focus",
                "lo-fi beats", "top hits", "rock & indie", "rainy acoustic",
                "morning energy", "relax & sleep", "party & dance"
            ]
            let existing = LocalDatabaseManager.shared.fetchPlaylists()
            for pl in existing {
                if presetNames.contains(pl.name.lowercased()) && pl.itemCount == 0 {
                    LocalDatabaseManager.shared.deletePlaylist(id: pl.id)
                }
            }
        }
    }

    // MARK: - Playlist CRUD

    public func fetchPlaylists() -> [PlaylistRecord] {
        return LocalDatabaseManager.shared.fetchPlaylists()
    }

    public func fetchSmartPlaylists() -> [PlaylistRecord] {
        let now = Date().timeIntervalSince1970
        let allLocal = LocalLibraryManager.shared.allTracks
        let likedCount = fetchMergedLikedPlaylistItems(smartID: "smart_liked_songs").count
        let recentlyAddedCount = fetchMergedRecentlyAddedItems(smartID: "smart_recently_added").count
        let historyCount = min(50, HistoryManager.shared.fetchHistory(limit: 50, offset: 0).count)

        return [
            PlaylistRecord(
                id: "smart_liked_songs",
                name: "Liked Songs",
                createdAt: now,
                updatedAt: now,
                itemCount: likedCount,
                descriptionText: "Songs you've liked",
                isSmart: true,
                smartRule: "liked_songs"
            ),
            PlaylistRecord(
                id: "smart_recently_added",
                name: "Recently Added",
                createdAt: now,
                updatedAt: now,
                itemCount: recentlyAddedCount,
                descriptionText: "Latest songs added to your library",
                isSmart: true,
                smartRule: "recently_added"
            ),
            PlaylistRecord(
                id: "smart_recently_played",
                name: "Recently Played",
                createdAt: now,
                updatedAt: now,
                itemCount: historyCount,
                descriptionText: "Last 50 tracks you listened to",
                isSmart: true,
                smartRule: "recently_played"
            ),
            PlaylistRecord(
                id: "smart_offline_ready",
                name: "Offline Library",
                createdAt: now,
                updatedAt: now,
                itemCount: allLocal.count,
                descriptionText: "All downloaded & local tracks",
                isSmart: true,
                smartRule: "offline_ready"
            )
        ]
    }

    private func notifyPlaylistsChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaylistsUpdated"), object: nil)
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil)
        }
    }

    @discardableResult
    public func createPlaylist(name: String) -> String? {
        let id = LocalDatabaseManager.shared.createPlaylist(name: name)
        if let id = id {
            invalidateSummary(for: id)
            notifyPlaylistsChanged()
        }
        return id
    }

    public func renamePlaylist(id: String, name: String) {
        LocalDatabaseManager.shared.renamePlaylist(id: id, name: name)
        markSyncedDirtyIfNeeded(playlistID: id)
        invalidateSummary(for: id)
        notifyPlaylistsChanged()
    }

    public func updatePlaylistMetadata(id: String, name: String, descriptionText: String, artworkPath: String, privacyStatus: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        LocalDatabaseManager.shared.updatePlaylistMetadata(
            id: id,
            name: cleanName,
            descriptionText: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            artworkPath: artworkPath.trimmingCharacters(in: .whitespacesAndNewlines),
            privacyStatus: privacyStatus
        )
        markSyncedDirtyIfNeeded(playlistID: id)
        invalidateSummary(for: id)
        notifyPlaylistsChanged()
    }

    public func setSortMode(_ mode: PlaylistSortMode, for playlistID: String) {
        LocalDatabaseManager.shared.setPlaylistSortMode(id: playlistID, sortMode: mode.rawValue)
        notifyPlaylistsChanged()
    }

    public func deletePlaylist(id: String, deleteFromYTM: Bool = false) {
        if deleteFromYTM,
           let pl = LocalDatabaseManager.shared.fetchPlaylists().first(where: { $0.id == id }),
           let ytId = pl.ytPlaylistId, !ytId.isEmpty {
            LocalDatabaseManager.shared.recordSyncTombstone(entityType: "playlist", ytPlaylistId: ytId)
        }
        LocalDatabaseManager.shared.deletePlaylist(id: id)
        invalidateSummary(for: id)
        notifyPlaylistsChanged()
    }

    @discardableResult
    public func duplicatePlaylist(id: String, newName: String? = nil) -> String? {
        guard let source = fetchPlaylists().first(where: { $0.id == id }) else { return nil }
        let targetName = (newName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "\(source.name) Copy"
        guard let newID = LocalDatabaseManager.shared.createPlaylist(name: targetName) else { return nil }

        let sourceItems = fetchPlaylistItems(playlistID: id)
        let copied = sourceItems.enumerated().map { idx, item in
            PlaylistItemRecord(
                playlistID: newID,
                sortOrder: idx,
                refType: item.refType,
                refID: item.refID,
                ytVideoId: item.ytVideoId,
                title: item.title,
                artist: item.artist,
                artworkUrl: item.artworkUrl,
                duration: item.duration,
                isLiked: item.isLiked
            )
        }
        LocalDatabaseManager.shared.replacePlaylistItems(playlistID: newID, items: copied)
        LocalDatabaseManager.shared.updatePlaylistMetadata(
            id: newID,
            name: targetName,
            descriptionText: source.descriptionText,
            artworkPath: source.artworkPath,
            privacyStatus: source.privacyStatus
        )
        invalidateSummary(for: newID)
        notifyPlaylistsChanged()
        return newID
    }

    @discardableResult
    public func mergePlaylists(sourceID: String, into targetID: String) -> Int {
        guard sourceID != targetID else { return 0 }
        let sourceItems = fetchPlaylistItems(playlistID: sourceID)
        let added = copyItems(sourceItems, to: targetID)
        return added
    }

    // MARK: - Folders
    public func fetchFolders() -> [PlaylistFolderRecord] {
        LocalDatabaseManager.shared.fetchPlaylistFolders()
    }

    @discardableResult
    public func createFolder(name: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let id = LocalDatabaseManager.shared.createPlaylistFolder(name: clean)
        if id != nil { notifyPlaylistsChanged() }
        return id
    }

    public func renameFolder(id: String, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        LocalDatabaseManager.shared.renamePlaylistFolder(id: id, name: clean)
        notifyPlaylistsChanged()
    }

    public func deleteFolder(id: String) {
        LocalDatabaseManager.shared.deletePlaylistFolder(id: id)
        notifyPlaylistsChanged()
    }

    public func movePlaylist(id: String, toFolder folderID: String?) {
        LocalDatabaseManager.shared.setPlaylistFolder(id: id, folderId: folderID)
        notifyPlaylistsChanged()
    }

    // MARK: - Items

    public func fetchPlaylistItems(playlistID: String) -> [PlaylistItemRecord] {
        if playlistID.hasPrefix("smart_") {
            return fetchSmartPlaylistItems(smartID: playlistID)
        }
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        guard let pl = LocalDatabaseManager.shared.fetchPlaylists().first(where: { $0.id == playlistID }),
              let sortMode = PlaylistSortMode(rawValue: pl.sortMode),
              sortMode != .custom else {
            return items
        }
        return sortItems(items, by: sortMode)
    }

    private func fetchMergedLikedPlaylistItems(smartID: String) -> [PlaylistItemRecord] {
        var result: [PlaylistItemRecord] = []
        var seen = Set<String>()

        let likedRecords = LikedSongsManager.shared.fetchLikedSongs()
        for rec in likedRecords {
            let key = rec.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let isLocal = rec.sourceType == "local" || FileManager.default.fileExists(atPath: key)
            result.append(PlaylistItemRecord(
                id: "smart-liked-\(key)",
                playlistID: smartID,
                sortOrder: result.count,
                refType: isLocal ? "local" : "yt",
                refID: key,
                ytVideoId: isLocal ? nil : key,
                title: rec.title.isEmpty ? "Unknown Title" : rec.title,
                artist: rec.artist,
                artworkUrl: rec.artworkUrl,
                duration: PlaylistManager.formattedDuration(rec.duration),
                isLiked: true,
                dateAdded: rec.dateLiked
            ))
        }

        let likedLocal = LocalLibraryManager.shared.allTracks
            .filter(\.isLiked)
            .sorted { $0.dateAdded > $1.dateAdded }
        for t in likedLocal {
            let pathKey = t.fileURL.path
            let vidKey = t.ytVideoId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if seen.contains(pathKey) || seen.contains(t.id) || (!vidKey.isEmpty && seen.contains(vidKey)) {
                continue
            }
            seen.insert(pathKey)
            seen.insert(t.id)
            if !vidKey.isEmpty { seen.insert(vidKey) }
            result.append(PlaylistItemRecord(
                id: "smart-liked-local-\(t.id)",
                playlistID: smartID,
                sortOrder: result.count,
                refType: "local",
                refID: pathKey,
                ytVideoId: t.ytVideoId,
                title: t.title,
                artist: t.artist,
                artworkUrl: t.artworkURL?.path ?? "",
                duration: PlaylistManager.formattedDuration(t.duration),
                isLiked: true,
                dateAdded: t.dateAdded.timeIntervalSince1970
            ))
        }

        return result
    }

    private func fetchMergedRecentlyAddedItems(smartID: String) -> [PlaylistItemRecord] {
        var candidates: [PlaylistItemRecord] = []

        // 1. Local library tracks
        for t in LocalLibraryManager.shared.allTracks {
            candidates.append(PlaylistItemRecord(
                id: "smart-recent-local-\(t.id)",
                playlistID: smartID,
                sortOrder: 0,
                refType: "local",
                refID: t.fileURL.path,
                ytVideoId: t.ytVideoId,
                title: t.title,
                artist: t.artist,
                artworkUrl: t.artworkURL?.path ?? "",
                duration: PlaylistManager.formattedDuration(t.duration),
                isLiked: t.isLiked,
                dateAdded: t.dateAdded.timeIntervalSince1970
            ))
        }

        // 2. Liked songs (online & local)
        candidates.append(contentsOf: fetchMergedLikedPlaylistItems(smartID: smartID))

        // 3. Items added to user playlists
        for pl in fetchPlaylists() where !pl.isSmart {
            for item in LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: pl.id) {
                candidates.append(PlaylistItemRecord(
                    id: "smart-recent-pl-\(item.id)",
                    playlistID: smartID,
                    sortOrder: 0,
                    refType: item.refType,
                    refID: item.refID,
                    ytVideoId: item.ytVideoId,
                    ytSetVideoId: item.ytSetVideoId,
                    title: item.title,
                    artist: item.artist,
                    artworkUrl: item.artworkUrl,
                    duration: item.duration,
                    isLiked: item.isLiked,
                    dateAdded: item.dateAdded
                ))
            }
        }

        let sorted = candidates.sorted { $0.dateAdded > $1.dateAdded }
        var seen = Set<String>()
        var deduped: [PlaylistItemRecord] = []
        for item in sorted {
            let key: String
            if let vid = item.ytVideoId, !vid.isEmpty {
                key = "yt:\(vid)"
            } else if !item.refID.isEmpty {
                key = "\(item.refType):\(item.refID)"
            } else {
                key = "\(item.title.lowercased())|\(item.artist.lowercased())"
            }
            guard seen.insert(key).inserted else { continue }
            deduped.append(PlaylistItemRecord(
                id: item.id,
                playlistID: smartID,
                sortOrder: deduped.count,
                refType: item.refType,
                refID: item.refID,
                ytVideoId: item.ytVideoId,
                ytSetVideoId: item.ytSetVideoId,
                title: item.title,
                artist: item.artist,
                artworkUrl: item.artworkUrl,
                duration: item.duration,
                isLiked: item.isLiked,
                dateAdded: item.dateAdded
            ))
            if deduped.count >= 50 { break }
        }
        return deduped
    }

    private func fetchSmartPlaylistItems(smartID: String) -> [PlaylistItemRecord] {
        let tracks = LocalLibraryManager.shared.allTracks
        switch smartID {
        case "smart_liked_songs":
            return fetchMergedLikedPlaylistItems(smartID: smartID)
        case "smart_recently_added":
            return fetchMergedRecentlyAddedItems(smartID: smartID)
        case "smart_recently_played":
            let history = HistoryManager.shared.fetchHistory(limit: 50, offset: 0)
            return history.enumerated().map { idx, h in
                let isLocal = h.sourceType == "local" || (h.filePath != nil && !h.filePath!.isEmpty)
                return PlaylistItemRecord(
                    id: "smart-hist-\(h.id)",
                    playlistID: smartID,
                    sortOrder: idx,
                    refType: isLocal ? "local" : "yt",
                    refID: isLocal ? (h.filePath ?? h.id) : (h.ytVideoId ?? h.id),
                    ytVideoId: h.ytVideoId,
                    title: h.title,
                    artist: h.artist,
                    artworkUrl: h.artworkUrl,
                    duration: PlaylistManager.formattedDuration(h.duration),
                    isLiked: false,
                    dateAdded: h.playedAt
                )
            }
        case "smart_offline_ready":
            return tracks.enumerated().map { idx, t in
                PlaylistItemRecord(
                    id: "smart-off-\(t.id)",
                    playlistID: smartID,
                    sortOrder: idx,
                    refType: "local",
                    refID: t.fileURL.path,
                    ytVideoId: t.ytVideoId,
                    title: t.title,
                    artist: t.artist,
                    artworkUrl: t.artworkURL?.path ?? "",
                    duration: PlaylistManager.formattedDuration(t.duration),
                    isLiked: t.isLiked,
                    dateAdded: t.dateAdded.timeIntervalSince1970
                )
            }
        default:
            return []
        }
    }

    public func sortItems(_ items: [PlaylistItemRecord], by mode: PlaylistSortMode) -> [PlaylistItemRecord] {
        switch mode {
        case .custom:
            return items.sorted { $0.sortOrder < $1.sortOrder }
        case .title:
            return items.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return items.sorted {
                let cmp = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if cmp == .orderedSame {
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return cmp == .orderedAscending
            }
        case .duration:
            return items.sorted { parseDurationSeconds($0.duration) < parseDurationSeconds($1.duration) }
        case .dateAdded:
            return items.sorted { $0.dateAdded > $1.dateAdded }
        }
    }

    private func parseDurationSeconds(_ string: String) -> Int {
        let parts = string.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return parts.first ?? 0
    }

    public func exportDocument(for playlist: PlaylistRecord) -> PlaylistFileCodec.Document {
        let items = fetchPlaylistItems(playlistID: playlist.id)
        let tracks = items.compactMap { item -> PlaylistFileCodec.Track? in
            if item.refType == "local" {
                return PlaylistFileCodec.Track(path: item.refID, title: item.title, artist: item.artist)
            }
            let vid = (item.ytVideoId?.isEmpty == false) ? item.ytVideoId! : item.refID
            guard !vid.isEmpty else { return nil }
            return PlaylistFileCodec.Track(
                path: "https://music.youtube.com/watch?v=\(vid)",
                title: item.title,
                artist: item.artist,
                ytVideoId: vid
            )
        }
        return PlaylistFileCodec.Document(name: playlist.name, tracks: tracks)
    }

    /// Imports a playlist file as a new playlist without copying or moving its audio files.
    @discardableResult
    public func importPlaylistFile(_ document: PlaylistFileCodec.Document) -> String? {
        let name = document.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !document.tracks.isEmpty,
              let playlistID = createPlaylist(name: name) else { return nil }

        let index = libraryIndex()
        let items = document.tracks.enumerated().map { order, track -> PlaylistItemRecord in
            if let vid = track.ytVideoId, !vid.isEmpty {
                let localMatch = index.byVideoId[vid]
                if let local = localMatch {
                    return PlaylistItemRecord(
                        playlistID: playlistID,
                        sortOrder: order,
                        refType: "local",
                        refID: local.fileURL.path,
                        ytVideoId: vid,
                        title: track.title.isEmpty ? local.title : track.title,
                        artist: track.artist.isEmpty ? local.artist : track.artist,
                        artworkUrl: local.artworkURL?.path ?? "",
                        duration: PlaylistManager.formattedDuration(local.duration),
                        isLiked: local.isLiked
                    )
                }
                return PlaylistItemRecord(
                    playlistID: playlistID,
                    sortOrder: order,
                    refType: "yt",
                    refID: vid,
                    ytVideoId: vid,
                    title: track.title.isEmpty ? "YouTube Track" : track.title,
                    artist: track.artist,
                    artworkUrl: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
                )
            }

            let known = index.byFilePath[track.path]
            let resolvedTitle: String
            if !track.title.isEmpty {
                resolvedTitle = track.title
            } else if let knownTitle = known?.title, !knownTitle.isEmpty {
                resolvedTitle = knownTitle
            } else {
                resolvedTitle = URL(fileURLWithPath: track.path).deletingPathExtension().lastPathComponent
            }

            let resolvedArtist = !track.artist.isEmpty ? track.artist : (known?.artist ?? "")
            let resolvedDuration = (known != nil && known!.duration > 0) ? PlaylistManager.formattedDuration(known!.duration) : ""
            let resolvedArtwork = known?.artworkURL?.path ?? ""
            let resolvedYtId = known?.ytVideoId
            let isLiked = known?.isLiked ?? false

            return PlaylistItemRecord(
                playlistID: playlistID,
                sortOrder: order,
                refType: "local",
                refID: track.path,
                ytVideoId: resolvedYtId,
                title: resolvedTitle,
                artist: resolvedArtist,
                artworkUrl: resolvedArtwork,
                duration: resolvedDuration,
                isLiked: isLiked
            )
        }
        LocalDatabaseManager.shared.replacePlaylistItems(playlistID: playlistID, items: items)
        invalidateSummary(for: playlistID)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaylistsUpdated"), object: nil)
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil)
        }
        return playlistID
    }

    public func appendPlaylistItem(_ item: PlaylistItemRecord, to playlistID: String) {
        LocalDatabaseManager.shared.appendPlaylistItem(item)
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaylistsUpdated"), object: nil)
        }
    }

    public func removeItem(itemID: String, from playlistID: String) {
        removeItems(itemIDs: [itemID], from: playlistID)
    }

    public func removeItems(itemIDs: [String], from playlistID: String) {
        guard !itemIDs.isEmpty, !playlistID.hasPrefix("smart_") else { return }
        let playlist = LocalDatabaseManager.shared.fetchPlaylists().first(where: { $0.id == playlistID })
        let existingItems = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let idSet = Set(itemIDs)

        for item in existingItems where idSet.contains(item.id) {
            if let ytPid = playlist?.ytPlaylistId, !ytPid.isEmpty, let vid = item.ytVideoId, !vid.isEmpty {
                LocalDatabaseManager.shared.recordSyncTombstone(
                    entityType: "item",
                    ytPlaylistId: ytPid,
                    ytVideoId: vid,
                    ytSetVideoId: item.ytSetVideoId
                )
            }
            LocalDatabaseManager.shared.removePlaylistItem(itemID: item.id, playlistID: playlistID)
        }

        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        if var ctx = activeContext, ctx.playlistID == playlistID {
            let currentItem = (ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex] : nil
            let newItems = fetchPlaylistItems(playlistID: playlistID)
            ctx.items = newItems
            if let current = currentItem, let newIdx = newItems.firstIndex(where: { $0.id == current.id }) {
                ctx.currentIndex = newIdx
            } else if ctx.currentIndex >= newItems.count {
                ctx.currentIndex = max(0, newItems.count - 1)
            }
            rebuildLocalQueue(for: &ctx)
            activeContext = ctx
        }
    }

    @discardableResult
    public func copyItems(_ items: [PlaylistItemRecord], to targetPlaylistID: String) -> Int {
        guard !targetPlaylistID.hasPrefix("smart_") else { return 0 }
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: targetPlaylistID)
        var nextOrder = existing.count
        var added = 0
        for item in items {
            let isDuplicate = existing.contains(where: {
                ($0.refID == item.refID && !item.refID.isEmpty) ||
                (item.ytVideoId != nil && !item.ytVideoId!.isEmpty && $0.ytVideoId == item.ytVideoId) ||
                (!item.title.isEmpty && $0.title.lowercased() == item.title.lowercased() && $0.artist.lowercased() == item.artist.lowercased())
            })
            if isDuplicate { continue }
            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                playlistID: targetPlaylistID,
                sortOrder: nextOrder,
                refType: item.refType,
                refID: item.refID,
                ytVideoId: item.ytVideoId,
                title: item.title,
                artist: item.artist,
                artworkUrl: item.artworkUrl,
                duration: item.duration,
                isLiked: item.isLiked
            ))
            nextOrder += 1
            added += 1
        }
        if added > 0 {
            markSyncedDirtyIfNeeded(playlistID: targetPlaylistID)
            invalidateSummary(for: targetPlaylistID)
            notifyPlaylistsChanged()
        }
        return added
    }

    public func reorderItems(playlistID: String, orderedItemIDs: [String]) {
        if playlistID != "liked_songs" && playlistID != "downloads" && !playlistID.hasPrefix("smart_") {
            LocalDatabaseManager.shared.setPlaylistSortMode(id: playlistID, sortMode: PlaylistSortMode.custom.rawValue)
            LocalDatabaseManager.shared.reorderPlaylistItems(playlistID: playlistID, orderedItemIDs: orderedItemIDs)
            markSyncedDirtyIfNeeded(playlistID: playlistID)
            invalidateSummary(for: playlistID)
        } else if playlistID == "liked_songs" {
            UserDefaults.standard.set(orderedItemIDs, forKey: "MooziacLikedSongsCustomOrder")
        } else if playlistID == "downloads" {
            UserDefaults.standard.set(orderedItemIDs, forKey: "MooziacDownloadsCustomOrder")
        }

        if var ctx = activeContext, ctx.playlistID == playlistID {
            let anchorID: String?
            if let existingAnchor = currentAnchorTrackID {
                anchorID = existingAnchor
            } else if NowPlayingManager.shared.engineMode == .offline {
                if let local = NativeAudioPlayer.shared.currentTrack {
                    anchorID = ctx.items.first(where: {
                        if case .local(let t) = resolve($0) {
                            return t.id == local.id || t.fileURL == local.fileURL
                        }
                        return false
                    })?.id ?? ((ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex].id : nil)
                } else {
                    anchorID = (ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex].id : nil
                }
            } else {
                let vid = NowPlayingManager.shared.currentState.videoId
                if !vid.isEmpty {
                    anchorID = ctx.items.first(where: {
                        ($0.ytVideoId != nil && $0.ytVideoId == vid) || $0.refID == vid
                    })?.id ?? ((ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex].id : nil)
                } else {
                    anchorID = (ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex].id : nil
                }
            }

            var itemMap: [String: PlaylistItemRecord] = [:]
            itemMap.reserveCapacity(ctx.items.count)
            for item in ctx.items {
                itemMap[item.id] = item
                if !item.refID.isEmpty { itemMap[item.refID] = item }
                if let vid = item.ytVideoId, !vid.isEmpty { itemMap[vid] = item }
            }

            var reorderedItems: [PlaylistItemRecord] = []
            reorderedItems.reserveCapacity(orderedItemIDs.count)
            var seen = Set<String>()
            for id in orderedItemIDs {
                if let it = itemMap[id], !seen.contains(it.id) {
                    seen.insert(it.id)
                    reorderedItems.append(it)
                }
            }
            for item in ctx.items {
                if !seen.contains(item.id) {
                    seen.insert(item.id)
                    reorderedItems.append(item)
                }
            }

            if reorderedItems.count == ctx.items.count {
                ctx.items = reorderedItems
            } else if playlistID != "liked_songs" && playlistID != "downloads" {
                ctx.items = fetchPlaylistItems(playlistID: playlistID)
            }

            if let aID = anchorID, let newIdx = ctx.items.firstIndex(where: {
                $0.id == aID || $0.refID == aID || (aID.count == 11 && $0.ytVideoId == aID)
            }) {
                ctx.currentIndex = newIdx
                currentAnchorTrackID = ctx.items[newIdx].id
            } else if !ctx.items.isEmpty {
                ctx.currentIndex = max(0, min(ctx.currentIndex, ctx.items.count - 1))
                currentAnchorTrackID = ctx.items[ctx.currentIndex].id
            }

            rebuildLocalQueue(for: &ctx)
            activeContext = ctx

            if NowPlayingManager.shared.engineMode == .offline && !ctx.localQueue.isEmpty {
                NativeAudioPlayer.shared.updateQueueOrder(newOrder: ctx.localQueue)
            }
        }
    }

    public func appendLocalTracks(_ tracks: [LocalTrack], to playlistID: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        var nextOrder = existing.count
        for track in tracks {
            let refID = track.fileURL.path
            if existing.contains(where: { $0.refType == "local" && $0.refID == refID }) {
                continue
            }
            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                playlistID: playlistID,
                sortOrder: nextOrder,
                refType: "local",
                refID: refID,
                ytVideoId: track.ytVideoId,
                title: track.title,
                artist: track.artist,
                artworkUrl: track.artworkURL?.path ?? "",
                duration: PlaylistManager.formattedDuration(track.duration),
                isLiked: track.isLiked
            ))
            nextOrder += 1
        }
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
    }

    @discardableResult
    public func appendTrack(to playlistID: String, track: LocalTrack) -> (success: Bool, message: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let refID = track.fileURL.path
        if existing.contains(where: {
            ($0.refType == "local" && ($0.refID == refID || $0.refID == track.id)) ||
            (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
            (!$0.title.isEmpty && $0.title.lowercased() == track.title.lowercased())
        }) {
            return (false, "Already in playlist")
        }
        LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
            playlistID: playlistID,
            sortOrder: existing.count,
            refType: "local",
            refID: refID,
            ytVideoId: track.ytVideoId,
            title: track.title,
            artist: track.artist,
            artworkUrl: track.artworkURL?.path ?? "",
            duration: PlaylistManager.formattedDuration(track.duration),
            isLiked: track.isLiked
        ))
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        return (true, "Added \"\(track.title)\" to playlist")
    }

    @discardableResult
    public func appendHistoryItem(to playlistID: String, item: HistoryRecord) -> (success: Bool, message: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let isLocal = item.sourceType == "local" || (item.filePath != nil && !item.filePath!.isEmpty)
        let refType = isLocal ? "local" : "yt"
        let refID = isLocal ? (item.filePath ?? item.id) : (item.ytVideoId ?? item.id)

        if existing.contains(where: {
            ($0.refID == refID) ||
            (item.ytVideoId != nil && !item.ytVideoId!.isEmpty && $0.ytVideoId == item.ytVideoId) ||
            (!item.title.isEmpty && $0.title.lowercased() == item.title.lowercased() && $0.artist.lowercased() == item.artist.lowercased())
        }) {
            return (false, "Already in playlist")
        }

        let playlistItem = PlaylistItemRecord(
            playlistID: playlistID,
            sortOrder: existing.count,
            refType: refType,
            refID: refID,
            ytVideoId: item.ytVideoId,
            title: item.title,
            artist: item.artist,
            artworkUrl: item.artworkUrl,
            duration: "",
            isLiked: false
        )
        LocalDatabaseManager.shared.appendPlaylistItem(playlistItem)
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        return (true, "Added \"\(item.title)\" to playlist")
    }

    @discardableResult
    public func appendLikedSong(to playlistID: String, record: LikedSongRecord) -> (success: Bool, message: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let isLocal = LocalLibraryManager.shared.allTracks.first(where: {
            if let v = $0.ytVideoId, !v.isEmpty, v == record.videoId { return true }
            return $0.fileURL.path == record.videoId
        })
        
        let refType = (isLocal != nil) ? "local" : "yt"
        let refID = isLocal != nil ? (isLocal?.fileURL.path ?? record.videoId) : record.videoId

        if existing.contains(where: {
            ($0.refID == refID) ||
            (!record.videoId.isEmpty && $0.ytVideoId == record.videoId) ||
            (!record.title.isEmpty && $0.title.lowercased() == record.title.lowercased() && $0.artist.lowercased() == record.artist.lowercased())
        }) {
            return (false, "Already in playlist")
        }

        let item = PlaylistItemRecord(
            playlistID: playlistID,
            sortOrder: existing.count,
            refType: refType,
            refID: refID,
            ytVideoId: record.videoId.isEmpty ? nil : record.videoId,
            title: record.title,
            artist: record.artist,
            artworkUrl: record.artworkUrl,
            duration: "",
            isLiked: true
        )
        LocalDatabaseManager.shared.appendPlaylistItem(item)
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        return (true, "Added \"\(record.title)\" to playlist")
    }

    @discardableResult
    public func appendYouTubeTrack(to playlistID: String, track: YTMClient.Track) -> (success: Bool, message: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        if existing.contains(where: {
            (!track.videoId.isEmpty && ($0.refID == track.videoId || $0.ytVideoId == track.videoId)) ||
            (!track.title.isEmpty && $0.title.lowercased() == track.title.lowercased() && $0.artist.lowercased() == track.artist.lowercased())
        }) {
            return (false, "Already in playlist")
        }

        let item = PlaylistItemRecord(
            playlistID: playlistID,
            sortOrder: existing.count,
            refType: "yt",
            refID: track.videoId,
            ytVideoId: track.videoId.isEmpty ? nil : track.videoId,
            title: track.title,
            artist: track.artist,
            artworkUrl: track.artworkUrl,
            duration: track.duration,
            isLiked: false
        )
        LocalDatabaseManager.shared.appendPlaylistItem(item)
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        return (true, "Added \"\(track.title)\" to playlist")
    }

    // MARK: - Capture Current Online Queue into a Playlist

    public func createPlaylistFromCurrentQueue(name: String, completion: @escaping (String?, Int) -> Void) {
        NowPlayingManager.shared.fetchUpNextSnapshot { snapshot in
            guard let playlistID = LocalDatabaseManager.shared.createPlaylist(name: name) else {
                completion(nil, 0)
                return
            }
            let items = snapshot.items.enumerated().map { index, item -> PlaylistItemRecord in
                let videoId = item.videoId.isEmpty ? nil : item.videoId
                return PlaylistItemRecord(
                    playlistID: playlistID,
                    sortOrder: index,
                    refType: "yt",
                    refID: item.videoId,
                    ytVideoId: videoId,
                    title: item.title,
                    artist: item.artist,
                    artworkUrl: item.artworkUrl,
                    duration: item.duration
                )
            }
            LocalDatabaseManager.shared.replacePlaylistItems(playlistID: playlistID, items: items)
            self.invalidateSummary(for: playlistID)
            completion(playlistID, items.count)
        }
    }

    @discardableResult
    public func appendCurrentPlayingTrack(to playlistID: String) -> (success: Bool, message: String) {
        let existing = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)

        // 1. If NativeAudioPlayer has a current track (offline engine or active local playback)
        if let track = NativeAudioPlayer.shared.currentTrack,
           (NowPlayingManager.shared.engineMode == .offline || NowPlayingManager.shared.currentState.title.isEmpty || NowPlayingManager.shared.currentState.title == "Not Playing") {
            let refID = track.fileURL.path
            if existing.contains(where: { 
                ($0.refType == "local" && ($0.refID == refID || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            }) {
                return (false, "Already in playlist")
            }
            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                playlistID: playlistID,
                sortOrder: existing.count,
                refType: "local",
                refID: refID,
                ytVideoId: track.ytVideoId,
                title: track.title,
                artist: track.artist,
                artworkUrl: track.artworkURL?.path ?? "",
                duration: PlaylistManager.formattedDuration(track.duration),
                isLiked: track.isLiked
            ))
            invalidateSummary(for: playlistID)
            markSyncedDirtyIfNeeded(playlistID: playlistID)
            return (true, "Added \"\(track.title)\" to playlist")
        }

        // 2. Online playback from YouTube Music / NowPlaying state
        let state = NowPlayingManager.shared.currentState
        let title = !state.title.isEmpty && state.title != "Not Playing" ? state.title : (UserDefaults.standard.string(forKey: "YTM_lastTitle") ?? "")
        let artist = !state.artist.isEmpty && state.artist != "YouTube Music" ? state.artist : (UserDefaults.standard.string(forKey: "YTM_lastArtist") ?? "")
        let videoId = !state.videoId.isEmpty ? state.videoId : (UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? "")
        let artworkUrl = !state.artworkUrl.isEmpty ? state.artworkUrl : (UserDefaults.standard.string(forKey: "YTM_lastArtwork") ?? "")
        let duration = state.duration > 0 ? PlaylistManager.formattedDuration(state.duration) : ""

        if !title.isEmpty && title != "Not Playing" {
            if !videoId.isEmpty, existing.contains(where: { ($0.refType == "yt" && $0.refID == videoId) || $0.ytVideoId == videoId }) {
                return (false, "Already in playlist")
            }
            if videoId.isEmpty, existing.contains(where: { $0.title.lowercased() == title.lowercased() }) {
                return (false, "Already in playlist")
            }

            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                playlistID: playlistID,
                sortOrder: existing.count,
                refType: "yt",
                refID: videoId.isEmpty ? title : videoId,
                ytVideoId: videoId.isEmpty ? nil : videoId,
                title: title,
                artist: artist,
                artworkUrl: artworkUrl,
                duration: duration
            ))
            invalidateSummary(for: playlistID)
            markSyncedDirtyIfNeeded(playlistID: playlistID)
            return (true, "Added \"\(title)\" to playlist")
        }

        // 3. Fallback to NativeAudioPlayer if title was empty
        if let track = NativeAudioPlayer.shared.currentTrack {
            let refID = track.fileURL.path
            if existing.contains(where: { 
                ($0.refType == "local" && ($0.refID == refID || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            }) {
                return (false, "Already in playlist")
            }
            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                playlistID: playlistID,
                sortOrder: existing.count,
                refType: "local",
                refID: refID,
                ytVideoId: track.ytVideoId,
                title: track.title,
                artist: track.artist,
                artworkUrl: track.artworkURL?.path ?? "",
                duration: PlaylistManager.formattedDuration(track.duration),
                isLiked: track.isLiked
            ))
            invalidateSummary(for: playlistID)
            markSyncedDirtyIfNeeded(playlistID: playlistID)
            return (true, "Added \"\(track.title)\" to playlist")
        }

        return (false, "No song currently playing")
    }

    public func isCurrentTrackInPlaylist(playlistID: String) -> Bool {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)

        if let track = NativeAudioPlayer.shared.currentTrack,
           (NowPlayingManager.shared.engineMode == .offline || NowPlayingManager.shared.currentState.title.isEmpty || NowPlayingManager.shared.currentState.title == "Not Playing") {
            return items.contains(where: { 
                ($0.refType == "local" && ($0.refID == track.fileURL.path || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            })
        }

        let state = NowPlayingManager.shared.currentState
        let videoId = !state.videoId.isEmpty ? state.videoId : (UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? "")
        let title = !state.title.isEmpty ? state.title : (UserDefaults.standard.string(forKey: "YTM_lastTitle") ?? "")
        if !videoId.isEmpty {
            return items.contains(where: { $0.refID == videoId || $0.ytVideoId == videoId })
        }
        if !title.isEmpty && title != "Not Playing" {
            return items.contains(where: { $0.title.lowercased() == title.lowercased() })
        }

        if let track = NativeAudioPlayer.shared.currentTrack {
            return items.contains(where: { 
                ($0.refType == "local" && ($0.refID == track.fileURL.path || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            })
        }
        return false
    }

    public func removeCurrentPlayingTrackFromPlaylist(playlistID: String) -> (removed: Bool, message: String) {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        var found: PlaylistItemRecord?

        if let track = NativeAudioPlayer.shared.currentTrack,
           (NowPlayingManager.shared.engineMode == .offline || NowPlayingManager.shared.currentState.title.isEmpty || NowPlayingManager.shared.currentState.title == "Not Playing") {
            found = items.first(where: { 
                ($0.refType == "local" && ($0.refID == track.fileURL.path || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            })
        }

        if found == nil {
            let state = NowPlayingManager.shared.currentState
            let videoId = !state.videoId.isEmpty ? state.videoId : (UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? "")
            let title = !state.title.isEmpty ? state.title : (UserDefaults.standard.string(forKey: "YTM_lastTitle") ?? "")
            if !videoId.isEmpty {
                found = items.first(where: { $0.refID == videoId || $0.ytVideoId == videoId })
            } else if !title.isEmpty && title != "Not Playing" {
                found = items.first(where: { $0.title.lowercased() == title.lowercased() })
            }
        }

        if found == nil, let track = NativeAudioPlayer.shared.currentTrack {
            found = items.first(where: { 
                ($0.refType == "local" && ($0.refID == track.fileURL.path || $0.refID == track.id)) ||
                (track.ytVideoId != nil && $0.ytVideoId == track.ytVideoId) ||
                ($0.title.lowercased() == track.title.lowercased() && !$0.title.isEmpty)
            })
        }

        guard let item = found else {
            return (false, "Track not found in playlist")
        }
        LocalDatabaseManager.shared.removePlaylistItem(itemID: item.id, playlistID: playlistID)
        markSyncedDirtyIfNeeded(playlistID: playlistID)
        invalidateSummary(for: playlistID)
        return (true, "Removed from playlist")
    }

    public func toggleCurrentPlayingTrack(in playlistID: String) -> (added: Bool, message: String) {
        if isCurrentTrackInPlaylist(playlistID: playlistID) {
            let res = removeCurrentPlayingTrackFromPlaylist(playlistID: playlistID)
            return (false, res.message)
        } else {
            let res = appendCurrentPlayingTrack(to: playlistID)
            return (true, res.message)
        }
    }

    public func playNext(item: PlaylistItemRecord) {
        if ListenTogetherManager.shared.isInRoom {
            enqueueItemInListenTogether(item, playNext: true)
            return
        }
        if var ctx = activeContext {
            // If item is already in queue after currentIndex, remove it so it moves to next
            let currentID = (ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex].id : ""
            ctx.items.removeAll(where: { $0.id == item.id && $0.id != currentID })
            let insertIndex = min(ctx.currentIndex + 1, ctx.items.count)
            ctx.items.insert(item, at: insertIndex)
            rebuildLocalQueue(for: &ctx)
            activeContext = ctx
        }

        switch resolve(item) {
        case .local(let track):
            NativeAudioPlayer.shared.playNext(track: track)
        case .online(let vid):
            let resolvedVid = vid.isEmpty ? (item.ytVideoId ?? (item.refType == "yt" ? item.refID : "")) : vid
            if StreamBridgeResolver.shared.isHookEnabled {
                BridgePlayerEngine.shared.insertPlayNext(StreamQuery(
                    videoId: resolvedVid,
                    title: item.title,
                    artist: item.artist,
                    durationSec: Self.parseDurationText(item.duration)
                ))
            }
        case .unavailable:
            break
        }
    }

    public func addToQueue(item: PlaylistItemRecord) {
        if ListenTogetherManager.shared.isInRoom {
            enqueueItemInListenTogether(item, playNext: false)
            return
        }
        if var ctx = activeContext {
            ctx.items.append(item)
            rebuildLocalQueue(for: &ctx)
            activeContext = ctx
        }

        switch resolve(item) {
        case .local(let track):
            NativeAudioPlayer.shared.appendToQueue(track: track)
        case .online(let vid):
            let resolvedVid = vid.isEmpty ? (item.ytVideoId ?? (item.refType == "yt" ? item.refID : "")) : vid
            if StreamBridgeResolver.shared.isHookEnabled {
                BridgePlayerEngine.shared.appendToQueue(StreamQuery(
                    videoId: resolvedVid,
                    title: item.title,
                    artist: item.artist,
                    durationSec: Self.parseDurationText(item.duration)
                ))
            } else if !resolvedVid.isEmpty {
                // Legacy WebView queue append fallback
                let js = "try { document.querySelector('ytmusic-player-bar').dispatchEvent(new CustomEvent('addToQueue', { detail: { videoId: \(resolvedVid.jsStringLiteral) } })); } catch(e){}"
                NowPlayingManager.shared.evaluateJS(js)
            }
        case .unavailable:
            break
        }
    }

    private static func parseDurationText(_ text: String) -> Double {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return Double(text) ?? 0
    }

    private func enqueueItemInListenTogether(_ item: PlaylistItemRecord, playNext: Bool) {
        let candidateVid = item.ytVideoId ?? ((item.refType == "yt" || item.refType == "online") ? item.refID : nil)
        Task { @MainActor in
            if let track = await ListenTogetherManager.shared.resolveTrackForRoom(
                title: item.title,
                artist: item.artist,
                videoId: candidateVid,
                artworkUrl: item.artworkUrl
            ) {
                ListenTogetherManager.shared.enqueueTrack(track, playNext: playNext)
            }
        }
    }

    public func appendCurrentTrack(to playlistID: String) {
        appendCurrentPlayingTrack(to: playlistID)
    }

    public var currentNowPlayingVideoID: String? {
        let vid = UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        return vid.isEmpty ? nil : vid
    }

    // MARK: - Resolution

    public func resolve(_ item: PlaylistItemRecord) -> PlaylistItemSource {
        return resolve(item, index: libraryIndex())
    }

    private func resolve(_ item: PlaylistItemRecord, index: PlaylistLibraryIndex) -> PlaylistItemSource {
        if item.refType == "local" {
            if let track = index.byFilePath[item.refID] ?? index.byId[item.refID] {
                return .local(track)
            }
            if let vid = item.ytVideoId, !vid.isEmpty,
               let track = index.byVideoId[vid] {
                return .local(track)
            }
            if FileManager.default.fileExists(atPath: item.refID) {
                let url = URL(fileURLWithPath: item.refID)
                let t = LocalLibraryManager.shared.makeLocalTrack(forFileAt: url,
                                                                  fallbackID: item.id,
                                                                  fallbackTitle: item.title,
                                                                  fallbackArtist: item.artist,
                                                                  fallbackDurationString: item.duration,
                                                                  isLiked: item.isLiked,
                                                                  ytVideoId: item.ytVideoId)
                return .local(t)
            }
            return .unavailable
        }

        // refType == "yt" or online
        let vid: String
        if let yvid = item.ytVideoId, !yvid.isEmpty {
            vid = yvid
        } else if item.refType == "yt" && !item.refID.isEmpty {
            vid = item.refID
        } else {
            vid = item.refID
        }

        if !vid.isEmpty {
            // When playing in online mode and network is reachable, preserve online streaming
            if NowPlayingManager.shared.engineMode == .online && NetworkMonitor.shared.isReachable {
                return .online(videoId: vid)
            }
            if let track = index.byVideoId[vid] ?? index.byId[vid] ?? index.byFilePath[vid] {
                return .local(track)
            }
            if FileManager.default.fileExists(atPath: vid) {
                let url = URL(fileURLWithPath: vid)
                let t = LocalTrack(
                    id: item.id,
                    title: item.title,
                    artist: item.artist,
                    album: "",
                    duration: 0,
                    fileURL: url,
                    isLiked: item.isLiked,
                    ytVideoId: item.ytVideoId
                )
                return .local(t)
            }
            if NetworkMonitor.shared.isReachable {
                return .online(videoId: vid)
            }
            return .unavailable
        }
        return .unavailable
    }

    public func localTracks(in playlistID: String) -> [LocalTrack] {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let index = libraryIndex()
        return items.compactMap { item -> LocalTrack? in
            if case let .local(track) = resolve(item, index: index) { return track }
            return nil
        }
    }

    public struct PlaylistDownloadPlan {
        public let toDownload: [PlaylistItemRecord]
        public let alreadyLocal: Int
        public let offlineBlocked: Int
    }

    public func planDownloads(for playlistID: String) -> PlaylistDownloadPlan {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        let index = libraryIndex()
        var toDownload: [PlaylistItemRecord] = []
        var alreadyLocal = 0
        var offlineBlocked = 0

        for item in items {
            switch resolve(item, index: index) {
            case .local:
                alreadyLocal += 1
            case .online:
                toDownload.append(item)
            case .unavailable:
                let vid = item.ytVideoId ?? (item.refType == "yt" ? item.refID : nil)
                if item.refType == "yt", let vid = vid, !vid.isEmpty {
                    if NetworkMonitor.shared.isReachable {
                        toDownload.append(item)
                    } else {
                        offlineBlocked += 1
                    }
                } else {
                    alreadyLocal += 1
                }
            }
        }

        return PlaylistDownloadPlan(toDownload: toDownload, alreadyLocal: alreadyLocal, offlineBlocked: offlineBlocked)
    }

    // MARK: - Playback

    public func play(playlistID: String, completion: ((PlaylistPlayResult) -> Void)? = nil) {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        guard !items.isEmpty else {
            completion?(PlaylistPlayResult(started: false, localCount: 0, onlineOnlyCount: 0, unavailableCount: 0, message: "Playlist is empty"))
            return
        }

        startPlaylist(playlistID: playlistID, startingAt: nil, shuffle: false)
        completion?(PlaylistPlayResult(started: true, localCount: 0, onlineOnlyCount: 0, unavailableCount: 0, message: "Playing playlist"))
    }

    public func shufflePlay(playlistID: String, completion: ((PlaylistPlayResult) -> Void)? = nil) {
        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlistID)
        guard !items.isEmpty else {
            completion?(PlaylistPlayResult(started: false, localCount: 0, onlineOnlyCount: 0, unavailableCount: 0, message: "Playlist is empty"))
            return
        }

        startPlaylist(playlistID: playlistID, startingAt: nil, shuffle: true)
        completion?(PlaylistPlayResult(started: true, localCount: 0, onlineOnlyCount: 0, unavailableCount: 0, message: "Shuffling playlist"))
    }

    public func summaryForPlaylist(_ playlist: PlaylistRecord) -> (countText: String, durationText: String) {
        summaryCacheLock.lock()
        if let cached = summaryCache[playlist.id] {
            summaryCacheLock.unlock()
            return cached
        }
        summaryCacheLock.unlock()

        let items = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: playlist.id)
        let count = items.count
        let countText = count == 1 ? "1 track" : "\(count) tracks"

        let index = libraryIndex()
        var totalSeconds: Double = 0
        for item in items {
            if let track = index.byFilePath[item.refID] ?? index.byId[item.refID] {
                totalSeconds += track.duration
            } else if !item.duration.isEmpty {
                let parts = item.duration.split(separator: ":").compactMap { Double($0) }
                if parts.count == 2 {
                    totalSeconds += (parts[0] * 60) + parts[1]
                } else if parts.count == 3 {
                    totalSeconds += (parts[0] * 3600) + (parts[1] * 60) + parts[2]
                }
            }
        }

        var durationText = ""
        if totalSeconds > 0 {
            let totalMins = Int(totalSeconds.rounded()) / 60
            if totalMins < 60 {
                durationText = "\(totalMins) mins"
            } else {
                let hrs = totalMins / 60
                let mins = totalMins % 60
                durationText = mins > 0 ? "\(hrs) hr \(mins) mins" : "\(hrs) hr"
            }
        }

        let result = (countText, durationText)
        summaryCacheLock.lock()
        summaryCache[playlist.id] = result
        summaryCacheLock.unlock()
        return result
    }

    // MARK: - Active Playlist Playback Queue Management

    public struct ActivePlaylistPlaybackContext {
        public let playlistID: String
        public var items: [PlaylistItemRecord]
        public var currentIndex: Int
        public var localQueue: [LocalTrack]
        public var localQueueIndexByItemID: [String: Int]
    }

    public private(set) var activeContext: ActivePlaylistPlaybackContext?
    public private(set) var currentAnchorTrackID: String?
    public private(set) var isAdvancingTrack: Bool = false
    private var advanceStartTime: TimeInterval = 0
    private let searchQueueLock = NSLock()
    private var searchQueue: [PlaylistItemRecord] = []

    public var pendingSearchQueueCount: Int {
        searchQueueLock.lock()
        defer { searchQueueLock.unlock() }
        return searchQueue.count
    }

    /// Search additions use a separate queue so they don't replace playlist playback context.
    public func enqueueSearchResult(_ item: PlaylistItemRecord) {
        guard let videoID = item.ytVideoId ?? (item.refType == "yt" ? item.refID : nil), !videoID.isEmpty else { return }
        searchQueueLock.lock()
        searchQueue.append(item)
        searchQueueLock.unlock()
    }

    /// Removes and returns the next search addition, if one is waiting.
    @discardableResult
    public func playNextSearchQueuedTrack() -> Bool {
        searchQueueLock.lock()
        let item = searchQueue.isEmpty ? nil : searchQueue.removeFirst()
        searchQueueLock.unlock()
        guard let item,
              let videoID = item.ytVideoId ?? (item.refType == "yt" ? item.refID : nil), !videoID.isEmpty else { return false }
        NowPlayingManager.shared.switchToOnlineMode()
        playOnlineVideo(videoId: videoID)
        return true
    }

    public var isAdvancing: Bool {
        if isAdvancingTrack && (CACurrentMediaTime() - advanceStartTime < 6.0) {
            return true
        }
        return false
    }

    public func completeAdvancing() {
        isAdvancingTrack = false
        advanceStartTime = 0
    }

    public var hasActiveContext: Bool {
        return activeContext != nil
    }

    public func clearActiveContext() {
        activeContext = nil
        currentAnchorTrackID = nil
        isAdvancingTrack = false
        advanceStartTime = 0
    }

    public func updateActiveContextIndex(_ index: Int) {
        guard var ctx = activeContext, index >= 0, index < ctx.items.count else { return }
        ctx.currentIndex = index
        activeContext = ctx
        currentAnchorTrackID = ctx.items[index].id
    }

    #if DEBUG
    public func setActiveContextForTesting(_ ctx: ActivePlaylistPlaybackContext?) {
        activeContext = ctx
    }
    #endif

    private func buildLocalQueue(for items: [PlaylistItemRecord], index: PlaylistLibraryIndex) -> (queue: [LocalTrack], map: [String: Int]) {
        var queue: [LocalTrack] = []
        var map: [String: Int] = [:]
        for item in items {
            if case .local(let t) = resolve(item, index: index) {
                map[item.id] = queue.count
                queue.append(t)
            }
        }
        return (queue, map)
    }

    private func rebuildLocalQueue(for ctx: inout ActivePlaylistPlaybackContext) {
        let index = libraryIndex()
        let (queue, map) = buildLocalQueue(for: ctx.items, index: index)
        ctx.localQueue = queue
        ctx.localQueueIndexByItemID = map
    }

    public func startPlaylist(playlistID: String, startingAt itemID: String?, shuffle: Bool = false) {
        var items = fetchPlaylistItems(playlistID: playlistID)
        guard !items.isEmpty else { return }

        if shuffle {
            if let startID = itemID, let startItem = items.first(where: { $0.id == startID }) {
                items.removeAll(where: { $0.id == startID })
                items.shuffle()
                items.insert(startItem, at: 0)
            } else {
                items.shuffle()
            }
        }

        var startIndex = 0
        if let startID = itemID, !shuffle, let idx = items.firstIndex(where: { $0.id == startID }) {
            startIndex = idx
        }

        let index = libraryIndex()
        let (localQueue, localMap) = buildLocalQueue(for: items, index: index)
        activeContext = ActivePlaylistPlaybackContext(
            playlistID: playlistID,
            items: items,
            currentIndex: startIndex,
            localQueue: localQueue,
            localQueueIndexByItemID: localMap
        )
        currentAnchorTrackID = items[startIndex].id

        playTrackAtCurrentContextIndex()
    }

    public func startLikedSongsPlayback(records: [LikedSongRecord], startingAt videoId: String? = nil, shuffle: Bool = false) {
        guard !records.isEmpty else { return }

        let allLocal = LocalLibraryManager.shared.allTracks
        var items: [PlaylistItemRecord] = records.enumerated().map { index, record in
            let durStr = record.duration > 0 ? "\(Int(record.duration) / 60):\(String(format: "%02d", Int(record.duration) % 60))" : ""
            let localTrack = allLocal.first(where: {
                ($0.ytVideoId != nil && $0.ytVideoId == record.videoId) || $0.fileURL.path == record.videoId || $0.id == record.videoId
            })
            let isLocal = record.sourceType == "local" || localTrack != nil
            let refType = isLocal ? "local" : "yt"
            let refID = localTrack?.fileURL.path ?? record.videoId

            return PlaylistItemRecord(
                id: record.videoId,
                playlistID: "liked_songs",
                sortOrder: index,
                refType: refType,
                refID: refID,
                ytVideoId: record.videoId,
                title: record.title,
                artist: record.artist,
                artworkUrl: record.artworkUrl,
                duration: durStr,
                isLiked: true,
                dateAdded: record.dateLiked
            )
        }

        if shuffle {
            if let startID = videoId, let startItem = items.first(where: { $0.id == startID || $0.ytVideoId == startID || $0.refID == startID }) {
                items.removeAll(where: { $0.id == startID || $0.ytVideoId == startID || $0.refID == startID })
                items.shuffle()
                items.insert(startItem, at: 0)
            } else {
                items.shuffle()
            }
        }

        var startIndex = 0
        if let startID = videoId, !shuffle, let idx = items.firstIndex(where: { $0.id == startID || $0.ytVideoId == startID || $0.refID == startID }) {
            startIndex = idx
        }

        let index = libraryIndex()
        let (localQueue, localMap) = buildLocalQueue(for: items, index: index)
        activeContext = ActivePlaylistPlaybackContext(
            playlistID: "liked_songs",
            items: items,
            currentIndex: startIndex,
            localQueue: localQueue,
            localQueueIndexByItemID: localMap
        )
        currentAnchorTrackID = items[startIndex].id

        playTrackAtCurrentContextIndex()
    }

    public func startDownloadsPlayback(tracks: [LocalTrack], startingAt trackID: String? = nil, shuffle: Bool = false) {
        guard !tracks.isEmpty else { return }

        var items: [PlaylistItemRecord] = tracks.enumerated().map { index, track in
            let durStr = PlaylistManager.formattedDuration(track.duration)
            return PlaylistItemRecord(
                id: track.id,
                playlistID: "downloads",
                sortOrder: index,
                refType: "local",
                refID: track.fileURL.path,
                ytVideoId: track.ytVideoId,
                title: track.title,
                artist: track.artist,
                artworkUrl: track.artworkURL?.path ?? "",
                duration: durStr,
                isLiked: track.isLiked,
                dateAdded: track.dateAdded.timeIntervalSince1970
            )
        }

        if shuffle {
            if let startID = trackID, let startItem = items.first(where: { $0.id == startID || $0.refID == startID }) {
                items.removeAll(where: { $0.id == startID || $0.refID == startID })
                items.shuffle()
                items.insert(startItem, at: 0)
            } else {
                items.shuffle()
            }
        }

        var startIndex = 0
        if let startID = trackID, !shuffle, let idx = items.firstIndex(where: { $0.id == startID || $0.refID == startID }) {
            startIndex = idx
        }

        let index = libraryIndex()
        let (localQueue, localMap) = buildLocalQueue(for: items, index: index)
        activeContext = ActivePlaylistPlaybackContext(
            playlistID: "downloads",
            items: items,
            currentIndex: startIndex,
            localQueue: localQueue,
            localQueueIndexByItemID: localMap
        )
        currentAnchorTrackID = items[startIndex].id

        playTrackAtCurrentContextIndex()
    }

    public func playTrackAtCurrentContextIndex() {
        guard let ctx = activeContext, ctx.currentIndex >= 0, ctx.currentIndex < ctx.items.count else {
            activeContext = nil
            currentAnchorTrackID = nil
            isAdvancingTrack = false
            advanceStartTime = 0
            return
        }

        isAdvancingTrack = true
        advanceStartTime = CACurrentMediaTime()

        let item = ctx.items[ctx.currentIndex]
        currentAnchorTrackID = item.id

        switch resolve(item, index: libraryIndex()) {
        case .local(let track):
            let localIdx = ctx.localQueueIndexByItemID[item.id] ?? 0
            let remainingLocal = localIdx < ctx.localQueue.count ? Array(ctx.localQueue[localIdx...]) : []
            let localQueue = remainingLocal.isEmpty ? [track] : remainingLocal
            DispatchQueue.main.async {
                NowPlayingManager.shared.playOfflineTrack(track, in: localQueue)
            }

        case .online(let videoId):
            NowPlayingManager.shared.applyOptimisticTrackChange(
                title: item.title,
                artist: item.artist,
                artworkUrl: item.artworkUrl,
                videoId: videoId
            )
            playOnlineVideo(videoId: videoId)

        case .unavailable:
            _ = playNextTrackInPlaylist()
        }
    }

    @discardableResult
    public func playNextTrackInPlaylist() -> Bool {
        if NowPlayingManager.shared.repeatMode == .one {
            playTrackAtCurrentContextIndex()
            return true
        }
        guard var ctx = activeContext else { return false }

        let currentPos: Int
        if let anchorID = currentAnchorTrackID,
           let idx = ctx.items.firstIndex(where: { $0.id == anchorID || $0.refID == anchorID || (anchorID.count == 11 && $0.ytVideoId == anchorID) }) {
            currentPos = idx
        } else {
            currentPos = ctx.currentIndex
        }

        let nextIndex = currentPos + 1
        if nextIndex < ctx.items.count {
            ctx.currentIndex = nextIndex
            activeContext = ctx
            playTrackAtCurrentContextIndex()
            return true
        } else if NowPlayingManager.shared.engineMode == .offline && !ctx.items.isEmpty {
            ctx.currentIndex = 0
            activeContext = ctx
            playTrackAtCurrentContextIndex()
            return true
        } else {
            // Collection has ended with Repeat OFF -> Let Infinite Flow take over smoothly if online
            let lastItem = (ctx.currentIndex >= 0 && ctx.currentIndex < ctx.items.count) ? ctx.items[ctx.currentIndex] : nil
            let seedVid = lastItem?.ytVideoId ?? (lastItem?.refID.count == 11 ? lastItem?.refID : nil)
            activeContext = nil
            currentAnchorTrackID = nil

            if let vid = seedVid, !vid.isEmpty, NetworkMonitor.shared.isReachable, NowPlayingManager.shared.engineMode == .online {
                triggerInfiniteFlow(seededFrom: vid)
                return true
            }
            return false
        }
    }

    @discardableResult
    public func playPreviousTrackInPlaylist() -> Bool {
        guard var ctx = activeContext else { return false }

        let currentPos: Int
        if let anchorID = currentAnchorTrackID,
           let idx = ctx.items.firstIndex(where: { $0.id == anchorID || $0.refID == anchorID || (anchorID.count == 11 && $0.ytVideoId == anchorID) }) {
            currentPos = idx
        } else {
            currentPos = ctx.currentIndex
        }

        let prevIndex = currentPos - 1
        if prevIndex >= 0 {
            ctx.currentIndex = prevIndex
            activeContext = ctx
            playTrackAtCurrentContextIndex()
            return true
        } else if !ctx.items.isEmpty {
            ctx.currentIndex = ctx.items.count - 1
            activeContext = ctx
            playTrackAtCurrentContextIndex()
            return true
        }
        return false
    }

    private var pendingOnlinePlayWorkItem: DispatchWorkItem?
    private var activeOnlinePlayTask: Task<Void, Never>?

    public func playOnlineVideoRawWebView(videoId: String) {
        guard !videoId.isEmpty else { return }
        NowPlayingManager.shared.switchToOnlineMode()
        pendingOnlinePlayWorkItem?.cancel()
        let work = DispatchWorkItem {
            guard let mainVC = StatusItemManager.shared?.mainViewController else { return }
            mainVC.webViewContainer.navigateToVideo(videoId: videoId)
        }
        pendingOnlinePlayWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075, execute: work)
    }

    public func playOnlineVideo(videoId: String, overrideTitle: String = "", overrideArtist: String = "", overrideDuration: Double = 0) {
        guard !videoId.isEmpty else { return }
        guard StreamBridgeResolver.shared.isHookEnabled else {
            playOnlineVideoRawWebView(videoId: videoId)
            return
        }

        let title = !overrideTitle.isEmpty ? overrideTitle : (NowPlayingManager.shared.currentState.videoId == videoId ? NowPlayingManager.shared.currentState.title : "")
        let rawArtist = !overrideArtist.isEmpty ? overrideArtist : (NowPlayingManager.shared.currentState.videoId == videoId ? NowPlayingManager.shared.currentState.artist : "")
        let artist = AddonStreamProvider.cleanArtist(rawArtist)
        let dur = overrideDuration > 0 ? overrideDuration : (NowPlayingManager.shared.currentState.videoId == videoId ? NowPlayingManager.shared.currentState.duration : 0)
        let query = StreamQuery(videoId: videoId, title: title, artist: artist, durationSec: dur, allowWebViewFallback: true)

        BridgePlayerEngine.shared.lastWebViewFallbackVideoId = ""
        BridgePlayerEngine.shared.playGeneration &+= 1
        let myGen = BridgePlayerEngine.shared.playGeneration
        BridgeIssueLogger.shared.info("MINIPLAYER", "PLAY_REQUEST vid='\(videoId)' title='\(title)' artist='\(artist)'")
        BridgePlayerEngine.shared.onLogEvent?("[MINIPLAYER] Requested vid='\(videoId)' \(title)")

        activeOnlinePlayTask?.cancel()
        activeOnlinePlayTask = Task {
            let (result, cmp) = await StreamBridgeResolver.shared.resolveFastWithUpgrade(
                query: query,
                addonWaitBudgetMs: 700
            ) { upgraded, fallbacks, upgradedQuery in
                DispatchQueue.main.async {
                    BridgePlayerEngine.shared.seamlessUpgrade(
                        to: upgraded,
                        query: upgradedQuery,
                        generation: myGen,
                        fallbackStreams: fallbacks
                    )
                }
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard myGen == BridgePlayerEngine.shared.playGeneration else {
                    BridgeIssueLogger.shared.info("MINIPLAYER", "SKIPPED_STALE vid='\(videoId)' (newer song already requested)")
                    return
                }
                if let cmp {
                    BridgePlayerEngine.shared.onComparisonResult?(cmp, result.stream?.provider)
                }
                if let stream = result.stream {
                    BridgePlayerEngine.shared.play(stream: stream, query: result.query, fallbackStreams: result.fallbackStreams)
                } else if let wvId = result.webViewFallbackVideoId {
                    BridgePlayerEngine.shared.lastWebViewFallbackVideoId = wvId
                    BridgeIssueLogger.shared.warn("MINIPLAYER", "WEBVIEW_FALLBACK vid='\(wvId)'")
                    self.playOnlineVideoRawWebView(videoId: wvId)
                }
            }
        }
    }

    // MARK: - Infinite Flow (Never-Ending Autoplay)
    private var lastInfiniteFlowTimestamp: TimeInterval = 0

    public func triggerInfiniteFlow(seededFrom videoId: String = "") {
        guard NetworkMonitor.shared.isReachable else { return }
        guard NowPlayingManager.shared.engineMode == .online else { return }
        guard NowPlayingManager.shared.repeatMode == .off else { return }

        let now = CACurrentMediaTime()
        guard now - lastInfiniteFlowTimestamp > 2.5 else {
            Log.playback.debug("InfiniteFlow cooldown active, skipping duplicate trigger")
            return
        }
        lastInfiniteFlowTimestamp = now

        Log.playback.info("Track ended. Triggering auto-advance/Infinite Flow (seed: '\(videoId)')")
        DispatchQueue.main.async {
            guard let mainVC = StatusItemManager.shared?.mainViewController else { return }
            mainVC.webViewContainer.triggerInfiniteFlow(seededFrom: videoId)
        }
    }

    // MARK: - Helpers

    public static func formattedDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    // MARK: - Playlist & Song Import via Link

    public static func extractPlaylistID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // If direct playlist ID (e.g. PL... or RD...)
        if (trimmed.hasPrefix("PL") || trimmed.hasPrefix("VLPL") || trimmed.hasPrefix("RD")) && trimmed.count >= 12 {
            let clean = trimmed.hasPrefix("VL") ? String(trimmed.dropFirst(2)) : trimmed
            return clean.components(separatedBy: "&").first?.components(separatedBy: "?").first
        }

        // Try extracting from URL components
        if let components = URLComponents(string: trimmed) {
            if let listParam = components.queryItems?.first(where: { $0.name == "list" })?.value, !listParam.isEmpty {
                return listParam
            }
        }

        // Regex fallback for URL strings
        let pattern = "[?&]list=([A-Za-z0-9_-]+)"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let nsString = trimmed as NSString
            let results = regex.matches(in: trimmed, range: NSRange(location: 0, length: nsString.length))
            if let match = results.first, match.numberOfRanges > 1 {
                return nsString.substring(with: match.range(at: 1))
            }
        }

        return nil
    }

    public static func extractVideoID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // If direct 11-char video ID
        if trimmed.count == 11 && trimmed.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil {
            return trimmed
        }

        // Try extracting from URL components
        if let components = URLComponents(string: trimmed) {
            if let vParam = components.queryItems?.first(where: { $0.name == "v" })?.value, !vParam.isEmpty {
                return vParam
            }
            if components.host?.contains("youtu.be") == true {
                let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let candidate = path.components(separatedBy: "?").first?.components(separatedBy: "&").first ?? ""
                if candidate.count == 11 {
                    return candidate
                }
            }
            let parts = components.path.split(separator: "/")
            if let last = parts.last, last.count == 11 {
                return String(last)
            }
        }

        // Regex fallback for v=
        let pattern = "[?&]v=([A-Za-z0-9_-]{11})"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let nsString = trimmed as NSString
            let results = regex.matches(in: trimmed, range: NSRange(location: 0, length: nsString.length))
            if let match = results.first, match.numberOfRanges > 1 {
                return nsString.substring(with: match.range(at: 1))
            }
        }

        return nil
    }

    public func importPlaylist(from urlOrID: String, completion: @escaping (Result<(playlistID: String, title: String, trackCount: Int), Error>) -> Void) {
        // Case -1: Public Spotify Playlist URL (matches tracks onto YouTube Music using RoidMooziac's scorer)
        if SpotifyPlaylistImporter.isSpotifyURL(urlOrID) {
            SpotifyPlaylistImporter.fetchPlaylist(from: urlOrID) { [weak self] fetchResult in
                guard let self = self else { return }
                switch fetchResult {
                case .failure(let error):
                    DispatchQueue.main.async { completion(.failure(error)) }
                case .success(let meta):
                    let group = DispatchGroup()
                    var matched: [Int: YTMClient.Track] = [:]
                    let lock = NSLock()
                    let gate = DispatchSemaphore(value: 4)
                    let workerQueue = DispatchQueue(label: "mooziac.spotify.match", attributes: .concurrent)

                    for (index, item) in meta.tracks.enumerated() {
                        group.enter()
                        workerQueue.async {
                            gate.wait()
                            let primaryArtist = item.artists.first ?? ""
                            let query = "\(item.title) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)
                            YTMClient.shared.searchTracks(query: query, filter: .songs, limit: 6) { searchResult in
                                if case .success(let candidates) = searchResult {
                                    var bestTrack: YTMClient.Track?
                                    var bestScore: Double = -1
                                    for cand in candidates {
                                        let candSec = self.parseDurationSeconds(cand.duration)
                                        if let s = SpotifyPlaylistImporter.matchScore(
                                            wantedTitle: item.title,
                                            wantedArtists: item.artists,
                                            wantedDurationSec: item.durationSec,
                                            candidateTitle: cand.title,
                                            candidateArtists: cand.artist,
                                            candidateDurationSec: candSec
                                        ), s > bestScore {
                                            bestScore = s
                                            bestTrack = cand
                                        }
                                    }
                                    let chosen = bestTrack ?? candidates.first
                                    if let chosen {
                                        lock.lock()
                                        matched[index] = chosen
                                        lock.unlock()
                                    }
                                }
                                gate.signal()
                                group.leave()
                            }
                        }
                    }

                    group.notify(queue: .main) {
                        var seen = Set<String>()
                        var orderedTracks: [YTMClient.Track] = []
                        for idx in 0..<meta.tracks.count {
                            if let track = matched[idx], !track.videoId.isEmpty, seen.insert(track.videoId).inserted {
                                orderedTracks.append(track)
                            }
                        }
                        guard !orderedTracks.isEmpty else {
                            completion(.failure(NSError(
                                domain: "PlaylistManager",
                                code: 404,
                                userInfo: [NSLocalizedDescriptionKey: "No matching YouTube Music tracks found for this Spotify playlist"]
                            )))
                            return
                        }
                        let playlistTitle = meta.name.isEmpty ? "Spotify Playlist" : meta.name
                        guard let newID = LocalDatabaseManager.shared.createPlaylist(name: playlistTitle) else {
                            completion(.failure(NSError(
                                domain: "PlaylistManager",
                                code: 500,
                                userInfo: [NSLocalizedDescriptionKey: "Failed to create playlist in database"]
                            )))
                            return
                        }
                        if !meta.coverUrl.isEmpty {
                            LocalDatabaseManager.shared.updatePlaylistMetadata(
                                id: newID,
                                name: playlistTitle,
                                descriptionText: meta.truncated ? "Imported from Spotify (first \(meta.tracks.count) tracks)" : "Imported from Spotify",
                                artworkPath: meta.coverUrl,
                                privacyStatus: "private"
                            )
                        }
                        let now = Date().timeIntervalSince1970
                        for (sortOrder, track) in orderedTracks.enumerated() {
                            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                                playlistID: newID,
                                sortOrder: sortOrder,
                                refType: "yt",
                                refID: track.videoId,
                                ytVideoId: track.videoId,
                                title: track.title,
                                artist: track.artist,
                                artworkUrl: track.artworkUrl,
                                duration: track.duration,
                                isLiked: false,
                                dateAdded: now
                            ))
                        }
                        self.invalidateSummary(for: newID)
                        self.notifyPlaylistsChanged()
                        completion(.success((playlistID: newID, title: playlistTitle, trackCount: orderedTracks.count)))
                    }
                }
            }
            return
        }

        // Case 0: SoundCloud Playlist / Track URL (matches metadata onto YouTube Music)
        if SoundCloudPlaylistImporter.isSoundCloudURL(urlOrID) {
            SoundCloudPlaylistImporter.fetchPlaylist(from: urlOrID) { [weak self] fetchResult in
                guard let self = self else { return }
                switch fetchResult {
                case .failure(let error):
                    DispatchQueue.main.async { completion(.failure(error)) }
                case .success(let meta):
                    let group = DispatchGroup()
                    var matched: [Int: YTMClient.Track] = [:]
                    let lock = NSLock()
                    let gate = DispatchSemaphore(value: 4)
                    let workerQueue = DispatchQueue(label: "mooziac.soundcloud.match", attributes: .concurrent)

                    for (index, item) in meta.tracks.enumerated() {
                        group.enter()
                        workerQueue.async {
                            gate.wait()
                            let query = "\(item.title) \(item.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
                            YTMClient.shared.searchTracks(query: query, filter: .songs, limit: 5) { searchResult in
                                if case .success(let candidates) = searchResult, let best = candidates.first {
                                    lock.lock()
                                    matched[index] = best
                                    lock.unlock()
                                }
                                gate.signal()
                                group.leave()
                            }
                        }
                    }

                    group.notify(queue: .main) {
                        var seen = Set<String>()
                        var orderedTracks: [YTMClient.Track] = []
                        for idx in 0..<meta.tracks.count {
                            if let track = matched[idx], !track.videoId.isEmpty, seen.insert(track.videoId).inserted {
                                orderedTracks.append(track)
                            }
                        }
                        guard !orderedTracks.isEmpty else {
                            completion(.failure(NSError(
                                domain: "PlaylistManager",
                                code: 404,
                                userInfo: [NSLocalizedDescriptionKey: "No matching YouTube Music tracks found for this SoundCloud link"]
                            )))
                            return
                        }
                        let playlistTitle = meta.title.isEmpty ? "SoundCloud Playlist" : meta.title
                        guard let newID = LocalDatabaseManager.shared.createPlaylist(name: playlistTitle) else {
                            completion(.failure(NSError(
                                domain: "PlaylistManager",
                                code: 500,
                                userInfo: [NSLocalizedDescriptionKey: "Failed to create playlist in database"]
                            )))
                            return
                        }
                        let now = Date().timeIntervalSince1970
                        for (sortOrder, track) in orderedTracks.enumerated() {
                            LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                                playlistID: newID,
                                sortOrder: sortOrder,
                                refType: "yt",
                                refID: track.videoId,
                                ytVideoId: track.videoId,
                                title: track.title,
                                artist: track.artist,
                                artworkUrl: track.artworkUrl,
                                duration: track.duration,
                                isLiked: false,
                                dateAdded: now
                            ))
                        }
                        self.invalidateSummary(for: newID)
                        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil)
                        completion(.success((playlistID: newID, title: playlistTitle, trackCount: orderedTracks.count)))
                    }
                }
            }
            return
        }

        // Case 1: Playlist URL / ID
        if let playlistID = Self.extractPlaylistID(from: urlOrID) {
            YTMClient.shared.fetchPlaylistDetails(playlistId: playlistID) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .failure(let error):
                    DispatchQueue.main.async {
                        completion(.failure(error))
                    }
                case .success(let detail):
                    guard !detail.tracks.isEmpty else {
                        DispatchQueue.main.async {
                            completion(.failure(NSError(domain: "PlaylistManager", code: 404, userInfo: [NSLocalizedDescriptionKey: "Playlist is empty, private, or not found"])))
                        }
                        return
                    }

                    let existingPlaylists = LocalDatabaseManager.shared.fetchPlaylists()
                    let playlistTitle = detail.title.isEmpty ? "Imported Playlist" : detail.title
                    let targetLocalID: String

                    if let existing = existingPlaylists.first(where: { $0.ytPlaylistId == detail.playlistId }) {
                        targetLocalID = existing.id
                    } else if let newID = LocalDatabaseManager.shared.createPlaylist(name: playlistTitle) {
                        targetLocalID = newID
                        LocalDatabaseManager.shared.setPlaylistYTMID(id: newID, ytPlaylistId: detail.playlistId)
                    } else {
                        DispatchQueue.main.async {
                            completion(.failure(NSError(domain: "PlaylistManager", code: 500, userInfo: [NSLocalizedDescriptionKey: "Failed to create playlist in database"])))
                        }
                        return
                    }

                    let currentItems = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: targetLocalID)
                    var existingVids = Set(currentItems.compactMap { $0.ytVideoId })
                    var sortOrder = currentItems.count
                    let now = Date().timeIntervalSince1970
                    var addedCount = 0

                    for track in detail.tracks {
                        guard !track.videoId.isEmpty, !existingVids.contains(track.videoId) else { continue }
                        existingVids.insert(track.videoId)
                        LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                            playlistID: targetLocalID,
                            sortOrder: sortOrder,
                            refType: "yt",
                            refID: track.videoId,
                            ytVideoId: track.videoId,
                            title: track.title,
                            artist: track.artist,
                            artworkUrl: track.artworkUrl,
                            duration: track.duration,
                            isLiked: false,
                            dateAdded: now
                        ))
                        sortOrder += 1
                        addedCount += 1
                    }

                    self.invalidateSummary(for: targetLocalID)
                    self.markSyncedDirtyIfNeeded(playlistID: targetLocalID)

                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil)
                        completion(.success((playlistID: targetLocalID, title: playlistTitle, trackCount: sortOrder)))
                    }
                }
            }
            return
        }

        // Case 2: Single Song / Video URL or ID
        if let videoID = Self.extractVideoID(from: urlOrID) {
            YTMClient.shared.fetchTrackDetails(videoId: videoID) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .failure(let error):
                    DispatchQueue.main.async {
                        completion(.failure(error))
                    }
                case .success(let track):
                    let existingPlaylists = LocalDatabaseManager.shared.fetchPlaylists()
                    let targetPlaylistName = "Imported Tracks"
                    let targetLocalID: String

                    if let existing = existingPlaylists.first(where: { $0.name == targetPlaylistName }) {
                        targetLocalID = existing.id
                    } else if let newID = LocalDatabaseManager.shared.createPlaylist(name: targetPlaylistName) {
                        targetLocalID = newID
                    } else {
                        DispatchQueue.main.async {
                            completion(.failure(NSError(domain: "PlaylistManager", code: 500, userInfo: [NSLocalizedDescriptionKey: "Failed to create playlist in database"])))
                        }
                        return
                    }

                    let currentItems = LocalDatabaseManager.shared.fetchPlaylistItems(playlistID: targetLocalID)
                    let now = Date().timeIntervalSince1970

                    if !currentItems.contains(where: { $0.ytVideoId == track.videoId || $0.refID == track.videoId }) {
                        LocalDatabaseManager.shared.appendPlaylistItem(PlaylistItemRecord(
                            playlistID: targetLocalID,
                            sortOrder: currentItems.count,
                            refType: "yt",
                            refID: track.videoId,
                            ytVideoId: track.videoId,
                            title: track.title,
                            artist: track.artist,
                            artworkUrl: track.artworkUrl,
                            duration: track.duration,
                            isLiked: false,
                            dateAdded: now
                        ))
                    }

                    self.invalidateSummary(for: targetLocalID)
                    self.markSyncedDirtyIfNeeded(playlistID: targetLocalID)

                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_LibraryUpdated"), object: nil)
                        completion(.success((playlistID: targetLocalID, title: track.title, trackCount: currentItems.count + 1)))
                    }
                }
            }
            return
        }

        completion(.failure(NSError(domain: "PlaylistManager", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid playlist or song link"])))
    }
}
