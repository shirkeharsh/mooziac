# JavaScript Inventory (Verbatim Extraction)

All JavaScript embedded in Swift `WKUserScript` / `evaluateJavaScript` calls and standalone `.html` files, extracted programmatically byte-for-byte.

**Note on `Resources/Terminal/xterm.js` (283,404 bytes) & `xterm-addon-fit.js` (1,503 bytes):** Neither file is referenced anywhere in `Sources/`, `Package.swift`, or `build_app.sh` (unused vendored UMD bundles). See `audit/05_assets_and_config.md`.

**Note on `Resources/Extensions/uBlockOriginLite/`:** Third-party MV3 WebExtension (`uBO Lite` v2026.1012.1545), loaded by `WebExtensionManager.swift` on macOS 15.4+ and mapped to WebView2 `AddBrowserExtensionAsync` on Windows.


---

## YTMWebView (YouTube Music WKWebView)
- **Source File**: `Sources/Mooziac/Web/YTMWebView.swift`
- **Swift Handler**: `NowPlayingManager (nowPlayingHandler)`


### Snippet 1: `Sources/Mooziac/Web/YTMWebView.swift` (L12–L125)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// This silent 0-gain AudioContext node guarantees WebKit continuously reports active audible media
/// during the 100-300ms gap when songs advance or switch.
enum WebPlaybackAudioOutput {
    static let script = """
```

```javascript
    (() => {
        if (window.__mooziacAudioOutput) return;
        let output = null;
        let releaseTimer = null;

        function clearReleaseTimer() {
            if (releaseTimer !== null) clearTimeout(releaseTimer);
            releaseTimer = null;
        }

        function stop() {
            clearReleaseTimer();
            const previous = output;
            output = null;
            if (!previous) return;
            try { previous.source.stop(); } catch (_) {}
            try { previous.source.disconnect(); } catch (_) {}
            try { previous.gain.disconnect(); } catch (_) {}
            try { previous.context.close().catch(() => {}); } catch (_) {}
        }

        function start() {
            const video = document.querySelector('video');
            if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay
                || (video && video.webkitCurrentPlaybackTargetIsWireless)) {
                stop();
                return;
            }
            clearReleaseTimer();
            try {
                if (!output) {
                    const context = new AudioContext();
                    output = { context, source: null, gain: null };
                    const source = context.createOscillator();
                    output.source = source;
                    const gain = context.createGain();
                    output.gain = gain;
                    // No media is routed through this graph. Zero gain keeps the
                    // output active without altering DRM playback or its volume.
                    gain.gain.value = 0;
                    source.connect(gain);
                    gain.connect(context.destination);
                    source.start();
                }
                const pending = output;
                pending.context.resume().catch(() => {
                    if (output === pending) stop();
                });
            } catch (_) {
                stop();
            }
        }

        function releaseAfterTransition() {
            if (!output || releaseTimer !== null) return;
            // A failed load or the end of the queue must not leave silent output
            // running indefinitely. Normal transitions finish well within this.
            releaseTimer = setTimeout(stop, 5000);
        }

        function prepare() {
            start();
            releaseAfterTransition();
        }

        function observe(event, handler) {
            document.addEventListener(event, event => {
                const video = event.target;
                if (video && video.tagName === 'VIDEO'
                    && video === document.querySelector('video')) handler(video);
            }, true);
        }

        observe('play', prepare);
        observe('playing', start);
        observe('loadstart', () => {
            if (window.__mooziacAutoplayPending) prepare();
        });
        observe('pause', video => {
            if (!window.__mooziacPlaybackSuppressed && !window.__mooziacBlockAutoplay
                && (video.ended || window.__mooziacAutoplayPending)) {
                releaseAfterTransition();
            } else {
                stop();
            }
        });
        observe('ended', releaseAfterTransition);
        observe('emptied', releaseAfterTransition);
        observe('error', stop);
        observe('webkitcurrentplaybacktargetiswirelesschanged', video => {
            if (video.webkitCurrentPlaybackTargetIsWireless) stop();
            else if (!video.paused) start();
        });
        let currentVideo = document.querySelector('video');
        const mediaObserver = new MutationObserver(() => {
            const video = document.querySelector('video');
            if (video === currentVideo) return;
            currentVideo = video;
            if (video && !video.paused && !video.ended && video.readyState >= 3) start();
            else releaseAfterTransition();
        });
        const targetNode = document.querySelector('ytmusic-player') || document.getElementById('player') || document.body;
        if (targetNode) {
            mediaObserver.observe(targetNode, { childList: true });
        }
        window.addEventListener('pagehide', () => {
            mediaObserver.disconnect();
            stop();
        });
        window.__mooziacAudioOutput = { prepare, stop };
        if (window.__mooziacAutoplayPending) prepare();
    })();
```


### Snippet 2: `Sources/Mooziac/Web/YTMWebView.swift` (L156–L156)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
isDrawerVideoModeEnabled = false
        }
        webView.evaluateJavaScript(
```

```javascript
webView.evaluateJavaScript(
```


### Snippet 3: `Sources/Mooziac/Web/YTMWebView.swift` (L170–L170)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
webView.underPageBackgroundColor = enabled ? .clear : nil
        }
        webView.evaluateJavaScript(
```

```javascript
webView.evaluateJavaScript(
```


### Snippet 4: `Sources/Mooziac/Web/YTMWebView.swift` (L209–L291)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// and JSON.parse across SPA track transitions.
        let initialAdBlock = YouTubeSettings.shared.isAdBlockEnabled ? "true" : "false"
        let adShieldScript = WKUserScript(
            source: """
```

```javascript
            (function() {
                'use strict';
                window.__mooziacAdShieldEnabled = \(initialAdBlock);
                try {
                    var _toString = Function.prototype.toString;
                    var _masks = new WeakMap();
                    function mask(hooked, original) { try { _masks.set(hooked, original); } catch(e) {} return hooked; }
                    var patchedToString = function toString() {
                        var orig = _masks.get(this);
                        return _toString.call(orig !== undefined ? orig : this);
                    };
                    mask(patchedToString, _toString);
                    try {
                        Object.defineProperty(Function.prototype, 'toString', {
                            value: patchedToString, writable: true, configurable: true
                        });
                    } catch(e) { Function.prototype.toString = patchedToString; }

                    var AD_KEYS = ['adPlacements', 'playerAds', 'adSlots', 'adBreakHeartbeatParams', 'adPlacementConfig'];
                    function pruneObject(o) {
                        if (window.__mooziacAdShieldEnabled === false) return o;
                        if (!o || typeof o !== 'object') return o;
                        if (Array.isArray(o)) {
                            if (o.length <= 10) {
                                for (var j = 0; j < o.length; j++) {
                                    if (o[j] && typeof o[j] === 'object' && o[j].playerResponse) {
                                        pruneObject(o[j].playerResponse);
                                    }
                                }
                            }
                            return o;
                        }
                        for (var i = 0; i < AD_KEYS.length; i++) {
                            if (AD_KEYS[i] in o) { try { delete o[AD_KEYS[i]]; } catch(e) { o[AD_KEYS[i]] = undefined; } }
                        }
                        if (o.playerResponse && typeof o.playerResponse === 'object') { pruneObject(o.playerResponse); }
                        return o;
                    }

                    var _ipr;
                    try {
                        Object.defineProperty(window, 'ytInitialPlayerResponse', {
                            get: function() { return _ipr; },
                            set: function(v) { _ipr = pruneObject(v); },
                            configurable: true
                        });
                    } catch(e) {}

                    if (window.Response && Response.prototype && Response.prototype.json) {
                        var _origJson = Response.prototype.json;
                        var patchedJson = function json() {
                            return _origJson.apply(this, arguments).then(function(data) {
                                return pruneObject(data);
                            });
                        };
                        mask(patchedJson, _origJson);
                        try {
                            Object.defineProperty(Response.prototype, 'json', {
                                value: patchedJson, writable: true, configurable: true
                            });
                        } catch(e) { Response.prototype.json = patchedJson; }
                    }

                    if (typeof JSON !== 'undefined' && JSON.parse) {
                        var _origParse = JSON.parse;
                        var patchedParse = function parse(text, reviver) {
                            var res = _origParse.apply(this, arguments);
                            if (res && typeof res === 'object') {
                                pruneObject(res);
                            }
                            return res;
                        };
                        mask(patchedParse, _origParse);
                        try {
                            Object.defineProperty(JSON, 'parse', {
                                value: patchedParse, writable: true, configurable: true
                            });
                        } catch(e) { JSON.parse = patchedParse; }
                    }
                } catch(e) {}
            })();
```


### Snippet 5: `Sources/Mooziac/Web/YTMWebView.swift` (L299–L321)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Page Visibility Shield: Prevents YouTube Music from pausing when the menu bar window is dismissed
        let pageVisibilityShieldScript = WKUserScript(
            source: """
```

```javascript
            (function() {
                try {
                    if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                        // Override standard Page Visibility API properties to always report visible
                        Object.defineProperty(document, 'hidden', { get: function() { return false; }, configurable: true });
                        Object.defineProperty(document, 'visibilityState', { get: function() { return 'visible'; }, configurable: true });
                        Object.defineProperty(document, 'webkitHidden', { get: function() { return false; }, configurable: true });
                        Object.defineProperty(document, 'webkitVisibilityState', { get: function() { return 'visible'; }, configurable: true });
                        
                        // Prevent visibilitychange and blur events from triggering player pause handlers
                        var blockEvent = function(e) {
                            e.stopImmediatePropagation();
                            e.stopPropagation();
                        };
                        window.addEventListener('visibilitychange', blockEvent, true);
                        document.addEventListener('visibilitychange', blockEvent, true);
                        window.addEventListener('webkitvisibilitychange', blockEvent, true);
                        document.addEventListener('webkitvisibilitychange', blockEvent, true);
                    }
                } catch(e) {}
            })();
```


### Snippet 6: `Sources/Mooziac/Web/YTMWebView.swift` (L329–L339)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Pre-boot High Audio Quality Bootstrap Script (atDocumentStart, mainFrameOnly for OAuth safety)
        let audioBootstrapScript = WKUserScript(
            source: """
```

```javascript
            (function() {
                try {
                    if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                        localStorage.setItem('mooziacPlaybackAudioQuality', 'high');
                        localStorage.setItem('ytmusic_audio_quality', 'AUDIO_QUALITY_HIGH');
                        window.__mooziacAudioQuality = 'AUDIO_QUALITY_HIGH';
                    }
                } catch(e) {}
            })();
```


### Snippet 7: `Sources/Mooziac/Web/YTMWebView.swift` (L347–L363)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// MediaSession Remote Command Shield: Prevents web scripts from stealing native macOS media keys
        let mediaSessionShieldScript = WKUserScript(
            source: """
```

```javascript
            (function() {
                try {
                    var ms = navigator.mediaSession;
                    if (ms && !ms.__mooziacWrapped) {
                        var orig = ms.setActionHandler.bind(ms);
                        ms.setActionHandler = function(type, handler) {
                            if (type === 'seekforward' || type === 'seekbackward') {
                                return orig(type, null);
                            }
                            return orig(type, handler);
                        };
                        ms.__mooziacWrapped = true;
                    }
                } catch(e) {}
            })();
```


### Snippet 8: `Sources/Mooziac/Web/YTMWebView.swift` (L385–L634)

- **Injection Timing**: `WKUserScript`

- **Message Handlers Called**: None

- **Context**:
```swift
// user expands into the full "browse" window (MainViewController.setBrowserVisible(true)),
        // the class is removed and YouTube Music's real page — video, backgrounds, clickable song
        // tiles — renders normally instead of being hidden/stripped for the mini player.
        let cssString = """
```

```javascript
        html.mooziac-compact #song-video, html.mooziac-compact #player-video,
        html.mooziac-compact .html5-video-player, html.mooziac-compact video {
            position: fixed !important;
            left: -9999px !important;
            top: -9999px !important;
            width: 640px !important;
            height: 360px !important;
            opacity: 0.0001 !important;
            pointer-events: none !important;
            visibility: visible !important;
            z-index: -999 !important;
        }
        html.mooziac-compact #cinematics, html.mooziac-compact .background-gradient,
        html.mooziac-compact #background-gradient,
        html.mooziac-compact paper-ripple, html.mooziac-compact #cinematics-container,
        html.mooziac-compact ytm-cinematics, html.mooziac-compact .ytmusic-browse-response[background-gradient],
        html.mooziac-compact .ytp-ce-element, html.mooziac-compact .ytp-cards-teaser,
        html.mooziac-compact .ytp-chrome-top, html.mooziac-compact .ytp-gradient-top,
        html.mooziac-compact .ytp-gradient-bottom, html.mooziac-compact .annotation,
        html.mooziac-compact .ytp-pause-overlay,
        html.mooziac-compact ytmusic-mealbar-promo-renderer, html.mooziac-compact ytmusic-player-bar-promo-renderer,
        html.mooziac-compact ytmusic-banner-promo-renderer, html.mooziac-compact #player-ads {
            display: none !important;
            visibility: hidden !important;
        }
        html.mooziac-compact * {
            backdrop-filter: none !important;
        }
        html.mooziac-compact #song-image, html.mooziac-compact .song-image {
            display: flex !important;
            visibility: visible !important;
            opacity: 1 !important;
            width: 100% !important;
            height: 100% !important;
            align-items: center !important;
            justify-content: center !important;
            position: relative !important;
        }
        html.mooziac-compact #song-image #img, html.mooziac-compact #song-image img,
        html.mooziac-compact .song-image img {
            display: block !important;
            visibility: visible !important;
            opacity: 1 !important;
            margin: auto !important;
            max-width: 100% !important;
            max-height: 100% !important;
            object-fit: contain !important;
            border-radius: 8px !important;
        }

        /* Drawer Video Mode: view-only isolated video / artwork display in expanded island */
        html.mooziac-drawer-video {
            background: transparent !important;
            overflow: hidden !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video body {
            background: transparent !important;
            overflow: hidden !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video ytmusic-app-layout,
        html.mooziac-drawer-video ytmusic-player-page,
        html.mooziac-drawer-video #main-panel,
        html.mooziac-drawer-video ytmusic-player#player,
        html.mooziac-drawer-video #player {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            margin: 0 !important;
            padding: 0 !important;
            z-index: 1000 !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            pointer-events: none !important;
        }
        html.mooziac-drawer-video #song-video,
        html.mooziac-drawer-video #player-video,
        html.mooziac-drawer-video .html5-video-player {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1001 !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            overflow: hidden !important;
        }
        html.mooziac-drawer-video video {
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            object-fit: cover !important;
            transform: scale(1.06) !important;
            transform-origin: center center !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1002 !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        /* The video player can briefly re-create its scrubber while buffering or
           after a track transition. Hide the progress controls themselves as
           well as the surrounding chrome so they cannot flash through the
           view-only artwork stage. */
        html.mooziac-drawer-video .ytp-progress-bar-container,
        html.mooziac-drawer-video .ytp-progress-bar,
        html.mooziac-drawer-video .ytp-progress-list,
        html.mooziac-drawer-video .ytp-load-progress,
        html.mooziac-drawer-video .ytp-play-progress,
        html.mooziac-drawer-video .ytp-hover-progress,
        html.mooziac-drawer-video .ytp-scrubber-container,
        html.mooziac-drawer-video .ytp-chapter-hover-container,
        html.mooziac-drawer-video video::-webkit-media-controls,
        html.mooziac-drawer-video video::-webkit-media-controls-panel,
        html.mooziac-drawer-video video::-webkit-media-controls-timeline {
            display: none !important;
            visibility: hidden !important;
            opacity: 0 !important;
        }
        html.mooziac-drawer-video #song-image,
        html.mooziac-drawer-video .song-image {
            display: flex !important;
            position: fixed !important;
            left: 0 !important;
            top: 0 !important;
            width: 100vw !important;
            height: 100vh !important;
            opacity: 1 !important;
            visibility: visible !important;
            pointer-events: none !important;
            z-index: 1000 !important;
            align-items: center !important;
            justify-content: center !important;
            background: transparent !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
        }
        html.mooziac-drawer-video #song-image #img,
        html.mooziac-drawer-video #song-image img,
        html.mooziac-drawer-video .song-image img {
            display: block !important;
            margin: auto !important;
            max-width: 100% !important;
            max-height: 100% !important;
            object-fit: contain !important;
            border-radius: 8px !important;
            border: none !important;
            outline: none !important;
            box-shadow: none !important;
            pointer-events: none !important;
        }
        html.mooziac-drawer-video.mooziac-drawer-has-video #song-image,
        html.mooziac-drawer-video.mooziac-drawer-has-video .song-image {
            display: none !important;
        }
        html.mooziac-drawer-video ytmusic-nav-bar,
        html.mooziac-drawer-video ytmusic-player-bar,
        html.mooziac-drawer-video ytmusic-player-controls,
        html.mooziac-drawer-video ytmusic-player-controls-renderer,
        html.mooziac-drawer-video ytmusic-wiz-player-controls,
        html.mooziac-drawer-video ytmusic-miniplayer,
        html.mooziac-drawer-video #player-controls,
        html.mooziac-drawer-video .player-controls,
        html.mooziac-drawer-video #player ytmusic-player-controls,
        html.mooziac-drawer-video #player ytmusic-player-controls-renderer,
        html.mooziac-drawer-video #player #player-controls,
        html.mooziac-drawer-video #player #controls,
        html.mooziac-drawer-video #player .middle-controls,
        html.mooziac-drawer-video #player .middle-controls-buttons,
        html.mooziac-drawer-video #player [slot="player-controls"],
        html.mooziac-drawer-video #player #hover-elements,
        html.mooziac-drawer-video #player .hover-elements,
        html.mooziac-drawer-video #player .song-media-controls,
        html.mooziac-drawer-video #player #song-media-controls,
        html.mooziac-drawer-video #player .controls-overlay,
        html.mooziac-drawer-video #player ytmusic-menu-renderer,
        html.mooziac-drawer-video #player #play-pause-button,
        html.mooziac-drawer-video #player .play-pause-button,
        html.mooziac-drawer-video #player .previous-button,
        html.mooziac-drawer-video #player .next-button,
        html.mooziac-drawer-video #player .shuffle-button,
        html.mooziac-drawer-video #player .repeat-button,
        html.mooziac-drawer-video #player .top-row-buttons,
        html.mooziac-drawer-video #player .bottom-row-buttons,
        html.mooziac-drawer-video #player #top-row,
        html.mooziac-drawer-video #player #bottom-row,
        html.mooziac-drawer-video #player #scrim,
        html.mooziac-drawer-video #player .scrim,
        html.mooziac-drawer-video #player #overlay,
        html.mooziac-drawer-video #player .overlay,
        html.mooziac-drawer-video ytmusic-guide-renderer,
        html.mooziac-drawer-video #nav-bar-background,
        html.mooziac-drawer-video ytmusic-app-layout > [slot="nav-bar"],
        html.mooziac-drawer-video ytmusic-app-layout > [slot="player-bar"],
        html.mooziac-drawer-video ytmusic-player-page #top-row,
        html.mooziac-drawer-video ytmusic-player-page .top-bar-buttons,
        html.mooziac-drawer-video ytmusic-player-page #action-bar,
        html.mooziac-drawer-video ytmusic-player-page #action-buttons,
        html.mooziac-drawer-video ytmusic-player-page yt-icon-button,
        html.mooziac-drawer-video ytmusic-player-page .collapse-button,
        html.mooziac-drawer-video ytmusic-player-page .fullscreen-button,
        html.mooziac-drawer-video ytmusic-player-page ytmusic-menu-renderer,
        html.mooziac-drawer-video ytmusic-player-page .menu,
        html.mooziac-drawer-video ytmusic-player-page #menu,
        html.mooziac-drawer-video #collapse-button,
        html.mooziac-drawer-video .collapse-button,
        html.mooziac-drawer-video .dropdown-button,
        html.mooziac-drawer-video #dropdown-button,
        html.mooziac-drawer-video ytmusic-player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video #player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video .ytp-chrome-top,
        html.mooziac-drawer-video .ytp-chrome-bottom,
        html.mooziac-drawer-video .ytp-gradient-top,
        html.mooziac-drawer-video .ytp-gradient-bottom,
        html.mooziac-drawer-video .ytp-pause-overlay,
        html.mooziac-drawer-video .ytp-ce-element,
        html.mooziac-drawer-video .ytp-cards-teaser,
        html.mooziac-drawer-video #player-ads,
        html.mooziac-drawer-video ytmusic-mealbar-promo-renderer,
        html.mooziac-drawer-video #side-panel,
        html.mooziac-drawer-video #cinematics,
        html.mooziac-drawer-video .background-gradient,
        html.mooziac-drawer-video #background-gradient {
            display: none !important;
            visibility: hidden !important;
            pointer-events: none !important;
            opacity: 0 !important;
        }
```


### Snippet 9: `Sources/Mooziac/Web/YTMWebView.swift` (L638–L681)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// JSON-encode the CSS so the injected JS string literal is always valid.
        let cssJSON = cssString.jsStringLiteral
        let cssScript = WKUserScript(
            source: """
```

```javascript
            var style = document.createElement('style');
            style.innerHTML = \(cssJSON);
            (document.head || document.documentElement).appendChild(style);
            // Default to compact mode on every fresh document load; native code calls
            // window.__mooziacSetCompactMode(false) right after if the browse window is
            // already open (e.g. recovering from a WebContent crash while browsing).
            document.documentElement.classList.add('mooziac-compact');
            window.__mooziacSetCompactMode = function(enabled) {
                document.documentElement.classList.toggle('mooziac-compact', !!enabled);
                if (!enabled) {
                    document.documentElement.classList.remove('mooziac-drawer-video');
                    document.documentElement.classList.remove('mooziac-drawer-has-video');
                }
            };
            function checkDrawerVideo() {
                if (!document.documentElement.classList.contains('mooziac-drawer-video')) return;
                const video = document.querySelector('video');
                if (video) {
                    if (video.videoWidth > 0 && video.videoHeight > 0) {
                        document.documentElement.classList.add('mooziac-drawer-has-video');
                    } else if (video.readyState >= 2 && video.videoWidth === 0) {
                        document.documentElement.classList.remove('mooziac-drawer-has-video');
                    }
                }
            }
            window.__mooziacSetDrawerVideoMode = function(enabled) {
                if (enabled) {
                    document.documentElement.classList.remove('mooziac-compact');
                    document.documentElement.classList.add('mooziac-drawer-video');
                    checkDrawerVideo();
                } else {
                    document.documentElement.classList.remove('mooziac-drawer-video');
                    document.documentElement.classList.remove('mooziac-drawer-has-video');
                }
            };
            ['loadedmetadata', 'loadeddata', 'canplay', 'playing', 'timeupdate', 'resize'].forEach(function(evt) {
                document.addEventListener(evt, function(event) {
                    if (event.target && event.target.tagName === 'VIDEO') {
                        checkDrawerVideo();
                    }
                }, true);
            });
```


### Snippet 10: `Sources/Mooziac/Web/YTMWebView.swift` (L748–L761)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    private func applyContentRules(to targetWebView: WKWebView) {
        let blockRules = """
```

```javascript
        [
            { "trigger": { "url-filter": ".*google-analytics\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*doubleclick\\\\.net.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googletagmanager\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googleadservices\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googlesyndication\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*googletagservices\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*mobileads\\\\.google\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*adsafeprotected\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*scorecardresearch\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*quantserve\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } }
        ]
```


### Snippet 11: `Sources/Mooziac/Web/YTMWebView.swift` (L778–L778)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
private func syncAdShieldRuntimeFlag() {
        let enabled = YouTubeSettings.shared.isAdBlockEnabled ? "true" : "false"
        webView.evaluateJavaScript("window.__mooziacAdShieldEnabled = \(enabled);", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacAdShieldEnabled = \(enabled);", completionHandler: nil)
```


### Snippet 12: `Sources/Mooziac/Web/YTMWebView.swift` (L838–L899)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func playRandomTrackOnMusicSite() {
        let js = """
```

```javascript
        (function() {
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

            function findAndPlayRandom() {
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

                var links = Array.from(document.querySelectorAll(
                    'ytmusic-responsive-list-item-renderer a.yt-simple-endpoint, ' +
                    'ytmusic-two-row-item-renderer a.yt-simple-endpoint, ' +
                    'a[href*="watch?v="]'
                )).filter(function(el) {
                    return (el.offsetWidth > 0 || el.offsetHeight > 0 || el.offsetParent !== null);
                });

                if (links.length > 0) {
                    var lIdx = Math.floor(Math.random() * links.length);
                    if (triggerClick(links[lIdx])) return true;
                }

                return false;
            }

            var attempts = 0;
            var timer = setInterval(function() {
                attempts++;
                if (findAndPlayRandom() || attempts > 20) {
                    clearInterval(timer);
                }
            }, 250);
        })();
```


### Snippet 13: `Sources/Mooziac/Web/YTMWebView.swift` (L900–L900)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 14: `Sources/Mooziac/Web/YTMWebView.swift` (L993–L1008)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func selectSongTab() {
        let js = """
```

```javascript
        (function() {
            try {
                // Dismiss any promo / upsell dialogs that pause playback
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
        })();
```


### Snippet 15: `Sources/Mooziac/Web/YTMWebView.swift` (L1009–L1009)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 16: `Sources/Mooziac/Web/YTMWebView.swift` (L1027–L1027)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                let identJS = "(window.ytcfg && window.ytcfg.get && (window.ytcfg.get('USER_DISPLAY_NAME') || window.ytcfg.get('ACCOUNT_NAME'))) || ''"
                self?.webView.evaluateJavaScript(identJS) { res, _ in
```

```javascript
self?.webView.evaluateJavaScript(identJS) { res, _ in
```


### Snippet 17: `Sources/Mooziac/Web/YTMWebView.swift` (L1061–L1073)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if StatusItemManager.shared?.currentMode == .youtube {
            autoPlayOnHomeLoad = false
            webView.evaluateJavaScript("""
```

```javascript
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                try {
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.pauseVideo === 'function') p.pauseVideo();
                } catch(e) {}
                try {
                    var v = document.querySelector('video');
                    if (v && !v.paused) v.pause();
                } catch(e) {}
```


### Snippet 18: `Sources/Mooziac/Web/YTMWebView.swift` (L1088–L1088)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if currentUrl.contains("search?q=") {
            webView.evaluateJavaScript(MainViewController.safeSearchAutoPlayJS, completionHandler: nil)
```

```javascript
webView.evaluateJavaScript(MainViewController.safeSearchAutoPlayJS, completionHandler: nil)
```


### Snippet 19: `Sources/Mooziac/Web/YTMWebView.swift` (L1097–L1097)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let savedTime = UserDefaults.standard.double(forKey: "YTM_lastTime")
                let vid = videoToRestoreOnLaunch
                webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: savedTime, resume: false), completionHandler: nil)
```

```javascript
webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: savedTime, resume: false), completionHandler: nil)
```


### Snippet 20: `Sources/Mooziac/Web/YTMWebView.swift` (L1110–L1110)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
Log.web.info("Recovery: WebView reloaded; re-applying last known track (video=\(vid)) at time \(time)s (resumePlayback=\(resume))")
            NowPlayingManager.shared.markTerminationRecoveryComplete()
            webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: time, resume: resume), completionHandler: nil)
```

