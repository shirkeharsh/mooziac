using System.Net.Http;
using System.Text.Json;

namespace Mooziac.Core.Services;

/// <summary>
/// Fetches public SoundCloud playlist or track metadata from SSR hydration JSON (with oEmbed fallback)
/// without requiring API keys or private credentials. Matched tracks are resolved on YouTube Music.
/// </summary>
public static class SoundCloudPlaylistImporter
{
    public sealed record TrackMeta(string Title, string Artist, int DurationSec);

    public sealed record PlaylistMeta(
        string Title,
        string Url,
        string? CoverUrl,
        IReadOnlyList<TrackMeta> Tracks,
        bool Truncated);

    private const string BrowserUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

    private static readonly HttpClient SharedHttp = new(new HttpClientHandler { AllowAutoRedirect = true })
    {
        Timeout = TimeSpan.FromSeconds(15)
    };

    public static bool IsSoundCloudUrl(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return false;
        if (!Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var uri)) return false;
        if (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp) return false;
        string host = uri.Host.ToLowerInvariant();
        return host is "soundcloud.com" or "www.soundcloud.com" or "m.soundcloud.com" or "on.soundcloud.com";
    }

    public static async Task<PlaylistMeta> FetchPlaylistAsync(string rawUrl, CancellationToken ct = default)
    {
        string trimmed = rawUrl.Trim();
        if (!IsSoundCloudUrl(trimmed))
            throw new ArgumentException("Paste a public SoundCloud playlist or track link.");

        using var req = new HttpRequestMessage(HttpMethod.Get, trimmed);
        req.Headers.TryAddWithoutValidation("User-Agent", BrowserUserAgent);
        req.Headers.TryAddWithoutValidation("Accept", "text/html,application/xhtml+xml");
        req.Headers.TryAddWithoutValidation("Accept-Language", "en-US,en;q=0.9");

        using var resp = await SharedHttp.SendAsync(req, ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
            throw new HttpRequestException($"SoundCloud returned HTTP {(int)resp.StatusCode}.");

        string finalUrl = resp.RequestMessage?.RequestUri?.ToString() ?? trimmed;
        string html = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);

        var parsed = ParseHydration(html, finalUrl);
        if (parsed is not null) return parsed;

        var oembed = await FetchOEmbedAsync(finalUrl, ct).ConfigureAwait(false);
        if (oembed is not null) return oembed;

        throw new InvalidOperationException("Couldn't read that SoundCloud playlist. Make sure it's public.");
    }

    private static PlaylistMeta? ParseHydration(string html, string canonicalUrl)
    {
        const string marker = "window.__sc_hydration =";
        int markerIdx = html.IndexOf(marker, StringComparison.Ordinal);
        if (markerIdx < 0) return null;

        int jsonStart = html.IndexOf('[', markerIdx + marker.Length);
        if (jsonStart < 0) return null;

        int scriptEnd = html.IndexOf(";</script>", jsonStart, StringComparison.Ordinal);
        if (scriptEnd < 0) scriptEnd = html.IndexOf("</script>", jsonStart, StringComparison.Ordinal);
        if (scriptEnd <= jsonStart) return null;

        string rawJson = html[jsonStart..scriptEnd].Trim().TrimEnd(';');

        try
        {
            using var doc = JsonDocument.Parse(rawJson);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;

            JsonElement? playlistData = null;
            JsonElement? soundData = null;

            foreach (var entry in doc.RootElement.EnumerateArray())
            {
                if (!entry.TryGetProperty("hydratable", out var kindProp) ||
                    !entry.TryGetProperty("data", out var dataProp) ||
                    dataProp.ValueKind != JsonValueKind.Object) continue;

                string? kind = kindProp.GetString();
                if (kind == "playlist") playlistData = dataProp;
                else if (kind == "sound") soundData = dataProp;
            }

            if (playlistData is { } pl)
            {
                string title = GetString(pl, "title");
                if (string.IsNullOrWhiteSpace(title)) title = "SoundCloud Playlist";
                string fallbackArtist = GetNestedString(pl, "user", "username");
                string? coverUrl = UpgradeArtwork(GetString(pl, "artwork_url"));
                int expectedCount = pl.TryGetProperty("track_count", out var tc) && tc.TryGetInt32(out int tcv) ? tcv : 0;

                var tracks = new List<TrackMeta>();
                int rawCount = 0;
                string? firstTrackCover = null;

                if (pl.TryGetProperty("tracks", out var arr) && arr.ValueKind == JsonValueKind.Array)
                {
                    foreach (var t in arr.EnumerateArray())
                    {
                        rawCount++;
                        if (firstTrackCover is null)
                            firstTrackCover = UpgradeArtwork(GetString(t, "artwork_url"));

                        string tTitle = GetString(t, "title");
                        if (string.IsNullOrWhiteSpace(tTitle)) continue; // Skip stub entries ({ "id": ... }).

                        string tArtist = GetNestedString(t, "user", "username");
                        if (string.IsNullOrWhiteSpace(tArtist)) tArtist = fallbackArtist;

                        int durSec = 0;
                        if (t.TryGetProperty("duration", out var durProp) && durProp.TryGetDouble(out double durMs))
                            durSec = Math.Max(0, (int)Math.Round(durMs / 1000.0));

                        tracks.Add(new TrackMeta(tTitle, tArtist, durSec));
                    }
                }

                if (tracks.Count > 0)
                {
                    string permalink = GetString(pl, "permalink_url");
                    return new PlaylistMeta(
                        title,
                        string.IsNullOrWhiteSpace(permalink) ? canonicalUrl : permalink,
                        coverUrl ?? firstTrackCover,
                        tracks,
                        expectedCount > tracks.Count || rawCount > tracks.Count);
                }
            }

            if (soundData is { } s)
            {
                string tTitle = GetString(s, "title");
                if (!string.IsNullOrWhiteSpace(tTitle))
                {
                    string tArtist = GetNestedString(s, "user", "username");
                    int durSec = 0;
                    if (s.TryGetProperty("duration", out var durProp) && durProp.TryGetDouble(out double durMs))
                        durSec = Math.Max(0, (int)Math.Round(durMs / 1000.0));
                    string permalink = GetString(s, "permalink_url");
                    return new PlaylistMeta(
                        tTitle,
                        string.IsNullOrWhiteSpace(permalink) ? canonicalUrl : permalink,
                        UpgradeArtwork(GetString(s, "artwork_url")),
                        [new TrackMeta(tTitle, tArtist, durSec)],
                        false);
                }
            }
        }
        catch (JsonException)
        {
            return null;
        }

        return null;
    }

    private static async Task<PlaylistMeta?> FetchOEmbedAsync(string canonicalUrl, CancellationToken ct)
    {
        try
        {
            string apiUrl = $"https://soundcloud.com/oembed?format=json&url={Uri.EscapeDataString(canonicalUrl)}";
            using var req = new HttpRequestMessage(HttpMethod.Get, apiUrl);
            req.Headers.TryAddWithoutValidation("User-Agent", BrowserUserAgent);
            using var resp = await SharedHttp.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;

            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            string rawTitle = GetString(root, "title");
            if (string.IsNullOrWhiteSpace(rawTitle)) return null;

            string author = GetString(root, "author_name");
            string suffix = $" by {author}";
            string cleanedTitle = !string.IsNullOrWhiteSpace(author) && rawTitle.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)
                ? rawTitle[..^suffix.Length].Trim()
                : rawTitle;

            return new PlaylistMeta(
                cleanedTitle,
                canonicalUrl,
                UpgradeArtwork(GetString(root, "thumbnail_url")),
                [new TrackMeta(cleanedTitle, author, 0)],
                canonicalUrl.Contains("/sets/", StringComparison.OrdinalIgnoreCase));
        }
        catch
        {
            return null;
        }
    }

    private static string GetString(JsonElement obj, string prop)
    {
        if (obj.TryGetProperty(prop, out var val) && val.ValueKind == JsonValueKind.String)
            return val.GetString()?.Trim() ?? "";
        return "";
    }

    private static string GetNestedString(JsonElement obj, string parent, string child)
    {
        if (obj.TryGetProperty(parent, out var p) && p.ValueKind == JsonValueKind.Object)
            return GetString(p, child);
        return "";
    }

    internal static string? UpgradeArtwork(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || string.Equals(raw.Trim(), "null", StringComparison.OrdinalIgnoreCase))
            return null;
        return raw.Trim().Replace("-large.", "-t500x500.", StringComparison.Ordinal);
    }
}
