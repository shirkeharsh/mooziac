using System.Text.Json;

namespace Mooziac.Services.Web;

/// <summary>
/// Verbatim JS/CSS injection scripts for WebView2 YouTube Music engine.
/// Includes the window.webkit.messageHandlers shim forwarding both youtubeBridge and mooziacPlayer.
/// </summary>
public static class YtmInjectedScripts
{
    public const string WebKitShimScript = """
        (function() {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.__mooziacShim) return;
            function postChannel(channel, payload) {
                try {
                    if (window.chrome && window.chrome.webview) {
                        window.chrome.webview.postMessage({ channel: channel, payload: payload });
                    }
                } catch (e) {}
            }
            window.webkit = window.webkit || {};
            window.webkit.messageHandlers = {
                __mooziacShim: true,
                nowPlayingHandler: { postMessage: function(p) { postChannel('nowPlayingHandler', p); } },
                youtubeBridge: { postMessage: function(p) { postChannel('youtubeBridge', p); } },
                mooziacPlayer: { postMessage: function(p) { postChannel('youtubeBridge', p); } },
                mooziacHoverPreview: { postMessage: function(p) { postChannel('mooziacHoverPreview', p); } }
            };
        })();
        """;

    /// <summary>
    /// Prevents YouTube/YTM from triggering native "Changes you made may not be saved / Leave page?" beforeunload prompts
    /// during seamless SPA track switches, /video navigation, or playback.
    /// </summary>
    public const string BeforeUnloadShieldScript = """
        (function() {
            if (window.__mooziacBeforeUnloadShield) return;
            window.__mooziacBeforeUnloadShield = true;
            try {
                Object.defineProperty(window, 'onbeforeunload', {
                    configurable: true,
                    enumerable: true,
                    get: function() { return null; },
                    set: function() {}
                });
            } catch (e) {}
            try {
                var origAdd = EventTarget.prototype.addEventListener;
                EventTarget.prototype.addEventListener = function(type, listener, options) {
                    if (typeof type === 'string' && type.toLowerCase() === 'beforeunload') {
                        return;
                    }
                    return origAdd.apply(this, arguments);
                };
            } catch (e) {}
            window.addEventListener('beforeunload', function(ev) {
                try {
                    ev.stopImmediatePropagation();
                    delete ev.returnValue;
                } catch (e) {}
            }, true);
        })();
        """;

    public static string BuildAdShieldScript(bool initialAdBlock) => $$"""
        (function() {
            'use strict';
            window.__mooziacAdShieldEnabled = {{(initialAdBlock ? "true" : "false")}};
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

                if (!window.__mooziacYtmAdFastSkip) {
                    window.__mooziacYtmAdFastSkip = true;
                    var wasAd = false, mutedBefore = false, rateBefore = 1;
                    function restoreAdState(v) {
                        if (!wasAd) return;
                        wasAd = false;
                        window.__mooziacAdActive = false;
                        if (v) {
                            v.muted = mutedBefore;
                            try { v.playbackRate = (isFinite(rateBefore) && rateBefore > 0 && rateBefore <= 2) ? rateBefore : 1; } catch(e) {}
                        }
                    }
                    window.addEventListener('yt-navigate-start', function() {
                        var v = document.querySelector('#movie_player video') || document.querySelector('video');
                        restoreAdState(v);
                    });
                    setInterval(function() {
                        var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                        var v = document.querySelector('#movie_player video') || document.querySelector('video');
                        if (!p || !v) return;
                        if (window.__mooziacAdShieldEnabled === false) { restoreAdState(v); return; }
                        var isAd = !!(p.classList && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
                        if (isAd) {
                            if (!wasAd) {
                                mutedBefore = v.muted;
                                rateBefore = v.playbackRate || 1;
                            }
                            wasAd = true;
                            window.__mooziacAdActive = true;
                            v.muted = true;
                            try {
                                if (v.readyState >= 2 && isFinite(v.duration) && v.duration > 0 && v.duration <= 240) {
                                    if (v.playbackRate < 16) v.playbackRate = 16;
                                }
                            } catch(e) {}
                            var btn = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button, .ytp-ad-skip-button-slot button, .ytp-ad-overlay-close-button');
                            if (btn) try { btn.click(); } catch(e) {}
                        } else if (wasAd) {
                            restoreAdState(v);
                        }
                    }, 400);
                }
            } catch(e) {}
        })();
        """;

