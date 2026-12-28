using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Direct JioSaavn audio resolver mirroring macOS JioSaavnProvider.swift.
/// Uses geo headers, strict title/variant/artist/duration matching, cooldown protection,
/// and local DES-ECB URL decryption (no external proxy required).
/// </summary>
public sealed class JioSaavnProvider
{
    public static JioSaavnProvider Shared { get; } = new();

    private const string DesKey = "38346591";
    private const string UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36";

    private static readonly HashSet<string> VariantKeywords = new(StringComparer.OrdinalIgnoreCase)
    {
        "remix", "slowed", "reverb", "lofi", "lo-fi", "live", "cover",
        "karaoke", "instrumental", "sped", "nightcore", "8d", "mashup",
        "unplugged", "acoustic", "flip", "extended", "piano", "reprise"
    };

    private static readonly Regex RenditionRegex = new(@"_(?:96|160|320)\.(mp4|m4a)(?=$|\?)", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex BracketStripRegex = new(@"\s*[\(\[][^\)\]]*(official|video|audio|lyric|lyrics|mv|hd|4k|visualizer|remaster|music video|feat\.?[^\)\]]*)[^\)\]]*[\)\]]", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex TokenSplitRegex = new(@"[^a-z0-9]+", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(8) };
    private readonly object _lock = new();
    private readonly Dictionary<string, string> _idCache = new(StringComparer.Ordinal);
    private DateTimeOffset _cooldownUntil = DateTimeOffset.MinValue;
    private string _cooldownReason = "";
    private int _consecutiveFailures;

    private sealed record SaavnSong(
        string Id,
        string Title,
        string Artists,
        string Album,
        double DurationSec,
        string EncryptedMediaUrl,
        bool Has320,
        bool IsExplicit,
        string ArtworkUrl);

    public void ClearCache()
    {
        lock (_lock) _idCache.Clear();
        ClearCooldown();
    }

    public void ClearCooldown()
    {
        lock (_lock)
        {
            _cooldownUntil = DateTimeOffset.MinValue;
            _cooldownReason = "";
            _consecutiveFailures = 0;
        }
    }

    private string? ActiveCooldownMessage()
    {
        lock (_lock)
        {
            var remaining = _cooldownUntil - DateTimeOffset.UtcNow;
            if (remaining <= TimeSpan.Zero) return null;
            int mins = Math.Max(1, (int)Math.Ceiling(remaining.TotalMinutes));
            return $"JioSaavn paused ({_cooldownReason} — retry in ~{mins}m)";
        }
    }

    private void RecordSuccess()
    {
        lock (_lock)
        {
            _consecutiveFailures = 0;
            _cooldownUntil = DateTimeOffset.MinValue;
            _cooldownReason = "";
        }
    }

    private void RecordFailure(HttpStatusCode? status = null, Exception? ex = null)
    {
        lock (_lock)
        {
            _consecutiveFailures++;
            bool hardBlock = false;
            string reason = ex?.Message ?? "unreachable";

            if (status is HttpStatusCode code)
            {
                if (code == HttpStatusCode.UnavailableForLegalReasons) { hardBlock = true; reason = "region blocked (HTTP 451)"; }
                else if (code == HttpStatusCode.Forbidden) { hardBlock = true; reason = "blocked (HTTP 403)"; }
                else if (code == HttpStatusCode.TooManyRequests) { reason = "rate limited (HTTP 429)"; }
                else { reason = $"HTTP {(int)code}"; }
            }
            else if (ex is HttpRequestException)
            {
                hardBlock = true;
                reason = "unreachable/blocked";
            }

            if (hardBlock || _consecutiveFailures >= 2)
            {
                var duration = hardBlock ? TimeSpan.FromMinutes(30) : TimeSpan.FromMinutes(10);
                _cooldownUntil = DateTimeOffset.UtcNow.Add(duration);
                _cooldownReason = reason;
                BridgeIssueLogger.Shared.Warn("SAAVN", $"Cooldown active {(int)duration.TotalMinutes}m reason='{reason}'");
            }
        }
    }

    public async Task<ResolvedStream> ResolveAsync(StreamQuery query, CancellationToken ct = default)
    {
        if (ActiveCooldownMessage() is string pauseMsg)
            throw new StreamBridgeException(pauseMsg);

        string cleanedTitle = CleanTitle(query.Title);
        string primaryArtist = PrimaryArtist(query.Artist);
        string searchText = string.Join(' ', new[] { cleanedTitle, primaryArtist }.Where(s => !string.IsNullOrWhiteSpace(s)));
        if (string.IsNullOrWhiteSpace(searchText))
            throw new StreamBridgeException("Empty track query");

        string? cachedId = null;
        if (!string.IsNullOrWhiteSpace(query.VideoId))
        {
            lock (_lock) _idCache.TryGetValue(query.VideoId, out cachedId);
        }

        if (!string.IsNullOrWhiteSpace(cachedId))
        {
            var cachedSong = await FetchSongByIdAsync(cachedId, ct).ConfigureAwait(false);
            if (cachedSong is not null)
            {
                var (score, _, _) = ScoreCandidate(query, cachedSong);
                if (score >= 0.58)
                    return BuildStream(cachedSong, score, "cache", query.PreferHighQuality);
                lock (_lock) _idCache.Remove(query.VideoId);
            }
        }

        var candidates = await SearchSongsAsync(searchText, 10, ct).ConfigureAwait(false);
        if (candidates.Count == 0)
            throw new StreamBridgeException($"No JioSaavn results for '{searchText}'");

        var scored = new List<(SaavnSong Song, double Score, bool ArtistMatched, string Reason)>();
        string lastReject = "Below match threshold";
        foreach (var song in candidates.OrderByDescending(s => s.IsExplicit))
        {
            var (score, artistMatched, reason) = ScoreCandidate(query, song);
            if (score >= 0.58)
                scored.Add((song, score, artistMatched, reason));
            else
                lastReject = $"{song.Title} — {song.Artists} ({reason})";
        }

        var credited = scored.Where(s => s.ArtistMatched).ToList();
        var pool = credited.Count > 0 ? credited : scored;
        var winner = pool
            .OrderByDescending(x => x.Score)
            .ThenByDescending(x => x.Song.IsExplicit)
            .FirstOrDefault();

        if (winner.Song is null)
            throw new StreamBridgeException($"Strict match rejected all results. Last: {lastReject}");

        SaavnSong finalSong = winner.Song;
        if (string.IsNullOrWhiteSpace(finalSong.EncryptedMediaUrl))
        {
            var fetched = await FetchSongByIdAsync(finalSong.Id, ct).ConfigureAwait(false);
            if (fetched is not null) finalSong = fetched;
        }

        var stream = BuildStream(finalSong, winner.Score, $"{winner.Score * 100:0}% match", query.PreferHighQuality);
        if (!string.IsNullOrWhiteSpace(query.VideoId))
        {
            lock (_lock)
            {
                if (_idCache.Count > 400)
                {
                    foreach (var k in _idCache.Keys.Take(100).ToList())
                        _idCache.Remove(k);
                }
                _idCache[query.VideoId] = finalSong.Id;
            }
        }
        return stream;
    }

    private static HttpRequestMessage BuildRequest(string url)
    {
        var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.TryAddWithoutValidation("Accept", "application/json");
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        req.Headers.TryAddWithoutValidation("X-Forwarded-For", "49.36.0.1");
        req.Headers.TryAddWithoutValidation("X-Real-IP", "49.36.0.1");
        req.Headers.TryAddWithoutValidation("Accept-Language", "en-IN,en;q=0.9");
        req.Headers.TryAddWithoutValidation("Cookie", "explicit_content=1");
        req.Headers.TryAddWithoutValidation("Referer", "https://www.jiosaavn.com/");
        return req;
    }

    private async Task<List<SaavnSong>> SearchSongsAsync(string term, int limit, CancellationToken ct)
    {
        string url = $"https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marker=0&api_version=4&ctx=android&n={limit}&p=1&q={Uri.EscapeDataString(term)}";
        using var req = BuildRequest(url);
        HttpResponseMessage resp;
        try
        {
            resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            RecordFailure(ex: ex);
            throw;
        }

        using (resp)
        {
            if (!resp.IsSuccessStatusCode)
            {
                RecordFailure(status: resp.StatusCode);
                throw new StreamBridgeException($"JioSaavn HTTP {(int)resp.StatusCode}");
            }

            string body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(body);
            if (!doc.RootElement.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array)
            {
                RecordFailure(ex: new StreamBridgeException("Unexpected JioSaavn JSON"));
                throw new StreamBridgeException("Unexpected JioSaavn JSON");
            }

            RecordSuccess();
            var list = new List<SaavnSong>();
            foreach (var item in results.EnumerateArray())
            {
                if (ParseSong(item) is { } song) list.Add(song);
            }
            return list;
        }
    }

    private async Task<SaavnSong?> FetchSongByIdAsync(string id, CancellationToken ct)
    {
        string url = $"https://www.jiosaavn.com/api.php?__call=song.getDetails&_format=json&_marker=0&api_version=4&ctx=android&pids={Uri.EscapeDataString(id)}";
        using var req = BuildRequest(url);
        try
        {
            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode)
            {
                RecordFailure(status: resp.StatusCode);
                return null;
            }
            RecordSuccess();
            string body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.TryGetProperty("songs", out var songs) && songs.ValueKind == JsonValueKind.Array && songs.GetArrayLength() > 0)
                return ParseSong(songs[0]);
            if (doc.RootElement.TryGetProperty(id, out var entry) && entry.ValueKind == JsonValueKind.Object)
                return ParseSong(entry);
            return null;
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            RecordFailure(ex: ex);
            return null;
        }
    }

