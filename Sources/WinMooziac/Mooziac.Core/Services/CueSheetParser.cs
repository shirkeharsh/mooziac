using System.Text;
using System.Text.RegularExpressions;
using Mooziac.Core.Models;

namespace Mooziac.Core.Services;

public sealed record CueTrack(
    int Number,
    string Title,
    string Performer,
    string FileName,
    double StartTime,
    double EndTime = -1.0);

public sealed record CueSheet(
    string AlbumTitle,
    string AlbumPerformer,
    IReadOnlyList<CueTrack> Tracks,
    string DetectedEncoding);

public sealed class LocalFolderNode
{
    public string Name { get; }
    public string Path { get; }
    public IReadOnlyList<LocalFolderNode> Subfolders { get; }
    public IReadOnlyList<LocalTrack> Tracks { get; }

    public int TotalTracks => Tracks.Count + Subfolders.Sum(f => f.TotalTracks);

    public LocalFolderNode(
        string name,
        string path,
        IReadOnlyList<LocalFolderNode> subfolders,
        IReadOnlyList<LocalTrack> tracks)
    {
        Name = name;
        Path = path;
        Subfolders = subfolders;
        Tracks = tracks;
    }

    public IEnumerable<LocalTrack> AllTracksRecursive()
    {
        foreach (var t in Tracks) yield return t;
        foreach (var f in Subfolders)
            foreach (var t in f.AllTracksRecursive())
                yield return t;
    }
}

public static partial class CueSheetParser
{
    private static readonly (string Name, int CodePage)[] CandidateEncodings =
    [
        ("windows-1251", 1251),
        ("GBK", 936),
        ("Shift_JIS", 932),
        ("EUC-KR", 949),
        ("windows-1252", 1252),
    ];

    static CueSheetParser()
    {
        try
        {
            Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        }
        catch
        {
            // Best-effort registration; UTF-8/UTF-16 still work without code pages.
        }
    }

    [GeneratedRegex("\"([^\"]*)\"")]
    private static partial Regex QuotedRegex();

    [GeneratedRegex(@"INDEX\s+(\d+)\s+(\d+):(\d+):(\d+)", RegexOptions.IgnoreCase)]
    private static partial Regex IndexRegex();

    [GeneratedRegex(@"TRACK\s+(\d+)\s+AUDIO", RegexOptions.IgnoreCase)]
    private static partial Regex TrackRegex();

    /// <summary>Decodes raw bytes using BOM -> strict UTF-8 -> scored legacy charset fallback (cp1251/GBK/Shift-JIS).</summary>
    public static (string Text, string EncodingName) DecodeWithEncodingFallback(byte[] bytes)
    {
        if (bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)
            return (Encoding.UTF8.GetString(bytes, 3, bytes.Length - 3), "UTF-8");
        if (bytes.Length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE)
            return (Encoding.Unicode.GetString(bytes, 2, bytes.Length - 2), "UTF-16LE");
        if (bytes.Length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF)
            return (Encoding.BigEndianUnicode.GetString(bytes, 2, bytes.Length - 2), "UTF-16BE");

        if (TryStrictDecode(bytes, new UTF8Encoding(false, true), out string utf8))
            return (utf8, "UTF-8");

        string? bestText = null;
        string bestName = "windows-1252";
        int bestScore = int.MinValue;

        foreach (var (name, codePage) in CandidateEncodings)
        {
            Encoding enc;
            try
            {
                enc = Encoding.GetEncoding(codePage, EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback);
            }
            catch
            {
                continue;
            }
            if (!TryStrictDecode(bytes, enc, out string decoded)) continue;
            int score = ScoreDecodedText(decoded, name);
            if (score > bestScore)
            {
                bestScore = score;
                bestText = decoded;
                bestName = name;
            }
        }

        return (bestText ?? Encoding.UTF8.GetString(bytes), bestName);
    }

    private static bool TryStrictDecode(byte[] bytes, Encoding encoding, out string text)
    {
        try
        {
            text = encoding.GetString(bytes);
            return true;
        }
        catch
        {
            text = string.Empty;
            return false;
        }
    }

    private static int ScoreDecodedText(string text, string charsetName)
    {
        int score = 0;
        int cjk = 0, kana = 0, hangul = 0, cyrillic = 0, cyrillicLower = 0, cyrillicUpper = 0, highLatin = 0;
        foreach (char ch in text)
        {
            if (ch == '\uFFFD') score -= 50;
            else if (ch < 0x20 && ch != '\n' && ch != '\r' && ch != '\t') score -= 30;
            else if (ch is >= '\u0400' and <= '\u04FF')
            {
                cyrillic++;
                if (ch is (>= '\u0430' and <= '\u044F') or '\u0451') cyrillicLower++;
                else if (ch is (>= '\u0410' and <= '\u042F') or '\u0401') cyrillicUpper++;
                score += 3;
            }
            else if (ch is >= '\u3040' and <= '\u30FF') { kana++; score += 11; }
            else if (ch is >= '\uAC00' and <= '\uD7AF') { hangul++; score += 9; }
            else if (ch is >= '\u4E00' and <= '\u9FFF') { cjk++; score += 8; }
            else if (ch is >= '\u00C0' and <= '\u00FF') { highLatin++; score += 1; }
            else if (ch is (>= '\uFF61' and <= '\uFF9F') or (>= '\u0080' and <= '\u00BF')) score -= 2;
        }

        switch (charsetName)
        {
            case "windows-1251" when cyrillic > 0: score += cyrillicLower >= cyrillicUpper ? 25 : -25; break;
            case "Shift_JIS" when kana > 0 && hangul == 0: score += 45; break;
            case "GBK" when cjk > 0 && kana == 0 && hangul == 0: score += 30; break;
            case "EUC-KR" when hangul > 0 && hangul >= cjk * 2: score += 35; break;
            case "windows-1252" when highLatin > 0 && cjk == 0 && cyrillic == 0 && kana == 0: score += 5; break;
        }
        return score;
    }