    public const string PageVisibilityShieldScript = """
        (function() {
            try {
                if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                    Object.defineProperty(document, 'hidden', { get: function() { return false; }, configurable: true });
                    Object.defineProperty(document, 'visibilityState', { get: function() { return 'visible'; }, configurable: true });
                    Object.defineProperty(document, 'webkitHidden', { get: function() { return false; }, configurable: true });
                    Object.defineProperty(document, 'webkitVisibilityState', { get: function() { return 'visible'; }, configurable: true });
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
        """;

    public const string AudioBootstrapScript = """
        (function() {
            try {
                if (window.location && window.location.hostname.indexOf('music.youtube.com') !== -1) {
                    localStorage.setItem('mooziacPlaybackAudioQuality', 'high');
                    localStorage.setItem('ytmusic_audio_quality', 'AUDIO_QUALITY_HIGH');
                    window.__mooziacAudioQuality = 'AUDIO_QUALITY_HIGH';
                }
            } catch(e) {}
        })();
        """;

    public const string MediaSessionShieldScript = """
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
        """;

    public const string WebPlaybackAudioOutputScript = """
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
                if (window.__mooziacPlaybackSuppressed || window.__mooziacBlockAutoplay) {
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
            window.addEventListener('pagehide', stop);
            window.__mooziacAudioOutput = { prepare, stop };
            if (window.__mooziacAutoplayPending) prepare();
        })();
        """;

