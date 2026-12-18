using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Lyrics;

/// <summary>
/// Parses synced LRC timestamps ([mm:ss.xx] / [mm:ss:xx]), filters metadata tags ([ti:...]),
/// and computes vowel-weighted karaoke word timing. Mirrors SyncedLyricsParser.swift.
/// </summary>
public static partial class SyncedLyricsParser
{
    private static readonly Regex LineTagRegex = new(@"\[(\d+):(\d+)(?:[\.:](\d+))?\](.*)", RegexOptions.Compiled);

    private static bool IsVowel(char c)
    {
        char lower = char.ToLowerInvariant(c);
        return "aeiouáéíóúअआईईउऊएऐओऔ".Contains(lower);
    }

    public static IReadOnlyList<LrcWord> ComputeWeightedWords(double timestamp, string text, double? nextTimestamp)
    {
        string[] rawWords = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (rawWords.Length == 0) return [];

        double lineEnd = nextTimestamp ?? (timestamp + 4.2);
        double lineDuration = Math.Max(0.4, lineEnd - timestamp);

        var weights = new double[rawWords.Length];
        double totalWeight = 0;
        for (int i = 0; i < rawWords.Length; i++)
        {
            int vc = 0;
            foreach (char ch in rawWords[i])
                vc += IsVowel(ch) ? 2 : 1;
            weights[i] = Math.Max(1, vc);
            totalWeight += weights[i];
        }

        var result = new List<LrcWord>(rawWords.Length);
        double currentStart = timestamp;
        for (int i = 0; i < rawWords.Length; i++)
        {
            double share = (weights[i] / totalWeight) * lineDuration;
            double end = currentStart + share;
            result.Add(new LrcWord(rawWords[i], currentStart, end));
            currentStart = end;
        }
        return result;
    }

    public static List<LrcLine> Parse(string? lrcText)
    {
        if (string.IsNullOrWhiteSpace(lrcText)) return [];

        var rawEntries = new List<(double Time, string Text)>();
        string[] lines = lrcText.Split(["\r\n", "\n", "\r"], StringSplitOptions.None);

        foreach (string line in lines)
        {
            var matches = LineTagRegex.Matches(line);
            foreach (Match match in matches)
            {
                if (!match.Success || match.Groups.Count < 5) continue;
                if (!double.TryParse(match.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out double mins)) continue;
                if (!double.TryParse(match.Groups[2].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out double secs)) continue;

                double msFraction = 0.0;
                string msStr = match.Groups[3].Value;
                if (!string.IsNullOrEmpty(msStr) && double.TryParse(msStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double msVal))
                {
                    msFraction = msStr.Length switch
                    {
                        1 => msVal / 10.0,
                        3 => msVal / 1000.0,
                        _ => msVal / 100.0
                    };
                }

                string text = match.Groups[4].Value.Trim();
                if (!string.IsNullOrEmpty(text))
                    rawEntries.Add(((mins * 60.0) + secs + msFraction, text));
            }
        }

        rawEntries.Sort((a, b) => a.Time.CompareTo(b.Time));
        var output = new List<LrcLine>(rawEntries.Count);
        for (int i = 0; i < rawEntries.Count; i++)
        {
            double? nextTs = i + 1 < rawEntries.Count ? rawEntries[i + 1].Time : null;
            var words = ComputeWeightedWords(rawEntries[i].Time, rawEntries[i].Text, nextTs);
            output.Add(new LrcLine(rawEntries[i].Time, rawEntries[i].Text, nextTs, words));
        }
        return output;
    }

    public static List<LrcLine> ConvertPlainToLrcLines(string plainText)
    {
        var result = new List<LrcLine>();
        double ts = 0.0;
        foreach (string raw in plainText.Split(["\r\n", "\n", "\r"], StringSplitOptions.None))
        {
            string trimmed = raw.Trim();
            if (string.IsNullOrEmpty(trimmed)) continue;
            double next = ts + 4.0;
            result.Add(new LrcLine(ts, trimmed, next, ComputeWeightedWords(ts, trimmed, next)));
            ts = next;
        }
        return result;
    }

    public static string SerializeToLrc(IReadOnlyList<LrcLine> lines, string title = "", string artist = "")
    {
        var sb = new StringBuilder();
        if (!string.IsNullOrEmpty(title)) sb.AppendLine($"[ti:{title}]");
        if (!string.IsNullOrEmpty(artist)) sb.AppendLine($"[ar:{artist}]");
        foreach (var l in lines)
        {
            int hundredths = (int)Math.Round(l.Timestamp * 100.0);
            int min = hundredths / 6000;
            int sec = (hundredths % 6000) / 100;
            int hund = hundredths % 100;
            sb.AppendLine($"[{min:D2}:{sec:D2}.{hund:D2}]{l.Text}");
        }
        return sb.ToString();
    }
}
