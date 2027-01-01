import Foundation
import WebKit
import AppKit

// MARK: - WebPlaybackAudioOutput
/// Keeps WebKit's audio output open across short music playback transitions.
/// When macOS detects that audio playback has paused and the window is occluded/hidden,
/// WebKit revokes the foreground assertion and freezes/suspends the WebContent process (App Nap).
/// This silent 0-gain AudioContext node guarantees WebKit continuously reports active audible media
/// during the 100-300ms gap when songs advance or switch.
enum WebPlaybackAudioOutput {
    static let script = """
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
    """

    static let stopScript = "window.__mooziacAudioOutput?.stop();"
    static let prepareScript = "window.__mooziacAudioOutput?.prepare();"
}

class YTMWebViewContainer: NSView, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    let webView: WKWebView
    private let progressView = NSProgressIndicator()
    private let offlineOverlay = OfflineOverlayView()
    private var hasRestoredInitialPosition = false
    
    private var shouldRestoreSavedTime = false
    public var autoPlayOnHomeLoad = false
    private var hasObservedSignedInSession = false
    private var pendingSignOutEngineReloadWorkItem: DispatchWorkItem?

    /// Whether the "stealth" compact-mode CSS (hides video/backgrounds, forces album art
    /// full-screen) is currently applied. Defaults to true to match the mini-player's normal
    /// appearance. MainViewController flips this via setCompactModeEnabled(_:) when the user
    /// expands into / leaves the full browse window. Re-asserted after every navigation finish
    /// so a full page reload (e.g. crash recovery) can't silently reset browse mode back to
    /// stripped-down compact styling.
    private var isCompactModeEnabled = true
    private var isDrawerVideoModeEnabled = false

    public func setCompactModeEnabled(_ enabled: Bool) {
        isCompactModeEnabled = enabled
        if !enabled {
            isDrawerVideoModeEnabled = false
        }
        webView.evaluateJavaScript(
            "window.__mooziacSetCompactMode && window.__mooziacSetCompactMode(\(enabled));",
            completionHandler: nil
        )
    }

    public func setDrawerVideoModeEnabled(_ enabled: Bool) {
        isDrawerVideoModeEnabled = enabled
        if !enabled {
            webView.setValue(true, forKey: "drawsBackground")
        }
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = enabled ? .clear : nil
        }
        webView.evaluateJavaScript(
            "window.__mooziacSetDrawerVideoMode && window.__mooziacSetDrawerVideoMode(\(enabled));",
            completionHandler: nil
        )
    }

    public func setVisualDrawerModeEnabled(_ enabled: Bool) {
        setDrawerVideoModeEnabled(enabled)
    }

    // MARK: - WebContent crash recovery state
    private var isRecoveringFromTermination = false
    private var recoveryVideoId = ""
    private var recoveryTime: Double = 0
    private var recoveryResumePlayback = false
    private var recoveryWatchdog: DispatchWorkItem?
    
    private static func makeWebViewConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.allowsAirPlayForMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = true
        
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        
        if #available(macOS 14.0, *) {
            config.preferences.inactiveSchedulingPolicy = .throttle
        }
        if #available(macOS 15.4, *) {
            config.webExtensionController = WebExtensionManager.shared.webExtensionController
        }
        config.preferences.setValue(false, forKey: "developerExtrasEnabled")

        if YouTubeSettings.shared.isAdBlockEnabled {
            YouTubeAdBlocker.configure(userContentController: config.userContentController)
        }
        
        // YouTube Ad Shield Bootstrap Script (atDocumentStart, mainFrameOnly):
        // Uses a Function.prototype.toString mask to remain undetected by YouTube's anti-adblock,
        // and prunes ad placements in-place from ytInitialPlayerResponse, Response.prototype.json,
        // and JSON.parse across SPA track transitions.
        let initialAdBlock = YouTubeSettings.shared.isAdBlockEnabled ? "true" : "false"
        let adShieldScript = WKUserScript(
            source: """
            (function() {
                'use strict';
                window.__mooziacAdShieldEnabled = \(initialAdBlock);
                if (window.__mooziacAdShieldBootstrapped) return;
                window.__mooziacAdShieldBootstrapped = true;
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
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(adShieldScript)

        // Page Visibility Shield: Prevents YouTube Music from pausing when the menu bar window is dismissed
        let pageVisibilityShieldScript = WKUserScript(
            source: """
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
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(pageVisibilityShieldScript)
        
        // Pre-boot High Audio Quality Bootstrap Script (atDocumentStart, mainFrameOnly for OAuth safety)
        let audioBootstrapScript = WKUserScript(
            source: """
            (function() {
                try {
                    if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                        localStorage.setItem('mooziacPlaybackAudioQuality', 'high');
                        localStorage.setItem('ytmusic_audio_quality', 'AUDIO_QUALITY_HIGH');
                        window.__mooziacAudioQuality = 'AUDIO_QUALITY_HIGH';
                    }
                } catch(e) {}
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(audioBootstrapScript)

        // MediaSession Remote Command Shield: Prevents web scripts from stealing native macOS media keys
        let mediaSessionShieldScript = WKUserScript(
            source: """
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
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(mediaSessionShieldScript)

        // WebPlaybackAudioOutput: Keeps WebKit audio graph active across short track transitions
        let audioOutputScript = WKUserScript(
            source: WebPlaybackAudioOutput.script,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(audioOutputScript)

        // Stealth sizing: Positioned offscreen at -9999px with standard 640x360 dimensions so YouTube
        // never triggers adaptive bitrate emergency downgrades or buffer throttling.
        //
        // Scoped under `html.mooziac-compact` (toggled via window.__mooziacSetCompactMode, see
        // below) so it only applies while Mooziac is showing its compact mini-player UI. When the
        // user expands into the full "browse" window (MainViewController.setBrowserVisible(true)),
        // the class is removed and YouTube Music's real page — video, backgrounds, clickable song
        // tiles — renders normally instead of being hidden/stripped for the mini player.
        let cssString = """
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
            margin: 0 !important;
            width: 100% !important;
            height: 100% !important;
            object-fit: cover !important;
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
        """
        // JSON-encode the CSS so the injected JS string literal is always valid.
        let cssJSON = cssString.jsStringLiteral
        let cssScript = WKUserScript(
            source: """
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
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(cssScript)
        return config
    }

    override init(frame frameRect: NSRect) {
        URLCache.shared.memoryCapacity = 512 * 1024
        URLCache.shared.diskCapacity = 2 * 1024 * 1024

        let config = Self.makeWebViewConfiguration()
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = YTMWebViewContainer.userAgent

        super.init(frame: frameRect)

        config.websiteDataStore.httpCookieStore.add(self)
        applyContentRules(to: self.webView)

        setupViews()
        setupWebView()
        
        NotificationCenter.default.addObserver(forName: NSNotification.Name("YTM_reloadWebView"), object: nil, queue: .main) { [weak self] _ in
            self?.reloadPlayerEngine()
        }
        
        NotificationCenter.default.addObserver(forName: NetworkMonitor.statusChangedNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            let isReachable = note.userInfo?["isReachable"] as? Bool ?? true
            self.offlineOverlay.updateNetworkState(isReachable: isReachable)
            if !isReachable {
                self.showOfflineOverlay()
            }
        }
        
        NotificationCenter.default.addObserver(forName: NetworkMonitor.reconnectedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Log.web.info("Reconnected to network, auto-reloading webview")
            self.hideOfflineOverlay()
            self.reloadPlayerEngine()
        }

        NotificationCenter.default.addObserver(forName: YouTubeSettings.adBlockDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncAdShieldRuntimeFlag()
        }

        NotificationCenter.default.addObserver(forName: LikedSongsManager.signInStatusChangedNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if LikedSongsManager.shared.isSignedIn {
                self.hasObservedSignedInSession = true
                self.pendingSignOutEngineReloadWorkItem?.cancel()
                self.pendingSignOutEngineReloadWorkItem = nil
                YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
            } else {
                YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
                if self.hasObservedSignedInSession {
                    self.hasObservedSignedInSession = false
                    self.handleSignOutReloadIfNeeded()
                }
            }
            self.syncAdShieldRuntimeFlag()
        }
    }

    private func applyContentRules(to targetWebView: WKWebView) {
        let blockRules = """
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
            { "trigger": { "url-filter": ".*quantserve\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*adservice\\\\.google\\\\..*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*pagead2\\\\.googlesyndication\\\\.com.*", "unless-domain": ["*accounts.google.com", "*myaccount.google.com"] }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*youtube\\\\.com/pagead/.*" }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*youtube\\\\.com/api/stats/ads.*" }, "action": { "type": "block" } },
            { "trigger": { "url-filter": ".*youtube\\\\.com/ptracking.*" }, "action": { "type": "block" } }
        ]
        """

        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "YTMBlockRules", encodedContentRuleList: blockRules) { [weak targetWebView] ruleList, _ in
            if let ruleList = ruleList {
                targetWebView?.configuration.userContentController.add(ruleList)
            }
        }
    }

    public func loadGoogleSignIn() {
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
    }

    private func syncAdShieldRuntimeFlag() {
        let enabled = YouTubeSettings.shared.isAdBlockEnabled ? "true" : "false"
        webView.evaluateJavaScript("window.__mooziacAdShieldEnabled = \(enabled);", completionHandler: nil)
    }
    
    deinit {
        webView.configuration.websiteDataStore.httpCookieStore.remove(self)
    }
    
    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        LikedSongsManager.shared.refreshSignInStatus()
        if LikedSongsManager.shared.isSignedIn {
            YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
        } else {
            YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
        }
    }
    
    public var isIntentionallyUnloaded = false

    public func unloadToFreeMemory() {
        isIntentionallyUnloaded = true
        autoPlayOnHomeLoad = false
        webView.stopLoading()
        webView.load(URLRequest(url: URL(string: "about:blank")!))
        URLCache.shared.removeAllCachedResponses()

        // 1. Safe C-IMP call to Apple's _webProcessIdentifier returning primitive pid_t (targets ONLY this WKWebView)
        var killedInfo = "none"
        let pidSel = NSSelectorFromString("_webProcessIdentifier")
        if webView.responds(to: pidSel), let imp = webView.method(for: pidSel) {
            typealias PidFn = @convention(c) (AnyObject, Selector) -> pid_t
            let fn = unsafeBitCast(imp, to: PidFn.self)
            let pid = fn(webView, pidSel)
            if pid > 100 {
                let rc = kill(pid, SIGTERM)
                killedInfo = "SIGTERM pid=\(pid) rc=\(rc)"
            } else {
                killedInfo = "pid=\(pid) (idle)"
            }
        }
        // 2. Also invoke _killWebContentProcess if present on this macOS SDK
        for selName in ["_killWebContentProcess", "_killWebContentProcessAndResetState"] {
            let sel = NSSelectorFromString(selName)
            if webView.responds(to: sel), let imp = webView.method(for: sel) {
                typealias VoidFn = @convention(c) (AnyObject, Selector) -> Void
                let fn = unsafeBitCast(imp, to: VoidFn.self)
                fn(webView, sel)
                killedInfo += " +\(selName)"
                break
            }
        }
        BridgeIssueLogger.shared.info("WEBVIEW", "unloadToFreeMemory: \(killedInfo)")
        Log.web.info("Bridge Lab: intentionally unloaded WebContent (\(killedInfo))")
    }

    public func loadMusicHome(autoPlayRandom: Bool = false) {
        isIntentionallyUnloaded = false
        self.autoPlayOnHomeLoad = autoPlayRandom
        if let defaultUrl = URL(string: "https://music.youtube.com/") {
            Log.web.info("Navigating to music site: \(defaultUrl.absoluteString)")
            webView.load(URLRequest(url: defaultUrl))
        }
    }
    
    private func handleSignOutReloadIfNeeded() {
        if StatusItemManager.shared?.currentMode == .youtube {
            StatusItemManager.shared?.markPlayerEngineNeedsReloadOnResume()
            return
        }
        guard NowPlayingManager.shared.engineMode == .online else { return }
        if let host = webView.url?.host?.lowercased(), host.contains("accounts.google.com") {
            return
        }
        pendingSignOutEngineReloadWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSignOutEngineReloadWorkItem = nil
            guard !LikedSongsManager.shared.isSignedIn else { return }
            guard NowPlayingManager.shared.engineMode == .online else { return }
            if let host = self.webView.url?.host?.lowercased(), host.contains("accounts.google.com") {
                return
            }
            Log.web.info("Detected sign-out; reloading music player engine once")
            self.reloadPlayerEngine(forceHome: false)
        }
        pendingSignOutEngineReloadWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    public func reloadPlayerEngine(forceHome: Bool = false) {
        NowPlayingManager.shared.switchToOnlineMode()
        let currentUrl = webView.url?.absoluteString ?? ""
        if forceHome || !currentUrl.contains("music.youtube.com") {
            loadMusicHome()
        } else {
            webView.reload()
        }
    }
    
    public func playRandomTrackOnMusicSite() {
        let js = """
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
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.style = .bar
        progressView.isIndeterminate = false
        progressView.isHidden = true
        
        offlineOverlay.translatesAutoresizingMaskIntoConstraints = false
        offlineOverlay.isHidden = true
        offlineOverlay.onRetry = { [weak self] in
            self?.webView.reload()
        }
        
        addSubview(webView)
        addSubview(offlineOverlay)
        addSubview(progressView)
        
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            offlineOverlay.topAnchor.constraint(equalTo: topAnchor),
            offlineOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            offlineOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            offlineOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            progressView.topAnchor.constraint(equalTo: topAnchor),
            progressView.leadingAnchor.constraint(equalTo: leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 3)
        ])
    }
    
    private var videoToRestoreOnLaunch = ""
    
    private func setupWebView() {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.underPageBackgroundColor = .clear
        
        NowPlayingManager.shared.attach(to: webView)
        
        var targetVideoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        var targetUrlStr: String? = nil
        
        if let savedUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl"),
           !savedUrlStr.isEmpty,
           savedUrlStr.contains("music.youtube.com") && savedUrlStr.contains("watch?v=") {
            targetUrlStr = savedUrlStr
            if targetVideoId.isEmpty, let match = savedUrlStr.components(separatedBy: "v=").last?.components(separatedBy: "&").first {
                targetVideoId = match
            }
        } else if !targetVideoId.isEmpty {
            targetUrlStr = "https://music.youtube.com/watch?v=\(targetVideoId)&list=RDAMVM\(targetVideoId)"
        }
        self.videoToRestoreOnLaunch = targetVideoId
        
        if StreamBridgeResolver.shared.isHookEnabled {
            Log.web.info("Bridge Lab zero-WebView startup: keeping WKWebView idle until Browser/fallback is requested")
            shouldRestoreSavedTime = false
            return
        }

        if let finalUrlStr = targetUrlStr, let url = URL(string: finalUrlStr) {
            Log.web.info("Restoring last playing session track: \(url.absoluteString)")
            shouldRestoreSavedTime = true
            webView.load(URLRequest(url: url))
        } else if let defaultUrl = URL(string: "https://music.youtube.com/") {
            shouldRestoreSavedTime = false
            UserDefaults.standard.set(0.0, forKey: "YTM_lastTime")
            webView.load(URLRequest(url: defaultUrl))
        }
    }
    
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        progressView.isHidden = false
        progressView.doubleValue = 0.2
        // A real (non-SPA) navigation is starting, so any previously-focused
        // input is gone. Reset the flag so Space doesn't stay locked out of
        // Play/Pause if a focusout was never fired for the old document.
        NowPlayingManager.shared.isWebTextFieldFocused = false
    }
    
    public func selectSongTab() {
        let js = """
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
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressView.doubleValue = 1.0
        // Re-assert the current compact/browse mode: the injected script defaults every fresh
        // document to compact styling, which would incorrectly re-strip the page if this
        // navigation happened while the user already had the browse window open.
        if isDrawerVideoModeEnabled {
            setDrawerVideoModeEnabled(true)
        } else {
            setCompactModeEnabled(isCompactModeEnabled)
        }
        LikedSongsManager.shared.refreshSignInStatus()
        if LikedSongsManager.shared.isSignedIn {
            YouTubeSettings.shared.applySignedInDefaultsIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                let identJS = "(window.ytcfg && window.ytcfg.get && (window.ytcfg.get('USER_DISPLAY_NAME') || window.ytcfg.get('ACCOUNT_NAME'))) || ''"
                self?.webView.evaluateJavaScript(identJS) { res, _ in
                    if let name = res as? String, !name.isEmpty {
                        AccountSessionManager.shared.updateDisplayIdentity(name)
                    }
                }
            }
        } else {
            YouTubeSettings.shared.restoreAdBlockDefaultOnSignOutIfNeeded()
        }
        syncAdShieldRuntimeFlag()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.progressView.isHidden = true
        }
        hideOfflineOverlay()
        
        let currentUrl = webView.url?.absoluteString ?? ""
        if currentUrl.contains("myaccount.google.com") ||
           currentUrl.contains("accounts.google.com/ManageAccount") ||
           (currentUrl.contains("accounts.google.com") && !currentUrl.contains("ServiceLogin") && !currentUrl.contains("signin") && !currentUrl.contains("v3/signin")) {
            Log.web.info("Google auth completed or landed on account page; redirecting to music site")
            loadMusicHome()
            return
        }
        
        selectSongTab()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.selectSongTab()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.selectSongTab()
        }
        
        if StatusItemManager.shared?.currentMode == .youtube {
            autoPlayOnHomeLoad = false
            webView.evaluateJavaScript("""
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
            """, completionHandler: nil)
            if #available(macOS 12.0, *) {
                webView.pauseAllMediaPlayback()
            }
            return
        }

        if autoPlayOnHomeLoad && currentUrl.contains("music.youtube.com") {
            autoPlayOnHomeLoad = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.playRandomTrackOnMusicSite()
            }
        }
        
        if currentUrl.contains("search?q=") {
            webView.evaluateJavaScript(MainViewController.safeSearchAutoPlayJS, completionHandler: nil)
        }
        
        if !hasRestoredInitialPosition {
            hasRestoredInitialPosition = true
            if shouldRestoreSavedTime {
                shouldRestoreSavedTime = false
                let savedTime = UserDefaults.standard.double(forKey: "YTM_lastTime")
                let vid = videoToRestoreOnLaunch
                webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: savedTime, resume: false), completionHandler: nil)
            }
        }
        
        if isRecoveringFromTermination {
            let vid = recoveryVideoId
            let time = recoveryTime
            let resume = recoveryResumePlayback
            isRecoveringFromTermination = false
            recoveryWatchdog?.cancel()
            recoveryWatchdog = nil
            Log.web.info("Recovery: WebView reloaded; re-applying last known track (video=\(vid)) at time \(time)s (resumePlayback=\(resume))")
            NowPlayingManager.shared.markTerminationRecoveryComplete()
            webView.evaluateJavaScript(buildRestorePlaybackJS(videoId: vid, targetTime: time, resume: resume), completionHandler: nil)
            Log.web.info("Recovery complete: player restored to normal working state")
        }
    }
    
    // Reuses the existing launch-time restore mechanism (cue/seek to last known
    // position and enforce playback state). `resume` keeps the original cold-start
    // behavior (pause) while allowing crash recovery to resume an active session.
    private func buildRestorePlaybackJS(videoId: String, targetTime: Double, resume: Bool) -> String {
        let resumeFlag = resume ? "true" : "false"
        return """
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
        """
    }
    
    // MARK: - WebContent process crash recovery
    
    // Called by WebKit when the WebContent process dies (e.g. kill -9 / OOM).
    // Recreates the WebView content, reuses the existing session/restoration
    // mechanisms (WKWebsiteDataStore.default() cookies + UserDefaults) and
    // re-applies the last known track/position so playback can continue.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if isIntentionallyUnloaded {
            Log.web.info("WebContent process terminated intentionally to free RAM — skipping crash recovery")
            return
        }
        Log.web.error("WebContent process terminated - starting crash recovery")
        
        guard !isRecoveringFromTermination else {
            Log.web.debug("Recovery already in flight; ignoring duplicate termination callback")
            return
        }
        isRecoveringFromTermination = true
        
        // Snapshot the last known playback state using existing restoration defaults.
        recoveryVideoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId") ?? ""
        recoveryTime = UserDefaults.standard.double(forKey: "YTM_lastTime")
        recoveryResumePlayback = NowPlayingManager.shared.currentState.isPlaying
        if NowPlayingManager.shared.isPreventAutoplayOnWakeEnabled && (NowPlayingManager.shared.isSystemSleeping || NowPlayingManager.shared.isScreenLocked) {
            recoveryResumePlayback = false
        }
        Log.web.debug("Recovery snapshot: video=\(self.recoveryVideoId) time=\(self.recoveryTime)s wasPlaying=\(self.recoveryResumePlayback)")
        
        // Drop stale callbacks from the dying process and re-wire the message
        // bridge so only the freshly restored WebContent can drive player state.
        NowPlayingManager.shared.handleWebContentTermination()
        
        // Restore the WebView: prefer the last saved watch page (authenticated
        // session survives because cookies live in WKWebsiteDataStore.default()),
        // falling back to the currently committed page, then the YTM root.
        var targetUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl") ?? ""

        if !recoveryVideoId.isEmpty {
            targetUrlStr =
                "https://music.youtube.com/watch?v=\(recoveryVideoId)&t=\(max(0, Int(recoveryTime)))"
        } else if !targetUrlStr.contains("music.youtube.com") {
            targetUrlStr =
                webView.url?.absoluteString ??
                "https://music.youtube.com/"
        }
        hideOfflineOverlay()
        
        if let url = URL(string: targetUrlStr) {
            Log.web.debug("WebView restoration: reloading \(url.absoluteString)")
            webView.load(URLRequest(url: url))
        } else {
            Log.web.debug("WebView restoration: reloading current page")
            webView.reload()
        }
        
        startRecoveryWatchdog()
    }
    
    // If the restored page never finishes loading (e.g. offline), release the
    // recovery state so the app resumes normal handling of player updates.
    private func startRecoveryWatchdog() {
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.isRecoveringFromTermination else { return }
            Log.web.error("WebContent recovery did not complete within watchdog window")
            self.isRecoveringFromTermination = false
            self.recoveryWatchdog = nil
            NowPlayingManager.shared.markTerminationRecoveryComplete()
        }
        recoveryWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 45.0, execute: watchdog)
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
        handleNavigationFailure(error)
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
        handleNavigationFailure(error)
    }
    
    private func handleNavigationFailure(_ error: Error) {
        let nsError = error as NSError
        Log.web.error("Navigation failed: \(error.localizedDescription) (code: \(nsError.code))")
        
        if isRecoveringFromTermination {
            Log.web.error("WebContent recovery failed during navigation: \(error.localizedDescription)")
        }
        
        if nsError.code == NSURLErrorCancelled { return }
        
        if !NetworkMonitor.shared.isReachable ||
           (nsError.domain == NSURLErrorDomain && [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorTimedOut,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorDataNotAllowed
           ].contains(nsError.code)) {
            showOfflineOverlay()
        }
    }
    
    private func showOfflineOverlay() {
        offlineOverlay.updateNetworkState(isReachable: NetworkMonitor.shared.isReachable)
        offlineOverlay.isHidden = false
    }
    
    private func hideOfflineOverlay() {
        offlineOverlay.isHidden = true
    }
    
    // MARK: - Player-page parking
    // Keeps the WebView parked on a lean watch page while in player mode so the
    // heavy home/search browse DOM isn't held in the WebContent process.
    public func parkOnPlayerPage() {
        if let currentURL = webView.url?.absoluteString, currentURL.contains("watch?v=") {
            return
        }
        var watchUrlStr = UserDefaults.standard.string(forKey: "YTM_lastUrl") ?? ""
        if watchUrlStr.isEmpty, let videoId = UserDefaults.standard.string(forKey: "YTM_lastVideoId"), !videoId.isEmpty {
            watchUrlStr = "https://music.youtube.com/watch?v=\(videoId)"
        }
        if !watchUrlStr.isEmpty, watchUrlStr.contains("watch?v="),
           let url = URL(string: watchUrlStr) {
            if webView.url == url { return }
            Log.web.debug("Parking player on watch page: \(url.absoluteString)")
            webView.load(URLRequest(url: url))
            return
        }
        if let currentURL = webView.url?.absoluteString, !currentURL.contains("music.youtube.com") {
            loadMusicHome()
        }
    }

    // MARK: - Instant Router Navigation (app.resolveCommand) with Watchdog & Generation Counter
    private var navigationGeneration: UInt64 = 0
    private var routerWatchdogItem: DispatchWorkItem?

    public func navigateToVideo(videoId: String) {
        guard !videoId.isEmpty else { return }
        navigationGeneration &+= 1
        let currentGeneration = navigationGeneration
        
        routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let routerJS = """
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
        """

        webView.evaluateJavaScript(routerJS) { [weak self] result, error in
            guard let self = self else { return }
            guard self.navigationGeneration == currentGeneration else { return }

            if error != nil {
                let targetUrlStr = "https://music.youtube.com/watch?v=\(videoId)"
                if let url = URL(string: targetUrlStr) {
                    self.webView.load(URLRequest(url: url))
                }
                return
            }

            if let dict = result as? [String: Any], (dict["method"] as? String) == "resolveCommand" {
                let watchdog = DispatchWorkItem { [weak self] in
                    guard let self = self, self.navigationGeneration == currentGeneration else { return }
                    if NowPlayingManager.shared.currentVideoId != videoId {
                        let targetUrlStr = "https://music.youtube.com/watch?v=\(videoId)"
                        if let url = URL(string: targetUrlStr) {
                            self.webView.load(URLRequest(url: url))
                        }
                    }
                }
                self.routerWatchdogItem = watchdog
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: watchdog)
            }
        }
    }

    // MARK: - Infinite Flow (Never-Ending Autoplay)
    public func triggerInfiniteFlow(seededFrom videoId: String = "") {
        navigationGeneration &+= 1
        let currentGeneration = navigationGeneration

        routerWatchdogItem?.cancel()
        routerWatchdogItem = nil

        let infiniteFlowJS = """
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
        """

        webView.evaluateJavaScript(infiniteFlowJS) { [weak self] result, error in
            guard let self = self else { return }
            guard self.navigationGeneration == currentGeneration else { return }
            let dict = result as? [String: Any]
            let method = dict?["method"] as? String ?? "unknown"
            Log.web.debug("Infinite Flow dispatched with method: \(method)")

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.selectSongTab()
            }
        }
    }

    public func loadGoogleLogin() {
        NowPlayingManager.shared.flushSessionState(keepCookies: true)
        let urlString = "https://accounts.google.com/ServiceLogin?service=youtube&passive=true&continue=https%3A%2F%2Fmusic.youtube.com%2F"
        guard let url = URL(string: urlString) else { return }
        webView.customUserAgent = YTMWebViewContainer.userAgent
        var request = URLRequest(url: url)
        request.setValue(YTMWebViewContainer.userAgent, forHTTPHeaderField: "User-Agent")
        webView.load(request)
    }

    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: - WKUIDelegate & Navigation Policy for Single-Window Google Auth
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            decisionHandler(.cancel)
            return
        }
        
        if let url = navigationAction.request.url {
            let urlString = url.absoluteString
            if urlString.contains("accounts.google.com/ManageAccount") {
                decisionHandler(.cancel)
                loadMusicHome()
                return
            }
        }
        
        decisionHandler(.allow)
    }
}
