using System.Diagnostics;
using System.Net.Http.Headers;

namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Unified 3-tier stream bridge resolver mirroring StreamBridgeResolver.swift:
///   1. Disk audio cache (instant seekable replay)
///   2. Addon providers (lossless/hi-res when enabled)
///   3. JioSaavn (strict match, DES-ECB, OFF by default) + InnerTube multi-client rotation
/// Every HTTP candidate is verified with a 1-byte Range probe before returning.
/// </summary>
public sealed class StreamBridgeResolver
{
    public static StreamBridgeResolver Shared { get; } = new();

    private const int MaxCacheEntries = 60;
    private static readonly TimeSpan CacheTtl = TimeSpan.FromHours(3);

    private sealed record CachedEntry(ResolvedStream Stream, IReadOnlyList<ResolvedStream> Fallbacks, DateTimeOffset CachedAt);

    private readonly HttpClient _probeHttp = new() { Timeout = TimeSpan.FromSeconds(5) };
    private readonly object _cacheLock = new();
    private readonly Dictionary<string, CachedEntry> _streamCache = new(StringComparer.Ordinal);
    private readonly object _inFlightLock = new();
    private readonly Dictionary<string, Task<BridgeResolutionResult>> _inFlight = new(StringComparer.Ordinal);

    public StreamRoutingMode RoutingMode { get; set; } = StreamRoutingMode.Auto;
    public bool IsHookEnabled { get; set; } = true;
    /// <summary>JioSaavn is OFF by default so InnerTube stays the primary source unless opted in.</summary>
    public bool IsJioSaavnEnabled { get; set; }
    public string LastFallbackReason { get; set; } = "";

    public void ClearCaches()
    {
        lock (_cacheLock) _streamCache.Clear();
        JioSaavnProvider.Shared.ClearCache();
    }

