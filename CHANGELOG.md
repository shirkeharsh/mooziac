# Changelog

All notable changes to Mooziac are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [v2.0.2] - 2027-01-02

### macOS (`v2.0.2`, Build `36`)
- **Fixed Lock Screen Playback Cutoff (#13):** Locking the screen (`Control + Command + Q`) no longer pauses active playback; only actual system sleep (`willSleepNotification`) pauses playback, and unlocking only enforces paused state if playback was already paused. Also synced `BridgePlayerEngine` into `pauseForSleep()`, `enforcePausedStateOnWake()`, and `BackgroundMediaController` sleep assertions.
- **Updated uBlock Origin Lite (`2027.101.1756`):** Upgraded bundled extension from `2026.1012.1545` to the latest upstream release.
- **Ad Shield, Mute & Skip Fixes:** Added proactive `adPlacements`/`playerAds`/`adSlots` JSON pruning across YouTube, Shorts, and HoverPreview (not just YTM), guarded bootstrap against double-wrapping, removed `video.currentTime = video.duration` jumps that caused black frames/skipped tracks (using safe `playbackRate = 16` on buffered short ads and restoring prior mute/rate on exit or navigation), coordinated `ObserverBridge` with `YouTubeAdBlocker` so user mute is never overridden, and removed the overbroad `button[aria-label*="Skip" i]` selector.

### Windows (`v2.0.2`)
- **Hub Mode Add to Playlist:** Added visible `⋯` menu buttons on Hub online track rows, Search Top Result card, and Offline/Downloads rows (opening the same menu as right-click without affecting mini-players), plus a **`+ New Playlist…`** option inside the `Add to Playlist` submenu that creates and adds the track immediately.
- **Updated uBlock Origin Lite (`2027.101.1756`):** Upgraded bundled `uBlockOriginLite.zip` from `2026.1012.1545` to the latest upstream release.
- **Ad Shield, Mute & Skip Fixes:** Added proactive `BuildAdShieldScript` JSON ad-key pruning to `YouTubeMainWindow`, fixed permanently muted videos after YouTube ads (now saves/restores `mutedBeforeAd` & `playbackRate`), removed `v.currentTime = v.duration` jumps causing black screens/track skips, guarded `YtmInjectedScripts` against double-wrapping and mute conflicts, and removed the overbroad `button[aria-label*="Skip" i]` selector.

### Android (`v2.0.2`, `versionCode: 12`)
- **SponsorBlock Skip-Loop Fix:** Deduplicated SponsorBlock skips per segment (`lastSkippedSponsorKey`, reset on track change) and clamped seeks within `duration - 250ms` so slow networks or manual seeks never trigger repeated skips, mute dips, or black/buffering stalls. (Android continues using pure native InnerTube + ExoPlayer with zero YouTube WebView ads.)

## [v2.0.1] - 2026-12-31

### macOS (`v2.0.1`, Build `35`)
- **Android-Style Menu Bar Earbuds Icon**: Connected Bluetooth earphones now render Android's dual-earbud vector silhouette as a crisp macOS template menu bar icon (keeping `airpodsmax` for AirPods Max).
- **Audio, Lyrics, Backup & Import Modules**: Added AutoEQ DSP enhancements, JSON settings backup/restore, local `.lrc` lyrics loader, lyrics romanization inside the fullscreen lyrics stage, iTunes artwork provider, Apple Music playlist importer, and Liquid Glass dock window controller.
- **Connect, Ad Shield & Replay '26 Polish**: Synced remote audio specs & addon/JioSaavn/source switching over Mooziac Connect, strengthened the YouTube/YTM ad shield for non-Premium playback, fixed profile picture rendering, added a **Buy a Coffee** button in the update prompt window, and populated Replay '26 Flashback artworks & clips from listening history and bundled `yt-dlp`.

### Windows (`v2.0.1`)
- **Audio, Lyrics, Backup & Search Parity**: Added AutoEQ DSP enhancements, JSON settings backup/restore, local `.lrc` lyrics loader, lyrics romanization, iTunes artwork provider, Apple Music playlist importer, and expanded `YtmClient`/parser search fallback wiring in `MooziacHubWindow`.
- **Resilient `libmpv` Bootstrap**: Automatically downloads `libmpv-2.dll` when missing so in-app updates and portable launches never break playback.
- **Connect, Login & UI Fixes**: Synced remote audio specs & addon/JioSaavn/source switching over Mooziac Connect, strengthened the YouTube/YTM ad shield, fixed WebView2 login instant-close, added hand cursor across clickable controls, and fixed profile picture rendering and the update check dialog.

### Android (`v2.0.1`, `versionCode: 11`)
- **New Apple-Style OLED Welcome Flow**: Replaced the old onboarding with a 5-step `#050507` OLED welcome flow covering Language (deferred apply on exit to avoid blink/recreate), Theme & Player Style, 9 App Icons, interactive **`Mooziac Gestures`** demo (live draggable Home mini player + For You Lyrics/Video card with clamped spring padding), Data Saver, Sign in navigation fix, **Buy Coffee**, and **Star on GitHub**. Removed the temporary Settings preview option.
- **9 Selectable Launcher Icons (`Glass` Default)**: Made **Glass** the default launcher icon and For You/Home header logo (`mooziac_header_logo.png`), adding Neon, Ribbon, Blueprint, Paper, Blood Red, Chrome, Midnight, and Gold with `AppIconManager.ensureActive` upgrade safety (removed Vinyl, Cassette, and Equalizer).
- **Apple Music-Style Swipe & Progressive Crisp Artwork**: Switched Now Playing to an in-place opaque artwork crossfade with frame-0 synchronous `MemoryCache` lookup (zero stale-artwork flash), smooth direction-aware `SlidingTrackTitle` glide always enabled even in Low Power Mode, adjacent artwork prefetch, and progressive `l85-rw`/`l80-rw` WebP artwork with 404 tracking for slow networks.
- **Controls, Light Theme & Footer Polish**: Removed press-circle background ripples on **Apple Music** and **Spotify** player controls while applying the user's selected `ButtonAnimation`; fixed **Crystal Glass** Light mini player & full-artwork readability; unified all 5 Settings footer pill backgrounds (`tokens.fieldFill`) with brand colors inside the icons only (Coffee `#FFDD00`/`#B47800`, Discord `#5865F2`, YouTube `#FF0033`).
- **Audio, Backup, Lyrics & Replay**: Wired AutoEQ DSP curves, JSON backup restore, local `.lrc` lyrics, lyrics romanization, Apple Music playlist importer, iTunes artwork provider, smart shuffle, accent/AMOLED engine, Replay ready notification with single-tap gift badge & idle pill, and remote audio specs over Mooziac Connect.

## [v2.0.0] - 2026-12-30

### Architecture — Native InnerTube Engine (Zero Persistent WebView Audio Playback)
- **Eliminated WebView / WebKit Audio Playback**: macOS, Windows, and Android now stream directly through our native **InnerTube multi-client resolver** + native audio pipelines (`AVFoundation` on macOS, `libmpv` / `NAudio` on Windows, `Media3 / ExoPlayer` on Android) instead of running a hidden browser tab for playback.
- **Measured Footprint Drop**: In live testing on macOS, the native `Mooziac` app process sits at **~29 MB RSS and 0.1% CPU** (down dramatically from heavy WebKit/Chromium music players that commonly sit at 300–600+ MB RAM). WebView/WebKit is no longer used for continuous music playback — only optional one-time sign-in or browsing mode.
- **Legacy WebView Notice (macOS & Windows)**: Development on the legacy WebView-based playback architecture has **ended**. Users who specifically want the older WebView version for **macOS or Windows** can download the final WebView release **[`v1.3.3`](https://github.com/shirkeharsh/mooziac/releases/tag/v1.3.3)** (or browse earlier tags on [GitHub Releases](https://github.com/shirkeharsh/mooziac/releases)).

### Added
- **Replay '26 (Gift-Wrapped Recap)**:
  - **macOS**: Cache-first background history aggregator (`~/Library/Application Support/Mooziac/Replay2026/`) that drops a **gift-wrapped animated Mooziac icon** onto the menu bar only once everything is ready. Features a single-clock 9:16 Core Animation player with overshoot/slam motion, frame-locked Force Touch haptics, and fast **hardware VideoToolbox H.264 MP4 export** (`1080×1920`) for instant AirDrop/Messages sharing. Replay anytime from the menu bar right-click menu.
  - **Android**: Cache-first Recap engine transforming the **For You / Home** logo into a **gift-wrapped animated Mooziac icon** once ready. Uses a single shared slide clock (`graphicsLayer`-only updates for zero recomposition), `slam()` damped-sine impact reveals, sorted frame-locked `VibrationEffect` haptics, press-and-hold freeze, and crisp 9:16 PNG card sharing.
- **Multi-Addon Lossless & Hi-Res Streaming**:
  - Add one or more custom addon URLs in Settings (declarative JSON manifest / HTTP Range FLAC, ALAC, WAV, M4A).
  - Real `Content-Range` pre-flight verification catches broken/truncated servers (e.g., 4 MiB proxy caps) before switching off YouTube and automatically fails over to the next healthy enabled addon.
  - **JioSaavn stays OFF by default** and is only consulted as a fallback when explicitly enabled by the user.
  - Live **Audio & Pipeline** panel showing true format, computed bitrate (`kbps`), sample rate (`kHz`), bit depth, decoder, and DSP path.
- **Liquid Glass UI & Audio Controls (Android)**:
  - Compact in-sheet Liquid Glass **Audio & Pipeline** card with 2×3 spec bento grid, inline animated **Source** and **Preset** dropdowns, left-to-right upgrading progress bar sweep, crisp Apple-neutral light theme (`CRYSTAL_GLASS`), and smooth swipe-down dismissal.
  - Hold-to-open **Audio Source** quick switcher over blurred artwork, borderless floating bottom dock capsule with thin custom glyphs, macOS-style solid skip buttons, **Reset All** EQ/Effects button with explicit ON/OFF badges, and **Share** quick action.

### Removed
- **Seasonal Holiday Icons & Prompts**: Removed all Santa caps, snowfall overlays, and one-time Christmas gift dialogs from app icons, Hub logos, menu bar/tray icons, and update windows across **macOS**, **Windows**, and **Android**.

### Fixed
- **Stale Bitrate Reset**: Switching or failing over back to native YouTube clears any lingering lossless/addon `kbps` badge immediately.
- **Premature Hi-Res Cut-Offs**: Added HTTP/1.1 `4 MiB`-aligned progressive `Range` streaming and automatic cooldown/failover when an addon host ignores `Range` headers.
- **Clean Branding & Licensing**: Audited source, docs, and assets for clean attribution.

## [Android 1.0.4] - 2026-12-25

Merry Christmas!

### Added
- **Mooziac Connect (LAN Remote Control)**: Pair your Android phone with macOS and Windows desktops over local Wi-Fi using a 6-digit PIN and AES-256-GCM encryption, featuring a dark remote sheet with album art, seek bar, circular transport controls, live volume slider with mute toggle, one-tap song hand-off, stable device sorting, and persistent **Saved Devices**.
- **Lossless Addons**: Added lossless addon/URL support in Settings so you can stream lossless sources directly.
- **Chromecast**: Added **Cast to TV / Speaker** under **Controls & Devices** with local Wi-Fi discovery and built-in LAN streaming proxy.
- **SoundCloud Playlist Import**: Import public SoundCloud playlists straight into your library.
- **Unified Search with Video Button**: Deduplicated matching Song/Video rows and replaced the inline download icon with a **Video** button that opens the music video directly inside **For You** without altering **Mooziac Spaces**.
- **Video & YouTube Enhancements**: Expanded **For You** music videos with inline quality selection, manual fullscreen with slim seek bar, swipe-down exit, collapsing YouTube search bar on scroll, floating Scroll-to-Top button, and native YouTube-style fullscreen/rotation handling.
- **Lyrics & Translation**: Combined language and lyrics settings, added a **Translate** button next to the Now Playing lyrics close arrow, timestamp-preserving translation, and improved lyrics query matching.
- **Festive Update Screen**: Added animated **Star** and **Send a Gift** buttons on the update dialog.
- **Equalizer & Spatial Audio**: Unified 10-band/System EQ with **Studio Clarity** and **Spatial Audio** support.

### Improved & Fixed
- **Bluetooth Playback Stability**: Fixed Bluetooth fast-slow-fast audio wobble by restoring native float output defaults on `DefaultAudioSink`.
- **Gapless Audio & Micro-Fades**: True queue-ahead gapless preload, instant Skip Next fast-path, and smooth play/pause edge fades.
- **Sharper Now Playing Artwork**: Upgraded cover fetching to `l100` CDN quality (`1200px` / `1440px`) and pushed **Full Artwork** fade/blur lower so more of the cover stays crisp.
- **AirPods Output Icon**: Upgraded Bluetooth output indicator to a refined dual-earbud silhouette.
- **Home Load Fix on Per-App Locales**: Pinned YouTube Music API `gl`/`hl` to device system locale so language-only per-app locales never cause HTTP 400 errors.
- **Glitch-Free Video Scrubbing**: Rebuilt YouTube video scrubber with a single unified `awaitEachGesture` handler on a larger `38dp` hit target.
- **Settings Cleanup**: Reorganized **Controls & Devices** and kept **Updates & About** focused on updates and version info.

## [Windows 1.0.3] - 2026-12-25

Merry Christmas!

### Added
- **Mooziac Connect Server**: LAN remote control server in the system tray menu (`Remote Control (Connect)...`) with 6-digit PIN, UDP discovery, AES-256-GCM encryption, UI-thread command dispatch fix, and live volume control.
- **Chromecast**: Added **Cast to Device...** in the tray menu for Cast device playback control.
- **Festive Update Screen & Live Progress**: Added gentle snowfall, a Santa cap on the Mooziac icon, **Send a Gift**, and a live download/SHA-256 verification/install progress bar so updating never appears frozen.
- **SoundCloud Playlist Import & Extra Lyrics Fallbacks**: Added public SoundCloud import and `SimpMusic` / `NetEase` / `KuGou` / `lyrics.ovh` lyrics fallbacks.
- **Localized Resource Packs**: Added 12 language `Resources.resw` string packs.

### Improved & Fixed
- **Clean Popups & Resizable Windows**: Redesigned `RatingPromptWindow` as a dark 2x2 dialog, fixed `DiscordPromptWindow` sizing, enabled resizing on YouTube/Shorts windows, and removed the bottom-right player resize-grip arrow.
- **Playlist & Lounge Fixes**: Fixed logged-in playlist sync (`__Secure-3PAPISID`, auto-sync trigger, `FEmusic_library_landing` fallback) and fixed the first-time blank Lounge panel crash.
- **Discord RPC & Tray Scroll Volume**: Fixed Discord Rich Presence progress sync and added tray icon scroll-wheel volume control.

## [1.3.3] - 2026-12-25

Merry Christmas!

### Added
- **Mooziac Connect Server**: Added right-click menu bar **Remote Control (Connect)...** with 6-digit PIN, Bonjour/UDP discovery, AES-256-GCM encryption, and live volume control; the pairing dialog auto-closes once your phone connects.
- **Chromecast**: Added **Cast to Device...** in the right-click menu bar for local Wi-Fi device discovery and playback control.
- **Festive Update Screen**: Added gentle snowfall, a Santa cap perched on the Mooziac icon, and **Send a Gift** inside the update window.
- **SoundCloud Playlist Import & Extra Lyrics Fallbacks**: Added public SoundCloud import and `SimpMusic` / `NetEase` / `KuGou` / `lyrics.ovh` synced LRC fallback providers.
- **Localized String Catalog**: Added `Localizable.xcstrings` covering 12 languages.

### Fixed
- **Global Keyboard Shortcuts (#10)**: Removed conflicting `⌘⇧` default shortcuts so standard macOS text-selection shortcuts are never interrupted (defaults are now strictly `⌃⌥`), and added **Customize Shortcuts…** in the menu bar to toggle, remap with conflict warnings, or reset shortcuts.

## [Android 1.0.3] - 2026-12-22

### Added
- **Two-Way YouTube Playlist Sync**: Synced YouTube Music playlists appear directly inside **Library → Playlists** (`· YouTube Music`) and the **Add to Playlist** picker; adding/removing tracks or renaming synced playlists pushes changes back to YouTube via background WorkManager sync.
- **Smart Radio Queue from Search**: Playing a song from search results now seeds an algorithm-based YouTube Music radio queue instead of queuing the remaining search results.
- **Local Folder Tree View**: Added a **Folders** tab under **Library → On this device** that preserves your exact directory hierarchy.
- **CUE Sheet & Legacy Encoding Support**: Added `.cue` sheet parsing with BOM/UTF-8 and scored legacy encoding fallback (`windows-1251`, `GBK`, `Shift_JIS`, `EUC-KR`, `windows-1252`), plus native Media3 `ClippingConfiguration` playback for single-file album images.

### Fixed
- **Left-Side Card Text Clipping**: Removed outer rounded-corner clipping on Home `MediaCard` and Artist `Albums & Singles` cards so captions are no longer cut off on the left.
- **YouTube Library Sync Errors**: Empty or unmapped **Albums** and **Followed artists** shelves no longer cause sync to report a failure.

### Security & Privacy
- **Strict Zero Telemetry**: Removed the version-check ping.

## [Windows 1.0.2] - 2026-12-22

### Added
- **Local Folder Tree View**: Added a folder-tree toggle in the offline library preserving your exact directory hierarchy.
- **CUE Sheet & Legacy Encoding Support**: Added `.cue` sheet parsing with `System.Text.Encoding.CodePages` fallback (`windows-1251`, `GBK`, `Shift_JIS`, `EUC-KR`, `windows-1252`) and single-file virtual-track playback with auto-advance.

### Security & Privacy
- **Strict Zero Telemetry**: Removed the version-check ping.

## [1.3.2] - 2026-12-22

### Added
- **Local Folder Tree View**: Added a folder-tree toggle in the offline library preserving your exact directory hierarchy (`Genre / Artist / (Year) Album / Track`).
- **CUE Sheet & Legacy Encoding Support**: Added `.cue` sheet parsing with encoding fallback (`windows-1251`, `GBK`, `Shift_JIS`, `EUC-KR`, `windows-1252`) and single-file virtual-track playback with auto-advance.

### Security & Privacy
- **Strict Zero Telemetry**: Removed the version-check ping.

## [Android 1.0.2] - 2026-12-21

### Added
- **Jam Session Controls**: Hosts can now accept or reject incoming listener join requests.
- **Live Emoji Reactions**: Express yourself in the Jam lounge using the new emoji reaction button and grid menu.
- **Discord Community**: Easily join the Mooziac community with a new welcome prompt and direct links in the settings footer.

### Improved
- **Jam Screen Redesign**: Refreshed the lounge layout with fixed headers and controls, keeping only the queue list scrollable.
- **Smoother Progress Bar**: Enjoy smoother dragging, tap-to-seek functionality, and a dynamic thumb indicator in the Jam lounge player.
- **App Updates**: The update system now more accurately parses platform-specific release notes for Android.

## [Windows 1.0.1] - 2026-12-21

### Added
- **Discord Community Integration**: Added a welcome prompt on first launch and a quick shortcut in the system tray menu so you can easily join our community server.

### Improved
- **Smart Rating Prompts**: Adjusted our rating prompt criteria to feel less intrusive by requiring fewer total prompts and more completed songs.
- **Smoother Updates**: Enhanced update checks to accurately target Windows releases and properly compare semantic versions.

## [1.3.1] - 2026-12-21

### Added
- Added a friendly first-launch welcome prompt and menu bar option to join the official Mooziac Discord community.
- Introduced live audio route monitoring to display connected headphones or earphones directly in the status menu.

### Improved
- Enhanced the menu bar status icon to dynamically reflect active headphones or festive icons.
- Optimized app startup, update checking for macOS releases, and InnerTube client reliability with cached rules and faster window reopening.

## [1.3.0] - 2026-12-18

### Added & Improved
- **Unified Multi-Platform Repository**: Integrated Windows (`WinMooziac`) and Android (`RoidMooziac`) source trees alongside macOS (`Mooziac`).
- **Smarter Update Checker**: `UpdateManager` now verifies that a `.dmg` or `.zip` macOS asset is present in GitHub Releases before prompting, strips Android `versionCode:` metadata from release notes, and embeds a scrollable changelog view when release notes exceed the compact dialog height.

## [1.2.9] - 2026-12-09

### Security
- **JavaScript Escaping & Input Validation**: Properly JSON-escaped all video IDs interpolated into YouTube / YouTube Music WebView scripts (`String.jsStringLiteral`), dropped untrusted video IDs not matching `[A-Za-z0-9_-]{11}`, removed the unused `setEQPreset` script injection sink, and added unit tests (`JSStringLiteralTests`).
- **Safe Listen Along Invites**: Opening a `mooziac://` Listen Along link now fetches live room details and asks for confirmation before joining, showing who hosted the room and who shared the link.

### Added & Improved
- **Native YouTube Channels & Hover Previews**: Full native YouTube channel pages (banner, handle, subscriber/video counts, description, Subscribe toggle, tabs, and Latest/Popular/Oldest sort chips), clickable channel links across cards, and muted inline thumbnail video previews on hover.
- **Floating Miniplayer & Warm WebView**: Navigating back to Native Home while a video plays drops it into a floating `360×202.5` bottom-right miniplayer instead of stopping playback, with a warm idle WebView teardown delay (`600s`).

### Fixed
- **Fullscreen, Menu Bar & Sidebar Polish**: Fixed fullscreen rendering from Native Home, kept macOS menu bar and Mooziac navbar aligned cleanly in fullscreen without a middle titlebar gap or Dock icon in windowed mode, and fixed left sidebar collapse constraints and layout gaps.

## [1.2.7] - 2026-11-29

### Added
- **Native YouTube Browse UI**: Fast native macOS glass interface with Home, Subscriptions, You, Library, Downloads, and Watch History sidebar tabs, category chips, and search suggestions.
- **Native 4K Offline Player (`libmpv`)**: Play downloaded 4K AV1, VP9, HEVC, MKV, and WebM videos directly inside Mooziac with saved progress and next/previous controls.
- **Local Watch History Tab**: Dedicated Watch History tab below Downloads showing thumbnails, channels, durations, and watch progress with right-click remove/clear.
- **Shorts Window & Glass Theme**: Dedicated YouTube Shorts window and styled glass playback theme.
- **Quick Download Menu & Circular Progress**: Compact 2-option menu (**Video Best Quality + CC** and **Audio Only**) with live circular progress in the header download button.

### Improved & Fixed
- **Direct YouTube Switch & Open YTMusic**: Added a curvy YouTube button on the Music player to jump straight to YouTube, and moved **Open YTMusic** to the menu bar right-click menu.
- **Seamless Mode Switching**: Restores the Music player at its exact previous screen position and syncs the play/pause button to paused (`▶`) when returning from YouTube.
- **Stability & Animation Fixes**: Fixed Watch History playback loading hangs and centered circular download progress animations.

## [1.2.6] - 2026-11-28

### Added
- Unified Google Session & Account Menu: Shared sign-in across both YouTube Music and YouTube Mode (`WKWebsiteDataStore.default()`), with an organized Account & Sync menu showing signed-in identity, Sign In / Sign Out, YouTube Music sync, and a Scrobbling submenu.
- Full YouTube Music Two-Way Playlist Sync: Syncs remote YouTube Music playlists into the player, creates playlists from local tracks/folders, updates metadata/privacy, deletes playlists locally or from YouTube Music, and supports move/reorder operations plus WebView-backed SAPISID/internal API requests.
- Local Songs Folder Playlists: Import any local music folder directly as a named playlist (using the folder name instead of placing tracks into Downloads), renameable and editable afterward.
- Playlist Organization & Smart Playlists: Added playlist folders, smart playlists, custom sort modes (Custom, Title, Artist, Duration, Date Added), cover/description/privacy editing, Duplicate & Merge actions, batch multi-select actions, and M3U8/JSON import & export.
- YouTube Mode Shorts & Offline Playlists: Added a Shorts button to the YouTube Mode header bar, plus YouTube Mode playlist queue playback (Play All / Shuffle Play), track reordering/removal, saved-video search, and M3U8/JSON import & export.
- Quick Controls Ad Blocker Toggle: Added an Ad Blocker toggle directly in the Music Player Quick Controls menu and defaulted Ad Blocker to OFF when signed in so users can re-enable it as needed.
- Automatic yt-dlp Helper Installation: Added automatic yt-dlp helper installation and expanded binary lookup paths with MP4/M4A format fallback selectors for YouTube downloads.

### Improved
- Playback Reliability: Improved play/toggle-play/skip logic to check whether a video ID is loaded, resolve DOM watch cards, and prompt users to finish Google sign-in if `accounts.google.com` is open.
- PiP Window Restoration: Minimizing YouTube Mode while Picture-in-Picture is active keeps the host window alive transparently so macOS's "Return to Window" button and menu bar toggles reliably restore the player window.

### Fixed
- Music Autoplay When Opening YouTube Mode: Removed the hidden YouTube Music WKWebView reload from `MainVideoWindowController.checkAuthenticationStatus()` and guarded `YTMWebViewContainer` `didFinish` loads during YouTube Mode so Mooziac stays paused when switching to YouTube.
- Single-Account Schema Consolidation: Consolidated local and YouTube SQLite tables back to clean single-account schemas without losing existing liked songs, playlists, folders, or history.

## [1.2.5] - 2026-11-25

### Added
- Scrobbling Controls: Added native toggles for Last.fm and ListenBrainz in Quick Controls (right-click menu) with instant account connect and disconnect options.
- Smart Scrobble Engine: Automatically cleans YouTube video clutter from track titles, ignores ads and early skips, and retries failed scrobbles when back online.
- Launch at Login Toggle: Added a native toggle in Quick Controls that syncs directly with macOS Login Items.

### Improved
- Lyrics Text Contrast: Added subtle black border outlines to lyrics in the Hero visual stage for sharp readability across bright album covers.
- Window Dragging: Smoothed out window movement to prevent edge outline jitter and flickering while repositioning the player.
- Player Sizing & Transitions: Refined Hero view heights (176 pt idle / 304 pt with controls) and fixed browser view resets when exiting video playback.

### Security
- Cloudflare Serverless Proxy: Last.fm authentication and signing are routed through Cloudflare Pages proxy (https://mooziac.pages.dev/api/lastfm), eliminating hardcoded API keys and secrets from the client.

## [1.2.4] - 2026-11-23

### Added
- Global Shortcuts Toggle: Added native toggle in Quick Controls (menu bar right-click menu) to easily enable or disable system-wide media shortcuts (e.g. `Control + Option + Right Arrow`, `Cmd + Shift + Space`).
- Borderless Hero Player: Immersive borderless player mode with edge-to-edge album artwork presentation and auto-hiding playback controls during idle listening.
- Interactive Artwork Toggle: Click directly on the album artwork in the player to effortlessly expand and collapse the Hero Player visual stage.
- Up Next Queue & Alerts: Live interactive Up Next queue management with drag reordering, track removal, playlist saving, and menu bar alerts for upcoming songs.
- Instant Video Search (/): Prefix any search query with / (e.g. / Starboy or / Bohemian Rhapsody) to instantly search and play the official video directly in the video window.
- 3D Dynamic Lyrics Stage: Multi-layered perspective lyrics experience with tuned Gaussian background blur and crystal-clear text contrast.
- Automated Test Suite: Added automated unit tests for menu bar title truncation, hero player layout, artwork blur caching, and waveform theming.

### Changed
- Waveform Progress Theme Styling: Frosted glass theme now features refined greyish unplayed track bars and enhanced played contrast for crisp visibility in light and dark modes.
- Menu Bar Title Truncation: Long song titles exceeding 30 characters in the macOS menu bar are gracefully truncated with `...` to prevent crowding status bar icons.

## [1.2.3] - 2026-11-21

### Added
- Mini-Player Live Search: Integrated live YouTube Music search results directly into the dynamic search field with debounced autocomplete and instant track playback.
- Optimistic Track Updates: Dynamic Island mini-player UI updates metadata in under 16ms on skips without waiting for network buffering.

### Changed
- Context Menu Layout: Promoted "Pin Player on Top", "Focus Audio", "Prevent Wake Auto-Play", and "Hide Mooziac Branding" to the very top of the menu bar right-click menu.
- Native Text Alignment: Adjusted capsule toggle label margins from 21pt to 14pt, achieving pixel-perfect alignment with standard macOS menu items.
- Focus Audio Relocation: Extracted "Focus Audio" from the Trackpad Gestures submenu and placed it alongside primary player toggles.

### Improved
- In-Place SPA Navigation: Replaced full web page reloads with in-place client navigation (`resolveCommand`), eliminating queue conflicts and audio stuttering during track changes.
- YouTube Ad Suppression: Updated ad element filtering and video preroll skipping rules.
- Headless Build Pipeline: Added headless environment detection to `build_app.sh` and CI workflows to prevent Finder AppleScript freezes during DMG creation.

## [1.2.2] - 2026-11-15

### Added
- Wake Auto-Play Suppression: Added an option to prevent playback from automatically starting when waking your Mac from sleep or unlocking after idle.
- Discord Status Customization: Added settings to hide Mooziac branding and interactive buttons in Discord Rich Presence.
- Community & Support Prompt: Added a native Bento Grid prompt to Star on GitHub, Buy Me a Coffee, or access the Support portal with a 14-day local snooze.

### Changed
- Settings Control Styling: Modernized capsule toggles and step switches with improved theme baseline alignment and hover feedback.

### Fixed
- IME & Accent Popup Layering: Adjusted panel window ordering so Chinese and Japanese candidate lists and accent key hold popups appear above the search bar.
- Search Shortcut Interception: Prevented global player hotkeys (such as "M" for mute) from firing while typing in the search field.
- Mini-Player Track Selection: Resolved search dropdown click race conditions and eliminated millisecond audio overlap during track switches.
- Artwork Cache Synchronization: Resolved an issue where album artwork could fail to load during rapid track navigation.

## [1.2.1] - 2026-10-30

### Added
- Auto-Hiding Fullscreen Overlay: Header bar floats over fullscreen video playback and auto-reveals on top-edge hover or cursor proximity.
- Window Fullscreen Shortcut: Added Control+Command+F shortcut to toggle standard macOS window fullscreen mode independently of player video fullscreen.
- Multi-Space Picture-in-Picture: Added setting and notification support to keep picture-in-picture windows floating across all macOS desktop spaces.
- Live Caption Integration: Added caption state tracking and bridge telemetry to the video playback model.

### Changed
- Dynamic Sleep Prevention: Replaced persistent system sleep prevention on launch with state-driven assertions that engage only during active audio or video playback.
- Status Item Click Toggle: Left-clicking the status item in YouTube mode now toggles the window between frontmost and hidden.
- DOM Mutation Optimization: Streamlined element classification for modal and toast overlays to eliminate redundant tree walks and lower CPU usage during long playback sessions.
- Quality Badges: Standardized video quality selector labels to AUTO, SD, HD, FHD, 2K, and 4K.
- Default Download Folder: Set default video download location to ~/Downloads/MooziacTube.

### Fixed
- SQLite String Deallocation Crash: Replaced raw pointer bindings with SQLITE_TRANSIENT across all prepared statements in YouTubeDatabaseManager.
- Double Volume Attenuation: Fixed an issue where web volume was reduced in addition to macOS system volume adjustments.
- Keyboard Shortcut Focus Stealing: Added strict key window checks to prevent shortcut interception while typing in other windows or text inputs.
- Playback Command Routing: Restricted MPRemoteCommandCenter media key handlers strictly to the active player mode.
- Download Cancellation Alert: Suppressed erroneous failure alerts when downloads are intentionally cancelled by the user.

## [1.2.0] - 2026-10-21

### Added
- Native YouTube Video Player: Added dedicated YouTube video viewing mode with seamless switching between the menu bar music player and the standalone video window.
- VideoToolbox Hardware Decode: VideoToolbox hardware decode preference with VP9 and H.264 optimization, reducing power draw to ~2.8W and lowering CPU cluster load.
- Distraction-Free Playback & SponsorBlock: Embedded declarative content styling and clutter filtering rules alongside automatic SponsorBlock segment skipping.
- Fullscreen & Playback Hotkeys: Native fullscreen toggle via F key, playback seeking via J/K/L, speed adjustment via [ / ], and timestamped URL copying via Cmd+Shift+C.
- Unit Test Suite: Added test coverage for video quality levels, thermal defaults, video playback state calculations, shorts URL extraction, and settings notifications.

### Changed
- Thermal & Battery Optimization: Eliminated status item animation CPU spin, disabled unnecessary high-frequency mouse tracking, and defaulted playback quality to 1080p Full HD for cool running on Apple Silicon and Intel Macs.
- Trackpad Edge Volume Continuity: Unified edge volume sliding across music and video playback with continuous CoreAudio volume tracking and physical haptic feedback.
- Clean Text Alignment: Removed non-standard emojis and symbols across menus and documentation for uniform left alignment.

## [1.1.8] - 2026-09-29

### Added
- **Fluid Circular Download Animation**: Integrated GPU-accelerated Core Animation for real-time, buttery-smooth progress tracking during track downloads.
- **Stage-Aware Download Progress**: Granular progress reporting across network downloading, audio conversion, and metadata/lyrics finalization to eliminate progress stalls.
- **Help & Support Menu Item**: Added quick access to the Mooziac Support portal directly from the menu bar context menu.

### Changed
- **Redesigned Settings Footer**: Clean minimal 3-column utility bar featuring `Git Star` (aligned under preferences), a centered version badge (`v1.1.8`), and `Support` (Buy Me a Coffee).
- **Theme-Adaptive Utility Styling**: Standardized typography, baseline alignment, and interactive hover highlights across all player appearances.

### Fixed
- Fixed download button progress skipping and premature state resets during post-processing.

## [1.1.7] - 2026-09-21

### Added
- Menu bar status item scroll wheel and trackpad gesture support to adjust volume directly across all spaces and active applications.
- Smooth menu bar status icon fadeout animation (0.22s ease-out) when quitting from the context menu.
- Loudness metadata prefetching and in-memory caching for seamless track transitions.

### Changed
- Compacted menu bar track titles and artists to 15 characters with ellipsis (`...`) to prevent menu bar overcrowding while keeping continuous display active.
- Universal 2 build pipeline with architecture-isolated scratch compilation directories (`.build/arm64` and `.build/x86_64`) and automated cache purging.

### Fixed
- Fixed loudness leveling volume surge on track change by removing unnormalized volume resets, correcting decibel normalization conversion math, and adding smooth 250ms cosine volume easing.
- Replaced the confirmation dialog on quit with instant, clean process termination and zero orphaned background processes.
- Prevented spacebar play/pause hotkey interception when typing into web search inputs, comments, and text fields.

## [1.1.6] - 2026-09-17

### Added
- Multi-tier hotkey seeking: hold Option for 15-second jumps or Shift for 30-second jumps using Left/Right arrow keys.
- Trackpad gesture mapping options for 15-second and 30-second forward and backward seeking.
- Smart track advancement when seeking within 1.5 seconds of a track's end.
- Loudness Leveling toggle integrated directly into Player Preferences.
- Focus Audio toggle integrated into Trackpad Gesture Settings under the Trackpad Master toggle.
- Buy Me a Coffee support action in the update manager dialog.
- Unit test suite coverage for gesture actions, variable seek durations, and queue transitions.

### Changed
- Relocated Focus Audio toggle from Player Preferences to Trackpad Gesture Settings.
- Centered Menu Bar Lyrics now update instantly with zero flying or sliding animations.
- Redesigned in-app software update dialog with improved typography, layout alignment, and persistent support actions.

### Fixed
- Preserved playlist queue context and active anchor track when advancing between songs.
- Prevented unlinked state shifts during rapid track transitions.

## [1.1.5] - 2026-09-08

### Added
- Unit test suite (`MooziacTests`) covering download URL extraction, queue persistence, synced LRC lyrics parsing, and query filters.
- Continuous Integration workflow (`.github/workflows/ci.yml`) running headless debug and release builds and parallel unit tests on macOS 14 runners.
- Apple Unified Logging (`os.Logger`) across network, database, audio, lyrics, and lifecycle subsystems.

### Changed
- Refactored `SettingsPanel` (4,790 lines) and `PlaylistLibraryView` (3,706 lines) into focused, modular components.
- Reduced singleton footprint from 31 to 24 core services, migrating private helpers to dependency injection.
- Audited all silent error sites (`try?`) with structured do-catch blocks and diagnostic logging.
- Cleaned and updated documentation with accurate architectural maps and zero promotional hype.

### Removed
- Dead build target configurations and unused icon and graphic assets.

## [1.1.4] - 2026-09-08

### Added
- Floating Synced Menu Bar Lyrics HUD with instant song transitions, ad metadata suppression, and multi-script support.

### Changed
- Background playback engine with continuous Web Audio keepalive to prevent WebKit process throttling during menu bar interactions.
- Forced high-bitrate stream selection (256 kbps AAC / 160 kbps Opus) with real-time stream diagnostics.
- Playlist and queue reliability improvements for autoplay recovery and metadata synchronization.
- Search bar animation transitions refined to eliminate horizontal flicker during expansion.
- In-app update dialog decoupled from GitHub star button.

## [1.1.3] - 2026-09-07

### Fixed
- Fixed lyric persistence bug where offline LRC lyrics remained active after switching to online playback.
- Decoupled LRC sidecar files strictly to offline playback mode to avoid cross-engine state contamination.
- Reduced lyric synchronization drift and increased WebKit observer polling frequency to 4 Hz when HUD is visible.

## [1.1.2] - 2026-09-03

### Changed
- Reduced idle CPU usage to under 0.4% by allowing WebKit rendering engines to enter low-power sleep when playback is paused.
- Reduced active playback CPU usage by approximately 50%.

### Fixed
- Resolved recursive sync loop in `PlaylistSyncManager` on network errors or expired session tokens.
- Graceful network error handling during playlist sync, preserving local database state for subsequent cycles.

## [1.1.1] - 2026-09-01

### Added
- Dynamic light and dark mode appearance switching with real-time theme updates.
- Refined contrast rims and search field focus borders across glass and liquid themes.
