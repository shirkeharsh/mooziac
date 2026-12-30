using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Mooziac.Core.Services.Lyrics;

namespace Mooziac.Core.Services.Network;

public enum YtmSearchFilter
{
    Songs,
    Videos
}

public static class YtmSearchFilterExtensions
{
    public static string GetParams(this YtmSearchFilter filter) => filter switch
    {
        YtmSearchFilter.Videos => "EgWKAQIQAWoSEAUQDhAJEAMQEBAKEAQQFRAR",
        _ => "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
    };
}

public sealed record YtmCookie(string Name, string Value, string Domain);

public sealed record YtmAuthCredentials(string Authorization, string CookieHeader);

public sealed class YtmException : Exception
{
    public bool IsNotSignedIn { get; }
    public YtmException(string message, bool isNotSignedIn = false) : base(message)
    {
        IsNotSignedIn = isNotSignedIn;
    }
}

/// <summary>
/// YouTube Music InnerTube API client (browse, search, playlists, likes, VISIONOS direct stream, IOS_MUSIC timed lyrics).
/// Mirrors YTMClient.swift without debug file dumps (per blueprint §E.6).
/// </summary>
public sealed class YtmClient
{
    private static readonly Lazy<YtmClient> LazyInstance = new(() => new YtmClient());
    public static YtmClient Shared => LazyInstance.Value;

    public const string InnerTubeApiKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8";
    private const string BaseUrl = "https://music.youtube.com/youtubei/v1";
    private const string DefaultUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

    private static readonly HttpClient Http = new(new HttpClientHandler
    {
        UseCookies = false,
        AutomaticDecompression = global::System.Net.DecompressionMethods.All
    })
    {
        Timeout = TimeSpan.FromSeconds(30)
    };

    /// <summary>Provided by the WebView2 host layer to supply live session cookies.</summary>
    public Func<Task<IReadOnlyList<YtmCookie>>>? CookieProvider { get; set; }

    /// <summary>Optional in-page fetch() bridge matching postViaWebViewIfReady in YTMClient.swift.</summary>
    public Func<string, string, string, CancellationToken, Task<(int Status, string Body)?>>? InPageFetchProvider { get; set; }

    public static string BuildSapisidHash(string sapisid, long unixTimestamp, string origin = "https://music.youtube.com")
    {
        byte[] bytes = Encoding.UTF8.GetBytes($"{unixTimestamp} {sapisid} {origin}");
        byte[] hash = SHA1.HashData(bytes);
        return $"{unixTimestamp}_{Convert.ToHexString(hash).ToLowerInvariant()}";
    }

    private async Task<YtmAuthCredentials?> GetAuthCredentialsAsync()
    {
        if (CookieProvider is null) return null;
        IReadOnlyList<YtmCookie> cookies;
        try
        {
            cookies = await CookieProvider();
        }
        catch
        {
            return null;
        }
        var byName = new Dictionary<string, YtmCookie>(StringComparer.Ordinal);
        foreach (var c in cookies)
        {
            string d = c.Domain.ToLowerInvariant();
            if (d is not (".youtube.com" or "youtube.com" or "music.youtube.com") || string.IsNullOrEmpty(c.Value))
                continue;

            if (!byName.TryGetValue(c.Name, out var existing) ||
                (d == "music.youtube.com" && !string.Equals(existing.Domain, "music.youtube.com", StringComparison.OrdinalIgnoreCase)))
            {
                byName[c.Name] = c;
            }
        }

        long ts = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var authParts = new List<string>();
        if (byName.TryGetValue("SAPISID", out var sapisid))
            authParts.Add($"SAPISIDHASH {BuildSapisidHash(sapisid.Value, ts)}");
        if (byName.TryGetValue("__Secure-1PAPISID", out var p1))
            authParts.Add($"SAPISID1PHASH {BuildSapisidHash(p1.Value, ts)}");
        if (byName.TryGetValue("__Secure-3PAPISID", out var p3))
            authParts.Add($"SAPISID3PHASH {BuildSapisidHash(p3.Value, ts)}");

        if (authParts.Count == 0) return null;

        string cookieHeader = string.Join("; ", byName.Values.OrderBy(c => c.Name, StringComparer.Ordinal).Select(c => $"{c.Name}={c.Value}"));
        return new YtmAuthCredentials(string.Join(' ', authParts), cookieHeader);
    }

