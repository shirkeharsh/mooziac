import AppKit
import Foundation
import QuartzCore

/// Active media metadata resolved for Smart Trimmer editing or export.
public struct ActiveTrimContext: Equatable {
    public let mediaKey: String
    public let mediaKind: SmartTrimMediaKind
    public let title: String
    public let artist: String
    public let duration: Double
    public let sourceURL: URL?
    public let videoId: String?

    public init(
        mediaKey: String,
        mediaKind: SmartTrimMediaKind,
        title: String,
        artist: String = "",
        duration: Double,
        sourceURL: URL? = nil,
        videoId: String? = nil
    ) {
        self.mediaKey = mediaKey
        self.mediaKind = mediaKind
        self.title = title
        self.artist = artist
        self.duration = duration
        self.sourceURL = sourceURL
        self.videoId = videoId
    }
}

/// Action returned by `SmartTrimmerCoordinator.evaluatePlaybackBoundary(...)`.
public enum TrimPlaybackAction: Equatable {
    case seek(to: Double)
    case advanceToNext
}

/// Central coordinator bridging Menu Bar Quick Controls, saved SQLite cuts,
/// non-destructive playback enforcement, and Music / YouTube Trimmer UIs.
public final class SmartTrimmerCoordinator {
    public static let shared = SmartTrimmerCoordinator()
    public static let cutDidChangeNotification = Notification.Name("Mooziac_SmartTrimCutChanged")

    private static let applyCutsDefaultsKey = "Mooziac_ApplySavedCuts"

    /// In-memory cache keyed by `mediaKey` so time observers stay O(1).
    private let stateLock = NSLock()
    private var cachedCuts: [String: TrimCutRecord] = [:]
    private var missingKeys = Set<String>()
    private var lastJumpAtByKey: [String: CFTimeInterval] = [:]

    /// Temporary preview range while the user drags handles in the Trimmer UI.
    public var previewRange: (mediaKey: String, start: Double, end: Double, isLoop: Bool)?

    /// Optional explicit track context when opening Trimmer from a library row.
    public var explicitMusicContext: ActiveTrimContext?

