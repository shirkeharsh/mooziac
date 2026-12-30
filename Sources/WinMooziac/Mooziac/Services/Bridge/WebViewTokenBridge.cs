using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Settings;
using Mooziac.Services.Web;

namespace Mooziac.Services.Bridge;

/// <summary>
/// Login-only WebView2 token bridge mirroring macOS WebViewTokenBridge.swift.
/// Stores InnerTube auth cookies (SAPISID / SID / visitorData) and addon tokens
/// encrypted with Windows DPAPI (CurrentUser scope). WebView2 is opened ONLY when
/// signing in and immediately disposed once cookies are captured.
/// </summary>
public sealed class WebViewTokenBridge
{
    public static WebViewTokenBridge Shared { get; } = new();

    private readonly object _lock = new();
    private InnerTubeAuthSnapshot? _cachedSnapshot;
    private bool _loaded;

    private WebViewTokenBridge() { }

    public void InitializeBridgeHooks()
    {
        InnerTubeStreamProvider.Shared.AuthSnapshotProvider = GetSnapshot;
        InnerTubeStreamProvider.Shared.PoTokenProvider = PoTokenGenerator.Shared.GetStreamingPoTokenAsync;
        AddonStreamProvider.Shared.TokenGetter = GetAddonToken;
        AddonStreamProvider.Shared.TokenSetter = SetAddonToken;
        // Wire DPAPI cookies directly into YtmClient & LikedSongsManager so two-way sync works with 0 MB WebView2!
        Mooziac.Core.Services.Network.YtmClient.Shared.CookieProvider = Mooziac.Services.Account.AccountSessionManager.Shared.GetCookiesAsync;
        Mooziac.Services.Library.LikedSongsManager.Shared.UpdateSignedIn(HasValidAuth);

        var s = SettingsService.Shared;
        StreamBridgeResolver.Shared.IsHookEnabled = s.Read(d => d.BridgeEnabled);
        StreamBridgeResolver.Shared.RoutingMode = StreamRoutingModeExtensions.Parse(s.Read(d => d.BridgeRoutingMode));
        StreamBridgeResolver.Shared.IsJioSaavnEnabled = s.Read(d => d.BridgeJioSaavnEnabled);
        StreamAudioCache.Shared.LimitMiB = s.Read(d => d.BridgeCacheLimitMiB);

        try
        {
            string addonsJson = s.Read(d => d.BridgeAddonsJson);
            var addons = JsonSerializer.Deserialize<List<AudioAddon>>(addonsJson) ?? [];
            AddonStreamProvider.Shared.LoadAddons(
                addons,
                s.Read(d => d.BridgeAddonsEnabled),
                s.Read(d => d.BridgePreferredAddonId),
                s.Read(d => d.BridgeStrictAddonPriority));
        }
        catch
        {
            AddonStreamProvider.Shared.LoadAddons([], false);
        }
    }

    public InnerTubeAuthSnapshot? GetSnapshot()
    {
        lock (_lock)
        {
            if (!_loaded)
            {
                _cachedSnapshot = LoadProtectedSnapshot();
                _loaded = true;
            }
            return _cachedSnapshot;
        }
    }

    public bool HasValidAuth => GetSnapshot()?.HasAuth == true;

