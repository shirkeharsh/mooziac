import AppKit
import WebKit
import MediaPlayer


extension NowPlayingManager {
    func updateSystemNowPlayingInfo(_ state: PlaybackState, artwork: NSImage? = nil) {
        // When online via WebKit, WebKit natively manages the single Now Playing session.
        // Use MPNowPlayingInfoCenter for local offline audio OR zero-WebView Bridge playback.
        guard engineMode == .offline || BridgePlayerEngine.shared.activeStream != nil else {
            if MPNowPlayingInfoCenter.default().nowPlayingInfo != nil {
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            }
            return
        }

        let center = MPNowPlayingInfoCenter.default()
        var info = center.nowPlayingInfo ?? [:]

        if !state.title.isEmpty { info[MPMediaItemPropertyTitle] = state.title }
        if !state.artist.isEmpty { info[MPMediaItemPropertyArtist] = state.artist }
        if !state.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = state.album }

        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = state.currentTime
        info[MPMediaItemPropertyPlaybackDuration] = state.duration
        info[MPNowPlayingInfoPropertyPlaybackRate] = state.isPlaying ? 1.0 : 0.0

        let trackKey = state.videoId.isEmpty ? state.artworkUrl : state.videoId
        if lastNowPlayingTrackKey != trackKey {
            lastNowPlayingTrackKey = trackKey
            if let artImg = artwork {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artImg.size) { _ in artImg }
            } else {
                info.removeValue(forKey: MPMediaItemPropertyArtwork)
            }
        } else if let artImg = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artImg.size) { _ in artImg }
        }

        center.nowPlayingInfo = info
        center.playbackState = state.isPlaying ? .playing : .paused
    }
    
    /// Shared JS block that finds and starts a playable track on `music.youtube.com`
    /// when no track is loaded yet (for example right after an account switch).
    private static let playFromPageJS = """
        function triggerClick(element) {
            if (!element) return false;
            try {
                element.scrollIntoView({ behavior: 'instant', block: 'center' });
                var opts = { bubbles: true, cancelable: true, view: window };
                element.dispatchEvent(new MouseEvent('mousedown', opts));
                element.dispatchEvent(new MouseEvent('mouseup', opts));
                element.dispatchEvent(new MouseEvent('click', opts));
                if (typeof element.click === 'function') { element.click(); }
                return true;
            } catch(e) {
                try { element.click(); return true; } catch(err) { return false; }
            }
        }

        function resolveFirstWatchFromDOM() {
            try {
                var app = document.querySelector('ytmusic-app');
                if (!app || typeof app.resolveCommand !== 'function') return false;
                var cards = document.querySelectorAll('ytmusic-responsive-list-item-renderer, ytmusic-two-row-item-renderer');
                for (var i = 0; i < cards.length; i++) {
                    var data = cards[i].data;
                    if (!data) continue;
                    var nav = data.navigationEndpoint ||
                              (data.overlay && data.overlay.musicItemThumbnailOverlayRenderer && data.overlay.musicItemThumbnailOverlayRenderer.content && data.overlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer && data.overlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer.playNavigationEndpoint);
                    if (nav && nav.watchEndpoint && nav.watchEndpoint.videoId) {
                        app.resolveCommand({ watchEndpoint: nav.watchEndpoint });
                        return true;
                    }
                    if (nav && nav.watchPlaylistEndpoint && nav.watchPlaylistEndpoint.playlistId) {
                        app.resolveCommand({ watchPlaylistEndpoint: nav.watchPlaylistEndpoint });
                        return true;
                    }
                }
                var anchor = document.querySelector('a[href*="watch?v="]');
                if (anchor) {
                    var m = (anchor.getAttribute('href') || '').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                    if (m && m[1]) {
                        app.resolveCommand({ watchEndpoint: { videoId: m[1] } });
                        return true;
                    }
                }
            } catch(e) {}
            return false;
        }

        function playRandomFromPage() {
            var playBtns = Array.from(document.querySelectorAll(
                'ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-two-row-item-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-card-shelf-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-shelf-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-item-section-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-carousel-shelf-basic-header-renderer ytmusic-play-button-renderer #button, ' +
                'ytmusic-play-button-renderer #button, ' +
                'ytmusic-play-button-renderer, ' +
                '.play-button'
            )).filter(function(el) {
                return (el.offsetWidth > 0 || el.offsetHeight > 0 || el.offsetParent !== null);
            });

            if (playBtns.length > 0) {
                var idx = Math.floor(Math.random() * playBtns.length);
                if (triggerClick(playBtns[idx])) return true;
            }

            if (resolveFirstWatchFromDOM()) return true;

            var links = Array.from(document.querySelectorAll(
                'ytmusic-responsive-list-item-renderer a.yt-simple-endpoint, ' +
                'ytmusic-two-row-item-renderer a.yt-simple-endpoint, ' +
                'a[href*="watch?v="]'
            ));
            if (links.length > 0) {
                var lIdx = Math.floor(Math.random() * links.length);
                if (triggerClick(links[lIdx])) return true;
            }
            return false;
        }
    """

    private func startBridgeIfIdle() -> Bool {
        guard StreamBridgeResolver.shared.isHookEnabled else { return false }
        let d = UserDefaults.standard
        let targetVid = !currentState.videoId.isEmpty ? currentState.videoId : (d.string(forKey: "YTM_lastVideoId") ?? "")
        if !targetVid.isEmpty {
            let lastUrl = d.string(forKey: "YTM_lastUrl") ?? ""
            let metaMatches = lastUrl.contains(targetVid)
            let savedTitle = metaMatches ? (d.string(forKey: "YTM_lastTitle") ?? "") : ""
            let savedArtist = metaMatches ? (d.string(forKey: "YTM_lastArtist") ?? "") : ""
            let savedDur = metaMatches ? d.double(forKey: "YTM_lastDuration") : 0
            let savedTime = metaMatches ? d.double(forKey: "YTM_lastTime") : 0
            BridgeIssueLogger.shared.info("MINIPLAYER", "PLAY_LAST_SAVED vid='\(targetVid)' title='\(savedTitle)' at=\(String(format: "%.1f", savedTime))s (zero WebView!)")
            BridgePlayerEngine.shared.pendingResumeTime = savedTime
            PlaylistManager.shared.playOnlineVideo(videoId: targetVid, overrideTitle: savedTitle, overrideArtist: savedArtist, overrideDuration: savedDur)
            return true
        }
        BridgeIssueLogger.shared.info("MINIPLAYER", "PLAY_DEFAULT_BRIDGE (no saved track yet)")
        Task {
            let q = await StreamBridgeResolver.shared.parseQuery(rawInput: "Kesariya Arijit Singh")
            await MainActor.run {
                if !q.videoId.isEmpty {
                    PlaylistManager.shared.playOnlineVideo(videoId: q.videoId, overrideTitle: q.title, overrideArtist: q.artist, overrideDuration: q.durationSec)
                }
            }
        }
        return true
    }

    // Playback Controls Injection using native #movie_player API or NativeAudioPlayer
    func togglePlayPause() {
        guard StatusItemManager.shared?.currentMode != .youtube else { return }
        if BridgePlayerEngine.shared.activeStream != nil {
            BridgePlayerEngine.shared.togglePlayPause()
            return
        }
        if startBridgeIfIdle() { return }
        if engineMode == .offline {
            if NativeAudioPlayer.shared.currentTrack == nil {
                NativeAudioPlayer.shared.playLastOrFirstTrack()
                return
            }
            NativeAudioPlayer.shared.togglePlayPause()
            return
        }

        // If network is offline and online player is idle with no track loaded, smoothly play offline library
        if !NetworkMonitor.shared.isReachable && (currentState.title.isEmpty || currentState.title == "Not Playing") && !currentState.isPlaying {
            if !LocalLibraryManager.shared.allTracks.isEmpty {
                engineMode = .offline
                NativeAudioPlayer.shared.playLastOrFirstTrack()
                return
            }
        }

        NativeAudioPlayer.shared.pause()

        if let mainVC = StatusItemManager.shared?.mainViewController {
            let currentUrl = mainVC.webViewContainer.webView.url?.absoluteString ?? ""
            if currentUrl.contains("accounts.google.com") {
                CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "Finish Google sign-in first")
                return
            }
            if !currentUrl.contains("music.youtube.com") {
                mainVC.webViewContainer.loadMusicHome(autoPlayRandom: true)
                return
            }
        }

        applyOptimisticPlayState(!currentState.isPlaying)
        if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            if currentState.isPlaying {
                ListenTogetherManager.shared.publishPlay(at: currentState.getAccurateTime())
            } else {
                ListenTogetherManager.shared.publishPause(at: currentState.getAccurateTime())
            }
        }

        let js = """
        (function() {
            var video = document.querySelector('video');
            var isCurrentlyPlaying = video ? (!video.paused && !video.ended) : false;
            var wantsPlay = !isCurrentlyPlaying;

            window.__mooziacAutoplayPending = wantsPlay;
            window.__mooziacPlaybackSuppressed = !wantsPlay;
            if (wantsPlay) {
                window.__mooziacBlockAutoplay = false;
                window.__mooziacAutoplayAttempts = 0;
                window.__mooziacAutoplayRetryScheduled = false;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                    window.__mooziacAudioOutput.prepare();
                }
                if (video && typeof window.__mooziacAttemptAutoplayRecovery === 'function') {
                    var btn = document.querySelector('.play-pause-button.ytmusic-player-bar') ||
                              document.querySelector('ytmusic-player-bar #play-pause-button') ||
                              document.querySelector('#play-pause-button');
                    window.__mooziacAttemptAutoplayRecovery(video, btn);
                }
            } else {
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.stop === 'function') {
                    window.__mooziacAudioOutput.stop();
                }
            }

            \(Self.playFromPageJS)

            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.getPlayerState === 'function') {
                    var state = player.getPlayerState();
                    var vidData = (typeof player.getVideoData === 'function') ? player.getVideoData() : null;
                    var hasVid = !!(vidData && vidData.video_id);
                    if (state === 1) {
                        player.pauseVideo();
                        return;
                    } else if (hasVid && (state === 2 || state === 3 || state === 5 || state === -1)) {
                        player.playVideo();
                        return;
                    }
                }
            } catch(e) {}

            var video = document.querySelector('video');
            if (video && video.readyState >= 2 && !isNaN(video.duration) && video.duration > 0) {
                if (video.paused) {
                    video.play().catch(function(){});
                } else {
                    video.pause();
                }
                return;
            }

            var playBtn = document.querySelector('ytmusic-player-bar #play-pause-button') ||
                          document.querySelector('#play-pause-button') ||
                          document.querySelector('.play-pause-button');
            if (playBtn && !playBtn.hasAttribute('disabled') && playBtn.getAttribute('aria-disabled') !== 'true') {
                var titleElem = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                var hasTrack = titleElem && titleElem.textContent && titleElem.textContent.trim().length > 0;
                if (hasTrack) {
                    triggerClick(playBtn);
                    return;
                }
            }

            if (!playRandomFromPage()) {
                var attempts = 0;
                var timer = setInterval(function() {
                    attempts++;
                    if (playRandomFromPage() || attempts > 25) {
                        clearInterval(timer);
                    }
                }, 200);
            }
        })();
        """
        evaluateJS(js)
    }
    
    func pause() {
        if BridgePlayerEngine.shared.activeStream != nil {
            if BridgePlayerEngine.shared.isPlaying { BridgePlayerEngine.shared.togglePlayPause() }
            return
        }
        if engineMode == .offline {
            NativeAudioPlayer.shared.pause()
            return
        }
        if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            ListenTogetherManager.shared.publishPause(at: currentState.getAccurateTime())
        }
        let js = """
        (function() {
            window.__mooziacAutoplayPending = false;
            window.__mooziacPlaybackSuppressed = true;
            window.__mooziacBlockAutoplay = true;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.stop === 'function') {
                window.__mooziacAudioOutput.stop();
            }
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.pauseVideo === 'function') {
                    player.pauseVideo();
                    return;
                }
            } catch(e) {}
            var video = document.querySelector('video');
            if (video && !video.paused) {
                video.pause();
            }
        })();
        """
        evaluateJS(js)
    }

    /// Explicitly pauses playback and updates state prior to system sleep (lid closed / sleep command).
    func pauseForSleep() {
        if currentState.currentTime > 0 {
            UserDefaults.standard.set(currentState.currentTime, forKey: "YTM_lastTime")
        }
        if BridgePlayerEngine.shared.activeStream != nil {
            if BridgePlayerEngine.shared.isPlaying {
                BridgePlayerEngine.shared.togglePlayPause()
            }
        } else if engineMode == .offline {
            NativeAudioPlayer.shared.pause()
        } else {
            let js = """
            (function() {
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.stop === 'function') {
                    window.__mooziacAudioOutput.stop();
                }
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player && typeof player.pauseVideo === 'function') {
                        player.pauseVideo();
                    }
                } catch(e) {}
                try {
                    var video = document.querySelector('video');
                    if (video && !video.paused) {
                        video.pause();
                    }
                } catch(e) {}
            })();
            """
            // Direct evaluation on main thread to guarantee prompt delivery before sleep suspension
            if let mainVC = StatusItemManager.shared?.mainViewController {
                mainVC.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }

        if currentState.isPlaying {
            currentState.isPlaying = false
            notifyObservers(currentState)
            updateSystemNowPlayingInfo(currentState)
        }
    }

    /// Enforces paused state when system wakes up (lid opened / sleep ended) so playback stays paused like Spotify/Apple Music.
    func enforcePausedStateOnWake() {
        if BridgePlayerEngine.shared.activeStream != nil {
            if BridgePlayerEngine.shared.isPlaying {
                BridgePlayerEngine.shared.togglePlayPause()
            }
            return
        }
        if engineMode == .offline {
            NativeAudioPlayer.shared.pause()
            return
        }
        let js = """
        (function() {
            window.__mooziacAutoplayPending = false;
            window.__mooziacPlaybackSuppressed = true;
            window.__mooziacBlockAutoplay = true;
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.pauseVideo === 'function') {
                    player.pauseVideo();
                }
            } catch(e) {}
            try {
                var video = document.querySelector('video');
                if (video && !video.paused) {
                    video.pause();
                }
            } catch(e) {}
        })();
        """
        evaluateJS(js)
    }
    
    func play() {
        guard StatusItemManager.shared?.currentMode != .youtube else { return }
        if BridgePlayerEngine.shared.activeStream != nil {
            if !BridgePlayerEngine.shared.isPlaying { BridgePlayerEngine.shared.togglePlayPause() }
            return
        }
        if startBridgeIfIdle() { return }
        if engineMode == .offline {
            if NativeAudioPlayer.shared.currentTrack == nil {
                NativeAudioPlayer.shared.playLastOrFirstTrack()
                return
            }
            NativeAudioPlayer.shared.play()
            return
        }

        NativeAudioPlayer.shared.pause()
        if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            ListenTogetherManager.shared.publishPlay(at: currentState.getAccurateTime())
        }

        if let mainVC = StatusItemManager.shared?.mainViewController {
            let currentUrl = mainVC.webViewContainer.webView.url?.absoluteString ?? ""
            if !currentUrl.contains("music.youtube.com") {
                mainVC.webViewContainer.loadMusicHome(autoPlayRandom: true)
                return
            }
        }

        let js = """
        (function() {
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            window.__mooziacAutoplayRetryScheduled = false;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }
            var video = document.querySelector('video');
            if (video && typeof window.__mooziacAttemptAutoplayRecovery === 'function') {
                var btn = document.querySelector('.play-pause-button.ytmusic-player-bar') ||
                          document.querySelector('ytmusic-player-bar #play-pause-button') ||
                          document.querySelector('#play-pause-button');
                window.__mooziacAttemptAutoplayRecovery(video, btn);
            }

            \(Self.playFromPageJS)

            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.getPlayerState === 'function') {
                    var state = player.getPlayerState();
                    var vidData = (typeof player.getVideoData === 'function') ? player.getVideoData() : null;
                    var hasVid = !!(vidData && vidData.video_id);
                    if (hasVid && (state === 2 || state === 3 || state === 5 || state === -1)) {
                        player.playVideo();
                        return;
                    } else if (state === 1) {
                        return;
                    }
                }
            } catch(e) {}

            var video = document.querySelector('video');
            if (video && video.readyState >= 2 && !isNaN(video.duration) && video.duration > 0 && video.paused) {
                video.play().catch(function(){});
                return;
            }

            if (!playRandomFromPage()) {
                var attempts = 0;
                var timer = setInterval(function() {
                    attempts++;
                    if (playRandomFromPage() || attempts > 25) {
                        clearInterval(timer);
                    }
                }, 200);
            }
        })();
        """
        evaluateJS(js)
    }
    
    func nextTrackFromJamPeerCommand() {
        runWithYTMDirectNext()
    }

    func previousTrackFromJamPeerCommand() {
        runWithYTMDirectPrevious()
    }

    private func runWithYTMDirectNext() {
        guard StatusItemManager.shared?.currentMode != .youtube, engineMode == .online else { return }
        skipGeneration &+= 1
        let currentSkipGen = skipGeneration
        beginOptimisticSkip()
        evaluateNextTrackJS(skipGen: currentSkipGen)
    }

    private func runWithYTMDirectPrevious() {
        guard StatusItemManager.shared?.currentMode != .youtube, engineMode == .online else { return }
        skipGeneration &+= 1
        let currentSkipGen = skipGeneration
        beginOptimisticSkip()
        evaluatePreviousTrackJS(skipGen: currentSkipGen)
    }

    func nextTrack() {
        if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            if ListenTogetherManager.shared.skipToNextInRoom() {
                return
            }
        }
        if PlaylistManager.shared.playNextSearchQueuedTrack() {
            return
        }
        guard StatusItemManager.shared?.currentMode != .youtube else { return }
        if engineMode == .offline {
            if NativeAudioPlayer.shared.currentTrack == nil {
                NativeAudioPlayer.shared.playLastOrFirstTrack()
                return
            }
            NativeAudioPlayer.shared.nextTrack()
            return
        }
        if BridgePlayerEngine.shared.activeStream != nil || (StreamBridgeResolver.shared.isHookEnabled && !currentState.videoId.isEmpty) {
            BridgePlayerEngine.shared.playNext()
            return
        }
        if PlaylistManager.shared.hasActiveContext {
            if PlaylistManager.shared.playNextTrackInPlaylist() {
                return
            }
        }
        skipGeneration &+= 1
        let currentSkipGen = skipGeneration
        beginOptimisticSkip()
        evaluateNextTrackJS(skipGen: currentSkipGen)
    }

    private func evaluateNextTrackJS(skipGen currentSkipGen: UInt64) {

        let js = """
        (function() {
            var skipGen = \(currentSkipGen);
            window.__mooziacSkipGeneration = skipGen;
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            window.__mooziacAutoplayRetryScheduled = false;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            function simulateClick(el) {
                if (!el) return false;
                var btn = el.querySelector('button') || el;
                try {
                    if (typeof btn.click === 'function') {
                        btn.click();
                        return true;
                    }
                    var opts = { bubbles: true, cancelable: true, view: window };
                    btn.dispatchEvent(new MouseEvent('mousedown', opts));
                    btn.dispatchEvent(new MouseEvent('mouseup', opts));
                    btn.dispatchEvent(new MouseEvent('click', opts));
                    return true;
                } catch(e) {
                    try { btn.click(); return true; } catch(err) { return false; }
                }
            }

            function ensurePlayingSoon() {
                [500, 1200].forEach(function(delay) {
                    setTimeout(function() {
                        try {
                            if (window.__mooziacSkipGeneration !== skipGen) return;
                            if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay) return;
                            var v = document.querySelector('video');
                            if (v && !v.paused) return;
                            var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (p && typeof p.getPlayerState === 'function') {
                                var state = p.getPlayerState();
                                if (state === 1 || state === 3) return;
                                if (state === 2) {
                                    if (typeof p.playVideo === 'function') {
                                        p.playVideo();
                                        return;
                                    }
                                }
                            }
                            if (v && v.paused) {
                                v.play().catch(function(){});
                            }
                        } catch(e) {}
                    }, delay);
                });
            }

            // Priority 0: If an ad is actively playing or interrupting, skip the ad immediately
            try {
                var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                var isAd = !!(mp && mp.classList && (mp.classList.contains('ad-showing') || mp.classList.contains('ad-interrupting')));
                if (isAd) {
                    var skipBtns = document.querySelectorAll(
                        '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
                        '.ytp-ad-skip-button-container button, .ytp-ad-skip-button-slot button, ' +
                        'button.ytp-ad-skip-button-modern, button.ytp-skip-ad-button'
                    );
                    for (var s = 0; s < skipBtns.length; s++) {
                        try { skipBtns[s].click(); } catch(e) {}
                    }
                    ensurePlayingSoon();
                    return;
                }
            } catch(e) {}

            // Priority 1: Click YouTube Music's official player bar Next button
            try {
                var nextBtn = document.querySelector('ytmusic-player-bar .next-button') ||
                              document.querySelector('.next-button') ||
                              document.querySelector('#next-button') ||
                              document.querySelector('tp-yt-paper-icon-button.next-button') ||
                              document.querySelector('button[aria-label*="Next"]') ||
                              document.querySelector('[title*="Next"]');
                if (nextBtn && simulateClick(nextBtn)) {
                    ensurePlayingSoon();
                    return;
                }
            } catch(e) {}

            // Priority 2: Click the next item in the DOM queue
            try {
                var queueResult = (typeof mooziacQuery === 'function') ? mooziacQuery(['ytmusic-player-queue #contents', '#queue #contents']) : null;
                var container = queueResult ? queueResult.element : document;
                var items = Array.from(container.querySelectorAll('ytmusic-player-queue-item')).filter(function(el) {
                    return document.body.contains(el);
                });
                if (items && items.length > 0) {
                    var currentIdx = items.findIndex(function(el) {
                        return el.hasAttribute('selected') ||
                               el.classList.contains('selected') ||
                               el.getAttribute('play-button-state') === 'playing' ||
                               el.getAttribute('play-button-state') === 'paused';
                    });
                    if (currentIdx !== -1 && currentIdx + 1 < items.length) {
                        if (simulateClick(items[currentIdx + 1])) {
                            if (queueResult && queueResult.tier > 0) {
                                window.webkit.messageHandlers.nowPlayingHandler.postMessage({ selectorFallbackUsed: true, feature: "queue", tier: queueResult.tier });
                            }
                            ensurePlayingSoon();
                            return;
                        }
                    }
                }
            } catch(e) {}

            // Priority 3: Fallback to HTML5 video player API
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.nextVideo === 'function') {
                    player.nextVideo();
                    if (typeof player.playVideo === 'function') player.playVideo();
                    ensurePlayingSoon();
                    return;
                }
            } catch(e) {}
        })();
        """
        evaluateJS(js)
    }
    
    func previousTrack() {
        guard StatusItemManager.shared?.currentMode != .youtube else { return }
        if engineMode == .offline {
            if NativeAudioPlayer.shared.currentTrack == nil {
                NativeAudioPlayer.shared.playLastOrFirstTrack()
                return
            }
            NativeAudioPlayer.shared.previousTrack()
            return
        }
        if BridgePlayerEngine.shared.activeStream != nil {
            BridgePlayerEngine.shared.playPrevious()
            return
        }
        if PlaylistManager.shared.hasActiveContext {
            if PlaylistManager.shared.playPreviousTrackInPlaylist() {
                return
            }
        }
        skipGeneration &+= 1
        let currentSkipGen = skipGeneration
        beginOptimisticSkip()
        evaluatePreviousTrackJS(skipGen: currentSkipGen)
    }

    private func evaluatePreviousTrackJS(skipGen currentSkipGen: UInt64) {

        let js = """
        (function() {
            var skipGen = \(currentSkipGen);
            window.__mooziacSkipGeneration = skipGen;
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            window.__mooziacAutoplayRetryScheduled = false;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            function simulateClick(el) {
                if (!el) return false;
                var btn = el.querySelector('button') || el;
                try {
                    if (typeof btn.click === 'function') {
                        btn.click();
                        return true;
                    }
                    var opts = { bubbles: true, cancelable: true, view: window };
                    btn.dispatchEvent(new MouseEvent('mousedown', opts));
                    btn.dispatchEvent(new MouseEvent('mouseup', opts));
                    btn.dispatchEvent(new MouseEvent('click', opts));
                    return true;
                } catch(e) {
                    try { btn.click(); return true; } catch(err) { return false; }
                }
            }

            function ensurePlayingSoon() {
                [500, 1200].forEach(function(delay) {
                    setTimeout(function() {
                        try {
                            if (window.__mooziacSkipGeneration !== skipGen) return;
                            if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay) return;
                            var v = document.querySelector('video');
                            if (v && !v.paused) return;
                            var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (p && typeof p.getPlayerState === 'function') {
                                var state = p.getPlayerState();
                                if (state === 1 || state === 3) return;
                                if (state === 2) {
                                    if (typeof p.playVideo === 'function') {
                                        p.playVideo();
                                        return;
                                    }
                                }
                            }
                            if (v && v.paused) {
                                v.play().catch(function(){});
                            }
                        } catch(e) {}
                    }, delay);
                });
            }

            // Priority 1: Click YouTube Music's official player bar Previous button
            try {
                var prevBtn = document.querySelector('ytmusic-player-bar .previous-button') ||
                              document.querySelector('.previous-button') ||
                              document.querySelector('#previous-button') ||
                              document.querySelector('tp-yt-paper-icon-button.previous-button') ||
                              document.querySelector('button[aria-label*="Previous"]') ||
                              document.querySelector('[title*="Previous"]');
                if (prevBtn && simulateClick(prevBtn)) {
                    ensurePlayingSoon();
                    return;
                }
            } catch(e) {}

            // Priority 2: Click the previous item in the DOM queue
            try {
                var queueResult = (typeof mooziacQuery === 'function') ? mooziacQuery(['ytmusic-player-queue #contents', '#queue #contents']) : null;
                var container = queueResult ? queueResult.element : document;
                var items = Array.from(container.querySelectorAll('ytmusic-player-queue-item')).filter(function(el) {
                    return document.body.contains(el);
                });
                if (items && items.length > 0) {
                    var currentIdx = items.findIndex(function(el) {
                        return el.hasAttribute('selected') ||
                               el.classList.contains('selected') ||
                               el.getAttribute('play-button-state') === 'playing' ||
                               el.getAttribute('play-button-state') === 'paused';
                    });
                    if (currentIdx > 0) {
                        if (simulateClick(items[currentIdx - 1])) {
                            if (queueResult && queueResult.tier > 0) {
                                window.webkit.messageHandlers.nowPlayingHandler.postMessage({ selectorFallbackUsed: true, feature: "queue", tier: queueResult.tier });
                            }
                            ensurePlayingSoon();
                            return;
                        }
                    }
                }
            } catch(e) {}

            // Priority 3: Fallback to HTML5 video player API
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.previousVideo === 'function') {
                    player.previousVideo();
                    if (typeof player.playVideo === 'function') player.playVideo();
                    ensurePlayingSoon();
                    return;
                }
            } catch(e) {}
        })();
        """
        evaluateJS(js)
    }

    public func setRepeatMode(_ mode: RepeatMode) {
        self.repeatMode = mode
        NativeAudioPlayer.shared.setRepeatMode(mode)

        let jsMode = mode.rawValue
        let js = """
        (function() {
            var targetMode = \(jsMode);
            window.ytmRepeatMode = targetMode;
            
            var v = document.querySelector('video');
            if (v) {
                v.loop = false;
            }
            
            try {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.setLoop === 'function') {
                    player.setLoop(targetMode === 1);
                }
            } catch(e) {}
            
            try {
                var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
                var rBtn = null;
                var rTier = 0;
                if (playerBar && typeof mooziacQuery === 'function') {
                    var rResult = mooziacQuery(['.repeat-button', 'button[aria-label*="Repeat"]', 'button[aria-label*="repeat"]'], playerBar);
                    if (rResult) { rBtn = rResult.element; rTier = rResult.tier; }
                }
                if (!rBtn && playerBar) {
                    rBtn = playerBar.querySelector('.repeat-button') || playerBar.querySelector('button[aria-label*="Repeat"]') || playerBar.querySelector('button[aria-label*="repeat"]');
                }
                if (rBtn) {
                    var getRepeatState = function(btn) {
                        var label = (btn.getAttribute('aria-label') || btn.getAttribute('title') || '').toLowerCase();
                        var pressed = btn.getAttribute('aria-pressed') === 'true' || btn.classList.contains('active');
                        if (label.indexOf('one') !== -1 || label.indexOf('single') !== -1) return 1;
                        if (pressed || (label.length > 0 && label.indexOf('off') === -1)) return 2;
                        return 0;
                    };
                    
                    var currentState = getRepeatState(rBtn);
                    var clickTarget = rBtn.querySelector('button') || rBtn.querySelector('tp-yt-paper-icon-button') || rBtn;
                    
                    if (targetMode === 1 && currentState !== 1) {
                        clickTarget.click();
                        if (rTier > 0) {
                            window.webkit.messageHandlers.nowPlayingHandler.postMessage({ selectorFallbackUsed: true, feature: "repeat", tier: rTier });
                        }
                        setTimeout(function() {
                            if (getRepeatState(rBtn) !== 1) clickTarget.click();
                        }, 120);
                    } else if (targetMode === 0 && currentState !== 0) {
                        clickTarget.click();
                        if (rTier > 0) {
                            window.webkit.messageHandlers.nowPlayingHandler.postMessage({ selectorFallbackUsed: true, feature: "repeat", tier: rTier });
                        }
                        setTimeout(function() {
                            if (getRepeatState(rBtn) !== 0) clickTarget.click();
                        }, 120);
                    }
                }
            } catch(e) {}
        })();
        """
        evaluateJS(js)
    }

    public func setShuffleState(_ active: Bool) {
        self.isShuffleActive = active
        if engineMode == .offline {
            NativeAudioPlayer.shared.setShuffleState(active)
            return
        }
        let js = """
        (function() {
            window.ytmShuffleActive = \(active ? "true" : "false");
            try {
                var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
                var sBtn = playerBar ? (playerBar.querySelector('.shuffle-button') || playerBar.querySelector('button[aria-label*="Shuffle"]') || playerBar.querySelector('button[aria-label*="shuffle"]')) : null;
                if (sBtn) {
                    var targets = [sBtn, sBtn.querySelector('button'), sBtn.querySelector('tp-yt-paper-icon-button')];
                    for (var i = 0; i < targets.length; i++) {
                        if (targets[i]) { targets[i].click(); break; }
                    }
                }
            } catch(e) {}
        })();
        """
        evaluateJS(js)
    }

    func toggleShuffle() {
        setShuffleState(!isShuffleActive)
    }

    func toggleRepeat() {
        switch repeatMode {
        case .off: setRepeatMode(.one)
        case .one: setRepeatMode(.off)
        }
    }
    
    func fastForward(seconds: Double = 10.0) {
        if engineMode == .offline {
            NativeAudioPlayer.shared.fastForward(seconds: seconds)
            return
        }
        let js = """
        (function() {
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.seekTo === 'function' && typeof player.getCurrentTime === 'function') {
                    var curr = player.getCurrentTime();
                    var dur = player.getDuration() || 0;
                    if (dur > 5.0 && (curr + \(seconds)) >= (dur - 1.5)) {
                        window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                            event: 'videoEnded',
                            videoId: (typeof player.getVideoData === 'function' && player.getVideoData() ? player.getVideoData().video_id : '') || '',
                            currentTime: dur,
                            duration: dur,
                            isAd: false,
                            source: 'seekPastEnd'
                        });
                        return;
                    }
                    player.seekTo(Math.min(dur, curr + \(seconds)), true);
                    return;
                }
            } catch(e) {}
            var v = document.querySelector('video');
            if (v) {
                var c = v.currentTime || 0;
                var d = v.duration || 0;
                if (d > 5.0 && (c + \(seconds)) >= (d - 1.5)) {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'videoEnded',
                        videoId: '',
                        currentTime: d,
                        duration: d,
                        isAd: false,
                        source: 'seekPastEnd'
                    });
                    return;
                }
                v.currentTime = Math.min(d, c + \(seconds));
            }
        })();
        """
        evaluateJS(js)
    }
    
    func rewind(seconds: Double = 10.0) {
        if engineMode == .offline {
            NativeAudioPlayer.shared.rewind(seconds: seconds)
            return
        }
        let js = """
        (function() {
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.seekTo === 'function' && typeof player.getCurrentTime === 'function') {
                    var curr = player.getCurrentTime();
                    player.seekTo(Math.max(0, curr - \(seconds)), true);
                    return;
                }
            } catch(e) {}
            var v = document.querySelector('video');
            if (v) v.currentTime = Math.max(0, v.currentTime - \(seconds));
        })();
        """
        evaluateJS(js)
    }
    
    func seek(to seconds: Double) {
        if BridgePlayerEngine.shared.activeStream != nil {
            BridgePlayerEngine.shared.seek(to: seconds)
            return
        }
        if engineMode == .offline {
            NativeAudioPlayer.shared.seek(to: seconds)
            return
        }
        applyOptimisticSeek(seconds)
        if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            ListenTogetherManager.shared.publishSeek(to: seconds)
        }
        let js = """
        (function() {
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.seekTo === 'function') {
                    var dur = player.getDuration() || 0;
                    if (dur > 5.0 && \(seconds) >= (dur - 1.5)) {
                        window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                            event: 'videoEnded',
                            videoId: (typeof player.getVideoData === 'function' && player.getVideoData() ? player.getVideoData().video_id : '') || '',
                            currentTime: dur,
                            duration: dur,
                            isAd: false,
                            source: 'seekPastEnd'
                        });
                        return;
                    }
                    player.seekTo(\(seconds), true);
                    return;
                }
            } catch(e) {}
            var v = document.querySelector('video');
            if (v) {
                var d = v.duration || 0;
                if (d > 5.0 && \(seconds) >= (d - 1.5)) {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'videoEnded',
                        videoId: '',
                        currentTime: d,
                        duration: d,
                        isAd: false,
                        source: 'seekPastEnd'
                    });
                    return;
                }
                v.currentTime = \(seconds);
            }
        })();
        """
        evaluateJS(js)
    }
    
    func toggleLike() {
        if engineMode == .offline {
            NativeAudioPlayer.shared.toggleLike()
            if let track = NativeAudioPlayer.shared.currentTrack {
                LikedSongsManager.shared.mirrorOfflineLike(trackID: track.id)
            }
            return
        }
        let desiredLiked = !currentState.isLiked
        var videoId = currentState.videoId.isEmpty ? (DownloadManager.extractVideoID(from: currentState.pageUrl) ?? "") : currentState.videoId
        if videoId.isEmpty, let watchId = DownloadManager.extractVideoID(from: currentState.trackID) {
            videoId = watchId
        }

        lastUserLikeToggleTime = CACurrentMediaTime()
        lastUserToggledVideoId = videoId
        lastUserDesiredLiked = desiredLiked

        if !videoId.isEmpty {
            LikedSongsManager.shared.recordOnlineLikeToggle(
                desiredLiked: desiredLiked,
                videoId: videoId,
                title: currentState.title,
                artist: currentState.artist,
                album: currentState.album,
                artworkUrl: currentState.artworkUrl,
                duration: currentState.duration
            )
        }

        // Optimistically set like state so UI updates immediately and remains stable
        currentState.isLiked = desiredLiked
        observers.forEach { $0(currentState) }

        // Also notify YTMClient via InnerTube if signed in
        if LikedSongsManager.shared.isSignedIn, !videoId.isEmpty {
            YTMClient.shared.like(videoId: videoId, liked: desiredLiked) { result in
                switch result {
                case .success:
                    Log.sync.info("Successfully synced like=\(desiredLiked) for \(videoId) via InnerTube")
                case .failure(let error):
                    Log.sync.debug("InnerTube like sync error (DOM fallback will handle): \(error)")
                }
            }
        }

        // Only click YTM's button when signed in, so likes reach the account.
        guard LikedSongsManager.shared.isSignedIn else {
            return
        }
        let js = """
        (function() {
            var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
            if (!playerBar) return;
            var likeRenderer = playerBar.querySelector('ytmusic-like-button-renderer') || playerBar.querySelector('#like-button-renderer');
            if (!likeRenderer) return;

            var likeBtn = likeRenderer.querySelector('#button-shape-like button, .like-button');
            if (!likeBtn) {
                var candidates = likeRenderer.querySelectorAll('button, tp-yt-paper-icon-button, yt-icon-button');
                for (var i = 0; i < candidates.length; i++) {
                    var c = candidates[i];
                    var label = (c.getAttribute('aria-label') || c.getAttribute('title') || '').toLowerCase();
                    if (label.includes('dislike')) continue;
                    if (label.includes('like') || label.includes('thumbs up') || label.includes('undo') || label.includes('remove')) {
                        likeBtn = c;
                        break;
                    }
                }
            }
            if (!likeBtn) {
                var allBtns = likeRenderer.querySelectorAll('button');
                for (var j = 0; j < allBtns.length; j++) {
                    var lbl = (allBtns[j].getAttribute('aria-label') || '').toLowerCase();
                    if (!lbl.includes('dislike')) {
                        likeBtn = allBtns[j];
                        break;
                    }
                }
            }
            if (likeBtn) {
                likeBtn.click();
                setTimeout(function() {
                    if (typeof updateNowPlaying === 'function') updateNowPlaying(true);
                }, 600);
            }
        })();
        """
        evaluateJS(js)
    }
    
    func adjustVolume(deltaPercent: Double) {
        let js = """
        (function() {
            var video = document.querySelector('video');
            if (video) {
                var currentVol = video.volume || 1.0;
                var newVol = Math.max(0.0, Math.min(1.0, currentVol + (\(deltaPercent / 100.0))));
                video.volume = newVol;
            }
        })();
        """
        evaluateJS(js)
    }
}
