using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Web;

/// <summary>
/// Blocks pasted URLs (including spotify.com, youtube.com, apple.com) in search fields.
/// Exact parity with URLFilter.swift.
/// </summary>
public static partial class UrlFilter
{
    [GeneratedRegex(@"(?:https?://|ftp://|www\.)\S+|\b[A-Za-z0-9-]+\.(?:com|org|net|io|be|co)(?:/\S*)?\b", RegexOptions.IgnoreCase)]
    private static partial Regex LinkPatternRegex();

    public static bool ContainsLink(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        string trimmed = text.Trim();
        string lower = trimmed.ToLowerInvariant();

        if (lower.StartsWith("http://", StringComparison.Ordinal) ||
            lower.StartsWith("https://", StringComparison.Ordinal) ||
            lower.StartsWith("www.", StringComparison.Ordinal) ||
            lower.StartsWith("ftp://", StringComparison.Ordinal))
        {
            return true;
        }

        if (lower.Contains("youtube.com/", StringComparison.Ordinal) ||
            lower.Contains("youtu.be/", StringComparison.Ordinal) ||
            lower.Contains("music.youtube.com/", StringComparison.Ordinal) ||
            lower.Contains("spotify.com/", StringComparison.Ordinal) ||
            lower.Contains("apple.com/", StringComparison.Ordinal))
        {
            return true;
        }

        return LinkPatternRegex().IsMatch(trimmed);
    }
}
