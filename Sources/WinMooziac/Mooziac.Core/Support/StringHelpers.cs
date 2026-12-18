using System.Text.RegularExpressions;

namespace Mooziac.Core.Support;

public static partial class StringHelpers
{
    [GeneratedRegex(@"[(\[{].*?(official|video|audio|remastered|remaster|explicit|version|lyric|hd|4k|full song|video song).*?[)\]}]", RegexOptions.IgnoreCase)]
    private static partial Regex FluffParensRegex();

    [GeneratedRegex(@"\s+ft\.?.*$", RegexOptions.IgnoreCase)]
    private static partial Regex FtRegex();

    [GeneratedRegex(@"\s+feat\.?.*$", RegexOptions.IgnoreCase)]
    private static partial Regex FeatRegex();

    /// <summary>
    /// Strips common YouTube title/artist fluff like (Official Video), ft., feat.
    /// Exact parity with LyricsManager.cleanSongInfo in Swift.
    /// </summary>
    public static string CleanSongInfo(string text)
    {
        if (string.IsNullOrEmpty(text)) return string.Empty;
        string clean = FluffParensRegex().Replace(text, string.Empty);
        clean = FtRegex().Replace(clean, string.Empty);
        clean = FeatRegex().Replace(clean, string.Empty);
        return clean.Trim();
    }

    /// <summary>
    /// Validates an 11-character YouTube video ID ([A-Za-z0-9_-]{11}).
    /// </summary>
    public static bool IsValidYouTubeVideoId(string? value)
    {
        if (string.IsNullOrEmpty(value) || value.Length != 11) return false;
        foreach (char c in value)
        {
            bool valid = (c >= '0' && c <= '9')
                || (c >= 'A' && c <= 'Z')
                || (c >= 'a' && c <= 'z')
                || c == '_'
                || c == '-';
            if (!valid) return false;
        }
        return true;
    }

    public static string FormatTime(double seconds)
    {
        if (double.IsNaN(seconds) || double.IsInfinity(seconds) || seconds < 0)
            return "0:00";

        int totalSeconds = (int)seconds;
        int s = totalSeconds % 60;
        int m = (totalSeconds / 60) % 60;
        int h = totalSeconds / 3600;
        return h > 0 ? $"{h}:{m:D2}:{s:D2}" : $"{m}:{s:D2}";
    }

    public static int ParseDurationSeconds(string? durationText)
    {
        if (string.IsNullOrWhiteSpace(durationText)) return 0;
        var parts = durationText.Split(':', StringSplitOptions.RemoveEmptyEntries);
        var nums = new List<int>(parts.Length);
        foreach (var p in parts)
        {
            if (int.TryParse(p.Trim(), out int val))
                nums.Add(val);
        }
        return nums.Count switch
        {
            2 => nums[0] * 60 + nums[1],
            3 => nums[0] * 3600 + nums[1] * 60 + nums[2],
            1 => nums[0],
            _ => 0
        };
    }

    public static double ParseDurationDouble(string? durationText)
    {
        if (string.IsNullOrWhiteSpace(durationText)) return 0.0;
        var parts = durationText.Split(':', StringSplitOptions.RemoveEmptyEntries);
        var nums = new List<double>(parts.Length);
        foreach (var p in parts)
        {
            if (double.TryParse(p.Trim(), out double val))
                nums.Add(val);
        }
        return nums.Count switch
        {
            2 => nums[0] * 60.0 + nums[1],
            3 => nums[0] * 3600.0 + nums[1] * 60.0 + nums[2],
            1 => nums[0],
            _ => 0.0
        };
    }
}
