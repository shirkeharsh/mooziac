using System.Text.Json;
using Mooziac.Controls.Web;
using Mooziac.Core.Services.Network;

namespace Mooziac.Services.Playback;

public sealed record QueueItemInfo(
    int Index,
    string Title,
    string Artist,
    bool IsSelected,
    string ArtworkUrl = "",
    string Duration = "",
    string VideoId = "",
    bool IsDomBacked = true);

/// <summary>
/// Reads, plays, reorders, and removes items in the live YouTube Music DOM queue,
/// with Polymer/Redux store and InnerTube /youtubei/v1/next fallbacks.
/// Mirrors Queue.swift + QueueNodes.swift.
/// </summary>
public sealed class QueueBridge
{
    private static readonly Lazy<QueueBridge> LazyInstance = new(() => new QueueBridge());
    public static QueueBridge Shared => LazyInstance.Value;

    private YTMWebView? _webView;
    private readonly Dictionary<string, (DateTime FetchedUtc, YtmWatchNextSnapshot Snapshot)> _watchNextCache = new(StringComparer.Ordinal);
    private string _inFlightVideoId = string.Empty;
    private Task<YtmWatchNextSnapshot>? _inFlightWatchNextTask;

    public void AttachWebView(YTMWebView webView) => _webView = webView;

