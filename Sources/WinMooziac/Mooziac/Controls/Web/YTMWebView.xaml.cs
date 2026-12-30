using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;
using Mooziac.Services.Account;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.Web;

namespace Mooziac.Controls.Web;

public sealed partial class YTMWebView : UserControl
{
    private static readonly string[] BlockedHosts =
    [
        "google-analytics.com",
        "doubleclick.net",
        "googletagmanager.com",
        "googleadservices.com",
        "googlesyndication.com",
        "googletagservices.com",
        "mobileads.google.com",
        "adsafeprotected.com",
        "scorecardresearch.com",
        "quantserve.com",
        "adservice.google.com",
        "pagead2.googlesyndication.com"
    ];

    private bool _initialized;
    private string _pendingNavigateUrl = string.Empty;
    private bool _isCompactMode = true;
    private bool _isDrawerVideoMode;
    private bool _hasRestoredInitialPosition;
    private bool _shouldRestoreSavedTime;
    private bool _autoPlayOnHomeLoad;
    private string _videoToRestoreOnLaunch = string.Empty;

    private bool _isRecoveringFromTermination;
    private string _recoveryVideoId = string.Empty;
    private double _recoveryTime;
    private bool _recoveryResumePlayback;
    private DispatcherQueueTimer? _recoveryWatchdog;
    private ulong _navigationGeneration;

    public event Action<string, JsonElement>? WebMessageChannelReceived;
    public event Action? RuntimeMissingDetected;

    public YTMWebView()
    {
        InitializeComponent();

        NetworkMonitor.Shared.StatusChanged += OnNetworkStatusChanged;
        NetworkMonitor.Shared.Reconnected += OnNetworkReconnected;
    }

    public CoreWebView2? Core => WebViewControl.CoreWebView2;

    public string CurrentUrl => WebViewControl.Source?.AbsoluteUri ?? string.Empty;

