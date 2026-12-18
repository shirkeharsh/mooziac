using Mooziac.Core.Services.Audio;
using Mooziac.Core.Services.Downloads;
using Xunit;

namespace Mooziac.Tests;

public sealed class DownloadManagerAndAudioMathTests
{
    [Fact]
    public void ExtractVideoId_HandlesRawIds()
    {
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("dQw4w9WgXcQ"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("  dQw4w9WgXcQ \n"));
    }

    [Fact]
    public void ExtractVideoId_HandlesWatchAndMusicUrls()
    {
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://www.youtube.com/watch?v=dQw4w9WgXcQ"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RDAMVMdQw4w9WgXcQ"));
    }

    [Fact]
    public void ExtractVideoId_HandlesShortEmbedShortsAndTimestamps()
    {
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://youtu.be/dQw4w9WgXcQ"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://www.youtube.com/embed/dQw4w9WgXcQ"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://www.youtube.com/shorts/dQw4w9WgXcQ"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"));
        Assert.Equal("dQw4w9WgXcQ", YouTubeUrlExtractor.ExtractVideoId("https://youtu.be/dQw4w9WgXcQ?t=120"));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("https://google.com")]
    [InlineData("https://youtube.com/feed/subscriptions")]
    public void ExtractVideoId_RejectsInvalidInputs(string input)
    {
        Assert.Null(YouTubeUrlExtractor.ExtractVideoId(input));
    }

    [Fact]
    public void ParseYtDlpProgress_ExtractsPercentEtaSpeed()
    {
        var p = YtDlpOutputParser.ParseProgress("[download]  45.2% of ~  3.82MiB at  1.24MiB/s ETA 00:08");
        Assert.NotNull(p);
        Assert.Equal(0.452, p.Value.Percent, 3);
        Assert.Equal("8s", p.Value.Eta);
        Assert.Equal("1.24MiB/s", p.Value.Speed);
        Assert.Null(YtDlpOutputParser.ParseProgress("[info] Writing metadata"));
    }

    [Fact]
    public void LibrarySignature_NormalizesOfficialAndFeaturedTags()
    {
        string sig1 = YtDlpOutputParser.LibrarySignature("Blinding Lights (Official Audio)", "The Weeknd feat. Ariana");
        string sig2 = YtDlpOutputParser.LibrarySignature("Blinding Lights", "The Weeknd");
        Assert.Equal(sig1, sig2);
    }

    [Fact]
    public void LoudnessMath_AttenuatesAboveTargetAndPreservesBelowTarget()
    {
        Assert.Equal(1.0f, LoudnessMath.ComputeAttenuation(-6.0, normalizationEnabled: false, fallbackWhenUnknown: 0.5f));
        Assert.Equal(0.75f, LoudnessMath.ComputeAttenuation(null, normalizationEnabled: true, fallbackWhenUnknown: 0.75f));
        Assert.Equal(1.0f, LoudnessMath.ComputeAttenuation(-0.1, normalizationEnabled: true, fallbackWhenUnknown: 0.5f));

        float att6 = LoudnessMath.ComputeAttenuation(-6.0, normalizationEnabled: true, fallbackWhenUnknown: 1.0f);
        Assert.InRange(att6, 0.499f, 0.503f);

        float clampedMax = LoudnessMath.ComputeAttenuation(-25.0, normalizationEnabled: true, fallbackWhenUnknown: 1.0f);
        float expectedMin = (float)Math.Pow(10.0, -14.0 / 20.0);
        Assert.Equal(expectedMin, clampedMax, 4);
    }

    [Theory]
    [InlineData(@"C:\Music\track.mp3", true)]
    [InlineData(@"C:\Music\track.m4a", true)]
    [InlineData(@"C:\Music\track.flac", true)]
    [InlineData(@"C:\Music\track.opus", true)]
    [InlineData(@"C:\Music\readme.txt", false)]
    public void AudioDropValidatorCore_ValidatesExtensions(string path, bool expected)
    {
        Assert.Equal(expected, AudioDropValidatorCore.IsSupportedAudioFile(path));
    }
}