    public async Task<(List<QueueItemInfo> Items, List<QueueItemInfo> AutomixItems)> FetchUpNextSnapshotAsync(string? currentVideoId = null)
    {
        if (_webView is null) return ([], []);

        string js = $$"""
            (function() {
                {{QueueNodes.HelperJs}}
                function extractVid(node) {
                    if (!node) return '';
                    try {
                        var v = node.getAttribute('video-id') || node.getAttribute('data-video-id') || node.getAttribute('data-id');
                        if (v) return v;
                        var a = node.querySelector('a[href*="v="]');
                        if (a) {
                            var m = a.getAttribute('href').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                            if (m) return m[1];
                        }
                        var tm = (node.innerHTML || '').match(/\/vi\/([A-Za-z0-9_-]{11})\//);
                        if (tm) return tm[1];
                    } catch(e) {}
                    return '';
                }
                function readText(obj) {
                    if (!obj) return '';
                    if (typeof obj === 'string') return obj;
                    if (obj.runs && obj.runs.length > 0) {
                        var out = '';
                        for (var r = 0; r < obj.runs.length; r++) out += (obj.runs[r].text || '');
                        return out;
                    }
                    return obj.simpleText || '';
                }
                function formatSecs(sec) {
                    var s = Number(sec);
                    if (!isFinite(s) || s <= 0) return '';
                    var m = Math.floor(s / 60);
                    var r = Math.floor(s % 60);
                    return m + ':' + (r < 10 ? '0' : '') + r;
                }
                function pushModelItems(raw, seen, target, domBacked) {
                    if (!raw || !Array.isArray(raw) || raw.length === 0) return;
                    for (var j = 0; j < raw.length; j++) {
                        var entry = raw[j];
                        var data = (entry && (entry.playlistPanelVideoRenderer || entry)) || null;
                        if (!data) continue;
                        var tText = readText(data.title).trim();
                        if (!tText) continue;
                        var aText = readText(data.shortBylineText || data.longBylineText).split('•')[0].trim();
                        var vId = data.videoId || (data.navigationEndpoint && data.navigationEndpoint.watchEndpoint && data.navigationEndpoint.watchEndpoint.videoId) || '';
                        var oKey = vId ? ('vid:' + vId) : (tText.toLowerCase() + '___' + aText.toLowerCase());
                        if (seen[oKey]) continue;
                        seen[oKey] = true;
                        var dText = readText(data.lengthText).trim() || formatSecs(data.lengthSeconds);
                        var pArt = (data.thumbnail && data.thumbnail.thumbnails && data.thumbnail.thumbnails.length > 0)
                            ? (data.thumbnail.thumbnails[data.thumbnail.thumbnails.length - 1].url || '') : '';
                        target.push({
                            index: j,
                            title: tText,
                            artist: aText,
                            isSelected: !!data.selected,
                            artworkUrl: pArt,
                            duration: dText,
                            videoId: vId,
                            isDomBacked: domBacked
                        });
                    }
                }
                try {
                    var res = [];
                    var automix = [];
                    var seen = {};

                    // Priority 1: Live DOM queue items via shared mooziacQueueNodes + Polymer data fallback
                    var primaryContainer = document.querySelector('ytmusic-player-queue #contents') ||
                                           document.querySelector('#queue #contents') ||
                                           document.querySelector('ytmusic-player-queue');
                    var rawItems = primaryContainer ? Array.from(primaryContainer.querySelectorAll('ytmusic-player-queue-item')) : [];
                    if (!rawItems || rawItems.length === 0) {
                        rawItems = mooziacQueueNodes();
                    }
                    if (rawItems && rawItems.length > 0) {
                        for (var i = 0; i < rawItems.length; i++) {
                            var item = rawItems[i];
                            if (!document.body.contains(item)) continue;
                            var dd = null;
                            try {
                                dd = item.data ? (item.data.playlistPanelVideoRenderer || item.data) : null;
                                if (!dd && item.__data) dd = item.__data.data ? (item.__data.data.playlistPanelVideoRenderer || item.__data.data) : item.__data;
                            } catch(e) {}

                            var t = item.querySelector('.song-title, .title, [class*="title"]');
                            var a = item.querySelector('.byline, .artist, [class*="byline"]');
                            var d = item.querySelector('.duration');

                            var titleVal = (t && t.textContent) ? t.textContent.trim() : '';
                            if (!titleVal && dd) titleVal = readText(dd.title).trim();
                            if (!titleVal) continue;

                            var artistVal = (a && a.textContent) ? a.textContent.trim() : '';
                            if (!artistVal && dd) artistVal = readText(dd.shortBylineText || dd.longBylineText).split('•')[0].trim();

                            var vidVal = (dd && (dd.videoId || (dd.navigationEndpoint && dd.navigationEndpoint.watchEndpoint && dd.navigationEndpoint.watchEndpoint.videoId))) || extractVid(item);
                            var key = vidVal ? ('vid:' + vidVal) : (titleVal.toLowerCase() + '___' + artistVal.toLowerCase());
                            if (seen[key]) continue;
                            seen[key] = true;

                            var durVal = (d && d.textContent) ? d.textContent.trim() : '';
                            if (!durVal && dd) durVal = readText(dd.lengthText).trim() || formatSecs(dd.lengthSeconds);

                            var artVal = '';
                            var img = item.querySelector('img');
                            if (img && (img.currentSrc || img.src)) artVal = img.currentSrc || img.src;
                            else if (dd && dd.thumbnail && dd.thumbnail.thumbnails && dd.thumbnail.thumbnails.length > 0) {
                                artVal = dd.thumbnail.thumbnails[dd.thumbnail.thumbnails.length - 1].url || '';
                            }

                            var sel = item.hasAttribute('selected') || item.classList.contains('selected') ||
                                      item.getAttribute('play-button-state') === 'playing' || !!(dd && dd.selected);
                            res.push({
                                index: i,
                                title: titleVal,
                                artist: artistVal,
                                isSelected: !!sel,
                                artworkUrl: artVal,
                                duration: durVal,
                                videoId: vidVal || '',
                                isDomBacked: true
                            });
                        }
                    }

                    // Priority 2: Polymer queue model & ytmusic-app Redux store directly
                    if (res.length === 0) {
                        var q = document.querySelector('ytmusic-player-queue');
                        if (q) {
                            var qObj = q.queue || q.playerQueue || (q.data && q.data.queue);
                            pushModelItems(qObj && qObj.items, seen, res, false);
                        }
                    }
                    if (res.length === 0) {
                        var app = document.querySelector('ytmusic-app');
                        var state = app && app.store && typeof app.store.getState === 'function' ? app.store.getState() : null;
                        if (state && state.queue && Array.isArray(state.queue.items)) {
                            pushModelItems(state.queue.items, seen, res, false);
                        }
                    }

                    // Priority 3: Player API playlist fallback
                    if (res.length === 0) {
                        var bar = document.querySelector('ytmusic-player-bar');
                        var api = (bar && bar.playerApi) || document.querySelector('#movie_player');
                        if (api && typeof api.getPlaylist === 'function') {
                            var plist = api.getPlaylist();
                            var curIdx = typeof api.getPlaylistIndex === 'function' ? api.getPlaylistIndex() : 0;
                            var curData = typeof api.getVideoData === 'function' ? api.getVideoData() : null;
                            if (plist && Array.isArray(plist)) {
                                for (var k = 0; k < plist.length; k++) {
                                    var isCur = (k === curIdx);
                                    var vid = (plist[k] && String(plist[k]).match(/^[A-Za-z0-9_-]{11}$/)) ? String(plist[k]) : '';
                                    res.push({
                                        index: k,
                                        title: (isCur && curData && curData.title) ? curData.title : ('Track ' + (k + 1)),
                                        artist: (isCur && curData && curData.author) ? curData.author : '',
                                        isSelected: isCur,
                                        artworkUrl: '',
                                        duration: '',
                                        videoId: vid,
                                        isDomBacked: false
                                    });
                                }
                            }
                        }
                    }

                    // Autoplay / Automix suggestions (matches Queue.swift selector ytmusic-automix-preview-video-renderer)
                    var amNodes = Array.from(document.querySelectorAll('ytmusic-automix-preview-video-renderer')).filter(function(el) {
                        return document.body.contains(el);
                    });
                    for (var m = 0; m < amNodes.length; m++) {
                        var ai = amNodes[m];
                        var add = null;
                        try {
                            add = ai.data ? (ai.data.automixPlaylistVideoRenderer || (ai.data.content && ai.data.content.automixPlaylistVideoRenderer) || ai.data.playlistPanelVideoRenderer || ai.data) : null;
                            if (!add && ai.__data && ai.__data.data) add = ai.__data.data;
                        } catch(e) {}
                        var at = ai.querySelector('.song-title, .title, yt-formatted-string.title, [class*="title"]');
                        var aa = ai.querySelector('.byline, .artist, yt-formatted-string.byline, [class*="byline"]');
                        var ad = ai.querySelector('.duration');
                        var aTitle = (at && at.textContent) ? at.textContent.trim() : readText(add && add.title).trim();
                        if (!aTitle) continue;
                        var aArtist = (aa && aa.textContent) ? aa.textContent.trim() : readText(add && (add.shortBylineText || add.longBylineText)).split('•')[0].trim();
                        var aVid = (add && (add.videoId || (add.navigationEndpoint && add.navigationEndpoint.watchEndpoint && add.navigationEndpoint.watchEndpoint.videoId))) || extractVid(ai);
                        var aDur = (ad && ad.textContent) ? ad.textContent.trim() : (readText(add && add.lengthText).trim() || formatSecs(add && add.lengthSeconds));
                        automix.push({
                            index: m,
                            title: aTitle,
                            artist: aArtist,
                            isSelected: false,
                            artworkUrl: '',
                            duration: aDur,
                            videoId: aVid || '',
                            isDomBacked: true
                        });
                    }

                    var detectedVid = '';
                    try {
                        var mp = document.querySelector('#movie_player');
                        var vd = mp && typeof mp.getVideoData === 'function' ? mp.getVideoData() : null;
                        if (vd && vd.video_id) detectedVid = vd.video_id;
                        if (!detectedVid) {
                            var vm = window.location.href.match(/[?&]v=([A-Za-z0-9_-]{11})/);
                            if (vm) detectedVid = vm[1];
                        }
                    } catch(e) {}

                    return JSON.stringify({ items: res, automix: automix, currentVideoId: detectedVid });
                } catch(e) { return '{"items":[],"automix":[],"currentVideoId":""}'; }
            })();
            """;

        string? raw = await _webView.EvaluateJsAsync(js);
        List<QueueItemInfo> items = [];
        List<QueueItemInfo> automix = [];
        string detectedVid = currentVideoId ?? string.Empty;

        if (!string.IsNullOrEmpty(raw))
        {
            try
            {
                string? json = JsonSerializer.Deserialize<string>(raw);
                if (!string.IsNullOrEmpty(json))
                {
                    using var doc = JsonDocument.Parse(json);
                    items = ParseQueueArray(doc.RootElement, "items");
                    automix = ParseQueueArray(doc.RootElement, "automix");
                    if (string.IsNullOrEmpty(detectedVid) &&
                        doc.RootElement.TryGetProperty("currentVideoId", out var vidEl) &&
                        vidEl.GetString() is { Length: > 0 } dv)
                    {
                        detectedVid = dv;
                    }
                }
            }
            catch { }
        }

        // Priority 4: InnerTube /youtubei/v1/next fallback when mini-player WebView2 DOM has not hydrated queue rows
        if (items.Count <= 1 && automix.Count == 0 && detectedVid.Length == 11)
        {
            var nextSnap = await FetchWatchNextCachedAsync(detectedVid);
            if (nextSnap.Items.Count > 0 || nextSnap.AutomixItems.Count > 0)
            {
                if (items.Count <= 1 && nextSnap.Items.Count > 0)
                {
                    items = nextSnap.Items.Select(x => new QueueItemInfo(
                        Index: x.Index,
                        Title: x.Title,
                        Artist: x.Artist,
                        IsSelected: x.IsSelected || x.VideoId == detectedVid,
                        ArtworkUrl: x.ArtworkUrl,
                        Duration: x.Duration,
                        VideoId: x.VideoId,
                        IsDomBacked: false)).ToList();
                }
                if (automix.Count == 0 && nextSnap.AutomixItems.Count > 0)
                {
                    automix = nextSnap.AutomixItems.Select(x => new QueueItemInfo(
                        Index: x.Index,
                        Title: x.Title,
                        Artist: x.Artist,
                        IsSelected: false,
                        ArtworkUrl: x.ArtworkUrl,
                        Duration: x.Duration,
                        VideoId: x.VideoId,
                        IsDomBacked: false)).ToList();
                }
            }
        }

        return (items, automix);
    }

