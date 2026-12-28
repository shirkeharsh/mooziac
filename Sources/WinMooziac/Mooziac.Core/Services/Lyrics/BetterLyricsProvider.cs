using System.Globalization;
using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Lyrics;

/// <summary>
/// Fetches Apple Music TTML word-level synced lyrics via BetterLyrics
/// (https://lyrics-api.boidu.dev/getLyrics), mirroring macOS ExtraLyricsProviders.swift.
/// Converts TTML paragraphs + word spans directly into LrcLine/LrcWord records.
/// </summary>
public static class BetterLyricsProvider
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(6) };

    private static readonly Regex ParagraphRegex = new(
        @"<p\b[^>]*begin=""([^""]+)""[^>]*(?:end=""([^""]+)"")?[^>]*>(.*?)</p>",
        RegexOptions.Compiled | RegexOptions.Singleline | RegexOptions.IgnoreCase);

    private static readonly Regex WordSpanRegex = new(
        @"<span\b[^>]*begin=""([^""]+)""[^>]*(?:end=""([^""]+)"")?[^>]*>(.*?)</span>",
        RegexOptions.Compiled | RegexOptions.Singleline | RegexOptions.IgnoreCase);

    private static readonly Regex StripTranslationRegex = new(
        @"<span[^>]*role=""x-(?:translation|roman)""[^>]*>.*?</span>",
        RegexOptions.Compiled | RegexOptions.Singleline | RegexOptions.IgnoreCase);

    private static readonly Regex TagStripRegex = new(@"<[^>]+>", RegexOptions.Compiled);

    private static readonly string[] LabelMarkers =
    [
        "t-series", "tips official", "zee music", "sony music", "yrf",
        "saregama", "speed records", "vevo", "eros now", "shemaroo", "classics", "records"
    ];

    public static async Task<List<LrcLine>> FetchWordSyncedLyricsAsync(
        string title,
        string artist,
        double durationSec = 0,
        CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(title)) return [];

        string cleanArtist = IsLabelLikeArtist(artist) ? "" : artist.Trim();
        var qp = new List<string> { $"s={Uri.EscapeDataString(title.Trim())}" };
        if (!string.IsNullOrEmpty(cleanArtist)) qp.Add($"a={Uri.EscapeDataString(cleanArtist)}");
        if (durationSec > 0) qp.Add($"d={(int)Math.Round(durationSec)}");

        string url = $"https://lyrics-api.boidu.dev/getLyrics?{string.Join('&', qp)}";
        try
        {
            using var resp = await Http.GetAsync(url, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return [];

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
            if (!doc.RootElement.TryGetProperty("ttml", out var ttmlProp)) return [];
            string ttml = ttmlProp.GetString() ?? "";
            if (string.IsNullOrWhiteSpace(ttml)) return [];

            return ParseTtml(ttml);
        }
        catch
        {
            return [];
        }
    }

    public static List<LrcLine> ParseTtml(string ttml)
    {
        var lines = new List<LrcLine>();
        foreach (Match pm in ParagraphRegex.Matches(ttml))
        {
            double start = ParseTtmlTime(pm.Groups[1].Value);
            double? end = pm.Groups[2].Success && !string.IsNullOrWhiteSpace(pm.Groups[2].Value)
                ? ParseTtmlTime(pm.Groups[2].Value)
                : null;

            string rawBody = StripTranslationRegex.Replace(pm.Groups[3].Value, "");

            // Extract word-level timing spans when present
            var words = new List<LrcWord>();
            foreach (Match wm in WordSpanRegex.Matches(rawBody))
            {
                double ws = ParseTtmlTime(wm.Groups[1].Value);
                double we = wm.Groups[2].Success && !string.IsNullOrWhiteSpace(wm.Groups[2].Value)
                    ? ParseTtmlTime(wm.Groups[2].Value)
                    : ws + 0.35;
                string wText = CleanText(wm.Groups[3].Value);
                if (!string.IsNullOrEmpty(wText))
                    words.Add(new LrcWord(wText, ws, Math.Max(ws + 0.05, we)));
            }

            string lineText = CleanText(rawBody);
            if (string.IsNullOrWhiteSpace(lineText)) continue;

            lines.Add(new LrcLine(start, lineText, end, words.Count > 0 ? words : null));
        }

        // Fill NextTimestamp chaining for smooth line progression
        for (int i = 0; i < lines.Count - 1; i++)
        {
            if (lines[i].NextTimestamp is null)
                lines[i] = lines[i] with { NextTimestamp = lines[i + 1].Timestamp };
        }
        return lines;
    }

    private static string CleanText(string html)
    {
        string noTags = TagStripRegex.Replace(html, "");
        return WebUtility.HtmlDecode(noTags).Replace('\n', ' ').Replace('\r', ' ').Trim();
    }

    private static double ParseTtmlTime(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return 0;
        raw = raw.Trim();
        if (raw.EndsWith("ms", StringComparison.OrdinalIgnoreCase))
            return double.TryParse(raw[..^2], NumberStyles.Float, CultureInfo.InvariantCulture, out double ms) ? ms / 1000.0 : 0;
        if (raw.EndsWith('s'))
            return double.TryParse(raw[..^1], NumberStyles.Float, CultureInfo.InvariantCulture, out double s) ? s : 0;

        string[] parts = raw.Split(':');
        if (parts.Length == 3 &&
            double.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double h) &&
            double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out double m) &&
            double.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out double sec))
            return h * 3600 + m * 60 + sec;

        if (parts.Length == 2 &&
            double.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double m2) &&
            double.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out double sec2))
            return m2 * 60 + sec2;

        return double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double plain) ? plain : 0;
    }

    private static bool IsLabelLikeArtist(string artist)
    {
        if (string.IsNullOrWhiteSpace(artist)) return true;
        string lower = artist.ToLowerInvariant();
        return LabelMarkers.Any(lower.Contains);
    }
}
