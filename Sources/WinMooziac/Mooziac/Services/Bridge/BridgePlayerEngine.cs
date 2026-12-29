using Mooziac.Core.Services;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Bridge;

/// <summary>
/// Native stream playback engine mirroring macOS BridgePlayerEngine.swift.
/// Resolves via StreamBridgeResolver (Disk Cache -> Addons -> JioSaavn / InnerTube)
/// and feeds direct URLs / local cached files into NativeAudioPlayer (NAudio + EQ)
/// with zero WebView2 playback overhead and automatic candidate failover.
/// </summary>
public sealed class BridgePlayerEngine
{
    public static BridgePlayerEngine Shared { get; } = new();

    private CancellationTokenSource? _resolveCts;
    private IReadOnlyList<ResolvedStream> _pendingFallbacks = [];
    private StreamQuery? _activeQuery;
    private string _activeArtworkUrl = "";
    private readonly object _queueLock = new();
    private readonly List<StreamQuery> _playHistory = [];
    private readonly List<StreamQuery> _userQueue = [];
    private readonly List<StreamQuery> _upNextQueue = [];
    private readonly Dictionary<string, string> _artworkByVideoId = new(StringComparer.Ordinal);
    private CancellationTokenSource? _prefetchCts;
    private int _skipInFlight;
    private int _playRequestGen;
    private string? _expectedQueueVideoId;
    private readonly Dictionary<string, int> _mpvRetryCounts = new(StringComparer.Ordinal);

    public ResolvedStream? ActiveStream { get; private set; }
    public StreamQuery? ActiveQuerySnapshot => _activeQuery;
    public string ActiveFallbackReason { get; private set; } = "";
    public string ActiveBadgeText { get; private set; } = "";
    public string ActiveDetailText { get; private set; } = "";
    public bool IsActive { get; private set; }