    private async Task<YtmWatchNextSnapshot> FetchWatchNextCachedAsync(string videoId)
    {
        if (_watchNextCache.TryGetValue(videoId, out var cached) &&
            (DateTime.UtcNow - cached.FetchedUtc).TotalSeconds < 60)
        {
            return cached.Snapshot;
        }

        if (_inFlightWatchNextTask is not null && _inFlightVideoId == videoId)
        {
            return await _inFlightWatchNextTask;
        }

        _inFlightVideoId = videoId;
        var task = YtmClient.Shared.FetchWatchNextQueueAsync(videoId);
        _inFlightWatchNextTask = task;
        try
        {
            var snap = await task;
            _watchNextCache[videoId] = (DateTime.UtcNow, snap);
            return snap;
        }
        catch
        {
            return new YtmWatchNextSnapshot([], []);
        }
        finally
        {
            if (_inFlightVideoId == videoId)
                _inFlightWatchNextTask = null;
        }
    }

    private static List<QueueItemInfo> ParseQueueArray(JsonElement root, string propName)
    {
        var list = new List<QueueItemInfo>();
        if (!root.TryGetProperty(propName, out var arr) || arr.ValueKind != JsonValueKind.Array)
            return list;
        foreach (var el in arr.EnumerateArray())
        {
            bool isDomBacked = !el.TryGetProperty("isDomBacked", out var dbEl) || dbEl.GetBoolean();
            list.Add(new QueueItemInfo(
                Index: el.GetProperty("index").GetInt32(),
                Title: el.GetProperty("title").GetString() ?? "",
                Artist: el.GetProperty("artist").GetString() ?? "",
                IsSelected: el.GetProperty("isSelected").GetBoolean(),
                ArtworkUrl: el.GetProperty("artworkUrl").GetString() ?? "",
                Duration: el.GetProperty("duration").GetString() ?? "",
                VideoId: el.GetProperty("videoId").GetString() ?? "",
                IsDomBacked: isDomBacked));
        }
        return list;
    }

