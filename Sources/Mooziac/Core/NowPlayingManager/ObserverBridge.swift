import AppKit
import WebKit
import MediaPlayer

extension NowPlayingManager {
    func setupInWebView(_ userContentController: WKUserContentController) {
        userContentController.removeScriptMessageHandler(forName: "nowPlayingHandler")
        userContentController.add(self, name: "nowPlayingHandler")
        
        let observerJS = """
        (function() {
            if (window.ytmObserverInjected) return;
            window.ytmObserverInjected = true;
            if (typeof window.mooziacLyricsActive === 'undefined') {
                window.mooziacLyricsActive = true;
            }

            // Track whether an editable element currently has focus so native code
            // knows not to steal Space (or other shortcut keys) for playback control
            // while the user is typing into YouTube Music's own search bar, a
            // playlist-name field, a comment box, etc.
            function mooziacIsEditable(el) {
                if (!el) return false;
                var tag = el.tagName;
                return tag === 'INPUT' || tag === 'TEXTAREA' || el.isContentEditable === true;
            }
            function mooziacReportFocus(isEditable) {
                try {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'focusChanged',
                        isTextField: isEditable
                    });
                } catch (e) {}
            }
            var mooziacIsComposing = false;
            document.addEventListener('compositionstart', function() {
                mooziacIsComposing = true;
                mooziacReportFocus(true);
            }, true);
            document.addEventListener('compositionend', function() {
                mooziacIsComposing = false;
                mooziacReportFocus(mooziacIsEditable(document.activeElement));
            }, true);
            document.addEventListener('focusin', function(e) {
                if (mooziacIsEditable(e.target)) mooziacReportFocus(true);
            }, true);
            document.addEventListener('focusout', function(e) {
                if (mooziacIsComposing) return;
                // Only clear the flag if focus isn't landing on another editable
                // element in the same tick (e.g. tabbing between fields).
                setTimeout(function() {
                    if (mooziacIsComposing) return;
                    mooziacReportFocus(mooziacIsEditable(document.activeElement));
                }, 50);
            }, true);
            // Cover the case where focus was already on an editable element at
            // injection time (e.g. after a same-document SPA navigation).
            mooziacReportFocus(mooziacIsEditable(document.activeElement));
            
            window.mooziacQuery = function(selectorTiers, root) {
                root = root || document;
                for (var i = 0; i < selectorTiers.length; i++) {
                    try {
                        var el = root.querySelector(selectorTiers[i]);
                        if (el) return { element: el, tier: i };
                    } catch (e) {}
                }
                return null;
            };
            
            var cachedTitle = "", cachedArtist = "", cachedArtwork = "", cachedAlbum = "", cachedVideoId = "";
            var cachedIsLiked = false, cachedShuffle = false, cachedRepeat = false;
            var cachedAudioDiag = { itag: "", codecs: "", bitrate: "" };
            var lastAudioDiagCheck = 0;
            var lastMetaCheck = 0;
            var lastSongModeAttemptID = "";
            var lastOptimizedVideoId = "";
            var lastIsPlaying = null;
            var lastTime = 0;
            var lastPostTime = 0;
            
            function adPlayerAPIs() {
                var moviePlayer = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                var musicPlayer = document.querySelector('ytmusic-player');
                var musicAPI = musicPlayer && musicPlayer.playerApi;
                return [moviePlayer, musicAPI].filter(function(api, index, apis) {
                    return api && apis.indexOf(api) === index;
                });
            }

            function isAdShowing() {
                var moviePlayer = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (moviePlayer && moviePlayer.classList && (
                    moviePlayer.classList.contains('ad-showing') ||
                    moviePlayer.classList.contains('ad-interrupting')
                )) {
                    return true;
                }
                var apis = adPlayerAPIs();
                for (var i = 0; i < apis.length; i++) {
                    try {
                        if (typeof apis[i].getPresentingPlayerType === 'function' &&
                            apis[i].getPresentingPlayerType(true) === 2) {
                            return true;
                        }
                    } catch(e) {}
                }
                return false;
            }

            var lastTrackEndedPostTime = 0;
            function notifyTrackEnded(source) {
                var now = Date.now();
                if (now - lastTrackEndedPostTime < 2500) return;

                var video = document.querySelector('video');
                var curTime = (video && video.currentTime) || 0;
                var dur = (video && video.duration) || 0;

                if (isAdShowing()) {
                    return;
                }

                // Natural check: If track duration is substantial, don't report completion unless near end
                if (dur > 20.0 && curTime < (dur - 3.0)) {
                    return;
                }

                lastTrackEndedPostTime = now;

                if (window.ytmRepeatMode === 1) {
                    try {
                        var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                        if (player && typeof player.seekTo === 'function') {
                            player.seekTo(0);
                            if (typeof player.playVideo === 'function') player.playVideo();
                        } else if (video) {
                            video.currentTime = 0;
                            video.play();
                        }
                    } catch(e) {
                        if (video) {
                            video.currentTime = 0;
                            video.play();
                        }
                    }
                    return;
                }

                window.__mooziacAutoplayPending = true;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                    window.__mooziacAudioOutput.prepare();
                }
                try {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'videoEnded',
                        videoId: cachedVideoId || "",
                        currentTime: curTime,
                        duration: dur,
                        isAd: false,
                        source: source || 'unknown'
                    });
                } catch(e) {}
            }

            function updateNowPlaying(force) {
                try {
                    var video = document.querySelector('video');
                    var isPlaying = false, currentTime = 0, duration = 0, playbackRate = 1.0;
                    var hasVideo = false;
                    if (video) {
                        isPlaying = !video.paused && !video.ended && (video.readyState > 2 || window.__mooziacAutoplayPending === true);
                        currentTime = video.currentTime || 0;
                        duration = video.duration || 0;
                        playbackRate = video.playbackRate || 1.0;
                        
                        var isRawVideoActive = (video.videoWidth > 0 && video.videoHeight > 0);
                        var avToggle = document.querySelector('ytmusic-av-toggle');
                        var isExplicitSongMode = false;
                        var isExplicitVideoMode = false;
                        if (avToggle) {
                            var songBtn = avToggle.querySelector('.song-button, [aria-label*="Song"], yt-button-renderer:first-child');
                            if (songBtn && (songBtn.classList.contains('selected') || songBtn.getAttribute('aria-selected') === 'true')) {
                                isExplicitSongMode = true;
                            }
                            var videoBtn = avToggle.querySelector('.video-button, [aria-label*="Video"], yt-button-renderer:last-child');
                            if (videoBtn && (videoBtn.classList.contains('selected') || videoBtn.getAttribute('aria-selected') === 'true')) {
                                isExplicitVideoMode = true;
                            }
                        }
                        var isDrawerVideoActive = document.documentElement.classList.contains('mooziac-drawer-has-video');
                        
                        if (!isExplicitSongMode && (isRawVideoActive || isExplicitVideoMode || isDrawerVideoActive)) {
                            hasVideo = true;
                        } else {
                            hasVideo = false;
                        }
                    }
                    
                    if (video && duration > 5.0 && currentTime >= (duration - 0.65)) {
                        notifyTrackEnded('timeNearEnd');
                    }

                    var now = Date.now();
                    var isSeek = Math.abs(currentTime - lastTime) > 1.2;
                    var playStateChanged = (lastIsPlaying !== isPlaying);
                    var quickTitleEl = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                    var quickTitle = quickTitleEl ? (quickTitleEl.textContent || '').trim() : '';
                    var trackLooksChanged = (quickTitle && quickTitle !== cachedTitle) || (currentTime < 1.5 && lastTime > 4.0);
                    if (isSeek || playStateChanged || trackLooksChanged) {
                        force = true;
                    }
                    if (!force && !isPlaying && lastIsPlaying === false && Math.abs(currentTime - lastTime) < 0.1) {
                        return;
                    }
                    var minInterval = window.mooziacPanelVisible ? 1000 : 2000;
                    if (!force && isPlaying && (now - lastPostTime < minInterval)) {
                        return;
                    }
                    var prevTime = lastTime;
                    lastPostTime = now;
                    lastIsPlaying = isPlaying;
                    lastTime = currentTime;
                    
                    var isAd = isAdShowing();
                    if (isAd) {
                        window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                            isAd: true,
                            isPlaying: isPlaying,
                            currentTime: currentTime,
                            duration: duration,
                            playbackRate: playbackRate,
                            title: cachedTitle || "",
                            artist: cachedArtist || "",
                            album: cachedAlbum || "",
                            artworkUrl: cachedArtwork || "",
                            pageUrl: window.location.href,
                            videoId: cachedVideoId || "",
                            trackID: cachedVideoId || "",
                            isLiked: false,
                            isShuffle: false,
                            isRepeat: false,
                            audioItag: "",
                            audioCodecs: "",
                            audioBitrate: "",
                            hasVideo: hasVideo
                        });
                        return;
                    }

                    // Ultra-light Background Path: When panel is hidden in menu bar and song is unchanged,
                    // post cached state with zero DOM queries to keep background CPU under 0.2%
                    if (!force && !window.mooziacPanelVisible && cachedTitle && cachedVideoId) {
                        var fastVid = cachedVideoId;
                        try {
                            var pFast = document.getElementById('movie_player');
                            if (pFast && typeof pFast.getVideoData === 'function') {
                                var vd = pFast.getVideoData();
                                if (vd && vd.video_id) fastVid = vd.video_id;
                            }
                        } catch(e) {}

                        if (fastVid === cachedVideoId && !(currentTime < 2.0 && prevTime > 5.0)) {
                            window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                                isAd: false,
                                title: cachedTitle,
                                artist: cachedArtist,
                                album: cachedAlbum,
                                artworkUrl: cachedArtwork,
                                isPlaying: isPlaying,
                                currentTime: currentTime,
                                duration: duration,
                                playbackRate: playbackRate,
                                pageUrl: window.location.href,
                                videoId: cachedVideoId,
                                trackID: cachedVideoId,
                                isLiked: cachedIsLiked,
                                isShuffle: cachedShuffle,
                                isRepeat: cachedRepeat,
                                audioItag: "",
                                audioCodecs: "",
                                audioBitrate: "",
                                hasVideo: hasVideo
                            });
                            return;
                        }
                    }

                    // Extract live DOM metadata (authoritative source)
                    var titleElem = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                    var artistElem = document.querySelector('ytmusic-player-bar .byline') || document.querySelector('.ytmusic-player-bar.byline');
                    var liveDomTitle = titleElem ? (titleElem.innerText || titleElem.textContent || '').trim() : '';
                    var liveDomArtist = artistElem ? (artistElem.innerText || artistElem.textContent || '').trim() : '';

                    var livePlayerData = null;
                    try {
                        var playerEl = document.querySelector('#movie_player') || document.querySelector('ytmusic-player')?.playerApi;
                        if (playerEl && typeof playerEl.getVideoData === 'function') {
                            livePlayerData = playerEl.getVideoData();
                        }
                    } catch(e) {}

                    var livePlayerTitle = (livePlayerData && typeof livePlayerData.title === 'string') ? livePlayerData.title.trim() : '';
                    var livePlayerArtist = (livePlayerData && typeof livePlayerData.author === 'string') ? livePlayerData.author.trim() : '';
                    var livePlayerVideoId = (livePlayerData && livePlayerData.video_id) ? livePlayerData.video_id : '';

                    if (!livePlayerVideoId) {
                        try {
                            var match = window.location.href.match(/[?&]v=([^&]+)/);
                            if (match && match[1]) livePlayerVideoId = match[1];
                        } catch(e) {}
                    }

                    var liveMediaTitle = (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.title) ? navigator.mediaSession.metadata.title.trim() : '';
                    var liveMediaArtist = (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.artist) ? navigator.mediaSession.metadata.artist.trim() : '';
                    var liveMediaAlbum = (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.album) ? navigator.mediaSession.metadata.album.trim() : '';
                    var liveMediaArtwork = "";
                    if (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.artwork && navigator.mediaSession.metadata.artwork.length > 0) {
                        liveMediaArtwork = navigator.mediaSession.metadata.artwork[navigator.mediaSession.metadata.artwork.length - 1].src || "";
                    }

                    var resolvedTitle = liveDomTitle || livePlayerTitle || liveMediaTitle || cachedTitle || "";
                    var resolvedArtist = liveDomArtist || livePlayerArtist || liveMediaArtist || cachedArtist || "";
                    var resolvedAlbum = liveMediaAlbum || cachedAlbum || "";
                    var resolvedVideoId = livePlayerVideoId || cachedVideoId || "";

                    var isNewTrack = (resolvedVideoId && resolvedVideoId !== cachedVideoId) ||
                                     (resolvedTitle && resolvedTitle !== cachedTitle) ||
                                     (currentTime < 2.0 && prevTime > 5.0);

                    if (isNewTrack) {
                        cachedTitle = resolvedTitle;
                        cachedArtist = resolvedArtist;
                        cachedAlbum = resolvedAlbum;
                        cachedVideoId = resolvedVideoId;
                        cachedArtwork = "";
                        cachedAudioDiag = { itag: "", codecs: "", bitrate: "" };
                        lastAudioDiagCheck = 0;
                        enforceSongMode();
                        optimizePlaybackStreams();
                    } else {
                        if (resolvedTitle) cachedTitle = resolvedTitle;
                        if (resolvedArtist) cachedArtist = resolvedArtist;
                        if (resolvedAlbum) cachedAlbum = resolvedAlbum;
                        if (resolvedVideoId) cachedVideoId = resolvedVideoId;
                    }

                    var mediaSessionMatches = liveMediaTitle && cachedTitle &&
                        (liveMediaTitle.toLowerCase() === cachedTitle.toLowerCase() ||
                         cachedTitle.toLowerCase().indexOf(liveMediaTitle.toLowerCase()) !== -1 ||
                         liveMediaTitle.toLowerCase().indexOf(cachedTitle.toLowerCase()) !== -1);

                    function normalizeArtwork(u) {
                        if (!u || typeof u !== 'string' || u.indexOf('data:') === 0) return '';
                        if (u.indexOf('googleusercontent.com') !== -1 || u.indexOf('ggpht.com') !== -1) {
                            return u.replace(/=w\\d+-h\\d+[^"]*/, '=w544-h544-l90-rj').replace(/=s\\d+[^"]*/, '=s544-c-k');
                        }
                        return u;
                    }

                    var domArtwork = '';
                    var artElem = document.querySelector('ytmusic-player-bar .image') ||
                                  document.querySelector('ytmusic-player-bar img#img') ||
                                  document.querySelector('ytmusic-player-bar #thumbnail img') ||
                                  document.querySelector('ytmusic-player-bar .thumbnail-image_wrapper img') ||
                                  document.querySelector('#song-image img') ||
                                  document.querySelector('ytmusic-player-bar img') ||
                                  document.querySelector('img.ytmusic-player-bar');
                    if (artElem && artElem.src && artElem.src.indexOf('data:') !== 0 && artElem.src.indexOf('http') === 0) {
                        domArtwork = normalizeArtwork(artElem.src);
                    }

                    var mediaArtwork = normalizeArtwork(liveMediaArtwork);

                    if (mediaSessionMatches && mediaArtwork) {
                        cachedArtwork = mediaArtwork;
                    } else if (domArtwork) {
                        cachedArtwork = domArtwork;
                    } else if (!cachedArtwork || cachedArtwork.indexOf('data:') === 0 || cachedArtwork.indexOf('hqdefault.jpg') !== -1 || isNewTrack) {
                        if (cachedVideoId) {
                            cachedArtwork = "https://i.ytimg.com/vi/" + cachedVideoId + "/hqdefault.jpg";
                        }
                    }
                    
                    var currentIsLiked = false;
                    try {
                        var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
                        var likeRenderer = playerBar ? (playerBar.querySelector('ytmusic-like-button-renderer') || playerBar.querySelector('#like-button-renderer')) : null;
                        if (likeRenderer) {
                            var status = (likeRenderer.getAttribute('like-status') || '').toUpperCase();
                            if (status === 'LIKE') {
                                currentIsLiked = true;
                            } else if (status === 'DISLIKE' || status === 'INDIFFERENT') {
                                currentIsLiked = false;
                            } else {
                                var likeBtn = likeRenderer.querySelector('#button-shape-like button, .like-button, [aria-label*="Liked Songs" i], [aria-label*="Undo like" i]');
                                if (!likeBtn) {
                                    var btns = likeRenderer.querySelectorAll('button, tp-yt-paper-icon-button, yt-icon-button');
                                    for (var bi = 0; bi < btns.length; bi++) {
                                        var bLabel = (btns[bi].getAttribute('aria-label') || btns[bi].getAttribute('title') || '').toLowerCase();
                                        if (!bLabel.includes('dislike') && (bLabel.includes('like') || bLabel.includes('undo') || bLabel.includes('remove') || bLabel.includes('thumbs up'))) {
                                            likeBtn = btns[bi];
                                            break;
                                        }
                                    }
                                }
                                if (likeBtn) {
                                    var ariaPressed = likeBtn.getAttribute('aria-pressed') === 'true' || likeBtn.getAttribute('aria-checked') === 'true' || likeBtn.classList.contains('active');
                                    var label = (likeBtn.getAttribute('aria-label') || likeBtn.getAttribute('title') || '').toLowerCase();
                                    if (ariaPressed || label.includes('undo like') || label.includes('remove from your liked') || label.includes('remove from liked')) {
                                        currentIsLiked = true;
                                    }
                                }
                            }
                        }
                    } catch(e) {}
                    
                    cachedIsLiked = currentIsLiked;
                    cachedShuffle = false;
                    cachedRepeat = false;
                    try {
                        var sBtn = document.querySelector('ytmusic-player-bar .shuffle-button') || document.querySelector('.shuffle-button');
                        if (sBtn) {
                            cachedShuffle = sBtn.getAttribute('aria-pressed') === 'true' || sBtn.classList.contains('active') || sBtn.getAttribute('aria-checked') === 'true';
                        }
                        var rBtn = document.querySelector('ytmusic-player-bar .repeat-button') || document.querySelector('.repeat-button');
                        if (rBtn) {
                            var rPressed = rBtn.getAttribute('aria-pressed') === 'true' || rBtn.classList.contains('active') || rBtn.getAttribute('aria-checked') === 'true';
                            var rLabel = rBtn.getAttribute('aria-label') || '';
                            cachedRepeat = rPressed || (rLabel.length > 0 && rLabel.toLowerCase().indexOf('off') === -1);
                        }
                    } catch(e) {}
                    
                    if (cachedArtwork && window.mooziacPanelVisible) {
                        syncSongArtwork(cachedArtwork);
                    }
                    
                    var audioDiag = cachedAudioDiag;
                    if (window.mooziacPanelVisible && (!cachedAudioDiag.itag || (now - lastAudioDiagCheck > 5000))) {
                        lastAudioDiagCheck = now;
                        try {
                            var diagPlayer = document.querySelector('ytmusic-player')?.playerApi || document.getElementById('movie_player') || (window.yt && window.yt.player);
                            if (diagPlayer && typeof diagPlayer.getStatsForNerds === 'function') {
                                var stats = diagPlayer.getStatsForNerds() || {};
                                var diagItag = String(stats.audioItag || stats.itag || stats.afmt || "");
                                var diagCodecs = String(stats.codecs || stats.audioCodec || stats.audioCodecs || "");
                                var diagBitrate = String(stats.audioBitrate || stats.bitrate || "");
                                if (diagItag || diagCodecs || diagBitrate) {
                                    cachedAudioDiag = { itag: diagItag, codecs: diagCodecs, bitrate: diagBitrate };
                                    audioDiag = cachedAudioDiag;
                                }
                            }
                        } catch(e) {}
                    }
                    
                    var liveLoudnessDb = null;
                    try {
                        var pObj = document.getElementById('movie_player') || document.querySelector('ytmusic-player')?.playerApi;
                        if (pObj && typeof pObj.getPlayerResponse === 'function') {
                            var pr = pObj.getPlayerResponse();
                            if (pr && pr.playerConfig && pr.playerConfig.audioConfig && typeof pr.playerConfig.audioConfig.loudnessDb === 'number') {
                                liveLoudnessDb = pr.playerConfig.audioConfig.loudnessDb;
                            }
                        }
                        if (liveLoudnessDb === null && pObj && typeof pObj.getStatsForNerds === 'function') {
                            var sfn = pObj.getStatsForNerds() || {};
                            if (typeof sfn.loudness === 'string') {
                                var parsedVal = parseFloat(sfn.loudness);
                                if (!isNaN(parsedVal)) liveLoudnessDb = parsedVal;
                            }
                        }
                    } catch(e) {}

                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        isAd: false,
                        title: cachedTitle || "",
                        artist: cachedArtist || "",
                        album: cachedAlbum || "",
                        artworkUrl: cachedArtwork || "",
                        isPlaying: isPlaying,
                        currentTime: currentTime,
                        duration: duration,
                        playbackRate: playbackRate,
                        pageUrl: window.location.href,
                        videoId: cachedVideoId || "",
                        playerTitle: livePlayerTitle || "",
                        playerVideoId: livePlayerVideoId || "",
                        trackID: (cachedVideoId && cachedVideoId.length > 0) ? cachedVideoId : ((cachedTitle || "") + "_" + (cachedArtist || "")),
                        isLiked: currentIsLiked,
                        isShuffle: cachedShuffle,
                        isRepeat: cachedRepeat,
                        audioItag: audioDiag.itag,
                        audioCodecs: audioDiag.codecs,
                        audioBitrate: audioDiag.bitrate,
                        loudnessDb: liveLoudnessDb,
                        hasVideo: hasVideo
                    });
                } catch(e) {}
            }
            
            window.clickYTMElement = function(selectors) {
                for (var s = 0; s < selectors.length; s++) {
                    var el = document.querySelector(selectors[s]);
                    if (el) {
                        var targets = [el, el.querySelector('button'), el.querySelector('paper-icon-button'), el.querySelector('tp-yt-paper-icon-button')];
                        for (var i = 0; i < targets.length; i++) {
                            var t = targets[i];
                            if (t) {
                                try {
                                    var opts = { bubbles: true, cancelable: true, view: window };
                                    t.dispatchEvent(new MouseEvent('mousedown', opts));
                                    t.dispatchEvent(new MouseEvent('mouseup', opts));
                                    t.dispatchEvent(new MouseEvent('click', opts));
                                    if (typeof t.click === 'function') t.click();
                                } catch(e) {}
                            }
                        }
                        return true;
                    }
                }
                return false;
            };

            function optimizePlaybackStreams() {
                try {
                    var vid = cachedVideoId || "";
                    if (!vid) {
                        try {
                            var p = document.querySelector('#movie_player');
                            if (p && typeof p.getVideoData === 'function') {
                                var d = p.getVideoData();
                                if (d && d.video_id) vid = d.video_id;
                            }
                        } catch(e) {}
                    }
                    if (vid && vid === lastOptimizedVideoId) return;
                    if (vid) lastOptimizedVideoId = vid;

                    var players = [];
                    try {
                        var ytmusicPlayer = document.querySelector('ytmusic-player');
                        if (ytmusicPlayer) {
                            if (ytmusicPlayer.playerApi) players.push(ytmusicPlayer.playerApi);
                            players.push(ytmusicPlayer);
                        }
                    } catch(e) {}
                    try {
                        var moviePlayer = document.getElementById('movie_player');
                        if (moviePlayer) players.push(moviePlayer);
                    } catch(e) {}
                    try {
                        if (window.yt && window.yt.player) players.push(window.yt.player);
                    } catch(e) {}

                    players.forEach(function(player) {
                        // 1. Force High Audio Quality (256kbps AAC / 160kbps Opus)
                        if (typeof player.setAudioQuality === 'function') {
                            try { player.setAudioQuality('AUDIO_QUALITY_HIGH'); } catch(e) {}
                        }
                        if (typeof player.setOption === 'function') {
                            var options = [
                                ['audio', 'quality', 'AUDIO_QUALITY_HIGH'],
                                ['audio', 'audioQuality', 'AUDIO_QUALITY_HIGH'],
                                ['player', 'audioQuality', 'AUDIO_QUALITY_HIGH'],
                                ['player', 'audio_quality', 'AUDIO_QUALITY_HIGH'],
                                ['playback', 'audioQuality', 'AUDIO_QUALITY_HIGH'],
                                ['playback', 'audio_quality', 'AUDIO_QUALITY_HIGH']
                            ];
                            options.forEach(function(opt) {
                                try { player.setOption(opt[0], opt[1], opt[2]); } catch(e) {}
                            });
                        }
                        // 2. Smart Resolution Ceiling (360p/480p) to keep background CPU featherlight (<0.5%)
                        // NEVER use 'tiny' (144p) which locks YouTube into 48-64kbps degraded audio!
                        if (typeof player.setPlaybackQualityRange === 'function') {
                            try { player.setPlaybackQualityRange('small', 'medium'); } catch(e) {}
                        }
                    });
                } catch(e) {}
            }

            function syncSongArtwork(artworkUrl) {
                try {
                    if (!artworkUrl) return;
                    var songImgContainer = document.querySelector('ytmusic-player #song-image') ||
                                          document.querySelector('#song-image');
                    if (songImgContainer) {
                        var img = songImgContainer.querySelector('img#img') || songImgContainer.querySelector('img');
                        if (!img) {
                            img = document.createElement('img');
                            img.id = 'img';
                            songImgContainer.appendChild(img);
                        }
                        if (img && img.src !== artworkUrl) {
                            img.onerror = function() {
                                if (cachedVideoId && img.src.indexOf('maxresdefault') !== -1) {
                                    img.src = "https://i.ytimg.com/vi/" + cachedVideoId + "/hqdefault.jpg";
                                }
                            };
                            img.src = artworkUrl;
                        }
                    }
                } catch(e) {}
            }

            function enforceSongMode() {
                try {
                    // Dismiss promotional popups and paywalls that could pause playback
                    var dismissBtns = document.querySelectorAll(
                        'ytmusic-mealbar-promo-renderer #dismiss-button button, ' +
                        'ytmusic-dialog #dismiss-button button, ' +
                        'ytmusic-you-there-renderer #button, ' +
                        'tp-yt-paper-dialog #dismiss-button'
                    );
                    for (var i = 0; i < dismissBtns.length; i++) {
                        if (dismissBtns[i]) dismissBtns[i].click();
                    }
                } catch(e) {}
            }

            function __mooziacAttemptAutoplayRecovery(video) {
                if (!window.__mooziacAutoplayPending) return 'noop';
                if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay) return 'suppressed';
                if (!video || !video.paused) {
                    window.__mooziacAutoplayPending = false;
                    window.__mooziacAutoplayAttempts = 0;
                    return 'noop';
                }

                var attempts = window.__mooziacAutoplayAttempts || 0;
                if (attempts >= 4) {
                    return 'exhausted';
                }
                window.__mooziacAutoplayAttempts = attempts + 1;

                // Priority 1: Direct idempotent player API (cannot toggle or pause)
                try {
                    var player = document.getElementById('movie_player') || (document.querySelector('ytmusic-player') && document.querySelector('ytmusic-player').playerApi);
                    if (player && typeof player.playVideo === 'function') {
                        player.playVideo();
                        return 'playerPlay';
                    }
                } catch(e) {}

                // Priority 2: Direct video element play()
                try {
                    var playResult = video.play();
                    if (playResult && typeof playResult.catch === 'function') {
                        playResult.catch(function() {
                            // Autoplay restricted by browser: only click Play button if it explicitly shows Play (NOT Pause)
                            try {
                                var playBtn = document.querySelector('ytmusic-player-bar #play-pause-button[aria-label="Play"]') ||
                                              document.querySelector('ytmusic-player-bar #play-pause-button[title="Play"]') ||
                                              document.querySelector('#play-pause-button[aria-label="Play"]') ||
                                              document.querySelector('#play-pause-button[title="Play"]');
                                if (playBtn) playBtn.click();
                            } catch(err) {}
                        });
                    }
                    return 'played';
                } catch (e) {
                    return 'error';
                }
            }
            window.__mooziacAttemptAutoplayRecovery = __mooziacAttemptAutoplayRecovery;

            function recoverAutoplayIfNeeded() {
                var video = document.querySelector('video');
                if (!video || !video.paused) return;
                if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay) {
                    try { video.pause(); } catch (_) {}
                    return;
                }
                __mooziacAttemptAutoplayRecovery(video);
            }
            window.__mooziacRecoverAutoplayIfNeeded = recoverAutoplayIfNeeded;

            function bindVideoEvents() {
                var video = document.querySelector('video');
                if (video) {
                    if (!video.ytmBound) {
                        video.ytmBound = true;
                        ['play', 'playing', 'ended', 'loadedmetadata', 'loadeddata', 'canplay'].forEach(function(evt) {
                            video.addEventListener(evt, function() {
                                optimizePlaybackStreams();
                                enforceSongMode();
                                updateNowPlaying(true);
                            });
                        });
                        video.addEventListener('playing', function() {
                            window.__mooziacAutoplayPending = false;
                            window.__mooziacAutoplayAttempts = 0;
                            lastReportedErrorKey = "";
                        });
                        video.addEventListener('canplay', function() {
                            // Give natural browser autoplay 250ms to begin smoothly before checking if a recovery nudge is needed
                            setTimeout(function() {
                                if (window.__mooziacAutoplayPending) {
                                    recoverAutoplayIfNeeded();
                                }
                            }, 250);
                        });
                        ['pause', 'ratechange', 'seeked'].forEach(function(evt) {
                            video.addEventListener(evt, function() {
                                updateNowPlaying(true);
                            });
                        });
                        video.addEventListener('timeupdate', function() {
                            updateNowPlaying(false);
                        });
                        video.addEventListener('ended', function() {
                            notifyTrackEnded('domEnded');
                        });
                        optimizePlaybackStreams();
                        enforceSongMode();
                    }
                }

                // Observe player bar title text so track metadata updates push immediately on skip
                try {
                    var titleNode = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                    if (titleNode && window.MutationObserver && !titleNode.__mooziacTitleObserved) {
                        titleNode.__mooziacTitleObserved = true;
                        var titleObserver = new MutationObserver(function() {
                            updateNowPlaying(true);
                        });
                        titleObserver.observe(titleNode, { childList: true, characterData: true, subtree: true });
                    }
                } catch(e) {}

                // Hook YouTube Player API state changes (0 = ENDED, 1 = PLAYING, 3 = BUFFERING)
                try {
                    var playerApi = document.getElementById('movie_player') || (document.querySelector('ytmusic-player') && document.querySelector('ytmusic-player').playerApi);
                    if (playerApi && typeof playerApi.addEventListener === 'function' && !playerApi.__mooziacEndedHooked) {
                        playerApi.__mooziacEndedHooked = true;
                        playerApi.addEventListener('onStateChange', function(state) {
                            if (state === 0) {
                                notifyTrackEnded('playerStateEnded');
                            } else if (state === 1 || state === 3) {
                                updateNowPlaying(true);
                            }
                        });
                    }
                    if (playerApi && typeof playerApi.addEventListener === 'function' && !playerApi.__mooziacErrorHooked) {
                        playerApi.__mooziacErrorHooked = true;
                        playerApi.addEventListener('onError', function(code) {
                            reportPlaybackError(code, 'onError', '');
                        });
                    }
                } catch(e) {}
            }

            var lastReportedErrorKey = "";
            function reportPlaybackError(code, reasonText, vidHint) {
                var vid = vidHint || "";
                if (!vid) {
                    try {
                        var p = document.getElementById('movie_player') || (document.querySelector('ytmusic-player') && document.querySelector('ytmusic-player').playerApi);
                        if (p && typeof p.getVideoData === 'function') {
                            var vd = p.getVideoData();
                            if (vd && vd.video_id) vid = vd.video_id;
                        }
                    } catch(e) {}
                }
                if (!vid) {
                    try {
                        var m = window.location.href.match(/[?&]v=([^&]+)/);
                        if (m && m[1]) vid = m[1];
                    } catch(e) {}
                }
                if (!vid) vid = cachedVideoId || "";
                var key = vid + "|" + String(code || 0);
                if (!vid || key === lastReportedErrorKey) return;
                lastReportedErrorKey = key;
                try {
                    window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                        event: 'playbackError',
                        code: Number(code) || 0,
                        videoId: vid,
                        reason: reasonText || ''
                    });
                } catch(e) {}
            }

            function checkPlayerErrorUI() {
                try {
                    var errEl = document.querySelector('#movie_player.ytp-error .ytp-error-content-wrap-reason') ||
                                document.querySelector('ytmusic-player yt-player-error-message-renderer #reason') ||
                                document.querySelector('yt-player-error-message-renderer .reason');
                    if (errEl && errEl.offsetParent !== null) {
                        var txt = (errEl.innerText || errEl.textContent || '').trim();
                        if (txt.length > 0) {
                            reportPlaybackError(150, txt, '');
                        }
                    }
                } catch(e) {}
            }
            
            var adMutedByBypass = false;
            var adMutedPrevState = false;
            var isBypassing = false;
            function bypassAdsAndPopups() {
                if (isBypassing) return;
                isBypassing = true;
                try {
                    if (window.__mooziacAdActive) return;
                    var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    var video = document.querySelector('#movie_player video') || document.querySelector('video');
                    if (!video) return;

                    var isAd = window.__mooziacAdShieldEnabled !== false && !!(mp && mp.classList && (
                        mp.classList.contains('ad-showing') ||
                        mp.classList.contains('ad-interrupting')
                    ));

                    if (isAd) {
                        if (!adMutedByBypass) { adMutedPrevState = video.muted; }
                        adMutedByBypass = true;
                        video.muted = true;

                        var skipBtns = document.querySelectorAll(
                            '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
                            '.ytp-ad-skip-button-container button, .ytp-ad-skip-button-slot button, ' +
                            'button.ytp-ad-skip-button-modern, button.ytp-skip-ad-button, button.ytp-ad-skip-button'
                        );
                        for (var i = 0; i < skipBtns.length; i++) {
                            try { skipBtns[i].click(); } catch(e) {}
                        }
                        var closeBtns = document.querySelectorAll('.ytp-ad-overlay-close-button');
                        for (var c = 0; c < closeBtns.length; c++) {
                            try { closeBtns[c].click(); } catch(e) {}
                        }
                    } else if (adMutedByBypass) {
                        adMutedByBypass = false;
                        video.muted = adMutedPrevState;
                    }
                } catch(e) {} finally {
                    isBypassing = false;
                }
            }

            function dismissPromoDialogs() {
                try {
                    var dismissBtns = document.querySelectorAll(
                        'ytmusic-mealbar-promo-renderer #dismiss-button button, ' +
                        'ytmusic-mealbar-promo-renderer tp-yt-paper-button, ' +
                        'ytmusic-banner-promo-renderer #dismiss-button button, ' +
                        'ytmusic-dialog #dismiss-button button, ' +
                        'ytmusic-you-there-renderer #button, ' +
                        '.ytmusic-you-there-renderer button, ' +
                        '.ytmusic-you-there-renderer tp-yt-paper-button, ' +
                        'tp-yt-paper-dialog #dismiss-button, ' +
                        'ytmusic-player-bar-promo-renderer #dismiss-button button'
                    );
                    for (var d = 0; d < dismissBtns.length; d++) {
                        try { dismissBtns[d].click(); } catch(e) {}
                    }
                } catch(e) {}
            }
            
            bindVideoEvents();

            try {
                var playerNode = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (playerNode && window.MutationObserver) {
                    var adObserver = new MutationObserver(function() {
                        bypassAdsAndPopups();
                    });
                    adObserver.observe(playerNode, { attributes: true, attributeFilter: ['class'] });
                }
            } catch(e) {}

            setInterval(function() {
                bindVideoEvents();
                checkPlayerErrorUI();
            }, 2500);
            setInterval(bypassAdsAndPopups, 250);
            setInterval(dismissPromoDialogs, 3500);
        })();
        """
        
        let script = WKUserScript(source: observerJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        userContentController.addUserScript(script)
    }

    private func handleTrackEnded(dict: [String: Any]) {
        let isAd = (dict["isAd"] as? Bool) ?? false
        if isAd { return }

        // If an advance to the next track is already in progress, drop trailing end events from the previous track
        if PlaylistManager.shared.isAdvancing {
            Log.playback.debug("Ignoring track ended event: advance already in progress")
            return
        }

        let now = CACurrentMediaTime()
        let source = (dict["source"] as? String) ?? ""
        let isForcedEnd = (source == "seekPastEnd")

        guard isForcedEnd || (now - lastTrackEndedTriggerTime > 1.5) else { return }

        // Natural guard: If track changed less than 5 seconds ago, ignore premature ends (unless forced by seek)
        if !isForcedEnd {
            guard now - lastTrackChangeTime > 5.0 else { return }

            // If duration is known and currentTime is significantly before the end, ignore
            let currentTime = (dict["currentTime"] as? Double) ?? currentState.currentTime
            let duration = (dict["duration"] as? Double) ?? currentState.duration
            if duration > 20.0 && currentTime < (duration - 4.0) {
                Log.playback.debug("Ignoring premature track completion: currentTime=\(currentTime), duration=\(duration)")
                return
            }
        }

        lastTrackEndedTriggerTime = now

        // Record completed song milestone for non-intrusive support prompt
        RatingPromptManager.shared.recordSongCompleted()

        // Listen Together takes precedence over local repeat/playlists/radio so peers stay synced.
        if ListenTogetherManager.shared.isInRoom {
            ListenTogetherManager.shared.markLocalTrackEnded()
            if ListenTogetherManager.shared.isHost {
                if ListenTogetherManager.shared.skipToNextInRoom() {
                    return
                }
                // Room queue empty: let the host's YTM radio continue and publish the next song.
            } else {
                // Guests follow the host/room rather than looping locally or starting divergent radio.
                return
            }
        } else if repeatMode == .one {
            seek(to: 0.0)
            play()
            return
        }

        // Search additions are consumed before playlist continuation or YouTube autoplay.
        if PlaylistManager.shared.playNextSearchQueuedTrack() {
            return
        }

        // Only advance Mooziac playlist if an active context exists
        if PlaylistManager.shared.hasActiveContext {
            if PlaylistManager.shared.playNextTrackInPlaylist() {
                return
            }
        }

        // When in online mode without active Mooziac playlist context:
        // Let YouTube Music naturally advance its own Up Next recommendation queue.
        Log.playback.debug("No active playlist context — letting YouTube Music naturally play next suggestion")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nowPlayingHandler",
              let dict = message.body as? [String: Any] else { return }
        // Drop callbacks received while a terminated WebContent is being restored;
        // stale messages from the dead process must not affect the new instance.
        guard !isRestoringAfterTermination else { return }

        // Log R1 Part A selector-fallback telemetry (observability only).
        if let fallback = dict["selectorFallbackUsed"] as? Bool, fallback,
           let feature = dict["feature"] as? String,
           let tier = dict["tier"] as? Int {
            Log.web.debug("Selector fallback used — feature: \(feature), tier: \(tier)")
            return
        }

        // Handle track ended event from WebKit
        if let event = dict["event"] as? String, event == "videoEnded" {
            handleTrackEnded(dict: dict)
            return
        }

        // Handle focus-state changes so native keyDown interception (Space -> Play/Pause,
        // arrow-key seek, etc.) knows to stand down while the user types into a web input.
        if let event = dict["event"] as? String, event == "focusChanged" {
            isWebTextFieldFocused = (dict["isTextField"] as? Bool) ?? false
            return
        }

        if let event = dict["event"] as? String, event == "playbackError" {
            let errVid = (dict["videoId"] as? String) ?? ""
            let errCode = (dict["code"] as? Int) ?? 0
            let reason = (dict["reason"] as? String) ?? ""
            ListenTogetherManager.shared.handlePlaybackFailure(videoId: errVid, code: errCode, reason: reason)
            return
        }

        let isAd = (dict["isAd"] as? Bool) ?? false
        let isPlaying = (dict["isPlaying"] as? Bool) ?? false
        let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = (dict["artist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let album = (dict["album"] as? String) ?? ""
        let artworkUrl = (dict["artworkUrl"] as? String) ?? ""
        var currentTime = (dict["currentTime"] as? Double) ?? 0.0
        let duration = (dict["duration"] as? Double) ?? 0.0
        let playbackRate = (dict["playbackRate"] as? Double) ?? 1.0
        let pageUrl = (dict["pageUrl"] as? String) ?? ""
        let videoId = (dict["videoId"] as? String) ?? ""
        let msgTrackID = (dict["trackID"] as? String) ?? (!videoId.isEmpty ? videoId : "\(title)_\(artist)")
        let isShuffleOn = (dict["isShuffle"] as? Bool) ?? false
        let isRepeatOn = (dict["isRepeat"] as? Bool) ?? false

        // Auto-advance fallback: only if playing an active Mooziac playlist context, past startup (>5s), and audio paused near the end of the track (within 1.25s)
        let now = CACurrentMediaTime()
        if !isAd && !isPlaying && duration > 5.0 && currentTime >= (duration - 1.25) && (now - lastTrackChangeTime > 5.0) && PlaylistManager.shared.hasActiveContext {
            handleTrackEnded(dict: dict)
        }

        if isAd {
            ListenTogetherManager.shared.handleAdStateTransition(isAd: true)
            // An ad is playing: update time and play status so background keepalive runs,
            // but keep the current track metadata and do NOT notify trackChanged or fetch lyrics.
            var adState = currentState
            adState.isPlaying = isPlaying
            adState.currentTime = currentTime
            adState.duration = duration
            adState.playbackRate = playbackRate
            adState.hostTimestamp = now
            adState.isAd = true
            currentState = adState
            return
        }

        // Mutual exclusivity: If in offline mode and WebKit starts playing, immediately pause offline audio
        if engineMode == .offline {
            if isPlaying && !title.isEmpty && title != "Not Playing" {
                Log.playback.info("WebKit started playing '\(title)' while offline player was active. Pausing offline player and switching to online mode")
                NativeAudioPlayer.shared.clearEphemeralState()
                NativeAudioPlayer.shared.pause()
                engineMode = .online
                NotificationCenter.default.post(name: NSNotification.Name("Mooziac_EngineModeChanged"), object: nil, userInfo: ["mode": engineMode.rawValue])
            } else {
                // Ignore in-flight pause/idle events from WebKit while playing an offline track
                return
            }
        }

        // Bridge Lab intercept: extract videoId from either dict["videoId"] or pageUrl?v=...
        var effectiveVideoId = videoId
        if effectiveVideoId.isEmpty, !pageUrl.isEmpty {
            effectiveVideoId = StreamBridgeResolver.extractYouTubeVideoId(from: pageUrl) ?? ""
        }
        if effectiveVideoId.isEmpty && !title.isEmpty && title != "Not Playing" && isPlaying {
            // Even without videoId, log once so we know WebKit played something!
            if title != BridgePlayerEngine.shared.lastInterceptedVideoId {
                BridgeIssueLogger.shared.warn("OBSERVER_NO_VID", "title='\(title)' artist='\(artist)' isPlaying=\(isPlaying) pageUrl='\(pageUrl)' hook=\(StreamBridgeResolver.shared.isHookEnabled)")
            }
        }

        // Log every new track/play event from WebKit unconditionally so we can diagnose any mismatch
        if !effectiveVideoId.isEmpty && isPlaying && effectiveVideoId != BridgePlayerEngine.shared.lastInterceptedVideoId {
            BridgeIssueLogger.shared.info("OBSERVER", "vid='\(effectiveVideoId)' title='\(title)' artist='\(artist)' dur=\(Int(duration))s hook=\(StreamBridgeResolver.shared.isHookEnabled) activeVid='\(BridgePlayerEngine.shared.activeQuery?.videoId ?? "")'")
        }

        // Bridge Lab intercept: whenever the user starts playing a song in the official
        // Mooziac browser/miniplayer, mute/pause WebKit immediately and route playback
        // through our JioSaavn + InnerTube Bridge so BOTH qualities log live!
        if StreamBridgeResolver.shared.isHookEnabled && !effectiveVideoId.isEmpty {
            let activeVid = BridgePlayerEngine.shared.activeQuery?.videoId ?? ""
            let isFallbackWebView = (BridgePlayerEngine.shared.lastWebViewFallbackVideoId == effectiveVideoId)
            if isPlaying && !isFallbackWebView && effectiveVideoId != activeVid && effectiveVideoId != BridgePlayerEngine.shared.lastInterceptedVideoId {
                BridgePlayerEngine.shared.lastInterceptedVideoId = effectiveVideoId
                BridgePlayerEngine.hardMuteWebKit()
                let msg = "[WEBVIEW INTERCEPT] '\(title)' — \(artist) (vid=\(effectiveVideoId)) → routing to Bridge…"
                BridgeIssueLogger.shared.info("INTERCEPT", msg)
                BridgePlayerEngine.shared.onLogEvent?(msg)
                PlaylistManager.shared.playOnlineVideo(videoId: effectiveVideoId, overrideTitle: title, overrideArtist: artist, overrideDuration: duration)
                return
            }
            // While Bridge AVPlayer owns this track, keep WebKit hard-muted/paused
            if !activeVid.isEmpty && !isFallbackWebView {
                if isPlaying {
                    BridgePlayerEngine.hardMuteWebKit()
                }
                return
            }
        }

        let trackChanged = (!title.isEmpty && title != "Not Playing" && (msgTrackID != currentVideoId || title != currentState.title))
        
        if trackChanged {
            currentVideoId = msgTrackID
            currentTime = 0.0
            lastTrackChangeTime = now

            // Update Loudness Normalization
            let loudnessDb = dict["loudnessDb"] as? Double
            let key = !videoId.isEmpty ? videoId : msgTrackID
            if let lDb = loudnessDb {
                AppVolumeManager.shared.updateTrackLoudness(trackID: key, loudnessDb: lDb, smooth: false)
            } else if let cached = AppVolumeManager.shared.getCachedTrackLoudness(id: key) {
                AppVolumeManager.shared.updateTrackLoudness(trackID: key, loudnessDb: cached, smooth: false)
            } else if !videoId.isEmpty {
                // Keep current safe level while fetching in background; do not reset to 100%
                YTMClient.shared.fetchDirectStreamURL(videoId: videoId) { result in
                    if case .success(let stream) = result, let lDb = stream.loudnessDb {
                        DispatchQueue.main.async {
                            AppVolumeManager.shared.updateTrackLoudness(trackID: videoId, loudnessDb: lDb, smooth: true)
                        }
                    }
                }
            } else {
                AppVolumeManager.shared.updateTrackLoudness(trackID: key, loudnessDb: nil, smooth: false)
            }

            // Manage active playlist context:
            if let ctx = PlaylistManager.shared.activeContext {
                if PlaylistManager.shared.isAdvancing {
                    // Automated playlist advance completed with the newly loaded track
                    PlaylistManager.shared.completeAdvancing()
                    // If the newly loaded track matches a specific item index, sync to it
                    if let foundIdx = ctx.items.firstIndex(where: {
                        $0.id == msgTrackID ||
                        $0.refID == msgTrackID ||
                        (!videoId.isEmpty && ($0.ytVideoId == videoId || $0.refID == videoId || $0.refID.contains(videoId))) ||
                        (!title.isEmpty && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame) ||
                        (!title.isEmpty && (title.localizedCaseInsensitiveContains($0.title) || $0.title.localizedCaseInsensitiveContains(title)))
                    }) {
                        if ctx.currentIndex != foundIdx {
                            PlaylistManager.shared.updateActiveContextIndex(foundIdx)
                        }
                    }
                } else {
                    let inContext = ctx.items.contains { item in
                        item.id == msgTrackID ||
                        item.refID == msgTrackID ||
                        (!videoId.isEmpty && (item.ytVideoId == videoId || item.refID == videoId || item.refID.contains(videoId))) ||
                        (!title.isEmpty && item.title.localizedCaseInsensitiveCompare(title) == .orderedSame) ||
                        (!title.isEmpty && (title.localizedCaseInsensitiveContains(item.title) || item.title.localizedCaseInsensitiveContains(title)))
                    }
                    if !inContext {
                        // Track changed to something outside the playlist (e.g. user clicked a recommended song or searched).
                        // Release playlist context so normal online playback / autoplay can proceed smoothly.
                        Log.playback.info("Track outside active playlist '\(ctx.playlistID, privacy: .public)' detected ('\(title, privacy: .public)'). Releasing playlist context.")
                        PlaylistManager.shared.clearActiveContext()
                    } else {
                        // Current track is in playlist -> keep index and anchor in sync
                        if let foundIdx = ctx.items.firstIndex(where: {
                            $0.id == msgTrackID ||
                            $0.refID == msgTrackID ||
                            (!videoId.isEmpty && ($0.ytVideoId == videoId || $0.refID == videoId || $0.refID.contains(videoId))) ||
                            (!title.isEmpty && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame) ||
                            (!title.isEmpty && (title.localizedCaseInsensitiveContains($0.title) || $0.title.localizedCaseInsensitiveContains(title)))
                        }) {
                            if ctx.currentIndex != foundIdx {
                                PlaylistManager.shared.updateActiveContextIndex(foundIdx)
                            }
                        }
                    }
                }
            }
        } else if !msgTrackID.isEmpty && msgTrackID != currentVideoId {
            if title.isEmpty || title == "Not Playing" {
                return
            }
        }

        // If loudness data arrived after the initial track change, apply it smoothly
        if !trackChanged && AppVolumeManager.shared.currentTrackLoudnessDb == nil, let lDb = dict["loudnessDb"] as? Double {
            let key = !videoId.isEmpty ? videoId : msgTrackID
            AppVolumeManager.shared.updateTrackLoudness(trackID: key, loudnessDb: lDb, smooth: true)
        }
        
        let jsReportedLiked = (dict["isLiked"] as? Bool) ?? false
        var resolvedVid = videoId
        if resolvedVid.isEmpty {
            resolvedVid = DownloadManager.extractVideoID(from: pageUrl) ?? DownloadManager.extractVideoID(from: msgTrackID) ?? ""
        }
        let isLocallyLiked = !resolvedVid.isEmpty && LikedSongsManager.shared.isLiked(videoId: resolvedVid)

        var effectiveLiked = jsReportedLiked || isLocallyLiked
        let isWithinUserToggleLock = (now - lastUserLikeToggleTime < 2.0) && (resolvedVid == lastUserToggledVideoId || (!resolvedVid.isEmpty && lastUserToggledVideoId.isEmpty))

        if isWithinUserToggleLock {
            effectiveLiked = lastUserDesiredLiked
        } else if engineMode == .online {
            if !LikedSongsManager.shared.isSignedIn {
                effectiveLiked = isLocallyLiked
            } else {
                // When signed in:
                // If song is liked on YouTube Music, ensure it exists in Mooziac's local Liked Songs table
                if !resolvedVid.isEmpty && jsReportedLiked && !isLocallyLiked {
                    LikedSongsManager.shared.recordOnlineLikeToggle(
                        desiredLiked: true,
                        videoId: resolvedVid,
                        title: title,
                        artist: artist,
                        album: album,
                        artworkUrl: artworkUrl,
                        duration: duration
                    )
                }
            }
        }
        
        let rawItag = (dict["audioItag"] as? String) ?? ""
        let itag = rawItag.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHighQuality = (itag == "141" || itag == "251")
        let qualityDescription: String
        switch itag {
        case "141":
            qualityDescription = "256 kbps AAC (High Quality)"
        case "251":
            qualityDescription = "160 kbps Opus (High Quality)"
        case "140":
            qualityDescription = "128 kbps AAC (Standard Quality)"
        case "139", "249", "250":
            qualityDescription = "48–64 kbps (Low Quality)"
        default:
            if isPlaying && !itag.isEmpty {
                qualityDescription = "Audio itag \(itag)"
            } else if !currentState.currentAudioQuality.isEmpty && currentState.currentAudioQuality != "Standard Quality" && !trackChanged {
                qualityDescription = currentState.currentAudioQuality
            } else {
                qualityDescription = "Standard Quality"
            }
        }
        let effectiveHQ = isHighQuality || (!trackChanged && currentState.isHighQualityStream && itag.isEmpty)
        let effectiveItag = !itag.isEmpty ? itag : (!trackChanged ? currentState.audioItag : "")
        let hasVideo = (dict["hasVideo"] as? Bool) ?? false

        let newState = PlaybackState(
            title: title,
            artist: artist,
            album: album,
            artworkUrl: artworkUrl,
            isPlaying: isPlaying,
            currentTime: currentTime,
            duration: duration,
            pageUrl: pageUrl,
            videoId: videoId,
            trackID: msgTrackID,
            hostTimestamp: CACurrentMediaTime(),
            playbackRate: playbackRate,
            isLiked: effectiveLiked,
            isShuffleOn: isShuffleOn,
            isRepeatOn: isRepeatOn,
            repeatMode: self.repeatMode,
            engineMode: self.engineMode,
            currentAudioQuality: qualityDescription,
            isHighQualityStream: effectiveHQ,
            audioItag: effectiveItag,
            isAd: false,
            hasVideo: hasVideo
        )
        
        currentState = newState
        ListenTogetherManager.shared.handleAdStateTransition(isAd: false)
        
        if !title.isEmpty && title != "Not Playing" {
            if trackChanged {
                lastSavedTitle = title
                lastSavedArtist = artist
                UserDefaults.standard.set(title, forKey: "YTM_lastTitle")
                UserDefaults.standard.set(artist, forKey: "YTM_lastArtist")
                UserDefaults.standard.set(artworkUrl, forKey: "YTM_lastArtwork")
                UserDefaults.standard.set(jsReportedLiked, forKey: "YTM_lastIsLiked")
                
                // Construct absolute watch URL whenever videoId is present
                var targetWatchUrl = ""
                if !videoId.isEmpty {
                    targetWatchUrl = "https://music.youtube.com/watch?v=\(videoId)"
                    UserDefaults.standard.set(videoId, forKey: "YTM_lastVideoId")
                    UserDefaults.standard.set(targetWatchUrl, forKey: "YTM_lastUrl")
                } else if !pageUrl.isEmpty && pageUrl.contains("music.youtube.com") && pageUrl.contains("watch?v=") && !pageUrl.contains("search?q=") {
                    targetWatchUrl = pageUrl
                    UserDefaults.standard.set(pageUrl, forKey: "YTM_lastUrl")
                }
            } else if !artworkUrl.isEmpty && UserDefaults.standard.string(forKey: "YTM_lastArtwork") != artworkUrl {
                UserDefaults.standard.set(artworkUrl, forKey: "YTM_lastArtwork")
            }
            
            if trackChanged {
                // Reset time for new track start
                UserDefaults.standard.set(0.0, forKey: "YTM_lastTime")
                
                // Trigger native macOS track change notification
                notificationManager.notifyTrackChange(title: title, artist: artist, artworkUrl: artworkUrl)

                if !resolvedVid.isEmpty {
                    ListenTogetherManager.shared.handleOnlineTrackLoaded(videoId: resolvedVid)
                }
            } else if isPlaying && currentTime > 1.0 {
                // Throttle time updates to every 5 seconds to minimize disk operations
                if abs(currentTime - UserDefaults.standard.double(forKey: "YTM_lastTime")) >= 5.0 {
                    UserDefaults.standard.set(currentTime, forKey: "YTM_lastTime")
                }
            }

            if isPlaying {
                HistoryManager.shared.trackDidStartOnline(
                    title: title,
                    artist: artist,
                    album: album,
                    artworkUrl: artworkUrl,
                    videoId: resolvedVid,
                    duration: duration
                )
            }

            if !resolvedVid.isEmpty && ListenTogetherManager.shared.shouldPublishTrackForRoom(videoId: resolvedVid) {
                let playerTitle = (dict["playerTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let playerVideoId = (dict["playerVideoId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let normDom = title.lowercased()
                let normPlayer = playerTitle.lowercased()
                let titleConsistent = normPlayer.isEmpty || normDom == normPlayer || normDom.contains(normPlayer) || normPlayer.contains(normDom)
                let videoConsistent = playerVideoId.isEmpty || playerVideoId == resolvedVid
                if titleConsistent && videoConsistent {
                    let isSkipTransition = (now - lastOptimisticSkipTime) < 3.0
                    ListenTogetherManager.shared.publishLocalTrackChange(
                        videoId: resolvedVid,
                        title: title,
                        artist: artist,
                        artworkUrl: artworkUrl,
                        duration: duration,
                        positionSec: currentTime,
                        isPlaying: isPlaying || isSkipTransition
                    )
                }
            }
        }
        
        let isPlayingChanged = (lastIsPlayingState != isPlaying)
        lastIsPlayingState = isPlaying

        if isPlayingChanged && !trackChanged && ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            let inSkipOrLoadTransientPause = !isPlaying && ((now - lastOptimisticSkipTime) < 2.2 || (now - lastTrackChangeTime) < 1.8)
            if !inSkipOrLoadTransientPause && ListenTogetherManager.shared.roomState?.isPlaying != isPlaying {
                if isPlaying {
                    ListenTogetherManager.shared.publishPlay(at: currentTime)
                } else {
                    ListenTogetherManager.shared.publishPause(at: currentTime)
                }
            }
        }
        
        if trackChanged || isPlayingChanged {
            updateSystemNowPlayingInfo(newState)
        }
        notifyObservers(newState)
    }
}
