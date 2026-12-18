using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Downloads;

/// <summary>
/// Extracts 11-character YouTube / YouTube Music video IDs from URLs or raw IDs.
/// Mirrors DownloadManager.extractVideoID(from:).
/// </summary>
public static partial class YouTubeUrlExtractor
{
    private static readonly Regex[] Patterns =
    [
        new("[?&]v=([A-Za-z0-9_-]{11})", RegexOptions.Compiled),
        new(@"youtu\.be/([A-Za-z0-9_-]{11})", RegexOptions.Compiled),
        new(@"music\.youtube\.com/(?:playlist|watch|embed)/([A-Za-z0-9_-]{11})", RegexOptions.Compiled),
        new(@"youtube\.com/(?:embed|shorts)/([A-Za-z0-9_-]{11})", RegexOptions.Compiled)
    ];

    public static string? ExtractVideoId(string? urlOrVideoId)
    {
        if (string.IsNullOrWhiteSpace(urlOrVideoId)) return null;
        string trimmed = urlOrVideoId.Trim();
        if (trimmed.Length == 0) return null;

        if (trimmed.Length == 11 && !trimmed.Contains('/') && !trimmed.Contains(' '))
            return trimmed;

        foreach (var regex in Patterns)
        {
            var match = regex.Match(trimmed);
            if (match.Success && match.Groups.Count > 1)
                return match.Groups[1].Value;
        }
        return null;
    }
}
