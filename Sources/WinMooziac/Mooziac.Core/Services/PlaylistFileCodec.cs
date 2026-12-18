using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Xml.Linq;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services;

public enum PlaylistCodecErrorKind
{
    UnsupportedFormat,
    InvalidPlaylist,
    UnsupportedVersion
}

public sealed class PlaylistCodecException : Exception
{
    public PlaylistCodecErrorKind Kind { get; }
    public int? UnsupportedVersionNumber { get; }

    public PlaylistCodecException(PlaylistCodecErrorKind kind, string message, int? version = null)
        : base(message)
    {
        Kind = kind;
        UnsupportedVersionNumber = version;
    }
}

/// <summary>
/// Universal Playlist Import & Export Codec.
/// Supports Mooziac JSON (v1) & M3U/M3U8 export/import plus universal import for
/// .pls, .xspf, .csv (Spotify/Exportify/Soundiiz/TuneMyMusic), generic .json, and .txt.
/// </summary>
public static class PlaylistFileCodec
{
    public enum Format
    {
        M3u8,
        Json
    }

    public sealed record Track(
        [property: JsonPropertyName("path")] string Path,
        [property: JsonPropertyName("title")] string Title = "",
        [property: JsonPropertyName("artist")] string Artist = "",
        [property: JsonPropertyName("ytVideoId")] string? YtVideoId = null);

    public sealed record Document(
        [property: JsonPropertyName("name")] string Name,
        [property: JsonPropertyName("tracks")] IReadOnlyList<Track> Tracks,
        [property: JsonPropertyName("version")] int Version = 1);

    public sealed record DecodedDocument(Document Document, int SkippedEntryCount);

    private sealed class StrictJsonDocument
    {
        [JsonPropertyName("version")] public int? Version { get; set; }
        [JsonPropertyName("name")] public string? Name { get; set; }
        [JsonPropertyName("tracks")] public List<Track>? Tracks { get; set; }
    }

    private static readonly JsonSerializerOptions WriteOptions = new()
    {
        WriteIndented = true,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    public static byte[] Encode(Document document, Format format)
    {
        if (format == Format.Json)
        {
            var payload = new
            {
                name = document.Name,
                tracks = document.Tracks,
                version = 1
            };
            return Encoding.UTF8.GetBytes(JsonSerializer.Serialize(payload, WriteOptions));
        }

        var sb = new StringBuilder();
        sb.Append("#EXTM3U\n");
        sb.Append("#PLAYLIST:").Append(SingleLine(document.Name)).Append('\n');
        foreach (var track in document.Tracks)
        {
            string targetPath = string.IsNullOrEmpty(track.Path) && !string.IsNullOrEmpty(track.YtVideoId)
                ? $"https://music.youtube.com/watch?v={track.YtVideoId}"
                : track.Path;

            if (targetPath.Contains('\n') || targetPath.Contains('\r'))
            {
                throw new PlaylistCodecException(
                    PlaylistCodecErrorKind.InvalidPlaylist,
                    "The playlist file is invalid. M3U cannot represent a track path containing a newline.");
            }

            string displayName = !string.IsNullOrEmpty(track.Title) && !string.IsNullOrEmpty(track.Artist)
                ? $"{track.Artist} - {track.Title}"
                : !string.IsNullOrEmpty(track.Title)
                    ? track.Title
                    : System.IO.Path.GetFileName(targetPath);

            sb.Append("#EXTINF:-1,").Append(SingleLine(displayName)).Append('\n');
            sb.Append(targetPath).Append('\n');
        }

        return Encoding.UTF8.GetBytes(sb.ToString());
    }

    public static DecodedDocument Decode(byte[] data, string sourceFilePath)
    {
        string ext = System.IO.Path.GetExtension(sourceFilePath).ToLowerInvariant();
        string baseDir = System.IO.Path.GetDirectoryName(sourceFilePath) ?? string.Empty;
        string defaultName = System.IO.Path.GetFileNameWithoutExtension(sourceFilePath);

        return ext switch
        {
            ".json" => DecodeJson(data, baseDir, defaultName),
            ".m3u" or ".m3u8" => DecodeM3u(data, baseDir, defaultName),
            ".pls" => DecodePls(data, baseDir, defaultName),
            ".xspf" => DecodeXspf(data, baseDir, defaultName),
            ".csv" => DecodeCsv(data, defaultName),
            ".txt" => DecodeTxt(data, baseDir, defaultName),
            _ => throw new PlaylistCodecException(
                PlaylistCodecErrorKind.UnsupportedFormat,
                "Choose an M3U, M3U8, PLS, XSPF, CSV, TXT, or JSON playlist file.")
        };
    }

    private static DecodedDocument DecodeJson(byte[] data, string baseDir, string defaultName)
    {
        using JsonDocument jdoc = ParseJsonOrThrow(data);
        if (jdoc.RootElement.ValueKind == JsonValueKind.Array)
        {
            return DecodeGenericJsonArray(jdoc.RootElement, baseDir, defaultName);
        }

        if (jdoc.RootElement.ValueKind != JsonValueKind.Object)
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. Check the JSON syntax and required fields.");
        }

        if (jdoc.RootElement.TryGetProperty("version", out var verEl))
        {
            if (verEl.ValueKind != JsonValueKind.Number || !verEl.TryGetInt32(out int version))
            {
                throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. Check the JSON syntax and required fields.");
            }
            if (version != 1)
            {
                throw new PlaylistCodecException(PlaylistCodecErrorKind.UnsupportedVersion, $"This playlist uses an unsupported JSON format version ({version}).", version);
            }

            StrictJsonDocument? strict;
            try
            {
                strict = JsonSerializer.Deserialize<StrictJsonDocument>(data);
            }
            catch
            {
                throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. Check the JSON syntax and required fields.");
            }

            if (strict is null || string.IsNullOrWhiteSpace(strict.Name) || strict.Tracks is null)
            {
                throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. The playlist name is missing.");
            }

            return NormalizeTrackList(strict.Name, strict.Tracks, baseDir);
        }

        // Generic JSON object (e.g. Limusic / Kaset / exported playlist JSON with items/tracks/songs)
        string name = GetOptionalString(jdoc.RootElement, "name", "title", "playlistName") ?? defaultName;
        if (string.IsNullOrWhiteSpace(name)) name = "Imported Playlist";

        foreach (string arrayProp in new[] { "tracks", "items", "songs", "entries" })
        {
            if (jdoc.RootElement.TryGetProperty(arrayProp, out var arrEl) && arrEl.ValueKind == JsonValueKind.Array)
            {
                return DecodeGenericJsonArray(arrEl, baseDir, name);
            }
        }

        throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. Check the JSON syntax and required fields.");
    }

