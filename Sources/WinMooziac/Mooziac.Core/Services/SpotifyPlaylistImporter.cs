using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services;

/// <summary>
/// Public Spotify playlist importer mirroring macOS SpotifyPlaylistImporter.swift.
/// Uses Spotify's public embed page (__NEXT_DATA__) + anonymous pathfinder pagination (>100 tracks)
/// and resolves spotify.link / spotify.app.link short URLs. Zero OAuth / API keys required.
/// </summary>
public static class SpotifyPlaylistImporter
{
    public sealed record Track(string Title, IReadOnlyList<string> Artists, int DurationSec);
    public sealed record PlaylistData(string Id, string Name, string CoverUrl, IReadOnlyList<Track> Tracks, bool Truncated);

    private const int PageSize = 100;
    private const string QueryHash = "19ff1327c29e99c208c86d7a9d8f1929cfdf3d3202a0ff4253c821f1901aa94d";
    private const string UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

    private static readonly Regex PlaylistLinkRegex = new(
        @"(?:spotify:playlist:|open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?playlist/)([A-Za-z0-9]{22})",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex ShortLinkRegex = new(
        @"https://(?:spotify\.link|spotify\.app\.link)/\S+",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex NextDataRegex = new(
        @"<script id=""__NEXT_DATA__""[^>]*>(.*?)</script>",
        RegexOptions.Compiled | RegexOptions.Singleline | RegexOptions.IgnoreCase);

    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = true })
    {
        Timeout = TimeSpan.FromSeconds(15)
    };

    public static bool IsSpotifyUrl(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return false;
        string lower = input.ToLowerInvariant();
        return lower.Contains("open.spotify.com/")
            || lower.Contains("spotify:playlist:")
            || lower.Contains("spotify.link/")
            || lower.Contains("spotify.app.link/");
    }

    public static string? ExtractPlaylistId(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        var m = PlaylistLinkRegex.Match(input);
        return m.Success ? m.Groups[1].Value : null;
    }

    public static async Task<PlaylistData> FetchPlaylistAsync(string link, CancellationToken ct = default)
    {
        string? playlistId = ExtractPlaylistId(link) ?? await ResolveShortLinkAsync(link, ct).ConfigureAwait(false);
        if (string.IsNullOrWhiteSpace(playlistId))
            throw new InvalidOperationException("That is not a valid Spotify playlist link.");

        string embedUrl = $"https://open.spotify.com/embed/playlist/{playlistId}";
        using var req = new HttpRequestMessage(HttpMethod.Get, embedUrl);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        using var resp = await Http.SendAsync(req, ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"Spotify returned HTTP {(int)resp.StatusCode}.");

        string html = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        var match = NextDataRegex.Match(html);
        if (!match.Success)
            throw new InvalidOperationException("Could not find playlist data on Spotify embed page.");

        using var doc = JsonDocument.Parse(match.Groups[1].Value);
        var entity = doc.RootElement
            .GetProperty("props")
            .GetProperty("pageProps")
            .GetProperty("state")
            .GetProperty("data")
            .GetProperty("entity");

        string name = entity.TryGetProperty("name", out var np) ? np.GetString() ?? "Spotify Playlist" : "Spotify Playlist";
        string coverUrl = "";
        if (entity.TryGetProperty("coverArt", out var ca)
            && ca.TryGetProperty("sources", out var sources)
            && sources.ValueKind == JsonValueKind.Array
            && sources.GetArrayLength() > 0)
        {
            coverUrl = sources[0].TryGetProperty("url", out var cu) ? cu.GetString() ?? "" : "";
        }

        var tracks = new List<Track>();
        if (entity.TryGetProperty("trackList", out var tl) && tl.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in tl.EnumerateArray())
            {
                string title = item.TryGetProperty("title", out var tp) ? tp.GetString() ?? "" : "";
                string subtitle = item.TryGetProperty("subtitle", out var sp) ? sp.GetString() ?? "" : "";
                int durMs = item.TryGetProperty("duration", out var dp) && dp.TryGetInt32(out int ms) ? ms : 0;
                if (string.IsNullOrWhiteSpace(title)) continue;
                var artists = subtitle.Split([',', '·'], StringSplitOptions.RemoveEmptyEntries)
                    .Select(a => a.Trim())
                    .Where(a => a.Length > 0)
                    .ToList();
                tracks.Add(new Track(title.Trim(), artists, durMs / 1000));
            }
        }