    public void Invalidate(string videoId)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return;
        lock (_cacheLock) _streamCache.Remove(videoId);
    }

    public Task<BridgeResolutionResult> ResolveAsync(StreamQuery query, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(query.VideoId))
            return ResolveCoreAsync(query, ct);

        lock (_inFlightLock)
        {
            if (_inFlight.TryGetValue(query.VideoId, out var existing))
                return existing;

            var task = ResolveAndCleanupAsync(query, ct);
            _inFlight[query.VideoId] = task;
            return task;
        }
    }

    private async Task<BridgeResolutionResult> ResolveAndCleanupAsync(StreamQuery query, CancellationToken ct)
    {
        try
        {
            return await ResolveCoreAsync(query, ct).ConfigureAwait(false);
        }
        finally
        {
            lock (_inFlightLock) _inFlight.Remove(query.VideoId);
        }
    }

    private async Task<BridgeResolutionResult> ResolveCoreAsync(StreamQuery query, CancellationToken ct)
    {
        var totalSw = Stopwatch.StartNew();
        var attempts = new List<BridgeAttemptLog>();
        var allCandidates = new List<ResolvedStream>();
        bool hasAuth = InnerTubeStreamProvider.Shared.AuthSnapshotProvider?.Invoke()?.HasAuth == true;

        // 0a. Persistent disk cache
        if (!string.IsNullOrWhiteSpace(query.VideoId))
        {
            var disk = StreamAudioCache.Shared.GetCachedStream(query.VideoId);
            if (disk is not null)
            {
                attempts.Add(new BridgeAttemptLog(disk.Provider, disk.Detail, true, "disk cache hit", (int)totalSw.ElapsedMilliseconds, 200));
                return new BridgeResolutionResult
                {
                    Query = query,
                    Stream = disk,
                    Attempts = attempts,
                    UsedAuthCookies = hasAuth,
                    TotalMs = (int)totalSw.ElapsedMilliseconds,
                    RoutingMode = RoutingMode
                };
            }

            // 0b. In-memory URL cache
            lock (_cacheLock)
            {
                if (_streamCache.TryGetValue(query.VideoId, out var cached)
                    && DateTimeOffset.UtcNow - cached.CachedAt < CacheTtl
                    && !cached.Stream.IsExpired)
                {
                    attempts.Add(new BridgeAttemptLog(cached.Stream.Provider, cached.Stream.Detail, true, "memory cache hit", (int)totalSw.ElapsedMilliseconds, cached.Stream.ProbeStatus));
                    return new BridgeResolutionResult
                    {
                        Query = query,
                        Stream = cached.Stream,
                        Attempts = attempts,
                        UsedAuthCookies = hasAuth,
                        TotalMs = (int)totalSw.ElapsedMilliseconds,
                        RoutingMode = RoutingMode,
                        FallbackStreams = cached.Fallbacks
                    };
                }
            }
        }

        // 1. Addon providers (preferred addon first, then remaining enabled addons in priority order)
        string fallbackReason = "";
        bool tryAddons = AddonStreamProvider.Shared.IsEnabled && RoutingMode != StreamRoutingMode.InnerTubeFirst;
        if (tryAddons)
        {
            var sw = Stopwatch.StartNew();
            var addonStreams = await AddonStreamProvider.Shared.ResolveAllAsync(query, ct).ConfigureAwait(false);
            foreach (var s in addonStreams)
            {
                var ok = await ProbeStreamAsync(s, ct, tolerantForAddon: true).ConfigureAwait(false);
                attempts.Add(new BridgeAttemptLog(StreamProviderKind.Addon, s.Detail, ok, ok ? "ok" : $"probe {s.ProbeStatus}", (int)sw.ElapsedMilliseconds, s.ProbeStatus));
                if (ok) allCandidates.Add(s);
            }
            if (!allCandidates.Any(c => c.Provider == StreamProviderKind.Addon))
            {
                fallbackReason = string.IsNullOrWhiteSpace(AddonStreamProvider.Shared.LastStatus)
                    ? "Addon unavailable — used automatic fallback"
                    : AddonStreamProvider.Shared.LastStatus;
            }
        }

        // 2. JioSaavn + InnerTube ordered by RoutingMode (skip JioSaavn when Strict Addon Priority is on)
        bool allowSaavn = IsJioSaavnEnabled && !(AddonStreamProvider.Shared.StrictAddonOnly && tryAddons && RoutingMode != StreamRoutingMode.JioSaavnFirst);
        bool trySaavnFirst = RoutingMode == StreamRoutingMode.JioSaavnFirst;
        var steps = trySaavnFirst
            ? new[] { StreamProviderKind.JioSaavn, StreamProviderKind.InnerTube }
            : new[] { StreamProviderKind.InnerTube, StreamProviderKind.JioSaavn };

        foreach (var step in steps)
        {
            ct.ThrowIfCancellationRequested();
            if (step == StreamProviderKind.JioSaavn && !allowSaavn)
                continue;

            // Skip extra network hop if we already have a verified addon stream.
            if (allCandidates.Any(c => c.Provider == StreamProviderKind.Addon && (c.IsLossless || !string.IsNullOrEmpty(AddonStreamProvider.Shared.PreferredAddonId))))
                break;

            var sw = Stopwatch.StartNew();
            try
            {
                if (step == StreamProviderKind.JioSaavn)
                {
                    var s = await JioSaavnProvider.Shared.ResolveAsync(query, ct).ConfigureAwait(false);
                    bool ok = await ProbeStreamAsync(s, ct).ConfigureAwait(false);
                    attempts.Add(new BridgeAttemptLog(StreamProviderKind.JioSaavn, s.Detail, ok, ok ? "ok" : $"probe {s.ProbeStatus}", (int)sw.ElapsedMilliseconds, s.ProbeStatus));
                    if (ok) allCandidates.Add(s);
                }
                else if (step == StreamProviderKind.InnerTube && !string.IsNullOrWhiteSpace(query.VideoId))
                {
                    var list = await InnerTubeStreamProvider.Shared.ResolveCandidatesAsync(query.VideoId, ct).ConfigureAwait(false);
                    foreach (var s in list)
                    {
                        bool ok = await ProbeStreamAsync(s, ct).ConfigureAwait(false);
                        attempts.Add(new BridgeAttemptLog(StreamProviderKind.InnerTube, s.Detail, ok, ok ? "ok" : $"probe {s.ProbeStatus}", (int)sw.ElapsedMilliseconds, s.ProbeStatus));
                        if (ok) allCandidates.Add(s);
                    }
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                attempts.Add(new BridgeAttemptLog(step, step.ToDisplayName(), false, ex.Message, (int)sw.ElapsedMilliseconds));
            }
        }

        // JioSaavn is strictly opt-in (OFF by default). Never silently substitute a JioSaavn
        // recording when toggled off because it may play a different version of the track.

        // libmpv decodes FLAC, Opus, AAC, MP3, WAV natively — NEVER let JioSaavn MP4/AAC beat a working addon!
        string? prefAddonId = AddonStreamProvider.Shared.PreferredAddonId;
        var ranked = allCandidates
            .OrderByDescending(c => RoutingMode == StreamRoutingMode.InnerTubeFirst && c.Provider == StreamProviderKind.InnerTube)
            .ThenByDescending(c => RoutingMode != StreamRoutingMode.JioSaavnFirst && !string.IsNullOrEmpty(prefAddonId) && c.AddonId == prefAddonId)
            .ThenByDescending(c => RoutingMode != StreamRoutingMode.JioSaavnFirst && c.Provider == StreamProviderKind.Addon)
            .ThenByDescending(c => c.IsLossless)
            .ThenByDescending(c => c.QualityScore)
            .ToList();
        var winner = ranked.FirstOrDefault();
        var fallbacks = ranked.Skip(1).ToList();
        LastFallbackReason = (winner is not null && winner.Provider != StreamProviderKind.Addon) ? fallbackReason : "";
        if (winner is not null && winner.Provider != StreamProviderKind.Addon && !string.IsNullOrEmpty(fallbackReason))
            winner.FallbackReason = fallbackReason;

        if (winner is not null && !string.IsNullOrWhiteSpace(query.VideoId))
        {
            CacheStream(query.VideoId, winner, fallbacks);
            StreamAudioCache.Shared.CacheInBackground(winner, query);
        }

        return new BridgeResolutionResult
        {
            Query = query,
            Stream = winner,
            WebViewFallbackVideoId = winner is null && query.AllowWebViewFallback && !string.IsNullOrWhiteSpace(query.VideoId)
                ? query.VideoId
                : null,
            Attempts = attempts,
            UsedAuthCookies = hasAuth,
            TotalMs = (int)totalSw.ElapsedMilliseconds,
            RoutingMode = RoutingMode,
            FallbackStreams = fallbacks
        };
    }

    private async Task<bool> ProbeStreamAsync(ResolvedStream stream, CancellationToken ct, bool tolerantForAddon = false)
    {
        if (stream.Url.IsFile)
        {
            stream.ProbeStatus = File.Exists(stream.Url.LocalPath) ? 200 : 404;
            return stream.ProbeStatus == 200;
        }

        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, stream.Url);
            req.Headers.Range = new RangeHeaderValue(0, 1);
            foreach (var (k, v) in stream.Headers)
                req.Headers.TryAddWithoutValidation(k, v);

            using var resp = await _probeHttp.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            stream.ProbeStatus = (int)resp.StatusCode;
            if (resp.Content.Headers.ContentRange?.Length is long totalLen && totalLen > 0)
                stream.TotalBytes = totalLen;
            else if (resp.Content.Headers.ContentLength is long cl && cl > 1000)
                stream.TotalBytes = cl;

            // Some addon CDNs reject 1-byte Range probes (405/403/416) yet stream cleanly in libmpv with headers.
            if (tolerantForAddon && stream.ProbeStatus is 405 or 403 or 416)
                return true;
            return stream.ProbeStatus is 200 or 206;
        }
        catch
        {
            stream.ProbeStatus = 0;
            return tolerantForAddon;
        }
    }

    private void CacheStream(string videoId, ResolvedStream winner, IReadOnlyList<ResolvedStream> fallbacks)
    {
        lock (_cacheLock)
        {
            if (_streamCache.Count >= MaxCacheEntries)
            {
                var oldest = _streamCache.OrderBy(kv => kv.Value.CachedAt).First().Key;
                _streamCache.Remove(oldest);
            }
            _streamCache[videoId] = new CachedEntry(winner, fallbacks, DateTimeOffset.UtcNow);
        }
    }
}
