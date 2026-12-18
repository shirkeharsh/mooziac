using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Trimmer;
using Mooziac.Core.Services.UpdatesAndRatings;
using Mooziac.Core.Settings;
using Xunit;

namespace Mooziac.Tests;

public sealed class SmartTrimmerAndRatingTests
{
    [Fact]
    public void LocalAndYouTubeCut_SQLiteRoundTrip()
    {
        string tempDir = Path.Combine(Path.GetTempPath(), "mooziac_trim_test_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tempDir);
        try
        {
            using var localDb = new LocalDatabaseManager(Path.Combine(tempDir, "local.sqlite3"));
            using var ytDb = new YouTubeDatabaseManager(Path.Combine(tempDir, "yt.sqlite3"));

            string localKey = "TEST_TRACK_" + Guid.NewGuid().ToString("N");
            var localCut = new TrimCutRecord(
                localKey, SmartTrimMediaKind.LocalAudio, "Test Song", 12.5, 42.5,
                0.4, 0.6, isLoopEnabled: true, isPlaybackActive: true, presetName: "ringtone30s");

            Assert.True(localDb.UpsertTrackCut(localCut));
            var fetched = localDb.FetchTrackCut(localKey);
            Assert.NotNull(fetched);
            Assert.Equal(12.5, fetched.StartTime, 3);
            Assert.Equal(42.5, fetched.EndTime, 3);
            Assert.True(fetched.IsLoopEnabled);
            Assert.True(localDb.DeleteTrackCut(localKey));
            Assert.Null(localDb.FetchTrackCut(localKey));

            string ytKey = "VID_TEST_" + Guid.NewGuid().ToString("N");
            var crop = NormalizedCropRect.CenteredVertical9x16();
            var ytCut = new TrimCutRecord(
                ytKey, SmartTrimMediaKind.OnlineYouTube, "Test Video", 18.0, 43.0,
                presetName: "vertical9x16", cropRect: crop);

            Assert.True(ytDb.UpsertVideoCut(ytCut));
            var fetchedYt = ytDb.FetchVideoCut(ytKey);
            Assert.NotNull(fetchedYt);
            Assert.Equal(crop.Width, fetchedYt.CropRect!.Width, 3);
            Assert.True(ytDb.DeleteVideoCut(ytKey));
            Assert.Null(ytDb.FetchVideoCut(ytKey));
        }
        finally
        {
            try { Directory.Delete(tempDir, true); } catch { }
        }
    }

    [Fact]
    public void DspWaveformSilenceAndChorusWindow_DetectsCleanAndPeakRanges()
    {
        var samples = new List<float>(100 * 1000);
        for (int sec = 0; sec < 100; sec++)
        {
            float amp = (sec < 15 || sec >= 85) ? 0.005f : (sec >= 45 && sec < 70 ? 0.95f : 0.30f);
            for (int n = 0; n < 1000; n++)
                samples.Add(amp * MathF.Sin(n * 0.2f));
        }

        float[] peaks = SmartTrimAnalyzerLogic.ComputePeaks(samples, 100);
        Assert.Equal(100, peaks.Length);

        var (cStart, cEnd) = SmartTrimAnalyzerLogic.DetectCleanBounds(peaks, 100.0);
        Assert.True(cStart >= 13.0);
        Assert.True(cEnd <= 87.0);

        var (pStart, pEnd) = SmartTrimAnalyzerLogic.DetectPeakEnergyWindow(peaks, 100.0, 20.0);
        Assert.True(pStart >= 43.0);
        Assert.True(pEnd <= 72.0);
    }

    [Fact]
    public void ZeroCrossingFinder_SnapsNearSignFlip()
    {
        var samples = Enumerable.Range(0, 60).Select(i => MathF.Sin((i - 25) * 0.25f)).ToArray();
        int snapped = SmartTrimAnalyzerLogic.FindZeroCrossingOffset(samples, 27, 10);
        Assert.True(Math.Abs(snapped - 25) <= 1);
    }

    [Fact]
    public void YouTubeWatchHeatmapExtraction_ParsesMarkers()
    {
        const string html = """
            {"heatMarkers":[{"heatMarkerRenderer":{"timeRangeStartMillis":10000,"markerDurationMillis":2000,"intensityScoreNormalized":0.22}},{"heatMarkerRenderer":{"timeRangeStartMillis":48000,"markerDurationMillis":2000,"intensityScoreNormalized":0.97}}]}
            """;
        var markers = SmartTrimAnalyzerLogic.ExtractHeatmapMarkersFromWatchHtml(html);
        Assert.Equal(2, markers.Count);
        Assert.Equal(10.0, markers[0].Time, 2);
        Assert.Equal(48.0, markers[1].Time, 2);
        Assert.Equal(0.97, markers[1].Intensity, 2);
    }

    [Fact]
    public void RatingPromptLogic_HandlesSnoozeInteractedAndSongCount()
    {
        string tempDir = Path.Combine(Path.GetTempPath(), "mooziac_rate_test_" + Guid.NewGuid().ToString("N"));
        var settings = new SettingsService(Path.Combine(tempDir, "settings.json"));
        var logic = new RatingPromptLogic(settings);

        Assert.False(logic.HasInteracted);
        Assert.Equal(0, logic.PromptShownCount);

        double before = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - 1.0;
        logic.Snooze();
        Assert.True(logic.LastPromptDateUnix > before);
        Assert.Equal(1, logic.PromptShownCount);

        logic.RecordSongCompleted();
        Assert.Equal(1, logic.SongsCompletedCount);

        logic.MarkInteracted();
        Assert.True(logic.HasInteracted);
        Assert.False(logic.ShouldShowPrompt());

        try { Directory.Delete(tempDir, true); } catch { }
    }

    [Fact]
    public void UpdateReleaseLogic_ParsesCiLatestAndComparesSha256()
    {
        const string json = """
            {
              "tag_name": "ci-latest",
              "assets": [
                { "name": "Other.zip", "browser_download_url": "https://example.com/other.zip", "size": 50000000 },
                {
                  "name": "Mooziac.exe",
                  "browser_download_url": "https://github.com/shirkeharsh/mooziac-windows-port/releases/download/ci-latest/Mooziac.exe",
                  "size": 287942477,
                  "digest": "sha256:AABBCCDDEEFF00112233445566778899AABBCCDDEEFF00112233445566778899",
                  "updated_at": "2026-12-11T15:16:46Z"
                }
              ]
            }
            """;

        var asset = UpdateReleaseLogic.ParseReleaseAsset(json);
        Assert.NotNull(asset);
        Assert.Equal("ci-latest", asset!.TagName);
        Assert.Equal("aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899", asset.Sha256Hex);

        // Same SHA -> no update
        Assert.False(UpdateReleaseLogic.IsUpdateAvailable(
            "aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899", null, asset));

        // Different SHA -> update available
        Assert.True(UpdateReleaseLogic.IsUpdateAvailable(
            "0000000000000000000000000000000000000000000000000000000000000000", null, asset));

        // Corrupt/too-small size -> reject
        var tiny = asset with { SizeBytes = 1024 };
        Assert.False(UpdateReleaseLogic.IsUpdateAvailable(
            "0000000000000000000000000000000000000000000000000000000000000000", null, tiny));
    }
}
