using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Services.Lyrics;

/// <summary>
/// Clean-room synced lyrics fallback providers for Windows:
/// 1. SimpMusic Lyrics API (by YouTube videoId)
/// 2. NetEase Cloud Music public LRC endpoint
/// 3. KuGou public LRC endpoint
/// All calls use short timeouts and duration checks so wrong tracks are skipped cleanly.
/// </summary>
internal static partial class ExtraLyricsProviders
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(7) };

    [GeneratedRegex(@"\[\d{1,2}:\d{2}")]
    private static partial Regex TimestampRegex();

    public static async Task<string?> FetchSyncedLrcAsync(
        string? videoId,
        string title,
        string artist,
        double durationSec,
        CancellationToken ct)
    {
        var simp = await FetchSimpMusicAsync(videoId, durationSec, ct).ConfigureAwait(false);
        if (!string.IsNullOrWhiteSpace(simp) && TimestampRegex().IsMatch(simp)) return simp;

        var netEase = await FetchNetEaseAsync(title, artist, durationSec, ct).ConfigureAwait(false);
        if (!string.IsNullOrWhiteSpace(netEase) && TimestampRegex().IsMatch(netEase)) return netEase;

        var kuGou = await FetchKuGouAsync(title, artist, durationSec, ct).ConfigureAwait(false);
        if (!string.IsNullOrWhiteSpace(kuGou) && TimestampRegex().IsMatch(kuGou)) return kuGou;

        return null;
    }

    private static async Task<string?> FetchSimpMusicAsync(string? videoId, double durationSec, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(videoId) || videoId.Length != 11) return null;
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, $"https://api-lyrics.simpmusic.org/v1/{videoId}");
            req.Headers.TryAddWithoutValidation("User-Agent", "Mooziac-Windows/1.0");
            using var resp = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;

            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array)
                return null;

            foreach (var item in data.EnumerateArray())
            {
                if (item.TryGetProperty("duration", out var dp) && dp.TryGetDouble(out double d) &&
                    durationSec > 0 && d > 0 && Math.Abs(d - durationSec) > 10)
                    continue;
                if (item.TryGetProperty("syncedLyrics", out var sp) && sp.ValueKind == JsonValueKind.String)
                {
                    string s = sp.GetString()?.Trim() ?? "";
                    if (!string.IsNullOrEmpty(s)) return s;
                }
            }
        }
        catch (OperationCanceledException) { throw; }
        catch { }
        return null;
    }

    private static async Task<string?> FetchNetEaseAsync(string title, string artist, double durationSec, CancellationToken ct)
    {
        string query = $"{title} {artist}".Trim();
        if (string.IsNullOrEmpty(query)) return null;
        try
        {
            string searchUrl = $"https://music.163.com/api/search/get/web?s={Uri.EscapeDataString(query)}&type=1&limit=5";
            using var req = new HttpRequestMessage(HttpMethod.Get, searchUrl);
            req.Headers.TryAddWithoutValidation("Referer", "https://music.163.com/");
            req.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
            using var resp = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;

            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("result", out var res) ||
                !res.TryGetProperty("songs", out var songs) ||
                songs.ValueKind != JsonValueKind.Array)
                return null;

            string want = title.Trim().ToLowerInvariant();
            long bestId = 0;
            int bestScore = int.MinValue;
            foreach (var s in songs.EnumerateArray())
            {
                if (!s.TryGetProperty("id", out var idProp) || !idProp.TryGetInt64(out long id) || id <= 0) continue;
                string sName = s.TryGetProperty("name", out var np) ? (np.GetString() ?? "").Trim().ToLowerInvariant() : "";
                double durMs = s.TryGetProperty("duration", out var dp) && dp.TryGetDouble(out double dv) ? dv : 0;
                int diff = durationSec > 0 && durMs > 0 ? (int)Math.Abs(durMs / 1000.0 - durationSec) : 0;
                if (durationSec > 0 && durMs > 0 && diff > 15) continue;
                int score = (sName == want ? 50 : (sName.Contains(want) || want.Contains(sName) ? 20 : 0)) - diff;
                if (score > bestScore)
                {
                    bestScore = score;
                    bestId = id;
                }
            }
            if (bestId <= 0) return null;

            string lyricUrl = $"https://music.163.com/api/song/lyric?id={bestId}&lv=1&tv=1";
            using var lReq = new HttpRequestMessage(HttpMethod.Get, lyricUrl);
            lReq.Headers.TryAddWithoutValidation("Referer", "https://music.163.com/");
            lReq.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0");
            using var lResp = await Http.SendAsync(lReq, ct).ConfigureAwait(false);
            if (!lResp.IsSuccessStatusCode) return null;

            string lJson = await lResp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var lDoc = JsonDocument.Parse(lJson);
            if (lDoc.RootElement.TryGetProperty("lrc", out var lrcObj) &&
                lrcObj.TryGetProperty("lyric", out var lp) &&
                lp.ValueKind == JsonValueKind.String)
            {
                string lyric = lp.GetString()?.Trim() ?? "";
                if (!string.IsNullOrEmpty(lyric)) return lyric;
            }
        }
        catch (OperationCanceledException) { throw; }
        catch { }
        return null;
    }

    private static async Task<string?> FetchKuGouAsync(string title, string artist, double durationSec, CancellationToken ct)
    {
        string keyword = $"{artist} - {title}".Trim();
        if (string.IsNullOrEmpty(keyword)) return null;
        try
        {
            int durMs = durationSec > 0 ? (int)(durationSec * 1000) : 0;
            string searchUrl = $"https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword={Uri.EscapeDataString(keyword)}&duration={durMs}";
            using var resp = await Http.GetAsync(searchUrl, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;

            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("candidates", out var arr) ||
                arr.ValueKind != JsonValueKind.Array || arr.GetArrayLength() == 0)
                return null;

            var first = arr[0];
            string? id = first.TryGetProperty("id", out var ip) ? ip.GetString() : null;
            string? key = first.TryGetProperty("accesskey", out var kp) ? kp.GetString() : null;
            if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(key)) return null;

            string dlUrl = $"https://lyrics.kugou.com/download?ver=1&client=pc&id={Uri.EscapeDataString(id)}&accesskey={Uri.EscapeDataString(key)}&fmt=lrc&charset=utf8";
            using var dResp = await Http.GetAsync(dlUrl, ct).ConfigureAwait(false);
            if (!dResp.IsSuccessStatusCode) return null;

            string dJson = await dResp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var dDoc = JsonDocument.Parse(dJson);
            if (dDoc.RootElement.TryGetProperty("content", out var cp) && cp.ValueKind == JsonValueKind.String)
            {
                string b64 = cp.GetString() ?? "";
                if (!string.IsNullOrEmpty(b64))
                    return Encoding.UTF8.GetString(Convert.FromBase64String(b64)).Trim();
            }
        }
        catch (OperationCanceledException) { throw; }
        catch { }
        return null;
    }
}