```javascript
webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: time, resume: resume), completionHandler: nil)
```


### Snippet 21: `Sources/Mooziac/Web/YTMWebView.swift` (L1120–L1196)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// behavior (pause) while allowing crash recovery to resume an active session.
    private func buildRestorePlaybackJS(videoId: String, targetTime: Double, resume: Bool) -> String {
        let resumeFlag = resume ? "true" : "false"
        return """
```

```javascript
        (function() {
            var targetVideoId = \(videoId.jsStringLiteral);
            var targetTime = \(targetTime);
            var resumePlayback = \(resumeFlag);
            if (resumePlayback) {
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                    window.__mooziacAudioOutput.prepare();
                }
            } else {
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.stop === 'function') {
                    window.__mooziacAudioOutput.stop();
                }
            }
            var attempts = 0;
            function enforceSong() {
                try {
                    var toggle = document.querySelector('ytmusic-av-toggle');
                    if (!toggle) return;
                    var mode = toggle.getAttribute('playback-mode') || '';
                    if (mode === 'OMV_PREFERRED') {
                        var songBtn = toggle.querySelector('button.song-button');
                        if (songBtn) songBtn.click();
                    }
                } catch(e) {}
            }
            var timer = setInterval(function() {
                attempts++;
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player) {
                        if (typeof player.cueVideoById === 'function' && targetVideoId) {
                            var currentVid = (typeof player.getVideoData === 'function' && player.getVideoData()) ? player.getVideoData().video_id : '';
                            if (currentVid !== targetVideoId) {
                                player.cueVideoById(targetVideoId, targetTime);
                                if (resumePlayback) { if (typeof player.playVideo === 'function') { player.playVideo(); } }
                                else { if (typeof player.pauseVideo === 'function') { player.pauseVideo(); } }
                                enforceSong();
                                clearInterval(timer);
                                return;
                            }
                        }
                        if (typeof player.seekTo === 'function') {
                            if (targetTime > 2.0) {
                                player.seekTo(targetTime, true);
                            }
                            if (resumePlayback) { if (typeof player.playVideo === 'function') { player.playVideo(); } }
                            else { if (typeof player.pauseVideo === 'function') { player.pauseVideo(); } }
                            enforceSong();
                            clearInterval(timer);
                            return;
                        }
                    }
                    var video = document.querySelector('video');
                    if (video && video.readyState >= 1) {
                        if (targetTime > 2.0) {
                            video.currentTime = targetTime;
                        }
                        if (resumePlayback) { if (video.paused) video.play(); }
                        else { video.pause(); }
                        enforceSong();
                        clearInterval(timer);
                    }
                } catch(e) {}
                
                if (attempts > 20) {
                    clearInterval(timer);
                }
            }, 250);
        })();
```


### Snippet 22: `Sources/Mooziac/Web/YTMWebView.swift` (L1346–L1398)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let routerJS = """
```

```javascript
        (function() {
            var videoId = \(videoId.jsStringLiteral);
            window.__mooziacNavigationGeneration = \(currentGeneration);
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            // 1. Check if already on this exact video
            try {
                var m = window.location.href.match(/[?&]v=([^&]+)/);
                if (m && m[1] === videoId) {
                    var v = document.querySelector('video');
                    if (v && v.paused) v.play().catch(function(){});
                    return { success: true, method: 'alreadyPlaying' };
                }
            } catch(e) {}

            // 2. Check if track is present in active Up Next queue and click it (instant 0ms transition)
            try {
                var queueItems = document.querySelectorAll('ytmusic-player-queue-item');
                for (var i = 0; i < queueItems.length; i++) {
                    var item = queueItems[i];
                    if (item.data && (item.data.videoId === videoId || (item.data.navigationEndpoint && item.data.navigationEndpoint.watchEndpoint && item.data.navigationEndpoint.watchEndpoint.videoId === videoId))) {
                        item.click();
                        return { success: true, method: 'queueClick' };
                    }
                }
            } catch(e) {}

            // 3. In-place SPA Router navigation via ytmusic-app.resolveCommand (avoids full page reload)
            try {
                var app = document.querySelector('ytmusic-app');
                if (app && typeof app.resolveCommand === 'function') {
                    app.resolveCommand({
                        watchEndpoint: {
                            videoId: videoId
                        }
                    });
                    return { success: true, method: 'resolveCommand' };
                }
            } catch(e) {}

            // 4. Fallback: Navigate page directly via window.location.replace
            var targetUrl = 'https://music.youtube.com/watch?v=' + videoId;
            window.location.replace(targetUrl);
            return { success: true, method: 'locationReplace' };
        })();
```


### Snippet 23: `Sources/Mooziac/Web/YTMWebView.swift` (L1400–L1400)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
"""

        webView.evaluateJavaScript(routerJS) { [weak self] result, error in
```

```javascript
webView.evaluateJavaScript(routerJS) { [weak self] result, error in
```


### Snippet 24: `Sources/Mooziac/Web/YTMWebView.swift` (L1436–L1520)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let infiniteFlowJS = """
```

```javascript
        (function() {
            var seedVid = \(videoId.jsStringLiteral);
            var gen = \(currentGeneration);
            window.__mooziacNavigationGeneration = gen;
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }

            // Priority 1: If player bar Next button is active and has queued items, click it for 0ms transition
            try {
                var nextBtn = document.querySelector('ytmusic-player-bar .next-button') ||
                              document.querySelector('.next-button') ||
                              document.querySelector('tp-yt-paper-icon-button.next-button');
                if (nextBtn && !nextBtn.hasAttribute('disabled') && nextBtn.getAttribute('aria-disabled') !== 'true') {
                    nextBtn.click();
                    return { success: true, method: 'nextButton' };
                }
            } catch(e) {}

            // Priority 2: HTML5 player nextVideo()
            try {
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.nextVideo === 'function') {
                    p.nextVideo();
                    return { success: true, method: 'playerNext' };
                }
            } catch(e) {}

            // Fallback seed extraction from player data or current URL if not provided
            if (!seedVid) {
                try {
                    var pl = document.querySelector('#movie_player') || document.querySelector('ytmusic-player')?.playerApi;
                    if (pl && typeof pl.getVideoData === 'function') {
                        var vd = pl.getVideoData();
                        if (vd && vd.video_id) seedVid = vd.video_id;
                    }
                } catch(e) {}
                if (!seedVid) {
                    try {
                        var m = window.location.href.match(/[?&]v=([^&]+)/);
                        if (m && m[1]) seedVid = m[1];
                    } catch(e) {}
                }
            }

            // Priority 3: Dispatch native radio resolveCommand seeded from the last track
            try {
                var app = document.querySelector('ytmusic-app');
                if (app && typeof app.resolveCommand === 'function' && seedVid) {
                    app.resolveCommand({
                        watchEndpoint: {
                            videoId: seedVid,
                            playlistId: 'RDAMVM' + seedVid,
                            params: 'wAEB'
                        }
                    });
                    setTimeout(function() {
                        try {
                            var pl = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (pl && typeof pl.nextVideo === 'function') {
                                pl.nextVideo();
                            }
                            if (pl && typeof pl.playVideo === 'function') {
                                pl.playVideo();
                            }
                        } catch(err) {}
                    }, 250);
                    return { success: true, method: 'resolveRadio' };
                }
            } catch(e) {}

            // Priority 4: Direct URL replacement with radio list
            if (seedVid) {
                window.location.replace('https://music.youtube.com/watch?v=' + encodeURIComponent(seedVid) + '&list=RDAMVM' + encodeURIComponent(seedVid));
                return { success: true, method: 'urlRadio' };
            }

            return { success: false, method: 'none' };
        })();
```


### Snippet 25: `Sources/Mooziac/Web/YTMWebView.swift` (L1522–L1522)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
"""

        webView.evaluateJavaScript(infiniteFlowJS) { [weak self] result, error in
```

```javascript
webView.evaluateJavaScript(infiniteFlowJS) { [weak self] result, error in
```


---

## ObserverBridge (YTM State & Ad Observer)
- **Source File**: `Sources/Mooziac/Core/NowPlayingManager/ObserverBridge.swift`
- **Swift Handler**: `NowPlayingManager (nowPlayingHandler)`


### Snippet 1: `Sources/Mooziac/Core/NowPlayingManager/ObserverBridge.swift` (L10–L877)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
userContentController.removeScriptMessageHandler(forName: "nowPlayingHandler")
        userContentController.add(self, name: "nowPlayingHandler")
        
        let observerJS = """
```

```javascript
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
            var isBypassing = false;
            function bypassAdsAndPopups() {
                if (isBypassing) return;
                isBypassing = true;
                try {
                    var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    var video = document.querySelector('#movie_player video') || document.querySelector('video');
                    if (!video) return;

                    var isAd = !!(mp && mp.classList && (
                        mp.classList.contains('ad-showing') ||
                        mp.classList.contains('ad-interrupting')
                    ));

                    if (isAd) {
                        adMutedByBypass = true;
                        video.muted = true;

                        var skipBtns = document.querySelectorAll(
                            '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
                            '.ytp-ad-skip-button-container button, button.ytp-ad-skip-button-modern, ' +
                            'button.ytp-skip-ad-button, button.ytp-ad-skip-button, button[aria-label*="Skip" i]'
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
                        video.muted = false;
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
```


---

## NowPlayingManager
- **Source File**: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift`
- **Swift Handler**: `NowPlayingManager (nowPlayingHandler)`


### Snippet 1: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` (L54–L63)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
public func playOfflineTrackDirect(_ track: LocalTrack, in queue: [LocalTrack] = []) {
        engineMode = .offline
        // Pause online WebKit playback cleanly and immediately
        evaluateJS("""
```

```javascript
        (function() {
            try {
                var v = document.querySelector('video');
                if (v) { v.pause(); }
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); }
            } catch(e) {}
        })();