        // Anonymous pathfinder pagination for >100 track playlists.
        bool truncated = false;
        if (tracks.Count >= PageSize)
        {
            string? anonToken = await TryFetchAnonymousTokenAsync(ct).ConfigureAwait(false);
            if (!string.IsNullOrWhiteSpace(anonToken))
            {
                int offset = tracks.Count;
                for (int page = 0; page < 10; page++)
                {
                    var more = await TryFetchPathfinderPageAsync(playlistId, anonToken, offset, ct).ConfigureAwait(false);
                    if (more is null || more.Count == 0) break;
                    tracks.AddRange(more);
                    offset += more.Count;
                    if (more.Count < PageSize) break;
                    if (page == 9) truncated = true;
                }
            }
            else
            {
                truncated = true;
            }
        }

        return new PlaylistData(playlistId, name, coverUrl, tracks, truncated);
    }

    private static async Task<string?> ResolveShortLinkAsync(string input, CancellationToken ct)
    {
        var m = ShortLinkRegex.Match(input);
        if (!m.Success) return null;
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, m.Value);
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            using var resp = await Http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            string finalUrl = resp.RequestMessage?.RequestUri?.ToString() ?? "";
            return ExtractPlaylistId(finalUrl);
        }
        catch
        {
            return null;
        }
    }

    private static async Task<string?> TryFetchAnonymousTokenAsync(CancellationToken ct)
    {
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, "https://open.spotify.com/get_access_token?reason=transport&productType=web_player");
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            using var resp = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
            return doc.RootElement.TryGetProperty("accessToken", out var t) ? t.GetString() : null;
        }
        catch
        {
            return null;
        }
    }

    private static async Task<List<Track>?> TryFetchPathfinderPageAsync(string playlistId, string token, int offset, CancellationToken ct)
    {
        try
        {
            string body = JsonSerializer.Serialize(new
            {
                variables = new { uri = $"spotify:playlist:{playlistId}", offset, limit = PageSize },
                operationName = "fetchPlaylistContents",
                extensions = new { persistedQuery = new { version = 1, sha256Hash = QueryHash } }
            });
            using var req = new HttpRequestMessage(HttpMethod.Post, "https://api-partner.spotify.com/pathfinder/v1/query")
            {
                Content = new StringContent(body, Encoding.UTF8, "application/json")
            };
            req.Headers.TryAddWithoutValidation("Authorization", $"Bearer {token}");
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            using var resp = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
            var items = doc.RootElement
                .GetProperty("data")
                .GetProperty("playlistV2")
                .GetProperty("content")
                .GetProperty("items");

            var list = new List<Track>();
            foreach (var entry in items.EnumerateArray())
            {
                if (!entry.TryGetProperty("itemV2", out var itemV2)
                    || !itemV2.TryGetProperty("data", out var data)) continue;
                string title = data.TryGetProperty("name", out var np) ? np.GetString() ?? "" : "";
                if (string.IsNullOrWhiteSpace(title)) continue;
                int durMs = data.TryGetProperty("trackDuration", out var td)
                    && td.TryGetProperty("totalMilliseconds", out var ms) && ms.TryGetInt32(out int d) ? d : 0;
                var artists = new List<string>();
                if (data.TryGetProperty("artists", out var ar) && ar.TryGetProperty("items", out var ai))
                {
                    foreach (var a in ai.EnumerateArray())
                        if (a.TryGetProperty("profile", out var pr) && pr.TryGetProperty("name", out var an))
                            if (!string.IsNullOrWhiteSpace(an.GetString())) artists.Add(an.GetString()!);
                }
                list.Add(new Track(title.Trim(), artists, durMs / 1000));
            }
            return list;
        }
        catch
        {
            return null;
        }
    }
}
