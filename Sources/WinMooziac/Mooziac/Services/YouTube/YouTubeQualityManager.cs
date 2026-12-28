using Mooziac.Core.Settings;

namespace Mooziac.Services.YouTube;

/// <summary>
/// Modular YouTube preferred quality helper mirroring macOS YouTubeQualityManager.swift.
/// </summary>
public sealed class YouTubeQualityManager
{
    public static YouTubeQualityManager Shared { get; } = new();

    public static readonly IReadOnlyList<string> QualityTiers =
    [
        "highres", "hd2160", "hd1440", "hd1080", "hd720", "large", "medium", "small", "auto"
    ];

    public string PreferredQuality
    {
        get => SettingsService.Shared.Read(d => d.YouTube.PreferredQuality);
        set
        {
            string normalized = QualityTiers.Contains(value) ? value : "hd1080";
            SettingsService.Shared.Update(d => d.YouTube.PreferredQuality = normalized, "youtube.preferredQuality");
        }
    }

    public string BuildApplyQualityScript()
    {
        string q = PreferredQuality;
        return $"(function(){{try{{const p=document.getElementById('movie_player');if(!p||!p.getAvailableQualityLevels)return;const lvls=p.getAvailableQualityLevels();const want='{q}';if(want==='auto')return;const pick=lvls.includes(want)?want:(lvls[0]||'default');p.setPlaybackQualityRange(pick,pick);p.setPlaybackQuality(pick);}}catch(_){{}}}})();";
    }
}
