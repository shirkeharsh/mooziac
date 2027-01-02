import Foundation
import AVFoundation
import QuartzCore

/// Standalone AVPlayer engine for Bridge streams (supports custom HTTP headers for
/// JioSaavn & InnerTube streams, mid-stream failure detection, and seamless resume).
public final class BridgePlayerEngine {
    public static let shared = BridgePlayerEngine()

    public struct PlaybackSnapshot {
        public let isPlaying: Bool
        public let currentTime: Double
        public let duration: Double
        public let activeStream: ResolvedStream?
        public let query: StreamQuery?
        public let statusMessage: String
        public let observedKbps: Double
        public let transferredMB: Double
        public let bufferAheadSec: Double
    }

    private var player: AVPlayer?
    var activeItem: AVPlayerItem? { player?.currentItem }
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var failObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var errorLogObserver: NSObjectProtocol?
    private var endObserver: NSObjectProtocol?

    public private(set) var activeStream: ResolvedStream?
    public private(set) var activeQuery: StreamQuery?
    public var lastInterceptedVideoId: String = ""
    public var lastWebViewFallbackVideoId: String = ""
    public var playGeneration: UInt64 = 0
    public static let queueDidChangeNotification = NSNotification.Name("Mooziac_BridgeQueueUpdated")

    public private(set) var excludedProviders: Set<StreamProviderKind> = []
    public private(set) var excludedAddonIds: Set<String> = []
    private var excludedURLs: Set<URL> = []
    private var fallbackStreams: [ResolvedStream] = []
    /// Explicit user-added songs (Play Next inserts at 0, Add to Queue appends). Always plays before auto-radio `upNextQueue`.
    public private(set) var userQueue: [StreamQuery] = []
    /// Auto-suggested radio tracks.
    public private(set) var upNextQueue: [StreamQuery] = []
    public private(set) var playHistory: [StreamQuery] = []

    /// Next song to play: user-queued songs always take priority over auto-radio.
    public var nextUpTrack: StreamQuery? { userQueue.first ?? upNextQueue.first }
    /// Full upcoming queue in true playback order (user-queued first, then auto-radio).
    public var combinedUpNext: [StreamQuery] { userQueue + upNextQueue }

    private func notifyQueueChanged() {
        NotificationCenter.default.post(name: Self.queueDidChangeNotification, object: self)
    }
    private var isFetchingQueue = false
    private var queueSeedVideoId = ""
    private var preloadedVideoId = ""
    private var preloadTask: Task<Void, Never>?
    private var isAdvancingFromQueue = false
    private var lastUpgradedAt: Date = .distantPast
    private var cachedLikedVideoId: String?
    private var cachedIsLiked: Bool = false

    // PureRadioQueue rolling history (last 50 played songs — prevents ALL repeats & ATV/OMV dupes!)
    private var recentVideoIds: [String] = []
    private var recentSongKeys: [String] = []

    // Equal-Power AutoMix crossfade state
    private var crossfadePlayer: AVPlayer?
    private var crossfadeTimer: Timer?
    private var isCrossfading = false
    private var crossfadeTriggeredForVideoId = ""
    // True gapless background lossless-upgrade state
    private var upgradePlayer: AVPlayer?
    private var upgradeStatusObs: NSKeyValueObservation?
    private var upgradeTimer: Timer?
    private var upgradeGeneration: UInt64 = 0
    private var lateAddonPrefetchedForVideoId = ""

