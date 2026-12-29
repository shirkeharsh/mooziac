import AppKit
import WebKit

public struct YouTubeHostTheme {
    public let isLight: Bool
    public let accent: NSColor
    public let onAccent: NSColor
    public let glassFill: NSColor
    public let glassStrongFill: NSColor
    public let glassBorder: NSColor
    public let menuBackground: NSColor
    public let textPrimary: NSColor
    public let textSecondary: NSColor

    public init(
        isLight: Bool,
        accent: NSColor,
        onAccent: NSColor,
        glassFill: NSColor,
        glassStrongFill: NSColor,
        glassBorder: NSColor,
        menuBackground: NSColor,
        textPrimary: NSColor,
        textSecondary: NSColor
    ) {
        self.isLight = isLight
        self.accent = accent
        self.onAccent = onAccent
        self.glassFill = glassFill
        self.glassStrongFill = glassStrongFill
        self.glassBorder = glassBorder
        self.menuBackground = menuBackground
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
    }

    static func rgba(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? NSColor.white.usingColorSpace(.sRGB)!
        let r = Int(round(min(1, max(0, s.redComponent)) * 255))
        let g = Int(round(min(1, max(0, s.greenComponent)) * 255))
        let b = Int(round(min(1, max(0, s.blueComponent)) * 255))
        let a = String(format: "%.3f", min(1, max(0, s.alphaComponent)))
        return "rgba(\(r),\(g),\(b),\(a))"
    }

    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? NSColor.controlAccentColor.usingColorSpace(.sRGB)!
        let r = Int(round(min(1, max(0, s.redComponent)) * 255))
        let g = Int(round(min(1, max(0, s.greenComponent)) * 255))
        let b = Int(round(min(1, max(0, s.blueComponent)) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var jsLiteral: String {
        let chipActiveBg = isLight ? "#141416" : "#FFFFFF"
        let chipActiveFg = isLight ? "#FFFFFF" : "#141416"
        return """
        {isLight:\(isLight ? "true" : "false"),accent:'\(Self.hex(accent))',onAccent:'\(Self.hex(onAccent))',glassBg:'\(Self.rgba(glassFill))',glassBgStrong:'\(Self.rgba(glassStrongFill))',glassBorder:'\(Self.rgba(glassBorder))',menuBg:'\(Self.rgba(menuBackground))',textPrimary:'\(Self.rgba(textPrimary))',textSecondary:'\(Self.rgba(textSecondary))',chipActiveBg:'\(chipActiveBg)',chipActiveFg:'\(chipActiveFg)'}
        """
    }
}

public class YouTubeWebView: WKWebView {
    public private(set) var lastHostTheme: YouTubeHostTheme?
    public override var mouseDownCanMoveWindow: Bool { false }
    public static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// Uses the single shared default data store so YouTube Mode and
    /// YouTube Music share one Google account login.
    public static var isolatedDataStore: WKWebsiteDataStore {
        return WKWebsiteDataStore.default()
    }

    // Codec optimization: On systems without dedicated hardware AV1 decode (Intel & Apple M1/M2),
    // intercept MediaSource.isTypeSupported to report false for AV1 (av01), ensuring YouTube
    // serves 100% hardware-accelerated VP9 (and H.264) streams via Apple VideoToolbox.
    public static let codecOptimizerScript = WKUserScript(
        source: """
        (function() {
            try {
                if (window.MediaSource && typeof window.MediaSource.isTypeSupported === 'function') {
                    var origIsTypeSupported = window.MediaSource.isTypeSupported.bind(window.MediaSource);
                    window.MediaSource.isTypeSupported = function(mimeType) {
                        if (typeof mimeType === 'string' && (mimeType.indexOf('av01') !== -1 || mimeType.indexOf('av1') !== -1)) {
                            return false;
                        }
                        return origIsTypeSupported(mimeType);
                    };
                }
                if (window.HTMLMediaElement && window.HTMLMediaElement.prototype.canPlayType) {
                    var origCanPlay = window.HTMLMediaElement.prototype.canPlayType;
                    window.HTMLMediaElement.prototype.canPlayType = function(type) {
                        if (typeof type === 'string' && (type.indexOf('av01') !== -1 || type.indexOf('av1') !== -1)) {
                            return '';
                        }
                        return origCanPlay.apply(this, arguments);
                    };
                }
            } catch(e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    // Fullscreen shield: ensures native Fullscreen API readiness without overriding page visibility
    public static let fullscreenShieldScript = WKUserScript(
        source: """
        (function() {
            try {
                Object.defineProperty(Document.prototype, 'fullscreenEnabled', { get: function() { return true; }, configurable: true });
                Object.defineProperty(Document.prototype, 'webkitFullscreenEnabled', { get: function() { return true; }, configurable: true });
            } catch(e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    /// Installs every script the YouTube page needs, in one place.
    /// Used when the web view is first created AND by MainVideoWindowController.reconfigureAndReload().
    public static func installUserScripts(into ucc: WKUserContentController) {
        ucc.addUserScript(codecOptimizerScript)
        if AppSettings.shared.isAdBlockEnabled {
            YouTubeAdBlocker.configure(userContentController: ucc)
        }
        if AppSettings.shared.isSponsorBlockEnabled {
            YouTubeSponsorBlock.configure(userContentController: ucc)
        }
        YouTubeHighlightManager.configure(userContentController: ucc)
        ucc.addUserScript(YouTubeQualityManager.qualityControlScript)
        ucc.addUserScript(YouTubeUIScript.uiStyleScript)
        ucc.addUserScript(YouTubeGlassTheme.script)
        ucc.addUserScript(YouTubeUIScript.uiControllerScript)
        ucc.addUserScript(YouTubePlayerBridge.observerScript)
        ucc.addUserScript(fullscreenShieldScript)
        installTelemetryBlocker(into: ucc)
    }

    private static let telemetryRulesJSON = """
    [
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/youtubei/v1/log_event"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/api/stats/qoe"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/csi_204"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://.*youtube\\\\.com/generate_204"},"action":{"type":"block"}}
    ]
    """

    private static func installTelemetryBlocker(into ucc: WKUserContentController) {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "MooziacYouTubePerfRules",
            encodedContentRuleList: telemetryRulesJSON
        ) { list, _ in
            guard let list else { return }
            DispatchQueue.main.async {
                ucc.add(list)
            }
        }
    }

    public static func createConfiguration(bridge: YouTubePlayerBridge) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = isolatedDataStore

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = false

        let wkPrefs = config.preferences
        if #available(macOS 12.3, *) {
            wkPrefs.isElementFullscreenEnabled = true
        }
        wkPrefs.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        wkPrefs.setValue(true, forKey: "developerExtrasEnabled")
        wkPrefs.setValue(true, forKey: "acceleratedCompositingEnabled")
        wkPrefs.setValue(true, forKey: "canvasUsesAcceleratedDrawing")
        wkPrefs.setValue(true, forKey: "acceleratedDrawingEnabled")
        wkPrefs.setValue(false, forKey: "webGLEnabled")

        if #available(macOS 14.0, *) {
            config.preferences.inactiveSchedulingPolicy = .throttle
        }
        if #available(macOS 15.4, *) {
            config.webExtensionController = WebExtensionManager.shared.webExtensionController
        }

        // All page scripts are installed through one shared function so that the first
        // load and a later reconfigure (ad blocker / SponsorBlock toggle) always match.
        installUserScripts(into: config.userContentController)
        config.userContentController.add(bridge, name: YouTubePlayerBridge.handlerName)

        return config
    }

    public init(frame: NSRect, bridge: YouTubePlayerBridge) {
        let config = YouTubeWebView.createConfiguration(bridge: bridge)
        super.init(frame: frame, configuration: config)
        self.customUserAgent = YouTubeWebView.desktopUserAgent
        self.wantsLayer = true
        self.setValue(false, forKey: "drawsBackground")
        self.layer?.backgroundColor = NSColor.clear.cgColor
        if #available(macOS 12.0, *) {
            self.underPageBackgroundColor = .clear
        }

        if #available(macOS 15.4, *) {
            WebExtensionManager.shared.attachWebView(self)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyThemeUnderPage(_ theme: PlayerTheme = .liquidFluid, ambientColor: NSColor? = nil) {
        self.layer?.backgroundColor = NSColor.clear.cgColor
        if #available(macOS 12.0, *) {
            self.underPageBackgroundColor = .clear
        }
    }

