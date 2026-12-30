import Foundation

public typealias AppSettings = YouTubeSettings

public final class YouTubeSettings {
    public static let shared = YouTubeSettings()

    public static let adBlockDidChangeNotification = Notification.Name("YouTubeSettingsAdBlockDidChangeNotification")
    public static let sponsorBlockDidChangeNotification = Notification.Name("YouTubeSettingsSponsorBlockDidChangeNotification")
    public static let distractionFreeDidChangeNotification = Notification.Name("YouTubeSettingsDistractionFreeDidChangeNotification")
    public static let extensionsDidChangeNotification = Notification.Name("YouTubeSettingsExtensionsDidChangeNotification")
    public static let themeDidChangeNotification = Notification.Name("YouTubeSettingsThemeDidChangeNotification")
    public static let pipSpacesDidChangeNotification = Notification.Name("YouTubeSettingsPiPSpacesDidChangeNotification")

    private enum Keys {
        static let isAdBlockEnabled = "app.mooziac.youtube.settings.adBlockEnabled"
        static let isSponsorBlockEnabled = "app.mooziac.youtube.settings.sponsorBlockEnabled"
        static let isDistractionFreeEnabled = "app.mooziac.youtube.settings.distractionFreeEnabled"
        static let defaultPlaybackSpeed = "app.mooziac.youtube.settings.defaultPlaybackSpeed"
        static let playerTheme = "app.mooziac.youtube.settings.playerTheme"
        static let hasUserExplicitlySetAdBlock = "app.mooziac.youtube.settings.hasUserExplicitlySetAdBlock"
        static let hasAppliedPremiumDefault = "app.mooziac.youtube.settings.hasAppliedPremiumDefault"
        static let isPiPKeepAcrossSpaces = "app.mooziac.youtube.settings.pipKeepAcrossSpaces"
        static let isNativeUIEnabled = "app.mooziac.youtube.settings.nativeUIEnabled"
        static let isTheaterModeDefault = "app.mooziac.youtube.settings.theaterModeDefault"
    }

    private let defaults = UserDefaults.standard

    private init() {
        // Register default values
        defaults.register(defaults: [
            Keys.isAdBlockEnabled: true,
            Keys.isSponsorBlockEnabled: true,
            Keys.isDistractionFreeEnabled: false,
            Keys.defaultPlaybackSpeed: 1.0,
            Keys.playerTheme: PlayerTheme.liquidFluid.rawValue,
            Keys.hasUserExplicitlySetAdBlock: false,
            Keys.isPiPKeepAcrossSpaces: true,
            Keys.isNativeUIEnabled: true,
            Keys.isTheaterModeDefault: false
        ])
    }