    public async Task InitializeAsync()
    {
        if (_initialized) return;

        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _))
        {
            RuntimeMissingDetected?.Invoke();
            return;
        }

        _initialized = true;
        var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
        await WebViewControl.EnsureCoreWebView2Async(env);

        var core = WebViewControl.CoreWebView2;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.AreDefaultScriptDialogsEnabled = false;

        AccountSessionManager.Shared.AttachCookieManager(core.CookieManager, DispatcherQueue);
        if (AccountSessionManager.Shared.ConsumePendingCookieClear())
        {
            try { core.CookieManager.DeleteAllCookies(); } catch { }
        }
        YtmClient.Shared.InPageFetchProvider = PostViaWebViewIfReadyAsync;

        await InjectBootScriptsAsync(core);

        core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += OnWebResourceRequested;
        core.NewWindowRequested += OnNewWindowRequested;
        core.ScriptDialogOpening += OnScriptDialogOpening;
        core.NavigationStarting += OnNavigationStarting;
        core.NavigationCompleted += OnNavigationCompleted;
        core.ProcessFailed += OnProcessFailed;
        core.WebMessageReceived += OnWebMessageReceived;

        try { WebViewControl.DefaultBackgroundColor = Colors.Transparent; } catch { }

        if (!string.IsNullOrEmpty(_pendingNavigateUrl))
        {
            string url = _pendingNavigateUrl;
            _pendingNavigateUrl = string.Empty;
            Navigate(url);
            return;
        }

        LoadInitialSession();
    }

    private static void OnScriptDialogOpening(CoreWebView2 sender, CoreWebView2ScriptDialogOpeningEventArgs args)
    {
        if (args.Kind == CoreWebView2ScriptDialogKind.Beforeunload ||
            args.Kind == CoreWebView2ScriptDialogKind.Confirm)
        {
            args.Accept();
        }
    }

    private static async Task InjectBootScriptsAsync(CoreWebView2 core)
    {
        bool adBlock = SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BeforeUnloadShieldScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.WebKitShimScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BuildAdShieldScript(adBlock));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.PageVisibilityShieldScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.AudioBootstrapScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.MediaSessionShieldScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.WebPlaybackAudioOutputScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BuildCompactCssBootScript());
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.ObserverBootScript);
    }

    private void LoadInitialSession()
    {
        string targetVideoId = SettingsService.Shared.Read(d => d.LastVideoId);
        string savedUrl = SettingsService.Shared.Read(d => d.LastUrl);
        string? targetUrl = null;

        if (!string.IsNullOrEmpty(savedUrl) &&
            savedUrl.Contains("music.youtube.com", StringComparison.OrdinalIgnoreCase) &&
            savedUrl.Contains("watch?v=", StringComparison.OrdinalIgnoreCase))
        {
            targetUrl = savedUrl;
        }
        else if (!string.IsNullOrEmpty(targetVideoId))
        {
            targetUrl = $"https://music.youtube.com/watch?v={targetVideoId}&list=RDAMVM{targetVideoId}";
        }

        _videoToRestoreOnLaunch = targetVideoId;
        if (targetUrl is not null)
        {
            _shouldRestoreSavedTime = true;
            Navigate(targetUrl);
        }
        else
        {
            _shouldRestoreSavedTime = false;
            SettingsService.Shared.Update(d => d.LastTime = 0.0);
            Navigate("https://music.youtube.com/");
        }
    }

    public void Navigate(string url)
    {
        if (WebViewControl.CoreWebView2 is null)
        {
            _pendingNavigateUrl = url;
            return;
        }
        if (Uri.TryCreate(url, UriKind.Absolute, out var uri))
        {
            WebViewControl.Source = uri;
        }
    }

    public void LoadMusicHome(bool autoPlayRandom = false)
    {
        _autoPlayOnHomeLoad = autoPlayRandom;
        Navigate("https://music.youtube.com/");
    }

    public void LoadGoogleSignIn()
    {
        Navigate("https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F");
    }

    public void ReloadPlayerEngine(bool forceHome = false)
    {
        if (forceHome || !CurrentUrl.Contains("music.youtube.com", StringComparison.OrdinalIgnoreCase))
        {
            LoadMusicHome();
        }
        else
        {
            WebViewControl.Reload();
        }
    }

    public void ParkOnPlayerPage()
    {
        if (CurrentUrl.Contains("watch?v=", StringComparison.OrdinalIgnoreCase)) return;

        string watchUrl = SettingsService.Shared.Read(d => d.LastUrl);
        if (string.IsNullOrEmpty(watchUrl))
        {
            string vid = SettingsService.Shared.Read(d => d.LastVideoId);
            if (!string.IsNullOrEmpty(vid))
                watchUrl = $"https://music.youtube.com/watch?v={vid}";
        }

        if (!string.IsNullOrEmpty(watchUrl) && watchUrl.Contains("watch?v=", StringComparison.OrdinalIgnoreCase))
        {
            Navigate(watchUrl);
            return;
        }

        if (!CurrentUrl.Contains("music.youtube.com", StringComparison.OrdinalIgnoreCase))
        {
            LoadMusicHome();
        }
    }

    public void SetCompactModeEnabled(bool enabled)
    {
        _isCompactMode = enabled;
        if (enabled && _isDrawerVideoMode) return;
        _ = EvaluateJsAsync($"window.__mooziacSetCompactMode && window.__mooziacSetCompactMode({(enabled ? "true" : "false")});");
    }

    public void SetDrawerVideoModeEnabled(bool enabled)
    {
        _isDrawerVideoMode = enabled;
        try
        {
            // Transparent in video mode so the rounded corners show the player behind them.
            WebViewControl.DefaultBackgroundColor = enabled
                ? Windows.UI.Color.FromArgb(0, 0, 0, 0)
                : Windows.UI.Color.FromArgb(255, 14, 14, 20);
        }
        catch { }
        if (enabled)
            _ = EvaluateJsAsync("window.__mooziacSetCompactMode && window.__mooziacSetCompactMode(false);");
        _ = EvaluateJsAsync($"window.__mooziacSetDrawerVideoMode && window.__mooziacSetDrawerVideoMode({(enabled ? "true" : "false")});");
    }

    public async Task<string?> EvaluateJsAsync(string script)
    {
        if (WebViewControl.CoreWebView2 is null) return null;
        try
        {
            return await WebViewControl.CoreWebView2.ExecuteScriptAsync(script);
        }
        catch
        {
            return null;
        }
    }

    public async Task NavigateToVideoAsync(string videoId)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        _navigationGeneration++;
        ulong gen = _navigationGeneration;
        string vidJson = JsonSerializer.Serialize(videoId);

        string routerJs = $$"""
            (function() {
                {{QueueNodes.HelperJs}}
                var videoId = {{vidJson}};
                window.__mooziacNavigationGeneration = {{gen}};
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                window.__mooziacAutoplayAttempts = 0;
                if (window.__mooziacAudioOutput) window.__mooziacAudioOutput.prepare();
                try { window.onbeforeunload = null; } catch(e) {}

                function isCurrent() {
                    return window.__mooziacNavigationGeneration === {{gen}};
                }
                function currentV() {
                    try {
                        var m = window.location.href.match(/[?&]v=([^&]+)/);
                        if (m && m[1]) return m[1];
                        var p = document.querySelector('#movie_player');
                        if (p && typeof p.getVideoData === 'function') {
                            var vd = p.getVideoData();
                            if (vd && vd.video_id) return vd.video_id;
                        }
                    } catch(e) {}
                    return '';
                }

                // 1) Already playing target video
                if (currentV() === videoId) {
                    var v = document.querySelector('video');
                    if (v && v.paused) v.play().catch(function(){});
                    return { success: true, method: 'alreadyPlaying' };
                }

                // 2) Instant 0ms click on queue item if present in Up Next DOM
                try {
                    var nodes = mooziacQueueNodes();
                    for (var i = 0; i < nodes.length; i++) {
                        var item = nodes[i];
                        var data = item.data || (item.__data && item.__data.data) || null;
                        var itemVid = (data && data.videoId) || '';
                        if (!itemVid) {
                            var a = item.querySelector('a[href*="v="]');
                            if (a && a.href) {
                                var am = a.href.match(/[?&]v=([^&]+)/);
                                if (am && am[1]) itemVid = am[1];
                            }
                        }
                        if (itemVid === videoId) {
                            var playBtn = item.querySelector('ytmusic-play-button-renderer') || item;
                            playBtn.click();
                            return { success: true, method: 'queueItemClick' };
                        }
                    }
                } catch(e) {}

                // 3) Seamless SPA transition via ytmusic-app.resolveCommand + watchdog fallback
                try {
                    var app = document.querySelector('ytmusic-app');
                    if (app && typeof app.resolveCommand === 'function') {
                        app.resolveCommand({ watchEndpoint: { videoId: videoId } });
                        setTimeout(function() {
                            if (!isCurrent()) return;
                            if (currentV() !== videoId) {
                                try { window.onbeforeunload = null; } catch(e) {}
                                window.location.replace('https://music.youtube.com/watch?v=' + encodeURIComponent(videoId));
                            }
                        }, 1800);
                        return { success: true, method: 'resolveCommand' };
                    }
                } catch(e) {}

                window.location.replace('https://music.youtube.com/watch?v=' + encodeURIComponent(videoId));
                return { success: true, method: 'locationReplace' };
            })();
            """;

        string? result = await EvaluateJsAsync(routerJs);
        if (result is null)
        {
            Navigate($"https://music.youtube.com/watch?v={videoId}");
        }
    }

    public async Task TriggerInfiniteFlowAsync(string seedVideoId = "")
    {
        _navigationGeneration++;
        string seedJson = JsonSerializer.Serialize(seedVideoId);
        string js = $$"""
            (function() {
                var seedVid = {{seedJson}};
                window.__mooziacAutoplayPending = true;
                window.__mooziacPlaybackSuppressed = false;
                window.__mooziacBlockAutoplay = false;
                if (window.__mooziacAudioOutput) window.__mooziacAudioOutput.prepare();
                try {
                    var nextBtn = document.querySelector('ytmusic-player-bar .next-button') || document.querySelector('.next-button');
                    if (nextBtn && !nextBtn.hasAttribute('disabled') && nextBtn.getAttribute('aria-disabled') !== 'true') {
                        nextBtn.click(); return 'nextButton';
                    }
                } catch(e) {}
                try {
                    var app = document.querySelector('ytmusic-app');
                    if (app && typeof app.resolveCommand === 'function' && seedVid) {
                        app.resolveCommand({ watchEndpoint: { videoId: seedVid, playlistId: 'RDAMVM' + seedVid, params: 'wAEB' } });
                        return 'resolveRadio';
                    }
                } catch(e) {}
                if (seedVid) {
                    window.location.replace('https://music.youtube.com/watch?v=' + encodeURIComponent(seedVid) + '&list=RDAMVM' + encodeURIComponent(seedVid));
                    return 'urlRadio';
                }
                return 'none';
            })();
            """;
        await EvaluateJsAsync(js);
    }

    private async Task<(int Status, string Body)?> PostViaWebViewIfReadyAsync(
        string endpoint,
        string payloadJson,
        string authHeader,
        CancellationToken ct)
    {
        // Note: Direct HttpClient with UI-marshaled cookies + WEB_REMIX context in YtmClient
        // is fast and works across background threads; WebView2 ExecuteScriptAsync does not await Promises.
        await Task.CompletedTask;
        return null;
    }

    private void OnWebResourceRequested(CoreWebView2 sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        if (!Uri.TryCreate(args.Request.Uri, UriKind.Absolute, out var uri)) return;
        string host = uri.Host.ToLowerInvariant();
        if (host.Contains("accounts.google.com", StringComparison.Ordinal) ||
            host.Contains("myaccount.google.com", StringComparison.Ordinal))
        {
            return;
        }

        foreach (string blocked in BlockedHosts)
        {
            if (host == blocked || host.EndsWith("." + blocked, StringComparison.Ordinal))
            {
                args.Response = sender.Environment.CreateWebResourceResponse(null, 403, "Blocked", "");
                return;
            }
        }
    }

    private void OnNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
        if (!string.IsNullOrWhiteSpace(args.Uri))
        {
            sender.Navigate(args.Uri);
        }
    }

    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        LoadProgressBar.Visibility = Visibility.Visible;
        ObserverBridge.Shared.SetWebTextFieldFocused(false);

        if (args.Uri.Contains("accounts.google.com/ManageAccount", StringComparison.OrdinalIgnoreCase))
        {
            args.Cancel = true;
            LoadMusicHome();
        }
    }

    private async void OnNavigationCompleted(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs args)
    {
        LoadProgressBar.Visibility = Visibility.Collapsed;

        if (!args.IsSuccess && !NetworkMonitor.Shared.IsReachable)
        {
            ShowOfflineOverlay();
            return;
        }

        HideOfflineOverlay();

        if (_isDrawerVideoMode)
            SetDrawerVideoModeEnabled(true);
        else
            SetCompactModeEnabled(_isCompactMode);

        await LikedSongsManager.Shared.RefreshSignInStatusAsync();
        if (LikedSongsManager.Shared.IsSignedIn)
        {
            string? identRaw = await EvaluateJsAsync("(window.ytcfg && window.ytcfg.get && (window.ytcfg.get('USER_DISPLAY_NAME') || window.ytcfg.get('ACCOUNT_NAME'))) || ''");
            if (!string.IsNullOrEmpty(identRaw))
            {
                try
                {
                    string? ident = JsonSerializer.Deserialize<string>(identRaw);
                    AccountSessionManager.Shared.UpdateDisplayIdentity(ident);
                }
                catch { }
            }
        }

        string url = CurrentUrl;
        if (url.Contains("myaccount.google.com", StringComparison.OrdinalIgnoreCase) ||
            url.Contains("accounts.google.com/ManageAccount", StringComparison.OrdinalIgnoreCase))
        {
            LoadMusicHome();
            return;
        }

        if (_autoPlayOnHomeLoad && url.Contains("music.youtube.com", StringComparison.OrdinalIgnoreCase))
        {
            _autoPlayOnHomeLoad = false;
            _ = EvaluateJsAsync("setTimeout(() => { var b = document.querySelector('ytmusic-play-button-renderer #button, .play-button'); if (b) b.click(); }, 600);");
        }

        if (!_hasRestoredInitialPosition)
        {
            _hasRestoredInitialPosition = true;
            if (_shouldRestoreSavedTime)
            {
                _shouldRestoreSavedTime = false;
                double savedTime = SettingsService.Shared.Read(d => d.LastTime);
                await EvaluateJsAsync(BuildRestorePlaybackJs(_videoToRestoreOnLaunch, savedTime, resume: false));
            }
        }

        if (_isRecoveringFromTermination)
        {
            _isRecoveringFromTermination = false;
            _recoveryWatchdog?.Stop();
            ObserverBridge.Shared.MarkTerminationRecoveryComplete();
            await EvaluateJsAsync(BuildRestorePlaybackJs(_recoveryVideoId, _recoveryTime, _recoveryResumePlayback));
        }
    }

    private void OnProcessFailed(CoreWebView2 sender, CoreWebView2ProcessFailedEventArgs args)
    {
        if (_isRecoveringFromTermination) return;
        _isRecoveringFromTermination = true;
        _recoveryVideoId = SettingsService.Shared.Read(d => d.LastVideoId);
        _recoveryTime = SettingsService.Shared.Read(d => d.LastTime);
        _recoveryResumePlayback = ObserverBridge.Shared.CurrentState.IsPlaying;

        ObserverBridge.Shared.HandleWebContentTermination();

        string targetUrl = !string.IsNullOrEmpty(_recoveryVideoId)
            ? $"https://music.youtube.com/watch?v={_recoveryVideoId}&t={Math.Max(0, (int)_recoveryTime)}"
            : "https://music.youtube.com/";

        HideOfflineOverlay();
        Navigate(targetUrl);

        _recoveryWatchdog ??= DispatcherQueue.CreateTimer();
        _recoveryWatchdog.Interval = TimeSpan.FromSeconds(45);
        _recoveryWatchdog.IsRepeating = false;
        _recoveryWatchdog.Tick += (_, _) =>
        {
            if (!_isRecoveringFromTermination) return;
            _isRecoveringFromTermination = false;
            ObserverBridge.Shared.MarkTerminationRecoveryComplete();
        };
        _recoveryWatchdog.Start();
    }

    private void OnWebMessageReceived(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var doc = JsonDocument.Parse(args.WebMessageAsJson);
            if (!doc.RootElement.TryGetProperty("channel", out var chEl) ||
                !doc.RootElement.TryGetProperty("payload", out var payloadEl))
            {
                return;
            }

            string channel = chEl.GetString() ?? string.Empty;
            if (channel == "nowPlayingHandler")
            {
                ObserverBridge.Shared.HandleMessage(payloadEl);
            }
            else
            {
                WebMessageChannelReceived?.Invoke(channel, payloadEl.Clone());
            }
        }
        catch
        {
            // Ignore malformed message
        }
    }

    private static string BuildRestorePlaybackJs(string videoId, double targetTime, bool resume)
    {
        string vidJson = JsonSerializer.Serialize(videoId);
        string resumeFlag = resume ? "true" : "false";
        return $$"""
            (function() {
                var targetVideoId = {{vidJson}};
                var targetTime = {{targetTime.ToString(System.Globalization.CultureInfo.InvariantCulture)}};
                var resumePlayback = {{resumeFlag}};
                window.__mooziacAutoplayPending = resumePlayback;
                window.__mooziacPlaybackSuppressed = !resumePlayback;
                window.__mooziacBlockAutoplay = !resumePlayback;
                var attempts = 0;
                var timer = setInterval(function() {
                    attempts++;
                    try {
                        var player = document.querySelector('#movie_player') || document.querySelector('.html5-video-player');
                        if (player && typeof player.seekTo === 'function') {
                            if (targetTime > 2.0) player.seekTo(targetTime, true);
                            if (resumePlayback && typeof player.playVideo === 'function') player.playVideo();
                            else if (!resumePlayback && typeof player.pauseVideo === 'function') player.pauseVideo();
                            clearInterval(timer);
                            return;
                        }
                        var video = document.querySelector('video');
                        if (video && video.readyState >= 1) {
                            if (targetTime > 2.0) video.currentTime = targetTime;
                            if (resumePlayback) video.play(); else video.pause();
                            clearInterval(timer);
                        }
                    } catch(e) {}
                    if (attempts > 20) clearInterval(timer);
                }, 250);
            })();
            """;
    }

    private void OnNetworkStatusChanged(bool isReachable, ConnectionType _)
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!isReachable) ShowOfflineOverlay();
        });
    }

    private void OnNetworkReconnected()
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            HideOfflineOverlay();
            ReloadPlayerEngine();
        });
    }

    public void ShowOfflineOverlay() => OfflineOverlay.Visibility = Visibility.Visible;
    public void HideOfflineOverlay() => OfflineOverlay.Visibility = Visibility.Collapsed;

    private void OnRetryClick(object sender, RoutedEventArgs e) => WebViewControl.Reload();
}
