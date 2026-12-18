namespace Mooziac.Services.Playback;

/// <summary>
/// Shared DOM helper JS for querying, moving, and clicking ytmusic-player-queue-item rows.
/// Mirrors QueueNodes.swift.
/// </summary>
public static class QueueNodes
{
    public const string HelperJs = """
        function mooziacQueueNodes() {
            function vis(n) {
                return !!n && document.body.contains(n) && (n.offsetWidth > 0 || n.offsetHeight > 0 || n.offsetParent !== null);
            }
            var all = Array.from(document.querySelectorAll('ytmusic-player-queue-item'));
            var groups = [];
            all.forEach(function(n) {
                var root = n.closest('ytmusic-player-queue') || document;
                var g = null;
                for (var i = 0; i < groups.length; i++) {
                    if (groups[i].root === root) { g = groups[i]; break; }
                }
                if (!g) { g = { root: root, items: [] }; groups.push(g); }
                g.items.push(n);
            });
            var best = null;
            groups.forEach(function(g) {
                g.visible = g.items.filter(vis);
                g.score = g.visible.length * 1000 + g.items.length;
                if (!best || g.score > best.score) best = g;
            });
            if (!best) return [];
            return best.visible.length ? best.visible : best.items;
        }
        """;
}
