using System.IO.Compression;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Downloads;

/// <summary>
/// Installs and periodically updates standalone yt-dlp.exe and ffmpeg.exe in %LOCALAPPDATA%\Mooziac\bin
/// and locates ffmpeg.exe (local bin, app directory, or system PATH).
/// Mirrors DependencyManager.swift.
/// </summary>
public sealed class DependencyManager
{
    private const string YtDlpWindowsUrl = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe";
    private const string FfmpegWindowsZipUrl = "https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip";

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromMinutes(6) };
    private readonly SemaphoreSlim _installLock = new(1, 1);
    private readonly SemaphoreSlim _ffmpegLock = new(1, 1);

    public string BinDirectory { get; }
    public string YtDlpExecutablePath { get; }
    public string FfmpegExecutablePath { get; }

    public DependencyManager()
    {
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("Mooziac-Windows/1.0");
        BinDirectory = Path.Combine(SettingsService.DefaultDataDirectory, "bin");
        YtDlpExecutablePath = Path.Combine(BinDirectory, "yt-dlp.exe");
        FfmpegExecutablePath = Path.Combine(BinDirectory, "ffmpeg.exe");
        try { Directory.CreateDirectory(BinDirectory); } catch { }
    }

    public bool IsHelperInstalled => File.Exists(YtDlpExecutablePath);

    public string? ResolveYtDlpPath()
    {
        if (File.Exists(YtDlpExecutablePath)) return YtDlpExecutablePath;
        string besideExe = Path.Combine(AppContext.BaseDirectory, "yt-dlp.exe");
        if (File.Exists(besideExe)) return besideExe;
        return FindOnPath("yt-dlp.exe");
    }

    public static string? ResolveFFmpegLocation()
    {
        string localBin = Path.Combine(SettingsService.DefaultDataDirectory, "bin", "ffmpeg.exe");
        if (File.Exists(localBin)) return localBin;
        string besideExe = Path.Combine(AppContext.BaseDirectory, "ffmpeg.exe");
        if (File.Exists(besideExe)) return besideExe;
        return FindOnPath("ffmpeg.exe");
    }

    public async Task<(bool Success, string? Error)> InstallHelperAsync(
        bool force = false,
        IProgress<double>? progress = null,
        CancellationToken ct = default)
    {
        if (!force && IsHelperInstalled) return (true, null);

        await _installLock.WaitAsync(ct);
        try
        {
            if (!force && IsHelperInstalled) return (true, null);

            Directory.CreateDirectory(BinDirectory);
            string tempPath = YtDlpExecutablePath + ".tmp";

            using var resp = await _http.GetAsync(YtDlpWindowsUrl, HttpCompletionOption.ResponseHeadersRead, ct);
            resp.EnsureSuccessStatusCode();

            long total = resp.Content.Headers.ContentLength ?? -1L;
            await using (var remote = await resp.Content.ReadAsStreamAsync(ct))
            await using (var fs = new FileStream(tempPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
            {
                var buffer = new byte[65536];
                long readTotal = 0;
                int read;
                while ((read = await remote.ReadAsync(buffer, ct)) > 0)
                {
                    await fs.WriteAsync(buffer.AsMemory(0, read), ct);
                    readTotal += read;
                    if (total > 0)
                        progress?.Report(Math.Clamp((double)readTotal / total, 0.0, 1.0));
                }
            }

            File.Move(tempPath, YtDlpExecutablePath, overwrite: true);
            SettingsService.Shared.Update(d => d.LastHelperUpdateCheckTimestamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds());
            return (true, null);
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
        finally
        {
            _installLock.Release();
        }
    }

    public async Task<(bool Success, string? Error)> InstallFfmpegIfNeededAsync(
        bool force = false,
        CancellationToken ct = default)
    {
        if (!force && ResolveFFmpegLocation() is not null)
            return (true, null);

        await _ffmpegLock.WaitAsync(ct);
        try
        {
            if (!force && ResolveFFmpegLocation() is not null)
                return (true, null);

            Directory.CreateDirectory(BinDirectory);
            string zipPath = Path.Combine(BinDirectory, "ffmpeg_dl.zip");
            string tmpExe = FfmpegExecutablePath + ".tmp";

            using (var resp = await _http.GetAsync(FfmpegWindowsZipUrl, HttpCompletionOption.ResponseHeadersRead, ct))
            {
                resp.EnsureSuccessStatusCode();
                await using var remote = await resp.Content.ReadAsStreamAsync(ct);
                await using var fs = new FileStream(zipPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true);
                await remote.CopyToAsync(fs, ct);
            }

            bool extracted = false;
            using (var archive = ZipFile.OpenRead(zipPath))
            {
                var entry = archive.Entries.FirstOrDefault(e =>
                    e.Name.Equals("ffmpeg.exe", StringComparison.OrdinalIgnoreCase));
                if (entry is not null)
                {
                    entry.ExtractToFile(tmpExe, overwrite: true);
                    extracted = true;
                }
            }

            try { File.Delete(zipPath); } catch { }
            if (!extracted || !File.Exists(tmpExe))
                return (false, "ffmpeg.exe not found inside archive");

            File.Move(tmpExe, FfmpegExecutablePath, overwrite: true);
            return (true, null);
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
        finally
        {
            _ffmpegLock.Release();
        }
    }

    public void UpdateHelperIfNeededOnLaunch()
    {
        if (!IsHelperInstalled) return;
        double lastCheck = SettingsService.Shared.Read(d => d.LastHelperUpdateCheckTimestamp);
        double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        if (lastCheck > 0 && (now - lastCheck) < 7 * 86400)
        {
            try
            {
                var lastWrite = File.GetLastWriteTimeUtc(YtDlpExecutablePath);
                if ((DateTime.UtcNow - lastWrite).TotalDays < 7) return;
            }
            catch { }
        }

        SettingsService.Shared.Update(d => d.LastHelperUpdateCheckTimestamp = now);
        _ = InstallHelperAsync(force: true);
    }

    private static string? FindOnPath(string fileName)
    {
        string? pathEnv = Environment.GetEnvironmentVariable("PATH");
        if (string.IsNullOrEmpty(pathEnv)) return null;
        foreach (string dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            try
            {
                string candidate = Path.Combine(dir.Trim(), fileName);
                if (File.Exists(candidate)) return candidate;
            }
            catch { }
        }
        return null;
    }
}
