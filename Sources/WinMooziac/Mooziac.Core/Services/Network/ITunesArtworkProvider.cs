using System.Collections.Concurrent;
using System.Text.Json;

namespace Mooziac.Core.Services.Network;

/// Fetches crisp 1:1 album artwork from the public iTunes Search JSON API when YouTube
/// thumbnails are blurry or letterboxed 4:3 frames.
public static class ITunesArtworkProvider
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(8) };
    private static readonly ConcurrentDictionary<string, string> Cache = new(StringComparer.OrdinalIgnoreCase);

    public static async Task<string?> FetchArtworkUrlAsync(string title, string artist, int size = 600, CancellationToken ct = default)
    {
        string query = $"{title} {artist}".Trim();
        if (query.Length == 0) return null;

        string key = $"{query}|{size}";
        if (Cache.TryGetValue(key, out string? cached)) return cached;

        try
        {
            string url = $"https://itunes.apple.com/search?media=music&entity=song&limit=5&term={Uri.EscapeDataString(query)}";
            using var resp = await Http.GetAsync(url, ct);
            if (!resp.IsSuccessStatusCode) return null;
            string body = await resp.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(body);
            if (!doc.RootElement.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array)
                return null;

            string normTitle = title.Trim().ToLowerInvariant();
            string? fallbackArt = null;
            foreach (var item in results.EnumerateArray())
            {
                if (!item.TryGetProperty("artworkUrl100", out var artEl)) continue;
                string? rawArt = artEl.GetString();
                if (string.IsNullOrEmpty(rawArt)) continue;
                fallbackArt ??= rawArt;
                string trackName = item.TryGetProperty("trackName", out var tnEl) ? (tnEl.GetString() ?? string.Empty).ToLowerInvariant() : string.Empty;
                if (trackName.Length > 0 && (trackName.Contains(normTitle) || normTitle.Contains(trackName)))
                {
                    fallbackArt = rawArt;
                    break;
                }
            }

            if (string.IsNullOrEmpty(fallbackArt)) return null;
            string hiRes = fallbackArt.Replace("100x100bb", $"{size}x{size}bb", StringComparison.OrdinalIgnoreCase);
            if (Cache.Count >= 256) Cache.Clear();
            Cache[key] = hiRes;
            return hiRes;
        }
        catch
        {
            return null;
        }
    }
}