    public var isAutoMixEnabled: Bool {
        get {
            // Default OFF so the next song never starts playing underneath the current song
            // before the track switches (clean Kaset-style gapless end transition unless enabled).
            if UserDefaults.standard.object(forKey: "MooziacBridgeLab_AutoMix") == nil { return false }
            return UserDefaults.standard.bool(forKey: "MooziacBridgeLab_AutoMix")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "MooziacBridgeLab_AutoMix")
            if !newValue { cancelCrossfade() }
            BridgeIssueLogger.shared.info("AUTOMIX", "AutoMix → \(newValue)")
        }
    }

    public var isAutoSuggestEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: "MooziacBridgeLab_AutoSuggest") == nil { return true }
            return UserDefaults.standard.bool(forKey: "MooziacBridgeLab_AutoSuggest")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "MooziacBridgeLab_AutoSuggest")
            if !newValue {
                upNextQueue.removeAll()
                notifyQueueChanged()
            }
            BridgeIssueLogger.shared.info("QUEUE", "Auto-Suggest → \(newValue)")
        }
    }

    public static func normalizedSongKey(title: String, artist: String) -> String {
        let t = LyricsManager.cleanSongInfo(title).lowercased()
            .replacingOccurrences(of: "[^a-z0-9\\s\\u0900-\\u097F]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let a = LyricsManager.cleanSongInfo(artist).lowercased()
            .components(separatedBy: CharacterSet(charactersIn: ",&•")).first ?? ""
        let aClean = a.replacingOccurrences(of: "[^a-z0-9\\s\\u0900-\\u097F]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return "\(t)|\(aClean)"
    }

    private func recordRecentTrack(videoId: String, title: String, artist: String) {
        if !videoId.isEmpty {
            recentVideoIds.removeAll { $0 == videoId }
            recentVideoIds.append(videoId)
            if recentVideoIds.count > 50 { recentVideoIds.removeFirst() }
        }
        let sk = Self.normalizedSongKey(title: title, artist: artist)
        if sk != "|" {
            recentSongKeys.removeAll { $0 == sk }
            recentSongKeys.append(sk)
            if recentSongKeys.count > 50 { recentSongKeys.removeFirst() }
        }
    }

    /// App-only volume (with loudness leveling) for the native online player.
    private var outputVolume: Float = AppVolumeManager.shared.playerOutputVolume

    public func setOutputVolume(_ volume: Float) {
        outputVolume = max(0, min(1, volume))
        // During AutoMix the crossfade timer applies the new level on its next tick.
        if !isCrossfading { player?.volume = outputVolume }
    }

    private func cancelUpgrade() {
        upgradeGeneration &+= 1
        upgradeTimer?.invalidate()
        upgradeTimer = nil
        upgradeStatusObs?.invalidate()
        upgradeStatusObs = nil
        upgradePlayer?.pause()
        upgradePlayer?.currentItem?.audioMix = nil
        upgradePlayer?.replaceCurrentItem(with: nil)
        upgradePlayer = nil
    }

    private func cancelCrossfade() {
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfadePlayer?.pause()
        crossfadePlayer?.replaceCurrentItem(with: nil)
        crossfadePlayer = nil
        isCrossfading = false
        player?.volume = outputVolume
    }
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var isPlaying: Bool = false
    public private(set) var statusMessage: String = "Idle"

    /// Live high-precision player time (no 0.25s observer lag) for tight lip-sync & animated lyrics.
    public var exactPlaybackTime: Double {
        guard let player else { return currentTime }
        let t = CMTimeGetSeconds(player.currentTime())
        return (t.isFinite && t >= 0) ? t : currentTime
    }

    /// True only when audio is actively advancing (not paused AND not stalling/buffering).
    public var isAudioActuallyPlaying: Bool {
        guard let player else { return false }
        if #available(macOS 10.12, *) {
            return player.timeControlStatus == .playing
        }
        return player.rate > 0.01
    }

    private var savedSaavnBeforeVideoSync: (videoId: String, stream: ResolvedStream, query: StreamQuery)?
    private var isSwitchingAudioSource = false
    private var endTriggeredForVideoId: String = ""
    public var isSwitchingForVideoSync: Bool { isSwitchingAudioSource }

    public var onUpdate: ((PlaybackSnapshot) -> Void)?
    public var onFallbackResult: ((BridgeResolutionResult) -> Void)?
    public var onComparisonResult: ((StreamBridgeResolver.ComparisonResult, StreamProviderKind?) -> Void)?
    public var onLogEvent: ((String) -> Void)?

    private init() {
        NotificationCenter.default.addObserver(forName: EqualizerEngine.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applyPlaybackEffects()
        }
        NotificationCenter.default.addObserver(forName: LikedSongsManager.likedSongsUpdatedNotification, object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                self?.cachedLikedVideoId = nil
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.cachedLikedVideoId = nil
                }
            }
        }
    }

    func resolveIsLiked(for videoId: String) -> Bool {
        guard !videoId.isEmpty else { return false }
        if cachedLikedVideoId == videoId {
            return cachedIsLiked
        }
        let liked = LikedSongsManager.shared.isLiked(videoId: videoId)
        cachedLikedVideoId = videoId
        cachedIsLiked = liked
        return liked
    }

    public func applyPlaybackEffects() {
        guard let avPlayer = player else { return }
        let eq = EqualizerEngine.shared
        avPlayer.currentItem?.audioTimePitchAlgorithm = eq.linkPitchToSpeed ? .varispeed : .timeDomain
        let targetRate = eq.playbackSpeed
        if avPlayer.rate > 0.01 && abs(avPlayer.rate - targetRate) > 0.005 {
            avPlayer.rate = targetRate
        }
    }

    private var lastSavedTimeAt: Date = .distantPast
    public var pendingResumeTime: Double = 0

    private func persistLastTrack(stream: ResolvedStream?, query: StreamQuery?, time: Double? = nil) {
        let vid = (query?.videoId.isEmpty == false ? query?.videoId : stream?.matchedId) ?? ""
        guard !vid.isEmpty else { return }
        let d = UserDefaults.standard
        d.set(vid, forKey: "YTM_lastVideoId")
        d.set("https://music.youtube.com/watch?v=\(vid)", forKey: "YTM_lastUrl")
        let cleanTitle = (stream?.matchedTitle.isEmpty == false ? stream!.matchedTitle : (query?.title ?? ""))
        let cleanArtist = (stream?.matchedArtist.isEmpty == false ? stream!.matchedArtist : (query?.artist ?? ""))
        if !cleanTitle.isEmpty && cleanTitle != "Playing" && cleanTitle != "Not Playing" {
            d.set(cleanTitle, forKey: "YTM_lastTitle")
        }
        if !cleanArtist.isEmpty {
            d.set(cleanArtist, forKey: "YTM_lastArtist")
        }
        if let art = stream?.artworkUrl, !art.isEmpty {
            d.set(art, forKey: "YTM_lastArtwork")
        }
        if let dur = stream?.matchedDurationSec, dur > 10 {
            d.set(dur, forKey: "YTM_lastDuration")
        }
        if let time, time.isFinite && time >= 0 {
            d.set(time, forKey: "YTM_lastTime")
        }
    }

    public func play(stream: ResolvedStream, query: StreamQuery, startAt: Double = 0, resetExclusions: Bool = true, existingPlayer: AVPlayer? = nil, fallbackStreams: [ResolvedStream]? = nil) {
        if existingPlayer == nil {
            cancelCrossfade()
            cancelUpgrade()
        }
        stop(clearState: false)
        if resetExclusions {
            excludedProviders.removeAll()
            excludedAddonIds.removeAll()
            excludedURLs.removeAll()
            self.fallbackStreams = fallbackStreams ?? []
        } else if let fallbackStreams {
            self.fallbackStreams = fallbackStreams
        }
        activeStream = stream
        activeQuery = query
        crossfadeTriggeredForVideoId = ""
        endTriggeredForVideoId = ""
        // When the user explicitly picks a brand-new song (not advancing from queue/radio/history/failover/upgrade),
        // clear the previous song's stale radio queue so pressing Next never plays random songs from the old seed!
        if existingPlayer == nil && resetExclusions {
            let fromQueue = isAdvancingFromQueue
            isAdvancingFromQueue = false
            if !fromQueue && !query.videoId.isEmpty && query.videoId != queueSeedVideoId {
                upNextQueue.removeAll()
                preloadTask?.cancel()
                preloadedVideoId = ""
                lateAddonPrefetchedForVideoId = ""
                queueSeedVideoId = query.videoId
                notifyQueueChanged()
            }
        }
        let itemGeneration = playGeneration
        let rTitle = !stream.matchedTitle.isEmpty ? stream.matchedTitle : query.title
        let rArtist = !stream.matchedArtist.isEmpty ? stream.matchedArtist : query.artist
        recordRecentTrack(videoId: query.videoId, title: rTitle, artist: rArtist)
        var effectiveStart = startAt
        if pendingResumeTime > 1.0 && startAt == 0 {
            let maxDur = stream.matchedDurationSec > 10 ? stream.matchedDurationSec : query.durationSec
            if maxDur == 0 || pendingResumeTime < maxDur - 5.0 {
                effectiveStart = pendingResumeTime
            }
            pendingResumeTime = 0
        }
        if !query.videoId.isEmpty {
            persistLastTrack(stream: stream, query: query, time: effectiveStart)
            if isAutoSuggestEnabled {
                prefetchRadioIfNeeded(seedVideoId: query.videoId)
            }
        }
        duration = stream.matchedDurationSec
        currentTime = effectiveStart
        statusMessage = "Loading \(stream.provider.badge)…"

        // Hard-silence WebKit & offline AVPlayer so two audio sources can NEVER overlap
        Self.hardMuteWebKit()
        NativeAudioPlayer.shared.pause()
        // Free WebContent RAM automatically once Bridge takes over (if Browser isn't visible)
        if let mainVC = StatusItemManager.shared?.mainViewController, !mainVC.isBrowserMode, stream.provider != .webView {
            mainVC.webViewContainer.unloadToFreeMemory()
            Task { @MainActor in WebViewTokenBridge.shared.shutdown() }
        }

        let item: AVPlayerItem
        let avPlayer: AVPlayer
        if let existingPlayer, let existingItem = existingPlayer.currentItem {
            item = existingItem
            avPlayer = existingPlayer
        } else {
            let options: [String: Any] = stream.headers.isEmpty
                ? [:]
                : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
            let asset = AVURLAsset(url: stream.url, options: options)
            item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 4.0
            item.audioTimePitchAlgorithm = EqualizerEngine.shared.linkPitchToSpeed ? .varispeed : .timeDomain
            EqualizerEngine.shared.attach(to: item)
            avPlayer = AVPlayer(playerItem: item)
        }
        outputVolume = AppVolumeManager.shared.playerOutputVolume
        avPlayer.volume = outputVolume
        self.player = avPlayer

        BridgeIssueLogger.shared.info("PLAYER", "START provider=\(stream.provider.badge) detail='\(stream.detail)' startAt=\(String(format: "%.1f", startAt))s host=\(stream.url.host ?? "-")")

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async {
                guard let self, itemGeneration == self.playGeneration, observedItem === self.player?.currentItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let avDur = CMTimeGetSeconds(observedItem.duration)
                    // Fix YouTube fragmented m4a 2x duration bug: trust JSON matchedDurationSec when present
                    let realDur = (self.activeStream?.matchedDurationSec ?? 0) > 10
                        ? self.activeStream!.matchedDurationSec
                        : ((avDur.isFinite && avDur > 0) ? avDur : self.duration)
                    self.duration = realDur
                    let msg = "READY provider=\(self.activeStream?.provider.badge ?? "-") dur=\(String(format: "%.1f", realDur))s (avRaw=\(String(format: "%.1f", avDur))s)"
                    BridgeIssueLogger.shared.info("PLAYER", msg)
                    self.onLogEvent?("[MINIPLAYER] \(msg)")
                    // Persist verified playable audio to disk LRU cache (Android StreamCache parity).
                    if let active = self.activeStream, let q = self.activeQuery, !active.url.isFileURL {
                        StreamAudioCache.shared.cacheInBackground(stream: active, query: q)
                    }
                    self.emit()
                case .failed:
                    let errMsg = observedItem.error?.localizedDescription ?? "Unknown AVPlayerItem failure"
                    BridgeIssueLogger.shared.error("PLAYER", "ITEM_FAILED provider=\(self.activeStream?.provider.badge ?? "-") err='\(errMsg)'")
                    self.onLogEvent?("[MINIPLAYER] ITEM_FAILED: \(errMsg)")
                    self.handleMidStreamFailure(reason: errMsg)
                default:
                    break
                }
            }
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            BridgeIssueLogger.shared.warn("PLAYER", "STALLED provider=\(self?.activeStream?.provider.badge ?? "-") at=\(String(format: "%.1f", self?.currentTime ?? 0))s")
        }

        errorLogObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemNewErrorLogEntry,
            object: item,
            queue: .main
        ) { [weak item] _ in
            if let ev = item?.errorLog()?.events.last {
                BridgeIssueLogger.shared.error("PLAYER", "ERROR_LOG status=\(ev.errorStatusCode) domain='\(ev.errorDomain)' comment='\(ev.errorComment ?? "")'")
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] note in
            guard let self, itemGeneration == self.playGeneration, item === self.player?.currentItem else { return }
            let err = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "Stream failed mid-play"
            BridgeIssueLogger.shared.error("PLAYER", "FAILED_TO_END provider=\(self.activeStream?.provider.badge ?? "-") err='\(err)'")
            self.handleMidStreamFailure(reason: err)
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            guard let self, !self.isCrossfading, itemGeneration == self.playGeneration, item === self.player?.currentItem else { return }
            let curVid = self.activeQuery?.videoId ?? ""
            if curVid.isEmpty || self.endTriggeredForVideoId != curVid {
                if !curVid.isEmpty { self.endTriggeredForVideoId = curVid }
                RatingPromptManager.shared.recordSongCompleted()
            }
            self.isPlaying = false
            self.emit()
            if self.isAutoSuggestEnabled || self.nextUpTrack != nil {
                self.statusMessage = "Next song…"
                self.onLogEvent?("[MINIPLAYER] Track ended → auto-playing next song")
                self.playNext(recordHistory: true)
            } else {
                self.statusMessage = "Finished"
            }
        }

        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak item] cmTime in
            guard let self, itemGeneration == self.playGeneration, item === self.player?.currentItem else { return }
            let t = CMTimeGetSeconds(cmTime)
            // Keep accurate JSON duration when available (prevents googlevideo m4a 2x duration display)
            if (self.activeStream?.matchedDurationSec ?? 0) > 10 {
                self.duration = self.activeStream!.matchedDurationSec
            } else if let d = self.player?.currentItem?.duration {
                let sec = CMTimeGetSeconds(d)
                if sec.isFinite && sec > 0 { self.duration = sec }
            }
            if t.isFinite && t >= 0 {
                self.currentTime = (self.duration > 10.0) ? min(t, self.duration) : t
            }
            self.isPlaying = (self.player?.rate ?? 0) > 0.01
            if self.isPlaying {
                self.statusMessage = "Playing"
                self.maybeStartLateAddonPrefetch()
                self.maybeStartAutoMixCrossfade()
                // Guard against YouTube fragmented m4a reporting 2x avRaw duration:
                // stop/advance cleanly at the real matched duration instead of ticking past 3:30.
                let curVid = self.activeQuery?.videoId ?? ""
                if !self.isCrossfading,
                   self.duration > 10.0,
                   t >= self.duration - 0.15,
                   !curVid.isEmpty,
                   self.endTriggeredForVideoId != curVid {
                    self.endTriggeredForVideoId = curVid
                    RatingPromptManager.shared.recordSongCompleted()
                    BridgeIssueLogger.shared.info("PLAYER", "REACHED_REAL_END vid='\(curVid)' dur=\(String(format: "%.1f", self.duration))s rawT=\(String(format: "%.1f", t))s")
                    if NowPlayingManager.shared.currentState.isRepeatOn {
                        self.endTriggeredForVideoId = ""
                        self.seek(to: 0)
                        self.player?.play()
                    } else if self.isAutoSuggestEnabled || self.nextUpTrack != nil {
                        self.statusMessage = "Next song…"
                        self.playNext(recordHistory: true)
                    } else {
                        self.player?.pause()
                        self.isPlaying = false
                        self.currentTime = self.duration
                        self.statusMessage = "Finished"
                    }
                }
            }
            self.emit()
        }

        if existingPlayer == nil && effectiveStart > 0.5 {
            let target = CMTime(seconds: effectiveStart, preferredTimescale: 600)
            avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak avPlayer] _ in
                avPlayer?.play()
            }
        } else {
            let spd = EqualizerEngine.shared.playbackSpeed
            avPlayer.playImmediately(atRate: spd)
        }

        isPlaying = true
        emit()
        if !query.videoId.isEmpty {
            HeroVideoOverlayView.shared.handleTrackChanged(to: query.videoId)
        }
    }

    public func pausePlayback() {
        guard let player, player.rate > 0.01 || isPlaying else { return }
        cancelCrossfade()
        player.pause()
        isPlaying = false
        statusMessage = "Paused"
        HeroVideoOverlayView.shared.setPlayingImmediately(false, at: exactPlaybackTime)
        persistLastTrack(stream: activeStream, query: activeQuery, time: currentTime)
        Self.hardMuteWebKit()
        emit()
    }

    public func togglePlayPause() {
        guard let player else { return }
        if player.rate > 0.01 {
            cancelCrossfade()
            player.pause()
            isPlaying = false
            statusMessage = "Paused"
            HeroVideoOverlayView.shared.setPlayingImmediately(false, at: exactPlaybackTime)
            persistLastTrack(stream: activeStream, query: activeQuery, time: currentTime)
            Self.hardMuteWebKit()
            BridgeIssueLogger.shared.info("MINIPLAYER", "PAUSE provider=\(activeStream?.provider.badge ?? "-") at=\(String(format: "%.1f", currentTime))s")
            onLogEvent?("[MINIPLAYER] Pause \(activeStream?.provider.badge ?? "") @ \(String(format: "%.1f", currentTime))s")
        } else {
            // Never play music and YouTube video audio at the same time.
            if VideoPlayerCoordinator.shared.currentState.isPlaying || MainVideoWindowController.shared.isPiPActive {
                VideoPlayerCoordinator.shared.pause()
            }
            Self.hardMuteWebKit()
            // If track already finished at end, rewind cleanly to 0s before playing
            if duration > 5.0 && currentTime >= duration - 1.5 {
                player.seek(to: .zero)
                currentTime = 0
            }
            player.play()
            isPlaying = true
            HeroVideoOverlayView.shared.setPlayingImmediately(true, at: exactPlaybackTime)
            statusMessage = "Playing via \(activeStream?.provider.badge ?? "")"
            BridgeIssueLogger.shared.info("MINIPLAYER", "PLAY provider=\(activeStream?.provider.badge ?? "-") at=\(String(format: "%.1f", currentTime))s")
            onLogEvent?("[MINIPLAYER] Play \(activeStream?.provider.badge ?? "") @ \(String(format: "%.1f", currentTime))s")
        }
        emit()
    }

    // MARK: - Equal-Power AutoMix Crossfade (5.0s cosine/sine blend)

    private func maybeStartAutoMixCrossfade() {
        let fadeLen: Double = 5.0
        guard isAutoMixEnabled,
              !isCrossfading,
              !NowPlayingManager.shared.currentState.isRepeatOn,
              duration >= 30.0,
              let curVid = activeQuery?.videoId, !curVid.isEmpty,
              crossfadeTriggeredForVideoId != curVid,
              let next = nextUpTrack, !next.videoId.isEmpty else { return }

        let remaining = duration - currentTime
        guard remaining > 0.6 && remaining <= fadeLen else { return }
        crossfadeTriggeredForVideoId = curVid
        isCrossfading = true

        BridgeIssueLogger.shared.info("AUTOMIX", "Starting \(fadeLen)s equal-power crossfade → '\(next.title)' (rem=\(String(format: "%.1f", remaining))s)")
        Task {
            let result = await StreamBridgeResolver.shared.resolve(query: next, skipCache: false)
            await MainActor.run {
                guard self.isCrossfading, let nextStream = result.stream, let oldPlayer = self.player else {
                    self.isCrossfading = false
                    return
                }
                if self.endTriggeredForVideoId != curVid {
                    self.endTriggeredForVideoId = curVid
                    RatingPromptManager.shared.recordSongCompleted()
                }
                let opts: [String: Any] = nextStream.headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": nextStream.headers]
                let nextItem = AVPlayerItem(asset: AVURLAsset(url: nextStream.url, options: opts))
                nextItem.preferredForwardBufferDuration = 4.0
                EqualizerEngine.shared.attach(to: nextItem)
                let nextPlayer = AVPlayer(playerItem: nextItem)
                nextPlayer.volume = 0.0
                self.crossfadePlayer = nextPlayer
                nextPlayer.play()

                let startDate = Date()
                let actualFade = max(1.5, min(fadeLen, self.duration - self.currentTime))
                self.crossfadeTimer?.invalidate()
                self.crossfadeTimer = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] t in
                    guard let self else { t.invalidate(); return }
                    let p = min(1.0, Date().timeIntervalSince(startDate) / actualFade)
                    // Equal-power cosine/sine curve (constant perceived loudness!)
                    oldPlayer.volume = Float(cos(p * .pi * 0.5)) * self.outputVolume
                    nextPlayer.volume = Float(sin(p * .pi * 0.5)) * self.outputVolume
                    if p >= 1.0 {
                        t.invalidate()
                        self.crossfadeTimer = nil
                        self.finishCrossfade(nextStream: nextStream, nextQuery: result.query, nextPlayer: nextPlayer, nextTime: CMTimeGetSeconds(nextPlayer.currentTime()))
                    }
                }
            }
        }
    }

    private func finishCrossfade(nextStream: ResolvedStream, nextQuery: StreamQuery, nextPlayer: AVPlayer, nextTime: Double) {
        if let cur = activeQuery, !cur.videoId.isEmpty, playHistory.last?.videoId != cur.videoId {
            playHistory.append(cur)
            if playHistory.count > 50 { playHistory.removeFirst() }
        }
        userQueue.removeAll { !$0.videoId.isEmpty && $0.videoId == nextQuery.videoId }
        upNextQueue.removeAll { !$0.videoId.isEmpty && $0.videoId == nextQuery.videoId }
        notifyQueueChanged()
        let startAt = (nextTime.isFinite && nextTime > 0) ? nextTime : 0
        // Promote the already-playing crossfadePlayer directly so there is zero teardown/re-buffer stutter.
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfadePlayer = nil
        isCrossfading = false
        BridgeIssueLogger.shared.info("AUTOMIX", "Crossfade promoted → '\(nextQuery.title)' at \(String(format: "%.1f", startAt))s")
        play(stream: nextStream, query: nextQuery, startAt: startAt, resetExclusions: true, existingPlayer: nextPlayer)
    }

    // MARK: - PureRadioQueue (Zero-WebView, Strict Dedup, No Repeats!)

    public func prefetchRadioIfNeeded(seedVideoId: String) {
        guard isAutoSuggestEnabled, !seedVideoId.isEmpty, !isFetchingQueue else { return }
        if upNextQueue.count >= 6 { return }
        // Chain seed from the END of the queue (if non-empty) so radio keeps discovering NEW songs instead of repeating song #1!
        let chainSeed = upNextQueue.last?.videoId ?? seedVideoId
        isFetchingQueue = true
        queueSeedVideoId = chainSeed
        let seedTitle = activeQuery?.title ?? ""
        let seedArtist = activeQuery?.artist ?? ""
        let seedSongKey = Self.normalizedSongKey(title: seedTitle, artist: seedArtist)

        Task {
            let tracks = await InnerTubeStreamProvider.shared.fetchRadioUpNext(videoId: chainSeed, limit: 25)
            await MainActor.run {
                self.isFetchingQueue = false
                guard !tracks.isEmpty else { return }

                let existingVids = Set(self.userQueue.map(\.videoId) + self.upNextQueue.map(\.videoId))
                let existingSongKeys = Set((self.userQueue + self.upNextQueue).map { Self.normalizedSongKey(title: $0.title, artist: $0.artist) })
                let recentVids = Set(self.recentVideoIds)
                let recentKeys = Set(self.recentSongKeys)
                var batchVids: Set<String> = []
                var batchSongKeys: Set<String> = []

                let fresh = tracks.filter { t in
                    guard !t.videoId.isEmpty, t.videoId != seedVideoId, t.videoId != chainSeed else { return false }
                    let sk = Self.normalizedSongKey(title: t.title, artist: t.artist)
                    if sk == seedSongKey { return false }
                    if existingVids.contains(t.videoId) || recentVids.contains(t.videoId) { return false }
                    if existingSongKeys.contains(sk) || recentKeys.contains(sk) { return false }
                    if !batchVids.insert(t.videoId).inserted { return false }
                    if sk != "|" && !batchSongKeys.insert(sk).inserted { return false }
                    return true
                }

                self.upNextQueue.append(contentsOf: fresh)
                self.notifyQueueChanged()
                BridgeIssueLogger.shared.info("QUEUE", "PureRadioQueue added \(fresh.count)/\(tracks.count) unique songs (dropped \(tracks.count - fresh.count) dupes/recent) seed='\(chainSeed)' totalUpNext=\(self.upNextQueue.count)")
                self.onLogEvent?("[QUEUE] Added \(fresh.count) fresh tracks (strict dedup)")
                self.preloadNextTrack()
            }
        }
    }

    /// Quota-smart late prefetch: warms addons for the next song only when ≤15s remain
    /// in the current track, so rapid skipping never burns daily addon API credits.
    private func maybeStartLateAddonPrefetch() {
        guard duration >= 25.0,
              let curVid = activeQuery?.videoId, !curVid.isEmpty,
              lateAddonPrefetchedForVideoId != curVid,
              let next = nextUpTrack, !next.videoId.isEmpty,
              AddonStreamProvider.shared.shouldTry(next) else { return }
        let remaining = duration - currentTime
        guard remaining > 1.0 && remaining <= 15.0 else { return }
        lateAddonPrefetchedForVideoId = curVid
        Task {
            _ = await StreamBridgeResolver.shared.resolveBest(query: next, allowAddons: true, skipCache: false)
        }
    }

    /// Pro-player preload: silently warms the NEXT track's FREE direct audio stream & video URLs.
    /// Quota-limited addons are prefetched only in `maybeStartLateAddonPrefetch()` (last 15s of track).
    public func preloadNextTrack() {
        guard let next = nextUpTrack, !next.videoId.isEmpty, next.videoId != preloadedVideoId else { return }
        preloadedVideoId = next.videoId
        preloadTask?.cancel()
        preloadTask = Task {
            // Brief yield so current track gets full bandwidth on start
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            let vid = next.videoId
            async let audioWarm: (result: BridgeResolutionResult, comparison: StreamBridgeResolver.ComparisonResult?) = StreamBridgeResolver.shared.resolveBest(query: next, allowAddons: false, skipCache: false)
            // Strictly audio-only unless Hero Video or Fullscreen Video is actively visible (saves CPU, RAM & bandwidth)
            let shouldWarmVideo = await MainActor.run { HeroVideoOverlayView.shared.isVideoModeActivelyShowing }
            if shouldWarmVideo {
                async let videoWarm = InnerTubeStreamProvider.shared.resolveVideoStreamForTrack(
                    videoId: vid,
                    title: next.title,
                    artist: next.artist,
                    durationSec: next.durationSec,
                    maxHeight: InnerTubeStreamProvider.HeroVideoQuality.current.maxHeight(isFullscreen: true)
                )
                let (_, _) = await (audioWarm, videoWarm)
                if !Task.isCancelled {
                    BridgeIssueLogger.shared.info("PRELOAD", "Warmed next track audio+video cache vid='\(vid)' ('\(next.title)')")
                }
            } else {
                _ = await audioWarm
                if !Task.isCancelled {
                    BridgeIssueLogger.shared.info("PRELOAD", "Warmed next track audio-only cache vid='\(vid)' ('\(next.title)')")
                }
            }
        }
    }

    public func insertPlayNext(_ query: StreamQuery) {
        if !query.videoId.isEmpty {
            userQueue.removeAll { $0.videoId == query.videoId }
            upNextQueue.removeAll { $0.videoId == query.videoId }
        } else {
            let key = Self.normalizedSongKey(title: query.title, artist: query.artist)
            if key != "|" {
                userQueue.removeAll { Self.normalizedSongKey(title: $0.title, artist: $0.artist) == key }
            }
        }
        userQueue.insert(query, at: 0)
        BridgeIssueLogger.shared.info("QUEUE", "PLAY_NEXT → '\(query.title)' — \(query.artist) (vid=\(query.videoId), userQueue=\(userQueue.count), radio=\(upNextQueue.count))")
        onLogEvent?("[QUEUE] Play Next: '\(query.title)' — \(query.artist)")
        notifyQueueChanged()
        preloadNextTrack()
    }

    public func appendToQueue(_ query: StreamQuery) {
        if !query.videoId.isEmpty {
            userQueue.removeAll { $0.videoId == query.videoId }
            upNextQueue.removeAll { $0.videoId == query.videoId }
        } else {
            let key = Self.normalizedSongKey(title: query.title, artist: query.artist)
            if key != "|" {
                userQueue.removeAll { Self.normalizedSongKey(title: $0.title, artist: $0.artist) == key }
            }
        }
        userQueue.append(query)
        BridgeIssueLogger.shared.info("QUEUE", "ADD_TO_QUEUE → '\(query.title)' — \(query.artist) (vid=\(query.videoId), userQueue=\(userQueue.count), radio=\(upNextQueue.count))")
        onLogEvent?("[QUEUE] Added to Queue: '\(query.title)' — \(query.artist)")
        notifyQueueChanged()
        if userQueue.count == 1 {
            preloadNextTrack()
        }
    }

    /// Plays the item at `index` in `combinedUpNext` (userQueue + upNextQueue), consuming items before it.
    public func playFromCombinedQueue(at index: Int) {
        let total = userQueue.count + upNextQueue.count
        guard index >= 0, index < total else { return }
        if let cur = activeQuery, !cur.videoId.isEmpty, playHistory.last?.videoId != cur.videoId {
            playHistory.append(cur)
            if playHistory.count > 50 { playHistory.removeFirst() }
        }
        let target: StreamQuery
        if index < userQueue.count {
            target = userQueue.remove(at: index)
        } else {
            let radioIdx = index - userQueue.count
            target = upNextQueue.remove(at: radioIdx)
        }
        notifyQueueChanged()
        startQueuedTrack(target, source: "combined[\(index)]")
        preloadNextTrack()
    }

    /// Removes the item at `index` in `combinedUpNext`.
    public func removeFromCombinedQueue(at index: Int) {
        if index >= 0 && index < userQueue.count {
            userQueue.remove(at: index)
            notifyQueueChanged()
            preloadNextTrack()
            return
        }
        let radioIdx = index - userQueue.count
        if radioIdx >= 0 && radioIdx < upNextQueue.count {
            upNextQueue.remove(at: radioIdx)
            notifyQueueChanged()
            preloadNextTrack()
        }
    }

    /// Moves an item within `combinedUpNext`. Moving a radio song above or inside `userQueue` promotes it to `userQueue`.
    public func moveInCombinedQueue(from fromIndex: Int, to toIndex: Int) {
        var combined = combinedUpNext
        guard fromIndex >= 0, fromIndex < combined.count, toIndex >= 0, toIndex < combined.count, fromIndex != toIndex else { return }
        let userCount = userQueue.count
        let moved = combined.remove(at: fromIndex)
        combined.insert(moved, at: toIndex)

        var newUserCount = userCount
        if fromIndex < userCount && toIndex >= userCount {
            newUserCount = max(0, userCount - 1)
        } else if fromIndex >= userCount && toIndex < userCount {
            newUserCount = min(combined.count, userCount + 1)
        }
        userQueue = Array(combined.prefix(newUserCount))
        upNextQueue = Array(combined.dropFirst(newUserCount))
        notifyQueueChanged()
        preloadNextTrack()
    }

    private func startQueuedTrack(_ next: StreamQuery, source: String) {
        isAdvancingFromQueue = true
        if !next.videoId.isEmpty {
            BridgeIssueLogger.shared.info("MINIPLAYER", "NEXT (\(source)) → '\(next.title)' — \(next.artist) (vid=\(next.videoId), userLeft=\(userQueue.count), radioLeft=\(upNextQueue.count))")
            onLogEvent?("[MINIPLAYER] NEXT → '\(next.title)' — \(next.artist)")
            PlaylistManager.shared.playOnlineVideo(videoId: next.videoId, overrideTitle: next.title, overrideArtist: next.artist, overrideDuration: next.durationSec)
            return
        }
        // Fallback when a queued entry has no videoId: resolve by title/artist instead of silently dropping it.
        let searchText = "\(next.title) \(next.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchText.isEmpty else { return }
        BridgeIssueLogger.shared.warn("QUEUE", "NEXT (\(source)) missing vid; resolving via search '\(searchText)'")
        YTMClient.shared.searchTracks(query: searchText, filter: .songs, limit: 1) { [weak self] result in
            DispatchQueue.main.async {
                guard case .success(let tracks) = result, let hit = tracks.first, !hit.videoId.isEmpty else {
                    BridgeIssueLogger.shared.warn("QUEUE", "Fallback search returned no track for '\(searchText)'")
                    self?.playNext(recordHistory: false)
                    return
                }
                PlaylistManager.shared.playOnlineVideo(
                    videoId: hit.videoId,
                    overrideTitle: next.title.isEmpty ? hit.title : next.title,
                    overrideArtist: next.artist.isEmpty ? hit.artist : next.artist,
                    overrideDuration: next.durationSec
                )
            }
        }
    }

    public func playNext(recordHistory: Bool = true) {
        if recordHistory, let cur = activeQuery, !cur.videoId.isEmpty {
            if playHistory.last?.videoId != cur.videoId {
                playHistory.append(cur)
                if playHistory.count > 50 { playHistory.removeFirst() }
            }
        }

        if !userQueue.isEmpty {
            let next = userQueue.removeFirst()
            notifyQueueChanged()
            startQueuedTrack(next, source: "userQueue")
            preloadNextTrack()
            return
        }

        if !upNextQueue.isEmpty {
            let next = upNextQueue.removeFirst()
            notifyQueueChanged()
            startQueuedTrack(next, source: "radio")
            preloadNextTrack()
            return
        }

        // Queue empty: fetch radio on demand and immediately advance
        let seed = activeQuery?.videoId ?? UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        guard !seed.isEmpty else { return }
        onLogEvent?("[QUEUE] Fetching next Radio song for vid='\(seed)'…")
        Task {
            let tracks = await InnerTubeStreamProvider.shared.fetchRadioUpNext(videoId: seed, limit: 20)
            await MainActor.run {
                guard let first = tracks.first else {
                    BridgeIssueLogger.shared.warn("QUEUE", "No Up Next tracks returned for '\(seed)'")
                    return
                }
                self.upNextQueue = Array(tracks.dropFirst())
                self.notifyQueueChanged()
                BridgeIssueLogger.shared.info("MINIPLAYER", "NEXT (fetched) → '\(first.title)' — \(first.artist) (vid=\(first.videoId))")
                self.onLogEvent?("[MINIPLAYER] NEXT → '\(first.title)' — \(first.artist)")
                PlaylistManager.shared.playOnlineVideo(videoId: first.videoId, overrideTitle: first.title, overrideArtist: first.artist, overrideDuration: first.durationSec)
            }
        }
    }

    public func playPrevious() {
        if currentTime > 3.0 {
            seek(to: 0.0)
            return
        }
        guard let prev = playHistory.popLast() else {
            seek(to: 0.0)
            return
        }
        if let cur = activeQuery, !cur.videoId.isEmpty {
            userQueue.insert(cur, at: 0)
            notifyQueueChanged()
        }
        isAdvancingFromQueue = true
        BridgeIssueLogger.shared.info("MINIPLAYER", "PREV → '\(prev.title)' — \(prev.artist) (vid=\(prev.videoId))")
        onLogEvent?("[MINIPLAYER] PREV → '\(prev.title)' — \(prev.artist)")
        PlaylistManager.shared.playOnlineVideo(videoId: prev.videoId, overrideTitle: prev.title, overrideArtist: prev.artist, overrideDuration: prev.durationSec)
    }

    public func seek(to seconds: Double) {
        guard let player else { return }
        cancelCrossfade()
        let clamped = max(0, duration > 0 ? min(duration, seconds) : seconds)
        if duration > 10.0 && clamped < duration - 6.0 {
            endTriggeredForVideoId = ""
            crossfadeTriggeredForVideoId = ""
        }
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        HeroVideoOverlayView.shared.syncNow(to: clamped)
        persistLastTrack(stream: activeStream, query: activeQuery, time: clamped)
        BridgeIssueLogger.shared.info("MINIPLAYER", "SEEK provider=\(activeStream?.provider.badge ?? "-") to=\(String(format: "%.1f", clamped))s")
        onLogEvent?("[MINIPLAYER] Seek → \(String(format: "%.1f", clamped))s")
        emit()
    }

    /// Zero-gap background lossless upgrade: silently buffers the higher-quality stream
    /// (e.g. 24-bit FLAC from an addon) while fast-start audio keeps playing, then crossfades
    /// in 150ms once `.readyToPlay` and promotes the AVPlayer directly (zero silence or click!).
    public func seamlessUpgrade(
        to stream: ResolvedStream,
        query: StreamQuery,
        generation: UInt64,
        fallbackStreams: [ResolvedStream]
    ) {
        guard generation == playGeneration,
              activeQuery?.videoId == query.videoId,
              !isSwitchingAudioSource,
              !isCrossfading,
              let cur = activeStream,
              let oldPlayer = player,
              stream.qualityScore > cur.qualityScore else { return }

        // Never hot-swap to a mismatched edit while video is actively visible.
        if HeroVideoOverlayView.shared.isVideoModeActivelyShowing,
           cur.provider == .innerTube,
           cur.matchedDurationSec > 10,
           stream.matchedDurationSec > 10,
           abs(stream.matchedDurationSec - cur.matchedDurationSec) > 2.5 {
            return
        }

        cancelUpgrade()
        upgradeGeneration &+= 1
        let myUpgradeGen = upgradeGeneration

        var keptFallbacks = fallbackStreams
        if !keptFallbacks.contains(where: { $0.url == cur.url }) {
            keptFallbacks.insert(cur, at: 0)
        }

        let opts: [String: Any] = stream.headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
        let nextItem = AVPlayerItem(asset: AVURLAsset(url: stream.url, options: opts))
        nextItem.preferredForwardBufferDuration = 4.0
        EqualizerEngine.shared.attach(to: nextItem)
        let nextPlayer = AVPlayer(playerItem: nextItem)
        nextPlayer.volume = 0.0
        self.upgradePlayer = nextPlayer

        BridgeIssueLogger.shared.info("UPGRADE", "Pre-buffering \(stream.provider.badge) '\(stream.detail)' silently behind \(cur.provider.badge)…")
        upgradeStatusObs = nextItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, myUpgradeGen == self.upgradeGeneration,
                      generation == self.playGeneration,
                      self.activeQuery?.videoId == query.videoId else { return }
                switch item.status {
                case .readyToPlay:
                    let targetSec = max(0, self.exactPlaybackTime + 0.08)
                    let targetTime = CMTime(seconds: targetSec, preferredTimescale: 600)
                    nextPlayer.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                        DispatchQueue.main.async {
                            guard let self, finished, myUpgradeGen == self.upgradeGeneration,
                                  generation == self.playGeneration,
                                  self.activeQuery?.videoId == query.videoId else {
                                if !finished { self?.cancelUpgrade() }
                                return
                            }
                            if self.isPlaying { nextPlayer.play() }
                            let startDate = Date()
                            let fadeLen: TimeInterval = 0.15
                            self.upgradeTimer?.invalidate()
                            self.upgradeTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] t in
                                guard let self, myUpgradeGen == self.upgradeGeneration else { t.invalidate(); return }
                                let p = min(1.0, Date().timeIntervalSince(startDate) / fadeLen)
                                oldPlayer.volume = Float(cos(p * .pi * 0.5)) * self.outputVolume
                                nextPlayer.volume = Float(sin(p * .pi * 0.5)) * self.outputVolume
                                if p >= 1.0 {
                                    t.invalidate()
                                    self.upgradeTimer = nil
                                    self.upgradeStatusObs?.invalidate()
                                    self.upgradeStatusObs = nil
                                    self.upgradePlayer = nil
                                    self.lastUpgradedAt = Date()
                                    let promotedAt = max(0, CMTimeGetSeconds(nextPlayer.currentTime()))
                                    BridgeIssueLogger.shared.info("UPGRADE", "Gapless swap complete → \(stream.provider.badge) '\(stream.detail)' at \(String(format: "%.2f", promotedAt))s")
                                    self.onLogEvent?("[UPGRADE] Gapless swap to \(stream.detail)")
                                    self.play(stream: stream, query: query, startAt: promotedAt, resetExclusions: false, existingPlayer: nextPlayer, fallbackStreams: keptFallbacks)
                                }
                            }
                        }
                    }
                case .failed:
                    let err = item.error?.localizedDescription ?? "unknown"
                    BridgeIssueLogger.shared.warn("UPGRADE", "Silent upgrade failed ('\(err)') — keeping \(cur.provider.badge)")
                    self.cancelUpgrade()
                default:
                    break
                }
            }
        }
    }

    /// Switches the currently playing track's audio stream immediately to match the selected routing mode.
    /// Call after addon settings change so the current song switches at once.
    public func applyAddonChange() {
        guard activeStream != nil else { return }
        reResolveCurrentTrack(preferMode: StreamBridgeResolver.shared.routingMode)
    }

    /// Instant seek-preserving source & multi-addon switcher (`"auto"`, `"addon:<id>"`, `"saavn"`, `"ytm"`).
    /// Always keeps automatic best fallback so playback never stalls if a chosen addon fails.
    public func switchStreamSource(_ sourceKey: String, completion: ((ResolvedStream?, String) -> Void)? = nil) {
        if sourceKey.hasPrefix("addon:") {
            let addonId = String(sourceKey.dropFirst("addon:".count))
            AddonStreamProvider.shared.preferredAddonId = addonId
            StreamBridgeResolver.shared.routingMode = .auto
        } else if sourceKey == "saavn" {
            AddonStreamProvider.shared.preferredAddonId = nil
            if !StreamBridgeResolver.shared.isJioSaavnEnabled {
                StreamBridgeResolver.shared.isJioSaavnEnabled = true
            }
            StreamBridgeResolver.shared.routingMode = .jioSaavnFirst
        } else if sourceKey == "ytm" {
            AddonStreamProvider.shared.preferredAddonId = nil
            StreamBridgeResolver.shared.routingMode = .innerTubeFirst
        } else {
            AddonStreamProvider.shared.preferredAddonId = nil
            StreamBridgeResolver.shared.routingMode = .auto
        }
        StreamBridgeResolver.shared.clearCaches()

        guard let query = activeQuery, !query.videoId.isEmpty else {
            completion?(nil, "")
            return
        }
        guard !isSwitchingAudioSource else {
            completion?(nil, "Already switching source")
            return
        }
        isSwitchingAudioSource = true
        let targetVid = query.videoId
        let resumeAt = exactPlaybackTime
        let requestedAddonId: String? = sourceKey.hasPrefix("addon:") ? String(sourceKey.dropFirst("addon:".count)) : nil
        let exclude: Set<StreamProviderKind>
        if sourceKey == "ytm" {
            exclude = [.jioSaavn, .addon]
        } else if sourceKey == "saavn" {
            exclude = [.addon]
        } else {
            exclude = StreamBridgeResolver.shared.isJioSaavnEnabled ? [] : [.jioSaavn]
        }

        Task {
            var chosen: ResolvedStream?
            var fallbackReason = ""
            if let requestedAddonId {
                let addonStreams = await AddonStreamProvider.shared.resolveAll(query: query, targetAddonId: requestedAddonId)
                if let match = addonStreams.first(where: { $0.addonId == requestedAddonId }) ?? addonStreams.first {
                    chosen = match
                    if match.addonId != requestedAddonId {
                        fallbackReason = "Selected addon unavailable — fell back to \(match.activeSourceDisplayName)"
                    }
                } else {
                    fallbackReason = AddonStreamProvider.shared.lastStatus.isEmpty
                        ? "Selected addon unavailable — used automatic fallback"
                        : AddonStreamProvider.shared.lastStatus
                }
            }
            let result: BridgeResolutionResult? = chosen == nil
                ? await StreamBridgeResolver.shared.resolve(
                    query: query,
                    mode: sourceKey == "ytm" ? .innerTubeFirst : (sourceKey == "saavn" ? .jioSaavnFirst : .auto),
                    excludeProviders: exclude,
                    skipCache: true
                )
                : nil
            if var next = chosen ?? result?.stream {
                if !fallbackReason.isEmpty && next.addonId != requestedAddonId {
                    next.fallbackReason = fallbackReason
                }
                StreamBridgeResolver.shared.lastFallbackReason = next.fallbackReason
                let fallbacks = result?.fallbackStreams ?? []
                await MainActor.run {
                    self.isSwitchingAudioSource = false
                    guard self.activeQuery?.videoId == targetVid else {
                        completion?(nil, "")
                        return
                    }
                    self.play(stream: next, query: result?.query ?? query, startAt: resumeAt, resetExclusions: false, fallbackStreams: fallbacks)
                    BridgeIssueLogger.shared.info("STREAM", "Switched source '\(sourceKey)' → \(next.activeSourceDisplayName) (\(next.qualitySummary)) at \(String(format: "%.1f", resumeAt))s")
                    completion?(next, next.fallbackReason)
                }
            } else {
                await MainActor.run {
                    self.isSwitchingAudioSource = false
                    completion?(nil, fallbackReason.isEmpty ? "No fallback stream available" : fallbackReason)
                }
            }
        }
    }

    public func reResolveCurrentTrack(preferMode: StreamRoutingMode, completion: ((StreamProviderKind?) -> Void)? = nil) {
        let key: String
        switch preferMode {
        case .jioSaavnFirst: key = "saavn"
        case .innerTubeFirst: key = "ytm"
        case .auto:
            if let prefId = AddonStreamProvider.shared.preferredAddonId {
                key = "addon:\(prefId)"
            } else {
                key = "auto"
            }
        }
        switchStreamSource(key) { stream, _ in
            completion?(stream?.provider)
        }
    }

    /// Switches audio to InnerTube (exact same YouTube videoId as the music video) so
    /// Bollywood intros / skits / different studio edits never break lip-sync in fullscreen.
    public func switchToInnerTubeForVideoSync(completion: ((Bool) -> Void)? = nil) {
        guard let query = activeQuery, !query.videoId.isEmpty else {
            completion?(false)
            return
        }
        if activeStream?.provider == .innerTube {
            completion?(true)
            return
        }
        guard !isSwitchingAudioSource else {
            completion?(false)
            return
        }
        isSwitchingAudioSource = true
        let targetVid = query.videoId
        if let curStream = activeStream, curStream.provider == .jioSaavn || curStream.provider == .addon {
            savedSaavnBeforeVideoSync = (videoId: targetVid, stream: curStream, query: query)
        }
        BridgeIssueLogger.shared.info("SYNC", "Switching audio SAAVN → INNERTUBE for exact lip-sync (vid='\(targetVid)')")
        Task {
            let result = await StreamBridgeResolver.shared.resolve(
                query: query,
                excludeProviders: [.jioSaavn, .addon],
                skipCache: true
            )
            await MainActor.run {
                self.isSwitchingAudioSource = false
                guard self.activeQuery?.videoId == targetVid, let ytStream = result.stream, ytStream.provider == .innerTube else {
                    BridgeIssueLogger.shared.warn("SYNC", "Failed to switch audio to INNERTUBE for vid='\(targetVid)'")
                    completion?(false)
                    return
                }
                let resumeAt = self.exactPlaybackTime
                self.play(stream: ytStream, query: result.query, startAt: resumeAt, resetExclusions: false)
                BridgeIssueLogger.shared.info("SYNC", "Audio LOCKED to INNERTUBE at \(String(format: "%.2f", resumeAt))s (vid='\(targetVid)')")
                self.onLogEvent?("[SYNC] Fullscreen audio locked to YouTube (exact lip-sync)")
                completion?(true)
            }
        }
    }

    /// Restores cached JioSaavn 320kbps audio when exiting fullscreen video (if auto-switched earlier).
    public func restoreSaavnAfterVideoSync(completion: ((Bool) -> Void)? = nil) {
        guard let saved = savedSaavnBeforeVideoSync else {
            completion?(false)
            return
        }
        savedSaavnBeforeVideoSync = nil
        guard activeQuery?.videoId == saved.videoId,
              activeStream?.provider == .innerTube,
              !saved.stream.isExpired else {
            completion?(false)
            return
        }
        let resumeAt = exactPlaybackTime
        play(stream: saved.stream, query: saved.query, startAt: resumeAt, resetExclusions: true)
        BridgeIssueLogger.shared.info("SYNC", "Restored SAAVN 320k audio after fullscreen exit at \(String(format: "%.2f", resumeAt))s (vid='\(saved.videoId)')")
        onLogEvent?("[SYNC] Restored JioSaavn 320k studio audio")
        completion?(true)
    }

    /// Clears saved Saavn snapshot if user manually chooses to stay on YT audio.
    public func clearSavedVideoSyncAudio() {
        savedSaavnBeforeVideoSync = nil
    }

    public func stop(clearState: Bool = true) {
        if let token = timeObserver, let player {
            player.removeTimeObserver(token)
        }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let obs = failObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = stallObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = errorLogObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs) }
        failObserver = nil
        stallObserver = nil
        errorLogObserver = nil
        endObserver = nil
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfadePlayer?.pause()
        crossfadePlayer?.currentItem?.audioMix = nil
        crossfadePlayer?.replaceCurrentItem(with: nil)
        crossfadePlayer = nil
        cancelUpgrade()
        player?.pause()
        // Explicitly release MTAudioProcessingTap immediately before dropping AVPlayerItem.
        player?.currentItem?.audioMix = nil
        player?.replaceCurrentItem(with: nil)
        player = nil
        isPlaying = false
        if clearState {
            playGeneration &+= 1
            savedSaavnBeforeVideoSync = nil
            activeStream = nil
            activeQuery = nil
            lastInterceptedVideoId = ""
            currentTime = 0
            duration = 0
            excludedProviders.removeAll()
            excludedAddonIds.removeAll()
            excludedURLs.removeAll()
            fallbackStreams.removeAll()
            statusMessage = "Stopped"
            emit()
        }
    }

    /// Simulates a 403 / stream drop mid-song, trying the next CDN mirror / ranked addon
    /// / JioSaavn / InnerTube fallback instantaneously and resuming from currentTime.
    public func handleMidStreamFailure(reason: String) {
        guard let query = activeQuery else { return }
        let resumeAt = currentTime
        if let failed = activeStream {
            if failed.url.isFileURL {
                StreamAudioCache.shared.remove(videoId: query.videoId)
            }
            excludedURLs.insert(failed.url)
            let isDecodeError = reason.lowercased().contains("cannot decode") || reason.lowercased().contains("decode")
            if failed.provider == .addon && !failed.addonId.isEmpty {
                // If an addon FLAC fails to decode (especially right after a seek/upgrade), skip all mirrors
                // of that same file immediately instead of stuttering through M1 -> M2 -> M3 -> M4!
                let skipAllMirrors = isDecodeError
                let hasOtherMirror = !skipAllMirrors && fallbackStreams.contains {
                    $0.addonId == failed.addonId && !excludedURLs.contains($0.url) && !$0.isExpired
                }
                if !hasOtherMirror {
                    excludedAddonIds.insert(failed.addonId)
                    fallbackStreams.removeAll { $0.addonId == failed.addonId && $0.matchedId == failed.matchedId }
                }
                AddonStreamProvider.shared.report("Addon stream failed (\(failed.detail)): \(reason)")
            } else {
                excludedProviders.insert(failed.provider)
            }
            StreamBridgeResolver.shared.invalidate(videoId: query.videoId)
        }

        // Instant 0ms failover to the next mirror or highest-quality candidate already ranked for this song.
        while !fallbackStreams.isEmpty {
            let candidate = fallbackStreams.removeFirst()
            let addonExcluded = !candidate.addonId.isEmpty && excludedAddonIds.contains(candidate.addonId)
            if candidate.isExpired || excludedURLs.contains(candidate.url) || excludedProviders.contains(candidate.provider) || addonExcluded {
                continue
            }
            BridgeIssueLogger.shared.warn("FALLBACK", "INSTANT_SWAP reason='\(reason)' → \(candidate.provider.badge) '\(candidate.detail)' (\(candidate.qualitySummary)) at \(String(format: "%.1f", resumeAt))s")
            if activeStream?.provider == .addon && candidate.provider != .addon {
                FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Addon stream failed, switched to \(candidate.provider.rawValue)")
            }
            play(stream: candidate, query: query, startAt: resumeAt, resetExclusions: false)
            return
        }

        if activeStream?.provider == .addon {
            FloatingHUDWindowController.shared.showCustomTextOverlay(text: "Addon stream failed, using another source")
        }

        statusMessage = "Mid-stream drop (\(reason)) → falling back from \(String(format: "%.1f", resumeAt))s…"
        BridgeIssueLogger.shared.warn("FALLBACK", "DROP reason='\(reason)' resumeAt=\(String(format: "%.1f", resumeAt))s excluded=\(excludedProviders.map(\.badge).joined(separator: ",")) excludedAddons=\(excludedAddonIds.count)")
        emit()

        let exclusions = excludedProviders
        let addonExclusions = excludedAddonIds
        Task {
            let result = await StreamBridgeResolver.shared.resolve(
                query: query,
                excludeProviders: exclusions,
                excludeAddonIds: addonExclusions,
                skipCache: true
            )
            await MainActor.run {
                self.onFallbackResult?(result)
                if let next = result.stream {
                    self.play(stream: next, query: result.query, startAt: resumeAt, resetExclusions: false, fallbackStreams: result.fallbackStreams)
                } else if let wvId = result.webViewFallbackVideoId {
                    self.stop(clearState: true)
                    self.statusMessage = "Escalated to WebView playback (\(wvId) @ \(String(format: "%.1f", resumeAt))s)"
                    self.emit()
                    PlaylistManager.shared.playOnlineVideoRawWebView(videoId: wvId)
                    if resumeAt > 1.0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            NowPlayingManager.shared.seek(to: resumeAt)
                        }
                    }
                } else {
                    self.stop(clearState: true)
                    self.statusMessage = "All tiers failed"
                    self.emit()
                }
            }
        }
    }

    public static func hardMuteWebKit() {
        NowPlayingManager.shared.evaluateJS("""
        (function(){
            try {
                document.querySelectorAll('video, audio').forEach(function(el) {
                    el.muted = true;
                    el.volume = 0;
                    if (!el.paused) el.pause();
                });
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.pauseVideo === 'function') p.pauseVideo();
                if (p && typeof p.mute === 'function') p.mute();
            } catch(e){}
        })();
        """)
    }

    private func emit() {
        var obsKbps = 0.0
        var txMB = 0.0
        var bufAhead = 0.0
        if let item = player?.currentItem {
            if let ev = item.accessLog()?.events.last {
                if ev.observedBitrate > 0 { obsKbps = ev.observedBitrate / 1000.0 }
                if ev.numberOfBytesTransferred > 0 { txMB = Double(ev.numberOfBytesTransferred) / (1024.0 * 1024.0) }
            }
            if let range = item.loadedTimeRanges.last?.timeRangeValue {
                let end = CMTimeGetSeconds(CMTimeAdd(range.start, range.duration))
                if end.isFinite { bufAhead = max(0, end - currentTime) }
            }
        }

        if Date().timeIntervalSince(lastSavedTimeAt) >= 2.0, isPlaying {
            lastSavedTimeAt = Date()
            persistLastTrack(stream: activeStream, query: activeQuery, time: currentTime)
        }

        let snap = PlaybackSnapshot(
            isPlaying: isPlaying,
            currentTime: currentTime,
            duration: duration,
            activeStream: activeStream,
            query: activeQuery,
            statusMessage: statusMessage,
            observedKbps: obsKbps,
            transferredMB: txMB,
            bufferAheadSec: bufAhead
        )
        onUpdate?(snap)

        // Drive our OFFICIAL Mooziac Dynamic Island miniplayer live!
        if let stream = activeStream {
            var state = NowPlayingManager.shared.currentState
            let displayTitle = !stream.matchedTitle.isEmpty ? stream.matchedTitle : (activeQuery?.title ?? "")
            let displayArtist = !stream.matchedArtist.isEmpty ? stream.matchedArtist : (activeQuery?.artist ?? "")
            let baseArtist = displayArtist.isEmpty ? "" : displayArtist
            state.title = displayTitle.isEmpty ? "Playing" : displayTitle
            state.artist = baseArtist
            let resolvedVideoId = (activeQuery?.videoId.isEmpty == false ? activeQuery?.videoId : nil) ?? stream.matchedId
            state.videoId = resolvedVideoId
            state.trackID = resolvedVideoId
            state.isLiked = resolveIsLiked(for: resolvedVideoId)
            if !stream.artworkUrl.isEmpty {
                state.artworkUrl = stream.artworkUrl
            }
            state.isPlaying = isPlaying
            state.currentTime = currentTime
            state.duration = duration
            state.playbackRate = isPlaying ? 1.0 : 0.0
            state.hostTimestamp = CACurrentMediaTime()
            state.engineMode = .online
            state.hasVideo = !(activeQuery?.videoId ?? "").isEmpty
            NowPlayingManager.shared.currentState = state
            NowPlayingManager.shared.notifyObservers(state)
            NowPlayingManager.shared.updateSystemNowPlayingInfo(state)
        }
    }
}