    private const string CompactAndDrawerCss = """
        html.mooziac-compact #song-video, html.mooziac-compact #player-video,
        html.mooziac-compact .html5-video-player, html.mooziac-compact video {
            position: fixed !important; left: -9999px !important; top: -9999px !important;
            width: 640px !important; height: 360px !important; opacity: 0.0001 !important;
            pointer-events: none !important; visibility: visible !important; z-index: -999 !important;
        }
        html.mooziac-compact #cinematics, html.mooziac-compact .background-gradient,
        html.mooziac-compact #background-gradient, html.mooziac-compact paper-ripple,
        html.mooziac-compact #cinematics-container, html.mooziac-compact ytm-cinematics,
        html.mooziac-compact .ytp-ce-element, html.mooziac-compact .ytp-cards-teaser,
        html.mooziac-compact .ytp-pause-overlay,
        html.mooziac-compact ytmusic-mealbar-promo-renderer, html.mooziac-compact ytmusic-player-bar-promo-renderer,
        html.mooziac-compact ytmusic-banner-promo-renderer, html.mooziac-compact #player-ads {
            display: none !important; visibility: hidden !important;
        }
        html.mooziac-compact * { backdrop-filter: none !important; }
        html.mooziac-compact #song-image, html.mooziac-compact .song-image {
            display: flex !important; visibility: visible !important; opacity: 1 !important;
            width: 100% !important; height: 100% !important; align-items: center !important;
            justify-content: center !important; position: relative !important;
        }
        html.mooziac-drawer-video, html.mooziac-drawer-video body {
            background: transparent !important; overflow: hidden !important;
        }
        html.mooziac-drawer-video ytmusic-app-layout, html.mooziac-drawer-video ytmusic-player-page,
        html.mooziac-drawer-video #main-panel, html.mooziac-drawer-video ytmusic-player#player,
        html.mooziac-drawer-video #player {
            position: fixed !important; left: 0 !important; top: 0 !important;
            width: 100vw !important; height: 100vh !important; margin: 0 !important; padding: 0 !important;
            z-index: 1000 !important; background: transparent !important; pointer-events: none !important;
        }
        html.mooziac-drawer-video ytmusic-player-page[is-video-mode] #player,
        html.mooziac-drawer-video ytmusic-player,
        html.mooziac-drawer-video ytmusic-player[player-ui-state="MINIPLAYER"],
        html.mooziac-drawer-video ytmusic-player[player-ui-state="INACTIVE"] {
            display: block !important;
            visibility: visible !important;
            opacity: 1 !important;
        }
        html.mooziac-drawer-video #song-video, html.mooziac-drawer-video #player-video,
        html.mooziac-drawer-video .html5-video-player, html.mooziac-drawer-video .html5-video-container {
            position: fixed !important; left: 0 !important; top: 0 !important;
            width: 100vw !important; height: 100vh !important; opacity: 1 !important;
            visibility: visible !important; pointer-events: none !important; z-index: 1001 !important;
            background: transparent !important; overflow: hidden !important;
        }
        html.mooziac-drawer-video video {
            position: fixed !important; left: 0 !important; top: 0 !important;
            width: 100vw !important; height: 100vh !important; min-width: 100vw !important; min-height: 100vh !important;
            object-fit: cover !important; transform: scale(1.06) !important; transform-origin: center center !important;
            opacity: 1 !important; visibility: visible !important;
            pointer-events: none !important; z-index: 1002 !important;
        }
        html.mooziac-drawer-video .html5-video-player > *:not(.html5-video-container),
        html.mooziac-drawer-video ytmusic-app-layout > *:not(ytmusic-player-page):not(#content),
        html.mooziac-drawer-video #mini-guide-background,
        html.mooziac-drawer-video tp-yt-app-drawer {
            display: none !important; visibility: hidden !important; pointer-events: none !important; opacity: 0 !important;
        }
        html.mooziac-drawer-video #song-image, html.mooziac-drawer-video .song-image {
            display: flex !important; position: fixed !important; left: 0 !important; top: 0 !important;
            width: 100vw !important; height: 100vh !important; opacity: 1 !important; visibility: visible !important;
            pointer-events: none !important; z-index: 1000 !important;
            align-items: center !important; justify-content: center !important;
            background: transparent !important; border: none !important; outline: none !important; box-shadow: none !important;
        }
        html.mooziac-drawer-video #song-image #img,
        html.mooziac-drawer-video #song-image img,
        html.mooziac-drawer-video .song-image img {
            display: block !important; margin: auto !important;
            max-width: 100% !important; max-height: 100% !important; object-fit: contain !important;
            border-radius: 8px !important; border: none !important; outline: none !important; box-shadow: none !important;
            pointer-events: none !important;
        }
        html.mooziac-drawer-video .ytp-progress-bar-container, html.mooziac-drawer-video .ytp-progress-bar,
        html.mooziac-drawer-video .ytp-progress-list, html.mooziac-drawer-video .ytp-load-progress,
        html.mooziac-drawer-video .ytp-play-progress, html.mooziac-drawer-video .ytp-hover-progress,
        html.mooziac-drawer-video .ytp-scrubber-container, html.mooziac-drawer-video .ytp-chapter-hover-container,
        html.mooziac-drawer-video .ytp-chrome-top, html.mooziac-drawer-video .ytp-chrome-bottom,
        html.mooziac-drawer-video .ytp-gradient-top, html.mooziac-drawer-video .ytp-gradient-bottom,
        html.mooziac-drawer-video .ytp-pause-overlay, html.mooziac-drawer-video .ytp-ce-element,
        html.mooziac-drawer-video .ytp-cards-teaser, html.mooziac-drawer-video #player-ads,
        html.mooziac-drawer-video ytmusic-mealbar-promo-renderer, html.mooziac-drawer-video ytmusic-player-bar-promo-renderer,
        html.mooziac-drawer-video ytmusic-nav-bar, html.mooziac-drawer-video ytmusic-player-bar,
        html.mooziac-drawer-video ytmusic-player-controls, html.mooziac-drawer-video ytmusic-player-controls-renderer,
        html.mooziac-drawer-video ytmusic-wiz-player-controls, html.mooziac-drawer-video ytmusic-miniplayer,
        html.mooziac-drawer-video ytmusic-guide-renderer, html.mooziac-drawer-video #nav-bar-background,
        html.mooziac-drawer-video ytmusic-app-layout > [slot="nav-bar"],
        html.mooziac-drawer-video ytmusic-app-layout > [slot="player-bar"],
        html.mooziac-drawer-video #player-controls, html.mooziac-drawer-video .player-controls,
        html.mooziac-drawer-video #player ytmusic-player-controls, html.mooziac-drawer-video #player ytmusic-player-controls-renderer,
        html.mooziac-drawer-video #player #player-controls, html.mooziac-drawer-video #player #controls,
        html.mooziac-drawer-video #player .middle-controls, html.mooziac-drawer-video #player .middle-controls-buttons,
        html.mooziac-drawer-video #player [slot="player-controls"],
        html.mooziac-drawer-video #player #hover-elements, html.mooziac-drawer-video #player .hover-elements,
        html.mooziac-drawer-video #player .song-media-controls, html.mooziac-drawer-video #player #song-media-controls,
        html.mooziac-drawer-video #player .controls-overlay, html.mooziac-drawer-video #player ytmusic-menu-renderer,
        html.mooziac-drawer-video #player #play-pause-button, html.mooziac-drawer-video #player .play-pause-button,
        html.mooziac-drawer-video #player .previous-button, html.mooziac-drawer-video #player .next-button,
        html.mooziac-drawer-video #player .shuffle-button, html.mooziac-drawer-video #player .repeat-button,
        html.mooziac-drawer-video #player .top-row-buttons, html.mooziac-drawer-video #player .bottom-row-buttons,
        html.mooziac-drawer-video #player #top-row, html.mooziac-drawer-video #player #bottom-row,
        html.mooziac-drawer-video #player #scrim, html.mooziac-drawer-video #player .scrim,
        html.mooziac-drawer-video #player #overlay, html.mooziac-drawer-video #player .overlay,
        html.mooziac-drawer-video ytmusic-player-page #top-row, html.mooziac-drawer-video ytmusic-player-page .top-bar-buttons,
        html.mooziac-drawer-video ytmusic-player-page #action-bar, html.mooziac-drawer-video ytmusic-player-page #action-buttons,
        html.mooziac-drawer-video ytmusic-player-page yt-icon-button, html.mooziac-drawer-video ytmusic-player-page .collapse-button,
        html.mooziac-drawer-video ytmusic-player-page .fullscreen-button, html.mooziac-drawer-video ytmusic-player-page ytmusic-menu-renderer,
        html.mooziac-drawer-video ytmusic-player-page .menu, html.mooziac-drawer-video ytmusic-player-page #menu,
        html.mooziac-drawer-video #collapse-button, html.mooziac-drawer-video .collapse-button,
        html.mooziac-drawer-video .dropdown-button, html.mooziac-drawer-video #dropdown-button,
        html.mooziac-drawer-video ytmusic-player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video #player > *:not(#song-image):not(#song-video):not(#player-video):not(.html5-video-player):not(video),
        html.mooziac-drawer-video #cinematics, html.mooziac-drawer-video .background-gradient,
        html.mooziac-drawer-video #background-gradient, html.mooziac-drawer-video #side-panel {
            display: none !important; visibility: hidden !important; pointer-events: none !important; opacity: 0 !important;
        }
        html.mooziac-drawer-video.mooziac-drawer-has-video #song-image,
        html.mooziac-drawer-video.mooziac-drawer-has-video .song-image {
            display: none !important;
        }

        /* View-only stage: paint nothing except the video (or the artwork when there is no video).
           Does not depend on YouTube's control class names, so new overlays stay hidden too. */
        html.mooziac-drawer-video {
            width: 100vw !important; height: 100vh !important;
            clip-path: inset(0 round 22px 22px 10px 10px) !important;
        }
        html.mooziac-drawer-video body *:not(video) { visibility: hidden !important; }
        html.mooziac-drawer-video video { visibility: visible !important; }
        html.mooziac-drawer-video:not(.mooziac-drawer-has-video) #song-image img { visibility: visible !important; }
        html.mooziac-drawer-video video::-webkit-media-controls { display: none !important; }
        /* A transformed/contained ancestor would trap the fixed-position video off screen. */
        html.mooziac-drawer-video .mooziac-video-path:not(#mz1):not(#mz2):not(#mz3):not(#mz4):not(#mz5) {
            display: block !important; opacity: 1 !important; transform: none !important;
            filter: none !important; perspective: none !important; contain: none !important;
            will-change: auto !important; clip-path: none !important; overflow: visible !important;
        }
        """;

