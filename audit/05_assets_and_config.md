# Assets, Build Configuration & Bundled Resources Audit

This document audits all build manifests, entitlements, `Info.plist` generation, CI workflows, bundled assets, extensions, and test/legal/repository files in Mooziac, along with their exact Windows (.NET 8/9 + WinUI 3 unpackaged) equivalents.

---

## 1. Swift Package & Build Configuration

### `Package.swift` (27 lines)
- **Swift tools version**: `5.9`
- **Platform**: `.macOS(.v13)` (macOS 13.0 Ventura+)
- **Products**: Executable `Mooziac`
- **Dependencies**: `[]` (Zero third-party Swift Package Manager dependencies)
- **Targets**:
  - `.executableTarget(name: "Mooziac", path: "Sources/Mooziac")`
  - `.testTarget(name: "MooziacTests", dependencies: ["Mooziac"], path: "Tests/MooziacTests")`

### `Mooziac.entitlements` (24 lines)
| Key | Value | Purpose | Windows Equivalent |
| :--- | :--- | :--- | :--- |
| `com.apple.security.cs.allow-jit` | `true` | WKWebView JIT & audio engines | Not needed (unpackaged Win32/.NET process) |
| `com.apple.security.cs.allow-unsigned-executable-memory` | `true` | Unsigned JIT memory | Not needed |
| `com.apple.security.network.client` | `true` | Outbound HTTP/WS streaming, InnerTube, LRCLib, Last.fm, ListenBrainz, SponsorBlock, Listen Together | Standard Win32 network access (no AppContainer restrictions when unpackaged) |
| `com.apple.security.network.server` | `true` | Local socket/server if needed | Standard Win32 loopback/socket access |
| `com.apple.security.device.audio-input` | `false` | Microphone explicitly disabled | No microphone capability requested |

### `build_app.sh` (417 lines)
- **Version**: `APP_VERSION="1.2.9"`, `APP_BUILD="29"`
- **Bundle ID**: `app.mooziac.mac`
- **Copyright**: `Copyright © 2026 ThreeTen. All rights reserved.`
- **Generated `Info.plist` keys**:
  - `CFBundleExecutable`: `Mooziac`
  - `CFBundleIdentifier`: `app.mooziac.mac`
  - `CFBundleName` / `CFBundleDisplayName`: `Mooziac`
  - `CFBundleIconFile`: `AppIcon.icns`
  - `CFBundlePackageType`: `APPL`
  - `CFBundleShortVersionString`: `1.2.9`
  - `CFBundleVersion`: `29`
  - `LSApplicationCategoryType`: `public.app-category.music`
  - `LSMinimumSystemVersion`: `13.0`
  - `NSPrincipalClass`: `NSApplication`
  - `LSUIElement`: `true` (menu-bar / tray-only agent app without Dock icon in Music mode)
  - `NSHighResolutionCapable`: `true`
  - `NSAppSleepDisabled`: `true`
  - `NSSupportsAutomaticGraphicsSwitching`: `true`
  - `LastFMAPIKey`: `${MOOZIAC_LASTFM_API_KEY:-""}`
  - `LastFMSharedSecret`: `${MOOZIAC_LASTFM_SECRET:-""}`
  - `CFBundleURLTypes`: URL scheme `mooziac` (`app.mooziac.mac`) for `mooziac://jam/<code>`
- **Runtime assets copied into `Contents/Resources/`**:
  - `AppIcon.icns`, `MOOZIAC_transparent.png`, `launch_transparent.png`, `MOOZIAC.png`, `MenuBarIcon.png`, `MenuBarIcon@2x.png`, `trackpad.html`, `macbook_panel.jpg`, `dmg_background.png`
  - `Resources/Extensions/` (uBlock Origin Lite)
  - `yt-dlp` (optional: copied from `/opt/homebrew/bin/yt-dlp` or `/usr/local/bin/yt-dlp` if present on build machine)
- **Windows Equivalent**:
  - Unpackaged `.csproj`: `<WindowsPackageType>None</WindowsPackageType>`, `<ApplicationManifest>app.manifest</ApplicationManifest>` with `<dpiAwareness>PerMonitorV2</dpiAwareness>`, `<ApplicationIcon>Assets\AppIcon.ico</ApplicationIcon>`, `<Version>1.2.9</Version>`.
  - Custom URI scheme `mooziac://` registered in `HKCU\Software\Classes\mooziac` (`URL Protocol` = `""`, `shell\open\command` = `"<exe>" "%1"`).
  - Tray-only startup without taskbar button (`IsShownInSwitchers = false` via `AppWindow` / `WindowEx`).

