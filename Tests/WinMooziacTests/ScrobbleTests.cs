using Mooziac.Core.Services.Scrobbling;
using Xunit;

namespace Mooziac.Tests;

public sealed class ScrobbleTests
{
    [Fact]
    public void LastFmSignature_MatchesKnownVector()
    {
        var p = new Dictionary<string, string>
        {
            ["method"] = "auth.getSession",
            ["token"] = "yyyy",
            ["api_key"] = "xxxx",
            ["format"] = "json"
        };
        Assert.Equal("d3be358e96cb2926e940514f19db6adf", ScrobbleRules.ComputeLastFmSignature(p, "zzzz"));
    }

    [Fact]
    public void RequiredListenTime_MatchesLastFmThresholds()
    {
        Assert.Null(ScrobbleRules.RequiredListenTime(0));
        Assert.Null(ScrobbleRules.RequiredListenTime(29));
        Assert.Equal(15.0, ScrobbleRules.RequiredListenTime(30)!.Value, 2);
        Assert.Equal(100.0, ScrobbleRules.RequiredListenTime(200)!.Value, 2);
        Assert.Equal(240.0, ScrobbleRules.RequiredListenTime(900)!.Value, 2);
    }

    [Fact]
    public void TitleCleaning_StripsOfficialAndTopic()
    {
        var cleaned = ScrobbleRules.CleanedMetadata("Starboy (Official Music Video) ft. Daft Punk", "The Weeknd - Topic");
        Assert.NotNull(cleaned);
        Assert.Equal("Starboy", cleaned.Value.Title);
        Assert.Equal("The Weeknd", cleaned.Value.Artist);
    }

    [Fact]
    public void EmptyMetadata_IsRejected()
    {
        Assert.Null(ScrobbleRules.CleanedMetadata("", "Someone"));
        Assert.Null(ScrobbleRules.CleanedMetadata("Song", "  "));
    }
}