    private static SaavnSong? ParseSong(JsonElement el)
    {
        string id = GetString(el, "id");
        if (string.IsNullOrEmpty(id)) return null;
        string title = WebUtility.HtmlDecode(GetString(el, "title", "song"));
        if (string.IsNullOrWhiteSpace(title)) return null;

        var moreInfo = el.TryGetProperty("more_info", out var mi) && mi.ValueKind == JsonValueKind.Object ? mi : default;
        var artists = new List<string>();
        if (moreInfo.ValueKind == JsonValueKind.Object && moreInfo.TryGetProperty("artistMap", out var am) && am.ValueKind == JsonValueKind.Object)
        {
            if (am.TryGetProperty("primary_artists", out var pa) && pa.ValueKind == JsonValueKind.Array)
                foreach (var a in pa.EnumerateArray()) AddIfNotEmpty(artists, WebUtility.HtmlDecode(GetString(a, "name")));
            if (artists.Count == 0 && am.TryGetProperty("artists", out var all) && all.ValueKind == JsonValueKind.Array)
                foreach (var a in all.EnumerateArray()) AddIfNotEmpty(artists, WebUtility.HtmlDecode(GetString(a, "name")));
        }
        if (artists.Count == 0)
            AddIfNotEmpty(artists, WebUtility.HtmlDecode(GetString(el, "subtitle")));

        string album = moreInfo.ValueKind == JsonValueKind.Object ? WebUtility.HtmlDecode(GetString(moreInfo, "album")) : "";
        double duration = moreInfo.ValueKind == JsonValueKind.Object ? GetDouble(moreInfo, "duration") : 0;
        if (duration <= 0) duration = GetDouble(el, "duration");

        string encUrl = moreInfo.ValueKind == JsonValueKind.Object ? GetString(moreInfo, "encrypted_media_url") : "";
        if (string.IsNullOrEmpty(encUrl)) encUrl = GetString(el, "encrypted_media_url");

        string has320Str = moreInfo.ValueKind == JsonValueKind.Object ? GetString(moreInfo, "320kbps") : "";
        bool has320 = has320Str.Equals("true", StringComparison.OrdinalIgnoreCase) || has320Str == "1";

        string expStr = GetString(el, "explicit_content");
        bool isExplicit = expStr == "1" || expStr.Equals("true", StringComparison.OrdinalIgnoreCase);

        string art = GetString(el, "image").Replace("150x150", "500x500", StringComparison.Ordinal);
        return new SaavnSong(id, title, string.Join(", ", artists), album, duration, encUrl, has320, isExplicit, art);
    }

