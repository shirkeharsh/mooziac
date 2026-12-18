using System.Globalization;
using System.Text.RegularExpressions;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services.Downloads;

public readonly record struct YtDlpProgress(double Percent, string Eta, string Speed);

/// <summary>
/// Pure parsing and deduplication helpers for DownloadManager.
/// </summary>
public static class YtDlpOutputParser
{
    private static readonly Regex PctRegex = new(@"(\d+(?:\.\d+)?)%", RegexOptions.Compiled);
    private static readonly Regex EtaRegex = new(@"ETA\s+(\S+)", RegexOptions.Compiled);
    private static readonly Regex SpeedRegex = new(@"at\s+(\S+/s)", RegexOptions.Compiled);

    public static YtDlpProgress? ParseProgress(string? line)
    {
        if (string.IsNullOrEmpty(line) || !line.Contains("[download]") || !line.Contains('%'))
            return null;

        double percent = 0.0;
        var pctMatch = PctRegex.Match(line);
        if (pctMatch.Success && double.TryParse(pctMatch.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out double val))
        {
            percent = Math.Clamp(val / 100.0, 0.0, 1.0);
        }

        string eta = "";
        var etaMatch = EtaRegex.Match(line);
        if (etaMatch.Success)
        {
            eta = etaMatch.Groups[1].Value.Trim();
            if (eta.StartsWith("00:", StringComparison.Ordinal) && int.TryParse(eta.AsSpan(3), out int secs))
                eta = $"{secs}s";
        }

        string speed = "";
        var speedMatch = SpeedRegex.Match(line);
        if (speedMatch.Success)
            speed = speedMatch.Groups[1].Value.Trim();

        return new YtDlpProgress(percent, eta, speed);
    }

    public static string? ExtractErrorMessage(IReadOnlyList<string> lines)
    {
        for (int i = lines.Count - 1; i >= 0; i--)
        {
            string trimmed = lines[i].Trim();
            if (trimmed.Contains("ERROR:", StringComparison.OrdinalIgnoreCase))
            {
                int idx = trimmed.IndexOf("ERROR:", StringComparison.OrdinalIgnoreCase);
                string after = trimmed[(idx + 6)..].Trim();
                if (!string.IsNullOrEmpty(after)) return after;
            }
        }
        return lines.Count > 0 ? lines[^1].Trim() : null;
    }

    public static string LibrarySignature(string title, string artist)
    {
        string cleanT = StringHelpers.CleanSongInfo(title).ToLowerInvariant();
        string cleanA = StringHelpers.CleanSongInfo(artist).ToLowerInvariant();
        return $"{cleanT}|{cleanA}";
    }

    public static string SanitizeFileName(string name)
    {
        char[] invalid = Path.GetInvalidFileNameChars();
        string cleaned = name;
        foreach (char c in invalid)
            cleaned = cleaned.Replace(c, '-');
        return cleaned.Replace('/', '-').Replace(':', '-').Trim();
    }
}
