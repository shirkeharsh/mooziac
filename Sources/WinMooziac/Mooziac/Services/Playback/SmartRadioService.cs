using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Playback;

/// <summary>
/// Auto-suggests matching next tracks via InnerTube WatchNext queue when enabled,
/// mirroring macOS Smart Radio ("Auto-Suggest Next").
/// </summary>
public sealed class SmartRadioService
{
    public static SmartRadioService Shared { get; } = new();

    private SmartRadioService() { }

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.SmartRadioEnabled);
        set => SettingsService.Shared.Update(d => d.SmartRadioEnabled = value, "smartRadioEnabled");
    }

    public async Task<IReadOnlyList<YtmWatchNextQueueItem>> FetchSuggestionsAsync(string videoId, CancellationToken ct = default)
    {
        if (!IsEnabled || string.IsNullOrWhiteSpace(videoId))
            return [];

        try
        {
            var snap = await YtmClient.Shared.FetchWatchNextQueueAsync(videoId, ct: ct).ConfigureAwait(false);
            return snap.Items
                .Where(i => !string.IsNullOrWhiteSpace(i.VideoId) && i.VideoId != videoId)
                .Take(10)
                .ToList();
        }
        catch
        {
            return [];
        }
    }
}
