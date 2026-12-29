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
            var cookies = await core.CookieManager.GetCookiesAsync("https://music.youtube.com");
            if (cookies is null || cookies.Count == 0)
                cookies = await core.CookieManager.GetCookiesAsync("https://www.youtube.com");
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
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// Opens a temporary login-only WebView2 window, captures Google/YTM cookies once signed in,
    /// then closes and disposes the WebView2 immediately so 0 MB RAM stays allocated.
    /// </summary>
    public Task<InnerTubeAuthSnapshot?> ShowLoginCaptureWindowAsync()
    {
        var tcs = new TaskCompletionSource<InnerTubeAuthSnapshot?>();
        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _))
        {
            tcs.TrySetResult(null);
            return tcs.Task;
        }

        Window? win = null;
        WebView2? wv = null;
        bool finished = false;

        void Complete(InnerTubeAuthSnapshot? snap)
        {
            if (finished) return;
            finished = true;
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

        try
        {
            wv = new WebView2();
            var doneBtn = new Button
            {
                Content = "Capture Login & Close",
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 6, 8, 6)
            };

            var root = new Grid();
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            var bar = new Border
            {
                Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(global::Windows.UI.Color.FromArgb(255, 0, 0, 0)),
                Child = doneBtn
            };
            Grid.SetRow(bar, 0);
            Grid.SetRow(wv, 1);
            root.Children.Add(bar);
            root.Children.Add(wv);

            win = new Window
            {
                Title = "Mooziac — Sign In (WebView2 Login Only)",
                Content = root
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

            win.Activate();

            _ = Task.Run(async () =>
            {
                try
                {
                    var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
                    win.DispatcherQueue.TryEnqueue(async () =>
                    {
                        if (finished || wv is null) return;
                        try
                        {
                            await wv.EnsureCoreWebView2Async(env);
                            if (wv.CoreWebView2 is { } core)
                            {
                                core.NavigationCompleted += async (_, _) =>
                                {
                                    if (finished) return;
                                    string src = core.Source ?? "";
                                    if (src.StartsWith("https://music.youtube.com", StringComparison.OrdinalIgnoreCase))
                                    {
                                        var snap = await CaptureCookiesFromWebViewAsync(core);
                                        if (snap is { HasAuth: true })
                                            Complete(snap);
                                    }
                                };
                                core.Navigate("https://accounts.google.com/ServiceLogin?continue=https://music.youtube.com");
                            }
                        }
                        catch
                        {
                            Complete(null);
                        }
                    });
                }
                catch
                {
                    win.DispatcherQueue.TryEnqueue(() => Complete(null));
                }
            });
        }
        catch
        {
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