```


### Snippet 2: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` (L390–L396)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
lastSavedArtist = ""
        currentState = PlaybackState()
        
        let js = """
```

```javascript
        (function() {
            try {
                window.ytmObserverInjected = false;
            } catch(e) {}
        })();
```


### Snippet 3: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` (L398–L398)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
"""
        DispatchQueue.main.async {
            StatusItemManager.shared?.mainViewController.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
StatusItemManager.shared?.mainViewController.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 4: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` (L511–L511)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let run = {
            guard let mainVC = StatusItemManager.shared?.mainViewController else { return }
            mainVC.webViewContainer.webView.evaluateJavaScript(code) { _, error in
```

```javascript
mainVC.webViewContainer.webView.evaluateJavaScript(code) { _, error in
```


### Snippet 5: `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` (L534–L534)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
            }
            mainVC.webViewContainer.webView.evaluateJavaScript(code) { result, error in
```

```javascript
mainVC.webViewContainer.webView.evaluateJavaScript(code) { result, error in
```


---

## PlayerControls (YTM Controls)
- **Source File**: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift`
- **Swift Handler**: `NowPlayingManager (nowPlayingHandler)`


### Snippet 1: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L46–L126)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// Shared JS block that finds and starts a playable track on `music.youtube.com`
    /// when no track is loaded yet (for example right after an account switch).
    private static let playFromPageJS = """
```

```javascript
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
```


### Snippet 2: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L172–L249)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
        }

        let js = """
```

```javascript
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
```


### Snippet 3: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L261–L281)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            ListenTogetherManager.shared.publishPause(at: currentState.getAccurateTime())
        }
        let js = """
```

```javascript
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
```


### Snippet 4: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L293–L314)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if engineMode == .offline {
            NativeAudioPlayer.shared.pause()
        } else {
            let js = """
```

```javascript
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
```


### Snippet 5: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L317–L317)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Direct evaluation on main thread to guarantee prompt delivery before sleep suspension
            if let mainVC = StatusItemManager.shared?.mainViewController {
                mainVC.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
mainVC.webViewContainer.webView.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 6: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L334–L352)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
NativeAudioPlayer.shared.pause()
            return
        }
        let js = """
```

```javascript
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
```


### Snippet 7: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L380–L431)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
        }

        let js = """
```

```javascript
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
```


### Snippet 8: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L491–L618)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
private func evaluateNextTrackJS(skipGen currentSkipGen: UInt64) {

        let js = """
```

```javascript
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
                        '.ytp-ad-skip-button-container button, button.ytp-ad-skip-button-modern, ' +
                        'button.ytp-skip-ad-button, button[aria-label*="Skip" i]'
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
```


### Snippet 9: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L646–L755)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
private func evaluatePreviousTrackJS(skipGen currentSkipGen: UInt64) {

        let js = """
```

```javascript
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
```


### Snippet 10: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L764–L824)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
NativeAudioPlayer.shared.setRepeatMode(mode)

        let jsMode = mode.rawValue
        let js = """
```

```javascript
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
```


### Snippet 11: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L834–L848)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
NativeAudioPlayer.shared.setShuffleState(active)
            return
        }
        let js = """
```

```javascript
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
```


### Snippet 12: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L868–L908)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
NativeAudioPlayer.shared.fastForward(seconds: seconds)
            return
        }
        let js = """
```

```javascript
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
```


### Snippet 13: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L917–L930)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
NativeAudioPlayer.shared.rewind(seconds: seconds)
            return
        }
        let js = """
```

```javascript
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
```


### Snippet 14: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L943–L981)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: `nowPlayingHandler`

- **Context**:
```swift
if ListenTogetherManager.shared.isInRoom && !ListenTogetherManager.shared.isSuppressingOutbound {
            ListenTogetherManager.shared.publishSeek(to: seconds)
        }
        let js = """
```

```javascript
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
```


### Snippet 15: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L1035–L1072)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
guard LikedSongsManager.shared.isSignedIn else {
            return
        }
        let js = """
```

```javascript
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
```


### Snippet 16: `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` (L1077–L1086)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    func adjustVolume(deltaPercent: Double) {
        let js = """
```

```javascript
        (function() {
            var video = document.querySelector('video');
            if (video) {
                var currentVol = video.volume || 1.0;
                var newVol = Math.max(0.0, Math.min(1.0, currentVol + (\(deltaPercent / 100.0))));
                video.volume = newVol;
            }
        })();
```


---

## Queue (YTM Up Next & Queue)
- **Source File**: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L7–L155)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
extension NowPlayingManager {
    public func fetchQueue(completion: @escaping ([QueueItemInfo]) -> Void) {
        let js = """
```

```javascript
        (function() {
            function extractVideoId(node) {
                if (!node) return '';
                try {
                    var vid = node.getAttribute('video-id') || node.getAttribute('data-video-id') || node.getAttribute('data-id');
                    if (vid) return vid;
                    var a = node.querySelector('a[href*="v="]');
                    if (a) {
                        var m = a.getAttribute('href').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                        if (m) return m[1];
                    }
                    var tm = (node.innerHTML || '').match(/\\/vi\\/([A-Za-z0-9_-]{11})\\//);
                    if (tm) return tm[1];
                    var rli = node.querySelector('ytmusic-responsive-list-item-renderer');
                    if (rli) {
                        var rid = rli.getAttribute('data-id') || rli.getAttribute('data-video-id');
                        if (rid) return rid;
                    }
                    var ipr = node.querySelector('ytmusic-inline-playback-renderer');
                    if (ipr) {
                        var pvid = ipr.getAttribute('playback-video-id') || ipr.getAttribute('data-video-id');
                        if (pvid) return pvid;
                    }
                } catch(e) {}
                return '';
            }
            try {
                var res = [];
                var rawItems = [];
                
                // Priority 1: Query primary queue contents container
                var primaryContainer = document.querySelector('ytmusic-player-queue #contents') ||
                                       document.querySelector('#queue #contents') ||
                                       document.querySelector('ytmusic-player-queue');
                if (primaryContainer) {
                    rawItems = Array.from(primaryContainer.querySelectorAll('ytmusic-player-queue-item'));
                }
                if (!rawItems || rawItems.length === 0) {
                    rawItems = Array.from(document.querySelectorAll('ytmusic-player-queue-item'));
                }

                if (rawItems && rawItems.length > 0) {
                    var idx = 0;
                    var seenTitleArtist = {};
                    
                    for (var i = 0; i < rawItems.length; i++) {
                        var item = rawItems[i];
                        if (!document.body.contains(item)) continue;
                        
                        // Ignore hidden template duplicate nodes
                        var rect = item.getBoundingClientRect();
                        if (rect.width === 0 && rect.height === 0 && item.offsetParent === null) continue;
                        
                        var t = item.querySelector('.song-title, .title, [class*="title"]');
                        var a = item.querySelector('.byline, .artist, [class*="byline"]');
                        var sel = item.hasAttribute('selected') || item.classList.contains('selected') || item.getAttribute('play-button-state') === 'playing';
                        
                        if (t && t.textContent.trim()) {
                            var titleVal = t.textContent.trim();
                            var artistVal = a ? a.textContent.trim() : '';
                            var itemKey = titleVal.toLowerCase() + '___' + artistVal.toLowerCase();
                            
                            // Prevent duplicate entries across multiple DOM templates
                            if (seenTitleArtist[itemKey]) continue;
                            seenTitleArtist[itemKey] = true;
                            
                            // Include all tracks including selected (current playing) song
                            res.push({
                                index: idx,
                                title: titleVal,
                                artist: artistVal,
                                isSelected: !!sel,
                                videoId: extractVideoId(item)
                            });
                            idx++;
                        }
                    }
                }
                
                // Priority 2: Fallback to Polymer Data Model array if DOM nodes were empty
                if (res.length === 0) {
                    var q = document.querySelector('ytmusic-player-queue');
                    if (q) {
                        var queueObj = q.queue || q.playerQueue || (q.data && q.data.queue);
                        var raw = (queueObj && Array.isArray(queueObj.items)) ? queueObj.items : null;
                        if (raw && raw.length > 0) {
                            var seenObj = {};
                            for (var j = 0; j < raw.length; j++) {
                                var data = raw[j].playlistPanelVideoRenderer || raw[j];
                                var titleText = '';
                                if (data.title) {
                                    if (data.title.runs && data.title.runs.length > 0) titleText = data.title.runs[0].text;
                                    else if (data.title.simpleText) titleText = data.title.simpleText;
                                }
                                var artistText = '';
                                if (data.longBylineText && data.longBylineText.runs && data.longBylineText.runs.length > 0) {
                                    artistText = data.longBylineText.runs[0].text;
                                } else if (data.shortBylineText && data.shortBylineText.runs && data.shortBylineText.runs.length > 0) {
                                    artistText = data.shortBylineText.runs[0].text;
                                }
                                var selected = !!data.selected;
                                if (titleText) {
                                    var oKey = titleText.toLowerCase() + '___' + artistText.toLowerCase();
                                    if (seenObj[oKey]) continue;
                                    seenObj[oKey] = true;
                                    
                                    res.push({
                                        index: j,
                                        title: titleText,
                                        artist: artistText,
                                        isSelected: selected,
                                        videoId: data.videoId || ''
                                    });
                                }
                            }
                        }
                    }
                }
                
                // Priority 3: Fallback to Player API
                if (res.length === 0) {
                    var playerBar = document.querySelector('ytmusic-player-bar');
                    var api = (playerBar && playerBar.playerApi) || document.querySelector('#movie_player');
                    if (api && typeof api.getPlaylist === 'function') {
                        var list = api.getPlaylist();
                        var curIdx = typeof api.getPlaylistIndex === 'function' ? api.getPlaylistIndex() : 0;
                        var currentData = typeof api.getVideoData === 'function' ? api.getVideoData() : null;
                        if (list && Array.isArray(list) && list.length > 0) {
                            for (var k = 0; k < list.length; k++) {
                                var isCurrent = (k === curIdx);
                                var itemTitle = (isCurrent && currentData && currentData.title) ? currentData.title : ('Track ' + (k + 1));
                                var itemAuthor = (isCurrent && currentData && currentData.author) ? currentData.author : '';
                                res.push({
                                    index: k,
                                    title: itemTitle,
                                    artist: itemAuthor,
                                    isSelected: isCurrent,
                                    videoId: (list[k] && String(list[k]).match(/^[A-Za-z0-9_-]{11}$/)) ? list[k] : ''
                                });
                            }
                        }
                    }
                }

                return res;
            } catch(e) { return []; }
        })();
```


### Snippet 2: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L161–L161)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
            }
            mainVC.webViewContainer.webView.evaluateJavaScript(js) { result, _ in
```

```javascript
mainVC.webViewContainer.webView.evaluateJavaScript(js) { result, _ in
```


### Snippet 3: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L180–L400)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func fetchUpNextSnapshot(completion: @escaping (UpNextSnapshot) -> Void) {
        let js = """
```

```javascript
        (function() {
            function visible(node) {
                if (!node || !document.body.contains(node)) return false;
                return (node.offsetWidth > 0 || node.offsetHeight > 0 || node.offsetParent !== null);
            }
            function extractText(node, selectors) {
                for (var s = 0; s < selectors.length; s++) {
                    var el = node.querySelector(selectors[s]);
                    if (el && el.textContent && el.textContent.trim()) return el.textContent.trim();
                }
                return '';
            }
            function extractThumb(node) {
                try {
                    var img = node.querySelector('ytmusic-thumbnail-renderer img') ||
                              node.querySelector('#thumbnail img') ||
                              node.querySelector('.thumbnail img') ||
                              node.querySelector('img');
                    if (img) {
                        var src = (img.currentSrc || img.src || '');
                        if (src.indexOf('googleusercontent.com') !== -1 || src.indexOf('ggpht.com') !== -1) {
                            return src.replace(/=w\\d+-h\\d+[^"]*/, '=w120-h120-l90-rj');
                        }
                        return src;
                    }
                } catch(e) {}
                return '';
            }
            function extractDuration(node) {
                var dt = node.querySelector('.duration, #duration, [class*="duration"], [class*="time"], ytmusic-thumbnail-renderer[has-duration] .badge, yt-time-display');
                if (dt && dt.textContent && dt.textContent.trim()) {
                    var t = dt.textContent.trim();
                    var m = t.match(/\\d{1,3}:\\d{2}(?::\\d{2})?/g);
                    if (m && m.length > 0) return m[m.length - 1];
                    return t;
                }
                return '';
            }
            function extractVideoId(node) {
                if (!node) return '';
                try {
                    var vid = node.getAttribute('video-id') || node.getAttribute('data-video-id') || node.getAttribute('data-id');
                    if (vid) return vid;
                    var a = node.querySelector('a[href*="v="]');
                    if (a) {
                        var m = a.getAttribute('href').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                        if (m) return m[1];
                    }
                    var tm = (node.innerHTML || '').match(/\\/vi\\/([A-Za-z0-9_-]{11})\\//);
                    if (tm) return tm[1];
                    var rli = node.querySelector('ytmusic-responsive-list-item-renderer');
                    if (rli) {
                        var rid = rli.getAttribute('data-id') || rli.getAttribute('data-video-id');
                        if (rid) return rid;
                    }
                    var ipr = node.querySelector('ytmusic-inline-playback-renderer');
                    if (ipr) {
                        var pvid = ipr.getAttribute('playback-video-id') || ipr.getAttribute('data-video-id');
                        if (pvid) return pvid;
                    }
                } catch(e) {}
                return '';
            }
            \(NowPlayingManager.queueNodesHelperJS)
            var res = [];
            try {
                var rawItems = [];
                var primaryContainer = document.querySelector('ytmusic-player-queue #contents') ||
                                       document.querySelector('#queue #contents') ||
                                       document.querySelector('ytmusic-player-queue');
                if (primaryContainer) {
                    rawItems = Array.from(primaryContainer.querySelectorAll('ytmusic-player-queue-item'));
                }
                if (!rawItems || rawItems.length === 0) {
                    rawItems = Array.from(document.querySelectorAll('ytmusic-player-queue-item'));
                }

                rawItems = mooziacQueueNodes();
                var idx = 0;
                for (var i = 0; i < rawItems.length; i++) {
                    var item = rawItems[i];
                    if (!document.body.contains(item)) continue;
                    var t = item.querySelector('.song-title, .title, [class*="title"]');
                    var a = item.querySelector('.byline, .artist, [class*="byline"]');
                    var dd = null;
                    try {
                        dd = item.data ? (item.data.playlistPanelVideoRenderer || item.data) : null;
                        if (!dd && item.__data) dd = item.__data.data ? (item.__data.data.playlistPanelVideoRenderer || item.__data.data) : item.__data;
                    } catch(e) {}
                    var titleVal = t ? t.textContent.trim() : '';
                    if (!titleVal && dd && dd.title) {
                        titleVal = (dd.title.runs && dd.title.runs.length > 0) ? dd.title.runs[0].text : (dd.title.simpleText || '');
                    }
                    if (!titleVal) continue;
                    var artistVal = a ? a.textContent.trim() : '';
                    if (!artistVal && dd) {
                        var bl = dd.longBylineText || dd.shortBylineText;
                        if (bl && bl.runs && bl.runs.length > 0) artistVal = bl.runs[0].text;
                    }
                    var sel = item.hasAttribute('selected') || item.classList.contains('selected') || item.getAttribute('play-button-state') === 'playing' || !!(dd && dd.selected);
                    res.push({ index: idx, title: titleVal, artist: artistVal, isSelected: !!sel, artworkUrl: extractThumb(item), duration: extractDuration(item), videoId: ((dd && (dd.videoId || (dd.navigationEndpoint && dd.navigationEndpoint.watchEndpoint && dd.navigationEndpoint.watchEndpoint.videoId))) || extractVideoId(item)) });
                    idx++;
                }

                if (res.length === 0) {
                    var q = document.querySelector('ytmusic-player-queue');
                    if (q) {
                        var queueObj = q.queue || q.playerQueue || (q.data && q.data.queue);
                        var raw = (queueObj && Array.isArray(queueObj.items)) ? queueObj.items : null;
                        var seenObj = {};
                        var jIdx = 0;
                        if (raw) {
                            for (var j = 0; j < raw.length; j++) {
                                var data = raw[j].playlistPanelVideoRenderer || raw[j];
                                var titleText = '';
                                if (data.title) {
                                    if (data.title.runs && data.title.runs.length > 0) titleText = data.title.runs[0].text;
                                    else if (data.title.simpleText) titleText = data.title.simpleText;
                                }
                                var artistText = '';
                                if (data.longBylineText && data.longBylineText.runs && data.longBylineText.runs.length > 0) {
                                    artistText = data.longBylineText.runs[0].text;
                                } else if (data.shortBylineText && data.shortBylineText.runs && data.shortBylineText.runs.length > 0) {
                                    artistText = data.shortBylineText.runs[0].text;
                                }
                                var artUrl = '';
                                try {
                                    if (data.thumbnail && data.thumbnail.thumbnails && data.thumbnail.thumbnails.length > 0) {
                                        artUrl = data.thumbnail.thumbnails[data.thumbnail.thumbnails.length - 1].url || '';
                                    }
                                } catch(e) {}
                                var durText = '';
                                try {
                                    if (data.lengthText) {
                                        if (data.lengthText.simpleText) durText = data.lengthText.simpleText;
                                        else if (data.lengthText.runs && data.lengthText.runs.length > 0) durText = data.lengthText.runs[0].text;
                                    }
                                    if (!durText && data.lengthSeconds) {
                                        var secs = Number(data.lengthSeconds);
                                        durText = Math.floor(secs / 60) + ':' + (secs % 60 < 10 ? '0' : '') + (secs % 60);
                                    }
                                } catch(e) {}
                                if (titleText) {
                                    res.push({ index: jIdx, title: titleText, artist: artistText, isSelected: !!data.selected, artworkUrl: artUrl, duration: durText, videoId: data.videoId || '' });
                                    jIdx++;
                                }
                            }
                        }
                    }
                }
            } catch(e) {}

            var currentTitle = '';
            var currentArtist = '';
            for (var m = 0; m < res.length; m++) {
                if (res[m].isSelected) {
                    if (!currentTitle) currentTitle = res[m].title;
                    if (!currentArtist) currentArtist = res[m].artist;
                    break;
                }
            }

            var autoplayEnabled = false;
            try {
                var autoToggle = document.querySelector('ytmusic-player-queue #automix-toggle tp-yt-paper-toggle-button') ||
                                 document.querySelector('ytmusic-player-queue tp-yt-paper-toggle-button') ||
                                 document.querySelector('#automix-toggle') ||
                                 document.querySelector('tp-yt-paper-toggle-button[aria-label*="Autoplay"]');
                if (autoToggle) {
                    autoplayEnabled = !!(autoToggle.checked || autoToggle.hasAttribute('checked') || autoToggle.getAttribute('aria-pressed') === 'true');
                }
            } catch(e) {}

            var automix = [];
            try {
                var amNodes = Array.from(document.querySelectorAll('ytmusic-automix-preview-video-renderer'));
                var amVisible = amNodes.filter(visible);
                if (amVisible.length > 0) amNodes = amVisible;
                var amIdx = 0;
                var seenAuto = {};
                for (var n = 0; n < amNodes.length; n++) {
                    var node = amNodes[n];
                    if (!document.body.contains(node)) continue;
                    var amTitle = extractText(node, ['.title', '.song-title', 'yt-formatted-string.title', '[class*="title"]']);
                    var amArtist = extractText(node, ['.byline', '.artist', 'yt-formatted-string.byline', '[class*="byline"]']);
                    if (!amTitle) continue;
                    var amKey = amTitle.toLowerCase() + '___' + amArtist.toLowerCase();
                    if (seenAuto[amKey]) continue;
                    seenAuto[amKey] = true;
                    automix.push({ index: amIdx, title: amTitle, artist: amArtist });
                    amIdx++;
                }
            } catch(e) {}

            var contextTitle = '';
            try {
                var ctxCandidates = [
                    'ytmusic-player-queue #header .metadata .title yt-formatted-string',
                    'ytmusic-player-queue #header .metadata .title',
                    'ytmusic-player-queue #header .metadata .byline',
                    'ytmusic-player-queue #header #menu .title',
                    'ytmusic-player-queue #header yt-formatted-string',
                    'ytmusic-player-queue #editorial-header yt-formatted-string'
                ];
                for (var c = 0; c < ctxCandidates.length && !contextTitle; c++) {
                    var el = document.querySelector(ctxCandidates[c]);
                    if (el && el.textContent && el.textContent.trim()) contextTitle = el.textContent.trim();
                }
            } catch(e) {}

            return {
                items: res,
                automix: automix,
                autoplayEnabled: autoplayEnabled,
                contextTitle: contextTitle,
                currentTitle: currentTitle,
                currentArtist: currentArtist
            };
        })();
```


### Snippet 4: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L406–L406)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
            }
            mainVC.webViewContainer.webView.evaluateJavaScript(js) { result, _ in
```

```javascript
mainVC.webViewContainer.webView.evaluateJavaScript(js) { result, _ in
```


### Snippet 5: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L443–L482)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func playAutomixItem(at index: Int) {
        let js = """
```

```javascript
        (function() {
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }
            try {
                var targetIdx = \(index);
                var nodes = Array.from(document.querySelectorAll('ytmusic-automix-preview-video-renderer')).filter(function(el) {
                    return document.body.contains(el);
                });
                if (nodes && nodes.length > targetIdx) {
                    var node = nodes[targetIdx];
                    var targets = [
                        node.querySelector('#thumbnail'),
                        node.querySelector('.thumbnail'),
                        node.querySelector('a'),
                        node.querySelector('button'),
                        node.querySelector('ytmusic-play-button-renderer'),
                        node
                    ];
                    for (var i = 0; i < targets.length; i++) {
                        var t = targets[i];
                        if (!t) continue;
                        try {
                            var opts = { bubbles: true, cancelable: true, view: window };
                            t.dispatchEvent(new MouseEvent('mousedown', opts));
                            t.dispatchEvent(new MouseEvent('mouseup', opts));
                            t.dispatchEvent(new MouseEvent('click', opts));
                            if (typeof t.click === 'function') t.click();
                            break;
                        } catch(e) {}
                    }
                }
            } catch(e) {}
        })();
```


### Snippet 6: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L487–L534)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func playQueueItem(at index: Int) {
        let js = """
```

```javascript
        (function() {
            \(NowPlayingManager.queueNodesHelperJS)
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }
            try {
                var targetIdx = \(index);
                function simulateClick(el) {
                    if (!el) return false;
                    var targets = [
                        el.querySelector('button'),
                        el.querySelector('tp-yt-paper-icon-button'),
                        el.querySelector('paper-icon-button'),
                        el.querySelector('ytmusic-play-button-renderer'),
                        el.querySelector('#play-button'),
                        el.querySelector('.play-button'),
                        el
                    ];
                    for (var i = 0; i < targets.length; i++) {
                        var t = targets[i];
                        if (t) {
                            try {
                                var opts = { bubbles: true, cancelable: true, view: window };
                                t.dispatchEvent(new MouseEvent('mousedown', opts));
                                t.dispatchEvent(new MouseEvent('mouseup', opts));
                                t.dispatchEvent(new MouseEvent('click', opts));
                                if (typeof t.click === 'function') t.click();
                                return true;
                            } catch(e) {}
                        }
                    }
                    return false;
                }

                var container = document.querySelector('ytmusic-player-queue #contents') || document.querySelector('#queue #contents') || document;
                var rawItems = mooziacQueueNodes();
                
                if (rawItems && rawItems.length > targetIdx) {
                    simulateClick(rawItems[targetIdx]);
                }
            } catch(e) {}
        })();
```


### Snippet 7: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L539–L566)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func removeQueueItem(at index: Int) {
        let js = """
```

```javascript
        (function() {
            \(NowPlayingManager.queueNodesHelperJS)
            try {
                var targetIdx = \(index);
                var container = document.querySelector('ytmusic-player-queue #contents') || document.querySelector('#queue #contents') || document;
                var rawItems = mooziacQueueNodes();
                
                if (rawItems && rawItems.length > targetIdx) {
                    var targetItem = rawItems[targetIdx];
                    var removeBtn = targetItem.querySelector('button[aria-label*="Remove"], .remove-button, [icon*="close"], [aria-label*="Delete"], tp-yt-paper-icon-button#button[aria-label*="Remove"]');
                    if (removeBtn) {
                        removeBtn.click();
                    } else {
                        targetItem.remove();
                        var q = document.querySelector('ytmusic-player-queue');
                        if (q) {
                            var queueObj = q.queue || q.playerQueue || q;
                            if (queueObj && Array.isArray(queueObj.items) && queueObj.items.length > targetIdx) {
                                queueObj.items.splice(targetIdx, 1);
                                if (typeof q.notifyPath === 'function') q.notifyPath('queue.items');
                            }
                        }
                    }
                }
            } catch(e) {}
        })();
```


### Snippet 8: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L583–L602)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func triggerAutoplayRadio() {
        let js = """
```

```javascript
        (function() {
            try {
                var autoToggle = document.querySelector('ytmusic-player-queue #automix-toggle tp-yt-paper-toggle-button') ||
                                 document.querySelector('ytmusic-player-queue tp-yt-paper-toggle-button') ||
                                 document.querySelector('#automix-toggle') ||
                                 document.querySelector('tp-yt-paper-toggle-button[aria-label*="Autoplay"]');
                if (autoToggle && (!autoToggle.checked && !autoToggle.hasAttribute('checked') && autoToggle.getAttribute('aria-pressed') !== 'true')) {
                    autoToggle.click();
                }
                
                var radioBtn = document.querySelector('ytmusic-player-bar .radio-button') ||
                               document.querySelector('button[aria-label*="Radio"]') ||
                               document.querySelector('button[aria-label*="Start radio"]') ||
                               document.querySelector('ytmusic-player-queue #automix-contents button') ||
                               document.querySelector('ytmusic-automix-preview-video-renderer button');
                if (radioBtn) radioBtn.click();
            } catch(e) {}
        })();
```


### Snippet 9: `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` (L607–L647)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    
    public func moveQueueItem(from fromIndex: Int, to toIndex: Int) {
        let js = """
```

```javascript
        (function() {
            \(NowPlayingManager.queueNodesHelperJS)
            try {
                var fromIdx = \(fromIndex);
                var toIdx = \(toIndex);
                if (fromIdx === toIdx || fromIdx < 0 || toIdx < 0) return;

                var container = document.querySelector('ytmusic-player-queue #contents') || document.querySelector('#queue #contents') || document;
                var items = mooziacQueueNodes();
                if (items && items.length > fromIdx && items.length > toIdx) {
                    var movedNode = items[fromIdx];
                    var targetNode = items[toIdx];
                    if (movedNode && targetNode && movedNode !== targetNode) {
                        var parent = movedNode.parentNode;
                        if (parent) {
                            if (fromIdx < toIdx) {
                                parent.insertBefore(movedNode, targetNode.nextSibling);
                            } else {
                                parent.insertBefore(movedNode, targetNode);
                            }
                        }
                    }
                }

                var q = document.querySelector('ytmusic-player-queue');
                if (q) {
                    var queueObj = q.queue || q.playerQueue || q;
                    if (queueObj && Array.isArray(queueObj.items) && queueObj.items.length > fromIdx) {
                        var movedItem = queueObj.items.splice(fromIdx, 1)[0];
                        if (movedItem) {
                            queueObj.items.splice(toIdx, 0, movedItem);
                        }
                    }
                    if (typeof q.notifyPath === 'function') {
                        q.notifyPath('queue.items');
                    }
                }
            } catch(e) {}
        })();
```


---

## QueueNodes (YTM Queue DOM Helper)
- **Source File**: `Sources/Mooziac/Core/NowPlayingManager/QueueNodes.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/Core/NowPlayingManager/QueueNodes.swift` (L8–L33)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// YouTube Music keeps the queue in the page even when its panel is not on screen
    /// (the compact player hides it), so we must not require the items to be visible.
    /// It picks the queue that is on screen if there is one, otherwise the biggest one.
    static let queueNodesHelperJS = """
```

```javascript
    function mooziacQueueNodes() {
        function vis(n) {
            return !!n && document.body.contains(n) && (n.offsetWidth > 0 || n.offsetHeight > 0 || n.offsetParent !== null);
        }
        var all = Array.from(document.querySelectorAll('ytmusic-player-queue-item'));
        var groups = [];
        all.forEach(function(n) {
            var root = n.closest('ytmusic-player-queue') || document;
            var g = null;
            for (var i = 0; i < groups.length; i++) {
                if (groups[i].root === root) { g = groups[i]; break; }
            }
            if (!g) { g = { root: root, items: [] }; groups.push(g); }
            g.items.push(n);
        });
        var best = null;
        groups.forEach(function(g) {
            g.visible = g.items.filter(vis);
            g.score = g.visible.length * 1000 + g.items.length;
            if (!best || g.score > best.score) best = g;
        });
        if (!best) return [];
        return best.visible.length ? best.visible : best.items;
    }
```


### Snippet 2: `Sources/Mooziac/Core/NowPlayingManager/QueueNodes.swift` (L39–L144)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// The video id is used to find the right row, so it still works if the list moved since it was read.
    func playQueueTarget(index: Int, videoId: String) {
        let safeID = String(videoId.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") })
        let js = """
```

```javascript
        (function() {
            window.__mooziacAutoplayPending = true;
            window.__mooziacPlaybackSuppressed = false;
            window.__mooziacBlockAutoplay = false;
            window.__mooziacAutoplayAttempts = 0;
            if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') {
                window.__mooziacAudioOutput.prepare();
            }
            \(NowPlayingManager.queueNodesHelperJS)
            try {
                var wantedId = '\(safeID)';
                var idx = \(index);
                var nodes = mooziacQueueNodes();

                function extractVid(n) {
                    if (!n) return '';
                    try {
                        var dd = n.data ? (n.data.playlistPanelVideoRenderer || n.data) : null;
                        if (!dd && n.__data) dd = n.__data.data ? (n.__data.data.playlistPanelVideoRenderer || n.__data.data) : n.__data;
                        if (dd) {
                            if (dd.videoId) return dd.videoId;
                            if (dd.navigationEndpoint && dd.navigationEndpoint.watchEndpoint && dd.navigationEndpoint.watchEndpoint.videoId) {
                                return dd.navigationEndpoint.watchEndpoint.videoId;
                            }
                        }
                        var vid = n.getAttribute('video-id') || n.getAttribute('data-video-id') || n.getAttribute('data-id');
                        if (vid) return vid;
                        var a = n.querySelector('a[href*="v="]');
                        if (a) {
                            var m = a.getAttribute('href').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                            if (m) return m[1];
                        }
                        var tm = (n.innerHTML || '').match(/\\/vi\\/([A-Za-z0-9_-]{11})\\//);
                        if (tm) return tm[1];
                    } catch(e) {}
                    return '';
                }

                function simulateClick(el) {
                    if (!el) return false;
                    var targets = [
                        el.querySelector('ytmusic-play-button-renderer #button'),
                        el.querySelector('ytmusic-play-button-renderer button'),
                        el.querySelector('ytmusic-play-button-renderer'),
                        el.querySelector('#play-button'),
                        el.querySelector('.play-button'),
                        el.querySelector('button'),
                        el.querySelector('tp-yt-paper-icon-button'),
                        el.querySelector('paper-icon-button'),
                        el.querySelector('.song-title'),
                        el.querySelector('.title'),
                        el.querySelector('a'),
                        el
                    ];
                    var clicked = false;
                    for (var i = 0; i < targets.length; i++) {
                        var t = targets[i];
                        if (t) {
                            try {
                                var opts = { bubbles: true, cancelable: true, composed: true, view: window };
                                t.dispatchEvent(new MouseEvent('mousedown', opts));
                                t.dispatchEvent(new MouseEvent('mouseup', opts));
                                t.dispatchEvent(new MouseEvent('click', opts));
                                if (typeof t.click === 'function') t.click();
                                clicked = true;
                            } catch(e) {}
                        }
                    }
                    if (typeof el.click === 'function') {
                        try { el.click(); clicked = true; } catch(e) {}
                    }
                    return clicked;
                }

                var target = null;
                if (wantedId) {
                    if (idx >= 0 && idx < nodes.length && extractVid(nodes[idx]) === wantedId) {
                        target = nodes[idx];
                    } else {
                        for (var i = 0; i < nodes.length; i++) {
                            if (extractVid(nodes[i]) === wantedId) { target = nodes[i]; break; }
                        }
                    }
                }
                if (!target && idx >= 0 && idx < nodes.length) target = nodes[idx];

                if (target) {
                    simulateClick(target);
                    return 'clicked';
                }

                if (wantedId) {
                    var app = document.querySelector('ytmusic-app');
                    if (app && typeof app.resolveCommand === 'function') {
                        app.resolveCommand({ watchEndpoint: { videoId: wantedId } });
                        return 'resolveCommand';
                    }
                }

                return 'no-target';
            } catch (e) {
                return 'error';
            }
        })();
```


---

## MainViewController (Search Autoplay)
- **Source File**: `Sources/Mooziac/Core/MainViewController.swift`
- **Swift Handler**: `None (one-way DOM click)`


### Snippet 1: `Sources/Mooziac/Core/MainViewController.swift` (L379–L379)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
for delay in [1.2, 2.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.webViewContainer.webView.evaluateJavaScript(Self.safeSearchAutoPlayJS, completionHandler: nil)
```

```javascript
self?.webViewContainer.webView.evaluateJavaScript(Self.safeSearchAutoPlayJS, completionHandler: nil)
```


### Snippet 2: `Sources/Mooziac/Core/MainViewController.swift` (L384–L508)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    }

    public static let safeSearchAutoPlayJS = """
```

```javascript
    (function() {
        var href = window.location.href;
        if (href.indexOf('music.youtube.com') === -1 || href.indexOf('search?q=') === -1) {
            return;
        }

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

        function ensurePlaying() {
            try {
                var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (player && typeof player.playVideo === 'function') {
                    var state = typeof player.getPlayerState === 'function' ? player.getPlayerState() : -1;
                    if (state !== 1 && state !== 3) {
                        player.playVideo();
                    }
                }
            } catch(e) {}

            try {
                var video = document.querySelector('video');
                if (video && video.paused && !video.ended && video.readyState >= 1) {
                    video.play().catch(function(){});
                }
            } catch(e) {}

            try {
                var playBtn = document.querySelector('ytmusic-player-bar #play-pause-button[aria-label="Play"]') ||
                              document.querySelector('#play-pause-button[title="Play"]');
                if (playBtn) {
                    triggerClick(playBtn);
                }
            } catch(e) {}
        }

        var clickedTrack = false;

        function findAndPlayTopTrack() {
            if (window.location.href.indexOf('search?q=') === -1) return false;

            var searchContainer = document.querySelector('ytmusic-tab-renderer[page-type="MUSIC_PAGE_TYPE_SEARCH"]') ||
                                  document.querySelector('ytmusic-section-list-renderer') ||
                                  document.querySelector('ytmusic-search-page');
            if (!searchContainer) return false;

            if (!clickedTrack) {
                // Priority 1: Top Result Card ONLY if it is a Song or Video (not artist radio/shuffle)
                var topCard = searchContainer.querySelector('ytmusic-card-shelf-renderer');
                if (topCard) {
                    var subEl = topCard.querySelector('.subtitle') || topCard.querySelector('#subtitle');
                    var subText = subEl ? (subEl.textContent || '') : '';
                    var isArtist = subText.toLowerCase().indexOf('artist') !== -1;
                    var isPodcast = subText.toLowerCase().indexOf('episode') !== -1 || subText.toLowerCase().indexOf('podcast') !== -1;

                    if (!isArtist && !isPodcast) {
                        var topCardBtn = topCard.querySelector('ytmusic-play-button-renderer #button') ||
                                         topCard.querySelector('ytmusic-play-button-renderer') ||
                                         topCard.querySelector('#play-button');
                        if (topCardBtn && triggerClick(topCardBtn)) {
                            clickedTrack = true;
                            setTimeout(ensurePlaying, 350);
                            return true;
                        }
                    }

                    // For artist cards, check if the card contains individual top songs
                    var cardSong = topCard.querySelector('ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer #button') ||
                                   topCard.querySelector('ytmusic-responsive-list-item-renderer a.yt-simple-endpoint');
                    if (cardSong && triggerClick(cardSong)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                }

                // Priority 2: First Song in Songs shelf
                var songRows = searchContainer.querySelectorAll('ytmusic-responsive-list-item-renderer');
                for (var i = 0; i < songRows.length; i++) {
                    var row = songRows[i];
                    var btn = row.querySelector('ytmusic-play-button-renderer #button') ||
                              row.querySelector('ytmusic-play-button-renderer') ||
                              row.querySelector('.play-button') ||
                              row.querySelector('#play-button');
                    if (btn && triggerClick(btn)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                    var link = row.querySelector('a.yt-simple-endpoint') || row.querySelector('.title a');
                    if (link && triggerClick(link)) {
                        clickedTrack = true;
                        setTimeout(ensurePlaying, 350);
                        return true;
                    }
                }
            } else {
                ensurePlaying();
            }

            return false;
        }

        var attempts = 0;
        var timer = setInterval(function() {
            attempts++;
            if (findAndPlayTopTrack() || attempts > 25) {
                clearInterval(timer);
            }
        }, 250);
    })();
```


---

## StatusItemManager (YouTube Mode Suspend/Resume)
- **Source File**: `Sources/Mooziac/Core/StatusItemManager/StatusItemManager.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/Core/StatusItemManager/StatusItemManager.swift` (L544–L550)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

        // Suppress audio output in WebKit to trigger App Nap
        mainViewController.webViewContainer.webView.evaluateJavaScript("""
```

```javascript
            window.__mooziacPlaybackSuppressed = true;
            (function() {
                var v = document.querySelector('video');
                if (v) v.pause();
            })();
```


### Snippet 2: `Sources/Mooziac/Core/StatusItemManager/StatusItemManager.swift` (L573–L573)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Un-suppress playback flags and ensure play/pause button reflects paused state
        mainViewController.webViewContainer.webView.evaluateJavaScript("window.__mooziacPlaybackSuppressed = false; window.__mooziacBlockAutoplay = false;", completionHandler: nil)
```

```javascript
mainViewController.webViewContainer.webView.evaluateJavaScript("window.__mooziacPlaybackSuppressed = false; window.__mooziacBlockAutoplay = false;", completionHandler: nil)
```


---

## AppVolumeManager (Web Volume Ramp)
- **Source File**: `Sources/Mooziac/Audio/AppVolumeManager.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/Audio/AppVolumeManager.swift` (L181–L212)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
private func applyWebVolume(_ effectiveVol: Float, smooth: Bool) {
        if smooth {
            let js = """
```

```javascript
            (function() {
                var v = document.querySelector('video');
                if (!v) return;
                var startVol = v.volume;
                var targetVol = \(effectiveVol);
                if (Math.abs(startVol - targetVol) < 0.01) {
                    v.volume = targetVol;
                    return;
                }
                var startTime = performance.now();
                var duration = 250;
                function ramp(now) {
                    var elapsed = now - startTime;
                    var progress = Math.min(1.0, elapsed / duration);
                    var ease = 0.5 - 0.5 * Math.cos(Math.PI * progress);
                    v.volume = Math.max(0.0, Math.min(1.0, startVol + (targetVol - startVol) * ease));
                    if (progress < 1.0) {
                        requestAnimationFrame(ramp);
                    } else {
                        v.volume = targetVol;
                        try {
                            var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                            if (p && typeof p.setVolume === 'function') {
                                p.setVolume(Math.round(targetVol * 100));
                            }
                        } catch(e) {}
                    }
                }
                requestAnimationFrame(ramp);
            })();
```


### Snippet 2: `Sources/Mooziac/Audio/AppVolumeManager.swift` (L215–L226)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
"""
            NowPlayingManager.shared.evaluateJS(js)
        } else {
            let js = """
```

```javascript
            (function() {
                var v = document.querySelector('video');
                if (v) { v.volume = \(effectiveVol); }
                try {
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.setVolume === 'function') {
                        p.setVolume(\(Int(round(effectiveVol * 100))));
                    }
                } catch(e) {}
            })();
```


---

## NativeAudioPlayer (Pause WebKit on Offline Switch)
- **Source File**: `Sources/Mooziac/Audio/NativeAudioPlayer.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/Audio/NativeAudioPlayer.swift` (L265–L274)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Ensure WebKit online playback is paused when transitioning to offline audio
        if NowPlayingManager.shared.engineMode == .online {
            NowPlayingManager.shared.engineMode = .offline
            NowPlayingManager.shared.evaluateJS("""
```

```javascript
            (function() {
                try {
                    var v = document.querySelector('video');
                    if (v) { v.pause(); }
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); }
                } catch(e) {}
            })();
```


### Snippet 2: `Sources/Mooziac/Audio/NativeAudioPlayer.swift` (L325–L334)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if NowPlayingManager.shared.engineMode == .online {
            NowPlayingManager.shared.engineMode = .offline
            NowPlayingManager.shared.evaluateJS("""
```

```javascript
            (function() {
                try {
                    var v = document.querySelector('video');
                    if (v) { v.pause(); }
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); }
                } catch(e) {}
            })();
```


### Snippet 3: `Sources/Mooziac/Audio/NativeAudioPlayer.swift` (L406–L415)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
        }
        NowPlayingManager.shared.engineMode = .offline
        NowPlayingManager.shared.evaluateJS("""
```

```javascript
        (function() {
            try {
                var v = document.querySelector('video');
                if (v) { v.pause(); }
                var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.pauseVideo === 'function') { p.pauseVideo(); }
            } catch(e) {}
        })();
```


---

## LikedSongsManager (YTM Auth & Like Sync)
- **Source File**: `Sources/Mooziac/Managers/LikedSongsManager.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/Managers/LikedSongsManager.swift` (L40–L50)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    public func probeSignInFromDOM() {
        let js = """
```

```javascript
        (function() {
            try {
                var el = document.querySelector('ytmusic-pivot-bar-renderer yt-avatar') ||
                         document.querySelector('ytmusic-account-chip-renderer') ||
                         document.querySelector('#avatar-btn') ||
                         document.querySelector('ytmusic-pivot-bar-renderer [class*="avatar"]');
                return !!el;
            } catch(e) { return false; }
        })();
```


### Snippet 2: `Sources/Mooziac/Managers/LikedSongsManager.swift` (L183–L219)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    public func clickLikeButton() {
        let js = """
```

```javascript
        (function() {
            var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
            if (!playerBar) return false;
            var likeRenderer = playerBar.querySelector('ytmusic-like-button-renderer') || playerBar.querySelector('#like-button-renderer');
            if (!likeRenderer) return false;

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
                return true;
            }
            return false;
        })();
```


### Snippet 3: `Sources/Mooziac/Managers/LikedSongsManager.swift` (L224–L250)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    public func readLikeState(completion: @escaping (Bool) -> Void) {
        let js = """
```

```javascript
        (function() {
            var playerBar = document.querySelector('ytmusic-player-bar') || document.querySelector('#player-bar');
            var likeRenderer = playerBar ? (playerBar.querySelector('ytmusic-like-button-renderer') || playerBar.querySelector('#like-button-renderer')) : null;
            if (!likeRenderer) return false;
            var status = (likeRenderer.getAttribute('like-status') || '').toUpperCase();
            if (status === 'LIKE') return true;
            if (status === 'DISLIKE' || status === 'INDIFFERENT') return false;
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
                return ariaPressed || label.includes('undo like') || label.includes('remove from your liked') || label.includes('remove from liked');
            }
            return false;
        })();
```


---

## YTMClient (In-Page InnerTube Fetch)
- **Source File**: `Sources/Mooziac/Managers/YTMClient.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/Managers/YTMClient.swift` (L224–L260)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
            }

            let js = """
```

```javascript
            try {
                if (!window.ytcfg || typeof window.ytcfg.get !== 'function' || !window.ytcfg.get('LOGGED_IN')) {
                    return JSON.stringify({ __mooziacFallback: true });
                }
                const apiKey = window.ytcfg.get('INNERTUBE_API_KEY') || fallbackApiKey;
                const ctx = window.ytcfg.get('INNERTUBE_CONTEXT');
                if (!apiKey || !ctx) {
                    return JSON.stringify({ __mooziacFallback: true });
                }
                const body = Object.assign({}, JSON.parse(payloadJSON), { context: ctx });
                const headers = {
                    'Content-Type': 'application/json',
                    'X-Origin': 'https://music.youtube.com'
                };
                if (authHeader) { headers['Authorization'] = authHeader; }
                const sessionIdx = window.ytcfg.get('SESSION_INDEX');
                headers['X-Goog-AuthUser'] = (sessionIdx !== undefined && sessionIdx !== null) ? String(sessionIdx) : '0';
                const pageId = window.ytcfg.get('DELEGATED_SESSION_ID');
                if (pageId) { headers['X-Goog-PageId'] = String(pageId); }
                const idToken = window.ytcfg.get('ID_TOKEN');
                if (idToken) { headers['X-Youtube-Identity-Token'] = String(idToken); }
                const visitor = window.ytcfg.get('VISITOR_DATA');
                if (visitor) { headers['X-Goog-Visitor-Id'] = String(visitor); }

                const resp = await fetch('/youtubei/v1/' + endpoint + '?alt=json&key=' + encodeURIComponent(apiKey), {
                    method: 'POST',
                    credentials: 'include',
                    headers: headers,
                    body: JSON.stringify(body)
                });
                const text = await resp.text();
                return JSON.stringify({ status: resp.status, text: text });
            } catch (err) {
                return JSON.stringify({ __mooziacFallback: true, error: String(err) });
            }
```


---

## YouTubeWebView (Codec Optimizer & Fullscreen Shield)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeWebView.swift`
- **Swift Handler**: `YouTubePlayerBridge (youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeWebView.swift` (L17–L40)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// intercept MediaSource.isTypeSupported to report false for AV1 (av01), ensuring YouTube
    // serves 100% hardware-accelerated VP9 (and H.264) streams via Apple VideoToolbox.
    public static let codecOptimizerScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            try {
                if (window.MediaSource && typeof window.MediaSource.isTypeSupported === 'function') {
                    var origIsTypeSupported = window.MediaSource.isTypeSupported.bind(window.MediaSource);
                    window.MediaSource.isTypeSupported = function(mimeType) {
                        if (typeof mimeType === 'string' && (mimeType.indexOf('av01') !== -1 || mimeType.indexOf('av1') !== -1)) {
                            return false;
                        }
                        return origIsTypeSupported(mimeType);
                    };
                }
                if (window.HTMLMediaElement && window.HTMLMediaElement.prototype.canPlayType) {
                    var origCanPlay = window.HTMLMediaElement.prototype.canPlayType;
                    window.HTMLMediaElement.prototype.canPlayType = function(type) {
                        if (typeof type === 'string' && (type.indexOf('av01') !== -1 || type.indexOf('av1') !== -1)) {
                            return '';
                        }
                        return origCanPlay.apply(this, arguments);
                    };
                }
            } catch(e) {}
        })();
```


### Snippet 2: `Sources/Mooziac/YouTube/Web/YouTubeWebView.swift` (L47–L54)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Fullscreen shield: ensures native Fullscreen API readiness without overriding page visibility
    public static let fullscreenShieldScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            try {
                Object.defineProperty(Document.prototype, 'fullscreenEnabled', { get: function() { return true; }, configurable: true });
                Object.defineProperty(Document.prototype, 'webkitFullscreenEnabled', { get: function() { return true; }, configurable: true });
            } catch(e) {}
        })();
```


### Snippet 3: `Sources/Mooziac/YouTube/Web/YouTubeWebView.swift` (L79–L86)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
installTelemetryBlocker(into: ucc)
    }

    private static let telemetryRulesJSON = """
```

```javascript
    [
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/youtubei/v1/log_event"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/api/stats/qoe"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/csi_204"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/generate_204"},"action":{"type":"block"}}
    ]
```


---

## YouTubePlayerBridge (YouTube State & Fullscreen Bridge)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubePlayerBridge.swift`
- **Swift Handler**: `YouTubePlayerBridge (youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubePlayerBridge.swift` (L16–L680)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `youtubeBridge`

- **Context**:
```swift
/// The observer script injected into YouTube pages
    public static let observerScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacObserverInjected) return;
            window.__mooziacObserverInjected = true;

            function isEditable(el) {
                if (!el) return false;
                if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT' || el.isContentEditable === true) return true;
                if (el.closest && el.closest('input, textarea, select, [contenteditable="true"]')) return true;
                if (el.shadowRoot && el.shadowRoot.activeElement) {
                    return isEditable(el.shadowRoot.activeElement);
                }
                return false;
            }

            function postBridge(msg) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                        window.webkit.messageHandlers.youtubeBridge.postMessage(msg);
                    }
                } catch(e) {}
            }

            // Capture unhandled page errors for logging
            window.addEventListener('error', function(e) {
                if (e.target && e.target.tagName === 'VIDEO') {
                    var video = e.target;
                    var err = video.error;
                    postBridge({
                        event: 'videoMediaError',
                        code: err ? err.code : 0,
                        message: err ? err.message : 'Unknown video element error'
                    });
                } else if (e.message) {
                    postBridge({
                        event: 'consoleError',
                        message: e.message
                    });
                }
            }, true);

            var hookAttempts = 0;
            var hookTimer = setInterval(function() {
                var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.addEventListener === 'function' && !p.__mooziacErrorHooked) {
                    p.__mooziacErrorHooked = true;
                    p.addEventListener('onError', function(code) {
                        postBridge({
                            event: 'youtubePlayerError',
                            code: code
                        });
                    });
                    clearInterval(hookTimer);
                }
                hookAttempts++;
                if (hookAttempts > 30) clearInterval(hookTimer);
            }, 1000);

            var isComposing = false;
            document.addEventListener('compositionstart', function() {
                isComposing = true;
                postBridge({ event: 'focusChanged', isEditable: true });
            }, true);

            document.addEventListener('compositionend', function() {
                isComposing = false;
                postBridge({ event: 'focusChanged', isEditable: isEditable(document.activeElement) });
            }, true);

            document.addEventListener('focusin', function(e) {
                if (isEditable(e.target)) {
                    postBridge({ event: 'focusChanged', isEditable: true });
                }
            }, true);

            document.addEventListener('focusout', function(e) {
                if (isComposing) return;
                setTimeout(function() {
                    if (isComposing) return;
                    postBridge({ event: 'focusChanged', isEditable: isEditable(document.activeElement) });
                }, 50);
            }, true);

            document.addEventListener('click', function(e) {
                var targetIsEditable = isEditable(e.target);
                if (!targetIsEditable) {
                    var active = document.activeElement;
                    if (active && isEditable(active) && active !== e.target) {
                        try { active.blur(); } catch(err) {}
                    }
                }
                setTimeout(function() {
                    postBridge({ event: 'focusChanged', isEditable: isEditable(document.activeElement) });
                }, 30);
            }, true);

            document.addEventListener('keydown', function(e) {
                if (e.key === 'Escape' || e.keyCode === 27) {
                    var active = document.activeElement;
                    if (active && isEditable(active)) {
                        try { active.blur(); } catch(err) {}
                        postBridge({ event: 'focusChanged', isEditable: false });
                    }
                }
            }, true);

            window.addEventListener('yt-navigate-finish', function() {
                postBridge({ event: 'focusChanged', isEditable: false });
            });

            function getPlayer() {
                return document.getElementById('movie_player') || document.querySelector('.html5-video-player');
            }

            var lastReportTime = 0;
            var lastState = {};
            window.__mooziacTargetSpeed = window.__mooziacTargetSpeed || 1.0;

            function pollPlayerState() {
                var player = getPlayer();
                var video = document.querySelector('video');
                if (!video) return;

                var isPlaying = !video.paused && !video.ended && video.readyState >= 2;
                var currentTime = video.currentTime || 0;
                var duration = video.duration || 0;
                var volume = video.volume;
                var isMuted = video.muted;
                var playbackRate = video.playbackRate || 1.0;
                if (player && typeof player.getPlaybackRate === 'function') {
                    try { playbackRate = player.getPlaybackRate(); } catch(e) {}
                }

                // If user selected a custom target speed, keep it synced if YouTube desynced
                var isAd = false;
                if (player && player.classList) {
                    if (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')) {
                        isAd = true;
                    }
                }

                if (!isAd && window.__mooziacTargetSpeed && Math.abs(playbackRate - window.__mooziacTargetSpeed) > 0.02) {
                    if (player && typeof player.setPlaybackRate === 'function') {
                        try { player.setPlaybackRate(window.__mooziacTargetSpeed); } catch(e) {}
                    }
                }

                var title = "";
                var channel = "";
                var videoId = "";
                if (player && typeof player.getVideoData === 'function') {
                    try {
                        var vdata = player.getVideoData();
                        if (vdata) {
                            title = vdata.title || "";
                            channel = vdata.author || "";
                            videoId = vdata.video_id || "";
                            if (vdata.isAd) isAd = true;
                        }
                    } catch(e) {}
                }

                if (!title && window.location.pathname.indexOf('/watch') === 0) {
                    var titleEl = document.querySelector('h1.ytd-watch-metadata yt-formatted-string') ||
                                  document.querySelector('h1.title yt-formatted-string') ||
                                  document.querySelector('#title h1');
                    if (titleEl) title = (titleEl.textContent || "").trim();
                }

                var quality = "auto";
                var availableQualities = [];
                if (player) {
                    try {
                        if (typeof player.getPlaybackQuality === 'function') {
                            quality = player.getPlaybackQuality();
                        }
                        if (typeof player.getAvailableQualityLevels === 'function') {
                            availableQualities = player.getAvailableQualityLevels();
                        }
                    } catch(e) {}
                }

                var isPiP = document.pictureInPictureElement !== null || video.webkitPresentationMode === 'picture-in-picture';
                var isFullscreen = document.fullscreenElement !== null || (player && player.classList.contains('ytp-fullscreen'));

                var ccBtn = document.querySelector('.ytp-subtitles-button');
                var isCaptionsAvailable = !!(ccBtn && ccBtn.offsetParent !== null && ccBtn.getAttribute('aria-hidden') !== 'true');
                var isCaptionsActive = false;
                if (ccBtn) {
                    isCaptionsActive = (ccBtn.getAttribute('aria-pressed') === 'true');
                }
                if (player && typeof player.isSubtitlesOn === 'function') {
                    try { isCaptionsActive = isCaptionsActive || player.isSubtitlesOn(); } catch(e) {}
                }

                if (!isCaptionsActive) {
                    // Captions turned off
                }

                var now = Date.now();
                var timeDelta = Math.abs(currentTime - (lastState.currentTime || 0));
                var stateChanged = (isPlaying !== lastState.isPlaying) ||
                                   (isAd !== lastState.isAd) ||
                                   (title !== lastState.title) ||
                                   (quality !== lastState.quality) ||
                                   (isMuted !== lastState.isMuted) ||
                                   (isPiP !== lastState.isPiP) ||
                                   (isCaptionsActive !== lastState.isCaptionsActive) ||
                                   (isCaptionsAvailable !== lastState.isCaptionsAvailable) ||
                                   (timeDelta >= 0.5) ||
                                   (now - lastReportTime > 1000);

                if (stateChanged) {
                    lastReportTime = now;
                    lastState = {
                        isPlaying: isPlaying,
                        currentTime: currentTime,
                        duration: duration,
                        title: title,
                        channel: channel,
                        videoId: videoId,
                        quality: quality,
                        availableQualities: availableQualities,
                        isAd: isAd,
                        volume: volume,
                        isMuted: isMuted,
                        playbackRate: playbackRate,
                        isPiP: isPiP,
                        isFullscreen: isFullscreen,
                        isCaptionsActive: isCaptionsActive,
                        isCaptionsAvailable: isCaptionsAvailable
                    };

                    postBridge({
                        event: 'playbackState',
                        isPlaying: isPlaying,
                        currentTime: currentTime,
                        duration: duration,
                        title: title,
                        channel: channel,
                        videoId: videoId,
                        quality: quality,
                        availableQualities: availableQualities,
                        isAd: isAd,
                        volume: volume,
                        isMuted: isMuted,
                        playbackRate: playbackRate,
                        isPiP: isPiP,
                        isFullscreen: isFullscreen,
                        isCaptionsActive: isCaptionsActive,
                        isCaptionsAvailable: isCaptionsAvailable
                    });
                }
            }

            // Event-driven state reporting. No 250ms timer: media events fire only when something
            // happens (timeupdate ~4x/s while playing, nothing while paused or idle).
            var lastPollRun = 0;
            function throttledPoll() {
                var now = Date.now();
                if (now - lastPollRun < 200) return;
                lastPollRun = now;
                pollPlayerState();
            }
            ['play','playing','pause','timeupdate','ratechange','volumechange','ended','loadedmetadata','seeked','durationchange'].forEach(function(evt) {
                document.addEventListener(evt, throttledPoll, true);
            });
            document.addEventListener('fullscreenchange', throttledPoll, true);
            function handlePiPEvent(e) {
                throttledPoll();
                var v = (e && e.target && e.target.tagName === 'VIDEO')
                    ? e.target
                    : (document.querySelector('#movie_player video') || document.querySelector('video'));
                var inPiP = document.pictureInPictureElement !== null || (v && v.webkitPresentationMode === 'picture-in-picture');
                if (e && (e.type === 'leavepictureinpicture' || (e.type === 'webkitpresentationmodechanged' && !inPiP))) {
                    postBridge({ event: 'pipDidExit' });
                }
            }
            document.addEventListener('enterpictureinpicture', handlePiPEvent, true);
            document.addEventListener('leavepictureinpicture', handlePiPEvent, true);
            document.addEventListener('webkitpresentationmodechanged', handlePiPEvent, true);
            window.addEventListener('yt-navigate-finish', function() {
                setTimeout(throttledPoll, 300);
            });
            // Clear any stale loop flag carried over on the reused <video> element when a new watch video loads
            var lastLoopClearedVideoId = '';
            function clearStaleLoopForNewVideo() {
                if (window.location.pathname.indexOf('/watch') !== 0) return;
                var vid = '';
                try {
                    vid = new URLSearchParams(window.location.search).get('v') || '';
                } catch(e) {}
                if (!vid || vid === lastLoopClearedVideoId) return;
                lastLoopClearedVideoId = vid;
                var v = document.querySelector('#movie_player video') || document.querySelector('video');
                if (v && v.loop) v.loop = false;
                var p = getPlayer();
                if (p && typeof p.setLoop === 'function') {
                    try { p.setLoop(false); } catch(e) {}
                }
            }
            window.addEventListener('yt-navigate-finish', clearStaleLoopForNewVideo);
            document.addEventListener('loadedmetadata', clearStaleLoopForNewVideo, true);
            // Slow safety net for things that change without a media event (title, quality list, ad state)
            setInterval(pollPlayerState, 2000);

            // Background playback guard: if the main player is playing but is NOT visible
            // (hidden watch page, no miniplayer), it is audio leaking in the background.
            // Pause it so it can never keep playing invisibly.
            var invisibleSince = 0;
            function backgroundGuard() {
                // If on watch page, the video is intentionally in view; zero layout queries needed
                if (window.location.pathname.indexOf('/watch') === 0 || document.fullscreenElement) {
                    invisibleSince = 0;
                    return;
                }
                // If popped-out miniplayer is active, user is watching while browsing
                var mini = document.querySelector('ytd-miniplayer[active]');
                if (mini) {
                    invisibleSince = 0;
                    return;
                }

                var player = document.getElementById('movie_player');
                if (!player) { invisibleSince = 0; return; }
                var video = player.querySelector('video');
                if (!video || video.paused || video.ended) { invisibleSince = 0; return; }
                if (document.pictureInPictureElement !== null || video.webkitPresentationMode === 'picture-in-picture') {
                    invisibleSince = 0;
                    return;
                }

                // Check visibility without forcing getClientRects layout reflow
                var visible = player.offsetWidth > 1 && player.offsetHeight > 1;
                if (visible) { invisibleSince = 0; return; }

                var now = Date.now();
                if (!invisibleSince) { invisibleSince = now; return; }
                if (now - invisibleSince > 900) {
                    invisibleSince = 0;
                    window.__mooziacUserPaused = true;
                    try { video.pause(); } catch(e) {}
                    if (typeof player.pauseVideo === 'function') { try { player.pauseVideo(); } catch(e) {} }
                }
            }
            // Event-driven guard: it can only matter while something is playing, and a playing video
            // fires timeupdate, so no timer is needed. Throttled to once per second (it reads layout).
            var lastGuardRun = 0;
            function throttledGuard() {
                var now = Date.now();
                if (now - lastGuardRun < 1000) return;
                lastGuardRun = now;
                backgroundGuard();
            }
            document.addEventListener('timeupdate', throttledGuard, true);
            document.addEventListener('playing', throttledGuard, true);
            window.addEventListener('yt-navigate-finish', function() { setTimeout(throttledGuard, 1500); });
            window.addEventListener('popstate', function() { setTimeout(throttledGuard, 1500); });
            window.addEventListener('yt-navigate-finish', function() { invisibleSince = 0; });
            // Starting a new navigation (new video chosen) clears any earlier manual pause
            window.addEventListener('yt-navigate-start', function() { window.__mooziacUserPaused = false; });

            // HTML5 Fullscreen API polyfill: bridges YouTube's player fullscreen triggers directly to native macOS window fullscreen
            try {
                Object.defineProperty(document, 'fullscreenEnabled', {
                    get: function() { return true; },
                    configurable: true
                });
                Object.defineProperty(document, 'webkitFullscreenEnabled', {
                    get: function() { return true; },
                    configurable: true
                });
                Object.defineProperty(document, 'fullscreenElement', {
                    get: function() {
                        return window.__mooziacIsFullscreen ? (document.getElementById('movie_player') || document.querySelector('video') || document.body) : null;
                    },
                    configurable: true
                });
                Object.defineProperty(document, 'webkitFullscreenElement', {
                    get: function() {
                        return window.__mooziacIsFullscreen ? (document.getElementById('movie_player') || document.querySelector('video') || document.body) : null;
                    },
                    configurable: true
                });
                Object.defineProperty(document, 'webkitCurrentFullScreenElement', {
                    get: function() {
                        return window.__mooziacIsFullscreen ? (document.getElementById('movie_player') || document.querySelector('video') || document.body) : null;
                    },
                    configurable: true
                });
                Object.defineProperty(document, 'webkitIsFullScreen', {
                    get: function() {
                        return !!window.__mooziacIsFullscreen;
                    },
                    configurable: true
                });
                Object.defineProperty(document, 'fullscreen', {
                    get: function() {
                        return !!window.__mooziacIsFullscreen;
                    },
                    configurable: true
                });
            } catch(e) {}

            Element.prototype.requestFullscreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: true });
                return Promise.resolve();
            };
            Element.prototype.webkitRequestFullscreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: true });
                return Promise.resolve();
            };
            Element.prototype.webkitRequestFullScreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: true });
                return Promise.resolve();
            };
            document.exitFullscreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: false });
                return Promise.resolve();
            };
            document.webkitExitFullscreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: false });
                return Promise.resolve();
            };
            document.webkitCancelFullScreen = function() {
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: false });
                return Promise.resolve();
            };

            // Catch native player fullscreen button clicks directly
            document.addEventListener('click', function(e) {
                var btn = e.target && e.target.closest && e.target.closest('.ytp-fullscreen-button');
                if (btn) {
                    var player = getPlayer();
                    var isFs = (player && player.classList && player.classList.contains('ytp-fullscreen')) || !!window.__mooziacIsFullscreen;
                    postBridge({ event: 'toggleFullscreen', wantsFullscreen: !isFs });
                }
            }, true);

            // Catch double-click on player to toggle between window and fullscreen (matching Safari/Chrome)
            document.addEventListener('dblclick', function(e) {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (!player || !player.contains(e.target)) return;

                // Never toggle fullscreen when double-clicking interactive control overlays (seekbar, volume, settings, etc.)
                if (e.target.closest && e.target.closest('.ytp-chrome-bottom, .ytp-progress-bar-container, .ytp-settings-menu, .ytp-contextmenu, .ytp-popup, button, input, textarea, a')) {
                    return;
                }

                e.preventDefault();
                e.stopPropagation();
                var isFs = (player && player.classList && player.classList.contains('ytp-fullscreen')) || !!window.__mooziacIsFullscreen;
                postBridge({ event: 'toggleFullscreen', wantsFullscreen: !isFs });
            }, true);

            // Listen for mouse moving near top edge to reveal Mooziac header bar in fullscreen (capture phase on window)
            var isTopHovered = false;
            window.addEventListener('mousemove', function(e) {
                if (e.clientY <= 18) {
                    if (!isTopHovered) {
                        isTopHovered = true;
                        postBridge({ event: 'mouseTouchTopEdge' });
                    }
                } else if (e.clientY > 60) {
                    if (isTopHovered) {
                        isTopHovered = false;
                        postBridge({ event: 'mouseLeaveTopEdge' });
                    }
                }
            }, true);

            window.__mooziacSetFullscreenState = function(isFullscreen) {
                window.__mooziacIsFullscreen = !!isFullscreen;
                var html = document.documentElement;
                var body = document.body;
                var player = getPlayer();

                if (isFullscreen) {
                    if (html) html.classList.add('mooziac-fullscreen');
                    if (body) body.classList.add('mooziac-fullscreen');
                    if (player) player.classList.add('ytp-fullscreen');
                } else {
                    if (html) html.classList.remove('mooziac-fullscreen');
                    if (body) body.classList.remove('mooziac-fullscreen');
                    if (player) player.classList.remove('ytp-fullscreen');
                }

                try {
                    var evt = new Event('fullscreenchange', { bubbles: true, cancelable: false });
                    document.dispatchEvent(evt);
                    var wevt = new Event('webkitfullscreenchange', { bubbles: true, cancelable: false });
                    document.dispatchEvent(wevt);
                } catch(e) {}

                window.dispatchEvent(new Event('resize'));
            };

            // Public controller API callable from Swift
            window.__mooziacPlayer = {
                play: function() {
                    window.__mooziacUserPaused = false;
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    var p = getPlayer();
                    if (v) { try { v.play(); } catch(e) {} }
                    if (p && typeof p.playVideo === 'function') { try { p.playVideo(); } catch(e) {} }
                },
                pause: function() {
                    window.__mooziacUserPaused = true;
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    var p = getPlayer();
                    if (v) { try { v.pause(); } catch(e) {} }
                    if (p && typeof p.pauseVideo === 'function') { try { p.pauseVideo(); } catch(e) {} }
                },
                // The ONE place that toggles playback. Every path (Space key, K key, menu,
                // media keys, trackpad gesture) ends up here, and a global debounce makes
                // sure two near-simultaneous triggers can never cancel each other out.
                togglePlayPause: function() {
                    var now = Date.now();
                    if (window.__mooziacLastToggle && now - window.__mooziacLastToggle < 150) return;
                    window.__mooziacLastToggle = now;

                    var video = document.querySelector('#movie_player video') || document.querySelector('video');
                    var p = getPlayer();
                    if (!video && !p) return;

                    var isPaused = video ? video.paused : false;
                    if (p && typeof p.getPlayerState === 'function') {
                        try {
                            var st = p.getPlayerState();
                            isPaused = (st !== 1 && st !== 3);
                        } catch(e) {}
                    }

                    if (isPaused) {
                        window.__mooziacUserPaused = false;
                        if (video) { try { video.play(); } catch(e) {} }
                        if (p && typeof p.playVideo === 'function') { try { p.playVideo(); } catch(e) {} }
                    } else {
                        window.__mooziacUserPaused = true;
                        if (video) { try { video.pause(); } catch(e) {} }
                        if (p && typeof p.pauseVideo === 'function') { try { p.pauseVideo(); } catch(e) {} }
                    }
                },
                seekTo: function(sec) {
                    var p = getPlayer();
                    if (p && typeof p.seekTo === 'function') p.seekTo(sec, true);
                    else { var v = document.querySelector('video'); if (v) v.currentTime = sec; }
                },
                seekBy: function(delta) {
                    var v = document.querySelector('video');
                    if (v) {
                        var target = Math.max(0, Math.min(v.duration || 999999, v.currentTime + delta));
                        var p = getPlayer();
                        if (p && typeof p.seekTo === 'function') p.seekTo(target, true);
                        else v.currentTime = target;
                    }
                },
                setVolume: function(vol) {
                    var v = document.querySelector('video');
                    if (v) v.volume = Math.max(0, Math.min(1, vol));
                    var p = getPlayer();
                    if (p && typeof p.setVolume === 'function') p.setVolume(Math.round(vol * 100));
                },
                toggleMute: function() {
                    var v = document.querySelector('video');
                    if (v) v.muted = !v.muted;
                    var p = getPlayer();
                    if (p) {
                        if (typeof p.isMuted === 'function' && p.isMuted()) {
                            if (typeof p.unMute === 'function') p.unMute();
                        } else if (typeof p.mute === 'function') {
                            p.mute();
                        }
                    }
                },
                togglePiP: function() {
                    var v = document.querySelector('#movie_player video') || document.querySelector('.html5-video-player video') || document.querySelector('video');
                    if (v && v.webkitSetPresentationMode) {
                        try {
                            var currentMode = v.webkitPresentationMode;
                            v.webkitSetPresentationMode(currentMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
                            return;
                        } catch(e) {}
                    }
                    if (document.pictureInPictureElement) {
                        try { document.exitPictureInPicture(); return; } catch(e) {}
                    }
                    var miniBtn = document.querySelector('.ytp-miniplayer-button');
                    if (miniBtn) {
                        miniBtn.click();
                        return;
                    }
                    if (v && v.requestPictureInPicture) {
                        v.requestPictureInPicture().catch(function() {});
                    }
                },
                toggleTheater: function() {
                    var btn = document.querySelector('.ytp-size-button');
                    if (btn) btn.click();
                },
                setTheater: function(wantTheater) {
                    var attempts = 0;
                    function apply() {
                        var flexy = document.querySelector('ytd-watch-flexy');
                        var btn = document.querySelector('.ytp-size-button');
                        if (!flexy || !btn) {
                            if (attempts++ < 12) setTimeout(apply, 150);
                            return;
                        }
                        var isTheater = flexy.hasAttribute('theater');
                        if (isTheater !== !!wantTheater) {
                            btn.click();
                        }
                    }
                    apply();
                },
                toggleFullscreen: function() {
                    var player = getPlayer();
                    var isFs = (player && player.classList && player.classList.contains('ytp-fullscreen')) || !!window.__mooziacIsFullscreen;
                    postBridge({ event: 'toggleFullscreen', wantsFullscreen: !isFs });
                },
                nextVideo: function() {
                    var btn = document.querySelector('.ytp-next-button');
                    if (btn) btn.click();
                },
                prevVideo: function() {
                    var btn = document.querySelector('.ytp-prev-button');
                    if (btn) btn.click();
                },
                setPlaybackRate: function(rate) {
                    window.__mooziacTargetSpeed = rate;
                    var p = getPlayer();
                    if (p && typeof p.setPlaybackRate === 'function') {
                        try { p.setPlaybackRate(rate); } catch(e) {}
                    }
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    if (v) {
                        try { v.playbackRate = rate; } catch(e) {}
                    }
                },
                toggleSubtitles: function() {
                    var p = getPlayer();
                    if (p && typeof p.toggleSubtitles === 'function') {
                        try { p.toggleSubtitles(); return; } catch(e) {}
                    }
                    var ccBtn = document.querySelector('.ytp-subtitles-button');
                    if (ccBtn) {
                        ccBtn.click();
                    }
                }
            };

            window.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacTargetSpeed && window.__mooziacTargetSpeed !== 1.0) {
                    setTimeout(function() {
                        var p = getPlayer();
                        if (p && typeof p.setPlaybackRate === 'function') {
                            try { p.setPlaybackRate(window.__mooziacTargetSpeed); } catch(e) {}
                        }
                    }, 400);
                }
            });
        })();
```


---

## YouTubeAdBlocker (CSS & Instant Skipper)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeAdBlocker.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeAdBlocker.swift` (L9–L57)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// Injected CSS to hide banner ads, companion cards, promo banners, overlay ads, and anti-adblock / interruption popups
    public static let adHidingCssScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            var css = `
                .ytp-ad-player-overlay,
                .ytp-ad-player-overlay-layout,
                #player-ads,
                ytd-promoted-sparkles-web-renderer,
                ytd-promoted-video-renderer,
                ytd-action-companion-ad-renderer,
                ytd-banner-promo-renderer,
                ytd-ad-slot-renderer,
                ytd-in-feed-ad-layout-renderer,
                #masthead-ad,
                /* Comprehensive YouTube interruption & anti-adblock popups/toasts */
                yt-notification-action-renderer,
                ytd-notification-action-renderer,
                tp-yt-paper-toast[data-mooziac-hidden],
                tp-yt-paper-dialog[data-mooziac-hidden],
                ytd-enforcement-message-view-model,
                yt-mealbar-promo-renderer,
                ytd-mealbar-promo-renderer,
                ytd-popup-container yt-notification-action-renderer,
                yt-toast,
                ytd-toast,
                [data-mooziac-hidden],
                tp-yt-iron-overlay-backdrop,
                iron-overlay-backdrop,
                .toast-button.style-scope.yt-notification-action-renderer,
                .paper-toast-open.yt-notification-action-renderer {
                    display: none !important;
                    visibility: hidden !important;
                    opacity: 0 !important;
                    pointer-events: none !important;
                    height: 0 !important;
                    min-height: 0 !important;
                    max-height: 0 !important;
                    width: 0 !important;
                    overflow: hidden !important;
                    position: absolute !important;
                    left: -9999px !important;
                }
            `;
            var style = document.createElement('style');
            style.type = 'text/css';
            style.id = 'mooziac-ad-hiding-styles';
            style.appendChild(document.createTextNode(css));
            (document.head || document.documentElement).appendChild(style);
        })();
```


### Snippet 2: `Sources/Mooziac/YouTube/Web/YouTubeAdBlocker.swift` (L65–L345)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// Lets YouTube ads play at their normal speed and clicks only visible native skip controls.
    /// Interruption messages are dismissed without forcing playback to resume.
    public static let instantSkipperScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacSkipperInjected) return;
            window.__mooziacSkipperInjected = true;

            function triggerClick(btn) {
                if (!btn) return false;
                try {
                    btn.click();
                    return true;
                } catch(e) { return false; }
            }

            var wasAdPlaying = false;
            var mutedBeforeAd = false;

            function handleAds() {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                var video = document.querySelector('video');
                if (!player || !video) return;

                var isAd = false;
                if (player.classList) {
                    if (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')) {
                        isAd = true;
                    }
                }

                if (!isAd && typeof player.getVideoData === 'function') {
                    try {
                        var vdata = player.getVideoData();
                        if (vdata && vdata.isAd) isAd = true;
                    } catch(e) {}
                }

                if (isAd) {
                    if (!wasAdPlaying) { mutedBeforeAd = video.muted; }
                    wasAdPlaying = true;
                    // Instantly mute ad audio so user never hears ad blip
                    video.muted = true;

                    // Respect YouTube's ad timing. Only use its own skip control once it is
                    // visible and enabled; forced skips and accelerated playback can trigger
                    // YouTube's "Experiencing interruptions" recovery flow.
                    var skipSelectors = [
                        '.ytp-ad-skip-button-modern',
                        '.ytp-skip-ad-button',
                        '.ytp-ad-skip-button',
                        '.ytp-ad-skip-button-slot button',
                        '.ytp-ad-overlay-close-button',
                        '.ytp-ad-survey-close-button'
                    ];

                    for (var i = 0; i < skipSelectors.length; i++) {
                        var btns = player.querySelectorAll(skipSelectors[i]);
                        for (var j = 0; j < btns.length; j++) {
                            var btn = btns[j];
                            var rect = btn.getBoundingClientRect();
                            var visible = rect.width > 0 && rect.height > 0 &&
                                          window.getComputedStyle(btn).visibility !== 'hidden' &&
                                          window.getComputedStyle(btn).display !== 'none';
                            if (visible && !btn.disabled && btn.getAttribute('aria-disabled') !== 'true') {
                                if (triggerClick(btn)) return;
                            }
                        }
                    }
                } else if (wasAdPlaying) {
                    // Ad ended: restore the prior mute state; YouTube controls resuming playback.
                    wasAdPlaying = false;
                    video.muted = mutedBeforeAd;
                }
            }

            // 1. Attach MutationObserver directly to #movie_player
            function attachPlayerObserver() {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (!player || player.__mooziacSkipperObserved) return;
                player.__mooziacSkipperObserved = true;

                var observer = new MutationObserver(function(mutations) {
                    for (var i = 0; i < mutations.length; i++) {
                        if (mutations[i].attributeName === 'class') {
                            handleAds();
                            break;
                        }
                    }
                });
                observer.observe(player, { attributes: true, attributeFilter: ['class'] });
            }

            // Look for player on load
            var checkCount = 0;
            var findTimer = setInterval(function() {
                var p = document.getElementById('movie_player');
                if (p) {
                    attachPlayerObserver();
                    clearInterval(findTimer);
                }
                checkCount++;
                if (checkCount > 50) clearInterval(findTimer);
            }, 200);

            // Hook SPA navigation to re-check player and ensure playback starts cleanly
            var navGeneration = 0;
            window.addEventListener('yt-navigate-start', function() {
                navGeneration++;
            });
            window.addEventListener('yt-navigate-finish', function() {
                var gen = ++navGeneration;
                var expectedVid = '';
                try {
                    expectedVid = new URLSearchParams(window.location.search).get('v') || '';
                } catch(e) {}
                attachPlayerObserver();
                handleAds();
                var cleanupBackdrops = function() {
                    var backdrops = document.querySelectorAll('tp-yt-iron-overlay-backdrop, iron-overlay-backdrop');
                    for (var b = 0; b < backdrops.length; b++) {
                        backdrops[b].remove();
                    }
                };
                cleanupBackdrops();
                function ensureWatchStarted() {
                    if (gen !== navGeneration) return;
                    cleanupBackdrops();
                    // Only auto-start on a real watch page, never when leaving it (that revived
                    // the hidden player and caused background audio) and never after a user pause.
                    if (window.location.pathname.indexOf('/watch') !== 0 || window.__mooziacUserPaused) return;
                    var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    // Never restart an ended video or an old video whose player data hasn't swapped yet.
                    if (v && v.ended) return;
                    if (player && typeof player.getPlayerState === 'function') {
                        try {
                            if (player.getPlayerState() === 0) return;
                        } catch(e) {}
                    }
                    if (expectedVid && player && typeof player.getVideoData === 'function') {
                        try {
                            var vdata = player.getVideoData();
                            if (vdata && vdata.video_id && vdata.video_id !== expectedVid) return;
                        } catch(e) {}
                    }
                    if (player && typeof player.playVideo === 'function') {
                        player.playVideo();
                    }
                    if (v && v.paused && !v.ended) {
                        v.play().catch(function() {});
                    }
                }
                setTimeout(ensureWatchStarted, 250);
                setTimeout(ensureWatchStarted, 750);
            });

            // 2. Clear and permanently suppress any "Experiencing interruptions" dialogs and anti-adblock modals
            function dismissInterruption(node) {
                if (!node || node.nodeType !== 1) return;
                var text = (node.textContent || '').toLowerCase();
                var isInterruption = text.includes('interruption') ||
                                     text.includes('interruptions') ||
                                     text.includes('ad blocker') ||
                                     text.includes('ad blockers') ||
                                     text.includes('find out why') ||
                                     (node.tagName && (node.tagName.toLowerCase() === 'yt-notification-action-renderer' || node.tagName.toLowerCase() === 'ytd-notification-action-renderer'));

                if (isInterruption) {
                    node.style.setProperty('display', 'none', 'important');
                    node.style.setProperty('visibility', 'hidden', 'important');
                    try {
                        if (typeof node.close === 'function') node.close();
                        var dismissBtn = node.querySelector('button, [aria-label*="dismiss" i], tp-yt-paper-button, #dismiss-button');
                        if (dismissBtn) dismissBtn.click();
                        node.remove();
                    } catch(e) {}

                    var backdrops = document.querySelectorAll('tp-yt-iron-overlay-backdrop, iron-overlay-backdrop');
                    for (var b = 0; b < backdrops.length; b++) {
                        backdrops[b].remove();
                    }

                }
            }

            // Targeted popup / interruption observer:
            // Interruption dialogs, toasts and modals are inserted either as direct children of
            // <ytd-popup-container> or directly into document.body. They are never children of
            // video cards or grid items. Observing specific containers with shallow childList: true
            // completely eliminates thousands of redundant DOM node inspections and closest()
            // tree traversals during infinite scrolling.
            var POPUP_TAGS = {
                'TP-YT-PAPER-TOAST': 1,
                'TP-YT-PAPER-DIALOG': 1,
                'YT-NOTIFICATION-ACTION-RENDERER': 1,
                'YTD-NOTIFICATION-ACTION-RENDERER': 1,
                'YTD-ENFORCEMENT-MESSAGE-VIEW-MODEL': 1,
                'YT-MEALBAR-PROMO-RENDERER': 1,
                'YTD-MEALBAR-PROMO-RENDERER': 1,
                'YT-TOAST': 1,
                'YTD-TOAST': 1,
                'TP-YT-IRON-OVERLAY-BACKDROP': 1,
                'IRON-OVERLAY-BACKDROP': 1
            };

            function isInterruptionNode(node) {
                if (!node || node.nodeType !== 1) return false;
                var tag = node.tagName;
                if (POPUP_TAGS[tag]) return true;
                if (node.getAttribute) {
                    var role = node.getAttribute('role');
                    if (role === 'dialog' || role === 'alert') return true;
                }
                return false;
            }

            function processPopupCandidate(node) {
                if (!isInterruptionNode(node)) return;
                dismissInterruption(node);
            }

            function attachPopupObserver() {
                var popupContainer = document.querySelector('ytd-popup-container');
                if (popupContainer && !popupContainer.__mooziacObserved) {
                    popupContainer.__mooziacObserved = true;
                    var containerObserver = new MutationObserver(function(mutations) {
                        for (var i = 0; i < mutations.length; i++) {
                            var added = mutations[i].addedNodes;
                            for (var j = 0; j < added.length; j++) {
                                processPopupCandidate(added[j]);
                            }
                        }
                    });
                    containerObserver.observe(popupContainer, { childList: true });
                }

                // Shallow observer on document.body for top-level modals and ytd-popup-container insertion
                if (document.body && !document.body.__mooziacObserved) {
                    document.body.__mooziacObserved = true;
                    var bodyObserver = new MutationObserver(function(mutations) {
                        for (var i = 0; i < mutations.length; i++) {
                            var added = mutations[i].addedNodes;
                            for (var j = 0; j < added.length; j++) {
                                var el = added[j];
                                if (!el || el.nodeType !== 1) continue;
                                if (el.tagName === 'YTD-POPUP-CONTAINER') {
                                    attachPopupObserver();
                                } else if (isInterruptionNode(el)) {
                                    processPopupCandidate(el);
                                }
                            }
                        }
                    });
                    bodyObserver.observe(document.body, { childList: true });
                }
            }

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', attachPopupObserver);
            } else {
                attachPopupObserver();
            }

            // Native skip controls can appear after the ad state is set, so poll only this
            // small player subtree at a relaxed interval while retaining the class observer.
            setInterval(handleAds, 750);

            // Lightweight periodic safety net: checks popup container and body only (never deep grid subtrees)
            setInterval(function() {
                var container = document.querySelector('ytd-popup-container');
                if (container) {
                    for (var i = 0; i < container.children.length; i++) {
                        processPopupCandidate(container.children[i]);
                    }
                }
                var backdrops = document.querySelectorAll('tp-yt-iron-overlay-backdrop, iron-overlay-backdrop');
                for (var b = 0; b < backdrops.length; b++) {
                    backdrops[b].remove();
                }
            }, 3000);
        })();
```


---

## YouTubeSponsorBlock (SponsorBlock Auto-Skip)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeSponsorBlock.swift`
- **Swift Handler**: `YouTubePlayerBridge (youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeSponsorBlock.swift` (L6–L146)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `youtubeBridge`

- **Context**:
```swift
public enum YouTubeSponsorBlock {
    public static let sponsorBlockScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacSponsorBlockInjected) return;
            window.__mooziacSponsorBlockInjected = true;

            const API_ENDPOINT = 'https://sponsor.ajay.app/api/skipSegments';
            const CATEGORIES = JSON.stringify(['sponsor', 'intro', 'outro', 'selfpromo', 'interaction', 'preview']);

            let currentVideoId = '';
            let segments = [];
            let lastSkippedEnd = -1;
            let isFetching = false;

            function getVideoId() {
                try {
                    const url = new URL(window.location.href);
                    return url.searchParams.get('v') || '';
                } catch(e) {
                    return '';
                }
            }

            function fetchSegments(videoId) {
                if (!videoId || videoId === currentVideoId || isFetching) return;
                currentVideoId = videoId;
                segments = [];
                lastSkippedEnd = -1;
                isFetching = true;

                const queryUrl = API_ENDPOINT + '?videoID=' + encodeURIComponent(videoId) + '&categories=' + encodeURIComponent(CATEGORIES);

                fetch(queryUrl)
                    .then(function(res) {
                        if (!res.ok) throw new Error('Status ' + res.status);
                        return res.json();
                    })
                    .then(function(data) {
                        isFetching = false;
                        if (Array.isArray(data)) {
                            segments = data.map(function(item) {
                                return {
                                    start: item.segment[0],
                                    end: item.segment[1],
                                    category: item.category,
                                    UUID: item.UUID
                                };
                            });
                            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                                window.webkit.messageHandlers.youtubeBridge.postMessage({
                                    event: 'sponsorSegmentsLoaded',
                                    videoId: videoId,
                                    segments: segments.map(function(s) {
                                        return { start: s.start, end: s.end, category: s.category };
                                    })
                                });
                            }
                        }
                    })
                    .catch(function(err) {
                        isFetching = false;
                        segments = [];
                    });
            }

            function getCategoryDisplayName(cat) {
                switch(cat) {
                    case 'sponsor': return 'Sponsor';
                    case 'intro': return 'Intro / Intermission';
                    case 'outro': return 'Credits / Outro';
                    case 'selfpromo': return 'Self Promotion';
                    case 'interaction': return 'Subscribe Reminder';
                    case 'preview': return 'Preview';
                    default: return 'Sponsor';
                }
            }

            function checkAndSkip(video) {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                var isAd = player && player.classList && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting'));
                if (isAd) return;

                if (!video || !segments.length || video.paused || video.readyState < 3) return;
                const time = video.currentTime;
                if (time < 0.8 && segments[0] && segments[0].start <= 0.1) return;

                for (let i = 0; i < segments.length; i++) {
                    const seg = segments[i];
                    // If video time is within the segment
                    if (time >= seg.start && time < (seg.end - 0.2)) {
                        if (Math.abs(lastSkippedEnd - seg.end) < 0.5) {
                            continue; // already skipped this exact segment
                        }
                        lastSkippedEnd = seg.end;
                        video.currentTime = seg.end;

                        const catName = getCategoryDisplayName(seg.category);

                        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                            window.webkit.messageHandlers.youtubeBridge.postMessage({
                                event: 'sponsorSkipped',
                                category: seg.category,
                                displayName: catName
                            });
                        }
                        break;
                    }
                }
            }

            // Event-driven (no polling timer): the browser fires timeupdate ~4x/second while playing
            // and nothing at all while paused. Media events don't bubble, so listen in capture phase.
            function sbTick() {
                if (window.location.pathname.indexOf('/watch') !== 0) return;
                const vid = getVideoId();
                if (vid && vid !== currentVideoId) {
                    fetchSegments(vid);
                }
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (video) {
                    checkAndSkip(video);
                }
            }
            document.addEventListener('timeupdate', sbTick, true);
            document.addEventListener('loadedmetadata', sbTick, true);

            // Listen to SPA navigation
            window.addEventListener('yt-navigate-finish', function() {
                const vid = getVideoId();
                if (vid) {
                    fetchSegments(vid);
                }
            });

            // Initial trigger
            const initialId = getVideoId();
            if (initialId) {
                fetchSegments(initialId);
            }
        })();
```


---

## YouTubeHighlightManager (Heatmap & Best Part)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeHighlightManager.swift`
- **Swift Handler**: `YouTubePlayerBridge (youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeHighlightManager.swift` (L6–L193)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `youtubeBridge`

- **Context**:
```swift
public enum YouTubeHighlightManager {
    public static let highlightScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacHighlightInjected) return;
            window.__mooziacHighlightInjected = true;

            var currentVideoId = '';
            var bestPartTime = null;

            function formatTimestamp(seconds) {
                var s = Math.floor(seconds);
                var m = Math.floor(s / 60);
                var sec = s % 60;
                var secStr = sec < 10 ? '0' + sec : '' + sec;
                if (m >= 60) {
                    var h = Math.floor(m / 60);
                    var min = m % 60;
                    var minStr = min < 10 ? '0' + min : '' + min;
                    return h + ':' + minStr + ':' + secStr;
                }
                return m + ':' + secStr;
            }

            function postBridge(msg) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                        window.webkit.messageHandlers.youtubeBridge.postMessage(msg);
                    }
                } catch(e) {}
            }

            function getVideoId() {
                try {
                    var url = new URL(window.location.href);
                    return url.searchParams.get('v') || '';
                } catch(e) {
                    return '';
                }
            }

            function getPlayer() {
                return document.getElementById('movie_player') || document.querySelector('.html5-video-player');
            }

            function extractHeatmapData() {
                try {
                    var player = getPlayer();
                    var pData = (player && typeof player.getPlayerResponse === 'function') ? player.getPlayerResponse() : null;
                    var pr = pData || window.ytInitialPlayerResponse;
                    if (pr && pr.frameworkUpdates && pr.frameworkUpdates.entityBatchUpdate && pr.frameworkUpdates.entityBatchUpdate.mutations) {
                        var mutations = pr.frameworkUpdates.entityBatchUpdate.mutations;
                        for (var i = 0; i < mutations.length; i++) {
                            var payload = mutations[i].payload;
                            if (payload && payload.macroMarkersListEntity && payload.macroMarkersListEntity.markersList) {
                                var markers = payload.macroMarkersListEntity.markersList.markers || [];
                                var maxScore = -1;
                                var peak = null;
                                var list = [];
                                for (var m = 0; m < markers.length; m++) {
                                    var marker = markers[m];
                                    var score = marker.intensityScoreNormalized || 0;
                                    var startSec = (marker.timeRangeStartMillis || 0) / 1000;
                                    list.push({ time: startSec, intensity: score });
                                    if (score > maxScore) {
                                        maxScore = score;
                                        peak = startSec;
                                    }
                                }
                                if (peak !== null && maxScore > 0.1) {
                                    return { peak: peak, markers: list };
                                }
                            }
                        }
                    }
                } catch(e) {}
                return null;
            }

            function checkHighlights(videoId) {
                if (!videoId) {
                    currentVideoId = '';
                    bestPartTime = null;
                    postBridge({ event: 'bestPartReset' });
                    return;
                }

                if (videoId === currentVideoId) return;
                currentVideoId = videoId;
                bestPartTime = null;
                postBridge({ event: 'bestPartReset' });

                // 1. ALWAYS check YouTube's native Most Replayed Heatmap peak first
                var heat = extractHeatmapData();
                if (heat && heat.peak > 1.0) {
                    bestPartTime = heat.peak;
                    postBridge({
                        event: 'bestPartFound',
                        time: heat.peak,
                        formattedTime: formatTimestamp(heat.peak),
                        source: 'heatmap',
                        markers: heat.markers
                    });
                    return;
                }

                // Poll YouTube player response for Heatmap peak
                var attempts = 0;
                var heatmapTimer = setInterval(function() {
                    if (bestPartTime !== null || videoId !== currentVideoId) {
                        clearInterval(heatmapTimer);
                        return;
                    }
                    attempts++;
                    var h = extractHeatmapData();
                    if (h && h.peak > 1.0) {
                        bestPartTime = h.peak;
                        clearInterval(heatmapTimer);
                        postBridge({
                            event: 'bestPartFound',
                            time: h.peak,
                            formattedTime: formatTimestamp(h.peak),
                            source: 'heatmap',
                            markers: h.markers
                        });
                        return;
                    }
                    if (attempts >= 15) {
                        clearInterval(heatmapTimer);
                        // 2. Fall back to SponsorBlock POI only if no YouTube heatmap exists
                        if (bestPartTime === null) {
                            fetchSponsorBlockPOI(videoId);
                        }
                    }
                }, 300);
            }

            function fetchSponsorBlockPOI(videoId) {
                if (window.__mooziacNoSponsorNetwork) return;
                if (bestPartTime !== null || videoId !== currentVideoId) return;
                var sbUrl = 'https://sponsor.ajay.app/api/skipSegments?videoID=' + encodeURIComponent(videoId) + '&categories=' + encodeURIComponent(JSON.stringify(['poi_highlight']));
                fetch(sbUrl)
                    .then(function(res) { if (res.ok) return res.json(); throw new Error(); })
                    .then(function(data) {
                        if (bestPartTime !== null || videoId !== currentVideoId) return;
                        if (Array.isArray(data) && data.length > 0) {
                            var poi = data.find(function(d) { return d.category === 'poi_highlight'; }) || data[0];
                            if (poi && poi.segment && poi.segment.length > 0) {
                                var t = poi.segment[0];
                                if (t > 1.0) {
                                    bestPartTime = t;
                                    postBridge({
                                        event: 'bestPartFound',
                                        time: t,
                                        formattedTime: formatTimestamp(t),
                                        source: 'poi'
                                    });
                                }
                            }
                        }
                    })
                    .catch(function() {});
            }

            // Monitor video changes via media events instead of a 500ms poll
            document.addEventListener('loadedmetadata', function() {
                if (window.location.pathname.indexOf('/watch') !== 0) return;
                var vid = getVideoId();
                if (vid !== currentVideoId) {
                    checkHighlights(vid);
                }
            }, true);

            window.addEventListener('yt-navigate-finish', function() {
                var vid = getVideoId();
                checkHighlights(vid);
            });

            window.addEventListener('popstate', function() {
                var vid = getVideoId();
                checkHighlights(vid);
            });

            var initialVid = getVideoId();
            if (initialVid) {
                checkHighlights(initialVid);
            }
        })();
```


---

## YouTubeQualityManager (Quality Enforcement)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeQualityManager.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeQualityManager.swift` (L29–L71)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// Script that monitors and controls YouTube playback quality
    public static let qualityControlScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacQualityInjected) return;
            window.__mooziacQualityInjected = true;

            function getPlayer() {
                return document.getElementById('movie_player') || document.querySelector('.html5-video-player');
            }

            window.__mooziacSetQuality = function(targetQuality) {
                var player = getPlayer();
                if (!player) return false;
                try {
                    if (typeof player.setPlaybackQualityRange === 'function') {
                        player.setPlaybackQualityRange(targetQuality, targetQuality);
                    }
                    if (typeof player.setPlaybackQuality === 'function') {
                        player.setPlaybackQuality(targetQuality);
                    }
                    return true;
                } catch(e) {
                    return false;
                }
            };

            window.__mooziacGetQualityInfo = function() {
                var player = getPlayer();
                if (!player) return null;
                try {
                    var current = (typeof player.getPlaybackQuality === 'function') ? player.getPlaybackQuality() : 'auto';
                    var available = (typeof player.getAvailableQualityLevels === 'function') ? player.getAvailableQualityLevels() : [];
                    return {
                        current: current,
                        available: available,
                        has4K: available.indexOf('hd2160') !== -1
                    };
                } catch(e) {
                    return null;
                }
            };
        })();