    private async Task<JsonDocument> PostAsync(string endpoint, Dictionary<string, object?> payload, CancellationToken ct = default)
    {
        var creds = await GetAuthCredentialsAsync();
        ct.ThrowIfCancellationRequested();
        bool mutation = endpoint.StartsWith("like/", StringComparison.Ordinal) ||
                        endpoint.StartsWith("playlist/", StringComparison.Ordinal) || endpoint == "browse/edit_playlist";
        if (mutation && creds is null) throw new YtmException("Not signed in", isNotSignedIn: true);
        string payloadJson = JsonSerializer.Serialize(payload);

        if (InPageFetchProvider is not null)
        {
            try
            {
                var webRes = await InPageFetchProvider(endpoint, payloadJson, creds?.Authorization ?? "", ct);
                if (webRes is { Status: >= 200 and <= 299 } ok)
                {
                    return JsonDocument.Parse(ok.Body);
                }
            }
            catch
            {
                // Fall back to direct HttpClient InnerTube request
            }
        }

        var fullPayload = new Dictionary<string, object?>(payload)
        {
            ["context"] = new
            {
                client = new
                {
                    clientName = "WEB_REMIX",
                    clientVersion = "1.20250101.01.00",
                    hl = "en",
                    gl = "US"
                }
            }
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, $"{BaseUrl}/{endpoint}?alt=json&key={InnerTubeApiKey}");
        req.Content = new StringContent(JsonSerializer.Serialize(fullPayload), Encoding.UTF8, "application/json");
        req.Headers.TryAddWithoutValidation("Origin", "https://music.youtube.com");
        req.Headers.TryAddWithoutValidation("X-Origin", "https://music.youtube.com");
        req.Headers.TryAddWithoutValidation("Referer", "https://music.youtube.com/");
        req.Headers.TryAddWithoutValidation("User-Agent", DefaultUserAgent);
        req.Headers.TryAddWithoutValidation("X-Goog-AuthUser", "0");
        if (creds is not null)
        {
            req.Headers.TryAddWithoutValidation("Authorization", creds.Authorization);
            if (!string.IsNullOrEmpty(creds.CookieHeader))
                req.Headers.TryAddWithoutValidation("Cookie", creds.CookieHeader);
        }

        using var resp = await Http.SendAsync(req, ct);
        if (!resp.IsSuccessStatusCode)
            throw new YtmException($"HTTP {(int)resp.StatusCode} from {endpoint}");

        string json = await resp.Content.ReadAsStringAsync(ct);
        var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        if (mutation && (root.TryGetProperty("error", out _) || !YtmJsonParsers.IsResponseLoggedIn(root) ||
            (root.TryGetProperty("status", out var status) && status.GetString() is "STATUS_FAILED" or "STATUS_ERROR") ||
            (root.TryGetProperty("alerts", out var alerts) && alerts.ValueKind == JsonValueKind.Array &&
             alerts.EnumerateArray().Any(a => a.TryGetProperty("alertRenderer", out var alert) &&
                 alert.TryGetProperty("type", out var type) && type.GetString() == "ERROR"))))
        {
            document.Dispose();
            throw new YtmException($"YouTube Music rejected {endpoint}");
        }
        return document;
    }

    private async Task<List<JsonDocument>> FetchAllBrowsePagesAsync(string browseId, int pageLimit = 10, CancellationToken ct = default)
    {
        var pages = new List<JsonDocument>();
        string? continuation = null;

        while (pages.Count < pageLimit)
        {
            var payload = continuation is not null
                ? new Dictionary<string, object?> { ["continuation"] = continuation }
                : new Dictionary<string, object?> { ["browseId"] = browseId };

            var doc = await PostAsync("browse", payload, ct);
            pages.Add(doc);
            continuation = YtmJsonParsers.ContinuationToken(doc.RootElement);
            if (string.IsNullOrEmpty(continuation)) break;
        }

        return pages;
    }