    public static CueSheet ParseFile(string path, double audioDuration = -1.0) =>
        ParseBytes(File.ReadAllBytes(path), audioDuration);

    public static CueSheet ParseBytes(byte[] bytes, double audioDuration = -1.0)
    {
        var (text, enc) = DecodeWithEncodingFallback(bytes);
        return Parse(text, audioDuration, enc);
    }

    public static CueSheet Parse(string content, double audioDuration = -1.0, string encoding = "UTF-8")
    {
        string albumTitle = "";
        string albumPerformer = "";
        string currentFile = "";
        bool inTrack = false;
        int trackNum = 0;
        string trackTitle = "";
        string trackPerformer = "";
        double trackStart = -1.0;
        var raw = new List<CueTrack>();

        void Flush()
        {
            if (inTrack && trackStart >= 0.0)
            {
                raw.Add(new CueTrack(
                    trackNum,
                    string.IsNullOrWhiteSpace(trackTitle) ? $"Track {trackNum:D2}" : trackTitle,
                    string.IsNullOrWhiteSpace(trackPerformer) ? albumPerformer : trackPerformer,
                    currentFile,
                    trackStart));
            }
            trackTitle = "";
            trackPerformer = "";
            trackStart = -1.0;
        }

        foreach (string rawLine in content.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            string line = rawLine.Trim();
            if (line.Length == 0) continue;
            string upper = line.ToUpperInvariant();

            if (upper.StartsWith("FILE ", StringComparison.Ordinal))
            {
                Flush();
                inTrack = false;
                var q = QuotedRegex().Match(line);
                currentFile = q.Success ? q.Groups[1].Value : line[5..].Split(' ')[0];
            }
            else if (TrackRegex().Match(line) is { Success: true } tm)
            {
                Flush();
                inTrack = true;
                trackNum = int.TryParse(tm.Groups[1].Value, out int n) ? n : raw.Count + 1;
            }
            else if (upper.StartsWith("TITLE ", StringComparison.Ordinal))
            {
                string val = ExtractValue(line);
                if (inTrack) trackTitle = val;
                else albumTitle = val;
            }
            else if (upper.StartsWith("PERFORMER ", StringComparison.Ordinal))
            {
                string val = ExtractValue(line);
                if (inTrack) trackPerformer = val;
                else albumPerformer = val;
            }
            else if (inTrack && upper.StartsWith("INDEX ", StringComparison.Ordinal))
            {
                var im = IndexRegex().Match(line);
                if (!im.Success) continue;
                int idx = int.Parse(im.Groups[1].Value);
                if (idx == 1 || (idx == 0 && trackStart < 0))
                {
                    double mm = double.Parse(im.Groups[2].Value);
                    double ss = double.Parse(im.Groups[3].Value);
                    double ff = double.Parse(im.Groups[4].Value);
                    trackStart = mm * 60.0 + ss + ff / 75.0;
                }
            }
        }
        Flush();

        var resolved = new List<CueTrack>(raw.Count);
        for (int i = 0; i < raw.Count; i++)
        {
            var t = raw[i];
            CueTrack? nextSame = i + 1 < raw.Count && string.Equals(raw[i + 1].FileName, t.FileName, StringComparison.OrdinalIgnoreCase)
                ? raw[i + 1]
                : null;
            double endTime = nextSame is not null
                ? nextSame.StartTime
                : audioDuration > t.StartTime ? audioDuration : -1.0;
            resolved.Add(t with { EndTime = endTime });
        }

        return new CueSheet(albumTitle, albumPerformer, resolved, encoding);
    }

    private static string ExtractValue(string line)
    {
        var q = QuotedRegex().Match(line);
        if (q.Success) return q.Groups[1].Value.Trim();
        int sp = line.IndexOf(' ');
        return sp >= 0 ? line[(sp + 1)..].Trim() : string.Empty;
    }

    /// <summary>Builds a recursive folder tree preserving the exact directory layout of local tracks.</summary>
    public static LocalFolderNode BuildFolderTree(IEnumerable<LocalTrack> tracks)
    {
        var root = new MutableNode("Folders", "");
        foreach (var track in tracks)
        {
            var parts = track.FolderPath
                .Replace('\\', '/')
                .Split('/', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
            var cursor = root;
            string built = "";
            foreach (string part in parts)
            {
                built = built.Length == 0 ? part : $"{built}/{part}";
                if (!cursor.Dirs.TryGetValue(part, out var next))
                {
                    next = new MutableNode(part, built);
                    cursor.Dirs[part] = next;
                }
                cursor = next;
            }
            cursor.Songs.Add(track);
        }
        return root.Freeze();
    }

    private sealed class MutableNode(string name, string path)
    {
        public string Name { get; } = name;
        public string Path { get; } = path;
        public SortedDictionary<string, MutableNode> Dirs { get; } = new(StringComparer.OrdinalIgnoreCase);
        public List<LocalTrack> Songs { get; } = [];

        public LocalFolderNode Freeze() => new(
            Name,
            Path,
            Dirs.Values.Select(d => d.Freeze()).ToList(),
            Songs.OrderBy(s => s.CueStartTime).ThenBy(s => s.Title, StringComparer.OrdinalIgnoreCase).ToList());
    }
}