    public var isApplySavedCutsEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.applyCutsDefaultsKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.applyCutsDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.applyCutsDefaultsKey)
            NotificationCenter.default.post(name: Self.cutDidChangeNotification, object: nil)
        }
    }

    private init() {}

    // MARK: - Persistence & Lookup

    public func savedCut(for mediaKey: String, kind: SmartTrimMediaKind? = nil) -> TrimCutRecord? {
        guard !mediaKey.isEmpty else { return nil }
        stateLock.lock()
        if let hit = cachedCuts[mediaKey] {
            stateLock.unlock()
            return hit
        }
        if missingKeys.contains(mediaKey) {
            stateLock.unlock()
            return nil
        }
        stateLock.unlock()

        let fetched: TrimCutRecord?
        switch kind {
        case .localVideo, .onlineYouTube:
            fetched = YouTubeDatabaseManager.shared.fetchVideoCut(mediaKey: mediaKey)
        case .localAudio, .onlineMusic:
            fetched = LocalDatabaseManager.shared.fetchTrackCut(mediaKey: mediaKey)
        case .none:
            fetched = LocalDatabaseManager.shared.fetchTrackCut(mediaKey: mediaKey)
                ?? YouTubeDatabaseManager.shared.fetchVideoCut(mediaKey: mediaKey)
        }

        stateLock.lock()
        if let rec = fetched {
            cachedCuts[mediaKey] = rec
        } else {
            missingKeys.insert(mediaKey)
        }
        stateLock.unlock()
        return fetched
    }

    /// Returns the cut to enforce during active playback (live preview takes precedence when editing).
    public func activeCut(for mediaKey: String, kind: SmartTrimMediaKind? = nil) -> TrimCutRecord? {
        stateLock.lock()
        let preview = previewRange
        stateLock.unlock()
        if let preview, preview.mediaKey == mediaKey {
            return TrimCutRecord(
                mediaKey: mediaKey,
                mediaKind: kind ?? .localAudio,
                startTime: preview.start,
                endTime: preview.end,
                isLoopEnabled: preview.isLoop,
                isPlaybackActive: true
            )
        }
        guard isApplySavedCutsEnabled else { return nil }
        guard let saved = savedCut(for: mediaKey, kind: kind), saved.isPlaybackActive else {
            return nil
        }
        return saved
    }

    public func saveCut(_ cut: TrimCutRecord) {
        stateLock.lock()
        cachedCuts[cut.mediaKey] = cut
        missingKeys.remove(cut.mediaKey)
        stateLock.unlock()
        switch cut.mediaKind {
        case .localVideo, .onlineYouTube:
            YouTubeDatabaseManager.shared.upsertVideoCut(cut)
        case .localAudio, .onlineMusic:
            LocalDatabaseManager.shared.upsertTrackCut(cut)
        }
        NotificationCenter.default.post(name: Self.cutDidChangeNotification, object: cut.mediaKey)
    }

    public func deleteCut(mediaKey: String, kind: SmartTrimMediaKind) {
        stateLock.lock()
        cachedCuts.removeValue(forKey: mediaKey)
        missingKeys.insert(mediaKey)
        stateLock.unlock()
        switch kind {
        case .localVideo, .onlineYouTube:
            YouTubeDatabaseManager.shared.deleteVideoCut(mediaKey: mediaKey)
        case .localAudio, .onlineMusic:
            LocalDatabaseManager.shared.deleteTrackCut(mediaKey: mediaKey)
        }
        NotificationCenter.default.post(name: Self.cutDidChangeNotification, object: mediaKey)
    }

    /// Computes linear fade envelope [0.0...1.0] for smooth playback transitions inside `cut`.
    public func playbackFadeMultiplier(for cut: TrimCutRecord, at currentTime: Double) -> Float {
        let elapsed = currentTime - cut.startTime
        let remaining = cut.endTime - currentTime
        var gain: Double = 1.0
        if cut.fadeInDuration > 0.05 && elapsed >= 0 && elapsed < cut.fadeInDuration {
            gain = min(gain, max(0.05, elapsed / cut.fadeInDuration))
        }
        if cut.fadeOutDuration > 0.05 && remaining >= 0 && remaining < cut.fadeOutDuration {
            gain = min(gain, max(0.05, remaining / cut.fadeOutDuration))
        }
        return Float(max(0.0, min(1.0, gain)))
    }

    /// Evaluates whether active playback should seek to `cut.startTime` or advance/loop at `cut.endTime`.
    public func evaluatePlaybackBoundary(
        mediaKey: String,
        kind: SmartTrimMediaKind,
        currentTime: Double,
        duration: Double,
        isPlaying: Bool,
        trackJustChanged: Bool = false
    ) -> TrimPlaybackAction? {
        guard let cut = activeCut(for: mediaKey, kind: kind) else { return nil }
        let safeDuration = duration > 0 ? duration : cut.endTime
        let start = max(0.0, min(cut.startTime, max(0.0, safeDuration - 0.4)))
        let end = min(safeDuration, max(start + 0.3, cut.endTime))

        let now = CACurrentMediaTime()
        stateLock.lock()
        let lastJump = lastJumpAtByKey[mediaKey]
        stateLock.unlock()
        if let lastJump, (now - lastJump) < 0.75 {
            return nil
        }

        if (trackJustChanged && start > 0.25) || (isPlaying && start > 0.6 && currentTime < start - 0.35) {
            stateLock.lock()
            lastJumpAtByKey[mediaKey] = now
            stateLock.unlock()
            return .seek(to: start)
        }

        if isPlaying && end > start + 0.3 && currentTime >= (end - 0.18) {
            stateLock.lock()
            lastJumpAtByKey[mediaKey] = now
            stateLock.unlock()
            return cut.isLoopEnabled ? .seek(to: start) : .advanceToNext
        }
        return nil
    }

    // MARK: - Active Context Resolution

    @MainActor
    public func currentMusicContext() -> ActiveTrimContext? {
        if let explicit = explicitMusicContext {
            return explicit
        }
        let npm = NowPlayingManager.shared
        if npm.engineMode == .offline, let track = NativeAudioPlayer.shared.activeDisplayTrack {
            let key = TrimCutRecord.makeMediaKey(
                videoId: track.ytVideoId,
                trackId: track.id,
                fileURL: track.fileURL,
                title: track.title,
                artist: track.artist
            )
            let dur = max(track.duration, NativeAudioPlayer.shared.getDuration())
            return ActiveTrimContext(
                mediaKey: key,
                mediaKind: .localAudio,
                title: track.title,
                artist: track.artist,
                duration: dur,
                sourceURL: track.fileURL,
                videoId: track.ytVideoId
            )
        }

        let state = npm.currentState
        guard !state.title.isEmpty && state.title != "Not Playing" else { return nil }
        let key = TrimCutRecord.makeMediaKey(
            videoId: state.videoId,
            trackId: state.trackID,
            title: state.title,
            artist: state.artist
        )
        return ActiveTrimContext(
            mediaKey: key,
            mediaKind: .onlineMusic,
            title: state.title,
            artist: state.artist,
            duration: state.duration,
            sourceURL: nil,
            videoId: state.videoId.isEmpty ? nil : state.videoId
        )
    }

    @MainActor
    public func currentYouTubeContext() -> ActiveTrimContext? {
        let controller = MainVideoWindowController.shared
        if let localCtx = controller.activeLocalTrimContext() {
            return localCtx
        }
        let state = VideoPlayerCoordinator.shared.currentState
        guard !state.videoId.isEmpty || !state.title.isEmpty else { return nil }
        let key = TrimCutRecord.makeMediaKey(videoId: state.videoId, title: state.title, artist: state.channel)
        return ActiveTrimContext(
            mediaKey: key,
            mediaKind: .onlineYouTube,
            title: state.title,
            artist: state.channel,
            duration: state.duration,
            sourceURL: nil,
            videoId: state.videoId.isEmpty ? nil : state.videoId
        )
    }

    // MARK: - Trimmer Mode Playback Isolation Helpers

    @MainActor
    public func pauseActiveMedia() {
        if StatusItemManager.shared?.currentMode == .youtube {
            if MainVideoWindowController.shared.isLocalPlayerVisible {
                MainVideoWindowController.shared.setLocalPlayerTrimmerPaused(true)
            } else {
                VideoPlayerCoordinator.shared.pause()
            }
            return
        }
        if NowPlayingManager.shared.engineMode == .offline {
            NativeAudioPlayer.shared.pause()
        } else {
            NowPlayingManager.shared.pause()
        }
    }

    // MARK: - Entry Triggers (Menu Bar Quick Controls & Shortcut)

    @MainActor
    public func openTrimmerForCurrentMedia() {
        explicitMusicContext = nil
        if StatusItemManager.shared?.currentMode == .youtube {
            MainVideoWindowController.shared.toggleVideoTrimmerOverlay(forceShow: true)
            return
        }
        guard let statusManager = StatusItemManager.shared else { return }
        if !statusManager.panel.isVisible || statusManager.panel.alphaValue < 0.5,
           let button = statusManager.statusItem?.button {
            statusManager.showPanel(button)
        }
        statusManager.mainViewController.dynamicIslandPlayer.expandTrimmerMode()
    }

    @MainActor
    public func openTrimmer(for track: LocalTrack) {
        let key = TrimCutRecord.makeMediaKey(
            videoId: track.ytVideoId,
            trackId: track.id,
            fileURL: track.fileURL,
            title: track.title,
            artist: track.artist
        )
        explicitMusicContext = ActiveTrimContext(
            mediaKey: key,
            mediaKind: .localAudio,
            title: track.title,
            artist: track.artist,
            duration: track.duration,
            sourceURL: track.fileURL,
            videoId: track.ytVideoId
        )
        if let statusManager = StatusItemManager.shared {
            if !statusManager.panel.isVisible || statusManager.panel.alphaValue < 0.5,
               let button = statusManager.statusItem?.button {
                statusManager.showPanel(button)
            }
            statusManager.mainViewController.dynamicIslandPlayer.expandTrimmerMode()
        }
    }
}
