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

    /// <summary>Resolves a direct muted MP4 video stream URL for native zero-WebView Hero/Fullscreen Video Mode.</summary>
    public async Task<(Uri Url, string QualityLabel)?> ResolveVideoStreamAsync(string videoId, int maxHeight = 720, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return null;
        var auth = AuthSnapshotProvider?.Invoke();
        foreach (var profile in Profiles.Where(p => !p.RequiresAuth))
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

                Uri? bestUri = null;
                int bestHeight = 0;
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
                            bestUri = uri;
                            string itag = fmt.TryGetProperty("itag", out var ig) ? ig.ToString() : "?";
                            bestInfo = $"{h}p {(isAvc1 ? "H264" : isAv01 ? "AV1" : "MP4")} {(isProgressive ? "prog" : "adapt")} itag={itag}";
                        }
                    }
                }
                if (bestUri is not null && bestScore >= 0)
                    return (bestUri, bestInfo);
            }
            catch { }
        }
        return null;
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
