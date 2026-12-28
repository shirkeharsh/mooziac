using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Persistent LRU disk audio cache mirroring macOS StreamAudioCache.swift.
/// Stores audio atomically (.part -> final) with adjustable size limit and quality-upgrade replacement.
/// </summary>
public sealed class StreamAudioCache
{
    public static StreamAudioCache Shared { get; } = new();
    public static readonly int[] LimitOptionsMiB = [128, 256, 512, 1024, 2048];

    public sealed class Entry
    {
        public string VideoId { get; set; } = "";
        public string FileName { get; set; } = "";
        public long SizeBytes { get; set; }
        public double LastTouch { get; set; }
        public StreamProviderKind Provider { get; set; }
        public string Detail { get; set; } = "";
        public string MimeType { get; set; } = "audio/mp4";
        public int BitrateKbps { get; set; }
        public int SampleRateHz { get; set; }
        public int BitDepth { get; set; }
        public double DurationSec { get; set; }
        public string Title { get; set; } = "";
        public string Artist { get; set; } = "";
        public string ArtworkUrl { get; set; } = "";
        public double QualityScore { get; set; }
        public string AddonId { get; set; } = "";
    }

    private readonly object _lock = new();
    private readonly string _cacheDir;
    private readonly string _indexPath;
    private readonly Dictionary<string, Entry> _entries = new(StringComparer.Ordinal);
    private readonly HashSet<string> _inFlight = new(StringComparer.Ordinal);
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(120) };
    private int _limitMiB = 512;

    private static readonly Regex SafeIdRegex = new("[^A-Za-z0-9_-]", RegexOptions.Compiled);

    public int LimitMiB
    {
        get { lock (_lock) return _limitMiB; }
        set
        {
            int clamped = LimitOptionsMiB.Contains(value) ? value : 512;
            lock (_lock)
            {
                _limitMiB = clamped;
                TrimLocked(0);
                SaveIndexLocked();
            }
        }
    }

    public long TotalSizeBytes
    {
        get { lock (_lock) return _entries.Values.Sum(e => e.SizeBytes); }
    }

    public int TrackCount
    {
        get { lock (_lock) return _entries.Count; }
    }

    public string FormattedSummary
    {
        get
        {
            double mb = TotalSizeBytes / (1024.0 * 1024.0);
            int count = TrackCount;
            return $"{mb:0.0} MB / {LimitMiB} MB · {count} song{(count == 1 ? "" : "s")}";
        }
    }

    public StreamAudioCache(string? customCacheDir = null)
    {
        string baseDir = customCacheDir ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Mooziac",
            "media_cache");
        _cacheDir = baseDir;
        _indexPath = Path.Combine(_cacheDir, "index.json");
        Directory.CreateDirectory(_cacheDir);
        LoadIndex();
    }

    public ResolvedStream? GetCachedStream(string videoId)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return null;
        lock (_lock)
        {
            if (!_entries.TryGetValue(videoId, out var entry)) return null;
            string fullPath = Path.Combine(_cacheDir, entry.FileName);
            if (!File.Exists(fullPath))
            {
                _entries.Remove(videoId);
                SaveIndexLocked();
                return null;
            }

            entry.LastTouch = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            SaveIndexLocked();

            return new ResolvedStream
            {
                Url = new Uri(fullPath),
                Provider = entry.Provider,
                Detail = entry.Detail.Contains("cached", StringComparison.OrdinalIgnoreCase)
                    ? entry.Detail
                    : $"{entry.Detail} · disk cache",
                MatchedId = entry.VideoId,
                MatchedTitle = entry.Title,
                MatchedArtist = entry.Artist,
                MatchedDurationSec = entry.DurationSec,
                MimeType = entry.MimeType,
                BitrateKbps = entry.BitrateKbps,
                SampleRateHz = entry.SampleRateHz,
                BitDepth = entry.BitDepth,
                AddonId = entry.AddonId,
                ResolvedAt = DateTimeOffset.UtcNow,
                ExpiresAt = DateTimeOffset.UtcNow.AddDays(365),
                ProbeStatus = 200,
                ArtworkUrl = entry.ArtworkUrl,
                TotalBytes = entry.SizeBytes,
                ActualKbps = entry.DurationSec > 1
                    ? (entry.SizeBytes * 8.0 / (entry.DurationSec * 1000.0))
                    : entry.BitrateKbps
            };
        }
    }

    public double? GetCachedQualityScore(string videoId)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return null;
        lock (_lock)
            return _entries.TryGetValue(videoId, out var entry) ? entry.QualityScore : null;
    }

    public void CacheInBackground(ResolvedStream stream, StreamQuery query)
    {
        string vid = !string.IsNullOrWhiteSpace(query.VideoId) ? query.VideoId : stream.MatchedId;
        if (string.IsNullOrWhiteSpace(vid) || stream.Url.IsFile || stream.Provider == StreamProviderKind.WebView)
            return;

        lock (_lock)
        {
            if (_inFlight.Contains(vid)) return;
            if (_entries.TryGetValue(vid, out var existing) && existing.QualityScore >= stream.QualityScore)
            {
                if (File.Exists(Path.Combine(_cacheDir, existing.FileName)))
                    return;
            }
            _inFlight.Add(vid);
        }

        _ = Task.Run(async () =>
        {
            string ext = FileExtensionFor(stream.MimeType);
            string safeVid = SafeIdRegex.Replace(vid, "_");
            string fileName = $"{safeVid}_{stream.Provider.Badge().ToLowerInvariant()}.{ext}";
            string finalPath = Path.Combine(_cacheDir, fileName);
            string partPath = finalPath + ".part";

            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, stream.Url);
                foreach (var (k, v) in stream.Headers)
                    req.Headers.TryAddWithoutValidation(k, v);

                using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
                if (!resp.IsSuccessStatusCode) return;

                if (File.Exists(partPath)) File.Delete(partPath);
                long size = 0;
                await using (var remote = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                await using (var local = File.Create(partPath))
                {
                    await remote.CopyToAsync(local).ConfigureAwait(false);
                    size = local.Length;
                }

                // Ignore tiny error payloads or >180 MB single tracks.
                if (size <= 64 * 1024 || size >= 180L * 1024 * 1024)
                {
                    if (File.Exists(partPath)) File.Delete(partPath);
                    return;
                }

                File.Move(partPath, finalPath, overwrite: true);

                var entry = new Entry
                {
                    VideoId = vid,
                    FileName = fileName,
                    SizeBytes = size,
                    LastTouch = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                    Provider = stream.Provider,
                    Detail = stream.Detail.Replace(" · disk cache", "", StringComparison.OrdinalIgnoreCase),
                    MimeType = stream.MimeType,
                    BitrateKbps = stream.BitrateKbps,
                    SampleRateHz = stream.SampleRateHz,
                    BitDepth = stream.BitDepth,
                    DurationSec = stream.MatchedDurationSec > 1 ? stream.MatchedDurationSec : query.DurationSec,
                    Title = !string.IsNullOrWhiteSpace(stream.MatchedTitle) ? stream.MatchedTitle : query.Title,
                    Artist = !string.IsNullOrWhiteSpace(stream.MatchedArtist) ? stream.MatchedArtist : query.Artist,
                    ArtworkUrl = stream.ArtworkUrl,
                    QualityScore = stream.QualityScore,
                    AddonId = stream.AddonId
                };

                lock (_lock)
                {
                    if (_entries.TryGetValue(vid, out var old) && old.FileName != fileName)
                        TryDelete(Path.Combine(_cacheDir, old.FileName));
                    _entries[vid] = entry;
                    TrimLocked(0);
                    SaveIndexLocked();
                }

                BridgeIssueLogger.Shared.Info("DISK_CACHE", $"Saved vid='{vid}' {stream.Provider.Badge()} ({stream.QualitySummary}) total={FormattedSummary}");
            }
            catch
            {
                TryDelete(partPath);
            }
            finally
            {
                lock (_lock) _inFlight.Remove(vid);
            }
        });
    }

    public void Remove(string videoId)
    {
        lock (_lock)
        {
            if (!_entries.Remove(videoId, out var old)) return;
            TryDelete(Path.Combine(_cacheDir, old.FileName));
            SaveIndexLocked();
        }
    }

    public void Clear()
    {
        lock (_lock)
        {
            foreach (var e in _entries.Values)
                TryDelete(Path.Combine(_cacheDir, e.FileName));
            _entries.Clear();
            SaveIndexLocked();
        }

        try
        {
            foreach (string file in Directory.EnumerateFiles(_cacheDir))
            {
                if (!Path.GetFileName(file).Equals("index.json", StringComparison.OrdinalIgnoreCase))
                    TryDelete(file);
            }
        }
        catch { }

        BridgeIssueLogger.Shared.Info("DISK_CACHE", "Cleared stream audio cache");
    }

    private void TrimLocked(long incomingBytes)
    {
        long limitBytes = (long)_limitMiB * 1024 * 1024;
        long current = _entries.Values.Sum(e => e.SizeBytes);
        if (current + incomingBytes <= limitBytes) return;

        foreach (var oldest in _entries.Values.OrderBy(e => e.LastTouch).ToList())
        {
            if (current + incomingBytes <= limitBytes) break;
            TryDelete(Path.Combine(_cacheDir, oldest.FileName));
            _entries.Remove(oldest.VideoId);
            current -= oldest.SizeBytes;
        }
    }

    private void LoadIndex()
    {
        lock (_lock)
        {
            if (!File.Exists(_indexPath)) return;
            try
            {
                string json = File.ReadAllText(_indexPath);
                var list = JsonSerializer.Deserialize<List<Entry>>(json);
                if (list is null) return;
                foreach (var e in list)
                {
                    if (!string.IsNullOrWhiteSpace(e.VideoId) && File.Exists(Path.Combine(_cacheDir, e.FileName)))
                        _entries[e.VideoId] = e;
                }
            }
            catch { }
        }
    }

    private void SaveIndexLocked()
    {
        try
        {
            string tmp = _indexPath + ".tmp";
            string json = JsonSerializer.Serialize(_entries.Values.ToList());
            File.WriteAllText(tmp, json);
            File.Move(tmp, _indexPath, overwrite: true);
        }
        catch { }
    }

    private static string FileExtensionFor(string mimeType)
    {
        string m = mimeType.ToLowerInvariant();
        if (m.Contains("flac")) return "flac";
        if (m.Contains("webm") || m.Contains("opus")) return "webm";
        if (m.Contains("mp3") || m.Contains("mpeg")) return "mp3";
        if (m.Contains("wav")) return "wav";
        return "m4a";
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }
}