```


### Snippet 2: `Sources/Mooziac/YouTube/Web/YouTubeQualityManager.swift` (L80–L80)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let qStr = quality.rawValue
        let js = "window.__mooziacSetQuality && window.__mooziacSetQuality('\(qStr)');"
        webView.evaluateJavaScript(js) { [weak self] _, error in
```

```javascript
webView.evaluateJavaScript(js) { [weak self] _, error in
```


---

## YouTubeUIScript (UI Styling, Spacebar, Miniplayer)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeUIScript.swift`
- **Swift Handler**: `mooziacPlayer (Note: YouTubePlayerBridge registers youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeUIScript.swift` (L8–L167)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
/// Clean, non-intrusive styling matching Kaset: preserves 100% of YouTube's natural player compositing,
    /// ensures popped-out miniplayer is always visible in front, and hides pause overlay suggestions.
    public static let uiStyleScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            var css = `
                /* Ambient mode (cinematics): continuous blurred WebGL canvas costs CPU/GPU, so turn it off */
                #cinematics,
                #cinematics-container,
                ytd-cinematic-container-renderer {
                    display: none !important;
                }

                /* Force dedicated GPU hardware-composited layer for primary HTML5 player */
                #movie_player video {
                    transform: translateZ(0) !important;
                    will-change: transform !important;
                    backface-visibility: hidden !important;
                }

                /* Keep YouTube's own pause overlay cards, endscreen, teasers and suggestions hidden without blocking video clicks */
                .ytp-pause-overlay,
                .ytp-pause-overlay-container,
                .ytp-scroll-min.ytp-pause-overlay,
                .ytp-endscreen-content,
                .ytp-ce-element,
                .ytp-cards-teaser,
                .ytp-expand-pause-overlay,
                .ytp-suggestion-set {
                    display: none !important;
                    pointer-events: none !important;
                }

                /* Ensure popped-out miniplayer is always visible, interactive and in front */
                ytd-miniplayer {
                    z-index: 9999 !important;
                }
                ytd-miniplayer[active] {
                    visibility: visible !important;
                    opacity: 1 !important;
                    display: block !important;
                }

                /* Keep captions cleanly pinned near bottom when displayed */
                .caption-window.ytp-caption-window-bottom {
                    bottom: 5% !important;
                }

                /* Mooziac Edge-to-Edge Fullscreen cinematic layout */
                html.mooziac-fullscreen,
                body.mooziac-fullscreen {
                    overflow: hidden !important;
                    background: #000 !important;
                }
                html.mooziac-fullscreen #masthead-container,
                html.mooziac-fullscreen #guide,
                html.mooziac-fullscreen #guide-wrapper,
                html.mooziac-fullscreen ytd-mini-guide-renderer,
                html.mooziac-fullscreen #secondary,
                html.mooziac-fullscreen #below,
                html.mooziac-fullscreen #comments,
                html.mooziac-fullscreen ytd-comments {
                    display: none !important;
                }
                html.mooziac-fullscreen ytd-app {
                    overflow: hidden !important;
                }
                html.mooziac-fullscreen #page-manager {
                    margin: 0 !important;
                    padding: 0 !important;
                    overflow: hidden !important;
                }
                html.mooziac-fullscreen ytd-watch-flexy {
                    padding: 0 !important;
                    margin: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    max-height: 100vh !important;
                }
                html.mooziac-fullscreen #columns,
                html.mooziac-fullscreen #primary,
                html.mooziac-fullscreen #primary-inner {
                    padding: 0 !important;
                    margin: 0 !important;
                    max-width: 100vw !important;
                    width: 100vw !important;
                    height: 100vh !important;
                }
                html.mooziac-fullscreen #player-theater-container,
                html.mooziac-fullscreen #full-bleed-container,
                html.mooziac-fullscreen #player-container-outer,
                html.mooziac-fullscreen #player-container-inner,
                html.mooziac-fullscreen #player-container {
                    width: 100vw !important;
                    height: 100vh !important;
                    max-height: 100vh !important;
                    max-width: 100vw !important;
                    min-height: 100vh !important;
                }
                html.mooziac-fullscreen #movie_player {
                    position: fixed !important;
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    z-index: 999999 !important;
                }
                html.mooziac-fullscreen .html5-video-container {
                    width: 100vw !important;
                    height: 100vh !important;
                }
                html.mooziac-fullscreen #movie_player video {
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    object-fit: contain !important;
                }

                /* Floating bottom-right miniplayer when browsing Native Home while a video plays */
                html.mooziac-mini-embed,
                html.mooziac-mini-embed body {
                    overflow: hidden !important;
                    background: #000 !important;
                }
                html.mooziac-mini-embed #masthead-container,
                html.mooziac-mini-embed #guide,
                html.mooziac-mini-embed #guide-wrapper,
                html.mooziac-mini-embed ytd-mini-guide-renderer,
                html.mooziac-mini-embed #secondary,
                html.mooziac-mini-embed #below,
                html.mooziac-mini-embed #comments,
                html.mooziac-mini-embed ytd-comments,
                html.mooziac-mini-embed ytd-miniplayer {
                    display: none !important;
                }
                html.mooziac-mini-embed #movie_player {
                    position: fixed !important;
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    z-index: 999999 !important;
                }
                html.mooziac-mini-embed .html5-video-container {
                    width: 100vw !important;
                    height: 100vh !important;
                }
                html.mooziac-mini-embed #movie_player video {
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    object-fit: contain !important;
                }
            `;
            var style = document.createElement('style');
            style.type = 'text/css';
            style.id = 'mooziac-ui-styles';
            style.appendChild(document.createTextNode(css));
            (document.head || document.documentElement).appendChild(style);
        })();