    private static DecodedDocument DecodeGenericJsonArray(JsonElement array, string baseDir, string playlistName)
    {
        var tracks = new List<Track>();
        int skipped = 0;

        foreach (var item in array.EnumerateArray())
        {
            if (item.ValueKind == JsonValueKind.String)
            {
                string val = item.GetString() ?? "";
                if (TryResolveEntry(val, "", "", null, baseDir, out var t))
                    tracks.Add(t);
                else
                    skipped++;
                continue;
            }

            if (item.ValueKind != JsonValueKind.Object)
            {
                skipped++;
                continue;
            }

            string title = GetOptionalString(item, "title", "name", "trackName", "song") ?? "";
            string artist = GetOptionalString(item, "artist", "artistName", "channel", "author") ?? "";
            string path = GetOptionalString(item, "path", "url", "filePath", "uri") ?? "";
            string? vid = GetOptionalString(item, "ytVideoId", "videoId", "id");
            if (vid is not null && !StringHelpers.IsValidYouTubeVideoId(vid)) vid = null;

            if (TryResolveEntry(path, title, artist, vid, baseDir, out var resolved))
            {
                tracks.Add(resolved);
            }
            else if (!string.IsNullOrWhiteSpace(title))
            {
                tracks.Add(new Track("", title.Trim(), artist.Trim(), vid));
            }
            else
            {
                skipped++;
            }
        }

        return new DecodedDocument(new Document(playlistName, tracks), skipped);
    }

