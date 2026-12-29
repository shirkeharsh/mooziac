using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services;

/// <summary>
/// Thread-safe local music scanner, TagLib metadata extractor, SQLite cache reconciler, and searcher.
/// Mirrors macOS LocalLibraryManager.swift.
/// </summary>
public sealed class LocalLibraryManager
{
    private static readonly Lazy<LocalLibraryManager> LazyInstance = new(() => new LocalLibraryManager());
    public static LocalLibraryManager Shared => LazyInstance.Value;

    public static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mp3", ".m4a", ".aac", ".wav", ".flac", ".aiff", ".aif", ".ogg", ".opus"
    };

    private static readonly string[] SidecarImageExtensions = [".jpg", ".png", ".jpeg", ".webp"];

    private readonly LocalDatabaseManager _db;
    private readonly SettingsService _settings;
    private readonly object _stateLock = new();
    private readonly object _scanLock = new();

    private List<LocalTrack> _allTracks = [];
    private bool _isScanning;
    private bool _hasPendingScan;
    private readonly List<Action<IReadOnlyList<LocalTrack>>> _activeCompletions = [];
    private readonly List<Action<IReadOnlyList<LocalTrack>>> _pendingCompletions = [];
    private ulong _scanGeneration;
    private ulong _committedGeneration;

    public event Action<IReadOnlyList<LocalTrack>>? LibraryUpdated;

    public LocalLibraryManager(LocalDatabaseManager? db = null, SettingsService? settings = null, bool scanOnInit = true)
    {
        _db = db ?? LocalDatabaseManager.Shared;
        _settings = settings ?? SettingsService.Shared;
        EnsureDirectoriesExist();
        if (scanOnInit)
        {
            ScanLibrary();
        }
    }

    public IReadOnlyList<LocalTrack> AllTracks
    {
        get
        {
            lock (_stateLock) return _allTracks.ToArray();
        }
    }

    public bool IsScanning
    {
        get
        {
            lock (_scanLock) return _isScanning;
        }
    }

    public string DefaultMusicFolderPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "Mooziac");

    public string MusicFolderPath
    {
        get
        {
            string? custom = _settings.Read(d => d.DownloadsFolder);
            string target = !string.IsNullOrWhiteSpace(custom) ? custom : DefaultMusicFolderPath;
            Directory.CreateDirectory(target);
            return target;
        }
    }

    public string AppSupportOfflinePath
    {
        get
        {
            string target = Path.Combine(SettingsService.DefaultDataDirectory, "Offline");
            Directory.CreateDirectory(target);
            return target;
        }
    }

    public void EnsureDirectoriesExist()
    {
        _ = MusicFolderPath;
        _ = AppSupportOfflinePath;
    }

    public void SetMusicFolder(string folderPath)
    {
        Directory.CreateDirectory(folderPath);
        _settings.Update(d => d.DownloadsFolder = folderPath, "downloadsFolder");
        ScanLibrary();
    }

    public void ResetMusicFolderToDefault()
    {
        _settings.Update(d => d.DownloadsFolder = null, "downloadsFolder");
        ScanLibrary();
    }

    public bool IsLiked(string trackIdOrPath) => _db.IsLiked(trackIdOrPath);

    public void ToggleLike(string trackIdOrPath)
    {
        bool next = !_db.IsLiked(trackIdOrPath);
        _db.SetLiked(trackIdOrPath, next);
        lock (_stateLock)
        {
            foreach (var t in _allTracks)
            {
                if (t.Id == trackIdOrPath || t.FilePath == trackIdOrPath || t.YtVideoId == trackIdOrPath)
                    t.IsLiked = next;
            }
        }
        LibraryUpdated?.Invoke(AllTracks);
    }

    public void ScanLibrary(Action<IReadOnlyList<LocalTrack>>? completion = null)
    {
        ulong currentGen;
        lock (_scanLock)
        {
            if (completion is not null)
            {
                if (_isScanning) _pendingCompletions.Add(completion);
                else _activeCompletions.Add(completion);
            }

            if (_isScanning)
            {
                _hasPendingScan = true;
                return;
            }

            _isScanning = true;
            _scanGeneration++;
            currentGen = _scanGeneration;
        }

        _ = Task.Run(() => PerformScanLoop(currentGen));
    }

    public IReadOnlyList<LocalTrack> ScanLibrarySynchronous()
    {
        var tracks = EnumerateFilesystemTracks();
        lock (_stateLock)
        {
            _allTracks = tracks;
        }
        LibraryUpdated?.Invoke(tracks);
        return tracks;
    }

    private void PerformScanLoop(ulong generation)
    {
        while (true)
        {
            var foundTracks = EnumerateFilesystemTracks();
            List<Action<IReadOnlyList<LocalTrack>>> callbacks;
            bool runNext = false;
            ulong nextGen = 0;

            lock (_scanLock)
            {
                if (generation >= _committedGeneration)
                {
                    _committedGeneration = generation;
                    lock (_stateLock) _allTracks = foundTracks;
                }

                callbacks = [.. _activeCompletions];
                _activeCompletions.Clear();

                if (_hasPendingScan)
                {
                    _hasPendingScan = false;
                    _activeCompletions.AddRange(_pendingCompletions);
                    _pendingCompletions.Clear();
                    _scanGeneration++;
                    nextGen = _scanGeneration;
                    runNext = true;
                }
                else
                {
                    _isScanning = false;
                }
            }

            LibraryUpdated?.Invoke(foundTracks);
            foreach (var cb in callbacks) cb(foundTracks);

            if (!runNext) break;
            generation = nextGen;
        }
    }

    private List<LocalTrack> EnumerateFilesystemTracks()
    {
        var cachedRecords = _db.FetchAllRecords();
        var foundTracks = new List<LocalTrack>();
        var foundPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var toUpsert = new List<CachedTrackRecord>();

        foreach (string root in new[] { MusicFolderPath, AppSupportOfflinePath })
        {
            if (!Directory.Exists(root)) continue;

            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(root, "*.*", SearchOption.AllDirectories);
            }
            catch
            {
                continue;
            }

            foreach (string filePath in files)
            {
                string ext = Path.GetExtension(filePath);
                if (!SupportedExtensions.Contains(ext)) continue;
                if (filePath.Contains($"{Path.DirectorySeparatorChar}.downloading{Path.DirectorySeparatorChar}", StringComparison.OrdinalIgnoreCase) ||
                    filePath.Contains("/.downloading/", StringComparison.OrdinalIgnoreCase))
                    continue;
                if (!foundPaths.Add(filePath)) continue;

                FileInfo fi;
                try
                {
                    fi = new FileInfo(filePath);
                    if (!fi.Exists) continue;
                }
                catch
                {
                    continue;
                }

                double fileMod = new DateTimeOffset(fi.LastWriteTimeUtc).ToUnixTimeMilliseconds() / 1000.0;
                long fileSize = fi.Length;

                LocalTrack baseTrack;
                if (cachedRecords.TryGetValue(filePath, out var cached) &&
                    Math.Abs(cached.DateModified - fileMod) < 0.001 &&
                    cached.FileSize == fileSize)
                {
                    baseTrack = cached.ToLocalTrack();
                }
                else
                {
                    bool isLiked = cached?.IsLiked ?? _db.IsLiked(filePath);
                    string? ytVid = cached?.YtVideoId;
                    var track = ExtractMetadata(filePath, isLiked, ytVid, fi);
                    baseTrack = track;
                    toUpsert.Add(new CachedTrackRecord(
                        Id: track.Id,
                        FilePath: track.FilePath,
                        Title: track.Title,
                        Artist: track.Artist,
                        Album: track.Album,
                        Duration: track.Duration,
                        DateAdded: track.DateAdded.ToUnixTimeSeconds(),
                        DateModified: fileMod,
                        FileSize: fileSize,
                        IsLiked: track.IsLiked,
                        LrcPath: track.LrcPath,
                        YtVideoId: track.YtVideoId));
                }

                baseTrack.FolderPath = GetRelativeFolderPath(filePath, root);
                var cueTracks = ExpandCueTracks(baseTrack);
                if (cueTracks.Count > 0)
                    foundTracks.AddRange(cueTracks);
                else
                    foundTracks.Add(baseTrack);
            }
        }

        var stalePaths = cachedRecords.Keys.Where(p => !foundPaths.Contains(p)).ToList();
        if (stalePaths.Count > 0) _db.DeleteTracks(stalePaths);
        if (toUpsert.Count > 0) _db.UpsertTracks(toUpsert);

        var seenSignatures = new HashSet<string>(StringComparer.Ordinal);
        var deduplicated = new List<LocalTrack>();
        foreach (var track in foundTracks)
        {
            string sig = track.CueEndTime > 0 || track.CueStartTime > 0
                ? $"{track.Id}|{track.CueStartTime}"
                : $"{track.CleanTitle.ToLowerInvariant()}|{track.CleanArtist.ToLowerInvariant()}";
            if (seenSignatures.Add(sig))
            {
                deduplicated.Add(track);
            }
        }

        deduplicated.Sort((a, b) => b.DateAdded.CompareTo(a.DateAdded));
        return deduplicated;
    }

    private static string GetRelativeFolderPath(string filePath, string root)
    {
        try
        {
            string? dir = Path.GetDirectoryName(filePath);
            if (string.IsNullOrEmpty(dir)) return string.Empty;
            string rel = Path.GetRelativePath(root, dir);
            return rel == "." ? string.Empty : rel.Replace('\\', '/').Trim('/');
        }
        catch
        {
            return string.Empty;
        }
    }

    private static List<LocalTrack> ExpandCueTracks(LocalTrack baseTrack)
    {
        try
        {
            string? dir = Path.GetDirectoryName(baseTrack.FilePath);
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return [];

            string fileName = Path.GetFileName(baseTrack.FilePath);
            string stem = Path.GetFileNameWithoutExtension(baseTrack.FilePath);
            var candidates = new List<string>
            {
                Path.Combine(dir, stem + ".cue"),
                Path.Combine(dir, fileName + ".cue")
            };
            candidates.AddRange(Directory.EnumerateFiles(dir, "*.cue"));

            string? cuePath = candidates.FirstOrDefault(File.Exists);
            if (cuePath is null) return [];

            var sheet = CueSheetParser.ParseFile(cuePath, baseTrack.Duration);
            var matched = sheet.Tracks.Where(ct =>
                string.IsNullOrWhiteSpace(ct.FileName) ||
                string.Equals(Path.GetFileName(ct.FileName.Replace('\\', '/')), fileName, StringComparison.OrdinalIgnoreCase)).ToList();

            if (matched.Count <= 1) return [];

            return matched.Select(ct =>
            {
                double segDur = ct.EndTime > ct.StartTime
                    ? ct.EndTime - ct.StartTime
                    : Math.Max(0.0, baseTrack.Duration - ct.StartTime);
                return new LocalTrack(
                    id: $"{baseTrack.Id}#cue{ct.Number}",
                    title: ct.Title,
                    artist: string.IsNullOrWhiteSpace(ct.Performer) ? baseTrack.Artist : ct.Performer,
                    filePath: baseTrack.FilePath,
                    album: string.IsNullOrWhiteSpace(sheet.AlbumTitle) ? baseTrack.Album : sheet.AlbumTitle,
                    duration: segDur,
                    artworkPath: baseTrack.ArtworkPath,
                    lrcPath: baseTrack.LrcPath,
                    isLiked: baseTrack.IsLiked,
                    dateAdded: baseTrack.DateAdded,
                    ytVideoId: baseTrack.YtVideoId,
                    folderPath: baseTrack.FolderPath,
                    cueStartTime: ct.StartTime,
                    cueEndTime: ct.EndTime);
            }).ToList();
        }
        catch
        {
            return [];
        }
    }

    public static LocalTrack ExtractMetadata(string filePath, bool isLiked = false, string? ytVideoId = null, FileInfo? fi = null)
    {
        string title = string.Empty;
        string artist = string.Empty;
        string album = string.Empty;
        double duration = 0.0;

        try
        {
            using var tagFile = TagLib.File.Create(filePath);
            title = tagFile.Tag.Title?.Trim() ?? string.Empty;
            artist = tagFile.Tag.FirstPerformer?.Trim()
                ?? tagFile.Tag.FirstAlbumArtist?.Trim()
                ?? string.Empty;
            album = tagFile.Tag.Album?.Trim() ?? string.Empty;
            double secs = tagFile.Properties?.Duration.TotalSeconds ?? 0.0;
            if (!double.IsNaN(secs) && !double.IsInfinity(secs) && secs > 0)
            {
                duration = secs;
            }
        }
        catch
        {
            // Fall back to filename parsing
        }

        if (string.IsNullOrEmpty(title))
        {
            string fileName = Path.GetFileNameWithoutExtension(filePath);
            int sep = fileName.IndexOf(" - ", StringComparison.Ordinal);
            if (sep > 0)
            {
                if (string.IsNullOrEmpty(artist))
                    artist = fileName[..sep].Trim();
                title = fileName[(sep + 3)..].Trim();
            }
            else
            {
                title = fileName;
            }
        }

        if (string.IsNullOrEmpty(artist)) artist = "Local Audio";

        string? lrcPath = Path.ChangeExtension(filePath, ".lrc");
        if (!File.Exists(lrcPath)) lrcPath = null;

        string? artPath = null;
        foreach (string imgExt in SidecarImageExtensions)
        {
            string candidate = Path.ChangeExtension(filePath, imgExt);
            if (File.Exists(candidate))
            {
                artPath = candidate;
                break;
            }
        }

        DateTimeOffset dateAdded = fi is not null
            ? new DateTimeOffset(fi.LastWriteTimeUtc)
            : DateTimeOffset.UtcNow;

        return new LocalTrack(
            id: filePath,
            title: title,
            artist: artist,
            filePath: filePath,
            album: album,
            duration: duration,
            artworkPath: artPath,
            lrcPath: lrcPath,
            isLiked: isLiked,
            dateAdded: dateAdded,
            ytVideoId: ytVideoId);
    }

    public void AssignYtVideoId(string videoId, string filePath)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        _db.SetYTVideoId(videoId, filePath);
        lock (_stateLock)
        {
            foreach (var t in _allTracks)
            {
                if (string.Equals(t.FilePath, filePath, StringComparison.OrdinalIgnoreCase) || t.Id == filePath)
                {
                    t.YtVideoId = videoId;
                }
            }
        }
        LibraryUpdated?.Invoke(AllTracks);
    }

    public IReadOnlyList<LocalTrack> Search(string query)
    {
        var snapshot = AllTracks;
        string trimmed = query.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(trimmed)) return snapshot;

        return snapshot.Where(t =>
            t.Title.Contains(trimmed, StringComparison.OrdinalIgnoreCase) ||
            t.Artist.Contains(trimmed, StringComparison.OrdinalIgnoreCase) ||
            t.Album.Contains(trimmed, StringComparison.OrdinalIgnoreCase)).ToArray();
    }

    public LocalTrack? FindBestLocalTrack(string query)
    {
        string q = query.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(q)) return null;
        var words = q.Split(' ', StringSplitOptions.RemoveEmptyEntries);

        LocalTrack? best = null;
        int bestScore = 0;

        foreach (var t in AllTracks)
        {
            string title = t.Title.ToLowerInvariant();
            string artist = t.Artist.ToLowerInvariant();
            string album = t.Album.ToLowerInvariant();

            int score = 0;
            if (title == q) score += 1000;
            else if (title.StartsWith(q, StringComparison.Ordinal)) score += 500;
            else if (title.Contains(q, StringComparison.Ordinal)) score += 300;

            if ($"{artist} {title}".Contains(q, StringComparison.Ordinal) ||
                $"{title} {artist}".Contains(q, StringComparison.Ordinal))
                score += 400;

            foreach (string w in words)
            {
                if (title.Contains(w, StringComparison.Ordinal)) score += 50;
                if (artist.Contains(w, StringComparison.Ordinal)) score += 30;
                if (album.Contains(w, StringComparison.Ordinal)) score += 10;
            }

            if (score > bestScore)
            {
                bestScore = score;
                best = t;
            }
        }

        return bestScore > 0 ? best : null;
    }

    public sealed record LocalImportResult(int ImportedFiles, List<(string PlaylistId, string Name, int TrackCount)> CreatedPlaylists);

    /// <summary>
    /// Copies supported audio files (.mp3, .m4a, .aac, .wav, .flac, .aiff, .aif, .ogg, .opus + .lrc)
    /// into MusicFolderPath, and converts any selected folder into a local playlist (mirrors macOS LocalLibraryManager).
    /// </summary>
    public Task<LocalImportResult> ImportLocalItemsAsync(IReadOnlyList<string> sourcePaths) => Task.Run(() =>
    {
        int importedFiles = 0;
        var createdPlaylists = new List<(string PlaylistId, string Name, int TrackCount)>();
        string destRoot = MusicFolderPath;
        Directory.CreateDirectory(destRoot);

        foreach (string rawPath in sourcePaths)
        {
            if (string.IsNullOrWhiteSpace(rawPath)) continue;
            if (Directory.Exists(rawPath))
            {
                string folderName = new DirectoryInfo(rawPath).Name;
                if (string.IsNullOrWhiteSpace(folderName)) folderName = "Imported Folder";
                var audioFiles = new List<string>();
                try
                {
                    audioFiles = Directory.EnumerateFiles(rawPath, "*.*", SearchOption.AllDirectories)
                        .Where(p => SupportedExtensions.Contains(Path.GetExtension(p)))
                        .OrderBy(p => p, StringComparer.OrdinalIgnoreCase)
                        .ToList();
                }
                catch { }
                if (audioFiles.Count == 0) continue;

                string? plId = PlaylistManager.Shared.CreatePlaylist(folderName);
                int added = 0;
                foreach (string src in audioFiles)
                {
                    string target = CopyUniqueToLibrary(src, destRoot);
                    if (target.Length == 0) continue;
                    importedFiles++;
                    if (!string.IsNullOrEmpty(plId))
                    {
                        var meta = ExtractMetadata(target);
                        PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                            Id: Guid.NewGuid().ToString(),
                            PlaylistId: plId,
                            SortOrder: added,
                            RefType: "local",
                            RefId: target,
                            YtVideoId: null,
                            YtSetVideoId: null,
                            Title: meta.Title,
                            Artist: meta.Artist,
                            ArtworkUrl: meta.ArtworkPath ?? "",
                            Duration: StringHelpers.FormatTime(meta.Duration),
                            DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                        added++;
                    }
                }
                if (!string.IsNullOrEmpty(plId) && added > 0)
                    createdPlaylists.Add((plId, folderName, added));
            }
            else if (File.Exists(rawPath))
            {
                string ext = Path.GetExtension(rawPath);
                if (!SupportedExtensions.Contains(ext) && !ext.Equals(".lrc", StringComparison.OrdinalIgnoreCase))
                    continue;
                string target = CopyUniqueToLibrary(rawPath, destRoot);
                if (target.Length > 0 && !ext.Equals(".lrc", StringComparison.OrdinalIgnoreCase))
                {
                    importedFiles++;
                    // Copy matching sidecar .lrc if present beside source file
                    string sidecar = Path.ChangeExtension(rawPath, ".lrc");
                    if (File.Exists(sidecar))
                    {
                        try { File.Copy(sidecar, Path.ChangeExtension(target, ".lrc"), overwrite: false); } catch { }
                    }
                }
            }
        }

        if (importedFiles > 0)
            ScanLibrarySynchronous();

        return new LocalImportResult(importedFiles, createdPlaylists);
    });

    private static string CopyUniqueToLibrary(string srcPath, string destRoot)
    {
        try
        {
            string fileName = Path.GetFileName(srcPath);
            string dest = Path.Combine(destRoot, fileName);
            if (string.Equals(Path.GetFullPath(srcPath), Path.GetFullPath(dest), StringComparison.OrdinalIgnoreCase))
                return dest;
            if (File.Exists(dest))
            {
                string stem = Path.GetFileNameWithoutExtension(fileName);
                string ext = Path.GetExtension(fileName);
                int n = 2;
                while (File.Exists(dest))
                    dest = Path.Combine(destRoot, $"{stem} ({n++}){ext}");
            }
            File.Copy(srcPath, dest, overwrite: false);
            return dest;
        }
        catch
        {
            return string.Empty;
        }
    }
}