```


### Snippet 2: `Sources/Mooziac/YouTube/Web/YouTubeUIScript.swift` (L179–L337)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `mooziacPlayer`

- **Context**:
```swift
///    - Preserves normal Space typing in search and comment input boxes.
    /// 2. Ensures popped-out miniplayer reliably opens in front when navigating away from /watch.
    public static let uiControllerScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            'use strict';
            if (window.__mooziacUIInjected) return;
            window.__mooziacUIInjected = true;

            // Ensure dark mode is active on documentElement
            try {
                document.documentElement.setAttribute('dark', 'true');
            } catch(e) {}

            function isEditable(el) {
                if (!el) return false;
                if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT' || el.isContentEditable === true) return true;
                if (el.closest && el.closest('input, textarea, select, [contenteditable="true"]')) return true;
                if (el.shadowRoot && el.shadowRoot.activeElement) {
                    return isEditable(el.shadowRoot.activeElement);
                }
                return false;
            }

            // Space key handler. YouTube toggles playback on Space KEYUP (it uses press-and-hold
            // for 2x speed), so swallowing only keydown made the video pause and then instantly
            // resume. We now own keydown, keypress AND keyup for Space, and ignore key repeat.
            function handleSpace(e) {
                if (!(e.keyCode === 32 || e.key === ' ' || e.code === 'Space')) return;
                if (e.metaKey || e.ctrlKey || e.altKey) return;
                var el = document.activeElement;
                if (isEditable(el)) return; // Typing in search bar or comment box, don't intercept

                // Stop browser Page Down scroll AND YouTube's own Space handler
                e.preventDefault();
                e.stopImmediatePropagation();

                if (e.type === 'keydown' && !e.repeat) {
                    if (window.__mooziacPlayer && typeof window.__mooziacPlayer.togglePlayPause === 'function') {
                        window.__mooziacPlayer.togglePlayPause();
                    }
                }
            }
            window.addEventListener('keydown', handleSpace, true);
            window.addEventListener('keypress', handleSpace, true);
            window.addEventListener('keyup', handleSpace, true);

            // Distraction-Free Focus Mode: hides comments and recommendations rail
            window.__mooziacSetDistractionFree = function(enabled) {
                window.__mooziacDistractionFreeActive = !!enabled;
                var existing = document.getElementById('mooziac-focus-mode-style');
                if (enabled) {
                    if (!existing) {
                        var style = document.createElement('style');
                        style.id = 'mooziac-focus-mode-style';
                        style.type = 'text/css';
                        style.textContent = `
                            #comments,
                            ytd-comments,
                            #related,
                            ytd-watch-next-secondary-results-renderer,
                            #chat,
                            #chat-container,
                            ytd-live-chat-frame {
                                display: none !important;
                            }
                            #primary.ytd-watch-flexy {
                                max-width: 100% !important;
                                margin: 0 auto !important;
                            }
                        `;
                        (document.head || document.documentElement).appendChild(style);
                    }
                } else {
                    if (existing) existing.remove();
                }
            };

            // Check if focus mode should be active
            if (window.__mooziacDistractionFreeActive) {
                window.__mooziacSetDistractionFree(true);
            }

            document.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacDistractionFreeActive) {
                    window.__mooziacSetDistractionFree(true);
                }
            });

            // Used by the logo click below AND by the native Back button: when a video is playing
            // on /watch, let YouTube's own miniplayer button do the leaving. It opens the miniplayer
            // and navigates away in ONE step, so there is no race and no background audio.
            // Returns true if it took over the navigation.
            window.__mooziacMinimizeToMiniplayer = function() {
                try {
                    if (window.location.pathname.indexOf('/watch') === -1) return false;
                    var player = document.getElementById('movie_player');
                    if (!player) return false;
                    var video = player.querySelector('video');
                    if (!video || video.paused || video.ended) return false;
                    if (window.__mooziacHasNativeShell && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mooziacPlayer) {
                        window.webkit.messageHandlers.mooziacPlayer.postMessage({ event: 'minimizeToMiniplayer' });
                        return true;
                    }
                    var miniBtn = document.querySelector('.ytp-miniplayer-button');
                    if (!miniBtn) return false;
                    miniBtn.click();
                    return true;
                } catch(e) { return false; }
            };

            // Clicking the YouTube logo / home link while a video plays: go to home WITH the miniplayer
            document.addEventListener('click', function(e) {
                var logo = e.target && e.target.closest && (
                    e.target.closest('#logo') ||
                    e.target.closest('a#logo') ||
                    e.target.closest('ytd-topbar-logo-renderer') ||
                    e.target.closest('a[href="/"]')
                );
                if (logo && window.__mooziacMinimizeToMiniplayer()) {
                    e.preventDefault();
                    e.stopPropagation();
                    e.stopImmediatePropagation();
                }
            }, true);

            // Opening a video must REPLACE whatever is already playing. When an earlier video was
            // left in YouTube's miniplayer (bottom-right), stop it as soon as a new video is
            // chosen, and make sure the miniplayer is gone once the new watch page is up.
            function mooziacMini() {
                return document.querySelector('ytd-miniplayer');
            }
            function mooziacMiniActive() {
                var mini = mooziacMini();
                return !!(mini && (mini.hasAttribute('active') || mini.active === true));
            }
            function mooziacDismissMiniplayer() {
                try {
                    var mini = mooziacMini();
                    if (!mini) return;
                    try { mini.active = false; } catch(e) {}
                    mini.removeAttribute('active');
                } catch(e) {}
            }
            window.addEventListener('yt-navigate-start', function(e) {
                try {
                    var ep = e && e.detail && e.detail.endpoint;
                    var meta = ep && ep.commandMetadata && ep.commandMetadata.webCommandMetadata;
                    var dest = (meta && meta.url) || '';
                    if (dest.indexOf('/watch') !== 0) return;
                    if (!mooziacMiniActive()) return;
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    if (v) { try { v.pause(); } catch(err) {} }
                } catch(err) {}
            }, true);
            window.addEventListener('yt-navigate-finish', function() {
                if (window.location.pathname.indexOf('/watch') === 0) {
                    mooziacDismissMiniplayer();
                }
            }, true);
        })();