    private static DecodedDocument NormalizeTrackList(string name, IReadOnlyList<Track> inputTracks, string baseDir)
    {
        var tracks = new List<Track>();
        int skipped = 0;

        foreach (var track in inputTracks)
        {
            if (TryResolveEntry(track.Path, track.Title, track.Artist, track.YtVideoId, baseDir, out var resolved))
            {
                tracks.Add(resolved);
            }
            else
            {
                skipped++;
            }
        }

        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static DecodedDocument DecodeM3u(byte[] data, string baseDir, string defaultName)
    {
        string text = DecodeStrictUtf8(data, "M3U playlists must be UTF-8 text.");
        if (text.StartsWith('\uFEFF')) text = text[1..];

        string name = string.Empty;
        string pendingTitle = string.Empty;
        var tracks = new List<Track>();
        int skipped = 0;

        foreach (string rawLine in text.Split('\n'))
        {
            string line = rawLine.TrimEnd('\r');
            string trimmed = line.Trim();
            if (string.IsNullOrEmpty(trimmed)) continue;

            if (trimmed.StartsWith("#PLAYLIST:", StringComparison.Ordinal))
            {
                name = trimmed["#PLAYLIST:".Length..].Trim();
                continue;
            }

            if (trimmed.StartsWith("#EXTINF:", StringComparison.Ordinal))
            {
                int commaIdx = trimmed.IndexOf(',');
                pendingTitle = commaIdx >= 0 ? trimmed[(commaIdx + 1)..].Trim() : string.Empty;
                continue;
            }

            if (trimmed.StartsWith('#')) continue;

            if (TryExtractYouTubeEntry(line, out string ytUrl, out string vid))
            {
                tracks.Add(new Track(ytUrl, pendingTitle, "", vid));
            }
            else if (TryResolveLocalPath(line, baseDir, out string localPath))
            {
                tracks.Add(new Track(localPath, pendingTitle));
            }
            else
            {
                skipped++;
            }

            pendingTitle = string.Empty;
        }

        if (string.IsNullOrEmpty(name))
        {
            name = !string.IsNullOrWhiteSpace(defaultName) ? defaultName : System.IO.Path.GetFileName(baseDir);
        }

        if (string.IsNullOrWhiteSpace(name))
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. The playlist name is missing.");
        }

        if (tracks.Count == 0 && skipped == 0)
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. No local track entries were found.");
        }

        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static DecodedDocument DecodePls(byte[] data, string baseDir, string defaultName)
    {
        string text = DecodeStrictUtf8(data, "PLS playlists must be UTF-8 text.");
        var files = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var titles = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        foreach (string rawLine in text.Split('\n'))
        {
            string line = rawLine.Trim();
            int eq = line.IndexOf('=');
            if (eq <= 0) continue;
            string key = line[..eq].Trim();
            string val = line[(eq + 1)..].Trim();

            if (key.StartsWith("File", StringComparison.OrdinalIgnoreCase))
                files[key[4..]] = val;
            else if (key.StartsWith("Title", StringComparison.OrdinalIgnoreCase))
                titles[key[5..]] = val;
        }

        var tracks = new List<Track>();
        int skipped = 0;
        foreach (var kv in files.OrderBy(k => int.TryParse(k.Key, out int n) ? n : int.MaxValue))
        {
            titles.TryGetValue(kv.Key, out string? title);
            if (TryResolveEntry(kv.Value, title ?? "", "", null, baseDir, out var t))
                tracks.Add(t);
            else
                skipped++;
        }

        string name = string.IsNullOrWhiteSpace(defaultName) ? "Imported PLS" : defaultName;
        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static DecodedDocument DecodeXspf(byte[] data, string baseDir, string defaultName)
    {
        string text = DecodeStrictUtf8(data, "XSPF playlists must be UTF-8 text.");
        XDocument xdoc;
        try
        {
            xdoc = XDocument.Parse(text);
        }
        catch
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The XSPF XML file is invalid.");
        }

        string? xspfTitle = xdoc.Root?.Elements().FirstOrDefault(e => e.Name.LocalName == "title")?.Value?.Trim();
        string name = !string.IsNullOrWhiteSpace(xspfTitle) ? xspfTitle : (string.IsNullOrWhiteSpace(defaultName) ? "Imported XSPF" : defaultName);

        var tracks = new List<Track>();
        int skipped = 0;
        foreach (var trackEl in xdoc.Descendants().Where(e => e.Name.LocalName == "track"))
        {
            string title = trackEl.Elements().FirstOrDefault(e => e.Name.LocalName == "title")?.Value?.Trim() ?? "";
            string artist = trackEl.Elements().FirstOrDefault(e => e.Name.LocalName == "creator")?.Value?.Trim() ?? "";
            string loc = trackEl.Elements().FirstOrDefault(e => e.Name.LocalName == "location")?.Value?.Trim() ?? "";

            if (TryResolveEntry(loc, title, artist, null, baseDir, out var resolved))
                tracks.Add(resolved);
            else if (!string.IsNullOrEmpty(title))
                tracks.Add(new Track("", title, artist));
            else
                skipped++;
        }

        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static DecodedDocument DecodeCsv(byte[] data, string defaultName)
    {
        string text = DecodeStrictUtf8(data, "CSV playlists must be UTF-8 text.").TrimStart('\uFEFF');
        var lines = text.Split('\n').Select(l => l.TrimEnd('\r')).Where(l => !string.IsNullOrWhiteSpace(l)).ToList();
        if (lines.Count < 2)
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "CSV playlist has no track rows.");
        }

