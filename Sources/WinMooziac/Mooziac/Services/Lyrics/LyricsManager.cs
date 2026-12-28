using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Mooziac.Core.Services.Lyrics;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Support;

namespace Mooziac.Services.Lyrics;

/// <summary>
/// 5-tier synced lyrics engine:
/// 1. Official YTM synced lyrics
/// 2. Embedded USLT/SYLT tags & sidecar .lrc files
/// 3. LRCLIB exact match (/api/get)
/// 4. LRCLIB fuzzy search (/api/search with Jaccard >= 0.6 & ±12s duration gate)
/// 5. Plain lyrics fallback (LRCLIB plain -> lyrics.ovh)
/// Mirrors LyricsManager.swift.
/// </summary>
public sealed class LyricsManager
{
    private static readonly Lazy<LyricsManager> LazyInstance = new(() => new LyricsManager());
    public static LyricsManager Shared => LazyInstance.Value;

    private static readonly HashSet<string> PlaceholderArtists = new(StringComparer.OrdinalIgnoreCase)
    {
        "local audio", "unknown artist", "unknown", "various artists", "artist", "track artist"
    };

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(10) };
    private readonly Dictionary<string, (string? PlainText, List<LrcLine> Lines)> _cache = new();
    private readonly object _cacheLock = new();
    private CancellationTokenSource? _activeCts;

    public string CurrentTrackKey { get; private set; } = string.Empty;
    public IReadOnlyList<LrcLine> CurrentLrcLines { get; private set; } = [];
    public event Action<IReadOnlyList<LrcLine>>? LyricsUpdated;

    private LyricsManager() { }

    public void ClearSession()
    {
        CurrentTrackKey = string.Empty;
        CurrentLrcLines = [];
    }

    public async Task<string?> FetchRawSyncedLrcAsync(string artist, string title, string? videoId = null, double duration = 0.0, CancellationToken ct = default)
    {
        if (!string.IsNullOrEmpty(videoId))
        {
            var official = await YtmClient.Shared.FetchOfficialLyricsAsync(videoId, ct);
            if (official.Count > 0)
                return SyncedLyricsParser.SerializeToLrc(official, title, artist);
        }

        string cleanT = StringHelpers.CleanSongInfo(title);
        string cleanA = StringHelpers.CleanSongInfo(artist);
        if (string.IsNullOrEmpty(cleanT)) return null;

        var exact = await QueryLrcLibGetAsync(cleanT, cleanA, duration, ct);
        if (exact is not null && !string.IsNullOrEmpty(exact.Value.Synced))
            return exact.Value.Synced;

        var fuzzy = await QueryLrcLibSearchAsync(cleanT, cleanA, duration, ct);
        return fuzzy?.Synced;
    }

    public void FetchLyrics(
        string artist,
        string title,
        double duration = 0.0,
        string trackId = "",
        string? videoId = null,
        string? localFilePath = null,
        Action<string?, List<LrcLine>>? completion = null)
    {
        string cleanT = StringHelpers.CleanSongInfo(title);
        string cleanA = StringHelpers.CleanSongInfo(artist);
        string key = BuildTrackKey(trackId, cleanT, cleanA, duration);
        CurrentTrackKey = key;

        lock (_cacheLock)
        {
            if (_cache.TryGetValue(key, out var hit))
            {
                CurrentLrcLines = hit.Lines;
                LyricsUpdated?.Invoke(hit.Lines);
                completion?.Invoke(hit.PlainText, hit.Lines);
                return;
            }
        }

        _activeCts?.Cancel();
        var cts = new CancellationTokenSource();
        _activeCts = cts;

        _ = Task.Run(async () =>
        {
            try
            {
                // Tier 0.5: BetterLyrics Apple Music TTML word-level synced lyrics
                if (!string.IsNullOrEmpty(cleanT))
                {
                    try
                    {
                        var wordLines = await BetterLyricsProvider.FetchWordSyncedLyricsAsync(cleanT, cleanA, duration, cts.Token);
                        if (wordLines.Count > 0 && !cts.Token.IsCancellationRequested)
                        {
                            CommitResult(key, null, wordLines, completion);
                            return;
                        }
                    }
                    catch (OperationCanceledException) { throw; }
                    catch { /* Fall through cleanly to YTM / local / LRCLIB tiers */ }
                }

                // Tier 1: Official YTM timed lyrics
                if (!string.IsNullOrEmpty(videoId))
                {
                    try
                    {
                        var ytmLines = await YtmClient.Shared.FetchOfficialLyricsAsync(videoId, cts.Token);
                        if (ytmLines.Count > 0 && !cts.Token.IsCancellationRequested)
                        {
                            CommitResult(key, null, ytmLines, completion);
                            return;
                        }
                    }
                    catch (OperationCanceledException) { throw; }
                    catch { /* Fall through cleanly to local/LRCLIB/lyrics.ovh tiers */ }
                }

                // Tier 2: Embedded or sidecar .lrc
                if (!string.IsNullOrEmpty(localFilePath) && File.Exists(localFilePath))
                {
                    string? rawLrc = ReadLocalLrc(localFilePath);
                    if (!string.IsNullOrEmpty(rawLrc))
                    {
                        var parsed = SyncedLyricsParser.Parse(rawLrc);
                        if (parsed.Count > 0)
                        {
                            CommitResult(key, null, parsed, completion);
                            return;
                        }
                    }
                }

                if (string.IsNullOrEmpty(cleanT))
                {
                    CommitResult(key, null, [], completion);
                    return;
                }

                // Tier 3: LRCLIB /api/get
                try
                {
                    var lrcExact = await QueryLrcLibGetAsync(cleanT, cleanA, duration, cts.Token);
                    if (lrcExact is not null)
                    {
                        if (!string.IsNullOrEmpty(lrcExact.Value.Synced))
                        {
                            var parsed = SyncedLyricsParser.Parse(lrcExact.Value.Synced);
                            if (parsed.Count > 0)
                            {
                                CommitResult(key, null, parsed, completion);
                                return;
                            }
                        }
                        if (!string.IsNullOrEmpty(lrcExact.Value.Plain))
                        {
                            var plainLines = SyncedLyricsParser.ConvertPlainToLrcLines(lrcExact.Value.Plain);
                            CommitResult(key, lrcExact.Value.Plain, plainLines, completion);
                            return;
                        }
                    }
                }
                catch (OperationCanceledException) { throw; }
                catch { }

                // Tier 4: LRCLIB fuzzy search
                try
                {
                    var lrcFuzzy = await QueryLrcLibSearchAsync(cleanT, cleanA, duration, cts.Token);
                    if (lrcFuzzy is not null)
                    {
                        if (!string.IsNullOrEmpty(lrcFuzzy.Value.Synced))
                        {
                            var parsed = SyncedLyricsParser.Parse(lrcFuzzy.Value.Synced);
                            if (parsed.Count > 0)
                            {
                                CommitResult(key, null, parsed, completion);
                                return;
                            }
                        }
                        if (!string.IsNullOrEmpty(lrcFuzzy.Value.Plain))
                        {
                            var plainLines = SyncedLyricsParser.ConvertPlainToLrcLines(lrcFuzzy.Value.Plain);
                            CommitResult(key, lrcFuzzy.Value.Plain, plainLines, completion);
                            return;
                        }
                    }
                }
                catch (OperationCanceledException) { throw; }
                catch { }

                // Tier 4.5: SimpMusic -> NetEase -> KuGou synced LRC fallbacks (clean-room)
                try
                {
                    string? extraLrc = await ExtraLyricsProviders.FetchSyncedLrcAsync(videoId, cleanT, cleanA, duration, cts.Token);
                    if (!string.IsNullOrWhiteSpace(extraLrc))
                    {
                        var parsed = SyncedLyricsParser.Parse(extraLrc);
                        if (parsed.Count > 0)
                        {
                            CommitResult(key, null, parsed, completion);
                            return;
                        }
                    }
                }
                catch (OperationCanceledException) { throw; }
                catch { }

                // Tier 5: lyrics.ovh plain lyrics fallback
                if (!string.IsNullOrEmpty(cleanA))
                {
                    try
                    {
                        string ovhUrl = $"https://api.lyrics.ovh/v1/{Uri.EscapeDataString(cleanA)}/{Uri.EscapeDataString(cleanT)}";
                        using var resp = await _http.GetAsync(ovhUrl, cts.Token);
                        if (resp.IsSuccessStatusCode)
                        {
                            string json = await resp.Content.ReadAsStringAsync(cts.Token);
                            using var doc = JsonDocument.Parse(json);
                            if (doc.RootElement.TryGetProperty("lyrics", out var lyEl))
                            {
                                string? plain = lyEl.GetString()?.Trim();
                                if (!string.IsNullOrEmpty(plain))
                                {
                                    var lines = SyncedLyricsParser.ConvertPlainToLrcLines(plain);
                                    CommitResult(key, plain, lines, completion);
                                    return;
                                }
                            }
                        }
                    }
                    catch (OperationCanceledException) { throw; }
                    catch { }
                }

                CommitResult(key, null, [], completion);
            }
            catch (OperationCanceledException) { }
            catch
            {
                CommitResult(key, null, [], completion);
            }
        });
    }

    public async Task PrefetchLyricsAsync(string artist, string title, double duration = 0.0, string trackId = "", string? videoId = null)
    {
        string cleanT = StringHelpers.CleanSongInfo(title);
        if (string.IsNullOrEmpty(cleanT)) return;
        string cleanA = StringHelpers.CleanSongInfo(artist);
        string key = BuildTrackKey(trackId, cleanT, cleanA, duration);
        lock (_cacheLock)
        {
            if (_cache.ContainsKey(key)) return;
        }
        var tcs = new TaskCompletionSource();
        FetchLyrics(artist, title, duration, trackId, videoId, null, (_, _) => tcs.TrySetResult());
        await tcs.Task;
    }

    private void CommitResult(string key, string? plain, List<LrcLine> lines, Action<string?, List<LrcLine>>? completion)
    {
        if (lines.Count > 0)
        {
            lock (_cacheLock) _cache[key] = (plain, lines);
        }
        if (key == CurrentTrackKey)
        {
            CurrentLrcLines = lines;
            LyricsUpdated?.Invoke(lines);
        }
        completion?.Invoke(plain, lines);
    }

    private static string? ReadLocalLrc(string audioPath)
    {
        string? dir = Path.GetDirectoryName(audioPath);
        string name = Path.GetFileNameWithoutExtension(audioPath);
        if (!string.IsNullOrEmpty(dir))
        {
            string sidecar = Path.Combine(dir, name + ".lrc");
            if (File.Exists(sidecar))
                return File.ReadAllText(sidecar, Encoding.UTF8);
        }

        try
        {
            using var tag = TagLib.File.Create(audioPath);
            if (!string.IsNullOrWhiteSpace(tag.Tag.Lyrics))
                return tag.Tag.Lyrics;
        }
        catch { }

        return null;
    }

    private async Task<(string? Synced, string? Plain)?> QueryLrcLibGetAsync(string title, string artist, double duration, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(artist)) return null;
        string url = $"https://lrclib.net/api/get?track_name={Uri.EscapeDataString(title)}&artist_name={Uri.EscapeDataString(artist)}";
        if (duration > 5.0) url += $"&duration={(int)Math.Round(duration)}";

        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.UserAgent.ParseAdd("Mooziac/1.2.9 (https://github.com/shirkeharsh/mooziac)");
        using var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode) return null;

        string json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        string? synced = doc.RootElement.TryGetProperty("syncedLyrics", out var sEl) ? sEl.GetString() : null;
        string? plain = doc.RootElement.TryGetProperty("plainLyrics", out var pEl) ? pEl.GetString() : null;
        if (string.IsNullOrEmpty(synced) && string.IsNullOrEmpty(plain)) return null;
        return (synced, plain);
    }

    private async Task<(string? Synced, string? Plain)?> QueryLrcLibSearchAsync(string title, string artist, double duration, CancellationToken ct)
    {
        string q = IsMeaningfulArtist(artist) ? $"{artist} {title}" : title;
        string url = $"https://lrclib.net/api/search?q={Uri.EscapeDataString(q)}";

        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.UserAgent.ParseAdd("Mooziac/1.2.9 (https://github.com/shirkeharsh/mooziac)");
        using var resp = await _http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode) return null;

        string json = await resp.Content.ReadAsStringAsync(ct);
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;

        double bestScore = -1.0;
        (string? Synced, string? Plain)? best = null;

        foreach (var item in doc.RootElement.EnumerateArray())
        {
            string? synced = item.TryGetProperty("syncedLyrics", out var sEl) ? sEl.GetString() : null;
            string? plain = item.TryGetProperty("plainLyrics", out var pEl) ? pEl.GetString() : null;
            if (string.IsNullOrEmpty(synced) && string.IsNullOrEmpty(plain)) continue;

            double? score = ScoreMatch(item, title, artist, duration);
            if (score is not { } sc) continue;

            if (!string.IsNullOrEmpty(synced)) sc += 0.1;
            if (sc > bestScore)
            {
                bestScore = sc;
                best = (synced, plain);
            }
        }
        return best;
    }

    private static double? ScoreMatch(JsonElement item, string targetTitle, string targetArtist, double targetDuration)
    {
        if (targetDuration > 5.0 && item.TryGetProperty("duration", out var dEl) && dEl.TryGetDouble(out double itemDur))
        {
            if (itemDur > 0 && Math.Abs(itemDur - targetDuration) > 12.0) return null;
        }

        string itemTrack = item.TryGetProperty("trackName", out var tEl) ? (tEl.GetString() ?? "") : "";
        var tTokens = Tokenize(targetTitle);
        var iTokens = Tokenize(itemTrack);
        if (tTokens.Count == 0 || iTokens.Count == 0) return null;

        double titleSim = Jaccard(tTokens, iTokens);
        if (titleSim < 0.6) return null;

        string itemArtist = item.TryGetProperty("artistName", out var aEl) ? (aEl.GetString() ?? "") : "";
        bool tMean = IsMeaningfulArtist(targetArtist);
        bool iMean = IsMeaningfulArtist(itemArtist);

        double artistSim = 1.0;
        if (tMean && iMean)
        {
            var taTokens = Tokenize(targetArtist);
            var iaTokens = Tokenize(itemArtist);
            artistSim = Jaccard(taTokens, iaTokens);
            bool subset = taTokens.IsSubsetOf(iaTokens) || iaTokens.IsSubsetOf(taTokens);
            if (artistSim < 0.4 && !subset) return null;
        }
        else if (tMean != iMean)
        {
            if (titleSim < 0.8) return null;
            artistSim = titleSim;
        }

        return (0.65 * titleSim) + (0.35 * artistSim);
    }

    private static HashSet<string> Tokenize(string text)
    {
        var clean = new StringBuilder(text.Length);
        foreach (char c in text.ToLowerInvariant())
        {
            if (!char.IsAscii(c) || char.IsLetterOrDigit(c) || char.IsWhiteSpace(c))
                clean.Append(c);
        }
        return Regex.Replace(clean.ToString(), @"\s+", " ").Trim()
            .Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Where(w => w.Length >= 3)
            .ToHashSet(StringComparer.Ordinal);
    }

    private static double Jaccard(HashSet<string> a, HashSet<string> b)
    {
        int inter = a.Intersect(b).Count();
        int union = a.Union(b).Count();
        return union == 0 ? 0.0 : (double)inter / union;
    }

    private static bool IsMeaningfulArtist(string artist)
    {
        var tokens = Tokenize(artist);
        if (tokens.Count == 0) return false;
        return !PlaceholderArtists.Contains(string.Join(' ', tokens));
    }

    private static string BuildTrackKey(string trackId, string title, string artist, double duration)
    {
        if (!string.IsNullOrEmpty(trackId)) return $"id:{trackId}";
        int durBucket = duration > 0 ? (int)Math.Round(duration) : 0;
        return $"meta:{title.ToLowerInvariant()}|{artist.ToLowerInvariant()}|{durBucket}";
    }
}