```


---

## YouTubeGlassTheme (Glass CSS Theme)
- **Source File**: `Sources/Mooziac/YouTube/Web/YouTubeGlassTheme.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/YouTube/Web/YouTubeGlassTheme.swift` (L12–L331)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
public enum YouTubeGlassTheme {
    public static let styleID = "mooziac-glass-theme"

    public static let css = """
```

```javascript
    /* ---------- 1. Colour variables (YouTube reads these everywhere) ---------- */
    html, html[dark], :root {
        --mz-glass-bg: rgba(255, 255, 255, 0.08);
        --mz-glass-bg-strong: rgba(255, 255, 255, 0.14);
        --mz-glass-border: rgba(255, 255, 255, 0.16);
        --mz-accent: #ffb8c6;

        --yt-spec-base-background: transparent !important;
        --yt-spec-raised-background: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-menu-background: rgba(52, 22, 34, 0.92) !important;
        --yt-spec-general-background-a: transparent !important;
        --yt-spec-general-background-b: rgba(255, 255, 255, 0.06) !important;
        --yt-spec-general-background-c: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-10-percent-layer: rgba(255, 255, 255, 0.12) !important;
        --yt-spec-badge-chip-background: rgba(255, 255, 255, 0.11) !important;
        --yt-spec-additive-background: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-touch-response: rgba(255, 255, 255, 0.14) !important;
        --yt-spec-text-primary: #ffffff !important;
        --yt-spec-text-secondary: rgba(255, 255, 255, 0.78) !important;
        --yt-spec-static-overlay-background-heavy: rgba(36, 14, 24, 0.78) !important;
    }

    /* ---------- 2. Backdrop: GPU-composited fixed gradient layer (seamless on scroll, zero repaint) ---------- */
    html, body {
        min-height: 100vh !important;
        background: transparent !important;
    }
    body::before {
        content: "";
        position: fixed;
        inset: 0;
        z-index: -1;
        pointer-events: none;
        transform: translateZ(0);
        background:
            radial-gradient(1100px 700px at 100% 100%, rgba(215, 85, 105, 0.38), transparent 60%),
            radial-gradient(900px 600px at 0% 0%, rgba(165, 55, 85, 0.34), transparent 60%),
            linear-gradient(135deg, #2b141d 0%, #3d1c29 48%, #542737 100%);
    }
    html.mooziac-fullscreen body::before {
        display: none !important;
    }
    ytd-app,
    #content.ytd-app,
    ytd-page-manager,
    ytd-browse,
    ytd-two-column-browse-results-renderer,
    ytd-rich-grid-renderer,
    ytd-watch-flexy,
    ytd-watch-flexy #columns,
    #columns,
    #primary,
    #primary-inner,
    #secondary,
    #secondary-inner,
    #related,
    ytd-watch-next-secondary-results-renderer,
    #below,
    ytd-watch-metadata,
    #page-manager {
        background: transparent !important;
    }

    /* ---------- 3. Top bar: translucent strip, pill search (no heavy blur) ---------- */
    #masthead-container.ytd-app,
    ytd-masthead,
    ytd-masthead #container {
        background: rgba(46, 20, 31, 0.86) !important;
        border-bottom: 1px solid var(--mz-glass-border) !important;
    }
    ytd-masthead[dark], ytd-masthead { --yt-spec-base-background: transparent !important; }

    ytd-searchbox #container,
    ytd-searchbox form,
    #search-form {
        background: rgba(255, 255, 255, 0.09) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        overflow: hidden;
    }
    yt-searchbox .ytSearchboxComponentInputBox {
        background: rgba(255, 255, 255, 0.09) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-right: none !important;
        border-radius: 999px 0 0 999px !important;
        overflow: hidden;
    }
    #search-icon-legacy,
    ytd-searchbox #search-icon-legacy,
    yt-searchbox .ytSearchboxComponentSearchButton {
        background: rgba(255, 255, 255, 0.10) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 0 999px 999px 0 !important;
    }
    img, video {
        -webkit-user-select: none !important;
        user-select: none !important;
    }
    #voice-search-button button,
    ytd-masthead #voice-search-button .yt-spec-icon-button-shape,
    ytd-masthead yt-icon-button#guide-button {
        background: rgba(255, 255, 255, 0.10) !important;
    }

    /* ---------- 4. Left guide / sidebar: floating glass panel ---------- */
    tp-yt-app-drawer#guide,
    ytd-guide-renderer#guide-renderer,
    #guide-inner-content,
    ytd-mini-guide-renderer {
        background: transparent !important;
    }
    ytd-guide-renderer#guide-renderer,
    ytd-mini-guide-renderer {
        margin: 8px 0 8px 8px;
        border-radius: 22px;
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border);
        height: calc(100vh - 72px) !important;
    }
    ytd-guide-entry-renderer #endpoint,
    ytd-mini-guide-entry-renderer {
        border-radius: 14px !important;
    }
    ytd-guide-entry-renderer[active] #endpoint,
    ytd-guide-entry-renderer.iron-selected #endpoint,
    ytd-mini-guide-entry-renderer[active] {
        background: var(--mz-glass-bg-strong) !important;
        box-shadow: inset 0 0 0 1px var(--mz-glass-border);
    }
    ytd-guide-entry-renderer #endpoint:hover,
    ytd-mini-guide-entry-renderer:hover {
        background: rgba(255, 255, 255, 0.08) !important;
    }
    ytd-guide-section-renderer,
    ytd-guide-section-renderer #guide-section-title {
        border-color: var(--mz-glass-border) !important;
    }

    /* ---------- 5. Filter chips: glass pills, active chip is solid white ---------- */
    ytd-feed-filter-chip-bar-renderer,
    #chips-wrapper.ytd-feed-filter-chip-bar-renderer,
    yt-chip-cloud-renderer,
    #header.ytd-rich-grid-renderer {
        background: transparent !important;
        border-bottom: none !important;
    }
    yt-chip-cloud-chip-renderer,
    chip-shape button,
    .yt-spec-button-shape-next--tonal.yt-spec-button-shape-next--size-m,
    ytd-feed-filter-chip-bar-renderer chip-shape button {
        background: rgba(255, 255, 255, 0.11) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        color: #fff !important;
    }
    yt-chip-cloud-chip-renderer[selected],
    yt-chip-cloud-chip-renderer[chip-style="STYLE_HOME_FILTER"][selected],
    chip-shape button.ytChipShapeActive,
    chip-shape button[aria-selected="true"] {
        background: #ffffff !important;
        color: #2b141d !important;
        border-color: #ffffff !important;
    }
    yt-chip-cloud-chip-renderer[selected] *,
    chip-shape button.ytChipShapeActive *,
    chip-shape button[aria-selected="true"] * {
        color: #2b141d !important;
    }
    #left-arrow-button, #right-arrow-button,
    #left-arrow, #right-arrow {
        background: transparent !important;
    }

    /* ---------- 6. Video cards: rounded, crisp metadata, low-CPU ---------- */
    ytd-thumbnail,
    ytd-thumbnail a.yt-simple-endpoint,
    yt-thumbnail-view-model,
    .yt-core-image--content-mode-scale-aspect-fill,
    ytd-rich-grid-media #thumbnail,
    ytd-playlist-thumbnail,
    .ytThumbnailViewModelImage {
        border-radius: 18px !important;
        overflow: hidden;
    }
    /* Ensure views, channel, and upload date on Home & grid cards are always readable */
    #metadata-line,
    #metadata-line span,
    ytd-video-meta-block,
    ytd-video-meta-block #metadata-line,
    ytd-video-meta-block #byline-container,
    .yt-content-metadata-view-model-wiz__metadata-row,
    .yt-content-metadata-view-model-wiz__metadata-text,
    .ytContentMetadataViewModelMetadataText,
    yt-lockup-metadata-view-model .yt-core-attributed-string {
        color: rgba(255, 255, 255, 0.78) !important;
        opacity: 1 !important;
        visibility: visible !important;
    }
    #video-title,
    ytd-rich-grid-media #video-title,
    yt-lockup-metadata-view-model h3,
    yt-lockup-metadata-view-model .yt-lockup-metadata-view-model-wiz__title {
        color: #ffffff !important;
    }
    [hidden] {
        display: none !important;
    }
    ytd-thumbnail-overlay-time-status-renderer,
    .badge-shape-wiz,
    yt-thumbnail-badge-view-model .badge-shape-wiz {
        background: rgba(36, 14, 24, 0.82) !important;
        border-radius: 8px !important;
    }
    /* red progress bar stays YouTube red, but rounded like the mock */
    ytd-thumbnail-overlay-resume-playback-renderer #progress {
        border-radius: 0 3px 3px 0;
    }

    /* ---------- 7. Watch page: lightweight panels around the player (max video FPS) ---------- */
    ytd-watch-flexy:not([fullscreen]) #columns.ytd-watch-flexy {
        max-width: 100% !important;
        box-sizing: border-box !important;
        padding-left: 16px !important;
        padding-right: 16px !important;
        gap: 16px !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #primary.ytd-watch-flexy {
        min-width: 0 !important;
        flex: 1 1 0% !important;
        margin-left: 0 !important;
        padding-right: 0 !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #secondary.ytd-watch-flexy {
        width: clamp(300px, 30vw, 440px) !important;
        min-width: 300px !important;
        flex: 0 0 auto !important;
        padding-right: 0 !important;
        margin-right: 0 !important;
    }
    ytd-watch-flexy:not([theater]):not([fullscreen]) #player-container-outer,
    ytd-watch-flexy:not([theater]):not([fullscreen]) #player-container-inner,
    ytd-watch-flexy:not([theater]):not([fullscreen]) #movie_player {
        max-width: 100% !important;
    }
    #movie_player,
    #player-container.ytd-watch-flexy,
    #player-container-outer {
        border-radius: 18px;
    }
    ytd-comments#comments,
    ytd-watch-metadata #description,
    ytd-watch-next-secondary-results-renderer ytd-compact-video-renderer,
    ytd-engagement-panel-section-list-renderer {
        background: var(--mz-glass-bg) !important;
        border-radius: 18px !important;
    }
    ytd-comments#comments {
        padding: 16px !important;
        box-sizing: border-box !important;
    }
    ytd-watch-metadata #description.ytd-watch-metadata {
        border: 1px solid var(--mz-glass-border);
    }
    ytd-watch-metadata ytd-menu-renderer .yt-spec-button-shape-next--tonal,
    ytd-watch-metadata like-button-view-model button,
    ytd-watch-metadata segmented-like-dislike-button-view-model button {
        background: rgba(255, 255, 255, 0.10) !important;
        border: 1px solid var(--mz-glass-border);
    }

    /* ---------- 8. Popups & menus ---------- */
    tp-yt-paper-dialog,
    ytd-popup-container tp-yt-paper-listbox,
    ytd-menu-popup-renderer,
    ytd-multi-page-menu-renderer,
    ytd-searchbox #search-container .sbdd_b,
    yt-searchbox .ytSearchboxComponentSuggestionsContainer {
        background: rgba(48, 20, 32, 0.92) !important;
        border: 1px solid var(--mz-glass-border);
        border-radius: 18px !important;
    }

    /* ---------- 9. Thin glass scrollbars ---------- */
    ::-webkit-scrollbar { width: 10px; height: 10px; }
    ::-webkit-scrollbar-track { background: transparent; }
    ::-webkit-scrollbar-thumb {
        background: rgba(255, 255, 255, 0.22);
        border-radius: 999px;
        border: 2px solid transparent;
        background-clip: padding-box;
    }
    ::-webkit-scrollbar-thumb:hover { background: rgba(255, 255, 255, 0.36); background-clip: padding-box; }

    /* ---------- 10. Keep Mooziac fullscreen player pure black ---------- */
    html.mooziac-fullscreen, body.mooziac-fullscreen {
        background: #000 !important;
    }
    html.mooziac-fullscreen #movie_player,
    html.mooziac-fullscreen #player-container-outer {
        border-radius: 0 !important;
        box-shadow: none !important;
    }

    /* ---------- 11. Hide redundant web chrome when Native Sidebar + Top Bar are visible ---------- */
    html.mooziac-native-chrome #masthead-container,
    html.mooziac-native-chrome ytd-masthead,
    html.mooziac-native-chrome #guide,
    html.mooziac-native-chrome tp-yt-app-drawer#guide,
    html.mooziac-native-chrome ytd-mini-guide-renderer {
        display: none !important;
    }
    html.mooziac-native-chrome,
    html.mooziac-native-chrome ytd-app,
    html.mooziac-native-chrome #page-manager.ytd-app {
        margin-top: 0 !important;
        margin-left: 0 !important;
        --ytd-masthead-height: 0px !important;
    }
```


