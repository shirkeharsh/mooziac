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

public sealed record AddonRuntimeStatus(
    string AddonId,
    string Name,
    string Host,
    bool Enabled,
    bool IsPreferred,
    string LastStatus,
    string LastError,
    int LatencyMs,
    int CooldownRemainingSec);

/// <summary>
/// Manages external audio addon URLs and resolves tracks to direct audio URLs.
/// Reads JSON over HTTP only; never executes addon code. Mirrors LastWave-Desktop priority & health tracking.
/// </summary>
public sealed class AddonStreamProvider
{
    public static AddonStreamProvider Shared { get; } = new();

    private const string UserAgent = "Mooziac/1.0";
    private static readonly Regex MuzoKeyRegex = new(@"(muzo|mz)_live_[A-Za-z0-9_-]+", RegexOptions.Compiled);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(8) };
    private readonly object _lock = new();
    private readonly Dictionary<string, DateTimeOffset> _cooldownUntil = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DateTimeOffset> _missUntil = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _perAddonStatus = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _perAddonError = new(StringComparer.Ordinal);
    private readonly Dictionary<string, int> _perAddonLatencyMs = new(StringComparer.Ordinal);
    private List<AudioAddon> _addons = [];

    /// <summary>Optional DPAPI-backed token resolver injected by the Windows app layer.</summary>
    public Func<string, string>? TokenGetter { get; set; }
    public Action<string, string>? TokenSetter { get; set; }

    public bool IsEnabled { get; set; }
    public string? PreferredAddonId { get; set; }
    public bool StrictAddonOnly { get; set; }
    public string LastStatus { get; private set; } = "";

    public IReadOnlyList<AudioAddon> Addons
    {
        get { lock (_lock) return [.. _addons]; }
    }

    public void LoadAddons(IEnumerable<AudioAddon> addons, bool enabled, string? preferredAddonId = null, bool strictAddonOnly = false)
    {
        lock (_lock)
        {
            _addons = addons.ToList();
            IsEnabled = enabled;
            PreferredAddonId = string.IsNullOrWhiteSpace(preferredAddonId) ? null : preferredAddonId;
            StrictAddonOnly = strictAddonOnly;
            _cooldownUntil.Clear();
            _missUntil.Clear();
            _perAddonStatus.Clear();
            _perAddonError.Clear();
            _perAddonLatencyMs.Clear();
            LastStatus = "";
        }
    }

    public void SetEnabled(string id, bool enabled)
    {
        lock (_lock)
        {
            var found = _addons.FirstOrDefault(a => a.Id == id);
            if (found is null) return;
            found.Enabled = enabled;
            if (!enabled && PreferredAddonId == id) PreferredAddonId = null;
            _cooldownUntil.Remove(id);
        }
    }

    public void MoveUp(string id)
    {
        lock (_lock)
        {
            int idx = _addons.FindIndex(a => a.Id == id);
            if (idx > 0) (_addons[idx - 1], _addons[idx]) = (_addons[idx], _addons[idx - 1]);
        }
    }

    public void MoveDown(string id)
    {
        lock (_lock)
        {
            int idx = _addons.FindIndex(a => a.Id == id);
            if (idx >= 0 && idx + 1 < _addons.Count) (_addons[idx + 1], _addons[idx]) = (_addons[idx], _addons[idx + 1]);
        }
    }

    public AddonRuntimeStatus GetRuntimeStatus(AudioAddon addon)
    {
        string host = Uri.TryCreate(addon.Url, UriKind.Absolute, out var u) ? u.Host : "addon";
        lock (_lock)
        {
            int cdSec = 0;
            if (_cooldownUntil.TryGetValue(addon.Id, out var cd) && cd > DateTimeOffset.UtcNow)
                cdSec = (int)Math.Ceiling((cd - DateTimeOffset.UtcNow).TotalSeconds);
            return new AddonRuntimeStatus(
                addon.Id,
                addon.Name,
                host,
                addon.Enabled,
                PreferredAddonId == addon.Id,
                _perAddonStatus.GetValueOrDefault(addon.Id, ""),
                _perAddonError.GetValueOrDefault(addon.Id, ""),
                _perAddonLatencyMs.GetValueOrDefault(addon.Id, 0),
                cdSec);
        }
    }

    public async Task<AudioAddon> InspectAsync(string rawUrl, string token = "", string header = "", string queryParam = "", CancellationToken ct = default)
    {
        string clean = rawUrl.Trim().TrimEnd('/');
        if (!Uri.TryCreate(clean, UriKind.Absolute, out var uri) || !IsAllowedUrl(uri))
            throw new StreamBridgeException("Use https:// (http only for 127.0.0.1 / localhost)");
        if (IsMuzo(clean))
        {
            if (string.IsNullOrWhiteSpace(token) && !MuzoKeyRegex.IsMatch(clean))
                throw new StreamBridgeException("Muzo Data requires your muzo_live_ API key");
            return new AudioAddon { Name = "Muzo Data", Url = clean, AuthHeader = header, AuthQueryParam = queryParam };
        }
        bool isManifest = clean.EndsWith(".json", StringComparison.OrdinalIgnoreCase);
        string baseUrl = NormalizeBase(clean);
        var addon = new AudioAddon { Name = uri.Host, Url = clean, ResolveUrl = $"{baseUrl}/resolve", HealthUrl = $"{baseUrl}/health", AuthHeader = header, AuthQueryParam = queryParam };
        try
        {
            string mUrl = isManifest ? clean : $"{baseUrl}/manifest.json";
            using var req = new HttpRequestMessage(HttpMethod.Get, mUrl);
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            ApplyAuthHeader(req, token, header, queryParam);
            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (resp.IsSuccessStatusCode)
            {
                using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false));
                var name = GetString(doc.RootElement, "name");
                if (!string.IsNullOrWhiteSpace(name))
                {
                    addon.Name = name;
                    addon.Version = GetString(doc.RootElement, "version");
                    addon.Url = mUrl;
                }
            }
        }
        catch { }
        return addon;
    }

    public async Task<int> TestAddonAsync(AudioAddon addon, CancellationToken ct = default)
    {
        string token = TokenGetter?.Invoke(addon.Id) ?? "";
        var sw = global::System.Diagnostics.Stopwatch.StartNew();
        if (IsMuzo(addon.Url))
        {
            var res = await ResolveMuzoAsync(addon, new StreamQuery { VideoId = "R-hYM3BqTbA" }, token, ct).ConfigureAwait(false);
            if (res is null) throw new StreamBridgeException("Muzo test lookup returned no stream");
            int ms = (int)sw.ElapsedMilliseconds;
            lock (_lock) { _perAddonLatencyMs[addon.Id] = ms; _perAddonError[addon.Id] = ""; _perAddonStatus[addon.Id] = $"OK ({ms} ms)"; }
            return ms;
        }
        string baseUrl = NormalizeBase(addon.Url);
        foreach (string probe in new[] { addon.HealthUrl, $"{baseUrl}/manifest.json" })
        {
            if (string.IsNullOrWhiteSpace(probe) || !Uri.TryCreate(probe, UriKind.Absolute, out var uri) || !IsAllowedUrl(uri)) continue;
            using var req = new HttpRequestMessage(HttpMethod.Get, uri);
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            ApplyAuthHeader(req, token, addon.AuthHeader, addon.AuthQueryParam);
            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            if (resp.IsSuccessStatusCode)
            {
                int ms = (int)sw.ElapsedMilliseconds;
                lock (_lock) { _perAddonLatencyMs[addon.Id] = ms; _perAddonError[addon.Id] = ""; _perAddonStatus[addon.Id] = $"OK ({ms} ms)"; }
                return ms;
            }
        }
        throw new StreamBridgeException("Health / manifest check failed");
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
            if (PreferredAddonId == id) PreferredAddonId = null;
            _cooldownUntil.Remove(id);
            _missUntil.Remove(id);
            _perAddonStatus.Remove(id);
            _perAddonError.Remove(id);
            _perAddonLatencyMs.Remove(id);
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

    public async Task<IReadOnlyList<ResolvedStream>> ResolveAllAsync(StreamQuery query, CancellationToken ct = default, string? targetAddonId = null)
    {
        if (!IsEnabled) return [];
        string? explicitId = string.IsNullOrWhiteSpace(targetAddonId) ? PreferredAddonId : targetAddonId;
        List<AudioAddon> enabledAddons;
        lock (_lock)
        {
            var all = _addons.Where(a => a.Enabled && !string.IsNullOrWhiteSpace(a.Url)).ToList();
            if (!string.IsNullOrWhiteSpace(explicitId))
            {
                var chosen = all.FirstOrDefault(a => a.Id == explicitId);
                enabledAddons = chosen is not null
                    ? [chosen, .. all.Where(a => a.Id != explicitId)]
                    : all;
            }
            else
            {
                enabledAddons = all;
            }
        }
        if (enabledAddons.Count == 0) return [];

        var results = new List<ResolvedStream>();
        foreach (var addon in enabledAddons)
        {
            ct.ThrowIfCancellationRequested();
            bool isExplicit = addon.Id == explicitId;
            if (!isExplicit && IsCoolingDown(addon.Id, query.VideoId)) continue;

            var sw = global::System.Diagnostics.Stopwatch.StartNew();
            try
            {
                var stream = await ResolveOneAsync(addon, query, ct).ConfigureAwait(false);
                int ms = Math.Max(1, (int)sw.ElapsedMilliseconds);
                if (stream is not null)
                {
                    stream.ResolveLatencyMs = ms;
                    results.Add(stream);
                    LastStatus = $"{addon.Name}: {stream.QualitySummary} ({ms} ms)";
                    lock (_lock) { _perAddonLatencyMs[addon.Id] = ms; _perAddonError[addon.Id] = ""; _perAddonStatus[addon.Id] = LastStatus; }
                }
                else
                {
                    string missMsg = "Track not available on this addon";
                    LastStatus = $"{addon.Name}: {missMsg}";
                    lock (_lock) { _perAddonLatencyMs[addon.Id] = ms; _perAddonError[addon.Id] = missMsg; _perAddonStatus[addon.Id] = missMsg; }
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                int ms = Math.Max(1, (int)sw.ElapsedMilliseconds);
                LastStatus = $"{addon.Name}: {ex.Message}";
                lock (_lock) { _perAddonLatencyMs[addon.Id] = ms; _perAddonError[addon.Id] = ex.Message; _perAddonStatus[addon.Id] = ex.Message; }
                BridgeIssueLogger.Shared.Warn("ADDON", $"{addon.Name} failed: {ex.Message}");
            }
        }

        if (!string.IsNullOrWhiteSpace(explicitId) && results.Any(r => r.AddonId == explicitId))
        {
            return results
                .OrderByDescending(s => s.AddonId == explicitId)
                .ThenByDescending(s => s.QualityScore)
                .ToList();
        }
        return results
            .OrderByDescending(s => s.IsLossless)
            .ThenBy(s => enabledAddons.FindIndex(a => a.Id == s.AddonId))
            .ThenByDescending(s => s.QualityScore)
            .ToList();
    }

    private async Task<ResolvedStream?> ResolveOneAsync(AudioAddon addon, StreamQuery query, CancellationToken ct)
    {
        string token = TokenGetter?.Invoke(addon.Id) ?? "";
        if (IsMuzo(addon.Url))
            return await ResolveMuzoAsync(addon, query, token, ct).ConfigureAwait(false);

        string cleanBase = NormalizeBase(addon.Url);
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(query.VideoId) && (addon.Url.Contains("/a/", StringComparison.OrdinalIgnoreCase) || addon.Url.Contains("/addon/", StringComparison.OrdinalIgnoreCase)))
            candidates.Add($"{cleanBase}/stream/{Uri.EscapeDataString(query.VideoId)}");

        string baseUrl = NormalizeBase(string.IsNullOrWhiteSpace(addon.ResolveUrl) ? addon.Url : addon.ResolveUrl);
        string endpoint = baseUrl.Contains("resolve", StringComparison.OrdinalIgnoreCase) ? baseUrl : $"{baseUrl}/resolve";
        var qp = new List<string>();
        if (!string.IsNullOrWhiteSpace(query.VideoId)) qp.Add($"videoId={Uri.EscapeDataString(query.VideoId)}");
        if (!string.IsNullOrWhiteSpace(query.Title)) qp.Add($"title={Uri.EscapeDataString(query.Title)}");
        if (!string.IsNullOrWhiteSpace(query.Artist)) qp.Add($"artist={Uri.EscapeDataString(query.Artist)}");
        if (query.DurationSec > 0) qp.Add($"duration={(int)Math.Round(query.DurationSec)}");
        if (!string.IsNullOrEmpty(token) && !string.IsNullOrWhiteSpace(addon.AuthQueryParam))
            qp.Add($"{Uri.EscapeDataString(addon.AuthQueryParam)}={Uri.EscapeDataString(token)}");
        candidates.Add(qp.Count > 0 ? $"{endpoint}?{string.Join('&', qp)}" : endpoint);
        if (!string.IsNullOrWhiteSpace(query.VideoId) && !candidates.Any(c => c.Contains("/stream/", StringComparison.OrdinalIgnoreCase)))
            candidates.Add($"{cleanBase}/stream/{Uri.EscapeDataString(query.VideoId)}");

        string lastErr = "";
        foreach (string fullUrl in candidates)
        {
            if (!Uri.TryCreate(fullUrl, UriKind.Absolute, out var uri) || !IsAllowedUrl(uri))
                throw new StreamBridgeException("Use https:// (http only for 127.0.0.1 / localhost)");

            using var req = new HttpRequestMessage(HttpMethod.Get, uri);
            req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
            ApplyAuthHeader(req, token, addon.AuthHeader, addon.AuthQueryParam);

            using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
            int status = (int)resp.StatusCode;
            if (status == 429)
            {
                SetCooldown(addon.Id, TimeSpan.FromMinutes(2));
                throw new StreamBridgeException("rate limit hit (HTTP 429)");
            }
            if (status is 404 or 204)
            {
                lastErr = $"HTTP {status}";
                continue;
            }
            if (status >= 500)
            {
                SetCooldown(addon.Id, TimeSpan.FromSeconds(45));
                throw new StreamBridgeException($"server error (HTTP {status})");
            }
            if (!resp.IsSuccessStatusCode)
            {
                lastErr = $"HTTP {status}";
                continue;
            }

            string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            var parsed = ParseResolvedJson(addon, doc.RootElement, query);
            if (parsed is not null) return parsed;
            lastErr = "reply had no usable audio link";
        }

        if (lastErr == "HTTP 404" || lastErr == "HTTP 204")
            SetMiss(addon.Id, query.VideoId, TimeSpan.FromMinutes(5));
        else if (!string.IsNullOrEmpty(lastErr))
            throw new StreamBridgeException(lastErr);
        return null;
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
