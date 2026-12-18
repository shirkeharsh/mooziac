using Mooziac.Core.Models;
using Mooziac.Core.Settings;

namespace Mooziac.Core.Services.YouTube;

public sealed class YouTubeQualityStateLogic
{
    private readonly SettingsService _settings;

    public YouTubeQualityStateLogic(SettingsService? settings = null)
    {
        _settings = settings ?? SettingsService.Shared;
    }

    public VideoQuality CurrentQuality { get; private set; } = VideoQuality.Auto;
    public List<VideoQuality> AvailableQualities { get; private set; } = [];
    public bool Is4KAvailable { get; private set; }
    public bool Is4KActive { get; private set; }

    public VideoQuality PreferredQuality
    {
        get => VideoQualityExtensions.Parse(_settings.Read(d => d.YouTube.PreferredQuality));
        set => _settings.Update(d => d.YouTube.PreferredQuality = value.ToStorageString());
    }

    public void UpdateFromWeb(string current, IReadOnlyList<string> available)
    {
        CurrentQuality = VideoQualityExtensions.Parse(current);
        AvailableQualities = available
            .Select(VideoQualityExtensions.Parse)
            .Distinct()
            .ToList();
        Is4KAvailable = available.Contains("hd2160", StringComparer.OrdinalIgnoreCase);
        Is4KActive = CurrentQuality == VideoQuality.Uhd2160;
    }
}
