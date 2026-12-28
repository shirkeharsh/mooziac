using System.Text.Json;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Bridge;

public sealed class AudioAddon
{
    public string Id { get; set; } = Guid.NewGuid().ToString();
    public string Name { get; set; } = "Custom Addon";
    public string Url { get; set; } = "";
    public string ResolveUrl { get; set; } = "";
    public string HealthUrl { get; set; } = "";
    public string AuthHeader { get; set; } = "";
    public string AuthQueryParam { get; set; } = "";
    public bool Enabled { get; set; } = true;
    public string Version { get; set; } = "";
}

/// <summary>
/// Manages external audio addon URLs and resolves tracks to direct audio URLs.
/// Reads JSON over HTTP only; never executes addon code. Mirrors AddonStreamProvider.swift.
/// </summary>
public sealed class AddonStreamProvider
{
    public static AddonStreamProvider Shared { get; } = new();

    private const string UserAgent = "Mooziac/1.0";
    private static readonly Regex MuzoKeyRegex = new(@"(muzo|mz)_live_[A-Za-z0-9_-]+", RegexOptions.Compiled);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private readonly object _lock = new();
    private readonly Dictionary<string, DateTimeOffset> _cooldownUntil = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DateTimeOffset> _missUntil = new(StringComparer.Ordinal);
    private List<AudioAddon> _addons = [];

    /// <summary>Optional DPAPI-backed token resolver injected by the Windows app layer.</summary>
    public Func<string, string>? TokenGetter { get; set; }
    public Action<string, string>? TokenSetter { get; set; }

    public bool IsEnabled { get; set; }
    public string LastStatus { get; private set; } = "";

    public IReadOnlyList<AudioAddon> Addons
    {
        get { lock (_lock) return [.. _addons]; }
    }

    public void LoadAddons(IEnumerable<AudioAddon> addons, bool enabled)
    {
        lock (_lock)
        {
            _addons = addons.ToList();
            IsEnabled = enabled;
            _cooldownUntil.Clear();
            _missUntil.Clear();
            LastStatus = "";
        }
    }

    public void Add(AudioAddon addon, string token = "")
    {
        if (!string.IsNullOrEmpty(token)) TokenSetter?.Invoke(addon.Id, token);
        lock (_lock)
        {
            _addons.Add(addon);
            IsEnabled = true;
            _cooldownUntil.Clear();
            _missUntil.Clear();
        }
    }

    public void Remove(string id)
    {
        TokenSetter?.Invoke(id, "");
        lock (_lock)
        {
            _addons.RemoveAll(a => a.Id == id);
            _cooldownUntil.Remove(id);
            _missUntil.Remove(id);
        }
    }