    public async Task<List<YtmPlaylistSummary>> FetchAccountPlaylistsAsync(CancellationToken ct = default)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var list = new List<YtmPlaylistSummary>();
        foreach (var browseId in new[] { "FEmusic_liked_playlists", "FEmusic_library_landing" })
        {
            var pages = await FetchAllBrowsePagesAsync(browseId, 10, ct);
            try
            {
                if (browseId == "FEmusic_liked_playlists" && pages.Count > 0 && !YtmJsonParsers.IsResponseLoggedIn(pages[0].RootElement))
                    throw new YtmException("Not signed in", isNotSignedIn: true);

                foreach (var p in pages)
                {
                    foreach (var summary in YtmJsonParsers.ParsePlaylistSummaries(p.RootElement))
                    {
                        if (seen.Add(summary.PlaylistId)) list.Add(summary);
                    }
                }
                if (list.Count > 0) break;
            }
            finally
            {
                foreach (var p in pages) p.Dispose();
            }
        }
        return list;
    }

    public async Task<List<YtmTrackRef>> FetchTracksAsync(string browseId, CancellationToken ct = default)
    {
        var pages = await FetchAllBrowsePagesAsync(browseId, 10, ct);
        try
        {
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var tracks = new List<YtmTrackRef>();
            foreach (var p in pages)
            {
                foreach (var t in YtmJsonParsers.ParseTracks(p.RootElement))
                {
                    if (seen.Add(t.VideoId)) tracks.Add(t);
                }
            }
            return tracks;
        }
        finally
        {
            foreach (var p in pages) p.Dispose();
        }
    }

    public async Task<YtmPlaylistDetail> FetchPlaylistDetailsAsync(string playlistId, int pageLimit = 15, CancellationToken ct = default)
    {
        string cleanId = playlistId.Replace("VL", "", StringComparison.Ordinal);
        var pages = await FetchAllBrowsePagesAsync("VL" + cleanId, pageLimit, ct);
        try
        {
            if (pages.Count == 0) throw new YtmException("Empty playlist response");
            string title = YtmJsonParsers.ParsePlaylistTitle(pages[0].RootElement);
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var tracks = new List<YtmTrackRef>();
            foreach (var p in pages)
            {
                foreach (var t in YtmJsonParsers.ParseTracks(p.RootElement))
                {
                    if (seen.Add(t.VideoId)) tracks.Add(t);
                }
            }
            return new YtmPlaylistDetail(cleanId, title, tracks);
        }
        finally
        {
            foreach (var p in pages) p.Dispose();
        }
    }

    public async Task<YtmTrackRef?> SearchTopTrackAsync(string query, YtmSearchFilter filter = YtmSearchFilter.Songs, CancellationToken ct = default)
    {
        string clean = query.Trim();
        if (string.IsNullOrEmpty(clean)) return null;

        using var doc = await PostAsync("search", new Dictionary<string, object?>
        {
            ["query"] = clean,
            ["params"] = filter.GetParams()
        }, ct);

        return YtmJsonParsers.ParseTopTrack(doc.RootElement);
    }

    public async Task<List<YtmTrackRef>> SearchTracksAsync(string query, YtmSearchFilter filter = YtmSearchFilter.Songs, int limit = 8, CancellationToken ct = default)
    {
        string clean = query.Trim();
        if (string.IsNullOrEmpty(clean) || limit <= 0) return [];

        if (filter == YtmSearchFilter.Videos)
        {
            using var doc = await PostAsync("search", new Dictionary<string, object?>
            {
                ["query"] = clean,
                ["params"] = filter.GetParams()
            }, ct);
            return YtmJsonParsers.ParseSearchTracks(doc.RootElement, limit);
        }

        // Mirror LastWave's song search: run the Songs filter and unfiltered Top Results in parallel
        // so official music-video-only releases and Top Result cards are not omitted.
        var filteredTask = FetchSearchTracksCoreAsync(clean, filter.GetParams(), limit, ct);
        var mixedTask = FetchSearchTracksCoreAsync(clean, null, limit, ct);
        await Task.WhenAll(filteredTask, mixedTask);

        var (primary, primaryErr) = filteredTask.Result;
        var (secondary, secondaryErr) = mixedTask.Result;

        if (primary.Count == 0 && secondary.Count == 0)
        {
            // Plain HTTP JSON fallback to standard YouTube (WEB client) when WEB_REMIX returns empty.
            var webFallback = await SearchWebYouTubeFallbackAsync(clean, limit, ct);
            if (webFallback.Count > 0) return webFallback;
            if (primaryErr is not null) throw primaryErr;
            if (secondaryErr is not null) throw secondaryErr;
            return [];
        }

        var merged = new List<YtmTrackRef>(Math.Min(limit, primary.Count + secondary.Count));
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var seenKeys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var track in primary.Concat(secondary))
        {
            if (!seen.Add(track.VideoId)) continue;
            string dedupKey = YtmJsonParsers.BuildSongDedupKey(track.Title, track.Artist);
            if (!string.IsNullOrEmpty(dedupKey) && !seenKeys.Add(dedupKey)) continue;
            merged.Add(track);
            if (merged.Count >= limit) break;
        }
        return merged;
    }

    private async Task<List<YtmTrackRef>> SearchWebYouTubeFallbackAsync(string cleanQuery, int limit, CancellationToken ct)
    {
        try
        {
            var payload = new
            {
                context = new
                {
                    client = new
                    {
                        clientName = "WEB",
                        clientVersion = "2.20261011.05.00",
                        hl = "en",
                        gl = "US"
                    }
                },
                query = cleanQuery
            };
            using var req = new HttpRequestMessage(
                HttpMethod.Post,
                "https://www.youtube.com/youtubei/v1/search?prettyPrint=false&key=AIzaSyAO_FJ2SlqAz8GlBg1fA54p0wDE7Xk80mU")
            {
                Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
            };
            req.Headers.TryAddWithoutValidation("Origin", "https://www.youtube.com");
            req.Headers.TryAddWithoutValidation("Referer", "https://www.youtube.com/");
            req.Headers.TryAddWithoutValidation("User-Agent", DefaultUserAgent);

            using var resp = await Http.SendAsync(req, ct);
            if (!resp.IsSuccessStatusCode) return [];
            string body = await resp.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(body);
            return YtmJsonParsers.ParseWebSearchTracks(doc.RootElement, limit);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return [];
        }
    }

    private async Task<(List<YtmTrackRef> Tracks, Exception? Error)> FetchSearchTracksCoreAsync(
        string cleanQuery,
        string? paramsValue,
        int limit,
        CancellationToken ct)
    {
        try
        {
            var payload = new Dictionary<string, object?> { ["query"] = cleanQuery };
            if (!string.IsNullOrEmpty(paramsValue)) payload["params"] = paramsValue;
            using var doc = await PostAsync("search", payload, ct);
            return (YtmJsonParsers.ParseSearchTracks(doc.RootElement, limit), null);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            return ([], ex);
        }
    }

    public async Task<string> CreatePlaylistAsync(string title, string description, string privacyStatus, IReadOnlyList<string> videoIds, CancellationToken ct = default)
    {
        var payload = new Dictionary<string, object?>
        {
            ["title"] = title,
            ["privacyStatus"] = privacyStatus.ToUpperInvariant(),
            ["videoIds"] = videoIds
        };
        if (!string.IsNullOrEmpty(description)) payload["description"] = description;

        using var doc = await PostAsync("playlist/create", payload, ct);
        string? pid = doc.RootElement.TryGetProperty("playlistId", out var pidEl) ? pidEl.GetString() : null;
        pid ??= YtmJsonParsers.FindFirstString(doc.RootElement, "playlistId", "PL");
        if (string.IsNullOrEmpty(pid)) throw new YtmException("Playlist created but no id returned");
        return pid;
    }

    public async Task EditPlaylistAsync(string playlistId, IReadOnlyList<Dictionary<string, object?>> actions, CancellationToken ct = default)
    {
        if (actions.Count == 0) return;
        using var _ = await PostAsync("browse/edit_playlist", new Dictionary<string, object?>
        {
            ["playlistId"] = playlistId,
            ["actions"] = actions
        }, ct);
    }

    public Task EditPlaylistMetadataAsync(string playlistId, string? title, string? description, string? privacyStatus, CancellationToken ct = default)
    {
        var actions = new List<Dictionary<string, object?>>();
        if (!string.IsNullOrEmpty(title))
            actions.Add(new() { ["action"] = "ACTION_SET_PLAYLIST_NAME", ["playlistName"] = title });
        if (description is not null)
            actions.Add(new() { ["action"] = "ACTION_SET_PLAYLIST_DESCRIPTION", ["playlistDescription"] = description });
        if (!string.IsNullOrEmpty(privacyStatus))
            actions.Add(new() { ["action"] = "ACTION_SET_PLAYLIST_PRIVACY", ["playlistPrivacy"] = privacyStatus.ToUpperInvariant() });
        return EditPlaylistAsync(playlistId, actions, ct);
    }

    public Task RemoveFromPlaylistAsync(string playlistId, string videoId, string setVideoId, CancellationToken ct = default) =>
        EditPlaylistAsync(playlistId,
        [
            new() { ["action"] = "ACTION_REMOVE_VIDEO", ["removedVideoId"] = videoId, ["setVideoId"] = setVideoId }
        ], ct);

    public async Task DeletePlaylistAsync(string playlistId, CancellationToken ct = default)
    {
        using var _ = await PostAsync("playlist/delete", new Dictionary<string, object?> { ["playlistId"] = playlistId }, ct);
    }

    public async Task AddToPlaylistAsync(string playlistId, IReadOnlyList<string> videoIds, CancellationToken ct = default)
    {
        if (videoIds.Count == 0) return;
        using var _ = await PostAsync("playlist/add", new Dictionary<string, object?>
        {
            ["playlistId"] = playlistId,
            ["videoIds"] = videoIds
        }, ct);
    }

    public async Task LikeAsync(string videoId, bool liked, CancellationToken ct = default)
    {
        string endpoint = liked ? "like/like" : "like/removeLike";
        using var _ = await PostAsync(endpoint, new Dictionary<string, object?>
        {
            ["target"] = new Dictionary<string, string> { ["videoId"] = videoId }
        }, ct);
    }

    public async Task<YtmDirectStreamResult> FetchDirectStreamUrlAsync(string videoId, CancellationToken ct = default)
    {
        var creds = await GetAuthCredentialsAsync();
        (string ClientName, string ClientVersion, string ClientIdHeader, string DeviceMake, string DeviceModel, string OsName, string OsVersion, string UserAgent)[] clients =
        [
            ("ANDROID_VR", "1.60.19", "28", "Oculus", "Quest 3", "Android", "12L", "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"),
            ("IOS", "19.29.1", "5", "Apple", "iPhone16,2", "iPhone OS", "17.5.1.21F90", "com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)"),
            ("VISIONOS", "0.1", "101", "Apple", "RealityDevice14,1", "visionOS", "1.3.21O771", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15")
        ];

        Exception? lastErr = null;
        foreach (var c in clients)
        {
            try
            {
                var body = new
                {
                    context = new
                    {
                        client = new
                        {
                            clientName = c.ClientName,
                            clientVersion = c.ClientVersion,
                            deviceMake = c.DeviceMake,
                            deviceModel = c.DeviceModel,
                            osName = c.OsName,
                            osVersion = c.OsVersion,
                            hl = "en",
                            gl = "US"
                        }
                    },
                    videoId,
                    contentCheckOk = true,
                    racyCheckOk = true
                };

                using var req = new HttpRequestMessage(HttpMethod.Post, $"{BaseUrl}/player?alt=json&key={InnerTubeApiKey}&prettyPrint=false");
                req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
                req.Headers.TryAddWithoutValidation("User-Agent", c.UserAgent);
                req.Headers.TryAddWithoutValidation("X-YouTube-Client-Name", c.ClientIdHeader);
                req.Headers.TryAddWithoutValidation("X-YouTube-Client-Version", c.ClientVersion);
                req.Headers.TryAddWithoutValidation("Origin", "https://music.youtube.com");
                if (creds is not null && c.ClientName == "VISIONOS")
                {
                    req.Headers.TryAddWithoutValidation("Authorization", creds.Authorization);
                    if (!string.IsNullOrEmpty(creds.CookieHeader))
                        req.Headers.TryAddWithoutValidation("Cookie", creds.CookieHeader);
                }

                using var resp = await Http.SendAsync(req, ct);
                using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
                var root = doc.RootElement;

                if (root.TryGetProperty("playabilityStatus", out var ps) &&
                    ps.TryGetProperty("status", out var st) &&
                    st.GetString() != "OK")
                {
                    string reason = ps.TryGetProperty("reason", out var rEl) ? (rEl.GetString() ?? "Unplayable") : "Unplayable";
                    lastErr = new YtmException(reason);
                    continue;
                }

                if (!root.TryGetProperty("streamingData", out var sd) ||
                    !sd.TryGetProperty("adaptiveFormats", out var formats) ||
                    formats.ValueKind != JsonValueKind.Array)
                {
                    lastErr = new YtmException("No streamingData found");
                    continue;
                }

                double? loudnessDb = null;
                if (root.TryGetProperty("playerConfig", out var pc) &&
                    pc.TryGetProperty("audioConfig", out var ac) &&
                    ac.TryGetProperty("loudnessDb", out var ldbEl) &&
                    ldbEl.ValueKind == JsonValueKind.Number)
                {
                    loudnessDb = ldbEl.GetDouble();
                }

                var audioFormats = formats.EnumerateArray()
                    .Where(f => f.TryGetProperty("mimeType", out var m) && (m.GetString()?.Contains("audio") ?? false) &&
                                f.TryGetProperty("url", out var u) && !string.IsNullOrEmpty(u.GetString()))
                    .ToList();

                JsonElement chosen = audioFormats.FirstOrDefault(f => f.TryGetProperty("itag", out var it) && it.GetInt32() == 140);
                if (chosen.ValueKind == JsonValueKind.Undefined)
                    chosen = audioFormats.FirstOrDefault(f => f.TryGetProperty("mimeType", out var m) && (m.GetString()?.Contains("audio/mp4") ?? false));
                if (chosen.ValueKind == JsonValueKind.Undefined)
                    chosen = audioFormats.FirstOrDefault(f => f.TryGetProperty("itag", out var it) && it.GetInt32() == 251);
                if (chosen.ValueKind == JsonValueKind.Undefined)
                    chosen = audioFormats.FirstOrDefault();

                if (chosen.ValueKind == JsonValueKind.Undefined)
                {
                    lastErr = new YtmException("No direct stream URL available");
                    continue;
                }

                string streamUrl = chosen.GetProperty("url").GetString()!;
                int itag = chosen.TryGetProperty("itag", out var itagEl) ? itagEl.GetInt32() : 0;
                string mime = chosen.TryGetProperty("mimeType", out var mimeEl) ? (mimeEl.GetString() ?? "audio/mp4") : "audio/mp4";
                long? contentLen = chosen.TryGetProperty("contentLength", out var clEl) && long.TryParse(clEl.GetString(), out long cl) ? cl : null;
                double? approxDur = chosen.TryGetProperty("approxDurationMs", out var adEl) && double.TryParse(adEl.GetString(), out double ad) ? ad : null;

                return new YtmDirectStreamResult(streamUrl, itag, mime, contentLen, approxDur, loudnessDb, c.UserAgent);
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception ex) { lastErr = ex; }
        }

        throw lastErr ?? new YtmException("No direct stream URL available");
    }

    public async Task<List<LrcLine>> FetchOfficialLyricsAsync(string videoId, CancellationToken ct = default)
    {
        var creds = await GetAuthCredentialsAsync();
        using var nextDoc = await PostAsync("next", new Dictionary<string, object?> { ["videoId"] = videoId }, ct);
        string? browseId = YtmJsonParsers.ExtractLyricsBrowseId(nextDoc.RootElement);
        if (string.IsNullOrEmpty(browseId)) return [];

        var body = new
        {
            context = new
            {
                client = new
                {
                    clientName = "IOS_MUSIC",
                    clientVersion = "7.01.05",
                    osName = "iOS",
                    osVersion = "18.2.0.22C152",
                    deviceMake = "Apple",
                    deviceModel = "iPhone16,2",
                    hl = "en",
                    gl = "US"
                }
            },
            browseId
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, $"{BaseUrl}/browse?alt=json&key={InnerTubeApiKey}&prettyPrint=false");
        req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        req.Headers.TryAddWithoutValidation("User-Agent", "com.google.ios.youtubemusic/7.01.05 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)");
        req.Headers.TryAddWithoutValidation("X-YouTube-Client-Name", "26");
        req.Headers.TryAddWithoutValidation("X-YouTube-Client-Version", "7.01.05");
        if (creds is not null)
        {
            req.Headers.TryAddWithoutValidation("Authorization", creds.Authorization);
            if (!string.IsNullOrEmpty(creds.CookieHeader))
                req.Headers.TryAddWithoutValidation("Cookie", creds.CookieHeader);
        }

        using var resp = await Http.SendAsync(req, ct);
        using var browseDoc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
        return YtmJsonParsers.ParseTimedLyrics(browseDoc.RootElement);
    }

    public async Task<YtmWatchNextSnapshot> FetchWatchNextQueueAsync(string videoId, string? playlistId = null, CancellationToken ct = default)
    {
        if (string.IsNullOrEmpty(videoId))
            return new YtmWatchNextSnapshot([], []);

        string effectivePlaylist = !string.IsNullOrEmpty(playlistId) ? playlistId : $"RDAMVM{videoId}";
        var body = new Dictionary<string, object?>
        {
            ["videoId"] = videoId,
            ["playlistId"] = effectivePlaylist,
            ["isAudioOnly"] = true,
            ["enablePersistentPlaylistPanel"] = true
        };

        using var nextDoc = await PostAsync("next", body, ct);
        return YtmJsonParsers.ParseWatchNextQueue(nextDoc.RootElement);
    }

    public async Task<(string? AvatarUrl, string? DisplayName)> FetchAccountMenuInfoAsync(CancellationToken ct = default)
    {
        try
        {
            using var doc = await PostAsync("account/account_menu", [], ct);
            string? avatarUrl = FindAccountAvatarUrl(doc.RootElement);
            string? displayName = FindAccountDisplayName(doc.RootElement);
            return (avatarUrl, displayName);
        }
        catch
        {
            return (null, null);
        }
    }

    private static string? FindAccountAvatarUrl(JsonElement el)
    {
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("accountPhoto", out var photo) &&
                photo.ValueKind == JsonValueKind.Object &&
                photo.TryGetProperty("thumbnails", out var thumbs) &&
                thumbs.ValueKind == JsonValueKind.Array &&
                thumbs.GetArrayLength() > 0)
            {
                var last = thumbs[thumbs.GetArrayLength() - 1];
                if (last.ValueKind == JsonValueKind.Object &&
                    last.TryGetProperty("url", out var urlProp) &&
                    urlProp.ValueKind == JsonValueKind.String)
                {
                    string raw = urlProp.GetString() ?? "";
                    if (raw.StartsWith("//", StringComparison.Ordinal)) raw = "https:" + raw;
                    if (raw.StartsWith("http", StringComparison.OrdinalIgnoreCase)) return raw;
                }
            }
            foreach (var prop in el.EnumerateObject())
            {
                string? found = FindAccountAvatarUrl(prop.Value);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
            {
                string? found = FindAccountAvatarUrl(item);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        return null;
    }

    private static string? FindAccountDisplayName(JsonElement el)
    {
        if (el.ValueKind == JsonValueKind.Object)
        {
            if (el.TryGetProperty("accountName", out var nameObj) && nameObj.ValueKind == JsonValueKind.Object)
            {
                if (nameObj.TryGetProperty("simpleText", out var st) && st.ValueKind == JsonValueKind.String)
                {
                    string? s = st.GetString()?.Trim();
                    if (!string.IsNullOrEmpty(s)) return s;
                }
                if (nameObj.TryGetProperty("runs", out var runs) && runs.ValueKind == JsonValueKind.Array)
                {
                    var sb = new StringBuilder();
                    foreach (var r in runs.EnumerateArray())
                    {
                        if (r.ValueKind == JsonValueKind.Object && r.TryGetProperty("text", out var t) && t.ValueKind == JsonValueKind.String)
                            sb.Append(t.GetString());
                    }
                    string s = sb.ToString().Trim();
                    if (!string.IsNullOrEmpty(s)) return s;
                }
            }
            foreach (var prop in el.EnumerateObject())
            {
                string? found = FindAccountDisplayName(prop.Value);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        else if (el.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in el.EnumerateArray())
            {
                string? found = FindAccountDisplayName(item);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        return null;
    }
}
