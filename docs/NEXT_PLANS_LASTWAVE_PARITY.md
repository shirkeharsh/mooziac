# Mooziac Next Plans — LastWave Parity Roadmap (Codebase-Exact)

> **Hard Architectural Rules:**
> - **macOS:** **DO NOT** touch the mini-player (`DynamicIslandPlayerView` / `SettingsPanel.swift`) or its 3-dots menu. All new UI/settings live **exclusively** inside **Liquid Glass Settings** (`Sources/Mooziac/Bridge/LiquidGlassDockWindowController.swift` -> `Tab.settings` / `buildSettingsHub()` / `SettingsCategory`).
> - **Windows:** **DO NOT** touch the mini-player (`Sources/WinMooziac/Mooziac/Views/Player/SettingsPanel.cs`) or its 3-dots menu. All new UI/settings live **exclusively** inside **Mooziac Hub** (`Sources/WinMooziac/Mooziac/Views/Windows/MooziacHubWindow.cs` -> `HubTab.Settings` / `SettingEntry` / `SettingsCategory`).
> - **Android:** Full freedom inside `Sources/RoidMooziac/` (`SettingsScreen.kt`, `NowPlayingSheet.kt`, `KaraokeLyricsStage.kt`, `HomeScreen.kt`, `MooziacTheme.kt`).
> - **Zero persistent WebView:** All new features use native HTTP/JSON APIs, native DSP, local SQLite/JSON, and native UI rendering.

---

## Existing Hub Structure (Already Matches 1:1 on Desktop)

Both desktop hubs already expose the exact same **10 `SettingsCategory` tabs**:
- `account` — Account & Sync
- `audio` — Audio & Playback
- `video` — Video & Hero Mode
- `lyrics` — Lyrics
- `appearance` — Appearance & Window
- `privacy` — Ad Block & Privacy
- `shortcuts` — Shortcuts & Connect
- `gestures` — Trackpad Gestures
- `library` — Library & Downloads
- `updates` — Updates & Support

> **Note:** On Windows, `MooziacHubWindow.cs` already defines `SettingEntry(Category, SectionTitle, Title, Subtitle, Keywords, MakeView)` — new settings rows plug straight into the existing registry and keyword index.

## Already Done / Already Present in Codebase (Do Not Rebuild)
- **Just implemented locally (ready to test/commit):**
  - Updated YouTube Music `Songs` filter param (`EgWKAQIIAWoKEAkQBRAKEAMQBA==`) + parallel filtered `Songs` & unfiltered Top Results merge + multi-renderer parsing (`musicShelfRenderer`, `musicCardShelfRenderer.contents`, `itemSectionRenderer.contents`) in:
    - macOS: `Sources/Mooziac/Managers/YTMClient.swift`
    - Windows: `Sources/WinMooziac/Mooziac.Core/Services/Network/YtmClient.cs` & `YtmJsonParsers.cs`
    - Android: `Sources/RoidMooziac/app/src/main/java/app/mooziac/ui/screens/SearchResults.kt`
- **Already exists in Mooziac (extend instead of duplicating):**
  - **macOS:** `StreamAudioCache.swift`, `EqualizerEngine.swift`, `NativeAudioPlayer.swift`, `NetworkMonitor.swift`, `AppArtworkHelper.swift`, `LyricsManager.swift`, `ExtraLyricsProviders.swift`, `ScrobbleManager`, `SpotifyPlaylistImporter.swift`, `SoundCloudPlaylistImporter.swift`, `FlashbackApp.swift`.
  - **Windows:** `AutoMixEngine.cs`, `MpvAudioEngine.cs`, `EqualizerEngine.cs`, `StreamAudioCache.cs`, `LoudnessAndDropHelpers.cs`, `NetworkMonitor.cs`, `BetterLyricsProvider.cs`, `ExtraLyricsProviders.cs`, `ArtworkThemeManager.cs`, `AppArtworkHelper.cs`, `ScrobbleManager.cs`, `SpotifyPlaylistImporter.cs`, `SoundCloudPlaylistImporter.cs`.
  - **Android:** `ChunkedDataSource.kt`, `ResilientHttpDataSource.kt`, `StreamCache.kt`, `EqualizerProcessor.kt`, `EqPresetStore.kt`, `SpatialAudioSupport.kt`, `UnifiedLyricsEngine.kt`, `FallbackLyricsProviders.kt`, `HomeSpaces.kt`, `KaraokeLyricsStage.kt`, `NowPlayingSheet.kt`, `OfflineSongs.kt`.

---

## Phase 1 — Bulletproof Search, Streaming Reliability & Networking (Backend Only + Hub Toggles)