---

## 2. CI/CD & Repository Metadata

| File | Purpose |
| :--- | :--- |
| `.github/workflows/ci.yml` (61 lines) | Runs `swift test --parallel` and `./build_app.sh --release-only --require-universal` on `macos-15`, verifies `arm64` + `x86_64` via `lipo`, uploads `Mooziac-macOS-Universal` (`dist/Mooziac.dmg`, `dist/Mooziac.zip`). |
| `.github/workflows/pages.yml` (41 lines) | Deploys `./docs` to GitHub Pages on `ubuntu-latest`. |
| `.github/FUNDING.yml` (3 lines) | `buy_me_a_coffee: shirkeharsh` |
| `.github/ISSUE_TEMPLATE/bug_report.md` (29 lines) | `[BUG] ` issue template (`bug` label) |
| `.github/ISSUE_TEMPLATE/feature_request.md` (20 lines) | `[FEATURE] ` issue template (`enhancement` label) |
| `.gitignore` (69 lines) | Ignores `.build/`, `dist/`, `.swiftpm/`, `.wrangler/`, `.env`, `*.pem`, `client_secret*.json`, internal dev/web folders. |
| `.gitattributes` (50 lines) | Linguist overrides marking `*.swift` detectable and web/assets/scripts vendored or non-detectable; `export-ignore` for `www`, `functions`, `.github`, `docs`, `dev_server.js`, `README.old.md`, `.gitattributes`, `.gitignore`. |
| `LICENSE` (21 lines) | MIT License, `Copyright (c) 2026 ThreeTen`. |
| `SECURITY.md` (77 lines) | Security policy, 48h GitHub Private Security Advisory SLA, Hardened Runtime / WKWebView / Discord IPC / `Process` arg array guarantees. |
| `README.md` (450 lines) | Project overview, screenshots, feature table, keyboard shortcuts, architecture tree. |
| `CHANGELOG.md` (250 lines) | Release notes from v1.1.1 through v1.2.9. |
| `docs/DISCLAIMER.md` (23 lines) | Non-affiliation with Google/YouTube. |
| `docs/PRIVACY.md` (33 lines) | Zero telemetry, local SQLite, `WKWebsiteDataStore`, Discord IPC scope. |
| `docs/TERMS.md` (37 lines) | MIT license terms, warranty disclaimer. |

---

## 3. Bundled & Repository Assets

### `Resources/` (23 non-extension files)
| File | Runtime Usage | Windows Target Path / Action |
| :--- | :--- | :--- |
| `Resources/AppIcon.icns` | App bundle icon & `RatingPromptWindowController` icon | Convert to `Assets/AppIcon.ico` (multi-size: 16, 24, 32, 48, 64, 128, 256) |
| `Resources/AppIcon.png` | Source PNG for app icon | `Assets/AppIcon.png` |
| `Resources/MOOZIAC.png` | Fallback hero icon in `LaunchOverlayView` | `Assets/MOOZIAC.png` |
| `Resources/MOOZIAC_transparent.png` | Menu bar icon fallback (`StatusItemManager`) & `LaunchOverlayView` | `Assets/MOOZIAC_transparent.png` |
| `Resources/launch_transparent.png` | Primary `380x380` hero icon in `LaunchOverlayView` | `Assets/launch_transparent.png` |
| `Resources/MenuBarIcon.png` | Primary 16x16 menu bar template icon (`StatusItemManager`) | Convert to `Assets/TrayIcon.ico` (16x16, 32x32, template/monochrome) |
| `Resources/MenuBarIcon@2x.png` | 32x32 Retina menu bar icon | Included in `Assets/TrayIcon.ico` |
| `Resources/trackpad.html` | Loaded in `NativeGestureTutorialWindowController` (`360x250` `WKWebView`) | `Assets/trackpad.html` (or replace with Windows wheel/hotkey tutorial) |
| `Resources/macbook_panel.jpg` | Background image referenced by `trackpad.html` | `Assets/macbook_panel.jpg` |
| `Resources/dmg_background.png` | macOS DMG installer background | Not needed on Windows (use MSIX/InnoSetup/WiX or portable zip) |
| `Resources/StudioAppIcon.icns` | Unused in `Sources/Mooziac` (legacy studio target) | Omit |
| `Resources/Animals.png`, `Animals 2.png`, `Animals 3.png` | Unused in `Sources/Mooziac` | Omit |
| `Resources/banner.svg`, `banner2.svg`, `banner3.svg`, `banner5.svg`, `banner5.png`, `bannerb.svg`, `gif.gif` | Marketing/README/web assets, not copied into app bundle | Omit from Windows app binary |
| `Resources/Terminal/xterm.js` (283,404 bytes) | **Unused** in `Sources/Mooziac`, `Package.swift`, and `build_app.sh` | Omit |
| `Resources/Terminal/xterm-addon-fit.js` (1,503 bytes) | **Unused** in `Sources/Mooziac`, `Package.swift`, and `build_app.sh` | Omit |