    public async Task<List<QueueItemInfo>> FetchQueueAsync()
    {
        var (items, _) = await FetchUpNextSnapshotAsync();
        return items;
    }

    public Task PlayQueueItemAsync(int index, string videoId = "")
    {
        if (_webView is null) return Task.CompletedTask;
        string vidJson = JsonSerializer.Serialize(videoId ?? string.Empty);
        string js = $$"""
            (function() {
                {{QueueNodes.HelperJs}}
                var wantedVid = {{vidJson}};
                var nodes = mooziacQueueNodes();
                function itemVid(n) {
                    if (!n) return '';
                    try {
                        var dd = n.data ? (n.data.playlistPanelVideoRenderer || n.data) : null;
                        if (!dd && n.__data) dd = n.__data.data ? (n.__data.data.playlistPanelVideoRenderer || n.__data.data) : n.__data;
                        var v = (dd && (dd.videoId || (dd.navigationEndpoint && dd.navigationEndpoint.watchEndpoint && dd.navigationEndpoint.watchEndpoint.videoId))) ||
                                n.getAttribute('video-id') || '';
                        if (v) return v;
                        var a = n.querySelector('a[href*="v="]');
                        if (a) {
                            var m = a.getAttribute('href').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                            if (m) return m[1];
                        }
                    } catch(e) {}
                    return '';
                }
                function simulateClick(el) {
                    if (!el) return;
                    var opts = { bubbles: true, cancelable: true, view: window };
                    el.dispatchEvent(new MouseEvent('mousedown', opts));
                    el.dispatchEvent(new MouseEvent('mouseup', opts));
                    el.click();
                }

                var target = null;
                if (nodes && nodes.length > 0) {
                    if (wantedVid) {
                        for (var i = 0; i < nodes.length; i++) {
                            if (itemVid(nodes[i]) === wantedVid) { target = nodes[i]; break; }
                        }
                    }
                    if (!target && {{index}} >= 0 && nodes.length > {{index}}) {
                        target = nodes[{{index}}];
                    }
                }
                if (target) {
                    var btn = target.querySelector('.play-button, ytmusic-play-button-renderer, .thumbnail-overlay, button') || target;
                    simulateClick(btn);
                    return 'domClicked';
                }
                if (wantedVid) {
                    var app = document.querySelector('ytmusic-app');
                    if (app && typeof app.resolveCommand === 'function') {
                        app.resolveCommand({ watchEndpoint: { videoId: wantedVid, playlistId: 'RDAMVM' + wantedVid } });
                        return 'resolveCommand';
                    }
                }
                return 'miss';
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task PlayAutomixItemAsync(int index, string videoId = "")
    {
        if (_webView is null) return Task.CompletedTask;
        string vidJson = JsonSerializer.Serialize(videoId ?? string.Empty);
        string js = $$"""
            (function() {
                var wantedVid = {{vidJson}};
                var nodes = Array.from(document.querySelectorAll('ytmusic-automix-preview-video-renderer')).filter(function(el) {
                    return document.body.contains(el);
                });
                var target = (nodes.length > {{index}} && {{index}} >= 0) ? nodes[{{index}}] : null;
                if (target) {
                    var btn = target.querySelector('.play-button, ytmusic-play-button-renderer, button, a') || target;
                    var opts = { bubbles: true, cancelable: true, view: window };
                    btn.dispatchEvent(new MouseEvent('mousedown', opts));
                    btn.dispatchEvent(new MouseEvent('mouseup', opts));
                    btn.click();
                    return;
                }
                if (wantedVid) {
                    var app = document.querySelector('ytmusic-app');
                    if (app && typeof app.resolveCommand === 'function') {
                        app.resolveCommand({ watchEndpoint: { videoId: wantedVid, playlistId: 'RDAMVM' + wantedVid } });
                    }
                }
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task RemoveQueueItemAsync(int index)
    {
        if (_webView is null) return Task.CompletedTask;
        string js = $$"""
            (function() {
                {{QueueNodes.HelperJs}}
                var nodes = mooziacQueueNodes();
                if (nodes && nodes.length > {{index}}) {
                    var item = nodes[{{index}}];
                    var rm = item.querySelector('button[aria-label*="Remove"], .remove-button');
                    if (rm) { rm.click(); return; }
                    item.remove();
                    var q = document.querySelector('ytmusic-player-queue');
                    if (q && q.queue && Array.isArray(q.queue.items) && q.queue.items.length > {{index}}) {
                        q.queue.items.splice({{index}}, 1);
                        if (typeof q.notifyPath === 'function') q.notifyPath('queue.items');
                    }
                }
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }

    public Task MoveQueueItemAsync(int fromIndex, int toIndex)
    {
        if (_webView is null || fromIndex == toIndex || fromIndex < 0 || toIndex < 0) return Task.CompletedTask;
        string js = $$"""
            (function() {
                {{QueueNodes.HelperJs}}
                var items = mooziacQueueNodes();
                if (items && items.length > {{fromIndex}} && items.length > {{toIndex}}) {
                    var moved = items[{{fromIndex}}];
                    var target = items[{{toIndex}}];
                    var parent = moved.parentNode;
                    if (parent && moved !== target) {
                        parent.insertBefore(moved, {{fromIndex}} < {{toIndex}} ? target.nextSibling : target);
                    }
                }
                var q = document.querySelector('ytmusic-player-queue');
                if (q && q.queue && Array.isArray(q.queue.items) && q.queue.items.length > {{fromIndex}}) {
                    var movedItem = q.queue.items.splice({{fromIndex}}, 1)[0];
                    if (movedItem) q.queue.items.splice({{toIndex}}, 0, movedItem);
                    if (typeof q.notifyPath === 'function') q.notifyPath('queue.items');
                }
            })();
            """;
        return _webView.EvaluateJsAsync(js);
    }
}