    private static ResolvedStream BuildStream(SaavnSong song, double score, string detailSuffix, bool preferHigh)
    {
        if (string.IsNullOrWhiteSpace(song.EncryptedMediaUrl))
            throw new StreamBridgeException("Failed to decrypt JioSaavn media URL");

        string decrypted = DecryptMediaUrl(song.EncryptedMediaUrl);
        int targetBitrate = (preferHigh && song.Has320) ? 320 : 160;
        string finalUrl = RenditionRegex.Replace(decrypted, $"_{targetBitrate}.$1");

        if (!Uri.TryCreate(finalUrl, UriKind.Absolute, out var uri))
            throw new StreamBridgeException("Invalid decrypted JioSaavn URL");

        return new ResolvedStream
        {
            Url = uri,
            Headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
                ["User-Agent"] = UserAgent,
                ["Referer"] = "https://www.jiosaavn.com/"
            },
            Provider = StreamProviderKind.JioSaavn,
            Detail = $"{targetBitrate}kbps · {detailSuffix}",
            MatchedId = song.Id,
            MatchedTitle = song.Title,
            MatchedArtist = song.Artists,
            MatchedDurationSec = song.DurationSec,
            MatchScore = score,
            MimeType = "audio/mp4",
            BitrateKbps = targetBitrate,
            ArtworkUrl = song.ArtworkUrl,
            ExpiresAt = DateTimeOffset.UtcNow.AddHours(2)
        };
    }

    public static string DecryptMediaUrl(string encryptedBase64)
    {
        byte[] cipher = Convert.FromBase64String(encryptedBase64.Trim());
        byte[] key = Encoding.UTF8.GetBytes(DesKey);
        using var des = DES.Create();
        des.Key = key;
        des.Mode = CipherMode.ECB;
        des.Padding = PaddingMode.PKCS7;
        using var decryptor = des.CreateDecryptor();
        byte[] plain = decryptor.TransformFinalBlock(cipher, 0, cipher.Length);
        return Encoding.UTF8.GetString(plain).Trim();
    }

    private static (double Score, bool ArtistMatched, string Reason) ScoreCandidate(StreamQuery query, SaavnSong candidate)
    {
        string qTitle = CleanTitle(query.Title);
        string cTitle = CleanTitle(candidate.Title);

        var qTokens = Tokenize(qTitle);
        var cTokens = Tokenize(cTitle);
        if (qTokens.Count == 0 || cTokens.Count == 0)
            return (0, false, "empty tokens");

        // Reject mismatched remix/slowed/live/cover variants.
        var qVariants = qTokens.Where(VariantKeywords.Contains).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var cVariants = cTokens.Where(VariantKeywords.Contains).ToHashSet(StringComparer.OrdinalIgnoreCase);
        if (!qVariants.SetEquals(cVariants))
            return (0, false, "variant mismatch");

        double titleOverlap = qTokens.Intersect(cTokens, StringComparer.OrdinalIgnoreCase).Count() / (double)Math.Max(qTokens.Count, cTokens.Count);
        if (titleOverlap < 0.5)
            return (titleOverlap * 0.5, false, $"low title overlap {titleOverlap:P0}");

        var qArtistTokens = Tokenize(PrimaryArtist(query.Artist));
        var cArtistTokens = Tokenize(candidate.Artists);
        bool artistMatched = qArtistTokens.Count == 0 || qArtistTokens.Intersect(cArtistTokens, StringComparer.OrdinalIgnoreCase).Any();
        double artistScore = artistMatched ? 1.0 : 0.25;

        double durScore = 1.0;
        if (query.DurationSec > 10 && candidate.DurationSec > 10)
        {
            double diff = Math.Abs(query.DurationSec - candidate.DurationSec);
            if (diff > 18) return (0, artistMatched, $"duration diff {diff:0}s");
            durScore = Math.Max(0.4, 1.0 - diff / 25.0);
        }

        double total = titleOverlap * 0.55 + artistScore * 0.25 + durScore * 0.20;
        return (total, artistMatched, "ok");
    }

    private static string CleanTitle(string input)
    {
        if (string.IsNullOrWhiteSpace(input)) return "";
        string cleaned = BracketStripRegex.Replace(input, " ");
        int pipeIdx = cleaned.IndexOf('|');
        if (pipeIdx > 0) cleaned = cleaned[..pipeIdx];
        return cleaned.Trim();
    }

    private static string PrimaryArtist(string input)
    {
        if (string.IsNullOrWhiteSpace(input)) return "";
        var parts = input.Split([',', '&', ';', '·'], StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0) return "";
        return parts[0].Replace(" - Topic", "", StringComparison.OrdinalIgnoreCase).Trim();
    }

    private static HashSet<string> Tokenize(string input)
    {
        var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (string part in TokenSplitRegex.Split(input.ToLowerInvariant()))
        {
            if (part.Length >= 2) set.Add(part);
        }
        return set;
    }

    private static string GetString(JsonElement el, params string[] keys)
    {
        foreach (string k in keys)
        {
            if (el.TryGetProperty(k, out var p))
            {
                if (p.ValueKind == JsonValueKind.String) return p.GetString() ?? "";
                if (p.ValueKind == JsonValueKind.Number) return p.GetRawText();
            }
        }
        return "";
    }

    private static double GetDouble(JsonElement el, string key)
    {
        if (!el.TryGetProperty(key, out var p)) return 0;
        if (p.ValueKind == JsonValueKind.Number && p.TryGetDouble(out double d)) return d;
        if (p.ValueKind == JsonValueKind.String && double.TryParse(p.GetString(), out double ds)) return ds;
        return 0;
    }

    private static void AddIfNotEmpty(List<string> list, string val)
    {
        if (!string.IsNullOrWhiteSpace(val)) list.Add(val.Trim());
    }
}