| Feature | Exact Implementation (No Mini-Player Changes) | macOS | Windows | Android |
| --- | --- | --- | --- | --- |
| **Fresh `visitorData` Retry** | Clear cached visitor token on empty/failed search, fetch fresh `visitorData`, retry once. | `YTMClient.swift` | `YtmClient.cs` | `core-innertube/YouTube.kt` |
| **Signed-in vs Anonymous Retry** | If anonymous search returns empty on a restricted network, retry with existing auth headers. | `YTMClient.swift` + `AccountSessionManager.swift` | `YtmClient.cs` + `AccountSessionManager.cs` | `core-innertube/InnerTube.kt` |
| **`WEB` YouTube Fallback** | Plain JSON HTTP fallback to `www.youtube.com/youtubei/v1/search` (`WEB` client) only if `WEB_REMIX` (`music.youtube.com`) returns empty. No WebView. | `YTMClient.swift` | `YtmClient.cs` | `core-innertube/YouTube.kt` |
| **Language/Version-Aware Dedup & UGC Filter** | Keep only official `musicVideoType` (`ATV`, `OMV`, `OFFICIAL_SOURCE_MUSIC`) in Songs; dedup by `(baseTitle, artistTokens, take, language)` so Hindi/dub versions don't hide originals. | `YTMClient.swift` | `YtmJsonParsers.cs` | `SearchResults.kt` |
| **Cross-Script Suggestion Cleanup** | Fold Latin diacritics only (preserve Indic/CJK/Hangul/Kana) and filter junk tags (`slowed`, `tiktok`, `gameplay`, `edit`). | `YTMClient.swift` | `YtmJsonParsers.cs` | `SearchResults.kt` |
| **Mid-Song Stream URL Refresh (~59s Stall Fix)** | Intercept expired/403/EOF Range responses, re-resolve stream URL transparently, resume at exact byte/time offset. | `InnerTubeStreamProvider.swift` + `NativeAudioPlayer.swift` | `InnerTubeStreamProvider.cs` + `MpvAudioEngine.cs` | Extend `ResilientHttpDataSource.kt` + `StreamResolver.kt` |
| **Adaptive & Per-Network Quality** | Separate Wi-Fi vs Metered/Mobile quality tiers + `Auto` buffer-health downgrade; toggle lives in `SettingsCategory.audio` (Hub/Liquid Glass) / `SettingsScreen.kt` (Android). | `NetworkMonitor.swift` + `StreamBridgeResolver.swift` + Hub `audio` | `NetworkMonitor.cs` + `StreamBridgeResolver.cs` + Hub `Audio` | `MooziacPreferences.kt` + `AudioQuality.kt` + `SettingsScreen.kt` |
| **Deep Link Playback Resolver** | Resolve Spotify/YouTube/YTM links directly into playback queue without opening a browser tab. | `AppDelegate` / URL handler | `ProtocolRegistrar.cs` | `intent-filter` + `MooziacPlayerCoordinator.kt` |

---

## Phase 2 — Apple-Music-Grade Lyrics, Artwork & Visuals

| Feature | Exact Implementation (No Mini-Player Changes) | macOS (Hub + Fullscreen Stage) | Windows (Hub + Fullscreen Lyrics) | Android (Full Freedom) |
| --- | --- | --- | --- | --- |
| **Frame-Locked Word-Sync Lyrics Clock** | Tighten display-link / `Choreographer` clock (vs polling) so word highlights stay buttery at 60/120Hz; pause when stage is hidden. | `FullscreenLyricsStageView.swift` + `LyricsManager.swift` | `LyricsManager.cs` + Hub lyrics view | `KaraokeLyricsStage.kt` + `UnifiedLyricsEngine.kt` |
| **Inactive-Line Blur & Instrumental Break Dots** | Soft depth-of-field blur on non-active lines + animated 3-dot pulse during instrumental gaps. | `FullscreenLyricsStageView.swift` | Hub lyrics view | `KaraokeLyricsStage.kt` |
| **Word-Sync Provider Support** | Add LRCLIB-compatible word/line-sync JSON client as an extra fallback provider. | `ExtraLyricsProviders.swift` | `ExtraLyricsProviders.cs` + `BetterLyricsProvider.cs` | `FallbackLyricsProviders.kt` |
| **Offline Lyrics Romanization** | Native transliteration (`CFStringTransform` / ICU / lightweight rules for Hindi/Japanese/Korean/Cyrillic); toggle in `SettingsCategory.lyrics`. | `LyricsManager.swift` + Hub `lyrics` | `LyricsManager.cs` + Hub `Lyrics` | `UnifiedLyricsEngine.kt` + `SettingsScreen.kt` |
| **Local Embedded & Sidecar `.lrc` Lyrics** | Read embedded tags and matching `.lrc` files for offline/local tracks. | `LocalLibraryManager.swift` | `LocalLibraryManager.cs` | `core/library/LocalLibraryManager.kt` |
| **Lyric Quote PNG Share Card** | Render selected lines + cover art to shareable PNG natively. | `FullscreenLyricsStageView.swift` | Hub lyrics view | `KaraokeLyricsStage.kt` |
| **iTunes HD Artwork Fallback** | Off-main-thread iTunes Search JSON fallback for sharp 1:1 cover art when YouTube thumbnails are 4:3/blurry. | `AppArtworkHelper.swift` | `AppArtworkHelper.cs` | `core/data/ArtworkUrl.kt` |
| **Beat-Synced Ambient Backdrop & Canvas** | Subtle audio-reactive ambient glow + optional muted looping `.mp4` Canvas behind Fullscreen/Now Playing (never on desktop mini-player). Toggle in `SettingsCategory.appearance` / `video`. | `FullscreenLyricsStageView.swift` + `HeroVideoOverlayView.swift` | Hub Now Playing / `ActiveAcrylicBackdrop.cs` | `NowPlayingSheet.kt` + `NowPlayingThemeVisuals.kt` |