    public static bool IsAllowedUrl(Uri uri)
    {
        if (uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase))
            return !string.IsNullOrWhiteSpace(uri.Host);
        return uri.Scheme.Equals("http", StringComparison.OrdinalIgnoreCase)
            && (uri.Host.Equals("127.0.0.1", StringComparison.OrdinalIgnoreCase)
                || uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase));
    }

    public async Task<IReadOnlyList<ResolvedStream>> ResolveAllAsync(StreamQuery query, CancellationToken ct = default)
    {
        if (!IsEnabled) return [];
        List<AudioAddon> enabledAddons;
        lock (_lock) enabledAddons = _addons.Where(a => a.Enabled && !string.IsNullOrWhiteSpace(a.Url)).ToList();
        if (enabledAddons.Count == 0) return [];

        var results = new List<ResolvedStream>();
        foreach (var addon in enabledAddons)
        {
            ct.ThrowIfCancellationRequested();
            if (IsCoolingDown(addon.Id, query.VideoId)) continue;

            try
            {
                var stream = await ResolveOneAsync(addon, query, ct).ConfigureAwait(false);
                if (stream is not null)
                {
                    results.Add(stream);
                    LastStatus = $"{addon.Name}: {stream.QualitySummary}";
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                LastStatus = $"{addon.Name}: {ex.Message}";
                BridgeIssueLogger.Shared.Warn("ADDON", $"{addon.Name} failed: {ex.Message}");
            }
        }

        return results.OrderByDescending(s => s.QualityScore).ToList();
    }

    private async Task<ResolvedStream?> ResolveOneAsync(AudioAddon addon, StreamQuery query, CancellationToken ct)
    {
        string token = TokenGetter?.Invoke(addon.Id) ?? "";
        if (IsMuzo(addon.Url))
            return await ResolveMuzoAsync(addon, query, token, ct).ConfigureAwait(false);

        string baseUrl = NormalizeBase(string.IsNullOrWhiteSpace(addon.ResolveUrl) ? addon.Url : addon.ResolveUrl);
        string endpoint = baseUrl.Contains("resolve", StringComparison.OrdinalIgnoreCase)
            ? baseUrl
            : $"{baseUrl}/resolve";

        var qp = new List<string>();
        if (!string.IsNullOrWhiteSpace(query.VideoId)) qp.Add($"videoId={Uri.EscapeDataString(query.VideoId)}");
        if (!string.IsNullOrWhiteSpace(query.Title)) qp.Add($"title={Uri.EscapeDataString(query.Title)}");
        if (!string.IsNullOrWhiteSpace(query.Artist)) qp.Add($"artist={Uri.EscapeDataString(query.Artist)}");
        if (query.DurationSec > 0) qp.Add($"duration={(int)Math.Round(query.DurationSec)}");
        if (!string.IsNullOrEmpty(token) && !string.IsNullOrWhiteSpace(addon.AuthQueryParam))
            qp.Add($"{Uri.EscapeDataString(addon.AuthQueryParam)}={Uri.EscapeDataString(token)}");

        string fullUrl = qp.Count > 0 ? $"{endpoint}?{string.Join('&', qp)}" : endpoint;
        if (!Uri.TryCreate(fullUrl, UriKind.Absolute, out var uri) || !IsAllowedUrl(uri))
            throw new StreamBridgeException("Use https:// (http only for 127.0.0.1 / localhost)");

        using var req = new HttpRequestMessage(HttpMethod.Get, uri);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        ApplyAuthHeader(req, token, addon.AuthHeader, addon.AuthQueryParam);

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        int status = (int)resp.StatusCode;
        if (status == 429)
        {
            SetCooldown(addon.Id, TimeSpan.FromMinutes(5));
            throw new StreamBridgeException("rate limit hit (HTTP 429)");
        }
        if (status == 404)
        {
            SetMiss(addon.Id, query.VideoId, TimeSpan.FromMinutes(10));
            return null;
        }
        if (!resp.IsSuccessStatusCode)
            throw new StreamBridgeException($"HTTP {status}");

        string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        return ParseResolvedJson(addon, doc.RootElement, query);
    }

    private async Task<ResolvedStream?> ResolveMuzoAsync(AudioAddon addon, StreamQuery query, string token, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(query.VideoId)) return null;
        string key = !string.IsNullOrWhiteSpace(token)
            ? token
            : MuzoKeyRegex.Match(addon.Url).Value;
        if (string.IsNullOrWhiteSpace(key))
            throw new StreamBridgeException("Muzo API key missing");

        var uri = new Uri($"https://data.kouzu.in/api/v1/stream/lossless?id={Uri.EscapeDataString(query.VideoId)}");
        using var req = new HttpRequestMessage(HttpMethod.Get, uri);
        req.Headers.TryAddWithoutValidation("X-API-Key", key);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        int status = (int)resp.StatusCode;
        if (status is 401 or 403)
            throw new StreamBridgeException($"key missing or wrong (HTTP {status})");
        if (status == 429)
        {
            SetCooldown(addon.Id, TimeSpan.FromMinutes(15));
            throw new StreamBridgeException("daily quota reached (HTTP 429)");
        }
        if (status == 404)
        {
            SetMiss(addon.Id, query.VideoId, TimeSpan.FromMinutes(2));
            return null;
        }
        if (!resp.IsSuccessStatusCode)
            throw new StreamBridgeException($"HTTP {status}");

        string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        return ParseResolvedJson(addon, doc.RootElement, query);
    }

    private static ResolvedStream? ParseResolvedJson(AudioAddon addon, JsonElement root, StreamQuery query)
    {
        string urlStr = GetString(root, "url", "streamUrl", "stream_url");
        if (string.IsNullOrWhiteSpace(urlStr) && root.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Object)
            urlStr = GetString(data, "url", "streamUrl", "stream_url");
        if (!Uri.TryCreate(urlStr, UriKind.Absolute, out var streamUri) || !IsAllowedUrl(streamUri))
            return null;

        string mime = GetString(root, "mimeType", "mime_type", "contentType");
        if (string.IsNullOrWhiteSpace(mime)) mime = "audio/flac";
        int bitrate = GetInt(root, "bitrateKbps", "bitrate_kbps", "bitrate");
        if (bitrate > 10_000) bitrate /= 1000;
        if (bitrate <= 0) bitrate = mime.Contains("flac", StringComparison.OrdinalIgnoreCase) ? 900 : 256;
        int sampleRate = GetInt(root, "sampleRateHz", "sample_rate", "sampleRate");
        int bitDepth = GetInt(root, "bitDepth", "bit_depth");

        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (root.TryGetProperty("headers", out var hdrs) && hdrs.ValueKind == JsonValueKind.Object)
        {
            foreach (var prop in hdrs.EnumerateObject())
                if (prop.Value.ValueKind == JsonValueKind.String)
                    headers[prop.Name] = prop.Value.GetString() ?? "";
        }

        return new ResolvedStream
        {
            Url = streamUri,
            Headers = headers,
            Provider = StreamProviderKind.Addon,
            AddonId = addon.Id,
            Detail = addon.Name,
            MatchedId = query.VideoId,
            MatchedTitle = query.Title,
            MatchedArtist = query.Artist,
            MatchedDurationSec = query.DurationSec,
            MimeType = mime,
            BitrateKbps = bitrate,
            SampleRateHz = sampleRate,
            BitDepth = bitDepth,
            ExpiresAt = DateTimeOffset.UtcNow.AddMinutes(45)
        };
    }

    private bool IsCoolingDown(string addonId, string videoId)
    {
        lock (_lock)
        {
            var now = DateTimeOffset.UtcNow;
            if (_cooldownUntil.TryGetValue(addonId, out var cd) && cd > now) return true;
            string missKey = $"{addonId}:{videoId}";
            if (!string.IsNullOrEmpty(videoId) && _missUntil.TryGetValue(missKey, out var ms) && ms > now) return true;
            return false;
        }
    }

    private void SetCooldown(string addonId, TimeSpan duration)
    {
        lock (_lock) _cooldownUntil[addonId] = DateTimeOffset.UtcNow.Add(duration);
    }

    private void SetMiss(string addonId, string videoId, TimeSpan duration)
    {
        if (string.IsNullOrEmpty(videoId)) return;
        lock (_lock) _missUntil[$"{addonId}:{videoId}"] = DateTimeOffset.UtcNow.Add(duration);
    }

    private static bool IsMuzo(string raw) =>
        Uri.TryCreate(raw, UriKind.Absolute, out var u) && u.Host.Equals("data.kouzu.in", StringComparison.OrdinalIgnoreCase);

    private static string NormalizeBase(string raw)
    {
        string s = raw.Trim().TrimEnd('/');
        if (s.EndsWith("/manifest.json", StringComparison.OrdinalIgnoreCase))
            s = s[..^"/manifest.json".Length];
        return s;
    }

    private static void ApplyAuthHeader(HttpRequestMessage req, string token, string headerName, string queryParam)
    {
        if (string.IsNullOrEmpty(token) || (!string.IsNullOrEmpty(queryParam) && string.IsNullOrEmpty(headerName)))
            return;
        string name = string.IsNullOrEmpty(headerName) ? "Authorization" : headerName;
        bool hasPrefix = token.StartsWith("bearer ", StringComparison.OrdinalIgnoreCase)
            || token.StartsWith("basic ", StringComparison.OrdinalIgnoreCase)
            || token.StartsWith("token ", StringComparison.OrdinalIgnoreCase);
        string value = (name.Equals("Authorization", StringComparison.OrdinalIgnoreCase) && !hasPrefix)
            ? $"Bearer {token}"
            : token;
        req.Headers.TryAddWithoutValidation(name, value);
    }

    private static string GetString(JsonElement el, params string[] keys)
    {
        foreach (string k in keys)
            if (el.TryGetProperty(k, out var p) && p.ValueKind == JsonValueKind.String)
                return p.GetString() ?? "";
        return "";
    }

    private static int GetInt(JsonElement el, params string[] keys)
    {
        foreach (string k in keys)
            if (el.TryGetProperty(k, out var p))
            {
                if (p.ValueKind == JsonValueKind.Number && p.TryGetInt32(out int i)) return i;
                if (p.ValueKind == JsonValueKind.Number && p.TryGetDouble(out double d)) return (int)Math.Round(d);
            }
        return 0;
    }
}