### `assets/` (8 files)
- `assets/banner5.png`, `assets/blackplayer.png`, `assets/gif.gif`, `assets/lyrics-heromode.png`, `assets/white-heromode.png`, `assets/whiteexpandedplayer.png`, `assets/whiteplayer.png`, `assets/youtube.png` — README screenshots only; not bundled in app.

---

## 4. Bundled Web Extension: `Resources/Extensions/uBlockOriginLite/` (930 files)

- **Version**: `2026.1012.1545` (Manifest V3, `minimum_chrome_version: "122.0"`, author: Raymond Hill).
- **Structure**:
  - 12 top-level HTML/JSON/doc files: `LICENSE.txt`, `README.md`, `dashboard.html`, `managed_storage.json`, `manifest.json`, `matched-rules.html`, `picker-ui.html`, `popup.html`, `report.html`, `strictblock.html`, `unpicker-ui.html`, `zapper-ui.html`.
  - 7 directories (`_locales/`, `css/`, `img/`, `js/`, `lib/`, `rulesets/`, `web_accessible_resources/`), totaling 930 files.
- **Rulesets**: 56 `declarative_net_request` rulesets in `manifest.json`; 6 enabled by default (`ublock-filters`, `easylist`, `easyprivacy`, `pgl`, `ublock-badware`, `urlhaus-full`).
- **Windows / WebView2 Equivalent**:
  - WebView2 supports browser extensions on Windows via `CoreWebView2Profile.AddBrowserExtensionAsync(extensionFolderPath)` (when `CoreWebView2EnvironmentOptions.AreBrowserExtensionsEnabled = true`).
  - Copy `Resources/Extensions/uBlockOriginLite` to `%LOCALAPPDATA%\Mooziac\Extensions\uBlockOriginLite` and load via `AddBrowserExtensionAsync` when `IsAdBlockEnabled == true`, or remove via `CoreWebView2BrowserExtension.RemoveAsync()` when disabled.
  - Note: Also keep the custom `WebResourceRequested` ad/telemetry URL filter and injected JS `YouTubeAdBlocker` / `adShieldScript` as belt-and-suspenders parity with macOS.

---

## 5. External Runtime Binaries (Non-Swift)

| Dependency | macOS Mechanism | Windows Equivalent |
| :--- | :--- | :--- |
| `yt-dlp` | Bundled in `Contents/Resources/yt-dlp` or auto-downloaded to `~/Library/Application Support/Mooziac/bin/yt-dlp` from `https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos` | Download `yt-dlp.exe` from `https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe` to `%LOCALAPPDATA%\Mooziac\bin\yt-dlp.exe` |
| `ffmpeg` | Discovered in `DependencyManager` / `Bundle.main` / `/opt/homebrew/bin/ffmpeg` / `/usr/local/bin/ffmpeg` / `/usr/bin/ffmpeg` | Bundle or auto-download `ffmpeg.exe` into `%LOCALAPPDATA%\Mooziac\bin\ffmpeg.exe` |
| `libmpv` | Optional runtime `dlopen("libmpv.2.dylib")` for 4K AV1/VP9/MKV local video (`MPVPlayerLayer.swift`) | Bundle `libmpv-2.dll` (or use `MediaPlayer` / `LibVLCSharp` / `Mpv.NET` via P/Invoke) |
