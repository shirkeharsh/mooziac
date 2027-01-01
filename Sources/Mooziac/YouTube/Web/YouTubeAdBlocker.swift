import Foundation
import WebKit

public enum YouTubeAdBlocker {
    public static let ruleListIdentifier = "MooziacYouTubeAdBlockRules"

    /// Injected CSS to hide banner ads, companion cards, promo banners, overlay ads, and anti-adblock / interruption popups
    public static let adHidingCssScript = WKUserScript(
        source: """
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
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    /// Proactive playerResponse / JSON ad-key pruner shared across YouTube, Shorts, and HoverPreview.
    public static let adShieldBootstrapScript = WKUserScript(
        source: """
        (function() {
            'use strict';
            if (window.__mooziacAdShieldBootstrapped) return;
            window.__mooziacAdShieldBootstrapped = true;
            window.__mooziacAdShieldEnabled = true;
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
                    var patchedParse = function parse() {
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

    /// Handles ad overlays safely without jumping currentTime to duration (which causes
    /// black screens or skips real content when the player swaps streams mid-transition).
    public static let instantSkipperScript = WKUserScript(
        source: """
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
            var rateBeforeAd = 1;

            function restoreAfterAd(video) {
                if (!wasAdPlaying) return;
                wasAdPlaying = false;
                window.__mooziacAdActive = false;
                if (video) {
                    video.muted = mutedBeforeAd;
                    try { video.playbackRate = (isFinite(rateBeforeAd) && rateBeforeAd > 0 && rateBeforeAd <= 2) ? rateBeforeAd : 1; } catch(e) {}
                }
            }

            function handleAds() {
                var player = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                var video = document.querySelector('#movie_player video') || document.querySelector('video');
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
                    if (window.__mooziacAdShieldEnabled === false) {
                        restoreAfterAd(video);
                        return;
                    }
                    if (!wasAdPlaying) {
                        mutedBeforeAd = video.muted;
                        rateBeforeAd = video.playbackRate || 1;
                    }
                    wasAdPlaying = true;
                    window.__mooziacAdActive = true;
                    video.muted = true;
                    // Avoid currentTime = duration jumps (causes black frames / skipped real tracks).
                    // Safely speed up short, buffered ad videos and immediately click native skip buttons.
                    try {
                        if (video.readyState >= 2 && isFinite(video.duration) && video.duration > 0 && video.duration <= 240) {
                            if (video.playbackRate < 16) video.playbackRate = 16;
                        }
                    } catch(e) {}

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
                    restoreAfterAd(video);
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
                var video = document.querySelector('#movie_player video') || document.querySelector('video');
                restoreAfterAd(video);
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
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    public static func precompileRules() {
        // Handled cleanly via uBlock Origin Lite WebExtension
    }

    public static func configure(userContentController: WKUserContentController) {
        guard AppSettings.shared.isAdBlockEnabled else {
            Log.adblock.info("AdBlocker is disabled by user settings")
            return
        }

        userContentController.addUserScript(adShieldBootstrapScript)
        userContentController.addUserScript(adHidingCssScript)
        userContentController.addUserScript(instantSkipperScript)
    }
}
