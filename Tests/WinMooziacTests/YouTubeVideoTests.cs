using Mooziac.Core.Models;
using Mooziac.Core.Services.YouTube;
using Mooziac.Core.Settings;
using Xunit;

namespace Mooziac.Tests;

public sealed class YouTubeVideoTests
{
    [Fact]
    public void VideoQualityEnumValuesAndLabels_MatchSpec()
    {
        Assert.Equal("auto", VideoQuality.Auto.ToStorageString());
        Assert.Equal("hd2160", VideoQuality.Uhd2160.ToStorageString());
        Assert.Equal("hd1440", VideoQuality.Qhd1440.ToStorageString());
        Assert.Equal("hd1080", VideoQuality.Fhd1080.ToStorageString());
        Assert.Equal("hd720", VideoQuality.Hd720.ToStorageString());
        Assert.Equal("4K (2160p)", VideoQuality.Uhd2160.GetDisplayName());
        Assert.Equal("1080p (Full HD)", VideoQuality.Fhd1080.GetDisplayName());
        Assert.Equal("4K", VideoQuality.Uhd2160.GetShortLabel());
        Assert.Equal("FHD", VideoQuality.Fhd1080.GetShortLabel());
        Assert.True(VideoQuality.Uhd2160.Is4K());
        Assert.False(VideoQuality.Fhd1080.Is4K());
    }

    [Fact]
    public void YouTubeQualityStateLogic_DefaultsAndUpdatesFromWeb()
    {
        string tempDir = Path.Combine(Path.GetTempPath(), "mooziac_ytq_test_" + Guid.NewGuid().ToString("N"));
        var settings = new SettingsService(Path.Combine(tempDir, "settings.json"));
        var q = new YouTubeQualityStateLogic(settings);

        Assert.Equal(VideoQuality.Fhd1080, q.PreferredQuality);
        q.PreferredQuality = VideoQuality.Uhd2160;
        Assert.Equal(VideoQuality.Uhd2160, q.PreferredQuality);

        q.UpdateFromWeb("hd1080", ["hd2160", "hd1440", "hd1080", "hd720", "large", "medium"]);
        Assert.Equal(VideoQuality.Fhd1080, q.CurrentQuality);
        Assert.True(q.Is4KAvailable);
        Assert.False(q.Is4KActive);
        Assert.Equal(6, q.AvailableQualities.Count);

        q.UpdateFromWeb("hd2160", ["hd2160", "hd1080"]);
        Assert.Equal(VideoQuality.Uhd2160, q.CurrentQuality);
        Assert.True(q.Is4KActive);

        q.UpdateFromWeb("unsupported", ["custom"]);
        Assert.Equal(VideoQuality.Auto, q.CurrentQuality);
        Assert.False(q.Is4KAvailable);

        try { Directory.Delete(tempDir, true); } catch { }
    }
}
