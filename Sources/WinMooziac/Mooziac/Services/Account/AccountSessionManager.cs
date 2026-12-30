using Microsoft.UI.Dispatching;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Account;

/// <summary>
/// Manages the shared Google / YouTube / YouTube Music WebView2 session and cookies.
/// Mirrors AccountSessionManager.swift.
/// </summary>
public sealed class AccountSessionManager
{
    private static readonly Lazy<AccountSessionManager> LazyInstance = new(() => new AccountSessionManager());
    public static AccountSessionManager Shared => LazyInstance.Value;

    private CoreWebView2CookieManager? _cookieManager;
    private DispatcherQueue? _dispatcherQueue;
    private static readonly string PendingCookieClearMarkerPath =
        Path.Combine(SettingsService.DefaultDataDirectory, ".clear_cookies_pending");

    public string? DisplayIdentity =>
        SettingsService.Shared.Read(d =>
            string.IsNullOrWhiteSpace(d.AccountDisplayIdentity) ? null : d.AccountDisplayIdentity.Trim());

    public string? CachedAvatarUrl { get; set; }

    public void AttachCookieManager(CoreWebView2CookieManager manager, DispatcherQueue? dispatcherQueue = null)
    {
        _cookieManager = manager;
        _dispatcherQueue = dispatcherQueue ?? DispatcherQueue.GetForCurrentThread();
        YtmClient.Shared.CookieProvider = GetCookiesAsync;
    }

    public void UpdateDisplayIdentity(string? identity)
    {
        string? clean = identity?.Trim();
        if (string.IsNullOrEmpty(clean)) return;
        if (DisplayIdentity != clean)
        {
            SettingsService.Shared.Update(d => d.AccountDisplayIdentity = clean, "accountDisplayIdentity");
        }
    }

    public Task<IReadOnlyList<YtmCookie>> GetCookiesAsync()
    {
        if (_cookieManager is null)
            return Task.FromResult(ReadCookiesFromTokenBridge());

        if (_dispatcherQueue is null || _dispatcherQueue.HasThreadAccess)
            return ReadCookiesOnCurrentThreadAsync(_cookieManager);

        var tcs = new TaskCompletionSource<IReadOnlyList<YtmCookie>>();
        if (!_dispatcherQueue.TryEnqueue(async () =>
        {
            try
            {
                var list = await ReadCookiesOnCurrentThreadAsync(_cookieManager);
                tcs.TrySetResult(list.Count > 0 ? list : ReadCookiesFromTokenBridge());
            }
            catch
            {
                tcs.TrySetResult(ReadCookiesFromTokenBridge());
            }
        }))
        {
            return Task.FromResult(ReadCookiesFromTokenBridge());
        }
        return tcs.Task;
    }

    private static IReadOnlyList<YtmCookie> ReadCookiesFromTokenBridge()
    {
        var snap = Mooziac.Services.Bridge.WebViewTokenBridge.Shared.GetSnapshot();
        if (snap is null || string.IsNullOrWhiteSpace(snap.CookieHeader))
            return [];

        var list = new List<YtmCookie>();
        foreach (string part in snap.CookieHeader.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            int eq = part.IndexOf('=');
            if (eq <= 0) continue;
            string name = part[..eq].Trim();
            string value = part[(eq + 1)..].Trim();
            if (!string.IsNullOrEmpty(name) && !string.IsNullOrEmpty(value))
                list.Add(new YtmCookie(name, value, "music.youtube.com"));
        }
        return list;
    }

    private static async Task<IReadOnlyList<YtmCookie>> ReadCookiesOnCurrentThreadAsync(CoreWebView2CookieManager manager)
    {
        var list = new List<YtmCookie>();
        foreach (string uri in new[] { "https://music.youtube.com", "https://www.youtube.com" })
        {
            var cookies = await manager.GetCookiesAsync(uri);
            foreach (var c in cookies)
            {
                list.Add(new YtmCookie(c.Name, c.Value, c.Domain));
            }
        }
        return list;
    }

    public void ClearSharedSession()
    {
        if (_cookieManager is not null)
        {
            try { _cookieManager.DeleteAllCookies(); } catch { }
        }
        else
        {
            try
            {
                Directory.CreateDirectory(SettingsService.DefaultDataDirectory);
                File.WriteAllText(PendingCookieClearMarkerPath, "1");
            }
            catch { }
        }
        CachedAvatarUrl = null;
        SettingsService.Shared.Update(d => d.AccountDisplayIdentity = null, "accountDisplayIdentity");
    }

    public bool ConsumePendingCookieClear()
    {
        try
        {
            if (!File.Exists(PendingCookieClearMarkerPath)) return false;
            File.Delete(PendingCookieClearMarkerPath);
            return true;
        }
        catch
        {
            return false;
        }
    }
}