---

## Phase 3 — Audio Engine & DSP Polish (Zero-Pop Transitions)

| Feature | Exact Implementation | macOS (`Sources/Mooziac/Audio`) | Windows (`Sources/WinMooziac`) | Android (`Sources/RoidMooziac`) |
| --- | --- | --- | --- | --- |
| **Smooth Crossfade & HotSwapFade** | Equal-power overlap fade on track transitions *and* mid-song Hi-Res quality upgrades. All controls live in Hub `audio` tab (never mini-player). | `NativeAudioPlayer.swift` + `BridgePlayerEngine.swift` | Extend existing **`AutoMixEngine.cs`** + `MpvAudioEngine.cs` | `MooziacPlayerCoordinator.kt` |
| **AutoEQ Presets & 15-Band Parametric EQ** | Bundle compact AutoEQ headphone curves; map freq/gain/Q to native biquads. Configure inside Hub `Equalizer` / `audio` view. | Upgrade `EqualizerEngine.swift` (`AVAudioUnitEQ`) | Upgrade `EqualizerEngine.cs` (`NAudio` / `libmpv`) | Upgrade `EqualizerProcessor.kt` + `EqPresetStore.kt` |
| **Loudness Normalization (`loudnessDb` / ReplayGain)** | Apply InnerTube `loudnessDb` or ReplayGain tag smoothly before output. | `NativeAudioPlayer.swift` | Extend `LoudnessAndDropHelpers.cs` + `MpvAudioEngine.cs` | `MooziacPlayerCoordinator.kt` (`AudioProcessor`) |
| **Skip Silence** | Real-time RMS silence skip with short fade (toggle in Hub `audio`). | `NativeAudioPlayer.swift` | `MpvAudioEngine.cs` (`silenceremove`) | Media3 `SilenceSkippingAudioProcessor` |
| **Real-Time Tempo & Pitch Control** | Independent speed/pitch native DSP controls inside Hub `audio`. | `AVAudioUnitTimePitch` | `MpvAudioEngine.cs` (`scaletempo2`) | `PlaybackParameters` / `SonicAudioProcessor` |
| **Bit-Perfect / Exclusive Output & DSD/AIFF** | Direct hardware bypass where supported + stream header inspector (real bit depth / sample rate). | CoreAudio Hog Mode (`NativeAudioPlayer.swift`) | WASAPI Exclusive (`NativeAudioPlayer.cs` / `MpvAudioEngine.cs`) | Android 14+ USB DAC `AudioMixerAttributes` |
| **Smart Shuffle (Unplayed Priority)** | Track played indices per queue session so shuffle plays every song once before repeating. | `PlaylistManager.swift` | `PlaylistOrderPlanner.cs` | `MooziacPlayerCoordinator.kt` |
| **Clarity Presets, Live Spectrum & Haptics** | Vocal/instrument clarity EQ curve + FFT spectrum feed + optional bass-band haptics on Android. | `EqualizerEngine.swift` + `Accelerate` | `EqualizerEngine.cs` + `NAudio` FFT | `EqualizerProcessor.kt` + `Vibrator` |

---

## Phase 4 — Discovery, Content Pages, Library & Social (Inside Hub / Android Tabs)

