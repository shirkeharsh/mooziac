using System.Diagnostics;
using System.Text;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Audio;
using Mooziac.Core.Services.Downloads;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Support;

namespace Mooziac.Services.Downloads;

public enum DownloadStateKind
{
    Queued,
    Downloading,
    Completed,
    Failed
}

public sealed record DownloadProgressInfo(
    string Id,
    string? VideoId,
    string Title,
    string Artist,
    double Progress,
    string Eta,
    string Speed,
    DownloadStateKind State,
    string? ErrorMessage = null);

/// <summary>
/// Manages single and batch audio downloads into the local library:
/// O(1) dedup, Tier 1 native YtmClient stream download, Tier 2 hidden yt-dlp.exe + ffmpeg.exe fallback,
/// TagLib validation, atomic file move, artwork staging, and idempotent task completion (§E.1).
/// Mirrors DownloadManager.swift.
/// </summary>
public sealed class DownloadManager
{
    private static readonly Lazy<DownloadManager> LazyInstance = new(() => new DownloadManager());
    public static DownloadManager Shared => LazyInstance.Value;

    private sealed class QueueTask
    {
        public string Id { get; init; } = "";
        public string UrlOrVideoId { get; init; } = "";
        public string Title { get; init; } = "";
        public string Artist { get; init; } = "";
        public string ArtworkUrl { get; init; } = "";
        public double Progress { get; set; }
        public string Eta { get; set; } = "";
        public string Speed { get; set; } = "";
        public DownloadStateKind State { get; set; } = DownloadStateKind.Queued;
        public Action<bool, string>? Completion { get; init; }
        public CancellationTokenSource Cts { get; } = new();
    }