### Snippet 2: `Sources/Mooziac/YouTube/Web/YouTubeGlassTheme.swift` (L346–L388)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
.replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")

        let source = """
```

```javascript
        (function() {
            var ID = '\(styleID)';
            var CSS = `\(escaped)`;
            if (\(nativeChrome ? "true" : "false")) {
                document.documentElement.classList.add('mooziac-native-chrome');
            }

            function install() {
                var target = document.head || document.documentElement;
                if (!target) return;
                var style = document.getElementById(ID);
                if (!style) {
                    style = document.createElement('style');
                    style.id = ID;
                    style.textContent = CSS;
                }
                if (style.parentNode !== target || target.lastElementChild !== style) {
                    target.appendChild(style);
                }
            }
            function remove() {
                var el = document.getElementById(ID);
                if (el) el.remove();
            }

            window.__mooziacSetGlass = function(enabled) { enabled ? install() : remove(); };

            install();
            document.addEventListener('DOMContentLoaded', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-navigate-start', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-page-data-updated', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
        })();
```


---

## MainVideoWindowController (Miniplayer, Fullscreen, Speed, Theater)
- **Source File**: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift`
- **Swift Handler**: `YouTubePlayerBridge (youtubeBridge)`


### Snippet 1: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L247–L247)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
VideoPlayerCoordinator.shared.pause()
        if let wv = webView {
            wv.evaluateJavaScript("document.documentElement.classList.remove('mooziac-mini-embed'); document.querySelectorAll('video, audio').forEach(function(m){ try { m.pause(); m.muted = true; } catch(e){} });", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("document.documentElement.classList.remove('mooziac-mini-embed'); document.querySelectorAll('video, audio').forEach(function(m){ try { m.pause(); m.muted = true; } catch(e){} });", completionHandler: nil)
```


### Snippet 2: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L319–L319)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
ensureMiniplayerOverlay(in: container, anchoredTo: wv)
        miniplayerOverlayView?.isHidden = false
        wv.evaluateJavaScript("document.documentElement.classList.add('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("document.documentElement.classList.add('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```


### Snippet 3: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L433–L433)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let isWindowFullscreen = window?.styleMask.contains(.fullScreen) == true
            if wasMini {
                wv.evaluateJavaScript("document.documentElement.classList.remove('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("document.documentElement.classList.remove('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```


### Snippet 4: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L440–L440)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
wv.isHidden = false
                updateFullscreenLayout(isFullscreen: isWindowFullscreen)
                wv.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```


### Snippet 5: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L442–L442)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
wv.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak wv] in
                    wv?.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```

```javascript
wv?.evaluateJavaScript("window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```


### Snippet 6: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L716–L716)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
        guard let wv = self.webView else { return }
        wv.evaluateJavaScript("window.__mooziacMinimizeToMiniplayer ? window.__mooziacMinimizeToMiniplayer() : false;") { [weak self] result, _ in
```

```javascript
wv.evaluateJavaScript("window.__mooziacMinimizeToMiniplayer ? window.__mooziacMinimizeToMiniplayer() : false;") { [weak self] result, _ in
```


### Snippet 7: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L739–L747)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
        }
        guard let wv = self.webView else { return }
        let script = """
```

```javascript
        (function() {
            var searchInput = document.querySelector('input#search') || document.querySelector('input[name="search_query"]');
            if (searchInput) {
                searchInput.focus();
                searchInput.select();
            }
        })();
```


### Snippet 8: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L748–L748)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        wv.evaluateJavaScript(script, completionHandler: nil)
```

```javascript
wv.evaluateJavaScript(script, completionHandler: nil)
```


### Snippet 9: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L958–L958)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
webView?.needsLayout = true
        webView?.layoutSubtreeIfNeeded()
        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(enabled));", completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(enabled));", completionHandler: nil)
```


### Snippet 10: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L1757–L1819)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
return
            }
        }
        let js = """
```

```javascript
        (function() {
            var vid = \(videoId.jsStringLiteral);

            // If already on this video, seek to start and play cleanly
            if (window.location.href.includes(vid)) {
                var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.seekTo === 'function') {
                    p.seekTo(0, true);
                    if (typeof p.playVideo === 'function') p.playVideo();
                    return true;
                }
            }

            // 1. Seamless YouTube Polymer navigation (SPA)
            var navigated = false;
            try {
                var ytdApp = document.querySelector('ytd-app');
                if (ytdApp && typeof ytdApp.fire === 'function') {
                    ytdApp.fire('yt-navigate', {
                        endpoint: {
                            commandMetadata: {
                                webCommandMetadata: {
                                    url: '/watch?v=' + vid,
                                    webPageType: 'WEB_PAGE_TYPE_WATCH',
                                    rootVe: 3832
                                }
                            },
                            watchEndpoint: {
                                videoId: vid
                            }
                        }
                    });
                    navigated = true;
                }
            } catch(e) {}

            // 2. Simulated link click on YouTube endpoint
            if (!navigated) {
                try {
                    var a = document.createElement('a');
                    a.href = '/watch?v=' + vid;
                    a.className = 'yt-simple-endpoint';
                    document.body.appendChild(a);
                    a.click();
                    a.remove();
                    navigated = true;
                } catch(e) {}
            }

            // 3. Fallback: if URL didn't update after 300ms, detach media decoder and navigate
            setTimeout(function() {
                if (!window.location.href.includes(vid)) {
                    var v = document.querySelector('video');
                    if (v) {
                        try { v.pause(); v.removeAttribute('src'); v.load(); } catch(e) {}
                    }
                    window.location.href = 'https://www.youtube.com/watch?v=' + vid;
                }
            }, 300);
            return true;
        })();
```


### Snippet 11: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L1820–L1820)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        ensureWebView().evaluateJavaScript(js) { [weak self] _, error in
```

```javascript
ensureWebView().evaluateJavaScript(js) { [weak self] _, error in
```


### Snippet 12: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2062–L2062)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
AppSettings.shared.isDistractionFreeEnabled = newState
        let js = "window.__mooziacSetDistractionFree && window.__mooziacSetDistractionFree(\(newState));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 13: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2088–L2088)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// Notify webview DOM about authentication state
                let js = "window.__mooziacUserSignedIn = \(signedIn); if (\(signedIn)) { document.documentElement.classList.add('mooziac-signed-in'); } else { document.documentElement.classList.remove('mooziac-signed-in'); }"
                self.webView?.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
self.webView?.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 14: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2316–L2316)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
webView?.layoutSubtreeIfNeeded()

        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(isPlayerFullscreen));", completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(\(isPlayerFullscreen));", completionHandler: nil)
```


### Snippet 15: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2390–L2390)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
restoreSystemChromeAfterFullScreen()

        webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(false);", completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript("window.__mooziacSetFullscreenState && window.__mooziacSetFullscreenState(false);", completionHandler: nil)
```


### Snippet 16: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2507–L2507)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
applyTheme(theme, ambientColor: currentAmbientColor)
        if AppSettings.shared.isDistractionFreeEnabled {
            webView.evaluateJavaScript("window.__mooziacSetDistractionFree && window.__mooziacSetDistractionFree(true);", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacSetDistractionFree && window.__mooziacSetDistractionFree(true);", completionHandler: nil)
```


### Snippet 17: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2511–L2511)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let speed = AppSettings.shared.defaultPlaybackSpeed
        if speed != 1.0 {
            webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setPlaybackRate(\(speed));", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setPlaybackRate(\(speed));", completionHandler: nil)
```


### Snippet 18: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2514–L2514)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
        if YouTubeSettings.shared.isTheaterModeDefault {
            webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setTheater(true);", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setTheater(true);", completionHandler: nil)
```


### Snippet 19: `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` (L2516–L2516)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
webView.evaluateJavaScript("window.__mooziacPlayer && window.__mooziacPlayer.setTheater(true);", completionHandler: nil)
        }
        webView.evaluateJavaScript("window.__mooziacHasNativeShell = \(nativeShell != nil ? "true" : "false"); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacHasNativeShell = \(nativeShell != nil ? "true" : "false"); window.dispatchEvent(new Event('resize'));", completionHandler: nil)
```


---

## VideoPlayerCoordinator (JS Command Forwarder)
- **Source File**: `Sources/Mooziac/YouTube/Core/VideoPlayerCoordinator.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/YouTube/Core/VideoPlayerCoordinator.swift` (L127–L127)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
private func evaluateOnMain(_ script: String, completionHandler: ((Any?, Error?) -> Void)? = nil) {
        if Thread.isMainThread {
            webView?.evaluateJavaScript(script, completionHandler: completionHandler)
```

```javascript
webView?.evaluateJavaScript(script, completionHandler: completionHandler)
```


