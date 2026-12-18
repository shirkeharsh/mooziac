using System.Diagnostics;
using System.Globalization;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Trimmer;
using Mooziac.Core.Settings;
using Mooziac.Services.Downloads;
using NAudio.Wave;

namespace Mooziac.Services.Trimmer;

/// <summary>
/// Coordinates Smart Audio & Video Trimmer: NAudio PCM peak analysis, YouTube Heatmap / SponsorBlock POI,
/// SQLite persistence (local track_cuts & youtube video_cuts), and ffmpeg.exe export (including 9:16 vertical crop).
/// Mirrors SmartTrimmerCoordinator.swift & SmartMediaExporter.swift.
/// </summary>
public sealed class SmartTrimmerCoordinator
{
    private static readonly Lazy<SmartTrimmerCoordinator> LazyInstance = new(() => new SmartTrimmerCoordinator());
    public static SmartTrimmerCoordinator Shared => LazyInstance.Value;

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(10) };

    public TrimCutRecord? GetSavedCut(string mediaKey, SmartTrimMediaKind kind) =>
        kind == SmartTrimMediaKind.LocalAudio
            ? LocalDatabaseManager.Shared.FetchTrackCut(mediaKey)
            : YouTubeDatabaseManager.Shared.FetchVideoCut(mediaKey);

    public bool SaveCut(TrimCutRecord record) =>
        record.MediaKind == SmartTrimMediaKind.LocalAudio
            ? LocalDatabaseManager.Shared.UpsertTrackCut(record)
            : YouTubeDatabaseManager.Shared.UpsertVideoCut(record);

    public bool DeleteCut(string mediaKey, SmartTrimMediaKind kind) =>
        kind == SmartTrimMediaKind.LocalAudio
            ? LocalDatabaseManager.Shared.DeleteTrackCut(mediaKey)
            : YouTubeDatabaseManager.Shared.DeleteVideoCut(mediaKey);

    public async Task<(float[] Peaks, double Duration, (double Start, double End) Clean, (double Start, double End) Chorus)> AnalyzeLocalFileAsync(
        string filePath, int bucketCount = 120)
    {
        return await Task.Run(() =>
        {
            if (!File.Exists(filePath))
                return (Array.Empty<float>(), 0.0, (0.0, 0.0), (0.0, 0.0));

            try
            {
                using WaveStream reader = Path.GetExtension(filePath).ToLowerInvariant() is ".wav" or ".aiff"
                    ? new AudioFileReader(filePath)
                    : new MediaFoundationReader(filePath);

                double duration = reader.TotalTime.TotalSeconds;
                var sp = reader.ToSampleProvider();
                var samples = new List<float>(44100 * 10);
                float[] buf = new float[8192];
                int read;
                // Sample up to ~3M samples (~68s mono equiv or downsampled stride) to stay memory-light
                int stride = duration > 180 ? 8 : 2;
                int counter = 0;
                while ((read = sp.Read(buf, 0, buf.Length)) > 0)
                {
                    for (int i = 0; i < read; i += stride)
                        samples.Add(buf[i]);
                    if (++counter > 5000) break;
                }

                float[] peaks = SmartTrimAnalyzerLogic.ComputePeaks(samples, bucketCount);
                var clean = SmartTrimAnalyzerLogic.DetectCleanBounds(peaks, duration);
                var chorus = SmartTrimAnalyzerLogic.DetectPeakEnergyWindow(peaks, duration, 25.0);
                return (peaks, duration, clean, chorus);
            }
            catch
            {
                return (Array.Empty<float>(), 0.0, (0.0, 0.0), (0.0, 0.0));
            }
        });
    }

    public async Task<List<HeatmapMarker>> FetchYouTubeHeatmapAsync(string videoId, CancellationToken ct = default)
    {
        if (string.IsNullOrEmpty(videoId)) return [];
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, $"https://www.youtube.com/watch?v={videoId}");
            req.Headers.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36");
            req.Headers.TryAddWithoutValidation("Cookie", "CONSENT=YES+cb.20210328-17-p0.en+FX+999");
            using var resp = await _http.SendAsync(req, ct);
            if (!resp.IsSuccessStatusCode) return [];
            string html = await resp.Content.ReadAsStringAsync(ct);
            return SmartTrimAnalyzerLogic.ExtractHeatmapMarkersFromWatchHtml(html);
        }
        catch
        {
            return [];
        }
    }

    public async Task<(bool Success, string? Error)> ExportTrimmedMediaAsync(
        string inputPath,
        string outputPath,
        TrimCutRecord cut,
        CancellationToken ct = default)
    {
        string? ffmpeg = DependencyManager.ResolveFFmpegLocation();
        if (string.IsNullOrEmpty(ffmpeg))
        {
            var (dlOk, _) = await DownloadManager.Shared.Dependencies.InstallFfmpegIfNeededAsync(ct: ct);
            if (dlOk) ffmpeg = DependencyManager.ResolveFFmpegLocation();
        }
        if (string.IsNullOrEmpty(ffmpeg))
            return (false, "ffmpeg.exe could not be installed in %LOCALAPPDATA%\\Mooziac\\bin");

        var psi = new ProcessStartInfo
        {
            FileName = ffmpeg,
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden,
            RedirectStandardError = true
        };

        psi.ArgumentList.Add("-y");
        psi.ArgumentList.Add("-ss");
        psi.ArgumentList.Add(cut.StartTime.ToString("0.###", CultureInfo.InvariantCulture));
        psi.ArgumentList.Add("-to");
        psi.ArgumentList.Add(cut.EndTime.ToString("0.###", CultureInfo.InvariantCulture));
        psi.ArgumentList.Add("-i");
        psi.ArgumentList.Add(inputPath);

        double clipDur = Math.Max(0.2, cut.EndTime - cut.StartTime);
        var aFilters = new List<string>();
        if (cut.FadeInDuration > 0.05)
            aFilters.Add($"afade=t=in:st=0:d={cut.FadeInDuration.ToString("0.##", CultureInfo.InvariantCulture)}");
        if (cut.FadeOutDuration > 0.05 && clipDur > cut.FadeOutDuration)
        {
            double outStart = Math.Max(0, clipDur - cut.FadeOutDuration);
            aFilters.Add($"afade=t=out:st={outStart.ToString("0.##", CultureInfo.InvariantCulture)}:d={cut.FadeOutDuration.ToString("0.##", CultureInfo.InvariantCulture)}");
        }
        if (aFilters.Count > 0)
        {
            psi.ArgumentList.Add("-af");
            psi.ArgumentList.Add(string.Join(",", aFilters));
        }

        if (cut.CropRect is { } crop && cut.MediaKind == SmartTrimMediaKind.OnlineYouTube)
        {
            string vf = string.Create(CultureInfo.InvariantCulture,
                $"crop=iw*{crop.Width:0.###}:ih*{crop.Height:0.###}:iw*{crop.X:0.###}:ih*{crop.Y:0.###}");
            psi.ArgumentList.Add("-vf");
            psi.ArgumentList.Add(vf);
        }

        psi.ArgumentList.Add(outputPath);

        try
        {
            using var proc = Process.Start(psi);
            if (proc is null) return (false, "Failed to start ffmpeg.exe");
            string err = await proc.StandardError.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);
            return proc.ExitCode == 0 ? (true, null) : (false, err.Length > 200 ? err[^200..] : err);
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
    }

    public async Task<(bool Success, string? FilePath, string? Error)> DownloadOnlineAudioTempAsync(
        string videoId,
        CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(videoId))
            return (false, null, "No video ID to download");

        var deps = DownloadManager.Shared.Dependencies;
        string? ytDlp = deps.ResolveYtDlpPath();
        if (string.IsNullOrEmpty(ytDlp))
        {
            var (ok, err) = await deps.InstallHelperAsync(ct: ct);
            if (!ok) return (false, null, err ?? "yt-dlp.exe install failed");
            ytDlp = deps.ResolveYtDlpPath();
        }
        if (string.IsNullOrEmpty(ytDlp))
            return (false, null, "yt-dlp.exe not found");

        string tempDir = Path.Combine(SettingsService.DefaultDataDirectory, "Cache", "TempTrim");
        try { Directory.CreateDirectory(tempDir); } catch { }

        string outTpl = Path.Combine(tempDir, $"{videoId}_src.%(ext)s");
        foreach (string existing in Directory.GetFiles(tempDir, $"{videoId}_src.*"))
        {
            return (true, existing, null);
        }

        var psi = new ProcessStartInfo
        {
            FileName = ytDlp,
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden,
            RedirectStandardError = true
        };
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add("bestaudio[ext=m4a]/bestaudio");
        psi.ArgumentList.Add("--no-playlist");
        psi.ArgumentList.Add("-o");
        psi.ArgumentList.Add(outTpl);
        psi.ArgumentList.Add($"https://www.youtube.com/watch?v={videoId}");

        try
        {
            using var proc = Process.Start(psi);
            if (proc is null) return (false, null, "Failed to start yt-dlp.exe");
            string err = await proc.StandardError.ReadToEndAsync(ct);
            await proc.WaitForExitAsync(ct);
            if (proc.ExitCode != 0)
                return (false, null, err.Length > 180 ? err[^180..] : err);

            string? downloaded = Directory.GetFiles(tempDir, $"{videoId}_src.*").FirstOrDefault();
            return downloaded is not null
                ? (true, downloaded, null)
                : (false, null, "Downloaded temp audio file not found");
        }
        catch (Exception ex)
        {
            return (false, null, ex.Message);
        }
    }
}
