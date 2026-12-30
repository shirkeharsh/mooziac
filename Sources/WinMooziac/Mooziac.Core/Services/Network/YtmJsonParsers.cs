using System.Text;
using System.Text.Json;
using Mooziac.Core.Services.Lyrics;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services.Network;

public sealed record YtmPlaylistSummary(string PlaylistId, string BrowseId, string Title);

public sealed record YtmPlaylistDetail(string PlaylistId, string Title, IReadOnlyList<YtmTrackRef> Tracks);

public sealed record YtmDirectStreamResult(
    string StreamUrl,
    int Itag,
    string MimeType,
    long? ContentLength,
    double? ApproxDurationMs,
    double? LoudnessDb,
    string? UserAgent = null);

public sealed record YtmWatchNextQueueItem(
    int Index,
    string Title,
    string Artist,
    bool IsSelected,
    string ArtworkUrl,
    string Duration,
    string VideoId);

public sealed record YtmWatchNextSnapshot(
    List<YtmWatchNextQueueItem> Items,
    List<YtmWatchNextQueueItem> AutomixItems);

/// <summary>
/// Tolerant JSON extractors for YouTube Music InnerTube responses.
/// Exact port of YTMClient.swift parsing logic.
/// </summary>
public static class YtmJsonParsers
{
    public static bool IsResponseLoggedIn(JsonElement root)
    {
        if (!root.TryGetProperty("responseContext", out var ctx) ||
            !ctx.TryGetProperty("serviceTrackingParams", out var services) ||
            services.ValueKind != JsonValueKind.Array)
        {
            return true;
        }

        foreach (var service in services.EnumerateArray())
        {
            if (service.TryGetProperty("params", out var paramsArr) && paramsArr.ValueKind == JsonValueKind.Array)
            {
                foreach (var p in paramsArr.EnumerateArray())
                {
                    string? key = p.TryGetProperty("key", out var kEl) ? kEl.GetString() : null;
                    string? val = p.TryGetProperty("value", out var vEl) ? vEl.GetString() : null;
                    if (key == "logged_in" || key == "yt_li")
                    {
                        return val == "1";
                    }
                }
            }
        }

        return true;
    }

    public static string TextFrom(JsonElement? el)
    {
        if (el is null) return string.Empty;
        var val = el.Value;
        if (val.ValueKind == JsonValueKind.String) return val.GetString() ?? string.Empty;
        if (val.ValueKind == JsonValueKind.Object)
        {
            if (val.TryGetProperty("runs", out var runs) && runs.ValueKind == JsonValueKind.Array)
            {
                var sb = new StringBuilder();
                foreach (var r in runs.EnumerateArray())
                {
                    if (r.TryGetProperty("text", out var tEl) && tEl.ValueKind == JsonValueKind.String)
                        sb.Append(tEl.GetString());
                }
                return sb.ToString();
            }
            if (val.TryGetProperty("simpleText", out var st) && st.ValueKind == JsonValueKind.String)
                return st.GetString() ?? string.Empty;
        }
        return string.Empty;
    }