    public static string BuildCompactCssBootScript()
    {
        string cssJson = JsonSerializer.Serialize(CompactAndDrawerCss);
        return $$"""
            (function() {
                function initCss() {
                    if (document.getElementById('mooziac-compact-css')) return;
                    var style = document.createElement('style');
                    style.id = 'mooziac-compact-css';
                    style.textContent = {{cssJson}};
                    (document.head || document.documentElement).appendChild(style);
                    document.documentElement.classList.add('mooziac-compact');
                    window.__mooziacSetCompactMode = function(enabled) {
                        initCss();
                        document.documentElement.classList.toggle('mooziac-compact', !!enabled);
                        if (!enabled) {
                            document.documentElement.classList.remove('mooziac-drawer-video');
                            document.documentElement.classList.remove('mooziac-drawer-has-video');
                        }
                    };
                    function markVideoPath() {
                        var v = document.querySelector('video');
                        if (!v || (v.parentElement && v.parentElement.classList.contains('mooziac-video-path'))) return;
                        v.controls = false;
                        var el = v.parentElement;
                        while (el && el !== document.body && el !== document.documentElement) {
                            el.classList.add('mooziac-video-path');
                            el = el.parentElement || (el.getRootNode && el.getRootNode().host);
                        }
                    }
                    function checkDrawerVideo() {
                        if (!document.documentElement.classList.contains('mooziac-drawer-video')) return;
                        markVideoPath();
                        var avToggle = document.querySelector('ytmusic-av-toggle');
                        var isExplicitSongMode = !!(avToggle && avToggle.querySelector('button[aria-label*="Song" i][aria-pressed="true"], [aria-pressed="true"][aria-label*="Song" i]'));
                        var isExplicitVideoMode = !!(avToggle && avToggle.querySelector('button[aria-label*="Video" i][aria-pressed="true"], [aria-pressed="true"][aria-label*="Video" i]'));
                        var video = document.querySelector('video');
                        if (isExplicitSongMode && !isExplicitVideoMode) {
                            document.documentElement.classList.remove('mooziac-drawer-has-video');
                            return;
                        }
                        if (isExplicitVideoMode || (video && video.videoWidth > 0 && video.videoHeight > 0)) {
                            document.documentElement.classList.add('mooziac-drawer-has-video');
                        } else if (video && video.readyState >= 2 && video.videoWidth === 0) {
                            document.documentElement.classList.remove('mooziac-drawer-has-video');
                        }
                    }
                    window.__mooziacCheckDrawerVideo = checkDrawerVideo;
                    window.__mooziacSetDrawerVideoMode = function(enabled) {
                        initCss();
                        if (enabled) {
                            document.documentElement.classList.remove('mooziac-compact');
                            document.documentElement.classList.add('mooziac-drawer-video');
                            var v = document.querySelector('video');
                            if (v) {
                                v.style.width = '100vw';
                                v.style.height = '100vh';
                                v.style.left = '0px';
                                v.style.top = '0px';
                            }
                            checkDrawerVideo();
                            try { window.dispatchEvent(new Event('resize')); } catch(e) {}
                            setTimeout(function() {
                                try { checkDrawerVideo(); window.dispatchEvent(new Event('resize')); } catch(e) {}
                            }, 120);
                        } else {
                            document.documentElement.classList.remove('mooziac-drawer-video');
                            document.documentElement.classList.remove('mooziac-drawer-has-video');
                            document.documentElement.classList.add('mooziac-compact');
                        }
                    };
                    ['loadedmetadata', 'loadeddata', 'canplay', 'playing', 'timeupdate', 'resize'].forEach(function(evt) {
                        document.addEventListener(evt, function(event) {
                            if (event.target && event.target.tagName === 'VIDEO') checkDrawerVideo();
                        }, true);
                    });
                }
                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', initCss);
                } else {
                    initCss();
                }
            })();
            """;
    }

