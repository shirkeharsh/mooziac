using Mooziac.Core.Services.Lyrics;
using Xunit;

namespace Mooziac.Tests;

public sealed class SyncedLyricsParserTests
{
    [Fact]
    public void StandardTimestampParsing_ParsesSortedLines()
    {
        const string lrc = """
            [00:01.00]First line
            [00:05.50]Second line with more words
            [00:10.00]Third line
            """;

        var lines = SyncedLyricsParser.Parse(lrc);
        Assert.Equal(3, lines.Count);
        Assert.Equal(1.0, lines[0].Timestamp, 2);
        Assert.Equal("First line", lines[0].Text);
        Assert.Equal(5.5, lines[1].Timestamp, 2);
        Assert.Equal("Second line with more words", lines[1].Text);
        Assert.Equal(10.0, lines[2].Timestamp, 2);
    }

    [Fact]
    public void WordSegmentationAndWeights_ComputesPositiveTimeIntervals()
    {
        var lines = SyncedLyricsParser.Parse("[00:00.00]Hello world");
        Assert.Single(lines);
        Assert.Equal(2, lines[0].Words.Count);
        Assert.Equal("Hello", lines[0].Words[0].Text);
        Assert.Equal("world", lines[0].Words[1].Text);
        Assert.True(lines[0].Words[1].EndTime > lines[0].Words[0].StartTime);
    }

    [Fact]
    public void MetadataTagsIgnored_SkipsHeaderTags()
    {
        const string lrc = """
            [ti:Test Title]
            [ar:Test Artist]
            [al:Test Album]
            [00:02.00]Actual lyric line
            """;

        var lines = SyncedLyricsParser.Parse(lrc);
        Assert.Single(lines);
        Assert.Equal("Actual lyric line", lines[0].Text);
    }

    [Fact]
    public void EmptyInput_ReturnsEmptyList()
    {
        Assert.Empty(SyncedLyricsParser.Parse(""));
        Assert.Empty(SyncedLyricsParser.Parse("   \n\n\t  "));
    }

    [Fact]
    public void OutOfOrderTimestampsAndColonDelimiter_SortsCorrectly()
    {
        const string lrc = """
            [00:10:50]Second lyric
            [00:02.10]First lyric
            """;

        var lines = SyncedLyricsParser.Parse(lrc);
        Assert.Equal(2, lines.Count);
        Assert.Equal("First lyric", lines[0].Text);
        Assert.Equal(2.10, lines[0].Timestamp, 2);
        Assert.Equal("Second lyric", lines[1].Text);
        Assert.Equal(10.50, lines[1].Timestamp, 2);
    }
}
