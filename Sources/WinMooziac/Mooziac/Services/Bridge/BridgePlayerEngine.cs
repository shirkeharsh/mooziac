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

    public ResolvedStream? ActiveStream { get; private set; }
    public string ActiveBadgeText { get; private set; } = "";
    public string ActiveDetailText { get; private set; } = "";
    public bool IsActive { get; private set; }

    public event Action<string, StreamProviderKind?>? SourceBadgeChanged;
    public event Action<string, string, StreamProviderKind?>? SourceDetailChanged;

    private BridgePlayerEngine() { }

    public bool IsEnabled => SettingsService.Shared.Read(d => d.BridgeEnabled);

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
        var cts = new CancellationTokenSource();
        _resolveCts = cts;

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

        try
        {
            WebViewTokenBridge.Shared.InitializeBridgeHooks();
            var result = await StreamBridgeResolver.Shared.ResolveAsync(query, cts.Token).ConfigureAwait(false);
            if (cts.IsCancellationRequested) return true;

            if (result.Stream is null)
            {
                ClearActive(notify: true);
                return false;
            }

            _pendingFallbacks = result.FallbackStreams;
            if (await TryStartStreamOnUiThreadAsync(result.Stream, query, artworkUrl, autoplay).ConfigureAwait(false))
                return true;

            // Try lower-ranked fallback streams before falling back to WebView2.
            foreach (var fb in _pendingFallbacks)
            {
                if (cts.IsCancellationRequested) return true;
                if (await TryStartStreamOnUiThreadAsync(fb, query, artworkUrl, autoplay).ConfigureAwait(false))
                    return true;
            }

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

    private Task<bool> TryStartStreamOnUiThreadAsync(ResolvedStream stream, StreamQuery query, string artworkUrl, bool autoplay)
    {
        var tcs = new TaskCompletionSource<bool>();
        NowPlayingManager.Shared.Enqueue(() =>
        {
            try
            {
                tcs.TrySetResult(TryStartStream(stream, query, artworkUrl, autoplay));
            }
            catch
            {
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

        bool started = NativeAudioPlayer.Shared.PlayStreamUri(
            trackId: query.VideoId,
            pathOrUrl: targetPath,
            title: title,
            artist: artist,
            artworkUrl: art,
            durationSec: dur,
            autoplay: autoplay);

        if (!started) return false;

        ActiveStream = stream;
        IsActive = true;
        bool isCached = stream.Url.IsFile || stream.Detail.Contains("cache", StringComparison.OrdinalIgnoreCase);
        ActiveBadgeText = stream.IsLossless
            ? $"{stream.Provider.Badge()} · LOSSLESS"
            : stream.Provider.Badge();
        ActiveDetailText = $"{stream.Provider.Badge()} · {stream.QualitySummary}{(isCached ? " · CACHED" : "")}";
        SourceBadgeChanged?.Invoke(ActiveBadgeText, stream.Provider);
        SourceDetailChanged?.Invoke(ActiveBadgeText, ActiveDetailText, stream.Provider);
        return true;
    }
}