    public const string ObserverBootScript = """
        (function() {
            function startObserver() {
                if (window.ytmObserverInjected) return;
                window.ytmObserverInjected = true;
                if (typeof window.mooziacLyricsActive === 'undefined') window.mooziacLyricsActive = true;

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
                document.addEventListener('compositionstart', function() { mooziacIsComposing = true; mooziacReportFocus(true); }, true);
                document.addEventListener('compositionend', function() { mooziacIsComposing = false; mooziacReportFocus(mooziacIsEditable(document.activeElement)); }, true);
                document.addEventListener('focusin', function(e) { if (mooziacIsEditable(e.target)) mooziacReportFocus(true); }, true);
                document.addEventListener('focusout', function() {
                    if (mooziacIsComposing) return;
                    setTimeout(function() {
                        if (!mooziacIsComposing) mooziacReportFocus(mooziacIsEditable(document.activeElement));
                    }, 50);
                }, true);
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
                var lastAudioDiagCheck = 0, lastIsPlaying = null, lastTime = 0, lastPostTime = 0;
                var lastTrackEndedPostTime = 0, lastReportedErrorKey = "";

                function isAdShowing() {
                    var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    if (mp && mp.classList && (mp.classList.contains('ad-showing') || mp.classList.contains('ad-interrupting'))) return true;
                    return false;
                }

                function notifyTrackEnded(source) {
                    var now = Date.now();
                    if (now - lastTrackEndedPostTime < 2500) return;
                    var video = document.querySelector('video');
                    var curTime = (video && video.currentTime) || 0;
                    var dur = (video && video.duration) || 0;
                    if (isAdShowing()) return;
                    if (dur > 20.0 && curTime < (dur - 3.0)) return;
                    lastTrackEndedPostTime = now;

                    if (window.ytmRepeatMode === 1) {
                        try {
                            var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                            if (player && typeof player.seekTo === 'function') {
                                player.seekTo(0);
                                if (typeof player.playVideo === 'function') player.playVideo();
                            } else if (video) {
                                video.currentTime = 0; video.play();
                            }
                        } catch(e) {}
                        return;
                    }

                    window.__mooziacAutoplayPending = true;
                    if (window.__mooziacAudioOutput) window.__mooziacAudioOutput.prepare();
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
                        var isPlaying = false, currentTime = 0, duration = 0, playbackRate = 1.0, hasVideo = false;
                        if (video) {
                            isPlaying = !video.paused && !video.ended && (video.readyState > 2 || window.__mooziacAutoplayPending === true);
                            currentTime = video.currentTime || 0;
                            duration = video.duration || 0;
                            playbackRate = video.playbackRate || 1.0;
                            hasVideo = (video.videoWidth > 0 && video.videoHeight > 0);
                        }
                        try {
                            var avToggle = document.querySelector('ytmusic-av-toggle');
                            if (avToggle) {
                                var isExplicitSong = !!avToggle.querySelector('button[aria-label*="Song" i][aria-pressed="true"], [aria-pressed="true"][aria-label*="Song" i]');
                                var isExplicitVideo = !!avToggle.querySelector('button[aria-label*="Video" i][aria-pressed="true"], [aria-pressed="true"][aria-label*="Video" i]');
                                if (isExplicitSong && !isExplicitVideo) hasVideo = false;
                                else if (isExplicitVideo) hasVideo = true;
                            }
                        } catch(e) {}
                        if (video && duration > 5.0 && currentTime >= (duration - 0.65)) {
                            notifyTrackEnded('timeNearEnd');
                        }
                        var now = Date.now();
                        var quickTitleEl = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                        var quickTitle = quickTitleEl ? (quickTitleEl.textContent || '').trim() : '';
                        if (Math.abs(currentTime - lastTime) > 1.2 || lastIsPlaying !== isPlaying || (quickTitle && quickTitle !== cachedTitle) || (currentTime < 1.5 && lastTime > 4.0)) {
                            force = true;
                        }
                        if (!force && !isPlaying && lastIsPlaying === false && Math.abs(currentTime - lastTime) < 0.1) return;
                        var minInterval = window.mooziacPanelVisible ? 1000 : 2000;
                        if (!force && isPlaying && (now - lastPostTime < minInterval)) return;
                        lastPostTime = now;
                        lastIsPlaying = isPlaying;
                        lastTime = currentTime;

                        if (isAdShowing()) {
                            window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                                isAd: true, isPlaying: isPlaying, currentTime: currentTime, duration: duration,
                                playbackRate: playbackRate, title: cachedTitle || "", artist: cachedArtist || "",
                                album: cachedAlbum || "", artworkUrl: cachedArtwork || "", pageUrl: window.location.href,
                                videoId: cachedVideoId || "", trackID: cachedVideoId || "", isLiked: false,
                                isShuffle: false, isRepeat: false, audioItag: "", audioCodecs: "", audioBitrate: "", hasVideo: hasVideo
                            });
                            return;
                        }

                        var titleElem = document.querySelector('ytmusic-player-bar .title') || document.querySelector('.ytmusic-player-bar.title');
                        var artistElem = document.querySelector('ytmusic-player-bar .byline') || document.querySelector('.ytmusic-player-bar.byline');
                        var liveDomTitle = titleElem ? (titleElem.innerText || titleElem.textContent || '').trim() : '';
                        var liveDomArtist = artistElem ? (artistElem.innerText || artistElem.textContent || '').trim() : '';

                        var livePlayerData = null;
                        try {
                            var playerEl = document.querySelector('#movie_player') || (document.querySelector('ytmusic-player') && document.querySelector('ytmusic-player').playerApi);
                            if (playerEl && typeof playerEl.getVideoData === 'function') livePlayerData = playerEl.getVideoData();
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

                        if (livePlayerVideoId && livePlayerVideoId !== cachedVideoId) {
                            cachedArtwork = "";
                        }
                        if (liveDomTitle) cachedTitle = liveDomTitle;
                        else if (livePlayerTitle) cachedTitle = livePlayerTitle;
                        if (liveDomArtist) cachedArtist = liveDomArtist;
                        else if (livePlayerArtist) cachedArtist = livePlayerArtist;
                        if (livePlayerVideoId) cachedVideoId = livePlayerVideoId;

                        function normalizeArtUrl(rawUrl) {
                            if (!rawUrl || typeof rawUrl !== 'string') return '';
                            var u = rawUrl.trim();
                            if (u.indexOf('//') === 0) u = 'https:' + u;
                            if (u.indexOf('http') !== 0) return '';
                            if (u.indexOf('lh3.googleusercontent.com') !== -1 || u.indexOf('yt3.ggpht.com') !== -1) {
                                u = u.replace(/=w\d+-h\d+[^"&]*/, '=w544-h544-l90-rj');
                                u = u.replace(/=s\d+[^"&]*/, '=s544-c-k-c0x00ffffff-no-rj');
                            }
                            return u;
                        }

                        var resolvedArt = '';
                        try {
                            if (navigator.mediaSession && navigator.mediaSession.metadata && navigator.mediaSession.metadata.artwork) {
                                var msArt = navigator.mediaSession.metadata.artwork;
                                for (var mIdx = msArt.length - 1; mIdx >= 0; mIdx--) {
                                    resolvedArt = normalizeArtUrl(msArt[mIdx] && msArt[mIdx].src);
                                    if (resolvedArt) break;
                                }
                            }
                        } catch(e) {}

                        if (!resolvedArt) {
                            var barArt = document.querySelector('ytmusic-player-bar .image') || document.querySelector('ytmusic-player-bar img#img') || document.querySelector('ytmusic-player-bar img');
                            resolvedArt = normalizeArtUrl(barArt && (barArt.currentSrc || barArt.src));
                        }
                        if (!resolvedArt) {
                            var songImg = document.querySelector('#song-image img') || document.querySelector('.song-image img');
                            resolvedArt = normalizeArtUrl(songImg && (songImg.currentSrc || songImg.src));
                        }
                        if (resolvedArt) {
                            cachedArtwork = resolvedArt;
                        } else if (!cachedArtwork && cachedVideoId) {
                            cachedArtwork = "https://i.ytimg.com/vi/" + cachedVideoId + "/hqdefault.jpg";
                        }

                        var currentIsLiked = false;
                        try {
                            var likeRenderer = document.querySelector('ytmusic-player-bar ytmusic-like-button-renderer');
                            if (likeRenderer) {
                                currentIsLiked = (likeRenderer.getAttribute('like-status') || '').toUpperCase() === 'LIKE';
                            }
                        } catch(e) {}
                        cachedIsLiked = currentIsLiked;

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
                            trackID: cachedVideoId || ((cachedTitle || "") + "_" + (cachedArtist || "")),
                            isLiked: currentIsLiked,
                            isShuffle: cachedShuffle,
                            isRepeat: cachedRepeat,
                            audioItag: cachedAudioDiag.itag,
                            audioCodecs: cachedAudioDiag.codecs,
                            audioBitrate: cachedAudioDiag.bitrate,
                            loudnessDb: null,
                            hasVideo: hasVideo
                        });
                    } catch(e) {}
                }

                function bypassAdsAndPopups() {
                    try {
                        if (window.__mooziacAdActive || window.__mooziacAdShieldEnabled === false) return;
                        var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                        var video = document.querySelector('#movie_player video') || document.querySelector('video');
                        if (!video) return;
                        var isAd = !!(mp && mp.classList && (mp.classList.contains('ad-showing') || mp.classList.contains('ad-interrupting')));
                        if (isAd) {
                            if (!window.__mooziacAdMuted) { window.__mooziacAdPrevMuted = video.muted; }
                            window.__mooziacAdMuted = true;
                            video.muted = true;
                            var skipBtns = document.querySelectorAll('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-slot button, .ytp-ad-overlay-close-button');
                            for (var i = 0; i < skipBtns.length; i++) { try { skipBtns[i].click(); } catch(e) {} }
                        } else if (window.__mooziacAdMuted) {
                            window.__mooziacAdMuted = false;
                            video.muted = !!window.__mooziacAdPrevMuted;
                        }
                    } catch(e) {}
                }

                function dismissPromoDialogs() {
                    try {
                        var dismissBtns = document.querySelectorAll(
                            'ytmusic-mealbar-promo-renderer #dismiss-button button, ' +
                            'ytmusic-banner-promo-renderer #dismiss-button button, ' +
                            'ytmusic-dialog #dismiss-button button, ' +
                            'ytmusic-you-there-renderer #button, ' +
                            'tp-yt-paper-dialog #dismiss-button'
                        );
                        for (var d = 0; d < dismissBtns.length; d++) { try { dismissBtns[d].click(); } catch(e) {} }
                    } catch(e) {}
                }

                function bindVideoEvents() {
                    var video = document.querySelector('video');
                    if (video && !video.ytmBound) {
                        video.ytmBound = true;
                        ['play', 'playing', 'ended', 'loadedmetadata', 'loadeddata', 'canplay', 'pause', 'ratechange', 'seeked'].forEach(function(evt) {
                            video.addEventListener(evt, function() { updateNowPlaying(true); });
                        });
                        video.addEventListener('timeupdate', function() { updateNowPlaying(false); });
                        video.addEventListener('ended', function() { notifyTrackEnded('domEnded'); });
                    }
                }

                bindVideoEvents();
                setInterval(function() { bindVideoEvents(); }, 2500);
                setInterval(bypassAdsAndPopups, 250);
                setInterval(dismissPromoDialogs, 3500);
                window.__mooziacUpdateNowPlaying = updateNowPlaying;
            }
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', startObserver);
            } else {
                startObserver();
            }
        })();
        """;
}