        var headers = ParseCsvRow(lines[0]).Select(h => h.Trim().ToLowerInvariant()).ToList();
        int titleIdx = FindHeader(headers, "track name", "title", "song", "name", "track");
        int artistIdx = FindHeader(headers, "artist name(s)", "artist(s)", "artist", "artists", "channel");
        int urlIdx = FindHeader(headers, "url", "youtube url", "link", "track uri");

        var tracks = new List<Track>();
        int skipped = 0;
        for (int i = 1; i < lines.Count; i++)
        {
            var cols = ParseCsvRow(lines[i]);
            string title = titleIdx >= 0 && titleIdx < cols.Count ? cols[titleIdx].Trim() : "";
            string artist = artistIdx >= 0 && artistIdx < cols.Count ? cols[artistIdx].Trim() : "";
            string url = urlIdx >= 0 && urlIdx < cols.Count ? cols[urlIdx].Trim() : "";

            if (TryExtractYouTubeEntry(url, out string ytUrl, out string vid))
            {
                tracks.Add(new Track(ytUrl, title, artist, vid));
            }
            else if (!string.IsNullOrEmpty(title))
            {
                tracks.Add(new Track("", title, artist));
            }
            else
            {
                skipped++;
            }
        }

        string name = string.IsNullOrWhiteSpace(defaultName) ? "Imported CSV" : defaultName;
        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static DecodedDocument DecodeTxt(byte[] data, string baseDir, string defaultName)
    {
        string text = DecodeStrictUtf8(data, "Text playlists must be UTF-8 text.").TrimStart('\uFEFF');
        var tracks = new List<Track>();
        int skipped = 0;

        foreach (string rawLine in text.Split('\n'))
        {
            string line = rawLine.Trim();
            if (string.IsNullOrEmpty(line) || line.StartsWith('#')) continue;

            if (TryExtractYouTubeEntry(line, out string ytUrl, out string vid))
            {
                tracks.Add(new Track(ytUrl, "", "", vid));
            }
            else if (TryResolveLocalPath(line, baseDir, out string localPath) &&
                     (line.Contains('/') || line.Contains('\\') || line.StartsWith("file:", StringComparison.OrdinalIgnoreCase)))
            {
                tracks.Add(new Track(localPath));
            }
            else
            {
                int sep = line.IndexOf(" - ", StringComparison.Ordinal);
                if (sep > 0)
                {
                    string left = line[..sep].Trim();
                    string right = line[(sep + 3)..].Trim();
                    tracks.Add(new Track("", left, right));
                }
                else if (!string.IsNullOrEmpty(line))
                {
                    tracks.Add(new Track("", line, ""));
                }
                else
                {
                    skipped++;
                }
            }
        }

        string name = string.IsNullOrWhiteSpace(defaultName) ? "Imported Playlist" : defaultName;
        return new DecodedDocument(new Document(name, tracks), skipped);
    }

    private static bool TryResolveEntry(string rawPath, string title, string artist, string? ytVideoId, string baseDir, out Track track)
    {
        if (!string.IsNullOrEmpty(ytVideoId) && StringHelpers.IsValidYouTubeVideoId(ytVideoId))
        {
            string resolvedPath = string.IsNullOrEmpty(rawPath) ? $"https://music.youtube.com/watch?v={ytVideoId}" : rawPath;
            track = new Track(resolvedPath, title, artist, ytVideoId);
            return true;
        }

        if (TryExtractYouTubeEntry(rawPath, out string ytUrl, out string extractedVid))
        {
            track = new Track(ytUrl, title, artist, extractedVid);
            return true;
        }

        if (TryResolveLocalPath(rawPath, baseDir, out string localPath))
        {
            track = new Track(localPath, title, artist);
            return true;
        }

        track = default!;
        return false;
    }

