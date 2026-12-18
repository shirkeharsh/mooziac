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

    public string? DisplayIdentity =>
        SettingsService.Shared.Read(d =>
            string.IsNullOrWhiteSpace(d.AccountDisplayIdentity) ? null : d.AccountDisplayIdentity.Trim());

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
        if (_cookieManager is null) return Task.FromResult<IReadOnlyList<YtmCookie>>([]);

        if (_dispatcherQueue is null || _dispatcherQueue.HasThreadAccess)
            return ReadCookiesOnCurrentThreadAsync(_cookieManager);

        var tcs = new TaskCompletionSource<IReadOnlyList<YtmCookie>>();
        if (!_dispatcherQueue.TryEnqueue(async () =>
        {
            try
            {
                tcs.TrySetResult(await ReadCookiesOnCurrentThreadAsync(_cookieManager));
            }
            catch
            {
                tcs.TrySetResult([]);
            }
        }))
        {
            return Task.FromResult<IReadOnlyList<YtmCookie>>([]);
        }
        return tcs.Task;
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
        _cookieManager?.DeleteAllCookies();
        SettingsService.Shared.Update(d => d.AccountDisplayIdentity = null, "accountDisplayIdentity");
    }
}