    public void SaveSnapshot(InnerTubeAuthSnapshot snapshot)
    {
        lock (_lock)
        {
            _cachedSnapshot = snapshot;
            _loaded = true;
        }

        try
        {
            byte[] plain = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(snapshot));
            byte[] enc = ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
            string b64 = Convert.ToBase64String(enc);
            SettingsService.Shared.Update(d => d.BridgeProtectedAuth = b64, "bridgeProtectedAuth");
        }
        catch { }
        InnerTubeStreamProvider.Shared.ClearExclusions();
        Mooziac.Core.Services.Network.YtmClient.Shared.CookieProvider = Mooziac.Services.Account.AccountSessionManager.Shared.GetCookiesAsync;
        Mooziac.Services.Library.LikedSongsManager.Shared.UpdateSignedIn(snapshot.HasAuth);
    }

    public void ClearSnapshot()
    {
        lock (_lock)
        {
            _cachedSnapshot = null;
            _loaded = true;
        }
        SettingsService.Shared.Update(d => d.BridgeProtectedAuth = null, "bridgeProtectedAuth");
        InnerTubeStreamProvider.Shared.ClearExclusions();
        Mooziac.Services.Library.LikedSongsManager.Shared.UpdateSignedIn(false);
    }

    public async Task<InnerTubeAuthSnapshot?> CaptureCookiesFromWebViewAsync(CoreWebView2 core)
    {
        try
        {
            static bool HasSapiSid(IReadOnlyList<CoreWebView2Cookie>? list) =>
                list is not null && list.Any(c =>
                    c.Name is "SAPISID" or "__Secure-3PAPISID" or "__Secure-1PAPISID" &&
                    !string.IsNullOrWhiteSpace(c.Value));

            var cookies = await core.CookieManager.GetCookiesAsync("https://music.youtube.com");
            if (!HasSapiSid(cookies))
            {
                var ytCookies = await core.CookieManager.GetCookiesAsync("https://www.youtube.com");
                if (HasSapiSid(ytCookies) || cookies is null || cookies.Count == 0)
                    cookies = ytCookies;
            }
            if (cookies is null || cookies.Count == 0)
                return null;

            string sapiSid = "";
            var pairs = new List<string>(cookies.Count);
            foreach (var c in cookies)
            {
                if (string.IsNullOrWhiteSpace(c.Name)) continue;
                pairs.Add($"{c.Name}={c.Value}");
                if (c.Name is "SAPISID" or "__Secure-3PAPISID" or "__Secure-1PAPISID" && !string.IsNullOrWhiteSpace(c.Value))
                {
                    if (string.IsNullOrEmpty(sapiSid) || c.Name == "SAPISID")
                        sapiSid = c.Value;
                }
            }

            if (pairs.Count == 0) return null;

            string visitorData = "";
            try
            {
                string raw = await core.ExecuteScriptAsync("window.ytcfg?.get?.('VISITOR_DATA') || ''");
                visitorData = JsonSerializer.Deserialize<string>(raw) ?? "";
            }
            catch { }

            var snapshot = new InnerTubeAuthSnapshot(
                CookieHeader: string.Join("; ", pairs),
                SapiSid: sapiSid,
                VisitorData: visitorData);

            if (snapshot.HasAuth)
                SaveSnapshot(snapshot);

            return snapshot;
        }
        catch (Exception ex)
        {
            BridgeIssueLogger.Shared.Warn("LOGIN", $"Cookie capture failed: {ex.GetType().Name}: {ex.Message}");
            return null;
        }
    }

    /// <summary>
    /// Opens a temporary login-only WebView2 window, captures Google/YTM cookies once signed in,
    /// then closes and disposes the WebView2 immediately so 0 MB RAM stays allocated.
    /// Runs environment and CoreWebView2 initialization strictly on the UI (STA) thread and
    /// surfaces any error inside the window instead of closing silently.
    /// </summary>
    public Task<InnerTubeAuthSnapshot?> ShowLoginCaptureWindowAsync(bool clearExistingCookies = false)
    {
        var tcs = new TaskCompletionSource<InnerTubeAuthSnapshot?>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out string? runtimeVersion))
        {
            BridgeIssueLogger.Shared.Error("LOGIN", "WebView2 Runtime not available on this machine.");
            tcs.TrySetResult(null);
            return tcs.Task;
        }

        BridgeIssueLogger.Shared.Info("LOGIN", $"Opening login window (WebView2={runtimeVersion}, clearCookies={clearExistingCookies})");

        Window? win = null;
        WebView2? wv = null;
        bool finished = false;
        bool initStarted = false;
        bool shouldClearCookies = clearExistingCookies || Mooziac.Services.Account.AccountSessionManager.Shared.ConsumePendingCookieClear();

        void Complete(InnerTubeAuthSnapshot? snap)
        {
            if (finished) return;
            finished = true;

            void TeardownOnUi()
            {
                try
                {
                    if (win is not null)
                        win.Content = null;
                }
                catch { }
                try
                {
                    if (wv is not null)
                    {
                        wv.Close();
                        wv = null;
                    }
                }
                catch { }
                try { win?.Close(); } catch { }
                tcs.TrySetResult(snap);
            }

            if (win?.DispatcherQueue is { } dq && !dq.HasThreadAccess)
            {
                if (!dq.TryEnqueue(TeardownOnUi))
                    tcs.TrySetResult(snap);
                return;
            }

            TeardownOnUi();
        }

        try
        {
            wv = new WebView2();
            var statusTb = new TextBlock
            {
                Text = "Loading Google Sign-In…",
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(12, 0, 12, 0),
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(global::Windows.UI.Color.FromArgb(220, 255, 255, 255)),
                FontSize = 12
            };
            var retryBtn = new Button
            {
                Content = "Retry",
                Visibility = Visibility.Collapsed,
                Margin = new Thickness(0, 6, 8, 6)
            };
            var doneBtn = new Button
            {
                Content = "Capture Login & Close",
                Margin = new Thickness(0, 6, 8, 6)
            };

            var barGrid = new Grid();
            barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(statusTb, 0);
            Grid.SetColumn(retryBtn, 1);
            Grid.SetColumn(doneBtn, 2);
            barGrid.Children.Add(statusTb);
            barGrid.Children.Add(retryBtn);
            barGrid.Children.Add(doneBtn);

            var root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            var bar = new Border
            {
                Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 18, 18, 22)),
                Child = barGrid
            };
            Grid.SetRow(bar, 0);
            Grid.SetRow(wv, 1);
            root.Children.Add(bar);
            root.Children.Add(wv);
            Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(root);

            win = new Window
            {
                Title = "Mooziac — Sign In",
                Content = root
            };

            try
            {
                var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(win);
                var appWin = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd));
                appWin.Resize(new global::Windows.Graphics.SizeInt32(920, 720));
            }
            catch { }

            void ShowError(string message)
            {
                statusTb.Text = message;
                statusTb.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 255, 130, 130));
                retryBtn.Visibility = Visibility.Visible;
            }

            void ResetStatus(string message)
            {
                statusTb.Text = message;
                statusTb.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(global::Windows.UI.Color.FromArgb(220, 255, 255, 255));
                retryBtn.Visibility = Visibility.Collapsed;
            }

            async Task InitializeLoginWebViewAsync()
            {
                if (finished || wv is null) return;
                try
                {
                    ResetStatus("Initializing browser…");
                    // Must run on the UI (STA) thread — calling CreateWithOptionsAsync from Task.Run (MTA)
                    // causes COM/threading failures that previously closed the window immediately.
                    var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
                    if (finished || wv is null) return;

                    await wv.EnsureCoreWebView2Async(env);
                    if (finished || wv is null || wv.CoreWebView2 is not { } core)
                    {
                        if (!finished) ShowError("Failed to initialize WebView2 core.");
                        return;
                    }

                    core.Settings.AreDefaultScriptDialogsEnabled = true;
                    core.Settings.IsStatusBarEnabled = false;

                    core.NewWindowRequested += (sender, args) =>
                    {
                        args.Handled = true;
                        if (!string.IsNullOrWhiteSpace(args.Uri))
                            sender.Navigate(args.Uri);
                    };

                    core.ProcessFailed += (_, args) =>
                    {
                        BridgeIssueLogger.Shared.Error("LOGIN", $"WebView2 process failed: kind={args.ProcessFailedKind}, reason={args.Reason}, exitCode={args.ExitCode}");
                        win.DispatcherQueue.TryEnqueue(() =>
                        {
                            if (!finished)
                                ShowError($"Login browser crashed ({args.ProcessFailedKind}). Click Retry.");
                        });
                    };

                    core.NavigationCompleted += async (_, args) =>
                    {
                        if (finished) return;
                        string src = core.Source ?? "";
                        if (!args.IsSuccess)
                        {
                            BridgeIssueLogger.Shared.Warn("LOGIN", $"Navigation failed: status={args.WebErrorStatus}, url={src}");
                            if (src.Contains("accounts.google.com", StringComparison.OrdinalIgnoreCase) ||
                                src.Contains("music.youtube.com", StringComparison.OrdinalIgnoreCase))
                            {
                                ShowError($"Page failed to load ({args.WebErrorStatus}). Click Retry.");
                            }
                            return;
                        }

                        if (src.StartsWith("https://music.youtube.com", StringComparison.OrdinalIgnoreCase))
                        {
                            ResetStatus("Checking YouTube Music session…");
                            var snap = await CaptureCookiesFromWebViewAsync(core);
                            if (snap is { HasAuth: true })
                            {
                                BridgeIssueLogger.Shared.Info("LOGIN", "Captured valid Google/YTM auth cookies; closing login window.");
                                Complete(snap);
                            }
                            else
                            {
                                ResetStatus("Connected to YouTube Music — sign in or click Capture Login & Close.");
                            }
                        }
                        else
                        {
                            ResetStatus("Sign in with your Google account to sync YouTube Music.");
                        }
                    };

                    if (shouldClearCookies)
                    {
                        shouldClearCookies = false;
                        try
                        {
                            core.CookieManager.DeleteAllCookies();
                            BridgeIssueLogger.Shared.Info("LOGIN", "Cleared existing WebView2 cookies before Google Sign-In.");
                        }
                        catch (Exception ex)
                        {
                            BridgeIssueLogger.Shared.Warn("LOGIN", $"Failed to clear cookies: {ex.Message}");
                        }
                    }

                    core.Navigate("https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F");
                }
                catch (Exception ex)
                {
                    BridgeIssueLogger.Shared.Error("LOGIN", $"Login WebView2 init failed: {ex}");
                    ShowError($"Sign-in error: {ex.Message}");
                }
            }

            retryBtn.Click += async (_, _) =>
            {
                if (wv?.CoreWebView2 is { } core)
                {
                    ResetStatus("Reloading Google Sign-In…");
                    core.Navigate("https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F");
                }
                else
                {
                    await InitializeLoginWebViewAsync();
                }
            };

            doneBtn.Click += async (_, _) =>
            {
                if (wv?.CoreWebView2 is { } core)
                    Complete(await CaptureCookiesFromWebViewAsync(core));
                else
                    Complete(null);
            };
            win.Closed += (_, _) =>
            {
                if (!finished) Complete(null);
            };

            wv.Loaded += async (_, _) =>
            {
                if (initStarted || finished) return;
                initStarted = true;
                await InitializeLoginWebViewAsync();
            };

            win.Activate();

            // Fallback in case Loaded already fired before handler attachment
            if (wv.IsLoaded && !initStarted && !finished)
            {
                initStarted = true;
                _ = InitializeLoginWebViewAsync();
            }
        }
        catch (Exception ex)
        {
            BridgeIssueLogger.Shared.Error("LOGIN", $"Failed to create login window: {ex}");
            Complete(null);
        }

        return tcs.Task;
    }

    public string GetAddonToken(string addonId)
    {
        if (string.IsNullOrEmpty(addonId)) return "";
        try
        {
            var dict = SettingsService.Shared.Read(d => d.BridgeProtectedAddonTokens);
            if (!dict.TryGetValue(addonId, out string? b64) || string.IsNullOrEmpty(b64))
                return "";
            byte[] enc = Convert.FromBase64String(b64);
            byte[] plain = ProtectedData.Unprotect(enc, null, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(plain);
        }
        catch
        {
            return "";
        }
    }

    public void SetAddonToken(string addonId, string token)
    {
        if (string.IsNullOrEmpty(addonId)) return;
        try
        {
            if (string.IsNullOrEmpty(token))
            {
                SettingsService.Shared.Update(d => d.BridgeProtectedAddonTokens.Remove(addonId));
                return;
            }
            byte[] plain = Encoding.UTF8.GetBytes(token);
            byte[] enc = ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
            string b64 = Convert.ToBase64String(enc);
            SettingsService.Shared.Update(d => d.BridgeProtectedAddonTokens[addonId] = b64);
        }
        catch { }
    }

    public void PersistAddons()
    {
        try
        {
            string json = JsonSerializer.Serialize(AddonStreamProvider.Shared.Addons.ToList());
            bool enabled = AddonStreamProvider.Shared.IsEnabled;
            string? preferred = AddonStreamProvider.Shared.PreferredAddonId;
            bool strict = AddonStreamProvider.Shared.StrictAddonOnly;
            SettingsService.Shared.Update(d =>
            {
                d.BridgeAddonsJson = json;
                d.BridgeAddonsEnabled = enabled;
                d.BridgePreferredAddonId = preferred;
                d.BridgeStrictAddonPriority = strict;
            });
        }
        catch { }
    }

    private static InnerTubeAuthSnapshot? LoadProtectedSnapshot()
    {
        try
        {
            string? b64 = SettingsService.Shared.Read(d => d.BridgeProtectedAuth);
            if (string.IsNullOrEmpty(b64)) return null;
            byte[] enc = Convert.FromBase64String(b64);
            byte[] plain = ProtectedData.Unprotect(enc, null, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<InnerTubeAuthSnapshot>(Encoding.UTF8.GetString(plain));
        }
        catch
        {
            return null;
        }
    }
}