    private static bool TryExtractYouTubeEntry(string value, out string url, out string videoId)
    {
        url = string.Empty;
        videoId = string.Empty;
        string trimmed = value.Trim();
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return false;
        string scheme = uri.Scheme.ToLowerInvariant();
        if (scheme != "http" && scheme != "https") return false;
        string host = uri.Host.ToLowerInvariant();
        if (!host.Contains("youtube.com", StringComparison.Ordinal) && !host.Contains("youtu.be", StringComparison.Ordinal))
            return false;

        if (host.Contains("youtu.be", StringComparison.Ordinal))
        {
            string candidate = uri.AbsolutePath.Trim('/');
            if (StringHelpers.IsValidYouTubeVideoId(candidate))
            {
                url = trimmed;
                videoId = candidate;
                return true;
            }
        }

        foreach (string pair in uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            int eq = pair.IndexOf('=');
            if (eq > 0 && pair[..eq] == "v")
            {
                string candidate = Uri.UnescapeDataString(pair[(eq + 1)..]);
                if (StringHelpers.IsValidYouTubeVideoId(candidate))
                {
                    url = trimmed;
                    videoId = candidate;
                    return true;
                }
            }
        }

        return false;
    }

    private static bool TryResolveLocalPath(string value, string baseDir, out string resolvedPath)
    {
        resolvedPath = string.Empty;
        string trimmed = value.Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;

        if (Uri.TryCreate(trimmed, UriKind.Absolute, out var uri))
        {
            if (uri.IsFile)
            {
                resolvedPath = uri.LocalPath;
                return true;
            }

            // On Windows, Unix-like "/Music/..." fails Uri.TryCreate(Absolute) or has no drive; non-file schemes like https:// are rejected
            return false;
        }

        if (trimmed.StartsWith('/') || trimmed.StartsWith('\\'))
        {
            // Preserve leading-slash portable paths consistently across platforms
            resolvedPath = NormalizeRelativeSegments(trimmed.Replace('\\', '/'));
            return true;
        }

        if (string.IsNullOrEmpty(baseDir))
        {
            resolvedPath = trimmed;
            return true;
        }

        if (baseDir.StartsWith('/') || (baseDir.StartsWith('\\') && !baseDir.StartsWith(@"\\", StringComparison.Ordinal)))
        {
            resolvedPath = NormalizeRelativeSegments(baseDir.Replace('\\', '/').TrimEnd('/') + "/" + trimmed.Replace('\\', '/'));
            return true;
        }

        resolvedPath = System.IO.Path.GetFullPath(System.IO.Path.Combine(baseDir, trimmed));
        return true;
    }

    private static string NormalizeRelativeSegments(string unixPath)
    {
        var stack = new List<string>();
        foreach (string seg in unixPath.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (seg == ".") continue;
            if (seg == "..")
            {
                if (stack.Count > 0) stack.RemoveAt(stack.Count - 1);
                continue;
            }
            stack.Add(seg);
        }
        return "/" + string.Join('/', stack);
    }

    private static JsonDocument ParseJsonOrThrow(byte[] data)
    {
        try
        {
            return JsonDocument.Parse(data);
        }
        catch
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, "The playlist file is invalid. Check the JSON syntax and required fields.");
        }
    }

    private static string DecodeStrictUtf8(byte[] data, string errorMessage)
    {
        try
        {
            var utf8 = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
            return utf8.GetString(data);
        }
        catch
        {
            throw new PlaylistCodecException(PlaylistCodecErrorKind.InvalidPlaylist, errorMessage);
        }
    }

    private static string? GetOptionalString(JsonElement obj, params string[] keys)
    {
        foreach (string key in keys)
        {
            if (obj.TryGetProperty(key, out var val) && val.ValueKind == JsonValueKind.String)
                return val.GetString();
        }
        return null;
    }

    private static int FindHeader(List<string> headers, params string[] candidates)
    {
        foreach (string candidate in candidates)
        {
            int idx = headers.IndexOf(candidate);
            if (idx >= 0) return idx;
        }
        return -1;
    }

    private static List<string> ParseCsvRow(string line)
    {
        var cols = new List<string>();
        var current = new StringBuilder();
        bool inQuotes = false;

        for (int i = 0; i < line.Length; i++)
        {
            char c = line[i];
            if (inQuotes)
            {
                if (c == '"' && i + 1 < line.Length && line[i + 1] == '"')
                {
                    current.Append('"');
                    i++;
                }
                else if (c == '"')
                {
                    inQuotes = false;
                }
                else
                {
                    current.Append(c);
                }
            }
            else if (c == '"')
            {
                inQuotes = true;
            }
            else if (c == ',')
            {
                cols.Add(current.ToString());
                current.Clear();
            }
            else
            {
                current.Append(c);
            }
        }
        cols.Add(current.ToString());
        return cols;
    }

    private static string SingleLine(string value) =>
        value.Replace('\r', ' ').Replace('\n', ' ');
}
