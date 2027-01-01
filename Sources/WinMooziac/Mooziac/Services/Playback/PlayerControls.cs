using System.Globalization;
using Mooziac.Controls.Web;
using Mooziac.Core.Models;
using Mooziac.Services.Library;

namespace Mooziac.Services.Playback;

/// <summary>
/// Evaluates WebView2 JS playback commands (Play/Pause, Next/Previous, Seek, Repeat, Shuffle, Like, Volume).
/// Mirrors PlayerControls.swift.
/// </summary>
public sealed class PlayerControls
{
    private static readonly Lazy<PlayerControls> LazyInstance = new(() => new PlayerControls());
    public static PlayerControls Shared => LazyInstance.Value;

    private YTMWebView? _webView;
    private ulong _skipGeneration;

    public void AttachWebView(YTMWebView webView) => _webView = webView;

    public Task TogglePlayPauseAsync()
    {
        if (_webView is null) return Task.CompletedTask;
        const string js = """
            (function() {
                var video = document.querySelector('video');
                var isPlaying = video ? (!video.paused && !video.ended) : false;
                var wantsPlay = !isPlaying;
                window.__mooziacAutoplayPending = wantsPlay;
                window.__mooziacPlaybackSuppressed = !wantsPlay;
                window.__mooziacBlockAutoplay = !wantsPlay;
                if (wantsPlay && window.__mooziacAudioOutput) window.__mooziacAudioOutput.prepare();
                else if (!wantsPlay && window.__mooziacAudioOutput) window.__mooziacAudioOutput.stop();
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player && typeof player.getPlayerState === 'function') {
                        var st = player.getPlayerState();
                        if (st === 1) { player.pauseVideo(); return; }
                        if (st === 2 || st === 3 || st === 5 || st === -1) { player.playVideo(); return; }
                    }
                } catch(e) {}
                if (video) {
                    if (video.paused) video.play().catch(function(){});
                    else video.pause();
                    return;
                }
                var btn = document.querySelector('ytmusic-player-bar #play-pause-button, #play-pause-button, .play-pause-button');
                if (btn) btn.click();
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task PauseAsync()
    {
        if (_webView is null) return Task.CompletedTask;
        const string js = """
            (function() {
                window.__mooziacAutoplayPending = false;
                window.__mooziacPlaybackSuppressed = true;
                window.__mooziacBlockAutoplay = true;
                if (window.__mooziacAudioOutput) window.__mooziacAudioOutput.stop();
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player && typeof player.pauseVideo === 'function') { player.pauseVideo(); return; }
                } catch(e) {}
                var v = document.querySelector('video');
                if (v && !v.paused) v.pause();
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task PlayAsync()
    {
        if (_webView is null) return Task.CompletedTask;
        const string js = """
            (function() {
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                if (window.__mooziacAudioOutput) window.__mooziacAudioOutput.prepare();
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player && typeof player.playVideo === 'function') { player.playVideo(); return; }
                } catch(e) {}
                var v = document.querySelector('video');
                if (v && v.paused) v.play().catch(function(){});
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task NextTrackAsync()
    {
        if (_webView is null) return Task.CompletedTask;
        _skipGeneration++;
        ulong gen = _skipGeneration;
        string js = $$"""
            (function() {
                var skipGen = {{gen}};
                window.__mooziacSkipGeneration = skipGen;
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') window.__mooziacAudioOutput.prepare();

                function simulateClick(el) {
                    if (!el) return false;
                    var disabled = el.hasAttribute('disabled') || el.getAttribute('aria-disabled') === 'true';
                    var btn = el.querySelector('button') || el;
                    if (!btn || btn.disabled || btn.getAttribute('aria-disabled') === 'true' || disabled) return false;
                    try {
                        var opts = { bubbles: true, cancelable: true, view: window };
                        btn.dispatchEvent(new MouseEvent('mousedown', opts));
                        btn.dispatchEvent(new MouseEvent('mouseup', opts));
                        btn.dispatchEvent(new MouseEvent('click', opts));
                        if (typeof btn.click === 'function') btn.click();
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
                                    var st = p.getPlayerState();
                                    if (st === 1 || st === 3) return;
                                    if (st === 2 && typeof p.playVideo === 'function') { p.playVideo(); return; }
                                }
                                if (v && v.paused) v.play().catch(function(){});
                            } catch(e) {}
                        }, delay);
                    });
                }

                // Priority 0: Skip active ad if interrupting
                try {
                    var mp = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                    if (mp && mp.classList && (mp.classList.contains('ad-showing') || mp.classList.contains('ad-interrupting'))) {
                        var skips = document.querySelectorAll('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-slot button');
                        for (var s = 0; s < skips.length; s++) { try { skips[s].click(); } catch(e) {} }
                        ensurePlayingSoon();
                        return;
                    }
                } catch(e) {}

                // Priority 1: YTM player bar Next button
                try {
                    var nextBtn = document.querySelector('ytmusic-player-bar .next-button') ||
                                  document.querySelector('.next-button') ||
                                  document.querySelector('#next-button') ||
                                  document.querySelector('tp-yt-paper-icon-button.next-button') ||
                                  document.querySelector('button[aria-label*="Next" i]') ||
                                  document.querySelector('[title*="Next" i]');
                    if (nextBtn && simulateClick(nextBtn)) {
                        ensurePlayingSoon();
                        return;
                    }
                } catch(e) {}

                // Priority 2: Click next queue item in DOM queue
                try {
                    var container = document.querySelector('ytmusic-player-queue #contents, #queue #contents') || document;
                    var items = Array.from(container.querySelectorAll('ytmusic-player-queue-item')).filter(function(el) { return document.body.contains(el); });
                    if (items.length > 0) {
                        var currIdx = items.findIndex(function(el) {
                            return el.hasAttribute('selected') || el.classList.contains('selected') ||
                                   el.getAttribute('play-button-state') === 'playing' || el.getAttribute('play-button-state') === 'paused';
                        });
                        if (currIdx !== -1 && currIdx + 1 < items.length && simulateClick(items[currIdx + 1])) {
                            ensurePlayingSoon();
                            return;
                        }
                    }
                } catch(e) {}

                // Priority 3: Player API fallback
                try {
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.nextVideo === 'function') {
                        p.nextVideo();
                        if (typeof p.playVideo === 'function') p.playVideo();
                        ensurePlayingSoon();
                        return;
                    }
                } catch(e) {}
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task PreviousTrackAsync()
    {
        if (_webView is null) return Task.CompletedTask;
        _skipGeneration++;
        ulong gen = _skipGeneration;
        string js = $$"""
            (function() {
                var skipGen = {{gen}};
                window.__mooziacSkipGeneration = skipGen;
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                if (window.__mooziacAudioOutput && typeof window.__mooziacAudioOutput.prepare === 'function') window.__mooziacAudioOutput.prepare();

                function simulateClick(el) {
                    if (!el) return false;
                    var disabled = el.hasAttribute('disabled') || el.getAttribute('aria-disabled') === 'true';
                    var btn = el.querySelector('button') || el;
                    if (!btn || btn.disabled || btn.getAttribute('aria-disabled') === 'true' || disabled) return false;
                    try {
                        var opts = { bubbles: true, cancelable: true, view: window };
                        btn.dispatchEvent(new MouseEvent('mousedown', opts));
                        btn.dispatchEvent(new MouseEvent('mouseup', opts));
                        btn.dispatchEvent(new MouseEvent('click', opts));
                        if (typeof btn.click === 'function') btn.click();
                        return true;
                    } catch(e) {
                        try { btn.click(); return true; } catch(err) { return false; }
                    }
                }

                try {
                    var prevBtn = document.querySelector('ytmusic-player-bar .previous-button') ||
                                  document.querySelector('.previous-button') ||
                                  document.querySelector('#previous-button') ||
                                  document.querySelector('tp-yt-paper-icon-button.previous-button') ||
                                  document.querySelector('button[aria-label*="Previous" i]') ||
                                  document.querySelector('[title*="Previous" i]');
                    if (prevBtn && simulateClick(prevBtn)) return;
                } catch(e) {}

                try {
                    var container = document.querySelector('ytmusic-player-queue #contents, #queue #contents') || document;
                    var items = Array.from(container.querySelectorAll('ytmusic-player-queue-item')).filter(function(el) { return document.body.contains(el); });
                    if (items.length > 0) {
                        var currIdx = items.findIndex(function(el) {
                            return el.hasAttribute('selected') || el.classList.contains('selected') ||
                                   el.getAttribute('play-button-state') === 'playing' || el.getAttribute('play-button-state') === 'paused';
                        });
                        if (currIdx > 0 && simulateClick(items[currIdx - 1])) return;
                    }
                } catch(e) {}

                try {
                    var p = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (p && typeof p.previousVideo === 'function') {
                        p.previousVideo();
                        if (typeof p.playVideo === 'function') p.playVideo();
                    }
                } catch(e) {}
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task SeekAsync(double seconds)
    {
        if (_webView is null) return Task.CompletedTask;
        string sec = seconds.ToString(CultureInfo.InvariantCulture);
        string js = $$"""
            (function() {
                try {
                    var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                    if (player && typeof player.seekTo === 'function') {
                        var dur = player.getDuration() || 0;
                        if (dur > 5.0 && {{sec}} >= (dur - 1.5)) {
                            window.webkit.messageHandlers.nowPlayingHandler.postMessage({
                                event: 'videoEnded', videoId: '', currentTime: dur, duration: dur, isAd: false, source: 'seekPastEnd'
                            });
                            return;
                        }
                        player.seekTo({{sec}}, true);
                        return;
                    }
                } catch(e) {}
                var v = document.querySelector('video');
                if (v) v.currentTime = {{sec}};
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task SetRepeatModeAsync(RepeatMode mode)
    {
        ObserverBridge.Shared.RepeatMode = mode;
        if (_webView is null) return Task.CompletedTask;
        string js = $$"""
            (function() {
                window.ytmRepeatMode = {{(int)mode}};
                var v = document.querySelector('video');
                if (v) v.loop = false;
                var p = document.getElementById('movie_player') || document.querySelector('.html5-video-player');
                if (p && typeof p.setLoop === 'function') p.setLoop({{(mode == RepeatMode.One ? "true" : "false")}});
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task SetShuffleAsync(bool active)
    {
        ObserverBridge.Shared.IsShuffleActive = active;
        if (_webView is null) return Task.CompletedTask;
        string js = $$"""
            (function() {
                window.ytmShuffleActive = {{(active ? "true" : "false")}};
                var sBtn = document.querySelector('ytmusic-player-bar .shuffle-button, button[aria-label*="Shuffle" i]');
                if (sBtn) (sBtn.querySelector('button') || sBtn).click();
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public void SetOnlineLike(bool desired)
    {
        var st = ObserverBridge.Shared.CurrentState;
        if (string.IsNullOrEmpty(st.VideoId)) return;
        LikedSongsManager.Shared.RecordOnlineLikeToggle(desired, st.VideoId, st.Title, st.Artist, st.Album, st.ArtworkUrl, st.Duration);
    }
}
