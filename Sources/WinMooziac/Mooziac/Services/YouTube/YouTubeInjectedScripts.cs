using System.Text.Json;

namespace Mooziac.Services.YouTube;

/// <summary>
/// Injected JavaScript modules for YouTube Video Mode:
/// bridge shim, video state observer, Ad Shield (with Creator Whitelist), SponsorBlock (+ music_offtopic + colored seekbar markers),
/// Return YouTube Dislike, and Quality Control. Mirrors YouTube/*.swift.
/// </summary>
public static class YouTubeInjectedScripts
{
    public static string BuildBridgeShimAndObserver(bool hideShorts)
    {
        string hideCss = hideShorts
            ? "ytd-reel-shelf-renderer, ytd-rich-section-renderer:has(a[href*='/shorts']), ytd-mini-guide-entry-renderer[aria-label='Shorts'], a[title='Shorts'] { display: none !important; }"
            : "";

        return $$"""
            (function() {
                if (window.__mooziacYtBridgeInstalled) return;
                window.__mooziacYtBridgeInstalled = true;

                window.webkit = window.webkit || {};
                window.webkit.messageHandlers = window.webkit.messageHandlers || {};
                function post(msg) {
                    try {
                        if (window.chrome && window.chrome.webview)
                            window.chrome.webview.postMessage({ channel: 'youtubeBridge', payload: msg });
                    } catch(e) {}
                }
                window.webkit.messageHandlers.youtubeBridge = { postMessage: post };
                window.webkit.messageHandlers.mooziacPlayer = { postMessage: post };

                var hideCss = {{JsonSerializer.Serialize(hideCss)}};
                if (hideCss) {
                    var st = document.createElement('style');
                    st.textContent = hideCss;
                    (document.head || document.documentElement).appendChild(st);
                }

                function isEditable(el) {
                    if (!el) return false;
                    if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT' || el.isContentEditable) return true;
                    return !!(el.closest && el.closest('input, textarea, select, [contenteditable="true"]'));
                }
                document.addEventListener('focusin', function(e) {
                    post({ event: 'focusChanged', isEditable: isEditable(e.target) });
                }, true);
                document.addEventListener('focusout', function() {
                    setTimeout(function() { post({ event: 'focusChanged', isEditable: isEditable(document.activeElement) }); }, 50);
                }, true);

                function emitState() {
                    try {
                        var v = document.querySelector('video');
                        var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                        var url = window.location.href;
                        var m = url.match(/[?&]v=([A-Za-z0-9_-]{11})/);
                        var vid = m ? m[1] : '';
                        var titleEl = document.querySelector('h1.ytd-watch-metadata yt-formatted-string, #title h1 yt-formatted-string');
                        var chEl = document.querySelector('#owner #channel-name a, ytd-channel-name a');
                        var title = titleEl ? titleEl.textContent.trim() : document.title.replace(' - YouTube', '').trim();
                        var channel = chEl ? chEl.textContent.trim() : '';
                        var isAd = !!(p && p.classList && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
                        var quality = (p && typeof p.getPlaybackQuality === 'function') ? p.getPlaybackQuality() : 'auto';
                        var available = (p && typeof p.getAvailableQualityLevels === 'function') ? p.getAvailableQualityLevels() : [];

                        post({
                            event: 'state',
                            videoId: vid,
                            title: title,
                            channel: channel,
                            isPlaying: !!(v && !v.paused && !v.ended),
                            currentTime: v ? (v.currentTime || 0) : 0,
                            duration: v ? (v.duration || 0) : 0,
                            isAd: isAd,
                            isShorts: url.indexOf('/shorts/') !== -1,
                            isMuted: v ? !!v.muted : false,
                            volume: v ? (v.volume ?? 1) : 1,
                            quality: quality,
                            availableQualities: available
                        });
                    } catch(e) {}
                }

                setInterval(emitState, 500);
            })();
            """;
    }