### Snippet 2: `Sources/Mooziac/YouTube/Core/VideoPlayerCoordinator.swift` (L130–L130)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
} else {
            DispatchQueue.main.async { [weak self] in
                self?.webView?.evaluateJavaScript(script, completionHandler: completionHandler)
```

```javascript
self?.webView?.evaluateJavaScript(script, completionHandler: completionHandler)
```


---

## InnerTubeClient (YouTube InnerTube Fetch Bridge)
- **Source File**: `Sources/Mooziac/YouTube/Native/InnerTubeClient.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/YouTube/Native/InnerTubeClient.swift` (L83–L85)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
self.webView = wv

        // The hidden page never needs pictures, video or fonts: block them to keep it light.
        let rules = """
```

```javascript
        [{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]
```


### Snippet 2: `Sources/Mooziac/YouTube/Native/InnerTubeClient.swift` (L126–L155)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
// MARK: - Requests

    private static let script = #"""
```

```javascript
    const sha1 = async (s) => {
        const buf = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(s));
        return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, '0')).join('');
    };
    for (let i = 0; i < 60; i++) {
        if (window.ytcfg && ytcfg.get && ytcfg.get('INNERTUBE_API_KEY') && ytcfg.get('INNERTUBE_CONTEXT')) break;
        await new Promise(r => setTimeout(r, 100));
    }
    if (!(window.ytcfg && ytcfg.get && ytcfg.get('INNERTUBE_API_KEY'))) throw new Error('ytcfg unavailable');
    const key = ytcfg.get('INNERTUBE_API_KEY');
    const payload = Object.assign({ context: ytcfg.get('INNERTUBE_CONTEXT') }, JSON.parse(body));
    const headers = {
        'Content-Type': 'application/json',
        'X-Youtube-Client-Name': String(ytcfg.get('INNERTUBE_CONTEXT_CLIENT_NAME') || 1),
        'X-Youtube-Client-Version': String(ytcfg.get('INNERTUBE_CONTEXT_CLIENT_VERSION') || '')
    };
    const m = document.cookie.match(/(?:^|;\s*)(?:__Secure-3PAPISID|SAPISID)=([^;]+)/);
    if (m) {
        const ts = Math.floor(Date.now() / 1000);
        const h = await sha1(ts + ' ' + m[1] + ' https://www.youtube.com');
        headers['Authorization'] = 'SAPISIDHASH ' + ts + '_' + h;
        headers['X-Origin'] = 'https://www.youtube.com';
        headers['X-Goog-AuthUser'] = '0';
    }
    const res = await fetch('/youtubei/v1/' + endpoint + '?key=' + key + '&prettyPrint=false', {
        method: 'POST', credentials: 'include', headers: headers, body: JSON.stringify(payload)
    });
    return await res.text();
```


### Snippet 3: `Sources/Mooziac/YouTube/Native/InnerTubeClient.swift` (L255–L265)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
DispatchQueue.main.async { completion(nil, false) }
                return
            }
            let js = """
```

```javascript
            const menuText = await (async () => {
            \(Self.script)
            })();
            const isPremium = Boolean(
                (window.yt && window.yt.config_ && window.yt.config_.IS_PREMIUM === true) ||
                (window.ytcfg && typeof window.ytcfg.get === 'function' && window.ytcfg.get('IS_PREMIUM') === true) ||
                document.querySelector('ytd-topbar-logo-renderer[is-premium], #logo[is-premium]')
            );
            return JSON.stringify({ menu: menuText, isPremium: isPremium });
```


---

## HoverPreviewManager (Thumbnail Hover Preview)
- **Source File**: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift`
- **Swift Handler**: `HoverPreviewManager (mooziacHoverPreview)`


### Snippet 1: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L159–L159)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
hostView.playerLayer.isHidden = true

        webView?.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
```


### Snippet 2: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L329–L329)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if isWebPageLoaded, wv.url?.host?.contains("youtube.com") == true {
            wv.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(videoId.jsStringLiteral));", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(videoId.jsStringLiteral));", completionHandler: nil)
```


### Snippet 3: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L375–L375)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
if let activeId = activeVideoId, activeContainer != nil {
            if pendingWebLoadVideoId != activeId {
                webView.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(activeId.jsStringLiteral));", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(activeId.jsStringLiteral));", completionHandler: nil)
```


### Snippet 4: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L377–L377)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
webView.evaluateJavaScript("window.__mooziacLoadPreview && window.__mooziacLoadPreview(\(activeId.jsStringLiteral));", completionHandler: nil)
            } else {
                webView.evaluateJavaScript("window.__mooziacStartPreviewWatch && window.__mooziacStartPreviewWatch(\(activeId.jsStringLiteral));", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacStartPreviewWatch && window.__mooziacStartPreviewWatch(\(activeId.jsStringLiteral));", completionHandler: nil)
```


### Snippet 5: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L381–L381)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
pendingWebLoadVideoId = nil
        } else {
            webView.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
```

```javascript
webView.evaluateJavaScript("window.__mooziacStopPreview && window.__mooziacStopPreview();", completionHandler: nil)
```


### Snippet 6: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L407–L451)

- **Injection Timing**: `WKUserScript` at `.atDocumentStart` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
// MARK: - Scripts

    private static let previewStyleScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            var css = `
                html, body {
                    overflow: hidden !important;
                    background: #000 !important;
                    pointer-events: none !important;
                }
                #masthead-container, ytd-masthead, #guide, #guide-wrapper, ytd-mini-guide-renderer,
                #secondary, #below, #comments, ytd-comments, ytd-miniplayer,
                .ytp-chrome-top, .ytp-chrome-bottom, .ytp-gradient-top, .ytp-gradient-bottom,
                .ytp-pause-overlay, .ytp-bezel, .ytp-spinner, .ytp-ce-element, .ytp-cards-teaser {
                    display: none !important;
                    opacity: 0 !important;
                }
                #movie_player {
                    position: fixed !important;
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    z-index: 999999 !important;
                }
                .html5-video-container {
                    width: 100vw !important;
                    height: 100vh !important;
                }
                #movie_player video {
                    top: 0 !important;
                    left: 0 !important;
                    width: 100vw !important;
                    height: 100vh !important;
                    object-fit: cover !important;
                }
            `;
            window.__mooziacEnsurePreviewStyle = function() {
                if (document.getElementById('mooziac-hover-preview-style')) return;
                var style = document.createElement('style');
                style.id = 'mooziac-hover-preview-style';
                style.textContent = css;
                (document.head || document.documentElement).appendChild(style);
            };
            window.__mooziacEnsurePreviewStyle();
        })();
```


### Snippet 7: `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` (L457–L547)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: `mooziacHoverPreview`

- **Context**:
```swift
)

    private static let previewControllerScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            if (window.__mooziacHoverPreviewInit) return;
            window.__mooziacHoverPreviewInit = true;
            window.__mooziacPreviewTargetId = null;

            if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();

            function enforceMuted() {
                document.querySelectorAll('video, audio').forEach(function(m) {
                    try { m.muted = true; m.volume = 0; } catch(e) {}
                });
            }

            function notifyIfPlaying() {
                if (!window.__mooziacPreviewTargetId) return;
                if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();
                enforceMuted();
                var player = document.getElementById('movie_player');
                if (player && player.classList.contains('ad-showing')) return;
                var video = (player && player.querySelector('video')) || document.querySelector('video');
                if (!video) return;
                if (video.paused && !video.ended) {
                    try { video.play().catch(function(){}); } catch(e) {}
                    return;
                }
                if (video.ended || video.readyState < 2) return;
                var params = new URLSearchParams(window.location.search);
                if (params.get('v') !== window.__mooziacPreviewTargetId) return;
                try {
                    window.webkit.messageHandlers.mooziacHoverPreview.postMessage({
                        event: 'previewPlaying',
                        videoId: window.__mooziacPreviewTargetId
                    });
                } catch(e) {}
            }

            window.__mooziacStartPreviewWatch = function(videoId) {
                window.__mooziacPreviewTargetId = videoId;
                if (window.__mooziacEnsurePreviewStyle) window.__mooziacEnsurePreviewStyle();
                enforceMuted();
                notifyIfPlaying();
            };

            window.__mooziacLoadPreview = function(videoId) {
                window.__mooziacPreviewTargetId = videoId;
                enforceMuted();
                var params = new URLSearchParams(window.location.search);
                if (window.location.pathname.indexOf('/watch') === 0 && params.get('v') === videoId) {
                    window.__mooziacStartPreviewWatch(videoId);
                    return;
                }
                try {
                    var ytdApp = document.querySelector('ytd-app');
                    if (ytdApp && typeof ytdApp.fire === 'function') {
                        ytdApp.fire('yt-navigate', {
                            endpoint: {
                                commandMetadata: { webCommandMetadata: { url: '/watch?v=' + videoId, webPageType: 'WEB_PAGE_TYPE_WATCH', rootVe: 3832 } },
                                watchEndpoint: { videoId: videoId }
                            }
                        });
                        return;
                    }
                } catch(e) {}
                window.location.replace('https://www.youtube.com/watch?v=' + encodeURIComponent(videoId));
            };

            window.__mooziacStopPreview = function() {
                window.__mooziacPreviewTargetId = null;
                document.querySelectorAll('video, audio').forEach(function(m) {
                    try { m.pause(); m.muted = true; m.volume = 0; } catch(e) {}
                });
            };

            setInterval(function() {
                if (window.__mooziacPreviewTargetId) {
                    notifyIfPlaying();
                }
            }, 250);
            document.addEventListener('playing', notifyIfPlaying, true);
            document.addEventListener('timeupdate', notifyIfPlaying, true);
            document.addEventListener('volumechange', enforceMuted, true);
            window.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacPreviewTargetId) {
                    window.__mooziacStartPreviewWatch(window.__mooziacPreviewTargetId);
                } else {
                    window.__mooziacStopPreview();
                }
            }, true);
        })();
```


---

## NativeLocalPlayerView (WebView Cleanup)
- **Source File**: `Sources/Mooziac/YouTube/Native/NativeLocalPlayerView.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/YouTube/Native/NativeLocalPlayerView.swift` (L400–L409)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
let escapedSrc = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
```

```javascript
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><style>
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; display: flex; align-items: center; justify-content: center; }
        video { width: 100%; height: 100%; object-fit: contain; outline: none; }
        </style></head>
        <body><video controls autoplay playsinline src="\(escapedSrc)"></video></body>
        </html>
```


### Snippet 2: `Sources/Mooziac/YouTube/Native/NativeLocalPlayerView.swift` (L431–L431)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
usingMPV = false
        if let wv = fallbackWebView {
            wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.pause();m.src='';});", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.pause();m.src='';});", completionHandler: nil)
```


---

## YouTubeSettings (Premium Detection)
- **Source File**: `Sources/Mooziac/YouTube/Settings/YouTubeSettings.swift`
- **Swift Handler**: `Return value via evaluateJavaScript completion`


### Snippet 1: `Sources/Mooziac/YouTube/Settings/YouTubeSettings.swift` (L125–L141)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}
    }

    public static let premiumDetectionJS = """
```

```javascript
    (function() {
        try {
            if (window.yt && window.yt.config_ && window.yt.config_.IS_PREMIUM === true) return true;
            if (window.ytcfg && typeof window.ytcfg.get === 'function') {
                if (window.ytcfg.get('IS_PREMIUM') === true) return true;
            }
            var logo = document.querySelector('ytmusic-logo, ytd-topbar-logo-renderer, #logo');
            if (logo) {
                if (logo.hasAttribute('is-premium')) return true;
                var aria = (logo.getAttribute('aria-label') || '').toLowerCase();
                if (aria.indexOf('premium') !== -1) return true;
            }
            return false;
        } catch(e) { return false; }
    })();
```


---

## ShortsWindowController (Shorts Layout & Actions)
- **Source File**: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift`
- **Swift Handler**: `None`


### Snippet 1: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L184–L280)

- **Injection Timing**: `WKUserScript` at `.atDocumentEnd` (`forMainFrameOnly: true`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    private static let shortsLayoutScript = WKUserScript(
        source: """
```

```javascript
        (function() {
            var css = `
                html, body {
                    background: #0f0a12 !important;
                    overflow: hidden !important;
                }
                #masthead-container, ytd-masthead, #guide, tp-yt-app-drawer#guide,
                ytd-mini-guide-renderer, #shorts-inner-container ~ * {
                    display: none !important;
                }
                ytd-app, #page-manager.ytd-app {
                    margin-top: 0 !important;
                    margin-left: 0 !important;
                    --ytd-masthead-height: 0px !important;
                }
                /* Hide bottom channel/title/subscribe overlay unless toggled on via Info button */
                html:not(.mooziac-show-info) ytd-reel-player-overlay-renderer #overlay,
                html:not(.mooziac-show-info) ytd-reel-player-header-renderer,
                html:not(.mooziac-show-info) yt-reel-metapanel-view-model,
                html:not(.mooziac-show-info) #metapanel.ytd-reel-player-overlay-renderer {
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
                html.mooziac-show-info ytd-reel-player-overlay-renderer #overlay,
                html.mooziac-show-info ytd-reel-player-header-renderer,
                html.mooziac-show-info yt-reel-metapanel-view-model,
                html.mooziac-show-info #metapanel.ytd-reel-player-overlay-renderer {
                    opacity: 1 !important;
                    pointer-events: auto !important;
                    background: linear-gradient(to top, rgba(12, 8, 16, 0.88), rgba(12, 8, 16, 0.55) 75%, transparent) !important;
                    border-radius: 12px 12px 0 0 !important;
                }
                ytd-shorts, #shorts-container, #shorts-inner-container,
                ytd-reel-video-renderer, #player-container.ytd-reel-video-renderer,
                .player-wrapper.ytd-reel-video-renderer {
                    width: 100vw !important;
                    height: 100vh !important;
                    max-width: 100vw !important;
                    max-height: 100vh !important;
                    padding: 0 !important;
                    margin: 0 !important;
                    border-radius: 0 !important;
                }
                .navigation-container.ytd-shorts {
                    opacity: 0 !important;
                    pointer-events: none !important;
                }
                ytd-reel-player-overlay-renderer #actions,
                #actions.ytd-reel-player-overlay-renderer,
                .action-container.ytd-reel-player-overlay-renderer,
                reel-action-bar-view-model,
                ytd-reel-player-overlay-renderer #like-button,
                ytd-reel-player-overlay-renderer #dislike-button,
                ytd-reel-player-overlay-renderer #comments-button,
                ytd-reel-player-overlay-renderer #share-button,
                ytd-reel-player-overlay-renderer #remix-button,
                ytd-reel-player-overlay-renderer #pivot-button {
                    display: none !important;
                }
                /* Fit Shorts comments/engagement panel cleanly inside the portrait window ONLY when expanded */
                #anchored-panel.ytd-shorts:not(:has(ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"])) {
                    display: none !important;
                }
                #anchored-panel.ytd-shorts:has(ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"]),
                ytd-shorts ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"] {
                    position: fixed !important;
                    left: 0 !important;
                    right: 0 !important;
                    bottom: 0 !important;
                    top: 34% !important;
                    width: 100vw !important;
                    max-width: 100vw !important;
                    min-width: 0 !important;
                    height: 66vh !important;
                    max-height: 66vh !important;
                    z-index: 9999 !important;
                    background: rgba(18, 12, 22, 0.96) !important;
                    border-radius: 16px 16px 0 0 !important;
                    overflow-y: auto !important;
                    overflow-x: hidden !important;
                    box-sizing: border-box !important;
                }
                ytd-shorts ytd-engagement-panel-section-list-renderer * {
                    max-width: 100% !important;
                    box-sizing: border-box !important;
                }
                tp-yt-paper-dialog {
                    max-width: calc(100vw - 24px) !important;
                }
            `;
            var style = document.createElement('style');
            style.id = 'mooziac-shorts-only';
            style.textContent = css;
            (document.head || document.documentElement).appendChild(style);
        })();
```


### Snippet 2: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L317–L380)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
private func applyAutoScrollState() {
        let enabled = isAutoScrollEnabled ? "true" : "false"
        let js = """
```

```javascript
        (function() {
            window.__mooziacAutoScroll = \(enabled);
            if (window.__mooziacAutoScrollHooked) return;
            window.__mooziacAutoScrollHooked = true;
            window.__mooziacManualScrollAt = 0;
            window.__mooziacAutoAdvancedAt = 0;

            var markManual = function(e) {
                if (e && e.isTrusted === false) return;
                window.__mooziacManualScrollAt = Date.now();
                document.querySelectorAll('video').forEach(function(v) { v.__mzLastTime = 0; });
            };
            window.addEventListener('wheel', markManual, { passive: true, capture: true });
            window.addEventListener('keydown', function(e) {
                if (e.isTrusted === false) return;
                if (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === 'PageDown' || e.key === 'PageUp') {
                    markManual(e);
                }
            }, true);

            var triggerNextShort = function() {
                var now = Date.now();
                var panelOpen = !!document.querySelector('ytd-engagement-panel-section-list-renderer[visibility="ENGAGEMENT_PANEL_VISIBILITY_EXPANDED"]');
                if (panelOpen) return;
                if (now - window.__mooziacManualScrollAt <= 1200) return;
                if (now - window.__mooziacAutoAdvancedAt <= 1200) return;
                window.__mooziacAutoAdvancedAt = now;

                var nextBtn = document.querySelector('#navigation-button-down button, ytd-shorts button[aria-label*="Next" i]');
                if (nextBtn) {
                    nextBtn.click();
                    return;
                }
                var sc = document.querySelector('#shorts-container');
                if (sc) {
                    sc.scrollBy({ top: window.innerHeight, behavior: 'smooth' });
                }
                document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', code: 'ArrowDown', keyCode: 40, which: 40, bubbles: true }));
            };

            document.addEventListener('ended', function(e) {
                var v = e.target;
                if (!v || v.tagName !== 'VIDEO' || !window.__mooziacAutoScroll) return;
                v.__mzLastTime = 0;
                triggerNextShort();
            }, true);

            document.addEventListener('timeupdate', function(e) {
                var v = e.target;
                if (!v || v.tagName !== 'VIDEO' || !window.__mooziacAutoScroll) return;
                if (v.paused || !(v.duration > 0.5) || v.offsetHeight <= 0) return;

                var last = v.__mzLastTime || 0;
                var cur = v.currentTime || 0;
                if (last > Math.max(0.8, v.duration - 1.8) && cur < 1.2 && cur < last - 0.8) {
                    v.__mzLastTime = 0;
                    triggerNextShort();
                    return;
                }
                v.__mzLastTime = cur;
            }, true);
        })();
```


### Snippet 3: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L381–L381)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 4: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L399–L399)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
? "document.documentElement.classList.add('mooziac-show-info');"
            : "document.documentElement.classList.remove('mooziac-show-info');"
        webView?.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 5: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L415–L421)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
}

    private func clickActiveOverlayButton(_ selector: String) {
        let js = """
```

```javascript
        (function() {
            var root = document.querySelector('ytd-reel-video-renderer[is-active]') || document;
            var btn = root.querySelector("\(selector)") || document.querySelector("\(selector)");
            if (btn) btn.click();
        })();
```


### Snippet 6: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L422–L422)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
})();
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
```

```javascript
webView?.evaluateJavaScript(js, completionHandler: nil)
```


### Snippet 7: `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` (L428–L428)

- **Injection Timing**: On-demand (`evaluateJavaScript`)

- **Message Handlers Called**: None

- **Context**:
```swift
removeScrollMonitor()
        if let wv = webView {
            wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();m.muted=true;}catch(e){}});", completionHandler: nil)
```

```javascript
wv.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();m.muted=true;}catch(e){}});", completionHandler: nil)
```


---

## Gesture Tutorial WebView (`Resources/trackpad.html`)
- **Source File**: `Resources/trackpad.html` (L144–L284)
- **Injection Timing**: Inline `<script>` in `trackpad.html`, runs on `window.onload`
- **Swift Handler**: None

```javascript
        // STATE MATCHING EDGEVOLUMEENGINE.SWIFT
        let volume = 75;

        // ELEMENTS
        const pad = document.getElementById('pad');
        const fingerPointer = document.getElementById('fingerPointer');
        const volZone = document.getElementById('volZone');
        const blZone = document.getElementById('blZone');
        const brZone = document.getElementById('brZone');
        const proHud = document.getElementById('proHud');
        const hudSymbol = document.getElementById('hudSymbol');
        const hudText = document.getElementById('hudText');

        // SMART PRO HUD POSITIONING
        function showHud(symbol, htmlText, xPct, yPct) {
            hudSymbol.textContent = symbol;
            hudText.innerHTML = htmlText;

            proHud.style.left = xPct + '%';
            proHud.style.top = yPct + '%';
            
            if (xPct <= 35) {
                proHud.style.transform = 'translate(15%, -50%)';
            } else {
                proHud.style.transform = 'translate(-115%, -50%)';
            }
            proHud.classList.add('show');

            setTimeout(() => proHud.classList.remove('show'), 1600);
        }

        function setVolume(v, xPct, yPct) {
            volume = Math.min(100, Math.max(0, v));
            const symbol = volume >= 70 ? "🔊" : (volume >= 30 ? "🔉" : (volume > 0 ? "🔈" : "🔇"));
            showHud(symbol, `Vol <span class="hud-val-mono">${volume}%</span>`, xPct, yPct);
        }

        function spawnAppleRippleAt(x, y) {
            const ring = document.createElement('div');
            ring.className = 'apple-ripple';
            ring.style.width = ring.style.height = '32px';
            ring.style.left = (x - 16) + 'px';
            ring.style.top = (y - 16) + 'px';
            pad.appendChild(ring);
            setTimeout(() => ring.remove(), 450);
        }

        // AUTOMATED LOOP DEMONSTRATING EVERY SINGLE GESTURE
        async function runCompleteTutorial() {
            const rect = pad.getBoundingClientRect();

            while (true) {
                // GESTURE 1: RIGHT EDGE VOLUME SCROLL
                fingerPointer.style.left = '97%';
                fingerPointer.style.top = '32%';
                await sleep(700);

                volZone.classList.add('active');
                for (let i = 0; i <= 10; i++) {
                    const topPct = 32 - i * 2.5;
                    fingerPointer.style.top = topPct + '%';
                    setVolume(40 + i * 6, 97, topPct);
                    await sleep(65);
                }
                for (let i = 10; i >= 0; i--) {
                    const topPct = 7 + i * 2.5;
                    fingerPointer.style.top = topPct + '%';
                    setVolume(100 - i * 6, 97, topPct);
                    await sleep(65);
                }
                volZone.classList.remove('active');
                await sleep(900);

                // GESTURE 2: BOTTOM-LEFT CORNER 2 TAPS (PLAY / PAUSE)
                fingerPointer.style.left = '3%';
                fingerPointer.style.top = '90%';
                await sleep(700);

                blZone.classList.add('active');
                fingerPointer.classList.add('tapping');
                spawnAppleRippleAt(rect.width * 0.03, rect.height * 0.90);
                await sleep(140);
                fingerPointer.classList.remove('tapping');
                await sleep(110);

                fingerPointer.classList.add('tapping');
                spawnAppleRippleAt(rect.width * 0.03, rect.height * 0.90);
                showHud("⏯️", "2 Taps: <span class='hud-val-mono'>Play/Pause</span>", 3, 90);
                await sleep(140);
                fingerPointer.classList.remove('tapping');
                blZone.classList.remove('active');
                await sleep(1100);

                // GESTURE 3: BOTTOM-RIGHT CORNER 2 TAPS (NEXT TRACK)
                fingerPointer.style.left = '97%';
                fingerPointer.style.top = '90%';
                await sleep(700);

                brZone.classList.add('active');
                fingerPointer.classList.add('tapping');
                spawnAppleRippleAt(rect.width * 0.97, rect.height * 0.90);
                await sleep(140);
                fingerPointer.classList.remove('tapping');
                await sleep(110);

                fingerPointer.classList.add('tapping');
                spawnAppleRippleAt(rect.width * 0.97, rect.height * 0.90);
                showHud("⏭️", "2 Taps: <span class='hud-val-mono'>Next Track</span>", 97, 90);
                await sleep(140);
                fingerPointer.classList.remove('tapping');
                brZone.classList.remove('active');
                await sleep(1100);

                // GESTURE 4: BOTTOM-RIGHT CORNER 3 TAPS (PREVIOUS TRACK)
                fingerPointer.style.left = '97%';
                fingerPointer.style.top = '90%';
                await sleep(700);

                brZone.classList.add('active');
                for (let i = 0; i < 3; i++) {
                    fingerPointer.classList.add('tapping');
                    spawnAppleRippleAt(rect.width * 0.97, rect.height * 0.90);
                    await sleep(140);
                    fingerPointer.classList.remove('tapping');
                    await sleep(100);
                }
                showHud("⏮️", "3 Taps: <span class='hud-val-mono'>Prev Track</span>", 97, 90);
                brZone.classList.remove('active');
                await sleep(1400);
            }
        }

        function sleep(ms) {
            return new Promise(resolve => setTimeout(resolve, ms));
        }

        window.addEventListener('load', () => {
            setTimeout(runCompleteTutorial, 800);
        });
```
