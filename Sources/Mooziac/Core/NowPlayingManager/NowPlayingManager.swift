import AppKit
import AVFoundation
import WebKit
import MediaPlayer

class NowPlayingManager: NSObject, WKScriptMessageHandler {
    static let shared = NowPlayingManager()
    
    var currentState = PlaybackState()
    var engineMode: PlaybackEngineMode = .online
    var repeatMode: RepeatMode = .off
    var isShuffleActive: Bool = false
    var observers: [(PlaybackState) -> Void] = []
    
    var lastSavedTitle = ""
    var lastSavedArtist = ""
    var lastIsPlayingState = false
    var lastNowPlayingTrackKey = ""
    var lastTrackEndedTriggerTime: TimeInterval = 0
    
    var isSystemSleeping = false
    var isScreenLocked = false
    var lastWakeUnlockTimestamp: TimeInterval = 0
    public var isPreventAutoplayOnWakeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "YTM_preventAutoplayOnWake") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "YTM_preventAutoplayOnWake") }
    }
    let notificationManager = TrackNotificationManager()

    var lastUserLikeToggleTime: TimeInterval = 0
    var lastUserToggledVideoId: String = ""
    var lastUserDesiredLiked: Bool = false

    /// True while an editable element (input/textarea/contenteditable) inside the
    /// YouTube Music WKWebView currently has keyboard focus. Kept in sync via a
    /// focusin/focusout listener injected into the page (see ObserverBridge.swift).
    /// Native keyDown interception (Space -> Play/Pause, etc.) must treat this the
    /// same as focus being on a native NSTextField/NSSearchField, since AppKit's
    /// firstResponder reports the WKWebView itself, not the DOM element inside it.
    var isWebTextFieldFocused: Bool = false

    public func playOfflineTrack(_ track: LocalTrack, in queue: [LocalTrack] = []) {
        if ListenTogetherManager.shared.isInRoom && NetworkMonitor.shared.isReachable {
            ListenTogetherManager.shared.playAndPublishLocalTrackInRoom(track, fallbackQueue: queue)
            return
        }
        playOfflineTrackDirect(track, in: queue)
    }

    public func playOfflineTrackDirect(_ track: LocalTrack, in queue: [LocalTrack] = []) {
        engineMode = .offline
        // Stop & clear any active or in-flight Bridge stream so two songs can NEVER overlap.
        BridgePlayerEngine.shared.stop(clearState: true)
        // Pause online WebKit playback cleanly and immediately
        evaluateJS("""
        (function() {
            try {
                var v = document.querySelector('video');
                if (v) { v.pause(); }
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); }
            } catch(e) {}
        })();
        """)
        NativeAudioPlayer.shared.play(track: track, in: queue)
        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_EngineModeChanged"), object: nil, userInfo: ["mode": engineMode.rawValue])
    }

    public func switchToOnlineMode() {
        if engineMode == .offline {
            NativeAudioPlayer.shared.pause()
            engineMode = .online
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_EngineModeChanged"), object: nil, userInfo: ["mode": engineMode.rawValue])
        }
    }

    /// Loads and starts playing a YouTube Music video by ID for Listen Together or remote sync.
    public func playOnlineVideoId(_ videoId: String, title: String = "", artist: String = "", artworkUrl: String = "", autoplay: Bool = true) {
        guard !videoId.isEmpty else { return }
        switchToOnlineMode()
        PlaylistManager.shared.clearActiveContext()

        var next = currentState
        if !title.isEmpty { next.title = title }
        if !artist.isEmpty { next.artist = artist }
        if !artworkUrl.isEmpty { next.artworkUrl = artworkUrl }
        next.videoId = videoId
        next.trackID = videoId
        next.isLiked = LikedSongsManager.shared.isLiked(videoId: videoId)
        if lastUserToggledVideoId != videoId {
            lastUserLikeToggleTime = 0
            lastUserToggledVideoId = ""
        }
        next.engineMode = .online
        next.isPlaying = autoplay
        next.currentTime = 0
        next.hostTimestamp = CACurrentMediaTime()
        currentState = next
        currentVideoId = videoId
        notifyObservers(next)

        PlaylistManager.shared.playOnlineVideo(videoId: videoId)
        if !autoplay {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                self?.setRemotePlayState(isPlaying: false)
            }
        }
    }

    public func setRemotePlayState(isPlaying: Bool) {
        if isPlaying {
            play()
        } else {
            pause()
        }
    }

    public func seekRemote(to seconds: Double) {
        seek(to: seconds)
    }

    public func playEphemeralDroppedFile(url: URL) {
        let ephemeralID = "DROP_\(url.path)"
        let initialTrack = LocalLibraryManager.shared.makeLocalTrack(
            forFileAt: url,
            fallbackID: ephemeralID
        )
        NativeAudioPlayer.shared.playEphemeralTrack(initialTrack)

        // Enrich title, artist, album, and duration asynchronously from embedded audio tags
        Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let durationCM = (try? await asset.load(.duration)) ?? .zero
            let durationSec = CMTimeGetSeconds(durationCM)
            let safeDuration = (durationSec.isFinite && durationSec > 0) ? durationSec : 0.0
            let metadata = (try? await asset.load(.commonMetadata)) ?? []

            var parsedTitle = ""
            var parsedArtist = ""
            var parsedAlbum = ""
            for item in metadata {
                guard let key = item.commonKey else { continue }
                let str = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !str.isEmpty else { continue }
                switch key {
                case .commonKeyTitle: parsedTitle = str
                case .commonKeyArtist: parsedArtist = str
                case .commonKeyAlbumName: parsedAlbum = str
                default: break
                }
            }

            DispatchQueue.main.async {
                NativeAudioPlayer.shared.updateEphemeralTrackMetadata(
                    id: ephemeralID,
                    title: parsedTitle,
                    artist: parsedArtist,
                    album: parsedAlbum,
                    duration: safeDuration
                )
            }
        }
    }

    public func restoreOnlineStatePaused() {
        engineMode = .online
        NotificationCenter.default.post(name: NSNotification.Name("Mooziac_EngineModeChanged"), object: nil, userInfo: ["mode": engineMode.rawValue])
        evaluateJS("if (typeof updateNowPlaying === 'function') { updateNowPlaying(true); }")
    }

    override init() {
        super.init()
        UserDefaults.standard.removeObject(forKey: "YTM_likedTrackKeysSet")
        UserDefaults.standard.removeObject(forKey: "YTM_lastIsLiked")
        setupSleepObservers()
        setupNetworkObserver()
        setupRemoteCommands()
    }

    func setupNetworkObserver() {
        NotificationCenter.default.addObserver(forName: NetworkMonitor.statusChangedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if !NetworkMonitor.shared.isReachable {
                // If WebKit is actively playing an online song, do not interrupt it or overwrite metadata.
                // WebKit buffers audio ahead and will continue smoothly through brief connection glitches.
                if self.engineMode == .online && self.currentState.isPlaying {
                    Log.playback.debug("Network hiccup detected while online track is playing. Preserving playback")
                    return
                }
                Log.playback.info("Network went OFFLINE: switching to offline engine mode")
                self.engineMode = .offline
                if NativeAudioPlayer.shared.currentTrack == nil && !LocalLibraryManager.shared.allTracks.isEmpty {
                    NativeAudioPlayer.shared.primeLastOrFirstTrack()
                }
            } else {
                // Network restored: if no offline audio is actively playing, restore online engine mode
                if self.engineMode == .offline && !NativeAudioPlayer.shared.isPlaying {
                    Log.playback.info("Network restored and offline audio idle. Restoring online engine mode")
                    self.engineMode = .online
                    NotificationCenter.default.post(name: NSNotification.Name("Mooziac_EngineModeChanged"), object: nil, userInfo: ["mode": self.engineMode.rawValue])
                }
            }
        }
    }
    
    func setupSleepObservers() {
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Log.playback.info("System will sleep (lid closed / sleep) - pausing playback")
            self.pauseForSleep()
            self.isSystemSleeping = true
        }
        wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Log.playback.info("System did wake (lid opened / wake) - maintaining paused state")
            self.isSystemSleeping = false
            self.lastWakeUnlockTimestamp = Date().timeIntervalSince1970
            if self.isPreventAutoplayOnWakeEnabled {
                self.enforcePausedStateOnWake()
            }
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isScreenLocked = true
            // Locking the screen is not system sleep; keep active audio playing while
            // BackgroundMediaController holds the idle-system-sleep assertion.
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isScreenLocked = false
            // Only guard against spontaneous resume if playback was already paused
            // (e.g., after actual system sleep or manual pause).
            if self.isPreventAutoplayOnWakeEnabled && !self.currentState.isPlaying {
                self.lastWakeUnlockTimestamp = Date().timeIntervalSince1970
                Log.playback.info("Screen unlocked while paused - enforcing paused state to prevent idle autoplay")
                self.enforcePausedStateOnWake()
            }
        }
    }
    
    func attach(to webView: WKWebView) {
        setupInWebView(webView.configuration.userContentController)
    }
    
    // MARK: - WebContent crash recovery support
    
    // Suppresses messages from the dying WebContent process and re-registers the
    // message bridge so the freshly restored WebContent instance drives state.
    func handleWebContentTermination() {
        Log.web.error("WebContent terminated - suppressing stale callbacks and re-wiring bridge")
        isRestoringAfterTermination = true
        DispatchQueue.main.async {
            guard let mainVC = StatusItemManager.shared?.mainViewController else { return }
            self.setupInWebView(mainVC.webViewContainer.webView.configuration.userContentController)
        }
    }
    
    // Re-enables state updates once the restored page has finished loading.
    func markTerminationRecoveryComplete() {
        Log.web.info("Recovery complete - re-enabling player state updates")
        isRestoringAfterTermination = false
    }
    

    var currentVideoId = ""
    var lastTrackChangeTime: CFTimeInterval = 0
    var skipGeneration: UInt64 = 0
    var lastOptimisticSkipTime: CFTimeInterval = 0
    var isRestoringAfterTermination = false
    var lastDiscordPresenceKey = ""

    /// Immediately updates the UI with the target track's metadata when skipping inside a playlist
    /// so the Dynamic Island responds in <16ms instead of waiting for WKWebView to finish loading.
    func applyOptimisticTrackChange(
        title: String,
        artist: String,
        album: String = "",
        artworkUrl: String = "",
        videoId: String,
        duration: Double = 0.0
    ) {
        let resolvedArtwork = artworkUrl.isEmpty && !videoId.isEmpty
            ? "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
            : artworkUrl
        var next = currentState
        next.title = title
        next.artist = artist
        next.album = album
        next.artworkUrl = resolvedArtwork
        next.videoId = videoId
        next.trackID = videoId.isEmpty ? "\(title)_\(artist)" : videoId
        next.isLiked = !videoId.isEmpty && LikedSongsManager.shared.isLiked(videoId: videoId)
        if lastUserToggledVideoId != videoId {
            lastUserLikeToggleTime = 0
            lastUserToggledVideoId = ""
        }
        next.isPlaying = true
        next.currentTime = 0.0
        if duration > 0 {
            next.duration = duration
        }
        next.hostTimestamp = CACurrentMediaTime()
        next.isAd = false
        currentState = next
        lastOptimisticSkipTime = CACurrentMediaTime()
        notifyObservers(next)
    }

    func beginOptimisticSkip() {
        lastOptimisticSkipTime = CACurrentMediaTime()
        var next = currentState
        next.isPlaying = true
        next.currentTime = 0.0
        next.hostTimestamp = lastOptimisticSkipTime
        currentState = next
        notifyObservers(next)
    }

    func applyOptimisticPlayState(_ isPlaying: Bool) {
        var next = currentState
        next.isPlaying = isPlaying
        next.hostTimestamp = CACurrentMediaTime()
        currentState = next
        notifyObservers(next)
    }

    func applyOptimisticSeek(_ seconds: Double) {
        var next = currentState
        next.currentTime = max(0.0, seconds)
        next.hostTimestamp = CACurrentMediaTime()
        currentState = next
        notifyObservers(next)
    }

    func addObserver(_ observer: @escaping (PlaybackState) -> Void) {
        observers.append(observer)
        observer(currentState)
    }
    
    private var lastObservedPlaybackKey: String = ""
    private var lastObservedIsPlaying: Bool = false

    func notifyObservers(_ state: PlaybackState) {
        for obs in observers {
            obs(state)
        }
        let currentKey = "\(state.trackID)|\(state.title)|\(state.artist)"
        if currentKey != lastObservedPlaybackKey || state.isPlaying != lastObservedIsPlaying {
            lastObservedPlaybackKey = currentKey
            lastObservedIsPlaying = state.isPlaying
            NotificationCenter.default.post(name: NSNotification.Name("Mooziac_PlaybackStateChanged"), object: nil)
        }
        let presenceKey = "\(state.title)|\(state.artist)|\(state.trackID)|\(state.isPlaying)"
        if presenceKey != lastDiscordPresenceKey {
            lastDiscordPresenceKey = presenceKey
            DiscordRPCManager.shared.updatePresence(state: state)
        }
    }
    
    public func trackKey(title: String, artist: String, videoId: String) -> String {
        if !videoId.isEmpty { return "VID_" + videoId }
        let cleanT = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanA = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanT.isEmpty {
            return "TRACK_" + cleanT + "_" + cleanA
        }
        return ""
    }
    
    public func isTrackLiked(title: String, artist: String, videoId: String) -> Bool {
        let key = trackKey(title: title, artist: artist, videoId: videoId)
        guard !key.isEmpty else { return false }
        let likedSet = UserDefaults.standard.stringArray(forKey: "YTM_likedTrackKeysSet") ?? []
        return likedSet.contains(key)
    }
    
    public func setTrackLiked(_ liked: Bool, title: String, artist: String, videoId: String) {
        let key = trackKey(title: title, artist: artist, videoId: videoId)
        guard !key.isEmpty else { return }
        var likedSet = Set(UserDefaults.standard.stringArray(forKey: "YTM_likedTrackKeysSet") ?? [])
        if liked {
            likedSet.insert(key)
        } else {
            likedSet.remove(key)
        }
        UserDefaults.standard.set(Array(likedSet), forKey: "YTM_likedTrackKeysSet")
    }
    

    public func flushSessionState(keepCookies: Bool = true) {
        URLCache.shared.removeAllCachedResponses()
        currentVideoId = ""
        lastSavedTitle = ""
        lastSavedArtist = ""
        currentState = PlaybackState()
        
        let js = """
        (function() {
            try {
                window.ytmObserverInjected = false;
            } catch(e) {}
        })();
        """
        DispatchQueue.main.async {
            StatusItemManager.shared?.mainViewController.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
            self.notifyObservers(self.currentState)
        }
        
        if !keepCookies {
            UserDefaults.standard.removeObject(forKey: "YTM_lastUrl")
            UserDefaults.standard.removeObject(forKey: "YTM_lastVideoId")
            UserDefaults.standard.removeObject(forKey: "YTM_lastTime")
            UserDefaults.standard.removeObject(forKey: "YTM_lastTitle")
            UserDefaults.standard.removeObject(forKey: "YTM_lastArtist")
            UserDefaults.standard.removeObject(forKey: "YTM_lastArtwork")
        }
        Log.playback.debug("Session state and client-side caches flushed cleanly")
    }
    
    public struct QueueItemInfo {
        public let index: Int
        public let title: String
        public let artist: String
        public let isSelected: Bool
        public let artworkUrl: String
        public let duration: String
        public let videoId: String

        public init(index: Int,
                    title: String,
                    artist: String,
                    isSelected: Bool,
                    artworkUrl: String = "",
                    duration: String = "",
                    videoId: String = "") {
            self.index = index
            self.title = title
            self.artist = artist
            self.isSelected = isSelected
            self.artworkUrl = artworkUrl
            self.duration = duration
            self.videoId = videoId
        }
    }

    public struct AutomixItemInfo {
        public let index: Int
        public let title: String
        public let artist: String
    }

    public struct UpNextSnapshot {
        public var contextTitle: String
        public var autoplayEnabled: Bool
        public var items: [QueueItemInfo]
        public var automixItems: [AutomixItemInfo]
        public var currentTitle: String
        public var currentArtist: String

        public init(contextTitle: String = "",
                    autoplayEnabled: Bool = false,
                    items: [QueueItemInfo] = [],
                    automixItems: [AutomixItemInfo] = [],
                    currentTitle: String = "",
                    currentArtist: String = "") {
            self.contextTitle = contextTitle
            self.autoplayEnabled = autoplayEnabled
            self.items = items
            self.automixItems = automixItems
            self.currentTitle = currentTitle
            self.currentArtist = currentArtist
        }
    }
    public func setPanelVisibility(_ visible: Bool) {
        evaluateJS("window.mooziacPanelVisible = \(visible ? "true" : "false"); if (window.mooziacPanelVisible && typeof updateNowPlaying === 'function') { updateNowPlaying(true); }")
    }

    public func setLyricsActive(_ active: Bool) {
        evaluateJS("window.mooziacLyricsActive = \(active ? "true" : "false");")
    }

    public func prefetchNextQueueLyrics() {
        fetchQueue { items in
            guard let currentIdx = items.firstIndex(where: { $0.isSelected }),
                  currentIdx + 1 < items.count else { return }
            let nextItem = items[currentIdx + 1]
            guard !nextItem.title.isEmpty && !nextItem.title.hasPrefix("Track ") else { return }

            // Prefetch loudness for next track so it is cached at 0.0s transition
            if !nextItem.videoId.isEmpty {
                AppVolumeManager.shared.prefetchTrackLoudness(videoId: nextItem.videoId)
            }

            guard CenteredMenuBarLyricsWindowController.shared.isEnabled else { return }
            let parsedDuration: Double = {
                let parts = nextItem.duration.split(separator: ":").compactMap { Double($0) }
                if parts.count == 2 {
                    return (parts[0] * 60.0) + parts[1]
                } else if parts.count == 3 {
                    return (parts[0] * 3600.0) + (parts[1] * 60.0) + parts[2]
                }
                return Double(nextItem.duration) ?? 0.0
            }()
            LyricsManager.shared.prefetchLyrics(
                artist: nextItem.artist,
                title: nextItem.title,
                duration: parsedDuration,
                trackID: nextItem.videoId,
                videoId: nextItem.videoId.isEmpty ? nil : nextItem.videoId
            )
        }
    }

    func evaluateJS(_ code: String) {
        guard !isSystemSleeping else { return }
        let run = {
            guard let mainVC = StatusItemManager.shared?.mainViewController else { return }
            mainVC.webViewContainer.webView.evaluateJavaScript(code) { _, error in
                if let error = error {
                    Log.web.debug("evaluateJS notice: \(error.localizedDescription)")
                }
            }
        }
        if Thread.isMainThread {
            run()
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }

    func evaluateJSWithResult(_ code: String, completion: ((Any?) -> Void)? = nil) {
        guard !isSystemSleeping else {
            completion?(nil)
            return
        }
        let run = {
            guard let mainVC = StatusItemManager.shared?.mainViewController else {
                completion?(nil)
                return
            }
            mainVC.webViewContainer.webView.evaluateJavaScript(code) { result, error in
                if let error = error {
                    Log.web.debug("evaluateJSWithResult notice: \(error.localizedDescription)")
                }
                completion?(result)
            }
        }
        if Thread.isMainThread {
            run()
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }
}

extension NowPlayingManager {
    func setupRemoteCommands() {
        let rcc = MPRemoteCommandCenter.shared()

        rcc.playCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            if self.isPreventAutoplayOnWakeEnabled {
                let elapsed = Date().timeIntervalSince1970 - self.lastWakeUnlockTimestamp
                if elapsed < 4.0 {
                    Log.playback.info("Suppressed spurious remote playCommand within 4s wake/unlock grace period (\(elapsed)s)")
                    return .success
                }
            }
            self.play()
            return .success
        }

        rcc.pauseCommand.addTarget { [weak self] _ in
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            self?.pause()
            return .success
        }

        rcc.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .commandFailed }
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            if self.isPreventAutoplayOnWakeEnabled && !self.currentState.isPlaying {
                let elapsed = Date().timeIntervalSince1970 - self.lastWakeUnlockTimestamp
                if elapsed < 4.0 {
                    Log.playback.info("Suppressed spurious remote togglePlayPauseCommand to play within 4s wake/unlock grace period (\(elapsed)s)")
                    return .success
                }
            }
            self.togglePlayPause()
            return .success
        }

        rcc.nextTrackCommand.addTarget { [weak self] _ in
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            self?.nextTrack()
            return .success
        }

        rcc.previousTrackCommand.addTarget { [weak self] _ in
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            self?.previousTrack()
            return .success
        }

        rcc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard StatusItemManager.shared?.currentMode != .youtube else { return .commandFailed }
            guard let e = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self?.seek(to: e.positionTime)
            return .success
        }
    }
}
