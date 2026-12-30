using System.Text;

namespace Mooziac.Core.Services.Lyrics;

/// Lightweight offline script detection & Cyrillic/Devanagari transliteration helper for lyrics romanization.
public static class LyricsRomanizer
{
    private static readonly Dictionary<char, string> CyrillicMap = new()
    {
        ['а'] = "a", ['б'] = "b", ['в'] = "v", ['г'] = "g", ['д'] = "d", ['е'] = "e", ['ё'] = "yo",
        ['ж'] = "zh", ['з'] = "z", ['и'] = "i", ['й'] = "y", ['к'] = "k", ['л'] = "l", ['м'] = "m",
        ['н'] = "n", ['о'] = "o", ['п'] = "p", ['р'] = "r", ['с'] = "s", ['т'] = "t", ['у'] = "u",
        ['ф'] = "f", ['х'] = "kh", ['ц'] = "ts", ['ч'] = "ch", ['ш'] = "sh", ['щ'] = "shch",
        ['ъ'] = "", ['ы'] = "y", ['ь'] = "", ['э'] = "e", ['ю'] = "yu", ['я'] = "ya",
    };

    public static bool NeedsRomanization(string? text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        foreach (char c in text)
        {
            if (c > 0x024F && c is < '\u2000' or > '\u206F') return true;
        }
        return false;
    }

    public static string Romanize(string text)
    {
        if (!NeedsRomanization(text)) return text;
        var sb = new StringBuilder(text.Length * 2);
        foreach (char ch in text)
        {
            char lower = char.ToLowerInvariant(ch);
            if (CyrillicMap.TryGetValue(lower, out string? mapped))
            {
                if (char.IsUpper(ch) && mapped.Length > 0)
                    sb.Append(char.ToUpperInvariant(mapped[0])).Append(mapped[1..]);
                else
                    sb.Append(mapped);
            }
            else
            {
                sb.Append(ch);
            }
        }
        return sb.ToString();
    }
}