    /// Syncs the YouTube web page to Mooziac's exact active GlassPalette theme (any light/dark/adaptive/OLED theme).
    public func applyHostTheme(_ theme: YouTubeHostTheme) {
        self.lastHostTheme = theme
        self.layer?.backgroundColor = NSColor.clear.cgColor
        if #available(macOS 12.0, *) {
            self.underPageBackgroundColor = .clear
        }
        let js = "window.__mooziacApplyHostTheme && window.__mooziacApplyHostTheme(\(theme.jsLiteral));"
        evaluateJavaScript(js, completionHandler: nil)
    }

    public func reapplyHostTheme() {
        self.layer?.backgroundColor = NSColor.clear.cgColor
        if #available(macOS 12.0, *) {
            self.underPageBackgroundColor = .clear
        }
        guard let theme = lastHostTheme else { return }
        let js = "window.__mooziacApplyHostTheme && window.__mooziacApplyHostTheme(\(theme.jsLiteral));"
        evaluateJavaScript(js, completionHandler: nil)
    }

    public func applyHostTheme(isLight: Bool, accent: NSColor) {
        let theme = YouTubeHostTheme(
            isLight: isLight,
            accent: accent,
            onAccent: isLight ? .white : .black,
            glassFill: isLight ? NSColor.black.withAlphaComponent(0.055) : NSColor.white.withAlphaComponent(0.075),
            glassStrongFill: isLight ? NSColor.black.withAlphaComponent(0.11) : NSColor.white.withAlphaComponent(0.14),
            glassBorder: isLight ? NSColor.black.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.14),
            menuBackground: isLight ? NSColor(white: 0.96, alpha: 0.94) : NSColor(white: 0.12, alpha: 0.94),
            textPrimary: isLight ? NSColor(white: 0.08, alpha: 1.0) : .white,
            textSecondary: isLight ? NSColor(white: 0.08, alpha: 0.68) : NSColor(white: 1.0, alpha: 0.72)
        )
        applyHostTheme(theme)
    }

    public func loadYouTubeHome() {
        if let url = URL(string: "https://www.youtube.com") {
            load(URLRequest(url: url))
        }
    }
}
