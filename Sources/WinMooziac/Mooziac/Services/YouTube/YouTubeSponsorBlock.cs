using System.Text.Json;

namespace Mooziac.Services.YouTube;

/// <summary>
/// Modular SponsorBlock segment fetcher & skip matcher mirroring macOS YouTubeSponsorBlock.swift.
/// </summary>
public sealed class YouTubeSponsorBlock
{
    public static YouTubeSponsorBlock Shared { get; } = new();

    public sealed record Segment(double StartSec, double EndSec, string Category);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private readonly Dictionary<string, IReadOnlyList<Segment>> _cache = new(StringComparer.Ordinal);
    private readonly object _lock = new();

    private static readonly string[] DefaultCategories = ["sponsor", "selfpromo", "interaction", "intro", "outro"];

    private YouTubeSponsorBlock() { }

    public async Task<IReadOnlyList<Segment>> FetchSegmentsAsync(string videoId, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return [];
        lock (_lock)
        {
            if (_cache.TryGetValue(videoId, out var cached)) return cached;
        }

        try
        {
            string cats = Uri.EscapeDataString(JsonSerializer.Serialize(DefaultCategories));
            string url = $"https://sponsor.ajay.app/api/skipSegments?videoID={Uri.EscapeDataString(videoId)}&categories={cats}";
            using var resp = await _http.GetAsync(url, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return [];

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
            var list = new List<Segment>();
            foreach (var el in doc.RootElement.EnumerateArray())
            {
                if (!el.TryGetProperty("segment", out var seg) || seg.GetArrayLength() < 2) continue;
                double s = seg[0].GetDouble();
                double e = seg[1].GetDouble();
                string cat = el.TryGetProperty("category", out var c) ? c.GetString() ?? "sponsor" : "sponsor";
                if (e > s) list.Add(new Segment(s, e, cat));
            }

            lock (_lock)
            {
                if (_cache.Count > 120) _cache.Clear();
                _cache[videoId] = list;
            }
            return list;
        }
        catch
        {
            return [];
        }
    }

    public Segment? FindActiveSegment(string videoId, double currentSec)
    {
        IReadOnlyList<Segment>? list;
        lock (_lock) _cache.TryGetValue(videoId, out list);
        return list?.FirstOrDefault(s => currentSec >= s.StartSec && currentSec < s.EndSec - 0.5);
    }
}