    public var currentTheme: PlayerTheme {
        get {
            let saved = defaults.string(forKey: Keys.playerTheme) ?? PlayerTheme.liquidFluid.rawValue
            return PlayerTheme(rawValue: saved) ?? .liquidFluid
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.playerTheme)
            NotificationCenter.default.post(name: Self.themeDidChangeNotification, object: newValue)
        }
    }

    /// Native glass interface for browsing (Home, search, subscriptions). Takes effect next time
    /// the YouTube window is opened. Turn off to get the classic youtube.com page back:
    /// `defaults write <bundle id> app.mooziac.youtube.settings.nativeUIEnabled -bool false`
    public var isNativeUIEnabled: Bool {
        get { defaults.bool(forKey: Keys.isNativeUIEnabled) }
        set { defaults.set(newValue, forKey: Keys.isNativeUIEnabled) }
    }

    public var isTheaterModeDefault: Bool {
        get {
            if defaults.object(forKey: Keys.isTheaterModeDefault) == nil { return false }
            return defaults.bool(forKey: Keys.isTheaterModeDefault)
        }
        set { defaults.set(newValue, forKey: Keys.isTheaterModeDefault) }
    }

    public var hasUserExplicitlySetAdBlock: Bool {
        get { defaults.bool(forKey: Keys.hasUserExplicitlySetAdBlock) }
        set { defaults.set(newValue, forKey: Keys.hasUserExplicitlySetAdBlock) }
    }

    public var isAdBlockEnabled: Bool {
        get { defaults.bool(forKey: Keys.isAdBlockEnabled) }
        set {
            hasUserExplicitlySetAdBlock = true
            defaults.set(newValue, forKey: Keys.isAdBlockEnabled)
            NotificationCenter.default.post(name: Self.adBlockDidChangeNotification, object: newValue)
        }
    }

    public var isSponsorBlockEnabled: Bool {
        get { defaults.bool(forKey: Keys.isSponsorBlockEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.isSponsorBlockEnabled)
            NotificationCenter.default.post(name: Self.sponsorBlockDidChangeNotification, object: newValue)
        }
    }

    public var isDistractionFreeEnabled: Bool {
        get { defaults.bool(forKey: Keys.isDistractionFreeEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.isDistractionFreeEnabled)
            NotificationCenter.default.post(name: Self.distractionFreeDidChangeNotification, object: newValue)
        }
    }

    public var defaultPlaybackSpeed: Double {
        get {
            let val = defaults.double(forKey: Keys.defaultPlaybackSpeed)
            return val > 0 ? val : 1.0
        }
        set {
            defaults.set(newValue, forKey: Keys.defaultPlaybackSpeed)
        }
    }

    public var isPiPKeepAcrossSpaces: Bool {
        get {
            if defaults.object(forKey: Keys.isPiPKeepAcrossSpaces) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.isPiPKeepAcrossSpaces)
        }
        set {
            defaults.set(newValue, forKey: Keys.isPiPKeepAcrossSpaces)
            NotificationCenter.default.post(name: Self.pipSpacesDidChangeNotification, object: newValue)
        }
    }

    public static let premiumDetectionJS = """
    (function() {
        try {
            if (window.yt && window.yt.config_ && window.yt.config_.IS_PREMIUM === true) return true;
            if (window.ytcfg && typeof window.ytcfg.get === 'function') {
                if (window.ytcfg.get('IS_PREMIUM') === true) return true;
            }
            var logo = document.querySelector('ytmusic-logo, ytd-topbar-logo-renderer, #logo');
            if (logo) {
                if (logo.hasAttribute('is-premium')) return true;
                var aria = (logo.getAttribute('aria-label') || '').toLowerCase();
                if (aria.indexOf('premium') !== -1) return true;
            }
            return false;
        } catch(e) { return false; }
    })();
    """

    /// Only disable Ad Blocker automatically when the signed-in account is actually
    /// YouTube Premium (and the user has not manually overridden Ad Blocker).
    /// Non-Premium signed-in accounts keep Ad Blocker ON.
    public func applySignedInDefaultsIfNeeded(isPremium: Bool = false) {
        guard isPremium,
              !hasUserExplicitlySetAdBlock,
              !defaults.bool(forKey: Keys.hasAppliedPremiumDefault) else { return }
        defaults.set(true, forKey: Keys.hasAppliedPremiumDefault)
        defaults.set(false, forKey: Keys.isAdBlockEnabled)
        NotificationCenter.default.post(name: Self.adBlockDidChangeNotification, object: false)
    }

    public func applyPremiumDefaultsIfNeeded() {
        applySignedInDefaultsIfNeeded(isPremium: true)
    }

    public func restoreAdBlockDefaultOnSignOutIfNeeded() {
        guard !hasUserExplicitlySetAdBlock,
              defaults.bool(forKey: Keys.hasAppliedPremiumDefault) else { return }
        defaults.set(false, forKey: Keys.hasAppliedPremiumDefault)
        defaults.set(true, forKey: Keys.isAdBlockEnabled)
        NotificationCenter.default.post(name: Self.adBlockDidChangeNotification, object: true)
    }
}