    private static string ListItemTitle(JsonElement obj)
    {
        if (obj.TryGetProperty("title", out var titleEl))
        {
            string t = TextFrom(titleEl);
            if (!string.IsNullOrEmpty(t)) return t;
        }
        if (obj.TryGetProperty("flexColumns", out var cols) && cols.ValueKind == JsonValueKind.Array && cols.GetArrayLength() > 0)
        {
            var first = cols[0];
            if (first.TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var r) &&
                r.TryGetProperty("text", out var txt))
            {
                return TextFrom(txt);
            }
        }
        return string.Empty;
    }

    public static string ParsePlaylistTitle(JsonElement page)
    {
        if (page.TryGetProperty("header", out var header) && header.ValueKind == JsonValueKind.Object)
        {
            if (header.TryGetProperty("musicResponsiveHeaderRenderer", out var resp) &&
                resp.TryGetProperty("title", out var t1))
            {
                string s = TextFrom(t1);
                if (!string.IsNullOrEmpty(s)) return s;
            }
            if (header.TryGetProperty("musicEditablePlaylistDetailHeaderRenderer", out var ed) &&
                ed.TryGetProperty("header", out var ih) &&
                ih.TryGetProperty("musicResponsiveHeaderRenderer", out var r2) &&
                r2.TryGetProperty("title", out var t2))
            {
                string s = TextFrom(t2);
                if (!string.IsNullOrEmpty(s)) return s;
            }
            if (header.TryGetProperty("musicDetailHeaderRenderer", out var dh) &&
                dh.TryGetProperty("title", out var t3))
            {
                string s = TextFrom(t3);
                if (!string.IsNullOrEmpty(s)) return s;
            }
        }

        if (page.TryGetProperty("microformat", out var mf) &&
            mf.TryGetProperty("microformatDataRenderer", out var md) &&
            md.TryGetProperty("title", out var mt) &&
            mt.ValueKind == JsonValueKind.String)
        {
            string? s = mt.GetString();
            if (!string.IsNullOrEmpty(s)) return s;
        }

        string? first = FindFirstString(page, "title", null);
        return !string.IsNullOrEmpty(first) ? first : "Imported Playlist";
    }

    public static List<YtmPlaylistSummary> ParsePlaylistSummaries(JsonElement page)
    {
        var dicts = new List<JsonElement>();
        CollectObjects(page, dicts);

        var results = new List<YtmPlaylistSummary>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var dict in dicts)
        {
            string? playlistId = null;
            string? browseId = null;

            if (dict.TryGetProperty("navigationEndpoint", out var nav) &&
                nav.TryGetProperty("browseEndpoint", out var browse) &&
                browse.TryGetProperty("browseId", out var bEl) &&
                bEl.GetString() is { } b &&
                b.StartsWith("VL", StringComparison.Ordinal))
            {
                browseId = b;
                playlistId = b[2..];
            }
            else if (dict.TryGetProperty("playlistId", out var pEl) &&
                     pEl.GetString() is { } p &&
                     p.StartsWith("PL", StringComparison.Ordinal))
            {
                playlistId = p;
                browseId = "VL" + p;
            }

            if (string.IsNullOrEmpty(playlistId) || playlistId is "LM" or "SE")
                continue;

            string title = ListItemTitle(dict);
            if (string.IsNullOrEmpty(title) || !seen.Add(playlistId)) continue;

            results.Add(new YtmPlaylistSummary(playlistId, browseId ?? "VL" + playlistId, title));
        }

        return results;
    }

    public static List<YtmTrackRef> ParseTracks(JsonElement page)
    {
        var dicts = new List<JsonElement>();
        CollectObjects(page, dicts);

        var results = new List<YtmTrackRef>();
        var seen = new HashSet<string>(StringComparer.Ordinal);

        foreach (var dict in dicts)
        {
            string? videoId = null;
            if (dict.TryGetProperty("playlistItemData", out var pidData) &&
                pidData.TryGetProperty("videoId", out var v1) &&
                v1.GetString() is { Length: > 0 } s1)
            {
                videoId = s1;
            }
            else if (dict.TryGetProperty("navigationEndpoint", out var nav) &&
                     nav.TryGetProperty("watchEndpoint", out var we) &&
                     we.TryGetProperty("videoId", out var v2) &&
                     v2.GetString() is { Length: > 0 } s2)
            {
                videoId = s2;
            }
            else if (dict.TryGetProperty("videoId", out var v3) &&
                     v3.GetString() is { Length: 11 } s3)
            {
                videoId = s3;
            }
            else if (FindFirstString(dict, "videoId", null) is { Length: 11 } s4)
            {
                videoId = s4;
            }

            if (string.IsNullOrEmpty(videoId)) continue;
            string title = ListItemTitle(dict);
            if (string.IsNullOrEmpty(title) || !seen.Add(videoId)) continue;

            string artist = string.Empty;
            string album = string.Empty;
            string duration = string.Empty;

            if (dict.TryGetProperty("flexColumns", out var flexCols) && flexCols.ValueKind == JsonValueKind.Array)
            {
                int count = flexCols.GetArrayLength();
                if (count >= 2 && flexCols[1].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var col1) &&
                    col1.TryGetProperty("text", out var t1))
                {
                    string raw = TextFrom(t1);
                    if (!string.IsNullOrEmpty(raw))
                    {
                        var parts = raw.Split(" • ");
                        artist = parts[0];
                        if (parts.Length > 1) album = string.Join(" • ", parts.Skip(1));
                    }
                }
                if (count >= 3 && flexCols[2].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var col2) &&
                    col2.TryGetProperty("text", out var t2))
                {
                    duration = TextFrom(t2);
                }
            }

            if (dict.TryGetProperty("lengthText", out var lenEl))
            {
                string l = TextFrom(lenEl);
                if (!string.IsNullOrEmpty(l)) duration = l;
            }

            string artworkUrl = ExtractThumbnailUrl(dict);
            if (string.IsNullOrEmpty(artworkUrl))
                artworkUrl = $"https://i.ytimg.com/vi/{videoId}/mqdefault.jpg";

            string? setVideoId = null;
            if (dict.TryGetProperty("playlistItemData", out var pd) &&
                pd.TryGetProperty("playlistSetVideoId", out var sv1) &&
                sv1.GetString() is { Length: > 0 } svid1)
            {
                setVideoId = svid1;
            }
            else if (dict.TryGetProperty("playlistSetVideoId", out var sv2) &&
                     sv2.GetString() is { Length: > 0 } svid2)
            {
                setVideoId = svid2;
            }
            else if (dict.TryGetProperty("navigationEndpoint", out var n2) &&
                     n2.TryGetProperty("watchEndpoint", out var w2) &&
                     w2.TryGetProperty("playlistSetVideoId", out var sv3) &&
                     sv3.GetString() is { Length: > 0 } svid3)
            {
                setVideoId = svid3;
            }

            results.Add(new YtmTrackRef(videoId, title, artist, album, artworkUrl, duration, setVideoId));
        }

        return results;
    }

    public static YtmTrackRef? ParseTopTrack(JsonElement page)
    {
        if (!TryGetSearchSections(page, out var sections)) return null;

        // 1. Check musicCardShelfRenderer
        foreach (var s in sections.EnumerateArray())
        {
            if (s.TryGetProperty("musicCardShelfRenderer", out var card))
            {
                string title = card.TryGetProperty("title", out var tEl) ? TextFrom(tEl) : "";
                string subtitle = card.TryGetProperty("subtitle", out var sEl) ? TextFrom(sEl) : "";
                bool isPodcast = subtitle.Contains("Episode", StringComparison.Ordinal) ||
                                 subtitle.Contains("Podcast", StringComparison.Ordinal);

                if (!isPodcast)
                {
                    if (card.TryGetProperty("onTap", out var onTap) &&
                        onTap.TryGetProperty("watchEndpoint", out var we) &&
                        we.TryGetProperty("videoId", out var vidEl) &&
                        vidEl.GetString() is { Length: > 0 } vid)
                    {
                        return new YtmTrackRef(vid, title, subtitle, "", $"https://i.ytimg.com/vi/{vid}/hqdefault.jpg");
                    }

                    if (card.TryGetProperty("buttons", out var buttons) && buttons.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var b in buttons.EnumerateArray())
                        {
                            if (b.TryGetProperty("buttonRenderer", out var rend))
                            {
                                JsonElement nav = default;
                                bool hasNav = rend.TryGetProperty("navigationEndpoint", out nav) ||
                                              rend.TryGetProperty("command", out nav);
                                if (hasNav && nav.TryGetProperty("watchEndpoint", out var bwe) &&
                                    bwe.TryGetProperty("videoId", out var bvidEl) &&
                                    bvidEl.GetString() is { Length: > 0 } bvid)
                                {
                                    string plist = bwe.TryGetProperty("playlistId", out var plEl) ? (plEl.GetString() ?? "") : "";
                                    if (!plist.StartsWith("RD", StringComparison.Ordinal))
                                    {
                                        return new YtmTrackRef(bvid, title, subtitle, "", $"https://i.ytimg.com/vi/{bvid}/hqdefault.jpg");
                                    }
                                }
                            }
                        }
                    }
                }

                if (card.TryGetProperty("contents", out var cardContents) && cardContents.ValueKind == JsonValueKind.Array)
                {
                    foreach (var item in cardContents.EnumerateArray())
                    {
                        if (item.TryGetProperty("musicResponsiveListItemRenderer", out var r) &&
                            ExtractVideoId(r) is { } vid)
                        {
                            string itemTitle = ListItemTitle(r);
                            return new YtmTrackRef(vid, string.IsNullOrEmpty(itemTitle) ? title : itemTitle, subtitle, "",
                                $"https://i.ytimg.com/vi/{vid}/hqdefault.jpg");
                        }
                    }
                }
            }
        }

        // 2. Check general shelves
        foreach (var s in sections.EnumerateArray())
        {
            var candidates = new List<JsonElement>();
            if (s.TryGetProperty("musicShelfRenderer", out var shelf) &&
                shelf.TryGetProperty("contents", out var items) && items.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in items.EnumerateArray())
                    if (item.TryGetProperty("musicResponsiveListItemRenderer", out var r)) candidates.Add(r);
            }
            else if (s.TryGetProperty("itemSectionRenderer", out var isr) &&
                     isr.TryGetProperty("contents", out var isrItems) && isrItems.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in isrItems.EnumerateArray())
                {
                    if (item.TryGetProperty("musicResponsiveListItemRenderer", out var r))
                    {
                        candidates.Add(r);
                    }
                    else if (item.TryGetProperty("musicShelfRenderer", out var subShelf) &&
                             subShelf.TryGetProperty("contents", out var subItems) && subItems.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var sub in subItems.EnumerateArray())
                            if (sub.TryGetProperty("musicResponsiveListItemRenderer", out var sr)) candidates.Add(sr);
                    }
                }
            }

            foreach (var r in candidates)
            {
                if (ExtractVideoId(r) is { } vid)
                {
                    string title = ListItemTitle(r);
                    if (string.IsNullOrEmpty(title)) continue;
                    string artist = "";
                    if (r.TryGetProperty("flexColumns", out var cols) && cols.ValueKind == JsonValueKind.Array && cols.GetArrayLength() >= 2 &&
                        cols[1].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var col1) &&
                        col1.TryGetProperty("text", out var t1))
                    {
                        string raw = TextFrom(t1);
                        if (!string.IsNullOrEmpty(raw)) artist = raw.Split(" • ")[0];
                    }
                    return new YtmTrackRef(vid, title, artist, "", $"https://i.ytimg.com/vi/{vid}/hqdefault.jpg");
                }
            }
        }

        return null;
    }

    public static List<YtmTrackRef> ParseSearchTracks(JsonElement page, int limit)
    {
        if (limit <= 0 || !TryGetSearchSections(page, out var sections)) return [];

        var results = new List<YtmTrackRef>();
        var seen = new HashSet<string>(StringComparer.Ordinal);

        var rawItems = new List<JsonElement>();
        foreach (var section in sections.EnumerateArray())
        {
            if (section.TryGetProperty("musicShelfRenderer", out var shelf) &&
                shelf.TryGetProperty("contents", out var items) &&
                items.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in items.EnumerateArray()) rawItems.Add(item);
            }
            else if (section.TryGetProperty("musicCardShelfRenderer", out var cardShelf) &&
                     cardShelf.TryGetProperty("contents", out var cardItems) &&
                     cardItems.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in cardItems.EnumerateArray()) rawItems.Add(item);
            }
            else if (section.TryGetProperty("itemSectionRenderer", out var itemSection) &&
                     itemSection.TryGetProperty("contents", out var secItems) &&
                     secItems.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in secItems.EnumerateArray()) rawItems.Add(item);
            }
        }

        foreach (var item in rawItems)
        {
            if (!item.TryGetProperty("musicResponsiveListItemRenderer", out var renderer)) continue;
            string? videoId = ExtractVideoId(renderer);
            if (!StringHelpers.IsValidYouTubeVideoId(videoId) || !seen.Add(videoId!)) continue;

            string title = string.Empty;
            string artist = string.Empty;
            string album = string.Empty;
            if (renderer.TryGetProperty("flexColumns", out var cols) && cols.ValueKind == JsonValueKind.Array && cols.GetArrayLength() > 0)
            {
                if (cols[0].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var c0) &&
                    c0.TryGetProperty("text", out var t0))
                {
                    title = TextFrom(t0).Trim();
                }
                if (cols.GetArrayLength() > 1 &&
                    cols[1].TryGetProperty("musicResponsiveListItemFlexColumnRenderer", out var c1) &&
                    c1.TryGetProperty("text", out var t1))
                {
                    var parts = TextFrom(t1).Split(" • ");
                    artist = parts[0];
                    if (parts.Length > 1) album = string.Join(" • ", parts.Skip(1));
                }
            }

            string norm = title.ToLowerInvariant();
            if (string.IsNullOrEmpty(title) || norm is "yt music" or "youtube music") continue;

            bool isVideo = IsVideoRenderer(renderer, artist, album);
            results.Add(new YtmTrackRef(videoId!, title, artist, album, $"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg", IsVideo: isVideo));
            if (results.Count >= limit) return results;
        }

        return results;
    }

    private static readonly string[] VersionQualifiers =
    [
        "hindi", "tamil", "telugu", "punjabi", "live", "acoustic", "unplugged", "remix", "slowed", "reverb", "instrumental", "cover"
    ];

    /// <summary>Builds a dedup key that keeps distinct language/take versions separate.</summary>
    public static string BuildSongDedupKey(string? title, string? artist)
    {
        string t = (title ?? string.Empty).Trim().ToLowerInvariant();
        if (t.Length == 0) return string.Empty;
        string a = (artist ?? string.Empty).Trim().ToLowerInvariant();
        var tags = VersionQualifiers.Where(t.Contains);
        return $"{t}|{a}|{string.Join(',', tags)}";
    }

    /// <summary>Parses standard YouTube WEB search `videoRenderer` rows for fallback search.</summary>
    public static List<YtmTrackRef> ParseWebSearchTracks(JsonElement root, int limit)
    {
        var results = new List<YtmTrackRef>();
        if (limit <= 0) return results;
        var seen = new HashSet<string>(StringComparer.Ordinal);

        void Walk(JsonElement el)
        {
            if (results.Count >= limit) return;
            if (el.ValueKind == JsonValueKind.Object)
            {
                if (el.TryGetProperty("videoRenderer", out var vr) && vr.ValueKind == JsonValueKind.Object)
                {
                    string? videoId = vr.TryGetProperty("videoId", out var vidEl) ? vidEl.GetString() : null;
                    if (StringHelpers.IsValidYouTubeVideoId(videoId) && seen.Add(videoId!))
                    {
                        string title = vr.TryGetProperty("title", out var tEl) ? TextFrom(tEl).Trim() : string.Empty;
                        if (!string.IsNullOrEmpty(title))
                        {
                            string artist = string.Empty;
                            if (vr.TryGetProperty("ownerText", out var oEl)) artist = TextFrom(oEl).Trim();
                            else if (vr.TryGetProperty("shortBylineText", out var sbEl)) artist = TextFrom(sbEl).Trim();
                            results.Add(new YtmTrackRef(videoId!, title, artist, string.Empty, $"https://i.ytimg.com/vi/{videoId}/hqdefault.jpg", IsVideo: true));
                        }
                    }
                    return;
                }
                foreach (var prop in el.EnumerateObject()) Walk(prop.Value);
            }
            else if (el.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in el.EnumerateArray()) Walk(item);
            }
        }

        Walk(root);
        return results;
    }

    public static (bool IsVideo, string Query) ParseSearchCommand(string? raw)
    {
        string trimmed = (raw ?? string.Empty).Trim();
        if (!trimmed.StartsWith('/'))
            return (false, trimmed);

        string afterSlash = trimmed[1..].TrimStart();
        if (afterSlash.StartsWith("video", StringComparison.OrdinalIgnoreCase) &&
            (afterSlash.Length == 5 || char.IsWhiteSpace(afterSlash[5])))
        {
            afterSlash = afterSlash[5..].Trim();
        }
        else if (afterSlash.StartsWith("v", StringComparison.OrdinalIgnoreCase) &&
                 (afterSlash.Length == 1 || char.IsWhiteSpace(afterSlash[1])))
        {
            afterSlash = afterSlash[1..].Trim();
        }

        return (true, afterSlash.Trim());
    }

    private static bool IsVideoRenderer(JsonElement renderer, string artist, string album)
    {
        try
        {
            if (renderer.TryGetProperty("navigationEndpoint", out var nav) &&
                nav.TryGetProperty("watchEndpoint", out var we) &&
                we.TryGetProperty("watchEndpointMusicSupportedConfigs", out var cfg) &&
                cfg.TryGetProperty("watchEndpointMusicConfig", out var mcfg) &&
                mcfg.TryGetProperty("musicVideoType", out var mvt))
            {
                string typeStr = mvt.GetString() ?? "";
                if (typeStr.Contains("UGC", StringComparison.OrdinalIgnoreCase) ||
                    typeStr.Contains("OMV", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
        }
        catch { }

        string combined = $"{artist} {album}".ToLowerInvariant();
        return combined.Contains("views") || combined.Contains("video");
    }

    public static string? ContinuationToken(JsonElement page)
    {
        var dicts = new List<JsonElement>();
        CollectObjects(page, dicts);
        foreach (var dict in dicts)
        {
            bool hasMarker = (dict.TryGetProperty("commandName", out var cn) && cn.GetString() == "continuation") ||
                             dict.TryGetProperty("token", out _);
            if (!hasMarker) continue;

            if (dict.TryGetProperty("continuationCommand", out var cmd) &&
                cmd.TryGetProperty("token", out var tok1) &&
                tok1.GetString() is { Length: > 0 } t1)
            {
                return t1;
            }
            if (dict.TryGetProperty("token", out var tok2) &&
                tok2.GetString() is { Length: > 0 } t2)
            {
                return t2;
            }
        }
        return null;
    }

    public static string? ExtractLyricsBrowseId(JsonElement root)
    {
        if (root.ValueKind == JsonValueKind.Object)
        {
            if (root.TryGetProperty("browseEndpoint", out var be) &&
                be.TryGetProperty("browseEndpointContextSupportedConfigs", out var cfgs) &&
                cfgs.TryGetProperty("browseEndpointContextMusicConfig", out var mcfg) &&
                mcfg.TryGetProperty("pageType", out var pt) &&
                pt.GetString() == "MUSIC_PAGE_TYPE_TRACK_LYRICS" &&
                be.TryGetProperty("browseId", out var bid))
            {
                return bid.GetString();
            }

            foreach (var prop in root.EnumerateObject())
            {
                string? found = ExtractLyricsBrowseId(prop.Value);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        else if (root.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in root.EnumerateArray())
            {
                string? found = ExtractLyricsBrowseId(item);
                if (!string.IsNullOrEmpty(found)) return found;
            }
        }
        return null;
    }

    public static List<LrcLine> ParseTimedLyrics(JsonElement root)
    {
        var lines = new List<LrcLine>();
        SearchTimed(root, lines);
        return lines;
    }

    private static void SearchTimed(JsonElement node, List<LrcLine> lines)
    {
        if (lines.Count > 0) return;
        if (node.ValueKind == JsonValueKind.Object)
        {
            if (node.TryGetProperty("timedLyricsData", out var list) && list.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in list.EnumerateArray())
                {
                    if (!item.TryGetProperty("lyricLine", out var txtEl) ||
                        txtEl.GetString() is not { Length: > 0 } text ||
                        !item.TryGetProperty("cueRange", out var cue) ||
                        !cue.TryGetProperty("startTimeMilliseconds", out var startEl) ||
                        !double.TryParse(startEl.GetString(), out double startMs))
                    {
                        continue;
                    }

                    double? endSec = null;
                    if (cue.TryGetProperty("endTimeMilliseconds", out var endEl) &&
                        double.TryParse(endEl.GetString(), out double endMs))
                    {
                        endSec = endMs / 1000.0;
                    }
                    lines.Add(new LrcLine(startMs / 1000.0, text, endSec));
                }
                if (lines.Count > 0) return;
            }

            foreach (var prop in node.EnumerateObject())
            {
                SearchTimed(prop.Value, lines);
                if (lines.Count > 0) return;
            }
        }
        else if (node.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in node.EnumerateArray())
            {
                SearchTimed(item, lines);
                if (lines.Count > 0) return;
            }
        }
    }

    public static string? FindFirstString(JsonElement node, string key, string? prefix)
    {
        if (node.ValueKind == JsonValueKind.Object)
        {
            if (node.TryGetProperty(key, out var val) && val.ValueKind == JsonValueKind.String)
            {
                string? s = val.GetString();
                if (s is not null && (prefix is null || s.StartsWith(prefix, StringComparison.Ordinal)))
                    return s;
            }
            foreach (var prop in node.EnumerateObject())
            {
                string? found = FindFirstString(prop.Value, key, prefix);
                if (found is not null) return found;
            }
        }
        else if (node.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in node.EnumerateArray())
            {
                string? found = FindFirstString(item, key, prefix);
                if (found is not null) return found;
            }
        }
        return null;
    }

    private static bool TryGetSearchSections(JsonElement page, out JsonElement sections)
    {
        sections = default;
        if (!page.TryGetProperty("contents", out var contents) ||
            !contents.TryGetProperty("tabbedSearchResultsRenderer", out var tabbed) ||
            !tabbed.TryGetProperty("tabs", out var tabs) ||
            tabs.ValueKind != JsonValueKind.Array ||
            tabs.GetArrayLength() == 0)
        {
            return false;
        }

        var firstTab = tabs[0];
        if (!firstTab.TryGetProperty("tabRenderer", out var tr) ||
            !tr.TryGetProperty("content", out var tc) ||
            !tc.TryGetProperty("sectionListRenderer", out var slr) ||
            !slr.TryGetProperty("contents", out sections) ||
            sections.ValueKind != JsonValueKind.Array)
        {
            return false;
        }

        return true;
    }

    private static string? ExtractVideoId(JsonElement dict)
    {
        if (dict.TryGetProperty("playlistItemData", out var pd) &&
            pd.TryGetProperty("videoId", out var v1) &&
            v1.GetString() is { Length: > 0 } s1)
            return s1;

        if (dict.TryGetProperty("overlay", out var ov) &&
            ov.TryGetProperty("musicItemThumbnailOverlayRenderer", out var to) &&
            to.TryGetProperty("content", out var c) &&
            c.TryGetProperty("musicPlayButtonRenderer", out var pb) &&
            pb.TryGetProperty("playNavigationEndpoint", out var pne) &&
            pne.TryGetProperty("watchEndpoint", out var we) &&
            we.TryGetProperty("videoId", out var v2) &&
            v2.GetString() is { Length: > 0 } s2)
            return s2;

        if (dict.TryGetProperty("navigationEndpoint", out var nav) &&
            nav.TryGetProperty("watchEndpoint", out var w2) &&
            w2.TryGetProperty("videoId", out var v3) &&
            v3.GetString() is { Length: > 0 } s3)
            return s3;

        if (dict.TryGetProperty("videoId", out var v4) &&
            v4.GetString() is { Length: 11 } s4)
            return s4;

        return null;
    }

    private static string ExtractThumbnailUrl(JsonElement dict)
    {
        if (!dict.TryGetProperty("thumbnail", out var thumb)) return string.Empty;
        if (thumb.TryGetProperty("thumbnails", out var direct) && direct.ValueKind == JsonValueKind.Array && direct.GetArrayLength() > 0)
        {
            var last = direct[direct.GetArrayLength() - 1];
            if (last.TryGetProperty("url", out var u)) return u.GetString() ?? string.Empty;
        }
        if (thumb.TryGetProperty("musicThumbnailRenderer", out var mtr) &&
            mtr.TryGetProperty("thumbnail", out var nt) &&
            nt.TryGetProperty("thumbnails", out var nested) &&
            nested.ValueKind == JsonValueKind.Array && nested.GetArrayLength() > 0)
        {
            var last = nested[nested.GetArrayLength() - 1];
            if (last.TryGetProperty("url", out var u)) return u.GetString() ?? string.Empty;
        }
        return string.Empty;
    }

    private static void CollectObjects(JsonElement node, List<JsonElement> result)
    {
        if (node.ValueKind == JsonValueKind.Object)
        {
            result.Add(node);
            foreach (var prop in node.EnumerateObject()) CollectObjects(prop.Value, result);
        }
        else if (node.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in node.EnumerateArray()) CollectObjects(item, result);
        }
    }

    public static YtmWatchNextSnapshot ParseWatchNextQueue(JsonElement root)
    {
        var items = new List<YtmWatchNextQueueItem>();
        var automix = new List<YtmWatchNextQueueItem>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var objects = new List<JsonElement>();
        CollectObjects(root, objects);

        foreach (var obj in objects)
        {
            if (obj.TryGetProperty("playlistPanelVideoRenderer", out var pvr) && pvr.ValueKind == JsonValueKind.Object)
            {
                AddWatchNextQueueEntry(pvr, items, seen);
            }
            if (obj.TryGetProperty("automixPreviewVideoRenderer", out var am) && am.ValueKind == JsonValueKind.Object)
            {
                if (am.TryGetProperty("content", out var cont) &&
                    cont.TryGetProperty("automixPlaylistVideoRenderer", out var apvr) &&
                    apvr.ValueKind == JsonValueKind.Object)
                {
                    AddWatchNextQueueEntry(apvr, automix, seen);
                }
                else
                {
                    AddWatchNextQueueEntry(am, automix, seen);
                }
            }
        }

        return new YtmWatchNextSnapshot(items, automix);
    }

    private static void AddWatchNextQueueEntry(JsonElement item, List<YtmWatchNextQueueItem> target, HashSet<string> seen)
    {
        string title = item.TryGetProperty("title", out var tEl) ? TextFrom(tEl).Trim() : string.Empty;
        if (string.IsNullOrEmpty(title)) return;

        string vid = ExtractVideoId(item) ?? string.Empty;
        string artist = string.Empty;
        if (item.TryGetProperty("shortBylineText", out var sb))
            artist = TextFrom(sb).Split('•')[0].Trim();
        if (string.IsNullOrEmpty(artist) && item.TryGetProperty("longBylineText", out var lb))
            artist = TextFrom(lb).Split('•')[0].Trim();

        string key = !string.IsNullOrEmpty(vid)
            ? $"vid:{vid}"
            : $"{title.ToLowerInvariant()}___{artist.ToLowerInvariant()}";
        if (!seen.Add(key)) return;

        string dur = item.TryGetProperty("lengthText", out var lt) ? TextFrom(lt).Trim() : string.Empty;
        bool selected = item.TryGetProperty("selected", out var selEl) && selEl.ValueKind == JsonValueKind.True;
        string art = ExtractThumbnailUrl(item);

        target.Add(new YtmWatchNextQueueItem(
            Index: target.Count,
            Title: title,
            Artist: artist,
            IsSelected: selected,
            ArtworkUrl: art,
            Duration: dur,
            VideoId: vid));
    }
}
