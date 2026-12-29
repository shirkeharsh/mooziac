import Foundation
import WebKit

/// Universal Liquid Glass look for the YouTube view: fully transparent backdrop so the host
/// window's Liquid Glass material shines straight through, neutral frosted panels, pill-shaped
/// search + chips, rounded thumbnails, and live light/dark/accent syncing from Mooziac.
public enum YouTubeGlassTheme {
    public static let styleID = "mooziac-glass-theme"

    public static let css = """
    /* ---------- 1. Colour variables (synced live to Mooziac's universal theme) ---------- */
    :root, html, html[dark] {
        --mz-glass-bg: rgba(255, 255, 255, 0.075);
        --mz-glass-bg-strong: rgba(255, 255, 255, 0.14);
        --mz-glass-border: rgba(255, 255, 255, 0.14);
        --mz-menu-bg: rgba(26, 26, 30, 0.92);
        --mz-badge-bg: rgba(0, 0, 0, 0.74);
        --mz-chip-active-bg: #ffffff;
        --mz-chip-active-fg: #141416;
        --mz-text-primary: #ffffff;
        --mz-text-secondary: rgba(255, 255, 255, 0.72);
        --mz-accent: #ff9f0a;
        --mz-scroll-thumb: rgba(255, 255, 255, 0.22);
        --mz-scroll-thumb-hover: rgba(255, 255, 255, 0.36);

        --yt-spec-base-background: transparent !important;
        --yt-spec-raised-background: var(--mz-glass-bg) !important;
        --yt-spec-menu-background: var(--mz-menu-bg) !important;
        --yt-spec-general-background-a: transparent !important;
        --yt-spec-general-background-b: var(--mz-glass-bg) !important;
        --yt-spec-general-background-c: var(--mz-glass-bg-strong) !important;
        --yt-spec-10-percent-layer: var(--mz-glass-bg-strong) !important;
        --yt-spec-badge-chip-background: var(--mz-glass-bg) !important;
        --yt-spec-additive-background: var(--mz-glass-bg) !important;
        --yt-spec-touch-response: var(--mz-glass-bg-strong) !important;
        --yt-spec-text-primary: var(--mz-text-primary) !important;
        --yt-spec-text-secondary: var(--mz-text-secondary) !important;
        --yt-spec-text-disabled: var(--mz-text-secondary) !important;
        --yt-spec-icon-active-other: var(--mz-text-primary) !important;
        --yt-spec-icon-inactive: var(--mz-text-secondary) !important;
        --yt-spec-icon-disabled: var(--mz-text-secondary) !important;
        --yt-spec-brand-icon-active: var(--mz-text-primary) !important;
        --yt-spec-brand-icon-inactive: var(--mz-text-secondary) !important;
        --yt-spec-wordmark-text: var(--mz-text-primary) !important;
        --yt-spec-outline: var(--mz-glass-border) !important;
        --yt-spec-static-overlay-background-heavy: var(--mz-badge-bg) !important;
        --yt-spec-static-overlay-text-primary: #ffffff !important;
        color-scheme: dark;
    }

    html.mooziac-light {
        --mz-glass-bg: rgba(0, 0, 0, 0.055);
        --mz-glass-bg-strong: rgba(0, 0, 0, 0.11);
        --mz-glass-border: rgba(0, 0, 0, 0.12);
        --mz-menu-bg: rgba(246, 246, 248, 0.94);
        --mz-badge-bg: rgba(0, 0, 0, 0.74);
        --mz-chip-active-bg: #141416;
        --mz-chip-active-fg: #ffffff;
        --mz-text-primary: #141416;
        --mz-text-secondary: rgba(20, 20, 22, 0.68);
        --mz-scroll-thumb: rgba(0, 0, 0, 0.22);
        --mz-scroll-thumb-hover: rgba(0, 0, 0, 0.36);
        color-scheme: light;
    }

    /* Consistent crisp native SF Pro typography across both light & dark modes */
    html, body, ytd-app, yt-formatted-string, #video-title, h1, h2, h3, button, input, textarea {
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", "Roboto", sans-serif !important;
        -webkit-font-smoothing: antialiased;
    }
    /* Ensure watch-page text, links, buttons, icons & comments always follow host theme (excluding video player!) */
    html.mooziac-light body,
    html.mooziac-light ytd-watch-metadata,
    html.mooziac-light ytd-watch-metadata #title h1,
    html.mooziac-light ytd-watch-metadata yt-formatted-string,
    html.mooziac-light ytd-watch-metadata #info-container,
    html.mooziac-light ytd-watch-metadata #info-container *,
    html.mooziac-light ytd-watch-info-text,
    html.mooziac-light ytd-watch-info-text *,
    html.mooziac-light ytd-text-inline-expander #expand,
    html.mooziac-light ytd-text-inline-expander #collapse,
    html.mooziac-light tp-yt-paper-button,
    html.mooziac-light ytd-channel-name,
    html.mooziac-light ytd-channel-name a,
    html.mooziac-light #description-inline-expander,
    html.mooziac-light #description-inline-expander span,
    html.mooziac-light ytd-comments#comments,
    html.mooziac-light ytd-comments-header-renderer,
    html.mooziac-light ytd-comments-header-renderer *,
    html.mooziac-light yt-sort-filter-sub-menu-renderer,
    html.mooziac-light yt-sort-filter-sub-menu-renderer *,
    html.mooziac-light ytd-comments#comments #content-text,
    html.mooziac-light ytd-comments#comments #author-text,
    html.mooziac-light ytd-comments#comments #author-text *,
    html.mooziac-light ytd-comments#comments #count,
    html.mooziac-light ytd-comments#comments #count *,
    html.mooziac-light ytd-comments#comments #sort-filter-menu,
    html.mooziac-light ytd-comments#comments #sort-filter-menu *,
    html.mooziac-light ytd-compact-video-renderer #video-title,
    html.mooziac-light yt-lockup-metadata-view-model h3,
    html.mooziac-light yt-lockup-metadata-view-model h3 *,
    html.mooziac-light yt-lockup-metadata-view-model a.yt-lockup-metadata-view-model__title,
    html.mooziac-light yt-lockup-metadata-view-model a.ytLockupMetadataViewModelTitle,
    html.mooziac-light ytd-menu-renderer button,
    html.mooziac-light ytd-menu-renderer yt-icon,
    html.mooziac-light .yt-spec-button-shape-next--tonal,
    html.mooziac-light .yt-spec-button-shape-next--tonal *,
    html.mooziac-light .yt-spec-button-shape-next--text,
    html.mooziac-light .yt-spec-button-shape-next--text *,
    html.mooziac-light #simplebox-placeholder {
        color: var(--mz-text-primary) !important;
    }
    html.mooziac-light ytd-compact-video-renderer #byline-container,
    html.mooziac-light ytd-compact-video-renderer #metadata-line,
    html.mooziac-light yt-lockup-metadata-view-model .yt-content-metadata-view-model-wiz__metadata-text,
    html.mooziac-light yt-lockup-metadata-view-model .ytContentMetadataViewModelMetadataText,
    html.mooziac-light #owner-sub-count,
    html.mooziac-light #published-time-text a,
    html.mooziac-light #info span {
        color: var(--mz-text-secondary) !important;
    }
    html.mooziac-light yt-chip-cloud-chip-renderer:not([selected]),
    html.mooziac-light chip-shape button:not([aria-selected="true"]):not(.ytChipShapeActive) {
        background: rgba(0, 0, 0, 0.08) !important;
        border: 1px solid rgba(0, 0, 0, 0.14) !important;
        color: #141416 !important;
    }
    html.mooziac-light yt-chip-cloud-chip-renderer:not([selected]) *,
    html.mooziac-light chip-shape button:not([aria-selected="true"]):not(.ytChipShapeActive) * {
        color: #141416 !important;
    }
    html.mooziac-light yt-chip-cloud-chip-renderer[selected],
    html.mooziac-light chip-shape button[aria-selected="true"],
    html.mooziac-light chip-shape button.ytChipShapeActive {
        background: #141416 !important;
        border-color: #141416 !important;
        color: #ffffff !important;
    }
    html.mooziac-light yt-chip-cloud-chip-renderer[selected] *,
    html.mooziac-light chip-shape button[aria-selected="true"] *,
    html.mooziac-light chip-shape button.ytChipShapeActive * {
        color: #ffffff !important;
    }
    html.mooziac-light ytd-watch-metadata #subscribe-button button,
    html.mooziac-light ytd-watch-metadata #subscribe-button button:hover {
        background: #141416 !important;
        color: #ffffff !important;
        border: 1px solid #141416 !important;
    }
    html.mooziac-light ytd-watch-metadata #subscribe-button button * {
        color: #ffffff !important;
    }
    html.mooziac-light ytd-watch-metadata #subscribe-button[subscribed] button,
    html.mooziac-light ytd-watch-metadata ytd-subscribe-button-renderer[subscribed] button {
        background: rgba(0, 0, 0, 0.08) !important;
        color: #141416 !important;
        border: 1px solid rgba(0, 0, 0, 0.14) !important;
    }
    html.mooziac-light ytd-watch-metadata #subscribe-button[subscribed] button *,
    html.mooziac-light ytd-watch-metadata ytd-subscribe-button-renderer[subscribed] button * {
        color: #141416 !important;
    }
    /* Keep the HTML5 video player & duration badges dark-scrimmed with crisp white overlay text */
    #movie_player,
    #movie_player .ytp-chrome-bottom,
    #movie_player .ytp-time-display,
    #movie_player .ytp-title-link,
    #movie_player .caption-window,
    ytd-thumbnail-overlay-time-status-renderer,
    ytd-thumbnail-overlay-time-status-renderer *,
    .badge-shape-wiz,
    .badge-shape-wiz * {
        color-scheme: dark;
        color: #ffffff !important;
    }

    /* ---------- 2. Fully transparent backdrop (host Liquid Glass shows through) ---------- */
    html, body {
        min-height: 100vh !important;
        background: transparent !important;
        background-color: transparent !important;
    }
    body::before,
    body::after {
        display: none !important;
        background: none !important;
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
    #page-manager,
    #full-bleed-container,
    #player-theater-container,
    #player-container-outer,
    #player-container-inner,
    #masthead-container.ytd-app,
    ytd-masthead,
    ytd-masthead #container {
        background: transparent !important;
        background-color: transparent !important;
    }

    /* ---------- 3. Top bar & search ---------- */
    ytd-masthead {
        border-bottom: 1px solid var(--mz-glass-border) !important;
    }
    ytd-masthead[dark], ytd-masthead { --yt-spec-base-background: transparent !important; }

    ytd-searchbox #container,
    ytd-searchbox form,
    #search-form {
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        overflow: hidden;
    }
    yt-searchbox .ytSearchboxComponentInputBox {
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-right: none !important;
        border-radius: 999px 0 0 999px !important;
        overflow: hidden;
    }
    #search-icon-legacy,
    ytd-searchbox #search-icon-legacy,
    yt-searchbox .ytSearchboxComponentSearchButton {
        background: var(--mz-glass-bg-strong) !important;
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
        background: var(--mz-glass-bg) !important;
    }

    /* ---------- 4. Left guide / sidebar ---------- */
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
        background: var(--mz-glass-bg) !important;
    }
    ytd-guide-section-renderer,
    ytd-guide-section-renderer #guide-section-title {
        border-color: var(--mz-glass-border) !important;
    }

    /* ---------- 5. Filter chips: universal glass pills ---------- */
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
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 999px !important;
        color: var(--mz-text-primary) !important;
    }
    yt-chip-cloud-chip-renderer[selected],
    yt-chip-cloud-chip-renderer[chip-style="STYLE_HOME_FILTER"][selected],
    chip-shape button.ytChipShapeActive,
    chip-shape button[aria-selected="true"] {
        background: var(--mz-chip-active-bg) !important;
        color: var(--mz-chip-active-fg) !important;
        border-color: var(--mz-chip-active-bg) !important;
    }
    yt-chip-cloud-chip-renderer[selected] *,
    chip-shape button.ytChipShapeActive *,
    chip-shape button[aria-selected="true"] * {
        color: var(--mz-chip-active-fg) !important;
    }
    #left-arrow-button, #right-arrow-button,
    #left-arrow, #right-arrow {
        background: transparent !important;
    }

    /* ---------- 6. Video cards: rounded, neutral metadata & badges ---------- */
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
    #metadata-line,
    #metadata-line span,
    ytd-video-meta-block,
    ytd-video-meta-block #metadata-line,
    ytd-video-meta-block #byline-container,
    .yt-content-metadata-view-model-wiz__metadata-row,
    .yt-content-metadata-view-model-wiz__metadata-text,
    .ytContentMetadataViewModelMetadataText,
    yt-lockup-metadata-view-model .yt-core-attributed-string {
        color: var(--mz-text-secondary) !important;
        opacity: 1 !important;
        visibility: visible !important;
    }
    #video-title,
    ytd-rich-grid-media #video-title,
    yt-lockup-metadata-view-model h3,
    yt-lockup-metadata-view-model .yt-lockup-metadata-view-model-wiz__title,
    ytd-watch-metadata h1,
    ytd-comment-thread-renderer #content-text {
        color: var(--mz-text-primary) !important;
    }
    [hidden] {
        display: none !important;
    }
    ytd-thumbnail-overlay-time-status-renderer,
    .badge-shape-wiz,
    yt-thumbnail-badge-view-model .badge-shape-wiz {
        background: var(--mz-badge-bg) !important;
        color: #ffffff !important;
        border-radius: 8px !important;
    }
    /* Match scrubber & resume progress bars to Mooziac's universal theme accent */
    ytd-thumbnail-overlay-resume-playback-renderer #progress,
    .ytp-play-progress,
    .ytp-swatch-background-color {
        background: var(--mz-accent) !important;
        background-color: var(--mz-accent) !important;
        border-radius: 0 3px 3px 0;
    }
    .ytp-scrubber-button {
        background: var(--mz-accent) !important;
        background-color: var(--mz-accent) !important;
        border-radius: 50% !important;
    }

    /* ---------- 7. Watch page: lightweight neutral glass panels ---------- */
    ytd-watch-flexy:not([fullscreen]) #columns.ytd-watch-flexy {
        max-width: 100% !important;
        box-sizing: border-box !important;
        padding-left: 14px !important;
        padding-right: 14px !important;
        gap: 14px !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #primary.ytd-watch-flexy {
        min-width: 0 !important;
        flex: 1 1 0% !important;
        margin-left: 0 !important;
        padding-right: 0 !important;
    }
    ytd-watch-flexy[is-two-columns_]:not([theater]):not([fullscreen]) #secondary.ytd-watch-flexy {
        width: clamp(290px, 30vw, 420px) !important;
        min-width: 290px !important;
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
        border: 1px solid var(--mz-glass-border) !important;
        border-radius: 18px !important;
    }
    ytd-comments#comments {
        padding: 16px !important;
        box-sizing: border-box !important;
    }
    ytd-watch-metadata ytd-menu-renderer .yt-spec-button-shape-next--tonal,
    ytd-watch-metadata like-button-view-model button,
    ytd-watch-metadata segmented-like-dislike-button-view-model button {
        background: var(--mz-glass-bg) !important;
        border: 1px solid var(--mz-glass-border) !important;
        color: var(--mz-text-primary) !important;
    }

    /* ---------- 8. Popups & menus ---------- */
    tp-yt-paper-dialog,
    ytd-popup-container tp-yt-paper-listbox,
    ytd-menu-popup-renderer,
    ytd-multi-page-menu-renderer,
    ytd-searchbox #search-container .sbdd_b,
    yt-searchbox .ytSearchboxComponentSuggestionsContainer {
        background: var(--mz-menu-bg) !important;
        border: 1px solid var(--mz-glass-border);
        border-radius: 18px !important;
    }

    /* ---------- 9. Thin glass scrollbars ---------- */
    ::-webkit-scrollbar { width: 10px; height: 10px; }
    ::-webkit-scrollbar-track { background: transparent; }
    ::-webkit-scrollbar-thumb {
        background: var(--mz-scroll-thumb);
        border-radius: 999px;
        border: 2px solid transparent;
        background-clip: padding-box;
    }
    ::-webkit-scrollbar-thumb:hover { background: var(--mz-scroll-thumb-hover); background-clip: padding-box; }

    /* ---------- 10. Keep Mooziac fullscreen player pure black ---------- */
    html.mooziac-fullscreen, body.mooziac-fullscreen {
        background: #000 !important;
    }
    html.mooziac-fullscreen #movie_player,
    html.mooziac-fullscreen #player-container-outer {
        border-radius: 0 !important;
        box-shadow: none !important;
    }

    /* ---------- 11. Hide redundant web chrome when embedded or Native UI is visible ---------- */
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

    /// Injected at document start so there is no flash of any stock or maroon background.
    /// Exposes `window.__mooziacSetGlass(bool)` and `window.__mooziacApplyHostTheme(isLight, accentHex)`.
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
                if (window.__mooziacHostTheme) {
                    window.__mooziacApplyHostTheme(window.__mooziacHostTheme);
                }
            }
            function remove() {
                var el = document.getElementById(ID);
                if (el) el.remove();
            }

            window.__mooziacSetGlass = function(enabled) { enabled ? install() : remove(); };
            window.__mooziacApplyHostTheme = function(theme, accentHex) {
                var t = (typeof theme === 'object' && theme !== null)
                    ? theme
                    : { isLight: !!theme, accent: accentHex || '#ff9f0a' };
                window.__mooziacHostTheme = t;
                var root = document.documentElement;
                if (!root) return;
                if (t.isLight) {
                    root.classList.add('mooziac-light');
                    root.removeAttribute('dark');
                } else {
                    root.classList.remove('mooziac-light');
                    root.setAttribute('dark', 'true');
                }
                if (t.accent) root.style.setProperty('--mz-accent', t.accent);
                if (t.onAccent) root.style.setProperty('--mz-on-accent', t.onAccent);
                if (t.glassBg) root.style.setProperty('--mz-glass-bg', t.glassBg);
                if (t.glassBgStrong) root.style.setProperty('--mz-glass-bg-strong', t.glassBgStrong);
                if (t.glassBorder) root.style.setProperty('--mz-glass-border', t.glassBorder);
                if (t.menuBg) root.style.setProperty('--mz-menu-bg', t.menuBg);
                if (t.textPrimary) root.style.setProperty('--mz-text-primary', t.textPrimary);
                if (t.textSecondary) root.style.setProperty('--mz-text-secondary', t.textSecondary);
                if (t.chipActiveBg) root.style.setProperty('--mz-chip-active-bg', t.chipActiveBg);
                if (t.chipActiveFg) root.style.setProperty('--mz-chip-active-fg', t.chipActiveFg);
            };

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
