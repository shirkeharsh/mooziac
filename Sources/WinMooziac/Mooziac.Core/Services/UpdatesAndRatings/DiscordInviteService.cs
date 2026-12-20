using System.Diagnostics;
using System.Text.RegularExpressions;
using Mooziac.Core.Settings;

namespace Mooziac.Core.Services.UpdatesAndRatings;

/// <summary>
/// Resolves the live Discord server invite link from GitHub README.md (with built-in fallback)
/// and tracks the one-time first-launch Discord prompt flag.
/// </summary>
public sealed partial class DiscordInviteService
{
    private static readonly Lazy<DiscordInviteService> LazyInstance = new(() => new DiscordInviteService());
    public static DiscordInviteService Shared => LazyInstance.Value;

    private const string ReadmeRawUrl = "https://raw.githubusercontent.com/shirkeharsh/mooziac/main/README.md";
    private const string FallbackInviteUrl = "https://discord.gg/hUYKMwc6pr";

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private string? _cachedUrl;

    private DiscordInviteService() { }

    [GeneratedRegex(@"https://(?:discord\.gg|discord\.com/invite)/[A-Za-z0-9_-]+")]
    private static partial Regex DiscordInviteRegex();

    public async Task<string> GetInviteUrlAsync()
    {
        if (!string.IsNullOrEmpty(_cachedUrl))
            return _cachedUrl;

        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, ReadmeRawUrl);
            req.Headers.UserAgent.ParseAdd("Mooziac-Windows");
            using var res = await Http.SendAsync(req).ConfigureAwait(false);
            if (res.IsSuccessStatusCode)
            {
                var body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                var match = DiscordInviteRegex().Match(body);
                if (match.Success)
                {
                    _cachedUrl = match.Value;
                    return _cachedUrl;
                }
            }
        }
        catch
        {
            // Fall back to embedded invite URL when offline or unreachable.
        }

        return FallbackInviteUrl;
    }

    public async Task OpenInviteAsync()
    {
        var url = await GetInviteUrlAsync().ConfigureAwait(false);
        try
        {
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
        catch
        {
        }
    }

    public bool TryConsumeFirstLaunchPopup(SettingsService? settings = null)
    {
        var store = settings ?? SettingsService.Shared;
        if (store.Read(d => d.DiscordFirstLaunchPopupShown))
            return false;

        store.Update(d => d.DiscordFirstLaunchPopupShown = true, "discordFirstLaunchPopupShown");
        return true;
    }
}