    public static string BuildAdBlockerAndWhitelistScript(bool enabled, IReadOnlyList<string> whitelistedChannels)
    {
        if (!enabled) return "";
        string whitelistJson = JsonSerializer.Serialize(whitelistedChannels);

        return $$"""
            (function() {
                if (window.__mooziacYtAdShield) return;
                window.__mooziacYtAdShield = true;
                var whitelist = {{whitelistJson}};

                function isChannelWhitelisted() {
                    var chEl = document.querySelector('#owner #channel-name a, ytd-channel-name a');
                    var ch = chEl ? chEl.textContent.trim().toLowerCase() : '';
                    return ch && whitelist.some(function(w) { return w.toLowerCase() === ch; });
                }

                var wasAd = false;
                var mutedBeforeAd = false;
                var rateBeforeAd = 1;

                function restoreAfterAd(v) {
                    if (!wasAd) return;
                    wasAd = false;
                    window.__mooziacAdActive = false;
                    if (v) {
                        v.muted = mutedBeforeAd;
                        try { v.playbackRate = (isFinite(rateBeforeAd) && rateBeforeAd > 0 && rateBeforeAd <= 2) ? rateBeforeAd : 1; } catch(e) {}
                    }
                }

                window.addEventListener('yt-navigate-start', function() {
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    restoreAfterAd(v);
                });

                setInterval(function() {
                    var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    var v = document.querySelector('#movie_player video') || document.querySelector('video');
                    if (isChannelWhitelisted() || window.__mooziacAdShieldEnabled === false) {
                        restoreAfterAd(v);
                        return;
                    }
                    var isAd = !!(p && p.classList && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
                    if (isAd && v) {
                        if (!wasAd) {
                            mutedBeforeAd = v.muted;
                            rateBeforeAd = v.playbackRate || 1;
                        }
                        wasAd = true;
                        window.__mooziacAdActive = true;
                        v.muted = true;
                        try {
                            if (v.readyState >= 2 && isFinite(v.duration) && v.duration > 0 && v.duration <= 240) {
                                if (v.playbackRate < 16) v.playbackRate = 16;
                            }
                        } catch(e) {}
                        var skipBtn = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button, .ytp-ad-skip-button-slot button, .ytp-ad-overlay-close-button');
                        if (skipBtn) try { skipBtn.click(); } catch(e) {}
                    } else if (wasAd) {
                        restoreAfterAd(v);
                    }
                    document.querySelectorAll('ytd-ad-slot-renderer, ytd-banner-promo-renderer, #masthead-ad, ytd-promoted-sparkles-web-renderer')
                        .forEach(function(el) { el.style.display = 'none'; });
                }, 400);
            })();
            """;
    }

    public static string BuildSponsorBlockScript(bool enabled)
    {
        if (!enabled) return "";
        return """
            (function() {
                if (window.__mooziacSponsorBlockInjected) return;
                window.__mooziacSponsorBlockInjected = true;

                const API = 'https://sponsor.ajay.app/api/skipSegments';
                const CATS = JSON.stringify(['sponsor','intro','outro','selfpromo','interaction','preview','music_offtopic']);
                const COLORS = {
                    sponsor: '#00D400', intro: '#00FFFF', outro: '#0202ED',
                    selfpromo: '#FFFF00', interaction: '#CC00FF', preview: '#008FD6', music_offtopic: '#FF9900'
                };
                let currentVid = '';
                let segments = [];
                let lastSkip = -1;

                function paintSeekbarMarkers() {
                    var bar = document.querySelector('.ytp-progress-bar');
                    var v = document.querySelector('video');
                    if (!bar || !v || !v.duration || !isFinite(v.duration)) return;
                    var layer = bar.querySelector('.mooziac-sb-layer');
                    if (!layer) {
                        layer = document.createElement('div');
                        layer.className = 'mooziac-sb-layer';
                        layer.style.cssText = 'position:absolute;inset:0;pointer-events:none;z-index:35;';
                        bar.appendChild(layer);
                    }
                    layer.innerHTML = '';
                    segments.forEach(function(seg) {
                        var leftPct = Math.max(0, Math.min(100, (seg.start / v.duration) * 100));
                        var widthPct = Math.max(0.3, Math.min(100 - leftPct, ((seg.end - seg.start) / v.duration) * 100));
                        var marker = document.createElement('div');
                        marker.style.cssText = 'position:absolute;top:0;bottom:0;left:' + leftPct + '%;width:' + widthPct + '%;background:' + (COLORS[seg.category] || '#00D400') + ';opacity:0.85;';
                        layer.appendChild(marker);
                    });
                }

                function loadForVideo(vid) {
                    if (!vid || vid === currentVid) return;
                    currentVid = vid;
                    segments = [];
                    lastSkip = -1;
                    fetch(API + '?videoID=' + encodeURIComponent(vid) + '&categories=' + encodeURIComponent(CATS))
                        .then(function(r) { return r.ok ? r.json() : []; })
                        .then(function(data) {
                            if (!Array.isArray(data)) return;
                            segments = data.map(function(i) { return { start: i.segment[0], end: i.segment[1], category: i.category }; });
                            paintSeekbarMarkers();
                            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                                window.webkit.messageHandlers.youtubeBridge.postMessage({ event: 'sponsorSegmentsLoaded', videoId: vid, segments: segments });
                            }
                        }).catch(function(){});
                }

                setInterval(function() {
                    var m = window.location.href.match(/[?&]v=([A-Za-z0-9_-]{11})/);
                    var vid = m ? m[1] : '';
                    if (vid && vid !== currentVid) loadForVideo(vid);
                    var v = document.querySelector('video');
                    var p = document.getElementById('movie_player');
                    var isAd = p && p.classList && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting'));
                    if (v && !isAd && !v.paused && segments.length) {
                        var t = v.currentTime;
                        for (var i = 0; i < segments.length; i++) {
                            var s = segments[i];
                            if (t >= s.start && t < (s.end - 0.2) && Math.abs(lastSkip - s.end) > 0.5) {
                                lastSkip = s.end;
                                v.currentTime = s.end;
                                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.youtubeBridge) {
                                    window.webkit.messageHandlers.youtubeBridge.postMessage({ event: 'sponsorSkipped', category: s.category });
                                }
                                break;
                            }
                        }
                    }
                    if (segments.length) paintSeekbarMarkers();
                }, 450);
            })();
            """;
    }

