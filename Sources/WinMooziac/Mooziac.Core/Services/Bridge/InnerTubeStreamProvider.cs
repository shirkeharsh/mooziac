using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Auth cookie/token snapshot captured from the login-only WebView2 session.
/// </summary>
public sealed record InnerTubeAuthSnapshot(
    string CookieHeader,
    string SapiSid,
    string VisitorData = "",
    string PoToken = "",
    int? SignatureTimestamp = null)
{
    public bool HasAuth => !string.IsNullOrWhiteSpace(SapiSid) && !string.IsNullOrWhiteSpace(CookieHeader);
}

/// <summary>
/// Multi-client InnerTube direct stream extractor mirroring InnerTubeStreamProvider.swift.
/// Priority rotation: VISIONOS 0.1 -> VISIONOS 1.02 -> ANDROID_VR -> IOS_MUSIC -> WEB_REMIX.
/// </summary>
public sealed class InnerTubeStreamProvider
{
    public static InnerTubeStreamProvider Shared { get; } = new();

    private const string AppleKey = "AIzaSyB-63vPrdThhKuerbB2N_l7Kwwcxj6yUAc";
    private const string KidsKey = "AIzaSyA8eiZmM1FaDVjRy-df2KTyQ_vz_yYM39w";
    private const string DefaultKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8";
    private const string WebKey = "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30";
    private const string ConsentCookie = "CONSENT=YES+cb.20210328-17-p0.en+FX+100; SOCS=CAISEwgDEgk0ODE3Nzk3MjQaAmVuIAEaBgiA_LyaBg";
    private const string KidsUa = "com.google.android.apps.youtube.kids/7.36.1 (Linux; U; Android 11) gzip";
    private const string ProducerUa = "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)";
    private string? _cachedVisitorData;
    private DateTimeOffset _visitorFetchedAt = DateTimeOffset.MinValue;
    private readonly object _circuitLock = new();
    private readonly Dictionary<string, DateTimeOffset> _clientExcludedUntil = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DateTimeOffset> _unplayableUntil = new(StringComparer.Ordinal);
    private static readonly TimeSpan ClientExcludeTtl = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan UnplayableTtl = TimeSpan.FromMinutes(10);

    public void ClearExclusions()
    {
        lock (_circuitLock)
        {
            _clientExcludedUntil.Clear();
            _unplayableUntil.Clear();
        }
    }

    /// <summary>Excludes matching InnerTube client profiles for 10m after a CDN 403/load failure.</summary>
    public void ExcludeClientByLabel(string videoId, string detail)
    {
        if (string.IsNullOrWhiteSpace(videoId) || string.IsNullOrWhiteSpace(detail)) return;
        foreach (var profile in Profiles)
        {
            if (detail.StartsWith(profile.Name, StringComparison.OrdinalIgnoreCase))
                ExcludeClient(videoId, profile.Id);
        }
    }

    private bool IsClientExcluded(string videoId, string profileId)
    {
        lock (_circuitLock)
        {
            string key = $"{videoId}|{profileId}";
            if (_clientExcludedUntil.TryGetValue(key, out var until))
            {
                if (DateTimeOffset.UtcNow < until) return true;
                _clientExcludedUntil.Remove(key);
            }
            return false;
        }
    }

    private void ExcludeClient(string videoId, string profileId)
    {
        lock (_circuitLock)
        {
            if (_clientExcludedUntil.Count > 128) _clientExcludedUntil.Clear();
            _clientExcludedUntil[$"{videoId}|{profileId}"] = DateTimeOffset.UtcNow + ClientExcludeTtl;
        }
    }

    private bool IsKnownUnplayable(string videoId)
    {
        lock (_circuitLock)
        {
            if (_unplayableUntil.TryGetValue(videoId, out var until))
            {
                if (DateTimeOffset.UtcNow < until) return true;
                _unplayableUntil.Remove(videoId);
            }
            return false;
        }
    }

    private void MarkUnplayable(string videoId)
    {
        lock (_circuitLock)
        {
            if (_unplayableUntil.Count > 128) _unplayableUntil.Clear();
            _unplayableUntil[videoId] = DateTimeOffset.UtcNow + UnplayableTtl;
        }
    }

    public sealed record ClientProfile(
        string Id,
        string Name,
        string ClientNameHeader,
        string ClientVersion,
        string ApiKey,
        string UserAgent,
        bool UseMusicHost,
        bool RequiresAuth,
        Dictionary<string, object> ContextClient);