| Feature | Where It Lives (Never Mini-Player) | macOS | Windows | Android |
| --- | --- | --- | --- | --- |
| **Moods, Genres & New Releases** | Hub Home/Explore tab & Android Home/Browse. | `LiquidGlassDockWindowController.swift` (`Tab.explore`) | `MooziacHubWindow.cs` (`HubTab.Home`) | `BrowseScreen.kt` + `HomeSpaces.kt` |
| **Dedicated Podcasts Browse & Resume** | Hub tab + Android `SearchResults.kt` (`EgWKAQJYAWoKEAkQBRAKEAMQBA==`). | `YTMClient.swift` + Hub | `YtmClient.cs` + Hub | `SearchResults.kt` + `SearchScreen.kt` |
| **Blended Home Feed (`local_taste`)** | Combine local history/likes with YTM picks; reorder/hide shelves via Hub `appearance` / `library`. | `HistoryManager.swift` + Hub | `HistoryManager.cs` + Hub | `HomeSpaces.kt` + `SpacesSettings.kt` |
| **Dedicated Queue / Collections / Stats Views** | Inside Hub sidebar views (NOT bolted onto mini-player). Extend `Flashback` with ongoing stats. | Hub sidebar + `FlashbackApp.swift` | `MooziacHubWindow.cs` sidebar | `LibraryScreen.kt` + `HistoryScreen.kt` + `Flashback` |
| **Apple Music Public Playlist Import** | Direct HTTP/JSON fetch + InnerTube match (exact same pattern as existing `SpotifyPlaylistImporter`). | Add `AppleMusicPlaylistImporter.swift` | Add `AppleMusicPlaylistImporter.cs` | `core/applemusic/` + `LibraryScreen.kt` |
| **In-Room Jam Chat** | Extend existing `mooziac-jam-worker` WebSocket room protocol with lightweight chat messages. | `ListenTogetherManager.swift` + Hub | `ListenTogetherManager.cs` + Hub | `MooziacJamClient.kt` + `JamScreen.kt` |
| **Song Recognition (Optional)** | Mic capture + fingerprint API inside Hub / Android Search bar. | Hub Search | Hub Search | `SearchScreen.kt` |
| **15+ UI Languages** | Native string catalogs (`strings.xml`, `.strings`, `.resw`). | `Resources/` | `Mooziac/` resources | `res/values-*/strings.xml` |

---

## Phase 5 — Settings Parity inside Hub / Liquid Glass Settings ONLY

> **Desktop Rule:** Every row below goes into `LiquidGlassDockWindowController.swift` (`buildSettingsHub()`) on macOS and `MooziacHubWindow.cs` (`SettingEntry` list) on Windows — **never** into `SettingsPanel.swift` / `SettingsPanel.cs` or the 3-dots menu.

| Feature | Exact Hub Category | macOS Target | Windows Target | Android Target |
| --- | --- | --- | --- | --- |
| **Settings Search Bar** | Top of Settings Hub | `buildSettingsHub()` (search filter over rows) | Already has `SettingEntry.Keywords` — wire live filter bar | `SettingsScreen.kt` search bar |
| **Full Backup / Restore (JSON + Token Safety)** | `library` | `NSSavePanel`/`NSOpenPanel` in `LocalDatabaseManager.swift` | `FileSavePicker`/`FileOpenPicker` in `SettingsService.cs` | SAF picker in `SettingsScreen.kt` |
| **Unified Cache Budget (up to 4 GB)** | `library` | `StreamAudioCache.swift` + `AppArtworkHelper.swift` | `StreamAudioCache.cs` + `AppArtworkHelper.cs` | `StreamCache.kt` + `SettingsScreen.kt` |
| **Download Filename Templates & Folder Persist** | `library` | `DownloadManager.swift` | `DownloadManager.cs` | `DownloadService.kt` + `SettingsScreen.kt` |
| **Excluded Songs / Artists List** | `library` / `privacy` | `LocalDatabaseManager.swift` | `SettingsService.cs` | `MooziacDatabase.kt` + `SettingsScreen.kt` |
| **Granular Lyrics Controls (Offset, Size, Provider, Romanize)** | `lyrics` | `LyricsManager.swift` | `LyricsManager.cs` | `SettingsScreen.kt` lyrics section |
| **Audio Quality Tiers, AutoEQ, Skip Silence, Crossfade** | `audio` | `EqualizerEngine.swift` + `NativeAudioPlayer.swift` | `EqualizerEngine.cs` + `AutoMixEngine.cs` | `SettingsScreen.kt` audio section |
| **Unified Scrobblers (+ Rate Guard) & YT Profile Chooser** | `account` | `ScrobbleManager` + `AccountSessionManager.swift` | `ScrobbleManager.cs` + `AccountSessionManager.cs` | `ScrobbleManager.kt` + `AccountSync.kt` |
| **Custom Accent Picker & Declarative JSON Skins** | `appearance` | `NSColorPanel` + JSON token loader | `ColorPicker` + JSON token loader | Phase 7 below |

