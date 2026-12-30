using System.Net;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services;

/// Imports public Apple Music playlists via plain HTTP JSON-LD extraction (no WebView, no login).
public sealed partial class AppleMusicPlaylistImporter
{
    public sealed record ImportedTrack(string Title, string Artist);
    public sealed record ImportedPlaylist(string Title, IReadOnlyList<ImportedTrack> Tracks);

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };

    [GeneratedRegex("""<meta property="og:title" content="([^"]+)""")]
    private static partial Regex OgTitleRegex();

    [GeneratedRegex(""""@type"\s*:\s*"MusicRecording"[^}]*?"name"\s*:\s*"([^"]+)"[^}]*?"byArtist"\s*:\s*\[\s*\{\s*"@type"\s*:\s*"MusicGroup"\s*,\s*"name"\s*:\s*"([^"]+)"""", RegexOptions.Singleline)]
    private static partial Regex RecordingRegex();

    public static bool IsAppleMusicPlaylistUrl(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return false;
        if (!Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var uri)) return false;
        return uri.Host.Contains("music.apple.com", StringComparison.OrdinalIgnoreCase)
               && uri.AbsolutePath.Contains("/playlist/", StringComparison.OrdinalIgnoreCase);
    }

    public static async Task<ImportedPlaylist> FetchPlaylistAsync(string rawUrl, CancellationToken ct = default)
    {
        if (!IsAppleMusicPlaylistUrl(rawUrl))
            throw new ArgumentException("Invalid Apple Music playlist URL.", nameof(rawUrl));

        using var req = new HttpRequestMessage(HttpMethod.Get, rawUrl.Trim());
        req.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
        using var resp = await Http.SendAsync(req, ct);
        resp.EnsureSuccessStatusCode();
        string html = await resp.Content.ReadAsStringAsync(ct);
        return ParsePlaylistHtml(html);
    }

    public static ImportedPlaylist ParsePlaylistHtml(string html)
    {
        string title = "Imported Apple Music Playlist";
        var tm = OgTitleRegex().Match(html);
        if (tm.Success)
        {
            title = WebUtility.HtmlDecode(tm.Groups[1].Value)
                .Replace(" on Apple Music", string.Empty, StringComparison.OrdinalIgnoreCase)
                .Trim();
        }

        var tracks = new List<ImportedTrack>();
        foreach (Match m in RecordingRegex().Matches(html))
        {
            string song = WebUtility.HtmlDecode(m.Groups[1].Value).Trim();
            string artist = WebUtility.HtmlDecode(m.Groups[2].Value).Trim();
            if (song.Length > 0) tracks.Add(new ImportedTrack(song, artist));
        }

        return new ImportedPlaylist(title, tracks);
    }
}