    /// <summary>Instant seek-preserving source & multi-addon switcher ("auto", "addon:&lt;id&gt;", "saavn", "ytm").</summary>
    public async Task<(ResolvedStream? Stream, string FallbackReason)> SwitchStreamSourceAsync(string sourceKey)
    {
        if (sourceKey.StartsWith("addon:", StringComparison.OrdinalIgnoreCase))
        {
            string addonId = sourceKey["addon:".Length..];
            AddonStreamProvider.Shared.PreferredAddonId = addonId;
            StreamBridgeResolver.Shared.RoutingMode = StreamRoutingMode.Auto;
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = StreamRoutingMode.Auto.ToStorageString(), "bridgeRoutingMode");
        }
        else if (sourceKey.Equals("saavn", StringComparison.OrdinalIgnoreCase))
        {
            AddonStreamProvider.Shared.PreferredAddonId = null;
            StreamBridgeResolver.Shared.IsJioSaavnEnabled = true;
            StreamBridgeResolver.Shared.RoutingMode = StreamRoutingMode.JioSaavnFirst;
            SettingsService.Shared.Update(d =>
            {
                d.BridgeJioSaavnEnabled = true;
                d.BridgeRoutingMode = StreamRoutingMode.JioSaavnFirst.ToStorageString();
            }, "bridgeRoutingMode");
        }
        else if (sourceKey.Equals("ytm", StringComparison.OrdinalIgnoreCase))
        {
            AddonStreamProvider.Shared.PreferredAddonId = null;
            StreamBridgeResolver.Shared.RoutingMode = StreamRoutingMode.InnerTubeFirst;
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = StreamRoutingMode.InnerTubeFirst.ToStorageString(), "bridgeRoutingMode");
        }
        else
        {
            AddonStreamProvider.Shared.PreferredAddonId = null;
            StreamBridgeResolver.Shared.RoutingMode = StreamRoutingMode.Auto;
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = StreamRoutingMode.Auto.ToStorageString(), "bridgeRoutingMode");
        }
        WebViewTokenBridge.Shared.PersistAddons();
        StreamBridgeResolver.Shared.ClearCaches();

        var query = _activeQuery;
        if (query is null || string.IsNullOrWhiteSpace(query.VideoId))
            return (null, "");

        double resumeSec = NativeAudioPlayer.Shared.GetCurrentTime();
        string art = _activeArtworkUrl;
        _expectedQueueVideoId = query.VideoId;
        var res = await StreamBridgeResolver.Shared.ResolveAsync(query).ConfigureAwait(false);
        ActiveFallbackReason = res.Stream?.FallbackReason ?? StreamBridgeResolver.Shared.LastFallbackReason;
        if (res.Stream is null)
            return (null, string.IsNullOrWhiteSpace(ActiveFallbackReason) ? "No fallback stream available" : ActiveFallbackReason);

        int gen = Interlocked.Increment(ref _playRequestGen);
        _pendingFallbacks = res.FallbackStreams;
        bool ok = await TryStartStreamOnUiThreadAsync(res.Stream, query, art, autoplay: true, gen).ConfigureAwait(false);
        if (ok && resumeSec > 1.0)
        {
            _ = Task.Run(async () =>
            {
                await Task.Delay(350).ConfigureAwait(false);
                NowPlayingManager.Shared.Enqueue(() => NativeAudioPlayer.Shared.Seek(resumeSec));
            });
        }
        return (ok ? res.Stream : null, ActiveFallbackReason);
    }

    public event Action<string, StreamProviderKind?>? SourceBadgeChanged;
    public event Action<string, string, StreamProviderKind?>? SourceDetailChanged;

    private BridgePlayerEngine()
    {
        NativeAudioPlayer.Shared.MpvStreamErrorFallbackRequested += OnMpvStreamErrorFallback;
    }

    private void OnMpvStreamErrorFallback(string videoId, int errorCode)
    {
        var query = _activeQuery;
        var failed = ActiveStream;
        if (!IsActive || query is null || query.VideoId != videoId) return;

        int attempts;
        lock (_queueLock)
        {
            attempts = _mpvRetryCounts.TryGetValue(videoId, out int c) ? c : 0;
            if (attempts >= 2)
            {
                BridgeIssueLogger.Shared.Warn("BRIDGE_ENGINE", $"MPV fallback limit reached for vid={videoId} (err={errorCode})");
                return;
            }
            _mpvRetryCounts[videoId] = attempts + 1;
        }

        if (failed is { Provider: StreamProviderKind.InnerTube })
        {
            if (failed.Url.IsFile)
                StreamAudioCache.Shared.Remove(videoId);
            else
                InnerTubeStreamProvider.Shared.ExcludeClientByLabel(videoId, failed.Detail);
        }

        // First try remaining queued fallback candidates immediately
        if (_pendingFallbacks.Count > 0)
        {
            var next = _pendingFallbacks[0];
            _pendingFallbacks = _pendingFallbacks.Skip(1).ToList();
            BridgeIssueLogger.Shared.Info("BRIDGE_ENGINE", $"MPV err={errorCode} -> trying fallback {next.Provider.Badge()} {next.Detail} for vid={videoId}");
            int gen = Volatile.Read(ref _playRequestGen);
            if (TryStartStream(next, query, _activeArtworkUrl, autoplay: true))
                return;
            _ = gen;
        }

        // Otherwise re-resolve fresh (failed InnerTube client is now excluded for 10m!)
        BridgeIssueLogger.Shared.Info("BRIDGE_ENGINE", $"MPV err={errorCode} -> re-resolving fresh client for vid={videoId} (attempt {attempts + 1}/2)");
        string art = _activeArtworkUrl;
        _expectedQueueVideoId = videoId; // preserve Up Next queue & retry counter
        _ = Task.Run(async () =>
        {
            await TryPlayAsync(videoId, query.Title, query.Artist, art, query.DurationSec, autoplay: true).ConfigureAwait(false);
        });
    }

    public bool IsEnabled => SettingsService.Shared.Read(d => d.BridgeEnabled);

    public IReadOnlyList<StreamQuery> UpNextSnapshot
    {
        get { lock (_queueLock) return [.. _userQueue, .. _upNextQueue]; }
    }

    public void EnqueueUserNext(string videoId, string title, string artist, string artworkUrl = "")
    {
        if (string.IsNullOrWhiteSpace(videoId)) return;
        lock (_queueLock)
        {
            _userQueue.Insert(0, new StreamQuery { VideoId = videoId, Title = title, Artist = artist });
            if (!string.IsNullOrWhiteSpace(artworkUrl)) _artworkByVideoId[videoId] = artworkUrl;
        }
        BridgeIssueLogger.Shared.Info("QUEUE", $"PLAY_NEXT '{title}' (vid={videoId})");
    }

    public void AppendToQueue(string videoId, string title, string artist, string artworkUrl = "")
    {
        if (string.IsNullOrWhiteSpace(videoId)) return;
        lock (_queueLock)
        {
            _userQueue.Add(new StreamQuery { VideoId = videoId, Title = title, Artist = artist });
            if (!string.IsNullOrWhiteSpace(artworkUrl)) _artworkByVideoId[videoId] = artworkUrl;
        }
        BridgeIssueLogger.Shared.Info("QUEUE", $"ADD_TO_QUEUE '{title}' (vid={videoId})");
    }

    public async Task<bool> PlayNextAsync()
    {
        if (Interlocked.CompareExchange(ref _skipInFlight, 1, 0) != 0)
            return false;
        try
        {
            StreamQuery? next = null;
            string artwork = "";
            StreamQuery? current;
            lock (_queueLock)
            {
                current = _activeQuery;
                if (current is not null && !string.IsNullOrWhiteSpace(current.VideoId))
                {
                    if (_playHistory.Count == 0 || _playHistory[^1].VideoId != current.VideoId)
                    {
                        _playHistory.Add(current);
                        if (_playHistory.Count > 50) _playHistory.RemoveAt(0);
                    }
                }

                if (_userQueue.Count > 0)
                {
                    next = _userQueue[0];
                    _userQueue.RemoveAt(0);
                }
                else if (_upNextQueue.Count > 0)
                {
                    next = _upNextQueue[0];
                    _upNextQueue.RemoveAt(0);
                }
                if (next is not null) _artworkByVideoId.TryGetValue(next.VideoId, out artwork!);
            }

            // If queue is empty, fetch live WatchNext suggestions immediately (never replay the same song!).
            if (next is null && current is not null && !string.IsNullOrWhiteSpace(current.VideoId))
            {
                var suggestions = await SmartRadioService.Shared.FetchSuggestionsAsync(current.VideoId).ConfigureAwait(false);
                var pick = suggestions.FirstOrDefault(s => s.VideoId != current.VideoId);
                if (pick is not null)
                {
                    next = new StreamQuery { VideoId = pick.VideoId, Title = pick.Title, Artist = pick.Artist };
                    artwork = pick.ArtworkUrl;
                    lock (_queueLock)
                    {
                        foreach (var extra in suggestions.Skip(1))
                        {
                            if (string.IsNullOrWhiteSpace(extra.VideoId) || extra.VideoId == current.VideoId) continue;
                            _upNextQueue.Add(new StreamQuery { VideoId = extra.VideoId, Title = extra.Title, Artist = extra.Artist });
                            if (!string.IsNullOrWhiteSpace(extra.ArtworkUrl)) _artworkByVideoId[extra.VideoId] = extra.ArtworkUrl;
                        }
                    }
                }
            }

            if (next is null) return false;
            var target = next;
            string art = artwork ?? "";
            _expectedQueueVideoId = target.VideoId;
            BridgeIssueLogger.Shared.Info("BRIDGE_ENGINE", $"AutoAdvance -> vid={target.VideoId} title='{target.Title}'");
            NowPlayingManager.Shared.Enqueue(() =>
                _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(target.VideoId, target.Title, target.Artist, art, autoplay: true));
            return true;
        }
        finally
        {
            Interlocked.Exchange(ref _skipInFlight, 0);
        }
    }

    public Task<bool> PlayPreviousAsync()
    {
        // If >3s into track, restart current track (exact macOS behavior).
        if (NativeAudioPlayer.Shared.GetCurrentTime() > 3.0)
        {
            NowPlayingManager.Shared.Enqueue(() => NativeAudioPlayer.Shared.Seek(0.0));
            return Task.FromResult(true);
        }

        StreamQuery? prev = null;
        string artwork = "";
        lock (_queueLock)
        {
            if (_playHistory.Count > 0)
            {
                prev = _playHistory[^1];
                _playHistory.RemoveAt(_playHistory.Count - 1);
                if (_activeQuery is not null && !string.IsNullOrWhiteSpace(_activeQuery.VideoId))
                    _upNextQueue.Insert(0, _activeQuery);
                _artworkByVideoId.TryGetValue(prev.VideoId, out artwork!);
            }
        }

        if (prev is null)
        {
            NowPlayingManager.Shared.Enqueue(() => NativeAudioPlayer.Shared.Seek(0.0));
            return Task.FromResult(true);
        }

        var target = prev;
        string art = artwork ?? "";
        NowPlayingManager.Shared.Enqueue(() =>
            _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(target.VideoId, target.Title, target.Artist, art, autoplay: true));
        return Task.FromResult(true);
    }

    private void PrefetchUpNextQueue(string videoId)
    {
        if (string.IsNullOrWhiteSpace(videoId)) return;
        lock (_queueLock)
        {
            if (_upNextQueue.Count >= 4) return;
        }
        try { _prefetchCts?.Cancel(); } catch { }
        var cts = new CancellationTokenSource();
        _prefetchCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                var items = await SmartRadioService.Shared.FetchSuggestionsAsync(videoId, cts.Token).ConfigureAwait(false);
                if (cts.IsCancellationRequested || items.Count == 0) return;
                lock (_queueLock)
                {
                    var existing = new HashSet<string>(_upNextQueue.Select(q => q.VideoId), StringComparer.Ordinal) { videoId };
                    foreach (var it in items)
                    {
                        if (string.IsNullOrWhiteSpace(it.VideoId) || !existing.Add(it.VideoId)) continue;
                        _upNextQueue.Add(new StreamQuery { VideoId = it.VideoId, Title = it.Title, Artist = it.Artist });
                        if (!string.IsNullOrWhiteSpace(it.ArtworkUrl)) _artworkByVideoId[it.VideoId] = it.ArtworkUrl;
                    }
                }
            }
            catch { }
        });
    }

    /// <summary>
    /// Attempts to resolve and play a track natively via the Stream Bridge.
    /// Returns true if a native stream started playing; false if caller should fall back to WebView2.
    /// </summary>
    public async Task<bool> TryPlayAsync(
        string videoId,
        string title,
        string artist,
        string artworkUrl,
        double durationSec = 0,
        bool autoplay = true)
    {
        if (!IsEnabled || string.IsNullOrWhiteSpace(videoId))
            return false;

        CancelPending();
        int reqGen = Interlocked.Increment(ref _playRequestGen);
        var cts = new CancellationTokenSource();
        _resolveCts = cts;

        // If the user explicitly clicked a new track (not popped from queue), clear stale Up Next items.
        if (_expectedQueueVideoId != videoId)
        {
            lock (_queueLock)
            {
                _upNextQueue.Clear();
                _mpvRetryCounts.Remove(videoId);
            }
        }
        _expectedQueueVideoId = null;

        var query = new StreamQuery
        {
            VideoId = videoId,
            Title = title,
            Artist = artist,
            DurationSec = durationSec,
            PreferHighQuality = true,
            AllowWebViewFallback = true
        };
        _activeQuery = query;
        _activeArtworkUrl = artworkUrl;
        if (!string.IsNullOrWhiteSpace(artworkUrl))
        {
            lock (_queueLock) _artworkByVideoId[videoId] = artworkUrl;
        }

        try
        {
            WebViewTokenBridge.Shared.InitializeBridgeHooks();
            var result = await StreamBridgeResolver.Shared.ResolveAsync(query, cts.Token).ConfigureAwait(false);
            if (cts.IsCancellationRequested) return true;

            if (result.Stream is null)
            {
                BridgeIssueLogger.Shared.Error("BRIDGE_ENGINE", $"No stream resolved for vid={videoId} title='{title}'");
                ClearActive(notify: true);
                return false;
            }

            BridgeIssueLogger.Shared.Info("BRIDGE_ENGINE", $"Resolved vid={videoId} -> {result.Stream.Provider.Badge()} {result.Stream.MimeType} {result.Stream.BitrateKbps}kbps ({result.Stream.Detail})");
            _pendingFallbacks = result.FallbackStreams;
            if (await TryStartStreamOnUiThreadAsync(result.Stream, query, artworkUrl, autoplay, reqGen).ConfigureAwait(false))
                return true;

            if (reqGen != Volatile.Read(ref _playRequestGen)) return true;
            BridgeIssueLogger.Shared.Warn("BRIDGE_ENGINE", $"Primary failed to start for vid={videoId} ({result.Stream.Provider.Badge()} {result.Stream.MimeType}), trying {_pendingFallbacks.Count} fallback(s)");
            // Try lower-ranked fallback streams before falling back.
            foreach (var fb in _pendingFallbacks)
            {
                if (cts.IsCancellationRequested || reqGen != Volatile.Read(ref _playRequestGen)) return true;
                if (await TryStartStreamOnUiThreadAsync(fb, query, artworkUrl, autoplay, reqGen).ConfigureAwait(false))
                {
                    BridgeIssueLogger.Shared.Info("BRIDGE_ENGINE", $"Fallback started for vid={videoId} -> {fb.Provider.Badge()} {fb.MimeType}");
                    return true;
                }
            }

            BridgeIssueLogger.Shared.Error("BRIDGE_ENGINE", $"All candidates failed to start for vid={videoId}");
            ClearActive(notify: true);
            return false;
        }
        catch (OperationCanceledException)
        {
            return false;
        }
        catch (Exception ex)
        {
            BridgeIssueLogger.Shared.Warn("BRIDGE_ENGINE", $"TryPlayAsync failed: {ex.Message}");
            ClearActive(notify: true);
            return false;
        }
    }

    public void CancelPending()
    {
        Interlocked.Increment(ref _playRequestGen);
        try { _resolveCts?.Cancel(); } catch { }
        try { _resolveCts?.Dispose(); } catch { }
        _resolveCts = null;
    }

    public void ClearActive(bool notify = false)
    {
        ActiveStream = null;
        _pendingFallbacks = [];
        _activeQuery = null;
        ActiveBadgeText = "";
        ActiveDetailText = "";
        IsActive = false;
        if (notify)
            NowPlayingManager.Shared.Enqueue(() =>
            {
                SourceBadgeChanged?.Invoke("", null);
                SourceDetailChanged?.Invoke("", "", null);
            });
    }

    public void SetLocalSourceActive(string? fileExt = null)
    {
        ActiveStream = null;
        _pendingFallbacks = [];
        _activeQuery = null;
        IsActive = false;
        ActiveBadgeText = "LOCAL";
        ActiveDetailText = string.IsNullOrWhiteSpace(fileExt)
            ? "LOCAL · OFFLINE FILE"
            : $"LOCAL · {fileExt.TrimStart('.').ToUpperInvariant()}";
        NowPlayingManager.Shared.Enqueue(() =>
        {
            SourceBadgeChanged?.Invoke(ActiveBadgeText, null);
            SourceDetailChanged?.Invoke(ActiveBadgeText, ActiveDetailText, null);
        });
    }

    private Task<bool> TryStartStreamOnUiThreadAsync(ResolvedStream stream, StreamQuery query, string artworkUrl, bool autoplay, int reqGen)
    {
        var tcs = new TaskCompletionSource<bool>();
        NowPlayingManager.Shared.Enqueue(() =>
        {
            try
            {
                if (reqGen != Volatile.Read(ref _playRequestGen))
                {
                    tcs.TrySetResult(true);
                    return;
                }
                tcs.TrySetResult(TryStartStream(stream, query, artworkUrl, autoplay));
            }
            catch (Exception ex)
            {
                BridgeIssueLogger.Shared.Error("BRIDGE_ENGINE", $"TryStartStream threw: {ex.GetType().Name}: {ex.Message}");
                tcs.TrySetResult(false);
            }
        });
        return tcs.Task;
    }

    private bool TryStartStream(ResolvedStream stream, StreamQuery query, string artworkUrl, bool autoplay)
    {
        string targetPath = stream.Url.IsFile ? stream.Url.LocalPath : stream.Url.ToString();
        string title = !string.IsNullOrWhiteSpace(query.Title) ? query.Title : stream.MatchedTitle;
        string artist = !string.IsNullOrWhiteSpace(query.Artist) ? query.Artist : stream.MatchedArtist;
        string art = !string.IsNullOrWhiteSpace(artworkUrl) ? artworkUrl : stream.ArtworkUrl;
        double dur = stream.MatchedDurationSec > 0 ? stream.MatchedDurationSec : query.DurationSec;

        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (stream.Headers is not null)
        {
            foreach (var kv in stream.Headers)
                headers[kv.Key] = kv.Value;
        }
        if (stream.Provider == StreamProviderKind.InnerTube && !stream.Url.IsFile)
        {
            bool isMusicHost = stream.Detail.StartsWith("VISIONOS", StringComparison.OrdinalIgnoreCase)
                || stream.Detail.StartsWith("WEB_REMIX", StringComparison.OrdinalIgnoreCase);
            string origin = isMusicHost ? "https://music.youtube.com" : "https://www.youtube.com";
            headers.TryAdd("Origin", origin);
            headers.TryAdd("Referer", origin + "/");
        }

        bool started = NativeAudioPlayer.Shared.PlayStreamUri(
            trackId: query.VideoId,
            pathOrUrl: targetPath,
            title: title,
            artist: artist,
            artworkUrl: art,
            durationSec: dur,
            autoplay: autoplay,
            headers: headers);

        if (!started) return false;

        ActiveStream = stream;
        ActiveFallbackReason = stream.FallbackReason;
        IsActive = true;
        bool isCached = stream.Url.IsFile || stream.Detail.Contains("cache", StringComparison.OrdinalIgnoreCase);
        ActiveBadgeText = stream.IsLossless
            ? $"{stream.ActiveSourceDisplayName.ToUpperInvariant()} · LOSSLESS"
            : stream.ActiveSourceDisplayName.ToUpperInvariant();
        ActiveDetailText = $"{stream.ActiveSourceDisplayName} · {stream.QualitySummary}{(isCached ? " · CACHED" : "")}";
        SourceBadgeChanged?.Invoke(ActiveBadgeText, stream.Provider);
        SourceDetailChanged?.Invoke(ActiveBadgeText, ActiveDetailText, stream.Provider);
        HistoryManager.Shared.TrackDidStartOnline(title, artist, "", art, query.VideoId, dur);
        PrefetchUpNextQueue(query.VideoId);
        return true;
    }
}
