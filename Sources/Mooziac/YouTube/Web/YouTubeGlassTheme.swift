import Foundation
import WebKit

/// "Glass · Modern" look for the YouTube window: deep purple/indigo gradient backdrop,
/// frosted translucent panels, pill-shaped search + chips, big rounded thumbnails.
///
/// Everything is pure CSS injected at document start, so YouTube's own behaviour is untouched.
/// Selectors are grouped by area so they are easy to tweak if YouTube changes its markup.
public enum YouTubeGlassTheme {
    public static let styleID = "mooziac-glass-theme"

    public static let css = """
    /* ---------- 1. Colour variables (YouTube reads these everywhere) ---------- */
    html, html[dark], :root {
        --mz-glass-bg: rgba(255, 255, 255, 0.08);
        --mz-glass-bg-strong: rgba(255, 255, 255, 0.14);
        --mz-glass-border: rgba(255, 255, 255, 0.16);
        --mz-accent: #ffb8c6;

        --yt-spec-base-background: transparent !important;
        --yt-spec-raised-background: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-menu-background: rgba(52, 22, 34, 0.92) !important;
        --yt-spec-general-background-a: transparent !important;
        --yt-spec-general-background-b: rgba(255, 255, 255, 0.06) !important;
        --yt-spec-general-background-c: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-10-percent-layer: rgba(255, 255, 255, 0.12) !important;
        --yt-spec-badge-chip-background: rgba(255, 255, 255, 0.11) !important;
        --yt-spec-additive-background: rgba(255, 255, 255, 0.09) !important;
        --yt-spec-touch-response: rgba(255, 255, 255, 0.14) !important;
        --yt-spec-text-primary: #ffffff !important;
        --yt-spec-text-secondary: rgba(255, 255, 255, 0.78) !important;
        --yt-spec-static-overlay-background-heavy: rgba(36, 14, 24, 0.78) !important;
    }

    /* ---------- 2. Backdrop: GPU-composited fixed gradient layer (seamless on scroll, zero repaint) ---------- */
    html, body {
        min-height: 100vh !important;
        background: transparent !important;
    }
    body::before {
        content: "";
        position: fixed;
        inset: 0;
        z-index: -1;
        pointer-events: none;
        transform: translateZ(0);
        background:
            radial-gradient(1100px 700px at 100% 100%, rgba(215, 85, 105, 0.38), transparent 60%),
            radial-gradient(900px 600px at 0% 0%, rgba(165, 55, 85, 0.34), transparent 60%),
            linear-gradient(135deg, #2b141d 0%, #3d1c29 48%, #542737 100%);
    }
    html.mooziac-fullscreen body::before {
        display: none !important;
    }
    ytd-app,
    #content.ytd-app,
    ytd-page-manager,
    ytd-browse,
    ytd-two-column-browse-results-renderer,
    ytd-rich-grid-renderer,
    ytd-watch-flexy,
    ytd-watch-flexy #columns,
    #columns,
    #primary,
    #primary-inner,
    #secondary,
    #secondary-inner,
    #related,
    ytd-watch-next-secondary-results-renderer,
    #below,
    ytd-watch-metadata,
    #page-manager {
        background: transparent !important;
    }

    /* ---------- 3. Top bar: translucent strip, pill search (no heavy blur) ---------- */
    #masthead-container.ytd-app,
    ytd-masthead,
    ytd-masthead #container {
        background: rgba(46, 20, 31, 0.86) !important;
        border-bottom: 1px solid var(--mz-glass-border) !important;
    }
    ytd-masthead[dark], ytd-masthead { --yt-spec-base-background: transparent !important; }

    ytd-searchbox #container,
    ytd-searchbox form,
    #search-form {
        background: rgba(255, 255, 255, 0.09) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        overflow: hidden;
    }
    yt-searchbox .ytSearchboxComponentInputBox {
        background: rgba(255, 255, 255, 0.09) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-right: none !important;
        border-radius: 999px 0 0 999px !important;
        overflow: hidden;
    }
    #search-icon-legacy,
    ytd-searchbox #search-icon-legacy,
    yt-searchbox .ytSearchboxComponentSearchButton {
        background: rgba(255, 255, 255, 0.10) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 0 999px 999px 0 !important;
    }
    img, video {
        -webkit-user-select: none !important;
        user-select: none !important;
    }
    #voice-search-button button,
    ytd-masthead #voice-search-button .yt-spec-icon-button-shape,
    ytd-masthead yt-icon-button#guide-button {
        background: rgba(255, 255, 255, 0.10) !important;
    }

    /* ---------- 4. Left guide / sidebar: floating glass panel ---------- */
    tp-yt-app-drawer#guide,
    ytd-guide-renderer#guide-renderer,
    #guide-inner-content,
    ytd-mini-guide-renderer {
        background: transparent !important;
    }
    ytd-guide-renderer#guide-renderer,
    ytd-mini-guide-renderer {
        margin: 8px 0 8px 8px;
        border-radius: 22px;
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border);
        height: calc(100vh - 72px) !important;
    }
    ytd-guide-entry-renderer #endpoint,
    ytd-mini-guide-entry-renderer {
        border-radius: 14px !important;
    }
    ytd-guide-entry-renderer[active] #endpoint,
    ytd-guide-entry-renderer.iron-selected #endpoint,
    ytd-mini-guide-entry-renderer[active] {
        background: var(--mz-glass-bg-strong) !important;
        box-shadow: inset 0 0 0 1px var(--mz-glass-border);
    }
    ytd-guide-entry-renderer #endpoint:hover,
    ytd-mini-guide-entry-renderer:hover {
        background: rgba(255, 255, 255, 0.08) !important;
    }
    ytd-guide-section-renderer,
    ytd-guide-section-renderer #guide-section-title {
        border-color: var(--mz-glass-border) !important;
    }

    /* ---------- 5. Filter chips: glass pills, active chip is solid white ---------- */
    ytd-feed-filter-chip-bar-renderer,
    #chips-wrapper.ytd-feed-filter-chip-bar-renderer,
    yt-chip-cloud-renderer,
    #header.ytd-rich-grid-renderer {
        background: transparent !important;
        border-bottom: none !important;
    }
    yt-chip-cloud-chip-renderer,
    chip-shape button,
    .yt-spec-button-shape-next--tonal.yt-spec-button-shape-next--size-m,
    ytd-feed-filter-chip-bar-renderer chip-shape button {
        background: rgba(255, 255, 255, 0.11) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        color: #fff !important;
    }
    yt-chip-cloud-chip-renderer[selected],
    yt-chip-cloud-chip-renderer[chip-style="STYLE_HOME_FILTER"][selected],
    chip-shape button.ytChipShapeActive,
    chip-shape button[aria-selected="true"] {
        background: #ffffff !important;
        color: #2b141d !important;
        border-color: #ffffff !important;
    }
    yt-chip-cloud-chip-renderer[selected] *,
    chip-shape button.ytChipShapeActive *,
    chip-shape button[aria-selected="true"] * {
        color: #2b141d !important;
    }
    #left-arrow-button, #right-arrow-button,
    #left-arrow, #right-arrow {
        background: transparent !important;
    }

    /* ---------- 6. Video cards: rounded, crisp metadata, low-CPU ---------- */
    ytd-thumbnail,
    ytd-thumbnail a.yt-simple-endpoint,
    yt-thumbnail-view-model,
    .yt-core-image--content-mode-scale-aspect-fill,
    ytd-rich-grid-media #thumbnail,
    ytd-playlist-thumbnail,
    .ytThumbnailViewModelImage {
        border-radius: 18px !important;
        overflow: hidden;
    }
    /* Ensure views, channel, and upload date on Home & grid cards are always readable */
    #metadata-line,
    #metadata-line span,
    ytd-video-meta-block,
    ytd-video-meta-block #metadata-line,
    ytd-video-meta-block #byline-container,
    .yt-content-metadata-view-model-wiz__metadata-row,
    .yt-content-metadata-view-model-wiz__metadata-text,
    .ytContentMetadataViewModelMetadataText,
    yt-lockup-metadata-view-model .yt-core-attributed-string {
        color: rgba(255, 255, 255, 0.78) !important;
        opacity: 1 !important;
        visibility: visible !important;
    }
    #video-title,
    ytd-rich-grid-media #video-title,
    yt-lockup-metadata-view-model h3,
    yt-lockup-metadata-view-model .yt-lockup-metadata-view-model-wiz__title {
        color: #ffffff !important;
    }
    [hidden] {
        display: none !important;
    }
    ytd-thumbnail-overlay-time-status-renderer,
    .badge-shape-wiz,
    yt-thumbnail-badge-view-model .badge-shape-wiz {
        background: rgba(36, 14, 24, 0.82) !important;
        border-radius: 8px !important;
    }
    /* red progress bar stays YouTube red, but rounded like the mock */
    ytd-thumbnail-overlay-resume-playback-renderer #progress {
        border-radius: 0 3px 3px 0;
    }

    /* ---------- 7. Watch page: lightweight panels around the player (max video FPS) ---------- */
    ytd-watch-flexy:not([fullscreen]) #columns.ytd-watch-flexy {
        max-width: 100% !important;
        box-sizing: border-box !important;
        padding-left: 16px !important;
        padding-right: 16px !important;
        gap: 16px !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #primary.ytd-watch-flexy {
        min-width: 0 !important;
        flex: 1 1 0% !important;
        margin-left: 0 !important;
        padding-right: 0 !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #secondary.ytd-watch-flexy {
        width: clamp(300px, 30vw, 440px) !important;
        min-width: 300px !important;
        flex: 0 0 auto !important;
        padding-right: 0 !important;
        margin-right: 0 !important;
    }
    ytd-watch-flexy:not([theater]):not([fullscreen]) #player-container-outer,
    ytd-watch-flexy:not([theater]):not([fullscreen]) #player-container-inner,
    ytd-watch-flexy:not([theater]):not([fullscreen]) #movie_player {
        max-width: 100% !important;
    }
    #movie_player,
    #player-container.ytd-watch-flexy,
    #player-container-outer {
        border-radius: 18px;
    }
    ytd-comments#comments,
    ytd-watch-metadata #description,
    ytd-watch-next-secondary-results-renderer ytd-compact-video-renderer,
    ytd-engagement-panel-section-list-renderer {
        background: var(--mz-glass-bg) !important;
        border-radius: 18px !important;
    }
    ytd-comments#comments {
        padding: 16px !important;
        box-sizing: border-box !important;
    }
    ytd-watch-metadata #description.ytd-watch-metadata {
        border: 1px solid var(--mz-glass-border);
    }
    ytd-watch-metadata ytd-menu-renderer .yt-spec-button-shape-next--tonal,
    ytd-watch-metadata like-button-view-model button,
    ytd-watch-metadata segmented-like-dislike-button-view-model button {
        background: rgba(255, 255, 255, 0.10) !important;
        border: 1px solid var(--mz-glass-border);
    }

    /* ---------- 8. Popups & menus ---------- */
    tp-yt-paper-dialog,
    ytd-popup-container tp-yt-paper-listbox,
    ytd-menu-popup-renderer,
    ytd-multi-page-menu-renderer,
    ytd-searchbox #search-container .sbdd_b,
    yt-searchbox .ytSearchboxComponentSuggestionsContainer {
        background: rgba(48, 20, 32, 0.92) !important;
        border: 1px solid var(--mz-glass-border);
        border-radius: 18px !important;
    }

    /* ---------- 9. Thin glass scrollbars ---------- */
    ::-webkit-scrollbar { width: 10px; height: 10px; }
    ::-webkit-scrollbar-track { background: transparent; }
    ::-webkit-scrollbar-thumb {
        background: rgba(255, 255, 255, 0.22);
        border-radius: 999px;
        border: 2px solid transparent;
        background-clip: padding-box;
    }
    ::-webkit-scrollbar-thumb:hover { background: rgba(255, 255, 255, 0.36); background-clip: padding-box; }

    /* ---------- 10. Keep Mooziac fullscreen player pure black ---------- */
    html.mooziac-fullscreen, body.mooziac-fullscreen {
        background: #000 !important;
    }
    html.mooziac-fullscreen #movie_player,
    html.mooziac-fullscreen #player-container-outer {
        border-radius: 0 !important;
        box-shadow: none !important;
    }

    /* ---------- 11. Hide redundant web chrome when Native Sidebar + Top Bar are visible ---------- */
    html.mooziac-native-chrome #masthead-container,
    html.mooziac-native-chrome ytd-masthead,
    html.mooziac-native-chrome #guide,
    html.mooziac-native-chrome tp-yt-app-drawer#guide,
    html.mooziac-native-chrome ytd-mini-guide-renderer {
        display: none !important;
    }
    html.mooziac-native-chrome,
    html.mooziac-native-chrome ytd-app,
    html.mooziac-native-chrome #page-manager.ytd-app {
        margin-top: 0 !important;
        margin-left: 0 !important;
        --ytd-masthead-height: 0px !important;
    }
    """

