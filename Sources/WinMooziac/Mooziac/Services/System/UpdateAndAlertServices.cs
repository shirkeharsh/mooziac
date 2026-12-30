using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using Mooziac.Core.Services.UpdatesAndRatings;
using Mooziac.Core.Settings;
using Mooziac.Services.Integrations;
using Mooziac.Services.Playback;
using Mooziac.Views.Windows;

namespace Mooziac.Services.System;

public enum UpdateStage
{
    Idle,
    Checking,
    Downloading,
    ReadyToRestart,
    Applying,
    UpToDate,
    Failed
}

/// <summary>
/// Checks GitHub Releases (ci-latest / latest) for newer Mooziac.exe builds using SHA-256 verification,
/// stages downloads in %LOCALAPPDATA%\Mooziac\updates, and swaps/relaunches seamlessly.
/// </summary>
public sealed class UpdateManager
{
    private static readonly Lazy<UpdateManager> LazyInstance = new(() => new UpdateManager());
    public static UpdateManager Shared => LazyInstance.Value;

    private const string CiLatestApiUrl = "https://api.github.com/repos/shirkeharsh/mooziac/releases/tags/ci-latest";
    private const string LatestReleaseApiUrl = "https://api.github.com/repos/shirkeharsh/mooziac/releases?per_page=10";

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromMinutes(10) };
    private readonly SemaphoreSlim _updateLock = new(1, 1);

    public UpdateStage Stage { get; private set; } = UpdateStage.Idle;
    public string StatusText { get; private set; } = "Automatic updates active";
    public double DownloadProgress { get; private set; }

    public string CurrentVersion
    {
        get
        {
            var v = Assembly.GetEntryAssembly()?.GetName().Version;
            return v is not null ? $"{v.Major}.{v.Minor}.{v.Build}" : "1.0.0";
        }
    }

    public Func<Task>? RequestGracefulShutdownAsync { get; set; }
    public Microsoft.UI.Dispatching.DispatcherQueue? UiDispatcher { get; set; }
    public event Action<UpdateStage, string, double>? StatusChanged;

    private static string UpdatesDirectory => Path.Combine(SettingsService.DefaultDataDirectory, "updates");
    private static string StagedExePath => Path.Combine(UpdatesDirectory, "Mooziac.exe.staged");
    private static string DownloadingExePath => Path.Combine(UpdatesDirectory, "Mooziac.exe.downloading");
    private static string AttemptedHashPath => Path.Combine(UpdatesDirectory, "Mooziac.exe.attempted.sha256");

    private UpdateManager()
    {
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("Mooziac-Windows/1.0.0");
        _http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
    }

    /// <summary>
    /// Pure .NET startup hook executed in Program.Main before Application.Start:
    /// if an update was staged in a prior session, launches updater script to swap &amp; restart before UI boots.
    /// </summary>
    public static bool TryApplyStagedUpdateOnStartup(bool isHeadless)
    {
        if (isHeadless) return false;
        if (!TryGetStandaloneExecutablePath(out string exePath)) return false;

        try
        {
            if (!File.Exists(StagedExePath)) return false;
            var fi = new FileInfo(StagedExePath);
            if (fi.Length < UpdateReleaseLogic.MinimumValidExeBytes)
            {
                try { File.Delete(StagedExePath); } catch { }
                return false;
            }

            string? currentSha = ComputeFileSha256Hex(exePath);
            string? stagedSha = ComputeFileSha256Hex(StagedExePath);
            if (string.IsNullOrEmpty(stagedSha)) return false;

            if (!string.IsNullOrEmpty(currentSha) && string.Equals(currentSha, stagedSha, StringComparison.OrdinalIgnoreCase))
            {
                try { File.Delete(StagedExePath); } catch { }
                try { File.Delete(AttemptedHashPath); } catch { }
                return false;
            }

            if (File.Exists(AttemptedHashPath))
            {
                string prevAttempt = File.ReadAllText(AttemptedHashPath).Trim();
                if (string.Equals(prevAttempt, stagedSha, StringComparison.OrdinalIgnoreCase))
                {
                    // Avoid infinite restart loop if swap failed on a protected path
                    try { File.Delete(StagedExePath); } catch { }
                    return false;
                }
            }

            Directory.CreateDirectory(UpdatesDirectory);
            File.WriteAllText(AttemptedHashPath, stagedSha);
            return LaunchUpdaterScript(exePath);
        }
        catch
        {
            return false;
        }
    }

    public async Task<(bool HasUpdate, string LatestVersion, string DownloadUrl)?> CheckForUpdateAsync()
    {
        var asset = await FetchLatestReleaseAssetAsync();
        if (asset is null) return null;

        TryGetStandaloneExecutablePath(out string? exePath);
        string? curSha = !string.IsNullOrEmpty(exePath) ? ComputeFileSha256Hex(exePath) : null;
        DateTimeOffset? curWrite = !string.IsNullOrEmpty(exePath) ? File.GetLastWriteTimeUtc(exePath) : null;
        bool hasUpdate = UpdateReleaseLogic.IsUpdateAvailable(curSha, curWrite, asset, CurrentVersion);
        return (hasUpdate, string.IsNullOrEmpty(asset.TagName) ? "ci-latest" : asset.TagName, asset.DownloadUrl);
    }

    [global::System.Runtime.InteropServices.DllImport("user32.dll", CharSet = global::System.Runtime.InteropServices.CharSet.Unicode)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

    private static void ShowUpdateInfoDialog(string title, string message)
    {
        if (Program.IsHeadless) return;
        _ = Task.Run(() =>
        {
            try { MessageBoxW(IntPtr.Zero, message, title, 0x00000040 | 0x00010000); } catch { }
        });
    }

    public async Task CheckAndStageUpdateAsync(bool userInitiated = false, CancellationToken ct = default)
    {
        if (Program.IsHeadless) return;
        if (!TryGetStandaloneExecutablePath(out string exePath))
        {
            if (userInitiated)
            {
                SetStatus(UpdateStage.Failed, "Self-update only applies to standalone Mooziac.exe", 0);
                ShowUpdateInfoDialog("Check for Updates", "In-app auto-update applies to standalone Mooziac.exe. Visit github.com/shirkeharsh/mooziac/releases to check manually.");
            }
            return;
        }

        if (!userInitiated && !SettingsService.Shared.Read(d => d.AutoUpdateEnabled))
            return;

        if (!await _updateLock.WaitAsync(0, ct))
        {
            if (Stage == UpdateStage.ReadyToRestart && userInitiated)
                await ApplyStagedUpdateAndRestartAsync();
            return;
        }

        try
        {
            if (Stage == UpdateStage.ReadyToRestart && File.Exists(StagedExePath) && userInitiated)
            {
                await ApplyStagedUpdateAndRestartAsync();
                return;
            }

            SetStatus(UpdateStage.Checking, "Checking for updates...", 0);
            SettingsService.Shared.Update(d => d.LastUpdateCheckTimestamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds());

            var asset = await FetchLatestReleaseAssetAsync(ct);
            if (asset is null)
            {
                SetStatus(userInitiated ? UpdateStage.Failed : UpdateStage.Idle,
                    userInitiated ? "Could not reach GitHub update feed" : "Automatic updates active", 0);
                if (userInitiated)
                    ShowUpdateInfoDialog("Update Check Failed", "Could not reach GitHub to check for updates. Please check your internet connection and try again.");
                return;
            }

            string? currentSha = ComputeFileSha256Hex(exePath);
            DateTimeOffset currentWriteUtc = File.GetLastWriteTimeUtc(exePath);
            if (!UpdateReleaseLogic.IsUpdateAvailable(currentSha, currentWriteUtc, asset, CurrentVersion))
            {
                SetStatus(UpdateStage.UpToDate, "You're on the latest build", 1.0);
                if (userInitiated)
                    ShowUpdateInfoDialog("Mooziac is Up to Date", $"You're already running the latest version (v{CurrentVersion}).");
                return;
            }

            if (UiDispatcher is not null)
            {
                string displayVersion = string.IsNullOrEmpty(asset.TagName) ? "Latest" : asset.TagName;
                bool accepted = await PromptUpdateAvailableAsync(displayVersion, asset.ReleaseNotes);
                if (!accepted)
                {
                    SetStatus(UpdateStage.Idle, "Update postponed", 0);
                    return;
                }
            }

            Directory.CreateDirectory(UpdatesDirectory);

            // Reuse staged build if already downloaded and matching digest
            if (File.Exists(StagedExePath) && asset.Sha256Hex is not null &&
                string.Equals(ComputeFileSha256Hex(StagedExePath), asset.Sha256Hex, StringComparison.OrdinalIgnoreCase))
            {
                SetStatus(UpdateStage.ReadyToRestart, "Update ready · Restart to apply", 1.0);
                if (userInitiated)
                    await ApplyStagedUpdateAndRestartAsync();
                return;
            }

            SetStatus(UpdateStage.Downloading, "Downloading Mooziac update...", 0.02);
            using var resp = await _http.GetAsync(asset.DownloadUrl, HttpCompletionOption.ResponseHeadersRead, ct);
            if (!resp.IsSuccessStatusCode)
            {
                SetStatus(UpdateStage.Failed, $"Update download failed (HTTP {(int)resp.StatusCode})", 0);
                return;
            }

            long totalBytes = resp.Content.Headers.ContentLength ?? asset.SizeBytes;
            if (File.Exists(DownloadingExePath)) File.Delete(DownloadingExePath);

            await using (var remote = await resp.Content.ReadAsStreamAsync(ct))
            await using (var fs = new FileStream(DownloadingExePath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
            {
                var buffer = new byte[65536];
                long totalRead = 0;
                int lastPct = -1;
                int read;
                while ((read = await remote.ReadAsync(buffer, ct)) > 0)
                {
                    await fs.WriteAsync(buffer.AsMemory(0, read), ct);
                    totalRead += read;
                    if (totalBytes > 0)
                    {
                        double ratio = Math.Clamp((double)totalRead / totalBytes, 0.0, 1.0);
                        int pct = (int)(ratio * 100);
                        if (pct >= lastPct + 3 || pct == 100)
                        {
                            lastPct = pct;
                            SetStatus(UpdateStage.Downloading, $"Downloading update... {pct}%", ratio);
                        }
                    }
                }
            }

            var dlInfo = new FileInfo(DownloadingExePath);
            if (!dlInfo.Exists || dlInfo.Length < UpdateReleaseLogic.MinimumValidExeBytes)
            {
                try { File.Delete(DownloadingExePath); } catch { }
                SetStatus(UpdateStage.Failed, "Downloaded update file was incomplete", 0);
                return;
            }

            SetStatus(UpdateStage.Applying, "Verifying update integrity...", 1.0);
            string? dlSha = await Task.Run(() => ComputeFileSha256Hex(DownloadingExePath), ct);
            if (asset.Sha256Hex is not null && !string.Equals(dlSha, asset.Sha256Hex, StringComparison.OrdinalIgnoreCase))
            {
                try { File.Delete(DownloadingExePath); } catch { }
                SetStatus(UpdateStage.Failed, "Update SHA-256 verification failed", 0);
                return;
            }

            try { File.Delete(AttemptedHashPath); } catch { }
            File.Move(DownloadingExePath, StagedExePath, overwrite: true);
            SetStatus(UpdateStage.ReadyToRestart, "Update ready · Restart to apply", 1.0);

            bool isIdle = !NowPlayingManager.Shared.CurrentState.IsPlaying && !ListenTogetherManager.Shared.IsInRoom;
            if (userInitiated || (SettingsService.Shared.Read(d => d.AutoUpdateEnabled) && isIdle))
            {
                SetStatus(UpdateStage.Applying, "Applying Mooziac update & restarting...", 1.0);
                await Task.Delay(1200, ct);
                await ApplyStagedUpdateAndRestartAsync();
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            SetStatus(UpdateStage.Failed, $"Update error: {ex.Message}", 0);
        }
        finally
        {
            _updateLock.Release();
        }
    }

    public async Task ApplyStagedUpdateAndRestartAsync()
    {
        if (!TryGetStandaloneExecutablePath(out string exePath) || !File.Exists(StagedExePath))
            return;

        SetStatus(UpdateStage.Applying, "Restarting to apply update...", 1.0);
        try { File.Delete(AttemptedHashPath); } catch { }

        if (LaunchUpdaterScript(exePath))
        {
            if (RequestGracefulShutdownAsync is not null)
                await RequestGracefulShutdownAsync();
            else
                Environment.Exit(0);
        }
        else
        {
            SetStatus(UpdateStage.Failed, "Could not launch updater script", 0);
        }
    }

    private Task<bool> PromptUpdateAvailableAsync(string newVersion, string releaseNotes)
    {
        var dispatcher = UiDispatcher;
        if (dispatcher is null) return Task.FromResult(true);

        var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.TryEnqueue(() =>
        {
            try
            {
                var win = new UpdateAvailableWindow(CurrentVersion, newVersion, releaseNotes);
                win.DecisionMade += accepted => tcs.TrySetResult(accepted);
                win.Activate();
            }
            catch
            {
                tcs.TrySetResult(true);
            }
        });
        return tcs.Task;
    }

    private async Task<GitHubExeReleaseAsset?> FetchLatestReleaseAssetAsync(CancellationToken ct = default)
    {
        try
        {
            using var resp = await _http.GetAsync(LatestReleaseApiUrl, ct);
            if (!resp.IsSuccessStatusCode) return null;
            string json = await resp.Content.ReadAsStringAsync(ct);
            return UpdateReleaseLogic.ParseReleaseAsset(json);
        }
        catch
        {
            return null;
        }
    }

    private static bool LaunchUpdaterScript(string targetExePath)
    {
        try
        {
            Directory.CreateDirectory(UpdatesDirectory);
            string batPath = Path.Combine(UpdatesDirectory, "apply_mooziac_update.cmd");
            int pid = Environment.ProcessId;
            string script = $"""
                @echo off
                setlocal
                set "TARGET={targetExePath}"
                set "STAGED={StagedExePath}"
                :waitproc
                tasklist /FI "PID eq {pid}" 2>nul | find "{pid}" >nul
                if not errorlevel 1 (
                    timeout /t 1 /nobreak >nul
                    goto waitproc
                )
                timeout /t 1 /nobreak >nul
                move /Y "%STAGED%" "%TARGET%" >nul 2>nul
                if exist "%STAGED%" (
                    copy /Y "%STAGED%" "%TARGET%" >nul 2>nul
                    if not errorlevel 1 del /F /Q "%STAGED%" >nul 2>nul
                )
                start "" "%TARGET%"
                del "%~f0" >nul 2>nul
                """;
            File.WriteAllText(batPath, script, Encoding.ASCII);

            bool writable = IsDirectoryWritable(Path.GetDirectoryName(targetExePath));
            var psi = new ProcessStartInfo
            {
                FileName = "cmd.exe",
                Arguments = $"/c \"{batPath}\"",
                UseShellExecute = !writable,
                Verb = writable ? "" : "runas",
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            return Process.Start(psi) is not null;
        }
        catch
        {
            return false;
        }
    }

    private static bool IsDirectoryWritable(string? dir)
    {
        if (string.IsNullOrEmpty(dir)) return false;
        try
        {
            string probe = Path.Combine(dir, $".mooziac_write_test_{Guid.NewGuid():N}");
            using (File.Create(probe, 1, FileOptions.DeleteOnClose)) { }
            return true;
        }
        catch
        {
            return false;
        }
    }

    private static bool TryGetStandaloneExecutablePath(out string exePath)
    {
        string? p = Environment.ProcessPath;
        if (!string.IsNullOrEmpty(p) &&
            p.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) &&
            !Path.GetFileName(p).Equals("dotnet.exe", StringComparison.OrdinalIgnoreCase) &&
            File.Exists(p))
        {
            exePath = p;
            return true;
        }
        exePath = string.Empty;
        return false;
    }

    private static string? ComputeFileSha256Hex(string filePath)
    {
        try
        {
            using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            byte[] hash = SHA256.HashData(fs);
            return Convert.ToHexString(hash).ToLowerInvariant();
        }
        catch
        {
            return null;
        }
    }

    private void SetStatus(UpdateStage stage, string text, double progress)
    {
        Stage = stage;
        StatusText = text;
        DownloadProgress = progress;
        StatusChanged?.Invoke(stage, text, progress);
    }
}

/// <summary>
/// Tracks launches/completions and shows RatingPromptWindow when eligible. Mirrors RatingPromptManager.swift.
/// </summary>
public sealed class RatingPromptManager
{
    private static readonly Lazy<RatingPromptManager> LazyInstance = new(() => new RatingPromptManager());
    public static RatingPromptManager Shared => LazyInstance.Value;

    public RatingPromptLogic Logic { get; } = new();
    private RatingPromptWindow? _activeWindow;

    private RatingPromptManager()
    {
        Logic.RecordLaunch();
    }

    public void RecordSongCompleted() => Logic.RecordSongCompleted();

    public void CheckAndShowIfEligible()
    {
        if (_activeWindow is not null) return;
        if (!Logic.ShouldShowPrompt()) return;

        // Immediately record snooze so closing, skipping tracks, or restarting never re-shows on every song.
        Logic.Snooze();
        var win = new RatingPromptWindow();
        _activeWindow = win;
        win.Closed += (_, _) => _activeWindow = null;
        win.Activate();
    }
}

/// <summary>
/// Shows crisp non-focus track &amp; up-next toast announcements on FloatingLyricsBarWindow.
/// Mirrors TrackNotificationManager.swift &amp; UpNextAlertManager.swift.
/// </summary>
public sealed class TrackAndUpNextAlertService
{
    private static readonly Lazy<TrackAndUpNextAlertService> LazyInstance = new(() => new TrackAndUpNextAlertService());
    public static TrackAndUpNextAlertService Shared => LazyInstance.Value;

    private string _lastTrackId = string.Empty;

    public void Start()
    {
        NowPlayingManager.Shared.StateChanged += st =>
        {
            if (string.IsNullOrEmpty(st.Title) || st.Title == "Not Playing" || st.IsAd) return;
            if (st.TrackId != _lastTrackId)
            {
                _lastTrackId = st.TrackId;
                RatingPromptManager.Shared.RecordSongCompleted();
                RatingPromptManager.Shared.CheckAndShowIfEligible();
                if (SettingsService.Shared.Read(d => d.IsUpNextAlertEnabled) && !FloatingLyricsBarWindow.Shared.IsEnabled)
                    FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"♪ {st.Title} — {st.Artist}");
            }
        };
    }
}