    public static string BuildReturnYouTubeDislikeScript(bool enabled)
    {
        if (!enabled) return "";
        return """
            (function() {
                if (window.__mooziacRydInjected) return;
                window.__mooziacRydInjected = true;
                let lastVid = '';
                setInterval(function() {
                    var m = window.location.href.match(/[?&]v=([A-Za-z0-9_-]{11})/);
                    var vid = m ? m[1] : '';
                    if (!vid || vid === lastVid) return;
                    lastVid = vid;
                    fetch('https://returnyoutubedislikeapi.com/votes?videoId=' + encodeURIComponent(vid))
                        .then(function(r) { return r.ok ? r.json() : null; })
                        .then(function(d) {
                            if (!d || typeof d.dislikes !== 'number') return;
                            var txt = d.dislikes >= 1000 ? (d.dislikes / 1000).toFixed(1) + 'K' : String(d.dislikes);
                            var btn = document.querySelector('dislike-button-view-model button, #segmented-dislike-button button');
                            if (btn && !btn.querySelector('.mooziac-ryd-count')) {
                                var span = document.createElement('span');
                                span.className = 'mooziac-ryd-count';
                                span.style.cssText = 'margin-left:6px;font-size:12px;font-weight:500;';
                                span.textContent = txt;
                                btn.appendChild(span);
                            }
                        }).catch(function(){});
                }, 1200);
            })();
            """;
    }

    public static string BuildQualityControlScript(string preferredQuality)
    {
        string qJson = JsonSerializer.Serialize(preferredQuality);
        return $$"""
            (function() {
                if (window.__mooziacQualityInjected) return;
                window.__mooziacQualityInjected = true;
                var target = {{qJson}};
                window.__mooziacSetQuality = function(q) {
                    var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    if (!p) return false;
                    try {
                        if (typeof p.setPlaybackQualityRange === 'function') p.setPlaybackQualityRange(q, q);
                        if (typeof p.setPlaybackQuality === 'function') p.setPlaybackQuality(q);
                        return true;
                    } catch(e) { return false; }
                };
                setInterval(function() {
                    var p = document.getElementById('movie_player');
                    if (p && target && target !== 'auto' && !p.__mooziacQualityApplied) {
                        if (window.__mooziacSetQuality(target)) p.__mooziacQualityApplied = true;
                    }
                }, 1500);
            })();
            """;
    }

    public static string BuildMiniEmbedCssScript()
    {
        const string css = """
            html.mooziac-mini-embed, html.mooziac-mini-embed body {
                overflow: hidden !important; background: #000 !important;
            }
            html.mooziac-mini-embed #masthead-container,
            html.mooziac-mini-embed #guide,
            html.mooziac-mini-embed #guide-wrapper,
            html.mooziac-mini-embed ytd-mini-guide-renderer,
            html.mooziac-mini-embed #secondary,
            html.mooziac-mini-embed #below,
            html.mooziac-mini-embed #comments,
            html.mooziac-mini-embed ytd-comments,
            html.mooziac-mini-embed ytd-miniplayer,
            html.mooziac-mini-embed ytd-watch-next-secondary-results-renderer,
            html.mooziac-mini-embed #panels {
                display: none !important;
            }
            html.mooziac-mini-embed #movie_player,
            html.mooziac-mini-embed .html5-video-player {
                position: fixed !important; top: 0 !important; left: 0 !important;
                width: 100vw !important; height: 100vh !important; z-index: 999999 !important;
            }
            html.mooziac-mini-embed .html5-video-container,
            html.mooziac-mini-embed #movie_player video {
                top: 0 !important; left: 0 !important;
                width: 100vw !important; height: 100vh !important; object-fit: contain !important;
            }
            """;
        string cssJson = JsonSerializer.Serialize(css);
        return $$"""
            (function() {
                if (document.getElementById('mooziac-yt-mini-css')) return;
                var st = document.createElement('style');
                st.id = 'mooziac-yt-mini-css';
                st.textContent = {{cssJson}};
                (document.head || document.documentElement).appendChild(st);
            })();
            """;
    }
}