    private readonly object _queueLock = new();
    private readonly Queue<QueueTask> _tasksQueue = new();
    private readonly HashSet<string> _cancelledIds = [];
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromMinutes(10) };

    private QueueTask? _activeTask;
    private Process? _activeProcess;
    private string? _activeJobDir;
    private double _lastBroadcastProgress = -1.0;

    public bool IsDownloading { get; private set; }
    public string CurrentDownloadTitle { get; private set; } = string.Empty;
    public double CurrentProgress { get; private set; }
    public string CurrentEta { get; private set; } = string.Empty;
    public string CurrentSpeed { get; private set; } = string.Empty;
    public int CurrentItemCountInBatch { get; private set; }
    public int TotalBatchCount { get; private set; }

    public DependencyManager Dependencies { get; } = new();

    /// <summary>Optional Phase 6 hook to fetch raw synced LRC lyrics after download finalization.</summary>
    public Func<string, string, string?, Task<string?>>? SyncedLrcFetcherAsync { get; set; }

    public event Action<bool, string>? DownloadStatusChanged;
    public event Action<DownloadProgressInfo>? ProgressUpdated;
    public event Action? QueueChanged;

    public int RemainingQueueCount
    {
        get
        {
            lock (_queueLock)
                return _tasksQueue.Count + (_activeTask is not null ? 1 : 0);
        }
    }

    public string DownloadingBaseDirectory
    {
        get
        {
            string folder = Path.Combine(LocalLibraryManager.Shared.MusicFolderPath, ".downloading");
            try { Directory.CreateDirectory(folder); } catch { }
            return folder;
        }
    }

    private DownloadManager()
    {
        CleanupStaleDownloads();
        QueueChanged += PersistQueue;
    }

    public void UpdateHelperIfNeededOnLaunch() => Dependencies.UpdateHelperIfNeededOnLaunch();

    public void CleanupStaleDownloads()
    {
        _ = Task.Run(() =>
        {
            string baseDir = DownloadingBaseDirectory;
            if (!Directory.Exists(baseDir)) return;
            foreach (string dir in Directory.GetDirectories(baseDir))
            {
                if (!string.Equals(dir, _activeJobDir, StringComparison.OrdinalIgnoreCase))
                {
                    try { Directory.Delete(dir, recursive: true); } catch { }
                }
            }
        });
    }

    public void ResumePendingDownloadsFromDisk()
    {
        var jobs = DownloadQueuePersistence.Load();
        if (jobs.Count == 0) return;

        var items = jobs.Select(j => (j.TaskId, j.YtVideoId, j.Title, j.Artist, j.ArtworkUrl)).ToList();
        QueueTracks(items);
    }

    public DownloadProgressInfo? StatusFor(string id, string? videoId = null)
    {
        lock (_queueLock)
        {
            if (_activeTask is { } active &&
                (active.Id == id || (!string.IsNullOrEmpty(videoId) && active.UrlOrVideoId.Contains(videoId, StringComparison.Ordinal))))
            {
                return new DownloadProgressInfo(active.Id, videoId, active.Title, active.Artist, active.Progress, active.Eta, active.Speed, active.State);
            }

            foreach (var q in _tasksQueue)
            {
                if (q.Id == id || (!string.IsNullOrEmpty(videoId) && q.UrlOrVideoId.Contains(videoId, StringComparison.Ordinal)))
                    return new DownloadProgressInfo(q.Id, videoId, q.Title, q.Artist, 0.0, "", "", DownloadStateKind.Queued);
            }
        }
        return null;
    }

    public void DownloadTrack(
        string urlOrVideoId,
        string title,
        string artist,
        string artworkUrl = "",
        Action<bool, string>? completion = null)
    {
        QueueTrack(Guid.NewGuid().ToString(), urlOrVideoId, title, artist, artworkUrl, completion);
    }

    public void QueueTrack(
        string id,
        string urlOrVideoId,
        string title,
        string artist,
        string artworkUrl = "",
        Action<bool, string>? completion = null)
    {
        string cleanT = StringHelpers.CleanSongInfo(title);
        string cleanA = StringHelpers.CleanSongInfo(artist);
        string? videoId = YouTubeUrlExtractor.ExtractVideoId(urlOrVideoId);

        bool alreadyExists = LocalLibraryManager.Shared.AllTracks.Any(track =>
        {
            if (!string.IsNullOrEmpty(videoId) && !string.IsNullOrEmpty(track.YtVideoId) && track.YtVideoId == videoId)
                return true;
            bool matchTitle = string.Equals(track.Title, cleanT, StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(track.CleanTitle, cleanT, StringComparison.OrdinalIgnoreCase);
            bool matchArtist = string.IsNullOrEmpty(cleanA) ||
                               string.Equals(track.Artist, cleanA, StringComparison.OrdinalIgnoreCase) ||
                               string.Equals(track.CleanArtist, cleanA, StringComparison.OrdinalIgnoreCase);
            return matchTitle && matchArtist;
        });

        if (alreadyExists)
        {
            BroadcastProgress(id, videoId, cleanT, 1.0, "", "", DownloadStateKind.Completed);
            completion?.Invoke(true, "Already in offline library");
            return;
        }

        lock (_queueLock)
        {
            if (_activeTask?.Id == id || _tasksQueue.Any(x => x.Id == id))
                return;

            _tasksQueue.Enqueue(new QueueTask
            {
                Id = id,
                UrlOrVideoId = urlOrVideoId,
                Title = cleanT,
                Artist = cleanA,
                ArtworkUrl = artworkUrl,
                Completion = completion
            });
            TotalBatchCount = Math.Max(TotalBatchCount, _tasksQueue.Count + (_activeTask is not null ? 1 : 0));
        }

        BroadcastProgress(id, videoId, cleanT, 0.0, "", "", DownloadStateKind.Queued);
        BroadcastQueueStatus();
        ProcessNextQueueTask();
    }

    public void QueueTracks(IEnumerable<(string Id, string UrlOrVideoId, string Title, string Artist, string ArtworkUrl)> tracks)
    {
        var library = LocalLibraryManager.Shared.AllTracks;
        var existingVideoIds = new HashSet<string>(StringComparer.Ordinal);
        var existingSignatures = new HashSet<string>(StringComparer.Ordinal);

        foreach (var t in library)
        {
            if (!string.IsNullOrEmpty(t.YtVideoId)) existingVideoIds.Add(t.YtVideoId);
            existingSignatures.Add(YtDlpOutputParser.LibrarySignature(t.Title, t.Artist));
        }

        int newlyQueued = 0;
        lock (_queueLock)
        {
            var queuedIds = new HashSet<string>(_tasksQueue.Select(x => x.Id), StringComparer.Ordinal);
            if (_activeTask is not null) queuedIds.Add(_activeTask.Id);

            foreach (var item in tracks)
            {
                string cleanT = StringHelpers.CleanSongInfo(item.Title);
                string cleanA = StringHelpers.CleanSongInfo(item.Artist);
                string? videoId = YouTubeUrlExtractor.ExtractVideoId(item.UrlOrVideoId);

                bool dup = (!string.IsNullOrEmpty(videoId) && existingVideoIds.Contains(videoId)) ||
                           existingSignatures.Contains(YtDlpOutputParser.LibrarySignature(cleanT, cleanA)) ||
                           queuedIds.Contains(item.Id);

                if (dup)
                {
                    BroadcastProgress(item.Id, videoId, cleanT, 1.0, "", "", DownloadStateKind.Completed);
                    continue;
                }

                _tasksQueue.Enqueue(new QueueTask
                {
                    Id = item.Id,
                    UrlOrVideoId = item.UrlOrVideoId,
                    Title = cleanT,
                    Artist = cleanA,
                    ArtworkUrl = item.ArtworkUrl
                });
                queuedIds.Add(item.Id);
                newlyQueued++;
                BroadcastProgress(item.Id, videoId, cleanT, 0.0, "", "", DownloadStateKind.Queued);
            }

            TotalBatchCount = Math.Max(TotalBatchCount, _tasksQueue.Count + (_activeTask is not null ? 1 : 0));
        }

        BroadcastQueueStatus();
        if (newlyQueued > 0)
            ProcessNextQueueTask();
    }

    public void CancelTask(string id)
    {
        QueueTask? activeToFinish = null;
        Process? proc = null;

        lock (_queueLock)
        {
            _cancelledIds.Add(id);
            if (_tasksQueue.Any(x => x.Id == id))
            {
                var remaining = _tasksQueue.Where(x => x.Id != id).ToList();
                _tasksQueue.Clear();
                foreach (var r in remaining) _tasksQueue.Enqueue(r);
                BroadcastQueueStatus();
                return;
            }

            if (_activeTask?.Id == id)
            {
                activeToFinish = _activeTask;
                activeToFinish.Cts.Cancel();
                proc = _activeProcess;
            }
        }

        KillProcessSafely(proc);
        if (activeToFinish is not null)
            FinishTask(activeToFinish, false, "Download cancelled");
    }

    public void CancelAllDownloads()
    {
        QueueTask? activeToFinish;
        Process? proc;

        lock (_queueLock)
        {
            foreach (var t in _tasksQueue) _cancelledIds.Add(t.Id);
            if (_activeTask is not null) _cancelledIds.Add(_activeTask.Id);
            _tasksQueue.Clear();
            activeToFinish = _activeTask;
            activeToFinish?.Cts.Cancel();
            proc = _activeProcess;
        }

        KillProcessSafely(proc);
        if (activeToFinish is not null)
            FinishTask(activeToFinish, false, "Download cancelled");
        else
            BroadcastQueueStatus();
    }

    private void ProcessNextQueueTask()
    {
        _ = Task.Run(async () =>
        {
            QueueTask nextTask;
            lock (_queueLock)
            {
                if (_activeTask is not null) return;
                if (_tasksQueue.Count == 0)
                {
                    IsDownloading = false;
                    CurrentDownloadTitle = string.Empty;
                    CurrentProgress = 0.0;
                    CurrentEta = string.Empty;
                    CurrentSpeed = string.Empty;
                    TotalBatchCount = 0;
                    CurrentItemCountInBatch = 0;
                    _lastBroadcastProgress = -1.0;
                    DownloadStatusChanged?.Invoke(false, "");
                    BroadcastQueueStatus();
                    return;
                }

                nextTask = _tasksQueue.Dequeue();
                nextTask.State = DownloadStateKind.Downloading;
                _activeTask = nextTask;
                CurrentItemCountInBatch++;
            }

            nextTask.Cts.CancelAfter(TimeSpan.FromMinutes(20));
            await ExecuteDownloadTaskAsync(nextTask);
        });
    }

    private async Task ExecuteDownloadTaskAsync(QueueTask task)
    {
        string cleanT = task.Title;
        string cleanA = task.Artist;
        string? videoId = YouTubeUrlExtractor.ExtractVideoId(task.UrlOrVideoId);

        IsDownloading = true;
        CurrentDownloadTitle = cleanT;
        CurrentProgress = 0.0;
        CurrentEta = "";
        CurrentSpeed = "";
        _lastBroadcastProgress = -1.0;
        DownloadStatusChanged?.Invoke(true, $"Downloading {cleanT}...");
        BroadcastProgress(task.Id, videoId, cleanT, 0.05, "", "", DownloadStateKind.Downloading);
        BroadcastQueueStatus();

        string rawName = $"{(string.IsNullOrEmpty(cleanA) ? "Unknown" : cleanA)} - {(string.IsNullOrEmpty(cleanT) ? "Track" : cleanT)}";
        string safeFilename = YtDlpOutputParser.SanitizeFileName(rawName);
        if (string.IsNullOrEmpty(safeFilename)) safeFilename = Guid.NewGuid().ToString("N");

        string jobDir = Path.Combine(DownloadingBaseDirectory, Guid.NewGuid().ToString());
        try
        {
            Directory.CreateDirectory(jobDir);
        }
        catch (Exception ex)
        {
            FinishTask(task, false, $"Failed to create sandbox: {ex.Message}");
            return;
        }

        _activeJobDir = jobDir;

        try
        {
            string? resolvedVid = videoId;
            if (string.IsNullOrEmpty(resolvedVid) && !string.IsNullOrEmpty(cleanT))
            {
                string query = string.IsNullOrEmpty(cleanA) ? cleanT : $"{cleanA} {cleanT}";
                var top = await YtmClient.Shared.SearchTopTrackAsync(query, ct: task.Cts.Token);
                if (IsCancelled(task))
                {
                    CleanupJobDir(jobDir);
                    FinishTask(task, false, "Download cancelled");
                    return;
                }
                if (top is not null && !string.IsNullOrEmpty(top.VideoId))
                    resolvedVid = top.VideoId;
            }

            bool nativeOk = false;
            if (!string.IsNullOrEmpty(resolvedVid) && resolvedVid.Length == 11)
            {
                nativeOk = await TryNativeDownloadAsync(task, jobDir, safeFilename, resolvedVid);
            }

            if (!nativeOk)
            {
                if (IsCancelled(task))
                {
                    CleanupJobDir(jobDir);
                    FinishTask(task, false, "Download cancelled");
                    return;
                }

                bool ytdlpOk = await RunYtDlpDownloadAsync(task, jobDir, safeFilename, resolvedVid);
                if (!ytdlpOk)
                    return;
            }

            await FinalizeSuccessfulJobAsync(task, jobDir, cleanA, cleanT, resolvedVid, safeFilename);
        }
        catch (OperationCanceledException)
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, "Download cancelled");
        }
        catch (Exception ex)
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, $"Error: {ex.Message}");
        }
    }

    private async Task<bool> TryNativeDownloadAsync(QueueTask task, string jobDir, string safeFilename, string videoId)
    {
        try
        {
            var stream = await YtmClient.Shared.FetchDirectStreamUrlAsync(videoId, task.Cts.Token);
            if (stream is null || string.IsNullOrEmpty(stream.StreamUrl))
                return false;

            bool isWebm = stream.Itag == 251 || stream.MimeType.Contains("webm", StringComparison.OrdinalIgnoreCase);
            if (isWebm && DependencyManager.ResolveFFmpegLocation() is null)
            {
                // Without ffmpeg we cannot remux webm->m4a cleanly; let yt-dlp pick m4a/opus directly.
                return false;
            }

            using var req = new HttpRequestMessage(HttpMethod.Get, stream.StreamUrl);
            req.Headers.UserAgent.ParseAdd(!string.IsNullOrEmpty(stream.UserAgent)
                ? stream.UserAgent
                : "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip");

            using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, task.Cts.Token);
            if (!resp.IsSuccessStatusCode) return false;

            string ext = isWebm ? "webm" : "m4a";
            string outPath = Path.Combine(jobDir, $"{safeFilename}.{ext}");
            long total = resp.Content.Headers.ContentLength ?? stream.ContentLength ?? -1L;

            await using var remote = await resp.Content.ReadAsStreamAsync(task.Cts.Token);
            await using var fs = new FileStream(outPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true);
            var buffer = new byte[65536];
            long readTotal = 0;
            int read;
            while ((read = await remote.ReadAsync(buffer, task.Cts.Token)) > 0)
            {
                await fs.WriteAsync(buffer.AsMemory(0, read), task.Cts.Token);
                readTotal += read;
                if (total > 0)
                {
                    double pct = 0.05 + 0.85 * Math.Clamp((double)readTotal / total, 0.0, 1.0);
                    HandleStreamingProgress(task.Id, videoId, task.Title, pct, "", "");
                }
            }

            if (isWebm && DependencyManager.ResolveFFmpegLocation() is { } ffmpeg)
            {
                string m4aOut = Path.Combine(jobDir, $"{safeFilename}.m4a");
                if (await RemuxWithFfmpegAsync(ffmpeg, outPath, m4aOut, task.Cts.Token))
                {
                    try { File.Delete(outPath); } catch { }
                }
            }

            return ValidateJobAudioFile(jobDir) is not null;
        }
        catch
        {
            return false;
        }
    }

    private async Task<bool> RunYtDlpDownloadAsync(QueueTask task, string jobDir, string safeFilename, string? videoId)
    {
        string? targetQuery;
        if (task.UrlOrVideoId.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
            task.UrlOrVideoId.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            targetQuery = (task.UrlOrVideoId.Contains("watch?v=", StringComparison.Ordinal) ||
                           task.UrlOrVideoId.Contains("youtu.be/", StringComparison.Ordinal))
                ? task.UrlOrVideoId
                : (!string.IsNullOrEmpty(task.Title) ? $"ytsearch1:{task.Artist} - {task.Title}" : task.UrlOrVideoId);
        }
        else if (!string.IsNullOrEmpty(task.UrlOrVideoId) && !task.UrlOrVideoId.Contains(' ') && task.UrlOrVideoId.Length == 11)
        {
            targetQuery = $"https://music.youtube.com/watch?v={task.UrlOrVideoId}";
        }
        else if (!string.IsNullOrEmpty(task.Title))
        {
            targetQuery = $"ytsearch1:{task.Artist} - {task.Title}";
        }
        else
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, "Invalid track query");
            return false;
        }

        string? ytDlp = Dependencies.ResolveYtDlpPath();
        if (ytDlp is null)
        {
            DownloadStatusChanged?.Invoke(true, "Setting up helper...");
            var prog = new Progress<double>(pct =>
                BroadcastProgress(task.Id, videoId, task.Title, pct, "", "Helper Setup", DownloadStateKind.Downloading));
            var (ok, err) = await Dependencies.InstallHelperAsync(progress: prog, ct: task.Cts.Token);
            if (!ok || (ytDlp = Dependencies.ResolveYtDlpPath()) is null)
            {
                CleanupJobDir(jobDir);
                FinishTask(task, false, err ?? "Helper installation failed");
                return false;
            }
        }

        if (DependencyManager.ResolveFFmpegLocation() is null)
            _ = Dependencies.InstallFfmpegIfNeededAsync();

        var (exitCode, errorMsg) = await ExecuteYtDlpAttemptAsync(ytDlp, targetQuery, jobDir, safeFilename, task, videoId, useAndroidVr: true);
        if (exitCode != 0 && !IsCancelled(task))
        {
            bool likelyStaleHelper = !string.IsNullOrEmpty(errorMsg) &&
                (errorMsg.Contains("403", StringComparison.OrdinalIgnoreCase) ||
                 errorMsg.Contains("Sign in", StringComparison.OrdinalIgnoreCase) ||
                 errorMsg.Contains("nsig", StringComparison.OrdinalIgnoreCase) ||
                 errorMsg.Contains("Unsupported", StringComparison.OrdinalIgnoreCase) ||
                 errorMsg.Contains("fragment", StringComparison.OrdinalIgnoreCase));

            if (likelyStaleHelper)
            {
                HandleStreamingProgress(task.Id, videoId, task.Title, 0.05, "", "Updating helper...");
                var (healed, _) = await Dependencies.InstallHelperAsync(force: true, ct: task.Cts.Token);
                if (healed && Dependencies.ResolveYtDlpPath() is { } refreshed)
                    ytDlp = refreshed;
            }

            (exitCode, errorMsg) = await ExecuteYtDlpAttemptAsync(ytDlp, targetQuery, jobDir, safeFilename, task, videoId, useAndroidVr: false);
        }

        if (exitCode != 0)
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, errorMsg ?? $"yt-dlp failed ({exitCode})");
            return false;
        }

        return true;
    }

    private async Task<(int ExitCode, string? ErrorMessage)> ExecuteYtDlpAttemptAsync(
        string ytDlp,
        string targetQuery,
        string jobDir,
        string safeFilename,
        QueueTask task,
        string? videoId,
        bool useAndroidVr)
    {
        string outputTemplate = Path.Combine(jobDir, $"{safeFilename}.%(ext)s");
        var psi = new ProcessStartInfo
        {
            FileName = ytDlp,
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };

        psi.ArgumentList.Add("--newline");
        psi.ArgumentList.Add("--no-update");
        psi.ArgumentList.Add("--no-playlist");
        if (useAndroidVr)
        {
            psi.ArgumentList.Add("--extractor-args");
            psi.ArgumentList.Add("youtube:player_client=android_vr,ios,web");
        }

        if (DependencyManager.ResolveFFmpegLocation() is { } ffmpegLoc)
        {
            psi.ArgumentList.Add("-x");
            psi.ArgumentList.Add("--audio-format");
            psi.ArgumentList.Add("m4a");
            psi.ArgumentList.Add("--audio-quality");
            psi.ArgumentList.Add("0");
            psi.ArgumentList.Add("--embed-thumbnail");
            psi.ArgumentList.Add("--embed-metadata");
            psi.ArgumentList.Add("--ffmpeg-location");
            psi.ArgumentList.Add(ffmpegLoc);
        }
        else
        {
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add("bestaudio[ext=m4a]/140/bestaudio[ext=mp4]/bestaudio[ext=opus]/bestaudio/best");
        }

        psi.ArgumentList.Add("-o");
        psi.ArgumentList.Add(outputTemplate);
        psi.ArgumentList.Add(targetQuery);

        using var process = new Process { StartInfo = psi, EnableRaisingEvents = true };
        var outputLines = new List<string>();

        process.OutputDataReceived += (_, e) =>
        {
            if (string.IsNullOrEmpty(e.Data)) return;
            lock (outputLines) outputLines.Add(e.Data);
            if (YtDlpOutputParser.ParseProgress(e.Data) is { } parsed)
                HandleStreamingProgress(task.Id, videoId, task.Title, 0.05 + parsed.Percent * 0.85, parsed.Eta, parsed.Speed);
        };
        process.ErrorDataReceived += (_, e) =>
        {
            if (!string.IsNullOrEmpty(e.Data))
                lock (outputLines) outputLines.Add(e.Data);
        };

        lock (_queueLock)
            _activeProcess = process;

        process.Start();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        await process.WaitForExitAsync(task.Cts.Token);

        lock (_queueLock)
        {
            if (_activeProcess == process)
                _activeProcess = null;
        }

        string? msg = null;
        if (process.ExitCode != 0)
            lock (outputLines) msg = YtDlpOutputParser.ExtractErrorMessage(outputLines);
        return (process.ExitCode, msg);
    }

    private async Task FinalizeSuccessfulJobAsync(
        QueueTask task,
        string jobDir,
        string cleanA,
        string cleanT,
        string? videoId,
        string safeFilename)
    {
        HandleStreamingProgress(task.Id, videoId, cleanT, 0.96, "", "Finalizing...");
        string musicDir = LocalLibraryManager.Shared.MusicFolderPath;

        string? validatedPath = ValidateJobAudioFile(jobDir);
        if (validatedPath is null)
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, "Downloaded file corrupted or invalid");
            return;
        }

        string tempArtwork = Path.Combine(jobDir, $"{safeFilename}.jpg");
        string artUrlStr = !string.IsNullOrEmpty(task.ArtworkUrl)
            ? task.ArtworkUrl
            : (!string.IsNullOrEmpty(videoId) ? $"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg" : "");

        if (!string.IsNullOrEmpty(artUrlStr) && artUrlStr.StartsWith("http", StringComparison.OrdinalIgnoreCase))
        {
            try
            {
                byte[] img = await _http.GetByteArrayAsync(artUrlStr, task.Cts.Token);
                if (img.Length > 0)
                    await File.WriteAllBytesAsync(tempArtwork, img, task.Cts.Token);
            }
            catch { }
        }

        string ext = Path.GetExtension(validatedPath);
        string finalAudio = Path.Combine(musicDir, $"{safeFilename}{ext}");
        string finalArtwork = Path.Combine(musicDir, $"{safeFilename}.jpg");
        string finalLrc = Path.Combine(musicDir, $"{safeFilename}.lrc");

        try
        {
            Directory.CreateDirectory(musicDir);
            File.Move(validatedPath, finalAudio, overwrite: true);
            if (File.Exists(tempArtwork))
                File.Move(tempArtwork, finalArtwork, overwrite: true);
        }
        catch
        {
            CleanupJobDir(jobDir);
            FinishTask(task, false, "Failed to save audio file");
            return;
        }

        CleanupJobDir(jobDir);

        if (!string.IsNullOrEmpty(cleanT) && SyncedLrcFetcherAsync is not null)
        {
            _ = Task.Run(async () =>
            {
                try
                {
                    string? lrc = await SyncedLrcFetcherAsync(cleanA, cleanT, videoId);
                    if (!string.IsNullOrEmpty(lrc))
                        await File.WriteAllTextAsync(finalLrc, lrc, Encoding.UTF8);
                }
                catch { }
            });
        }

        LocalLibraryManager.Shared.ScanLibrary(_ =>
        {
            if (!string.IsNullOrEmpty(videoId))
                LocalLibraryManager.Shared.AssignYtVideoId(videoId, finalAudio);
            FinishTask(task, true, $"✓ Downloaded {cleanT}", "Saved to Music\\Mooziac");
        });
    }

    private void FinishTask(QueueTask task, bool success, string message, string? resultDetail = null)
    {
        string? videoId = YouTubeUrlExtractor.ExtractVideoId(task.UrlOrVideoId);

        // §E.1 Idempotency guard: only the first finalization for the active task wins.
        lock (_queueLock)
        {
            if (_activeTask?.Id != task.Id) return;
            _activeTask = null;
            _activeProcess = null;
        }

        BroadcastProgress(task.Id, videoId, task.Title, success ? 1.0 : 0.0, "", "", success ? DownloadStateKind.Completed : DownloadStateKind.Failed, message);
        task.Completion?.Invoke(success, resultDetail ?? message);

        bool queueEmpty;
        lock (_queueLock) queueEmpty = _tasksQueue.Count == 0;
        if (queueEmpty)
        {
            IsDownloading = false;
            DownloadStatusChanged?.Invoke(false, "");
        }

        BroadcastQueueStatus();
        ProcessNextQueueTask();
    }

    private void HandleStreamingProgress(string taskId, string? videoId, string title, double progress, string eta, string speed)
    {
        double clamped = Math.Clamp(progress, 0.0, 0.99);
        lock (_queueLock)
        {
            if (_activeTask?.Id != taskId) return;
            _activeTask.Progress = clamped;
            _activeTask.Eta = eta;
            _activeTask.Speed = speed;
            _activeTask.State = DownloadStateKind.Downloading;
        }

        CurrentProgress = clamped;
        CurrentEta = eta;
        CurrentSpeed = speed;
        if (Math.Abs(clamped - _lastBroadcastProgress) >= 0.02 || clamped >= 0.95)
        {
            _lastBroadcastProgress = clamped;
            BroadcastProgress(taskId, videoId, title, clamped, eta, speed, DownloadStateKind.Downloading);
            BroadcastQueueStatus();
        }
    }

    private void BroadcastProgress(string id, string? videoId, string title, double progress, string eta, string speed, DownloadStateKind state, string? error = null)
    {
        ProgressUpdated?.Invoke(new DownloadProgressInfo(id, videoId, title, "", progress, eta, speed, state, error));
    }

    private void BroadcastQueueStatus() => QueueChanged?.Invoke();

    private void PersistQueue()
    {
        List<QueueTask> snapshot;
        lock (_queueLock)
        {
            snapshot = [.. _tasksQueue];
            if (_activeTask is not null) snapshot.Add(_activeTask);
        }

        var jobs = new List<PersistedDownloadJob>();
        foreach (var t in snapshot)
        {
            string? vid = YouTubeUrlExtractor.ExtractVideoId(t.UrlOrVideoId);
            if (string.IsNullOrEmpty(vid)) continue;
            jobs.Add(new PersistedDownloadJob(t.Id, vid, t.Title, t.Artist, t.ArtworkUrl, DateTimeOffset.UtcNow));
        }

        if (jobs.Count == 0) DownloadQueuePersistence.Clear();
        else DownloadQueuePersistence.Save(jobs);
    }

    private bool IsCancelled(QueueTask task)
    {
        lock (_queueLock)
            return task.Cts.IsCancellationRequested || _cancelledIds.Contains(task.Id) || _activeTask?.Id != task.Id;
    }

    private static async Task<bool> RemuxWithFfmpegAsync(string ffmpegPath, string src, string dst, CancellationToken ct)
    {
        try
        {
            var psi = new ProcessStartInfo
            {
                FileName = ffmpegPath,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            psi.ArgumentList.Add("-y");
            psi.ArgumentList.Add("-i");
            psi.ArgumentList.Add(src);
            psi.ArgumentList.Add("-vn");
            psi.ArgumentList.Add("-c:a");
            psi.ArgumentList.Add("aac");
            psi.ArgumentList.Add("-b:a");
            psi.ArgumentList.Add("256k");
            psi.ArgumentList.Add(dst);

            using var proc = Process.Start(psi);
            if (proc is null) return false;
            await proc.WaitForExitAsync(ct);
            return proc.ExitCode == 0 && File.Exists(dst);
        }
        catch
        {
            return false;
        }
    }

    private static string? ValidateJobAudioFile(string jobDir)
    {
        if (!Directory.Exists(jobDir)) return null;
        foreach (string file in Directory.GetFiles(jobDir))
        {
            if (!AudioDropValidatorCore.IsSupportedAudioFile(file)) continue;
            try
            {
                var fi = new FileInfo(file);
                if (!fi.Exists || fi.Length <= 10240) continue;
                using var tagFile = TagLib.File.Create(file);
                if (tagFile.Properties.Duration.TotalSeconds > 1.0)
                    return file;
            }
            catch { }
        }
        return null;
    }

    private void CleanupJobDir(string jobDir)
    {
        if (string.Equals(_activeJobDir, jobDir, StringComparison.OrdinalIgnoreCase))
            _activeJobDir = null;
        try
        {
            if (Directory.Exists(jobDir))
                Directory.Delete(jobDir, recursive: true);
        }
        catch { }
    }

    private static void KillProcessSafely(Process? proc)
    {
        if (proc is null) return;
        try
        {
            if (!proc.HasExited)
                proc.Kill(entireProcessTree: true);
        }
        catch { }
    }
}