    /// Injected at document start so there is no flash of the stock dark theme.
    /// Re-adds itself if YouTube's SPA navigation ever removes the <style> tag, and
    /// exposes `window.__mooziacSetGlass(bool)` so the theme can be switched live.
    public static var script: WKUserScript {
        return makeScript(nativeChrome: YouTubeSettings.shared.isNativeUIEnabled)
    }

    public static func makeScript(nativeChrome: Bool) -> WKUserScript {
        let escaped = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")

        let source = """
        (function() {
            var ID = '\(styleID)';
            var CSS = `\(escaped)`;
            if (\(nativeChrome ? "true" : "false")) {
                document.documentElement.classList.add('mooziac-native-chrome');
            }

            function install() {
                var target = document.head || document.documentElement;
                if (!target) return;
                var style = document.getElementById(ID);
                if (!style) {
                    style = document.createElement('style');
                    style.id = ID;
                    style.textContent = CSS;
                }
                if (style.parentNode !== target || target.lastElementChild !== style) {
                    target.appendChild(style);
                }
            }
            function remove() {
                var el = document.getElementById(ID);
                if (el) el.remove();
            }

            window.__mooziacSetGlass = function(enabled) { enabled ? install() : remove(); };

            install();
            document.addEventListener('DOMContentLoaded', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-navigate-start', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-navigate-finish', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
            document.addEventListener('yt-page-data-updated', function() {
                if (window.__mooziacGlassWanted !== false) install();
            });
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