    public static readonly IReadOnlyList<ClientProfile> Profiles =
    [
        new("VISIONOS_0_1", "VISIONOS", "101", "0.1", AppleKey,
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
            true, false,
            new() { ["clientName"] = "VISIONOS", ["clientVersion"] = "0.1", ["osName"] = "VISION_OS", ["osVersion"] = "1.3", ["deviceMake"] = "Apple", ["deviceModel"] = "RealityDevice14,1", ["platform"] = "MOBILE", ["hl"] = "en", ["gl"] = "US" }),
        new("VISIONOS_1_02", "VISIONOS", "101", "1.02", AppleKey,
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            true, false,
            new() { ["clientName"] = "VISIONOS", ["clientVersion"] = "1.02", ["osName"] = "visionOS", ["osVersion"] = "26.5.23O471", ["deviceMake"] = "Apple", ["deviceModel"] = "RealityDevice17,1", ["hl"] = "en", ["gl"] = "US" }),
        new("ANDROID_VR", "ANDROID_VR", "28", "1.65.10", DefaultKey,
            "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            false, false,
            new() { ["clientName"] = "ANDROID_VR", ["clientVersion"] = "1.65.10", ["deviceMake"] = "Oculus", ["deviceModel"] = "Quest 3", ["androidSdkVersion"] = 32, ["osName"] = "Android", ["osVersion"] = "12L", ["hl"] = "en", ["gl"] = "US" }),
        new("ANDROID_KIDS", "ANDROID_KIDS", "18", "7.36.1", KidsKey,
            KidsUa,
            false, false,
            new() { ["clientName"] = "ANDROID_KIDS", ["clientVersion"] = "7.36.1", ["osName"] = "Android", ["osVersion"] = "11", ["androidSdkVersion"] = 30, ["userAgent"] = KidsUa, ["hl"] = "en", ["gl"] = "US" }),
        new("IOS_21_26", "IOS", "5", "21.26.4", AppleKey,
            "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            false, false,
            new() { ["clientName"] = "IOS", ["clientVersion"] = "21.26.4", ["deviceMake"] = "Apple", ["deviceModel"] = "iPhone16,2", ["osName"] = "iPhone", ["osVersion"] = "18.3.2.22D82", ["hl"] = "en", ["gl"] = "US" }),
        new("IOS_PRODUCER", "IOS_PRODUCER", "92", "0.10", AppleKey,
            ProducerUa,
            false, false,
            new() { ["clientName"] = "IOS_PRODUCER", ["clientVersion"] = "0.10", ["osName"] = "iPhone", ["osVersion"] = "18.6.2.22G100", ["deviceMake"] = "Apple", ["deviceModel"] = "iPhone16,2", ["userAgent"] = ProducerUa, ["hl"] = "en", ["gl"] = "US" }),
        new("WEB_REMIX", "WEB_REMIX", "67", "1.20260707.12.00", WebKey,
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0",
            true, true,
            new() { ["clientName"] = "WEB_REMIX", ["clientVersion"] = "1.20260707.12.00", ["hl"] = "en", ["gl"] = "US" })
    ];

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(10) };

    /// <summary>Optional auth snapshot provider populated by WebViewTokenBridge after login.</summary>
    public Func<InnerTubeAuthSnapshot?>? AuthSnapshotProvider { get; set; }

    /// <summary>Optional PoToken generator callback for logged-out sessions (PoTokenGenerator.cs).</summary>
    public Func<string, CancellationToken, Task<string?>>? PoTokenProvider { get; set; }

    public async Task<IReadOnlyList<ResolvedStream>> ResolveCandidatesAsync(string videoId, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(videoId))
            throw new StreamBridgeException("Empty videoId");

        if (IsKnownUnplayable(videoId))
            throw new StreamBridgeException("Track recently marked unplayable (cached 10m)");

        var auth = AuthSnapshotProvider?.Invoke();
        var results = new List<ResolvedStream>();
        string lastError = "No playable InnerTube format";
        var candidates = Profiles.Where(p => (!p.RequiresAuth || auth is { HasAuth: true }) && !IsClientExcluded(videoId, p.Id)).ToList();
        if (candidates.Count == 0)
            candidates = Profiles.Where(p => !p.RequiresAuth || auth is { HasAuth: true }).ToList();

        foreach (var profile in candidates)
        {
            ct.ThrowIfCancellationRequested();

            try
            {
                var stream = await FetchWithProfileAsync(videoId, profile, auth, ct).ConfigureAwait(false);
                if (stream is not null)
                {
                    results.Add(stream);
                    if (stream.MimeType.Contains("mp4", StringComparison.OrdinalIgnoreCase) && stream.BitrateKbps >= 96)
                        break;
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                lastError = $"{profile.Id}: {ex.Message}";
                ExcludeClient(videoId, profile.Id);
                BridgeIssueLogger.Shared.Warn("INNERTUBE", lastError);
            }
        }

        if (results.Count == 0)
        {
            if (lastError.Contains("Unplayable", StringComparison.OrdinalIgnoreCase)
                && !lastError.Contains("Sign in", StringComparison.OrdinalIgnoreCase))
                MarkUnplayable(videoId);
            throw new StreamBridgeException(lastError);
        }

        return results
            .OrderByDescending(s => s.MimeType.Contains("mp4", StringComparison.OrdinalIgnoreCase))
            .ThenByDescending(s => s.QualityScore)
            .ToList();
    }

    /// <summary>Direct MP4 video stream resolved from InnerTube (mirrors macOS VideoStreamResult).</summary>
    public sealed record VideoStreamResult(Uri Url, string QualityLabel, int Height, int Width, bool IsMusicVideo);

    /// <summary>Result of resolving the best video stream for a track, including optional ATV → OMV upgrade.</summary>
    public sealed record TrackVideoResult(VideoStreamResult Stream, string ResolvedVideoId, bool UpgradedFromAtv);

    private readonly Dictionary<string, (VideoStreamResult Result, DateTimeOffset Expires)> _videoCache = new(StringComparer.Ordinal);
    private readonly Dictionary<string, bool> _musicVideoKindCache = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _officialMvIdCache = new(StringComparer.Ordinal);

    /// <summary>Resolves a direct muted MP4 video stream URL for native zero-WebView Hero/Fullscreen Video Mode.</summary>
    public async Task<(Uri Url, string QualityLabel)?> ResolveVideoStreamAsync(string videoId, int maxHeight = 720, CancellationToken ct = default)
    {
        var res = await ResolveVideoStreamDetailsAsync(videoId, maxHeight, ct).ConfigureAwait(false);
        return res is null ? null : (res.Url, res.QualityLabel);
    }

    /// <summary>
    /// Resolves a direct muted H.264 MP4 stream with musicVideoType + aspect metadata.
    /// Never stops on a &lt;720p client (e.g. VISIONOS returning 360p itag=18) when maxHeight &gt;= 720.
    /// </summary>
    public async Task<VideoStreamResult?> ResolveVideoStreamDetailsAsync(string videoId, int maxHeight = 720, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return null;
        string cacheKey = $"{videoId}|{maxHeight}";
        lock (_circuitLock)
        {
            if (_videoCache.TryGetValue(cacheKey, out var cached) && cached.Expires > DateTimeOffset.UtcNow.AddSeconds(60))
            {
                if (!(maxHeight >= 720 && cached.Result.Height > 0 && cached.Result.Height < 720))
                    return cached.Result;
            }
        }

        VideoStreamResult? lowResFallback = null;
        double lowResExpSec = 300;
        var orderedProfiles = Profiles.Where(p => !p.RequiresAuth).ToList();

        foreach (var profile in orderedProfiles)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                string origin = profile.UseMusicHost ? "https://music.youtube.com" : "https://www.youtube.com";
                string url = $"{origin}/youtubei/v1/player?prettyPrint=false&key={profile.ApiKey}";
                var payload = new Dictionary<string, object>
                {
                    ["videoId"] = videoId,
                    ["context"] = new Dictionary<string, object> { ["client"] = profile.ContextClient },
                    ["contentCheckOk"] = true,
                    ["racyCheckOk"] = true
                };
                using var req = new HttpRequestMessage(HttpMethod.Post, url)
                {
                    Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
                };
                req.Headers.TryAddWithoutValidation("User-Agent", profile.UserAgent);
                req.Headers.TryAddWithoutValidation("Origin", origin);
                req.Headers.TryAddWithoutValidation("X-YouTube-Client-Name", profile.ClientNameHeader);
                req.Headers.TryAddWithoutValidation("X-YouTube-Client-Version", profile.ClientVersion);
                req.Headers.TryAddWithoutValidation("Cookie", ConsentCookie);

                using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
                if (!resp.IsSuccessStatusCode) continue;
                using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
                if (!doc.RootElement.TryGetProperty("streamingData", out var sd)) continue;

                double expSec = sd.TryGetProperty("expiresInSeconds", out var expEl)
                    && double.TryParse(expEl.GetString(), out double ev) ? ev : 18000;

                Uri? bestUri = null;
                int bestHeight = 0;
                int bestWidth = 0;
                int bestScore = -1;
                string bestInfo = "";
                foreach (string key in new[] { "adaptiveFormats", "formats" })
                {
                    if (!sd.TryGetProperty(key, out var arr) || arr.ValueKind != JsonValueKind.Array) continue;
                    foreach (var fmt in arr.EnumerateArray())
                    {
                        string mime = fmt.TryGetProperty("mimeType", out var mt) ? mt.GetString() ?? "" : "";
                        if (!mime.StartsWith("video/mp4", StringComparison.OrdinalIgnoreCase)) continue;
                        string uStr = fmt.TryGetProperty("url", out var u) ? u.GetString() ?? "" : "";
                        if (string.IsNullOrEmpty(uStr) || !Uri.TryCreate(uStr, UriKind.Absolute, out var uri)) continue;
                        int h = fmt.TryGetProperty("height", out var hp) && hp.TryGetInt32(out int hv) ? hv : 360;
                        int w = fmt.TryGetProperty("width", out var wp) && wp.TryGetInt32(out int wv) ? wv : 0;
                        if (h > maxHeight) continue;

                        // Hero/Fullscreen MediaPlayerElement is muted (audio plays from libmpv), so adaptive
                        // H.264 (avc1) 720p/1080p streams give full clarity without needing progressive muxing!
                        // Windows MediaFoundation decodes H.264 natively; AV1/VP9 fail without Store extensions.
                        bool isAvc1 = mime.Contains("avc1", StringComparison.OrdinalIgnoreCase);
                        bool isAv01 = mime.Contains("av01", StringComparison.OrdinalIgnoreCase);
                        bool isProgressive = key == "formats";
                        int bps = fmt.TryGetProperty("averageBitrate", out var abr) && abr.TryGetInt32(out int ab)
                            ? ab
                            : fmt.TryGetProperty("bitrate", out var br) && br.TryGetInt32(out int b) ? b : 0;
                        int score = (isAvc1 ? 100_000 : (isAv01 ? -100_000 : 0))
                                  + (h * 100)
                                  + Math.Min(99, bps / 100_000)
                                  + (isProgressive ? 1 : 0);
                        if (score > bestScore)
                        {
                            bestScore = score;
                            bestHeight = h;
                            bestWidth = w;
                            bestUri = uri;
                            string itag = fmt.TryGetProperty("itag", out var ig) ? ig.ToString() : "?";
                            bestInfo = $"{h}p {(isAvc1 ? "H264" : isAv01 ? "AV1" : "MP4")} {(isProgressive ? "prog" : "adapt")} itag={itag}";
                        }
                    }
                }
                if (bestUri is not null && bestScore >= 0)
                {
                    string mvType = "";
                    if (doc.RootElement.TryGetProperty("videoDetails", out var vd)
                        && vd.TryGetProperty("musicVideoType", out var mvt))
                        mvType = mvt.GetString() ?? "";

                    bool isRealMv = mvType switch
                    {
                        "MUSIC_VIDEO_TYPE_ATV" => false,
                        "MUSIC_VIDEO_TYPE_OMV" or "MUSIC_VIDEO_TYPE_UGC" => true,
                        _ => bestWidth > 0 && bestHeight > 0 && ((double)bestWidth / bestHeight) > 1.25
                    };

                    var candidate = new VideoStreamResult(bestUri, bestInfo, bestHeight, bestWidth, isRealMv);
                    // Keep searching other clients if this one only returned low-res (<720p) while user wants HD/FHD.
                    if (maxHeight >= 720 && bestHeight > 0 && bestHeight < 720)
                    {
                        if (lowResFallback is null || bestHeight > lowResFallback.Height)
                        {
                            lowResFallback = candidate;
                            lowResExpSec = expSec;
                        }
                        continue;
                    }

                    CacheVideoStream(videoId, maxHeight, candidate, expSec);
                    BridgeIssueLogger.Shared.Info("HERO_VIDEO", $"Resolved {videoId} via {profile.Id} → {candidate.QualityLabel} ({candidate.Width}x{candidate.Height}, mv={candidate.IsMusicVideo})");
                    return candidate;
                }
            }
            catch { }
        }

        if (lowResFallback is not null)
        {
            CacheVideoStream(videoId, maxHeight, lowResFallback, lowResExpSec);
            return lowResFallback;
        }
        return null;
    }

    private void CacheVideoStream(string videoId, int maxHeight, VideoStreamResult result, double expSec)
    {
        // Only cache a low-res fallback briefly for HD requests so we retry HD clients on next switch.
        double ttlSec = (maxHeight >= 720 && result.Height > 0 && result.Height < 720) ? 90 : Math.Max(300, expSec);
        lock (_circuitLock)
        {
            if (_videoCache.Count > 100) _videoCache.Clear();
            _videoCache[$"{videoId}|{maxHeight}"] = (result, DateTimeOffset.UtcNow.AddSeconds(ttlSec));
            _musicVideoKindCache[videoId] = result.IsMusicVideo;
        }
    }

    /// <summary>
    /// Mirrors macOS resolveVideoStreamForTrack: when a song's active videoId is a `- Topic` / ATV
    /// square album-cover stream, automatically upgrades to the matching official widescreen 16:9 music video (OMV).
    /// </summary>
    public async Task<TrackVideoResult?> ResolveVideoStreamForTrackAsync(
        string videoId,
        string title,
        string artist,
        double durationSec,
        int maxHeight = 1080,
        CancellationToken ct = default)
    {
        var primary = await ResolveVideoStreamDetailsAsync(videoId, maxHeight, ct).ConfigureAwait(false);
        if (primary is { IsMusicVideo: true })
            return new TrackVideoResult(primary, videoId, UpgradedFromAtv: false);

        string? cachedMvId = null;
        lock (_circuitLock) _officialMvIdCache.TryGetValue(videoId, out cachedMvId);
        if (!string.IsNullOrEmpty(cachedMvId) && cachedMvId != videoId)
        {
            var mvStream = await ResolveVideoStreamDetailsAsync(cachedMvId, maxHeight, ct).ConfigureAwait(false);
            if (mvStream is { IsMusicVideo: true })
                return new TrackVideoResult(mvStream, cachedMvId, UpgradedFromAtv: true);
        }

        string cleanTitle = (title ?? "").Trim();
        if (!string.IsNullOrEmpty(cleanTitle))
        {
            string? foundMvId = await SearchOfficialMusicVideoIdAsync(cleanTitle, artist ?? "", durationSec, ct).ConfigureAwait(false);
            if (!string.IsNullOrEmpty(foundMvId) && foundMvId != videoId)
            {
                var mvStream = await ResolveVideoStreamDetailsAsync(foundMvId, maxHeight, ct).ConfigureAwait(false);
                if (mvStream is { IsMusicVideo: true })
                {
                    lock (_circuitLock)
                    {
                        if (_officialMvIdCache.Count > 200) _officialMvIdCache.Clear();
                        _officialMvIdCache[videoId] = foundMvId;
                    }
                    BridgeIssueLogger.Shared.Info("HERO_VIDEO", $"Upgraded ATV {videoId} -> OMV {foundMvId} ('{cleanTitle}')");
                    return new TrackVideoResult(mvStream, foundMvId, UpgradedFromAtv: true);
                }
            }
        }

        return primary is null ? null : new TrackVideoResult(primary, videoId, UpgradedFromAtv: false);
    }

    /// <summary>Searches YouTube Music Videos for the official widescreen MV matching a Topic/ATV audio track.</summary>
    public async Task<string?> SearchOfficialMusicVideoIdAsync(string title, string artist, double durationSec, CancellationToken ct = default)
    {
        string cleanTitle = CleanMvSearchTitle(title);
        string cleanArtist = CleanMvSearchArtist(artist);
        if (string.IsNullOrEmpty(cleanTitle)) return null;
        string query = string.IsNullOrEmpty(cleanArtist) ? cleanTitle : $"{cleanTitle} {cleanArtist}";

        try
        {
            var payload = new Dictionary<string, object>
            {
                ["context"] = new Dictionary<string, object>
                {
                    ["client"] = new Dictionary<string, object>
                    {
                        ["clientName"] = "WEB_REMIX",
                        ["clientVersion"] = "1.20260707.12.00",
                        ["hl"] = "en",
                        ["gl"] = "IN"
                    }
                },
                ["query"] = query,
                ["params"] = "EgWKAQIQAWoSEAUQDhAJEAMQEBAKEAQQFRAR" // YTMusic SearchFilter.videos
            };
            using var req = new HttpRequestMessage(HttpMethod.Post, $"https://music.youtube.com/youtubei/v1/search?key={WebKey}&prettyPrint=false")
            {
                Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
            };
            req.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0");
            req.Headers.TryAddWithoutValidation("X-YouTube-Client-Name", "67");
            req.Headers.TryAddWithoutValidation("X-YouTube-Client-Version", "1.20260707.12.00");
            req.Headers.TryAddWithoutValidation("Origin", "https://music.youtube.com");
            req.Headers.TryAddWithoutValidation("Cookie", ConsentCookie);

            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));

            var rows = new List<JsonElement>();
            CollectResponsiveRows(doc.RootElement, rows);

            var titleTokens = NormalizeMvTokens(cleanTitle).ToHashSet(StringComparer.Ordinal);
            var artistTokens = NormalizeMvTokens(cleanArtist).ToHashSet(StringComparer.Ordinal);
            string titleLower = cleanTitle.ToLowerInvariant();
            string[] banned = ["lyric", "lyrics", "audio", "slowed", "reverb", "8d", "nightcore", "status", "shorts", "karaoke", "instrumental", "cover"];

            string? bestVid = null;
            int bestScore = int.MinValue;
            foreach (var row in rows.Take(10))
            {
                string? vid = ExtractRowVideoId(row);
                if (string.IsNullOrEmpty(vid) || vid.Length != 11) continue;

                string rowTitle = "";
                string rowMeta = "";
                if (row.TryGetProperty("flexColumns", out var cols) && cols.ValueKind == JsonValueKind.Array)
                {
                    if (cols.GetArrayLength() > 0 && cols[0].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var c0) && c0.TryGetProperty("text", out var t0))
                        rowTitle = ExtractRunsText(t0);
                    if (cols.GetArrayLength() > 1 && cols[1].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var c1) && c1.TryGetProperty("text", out var t1))
                        rowMeta = ExtractRunsText(t1);
                }
                if (string.IsNullOrEmpty(rowTitle)) continue;

                string rLower = rowTitle.ToLowerInvariant();
                var rTokens = NormalizeMvTokens(rowTitle).ToHashSet(StringComparer.Ordinal);
                var mTokens = NormalizeMvTokens(rowMeta).ToHashSet(StringComparer.Ordinal);

                int overlapTitle = titleTokens.Intersect(rTokens).Count();
                if (titleTokens.Count == 0 || overlapTitle == 0) continue;

                int score = overlapTitle * 30;
                if (overlapTitle == titleTokens.Count) score += 20;

                int overlapArtist = artistTokens.Intersect(mTokens.Union(rTokens)).Count();
                score += overlapArtist * 18;

                if (rLower.Contains("official music video") || rLower.Contains("official video")) score += 28;
                else if (rLower.Contains("video song") || rLower.Contains("full video")) score += 18;

                foreach (string bad in banned)
                    if (!titleLower.Contains(bad) && rLower.Contains(bad)) score -= 40;

                if (durationSec > 0 && !string.IsNullOrEmpty(rowMeta))
                {
                    var parts = rowMeta.Split(" • ");
                    string last = parts[^1].Trim();
                    if (last.Contains(':'))
                    {
                        double d = ParseDurationSec(last);
                        if (d > 0)
                        {
                            double delta = Math.Abs(d - durationSec);
                            if (delta <= 12) score += 25;
                            else if (delta <= 45) score += 10;
                            else if (delta > 90) score -= 35;
                        }
                    }
                }

                if (score > bestScore)
                {
                    bestScore = score;
                    bestVid = vid;
                }
            }
            return bestScore >= 25 ? bestVid : null;
        }
        catch { return null; }
    }

    private static void CollectResponsiveRows(JsonElement el, List<JsonElement> output)
    {
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("musicResponsiveListItemRenderer", out var hit))
            {
                output.Add(hit);
                return;
            }
            foreach (var prop in el.EnumerateObject())
                CollectResponsiveRows(prop.Value, output);
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
                CollectResponsiveRows(item, output);
        }
    }

    private static string? ExtractRowVideoId(JsonElement row)
    {
        if (row.TryGetProperty("playlistItemData", out var pid) && pid.TryGetProperty("videoId", out var v1))
            return v1.GetString();
        if (row.TryGetProperty("overlay", out var ov)
            && ov.TryGetProperty("musicItemThumbnailOverlayRenderer", out var to)
            && to.TryGetProperty("content", out var ct)
            && ct.TryGetProperty("musicPlayButtonRenderer", out var pb)
            && pb.TryGetProperty("playNavigationEndpoint", out var nav)
            && nav.TryGetProperty("watchEndpoint", out var we)
            && we.TryGetProperty("videoId", out var v2))
            return v2.GetString();
        return null;
    }

    private static string ExtractRunsText(JsonElement textEl)
    {
        if (!textEl.TryGetProperty("runs", out var runs) || runs.ValueKind != JsonValueKind.Array) return "";
        var sb = new StringBuilder();
        foreach (var r in runs.EnumerateArray())
            if (r.TryGetProperty("text", out var t)) sb.Append(t.GetString());
        return sb.ToString();
    }

    private static string CleanMvSearchTitle(string raw)
    {
        string s = global::System.Text.RegularExpressions.Regex.Replace(raw, @"\s*[\(\[]From\s+[^\)\]]+[\)\]]", "", global::System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        s = global::System.Text.RegularExpressions.Regex.Replace(s, @"\s*[\(\[]feat\.?[^\)\]]+[\)\]]", "", global::System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        return s.Trim();
    }

    private static string CleanMvSearchArtist(string raw)
    {
        string s = raw.Replace(" - Topic", "", StringComparison.OrdinalIgnoreCase);
        int idx = s.IndexOfAny([',', '&']);
        return (idx >= 0 ? s[..idx] : s).Trim();
    }

    private static IEnumerable<string> NormalizeMvTokens(string raw)
    {
        return global::System.Text.RegularExpressions.Regex.Matches(raw.ToLowerInvariant(), @"[a-z0-9]+")
            .Select(m => m.Value)
            .Where(w => w.Length > 1 && w is not ("the" or "and" or "feat" or "ft" or "official" or "video" or "music" or "full"));
    }

    private static double ParseDurationSec(string text)
    {
        var parts = text.Split(':');
        double total = 0;
        foreach (var p in parts)
        {
            if (!double.TryParse(p.Trim(), out double v)) return 0;
            total = total * 60 + v;
        }
        return total;
    }

    public static string BuildSapiSidHashHeader(string sapiSid, string origin, long? unixMs = null)
    {
        long ts = unixMs ?? DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        string input = $"{ts} {sapiSid} {origin}";
        byte[] hash = SHA1.HashData(Encoding.UTF8.GetBytes(input));
        string hex = Convert.ToHexString(hash).ToLowerInvariant();
        return $"SAPISIDHASH {ts}_{hex}";
    }

    private async Task<string?> GetFreshVisitorDataAsync(CancellationToken ct)
    {
        if (!string.IsNullOrWhiteSpace(_cachedVisitorData) && DateTimeOffset.UtcNow - _visitorFetchedAt < TimeSpan.FromMinutes(30))
            return _cachedVisitorData;
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Post, $"https://music.youtube.com/youtubei/v1/visitor_id?prettyPrint=false&key={WebKey}")
            {
                Content = new StringContent(JsonSerializer.Serialize(new
                {
                    context = new { client = new { clientName = "WEB_REMIX", clientVersion = "1.20260707.12.00", hl = "en", gl = "US" } }
                }), Encoding.UTF8, "application/json")
            };
            req.Headers.TryAddWithoutValidation("Origin", "https://music.youtube.com");
            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
            if (doc.RootElement.TryGetProperty("responseContext", out var rc)
                && rc.TryGetProperty("visitorData", out var vd)
                && vd.GetString() is { Length: > 0 } visitor)
            {
                _cachedVisitorData = visitor;
                _visitorFetchedAt = DateTimeOffset.UtcNow;
                return visitor;
            }
        }
        catch { }
        return null;
    }

    private async Task<ResolvedStream?> FetchWithProfileAsync(
        string videoId,
        ClientProfile profile,
        InnerTubeAuthSnapshot? auth,
        CancellationToken ct)
    {
        string origin = profile.UseMusicHost ? "https://music.youtube.com" : "https://www.youtube.com";
        string url = $"{origin}/youtubei/v1/player?prettyPrint=false&key={profile.ApiKey}";

        var clientContext = new Dictionary<string, object>(profile.ContextClient);
        string? visitorData = !string.IsNullOrWhiteSpace(auth?.VisitorData)
            ? auth!.VisitorData
            : await GetFreshVisitorDataAsync(ct).ConfigureAwait(false);
        if (!string.IsNullOrWhiteSpace(visitorData))
            clientContext["visitorData"] = visitorData;

        var payload = new Dictionary<string, object>
        {
            ["videoId"] = videoId,
            ["context"] = new Dictionary<string, object> { ["client"] = clientContext },
            ["contentCheckOk"] = true,
            ["racyCheckOk"] = true
        };

        string? poToken = auth?.PoToken;
        if (string.IsNullOrWhiteSpace(poToken) && auth is not { HasAuth: true } && PoTokenProvider is not null)
        {
            string sessionId = !string.IsNullOrWhiteSpace(visitorData) ? visitorData : videoId;
            try { poToken = await PoTokenProvider(sessionId, ct).ConfigureAwait(false); } catch { }
        }
        if (!string.IsNullOrWhiteSpace(poToken))
        {
            payload["serviceIntegrityDimensions"] = new { poToken };
        }

        if (auth?.SignatureTimestamp is int sts && sts > 0)
        {
            payload["playbackContext"] = new
            {
                contentPlaybackContext = new { signatureTimestamp = sts }
            };
        }

        using var req = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
        };

        req.Headers.TryAddWithoutValidation("User-Agent", profile.UserAgent);
        req.Headers.TryAddWithoutValidation("Origin", origin);
        req.Headers.TryAddWithoutValidation("Referer", origin + "/");
        req.Headers.TryAddWithoutValidation("X-YouTube-Client-Name", profile.ClientNameHeader);
        req.Headers.TryAddWithoutValidation("X-YouTube-Client-Version", profile.ClientVersion);
        if (!string.IsNullOrWhiteSpace(visitorData))
            req.Headers.TryAddWithoutValidation("X-Goog-Visitor-Id", visitorData);

        // Only attach web Cookie/SAPISID auth to web clients (`RequiresAuth`) so signing in
        // never poisons anonymous mobile profiles (matches macOS InnerTubeStreamProvider.swift).
        if (profile.RequiresAuth && auth is { HasAuth: true })
        {
            req.Headers.TryAddWithoutValidation("Cookie", auth.CookieHeader);
            req.Headers.TryAddWithoutValidation("Authorization", BuildSapiSidHashHeader(auth.SapiSid, origin));
        }
        else
        {
            req.Headers.TryAddWithoutValidation("Cookie", ConsentCookie);
        }

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
            throw new StreamBridgeException($"HTTP {(int)resp.StatusCode}");

        string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;

        if (root.TryGetProperty("playabilityStatus", out var ps))
        {
            string status = ps.TryGetProperty("status", out var st) ? st.GetString() ?? "" : "";
            if (!status.Equals("OK", StringComparison.OrdinalIgnoreCase))
            {
                string reason = ps.TryGetProperty("reason", out var r) ? r.GetString() ?? status : status;
                throw new StreamBridgeException($"Unplayable ({status}: {reason})");
            }
        }

        if (!root.TryGetProperty("streamingData", out var sd))
            return null;

        var candidates = new List<ResolvedStream>();
        if (sd.TryGetProperty("adaptiveFormats", out var af) && af.ValueKind == JsonValueKind.Array)
            CollectAudioFormats(af, profile, videoId, root, candidates);
        if (candidates.Count == 0 && sd.TryGetProperty("formats", out var pf) && pf.ValueKind == JsonValueKind.Array)
            CollectAudioFormats(pf, profile, videoId, root, candidates);

        // Prefer audio/mp4 (AAC/M4A) over audio/webm (Opus) because Windows MediaFoundationReader
        // decodes AAC/M4A natively everywhere without extra codec packs or stalling.
        return candidates
            .OrderByDescending(c => c.MimeType.Contains("mp4", StringComparison.OrdinalIgnoreCase))
            .ThenByDescending(c => c.QualityScore)
            .FirstOrDefault();
    }

    private static void CollectAudioFormats(
        JsonElement formats,
        ClientProfile profile,
        string videoId,
        JsonElement root,
        List<ResolvedStream> output)
    {
        string title = "";
        string author = "";
        double duration = 0;
        string artwork = "";
        if (root.TryGetProperty("videoDetails", out var vd) && vd.ValueKind == JsonValueKind.Object)
        {
            title = vd.TryGetProperty("title", out var t) ? t.GetString() ?? "" : "";
            author = vd.TryGetProperty("author", out var a) ? a.GetString() ?? "" : "";
            if (vd.TryGetProperty("lengthSeconds", out var ls) && double.TryParse(ls.GetString(), out double ds))
                duration = ds;
            if (vd.TryGetProperty("thumbnail", out var th) && th.TryGetProperty("thumbnails", out var thumbs) && thumbs.ValueKind == JsonValueKind.Array && thumbs.GetArrayLength() > 0)
                artwork = thumbs[thumbs.GetArrayLength() - 1].TryGetProperty("url", out var u) ? u.GetString() ?? "" : "";
        }

        foreach (var fmt in formats.EnumerateArray())
        {
            string mimeRaw = fmt.TryGetProperty("mimeType", out var mt) ? mt.GetString() ?? "" : "";
            if (!mimeRaw.StartsWith("audio/", StringComparison.OrdinalIgnoreCase)) continue;

            // Skip ciphered formats (no inline player JS decryptor needed with unencumbered clients).
            string urlStr = fmt.TryGetProperty("url", out var u) ? u.GetString() ?? "" : "";
            if (string.IsNullOrEmpty(urlStr) || !Uri.TryCreate(urlStr, UriKind.Absolute, out var uri)) continue;

            string mimeClean = mimeRaw.Split(';')[0].Trim();
            int bps = fmt.TryGetProperty("averageBitrate", out var abr) && abr.TryGetInt32(out int ab)
                ? ab
                : fmt.TryGetProperty("bitrate", out var br) && br.TryGetInt32(out int b) ? b : 128_000;
            int kbps = Math.Max(32, bps / 1000);
            int sampleRate = fmt.TryGetProperty("audioSampleRate", out var sr) && int.TryParse(sr.GetString(), out int srVal) ? srVal : 0;
            double? loudness = fmt.TryGetProperty("loudnessDb", out var ld) && ld.TryGetDouble(out double ldb) ? ldb : null;
            long totalBytes = fmt.TryGetProperty("contentLength", out var cl) && long.TryParse(cl.GetString(), out long clVal) ? clVal : 0;

            output.Add(new ResolvedStream
            {
                Url = uri,
                Headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
                {
                    ["User-Agent"] = profile.UserAgent
                },
                Provider = StreamProviderKind.InnerTube,
                Detail = $"{profile.Name} · {kbps}kbps",
                MatchedId = videoId,
                MatchedTitle = title,
                MatchedArtist = author,
                MatchedDurationSec = duration,
                MimeType = mimeClean,
                BitrateKbps = kbps,
                SampleRateHz = sampleRate,
                LoudnessDb = loudness,
                ArtworkUrl = artwork,
                TotalBytes = totalBytes,
                ExpiresAt = DateTimeOffset.UtcNow.AddHours(3)
            });
        }
    }
}