---

## Phase 6 — OS Surfaces, Companions & Quality

| Area | Details |
| --- | --- |
| **Android Auto** | `MediaLibraryService` browse tree reusing `MooziacPlaybackService.kt` (no WebView). |
| **OEM Live Lyrics** | Optional ColorOS / status-bar live lyric broadcast on Android. |
| **Windows Taskbar Thumbnail Controls** | `ITaskbarList3` prev/play/next buttons alongside existing `SystemMediaTransportController.cs`. |
| **Performance Hygiene** | Pause hidden animations & background library polling when Hub/Now Playing isn't visible; pre-warm `NowPlayingSheet.kt` before expand animation. |
| **Automated Test Suite** | Expand XCTest (`Tests/MooziacTests`), xUnit (`Tests/WinMooziacTests`), and JUnit (`Sources/RoidMooziac/app/src/test`) for search fallback, dedup, mid-song retry, backup round-trip, and crossfade math. |
| **Optional Later** | Wear OS companion, Android TV app, Spotify PKCE account sync (system browser callback only). |

---

## Phase 7 — Android Theme & Visual Customization Parity (`Sources/RoidMooziac`)

> Keeps Mooziac Android's existing strengths (7 handcrafted Now Playing themes, 7 progress bar styles, 5 button animations, 5 lyrics styles) while closing LastWave-Native's theming gaps.

| Theme Feature | How It Works (100% Native Compose) | Target Files |
| --- | --- | --- |
| **`SYSTEM` / `LIGHT` / `DARK` + Independent `AMOLED` Toggle** | Separate brightness mode from pitch-black OLED override (instead of merging into 3 combined modes). | `MooziacPreferences.kt`, `MooziacTheme.kt`, `AppThemePicker.kt` |
| **Material You (`DYNAMIC`) + `MONOCHROME` + `MANUAL` Accent Engine** | Android 12+ wallpaper dynamic colors, monochrome palette, 7 curated presets, custom hex picker, and saved accent swatches. | `MooziacTheme.kt`, `AppThemePicker.kt` |
| **Expanded Fonts + Custom Local `.ttf`/`.otf` Import** | Add `System Default` + more downloadable fonts plus SAF picker for importing a local `.ttf`/`.otf` file. | `AppFontStore.kt`, `AppFontPicker.kt`, `MooziacPreferences.kt` |
| **Liquid Glass Controls & Nav Variants** | Optional refractive glass toggle, bottom nav variants (standard tabs / compact MD3 dock / glass tabs), and hide-tabs option with content scrolling under glass headers. | `MooziacTheme.kt`, nav shell chrome |
| **Declarative JSON Skin / Palette Import-Export** | Load user-shared `.json` color/corner/surface palettes natively without any JS/WebView plugin runtime. | `MooziacTheme.kt`, `SettingsScreen.kt` |
| **Monochrome-Cover Color Tuning** | Better fallback accent extraction for black-and-white/desaturated album covers. | `NowPlayingThemeVisuals.kt` |

---

## Recommended Implementation Order
1. **Phase 1 Quick Wins** (`visitorData` retry + `WEB` fallback + official/language dedup + mid-song URL refresh).
2. **Phase 3 Quick Wins** (`AutoMixEngine.cs` parity on macOS/Android + `loudnessDb` leveling + Skip Silence + Smart Shuffle).
3. **Phase 2 Quick Wins** (Frame-locked word-sync lyrics clock + inactive-line blur + instrumental break dots + offline romanization + iTunes HD artwork).
4. **Phase 5 Quick Wins (Hub / Liquid Glass Settings ONLY)** (Settings search bar wiring + JSON Backup/Restore + 4 GB unified cache budget + Excluded Songs).
5. **Phase 7 (Android Themes)** (`SYSTEM`/`LIGHT`/`DARK` + `AMOLED`, Material You/Monochrome/custom hex accents, `System Default` + local `.ttf`/`.otf` import).
6. **Phase 4 & 6** (Moods/Genres, New Releases, Podcasts, Windows Taskbar thumbnail controls, Android Auto, Jam chat, Apple Music import, expanded test suite).
