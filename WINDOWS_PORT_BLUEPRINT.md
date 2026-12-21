# Mooziac Windows Port Blueprint (`WINDOWS_PORT_BLUEPRINT.md`)

**Target Stack (Locked)**:
- C# (.NET 8/9) + WinUI 3 (`Microsoft.WindowsAppSDK`), **UNPACKAGED** (`<WindowsPackageType>None</WindowsPackageType>`), standalone `.exe`
- `WinUIEx` (borderless floating window, Desktop Acrylic, always-on-top mini-player) + `H.NotifyIcon.WinUI` (tray icon + flyout)
- `Microsoft.Web.WebView2` with persistent `UserDataFolder` + injected JS (`AddScriptToExecuteOnDocumentCreatedAsync`)
- Local audio: `NAudio` or `Windows.Media.Playback.MediaPlayer` (`FLAC`, `MP3`, `WAV`, `AAC`, `M4A`, `ALAC`, `OGG`, `OPUS`) + `SystemMediaTransportControls` (`SMTC`)
- `Microsoft.Data.Sqlite` (exact schema parity) + JSON settings (`%LOCALAPPDATA%\Mooziac\settings.json`)

---

## Audit Documents Index

- [audit/00_file_inventory.txt](file:///Users/harshshirke/local/projects/mooziac-main/audit/00_file_inventory.txt) — Complete repository file inventory (`1,132` files total).
- [audit/01_file_audit.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/01_file_audit.md) — File-by-file audit of all `1,132` files, third-party dependency mapping, and target Windows file paths.
- [audit/02_ui_design_spec.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/02_ui_design_spec.md) — Exact window sizes, Acrylic/Mica materials, 12×12 album-art color extraction, typography, SF Symbols -> Segoe Fluent Icons, animations, shortcuts, and custom controls.
- [audit/03_data_state_integrations.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/03_data_state_integrations.md) — Verbatim SQLite DDLs, all `UserDefaults` -> JSON keys, playback state machine, `WKWebView`-to-`WebView2` bridge, and all external APIs.
- [audit/04_js_inventory.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/04_js_inventory.md) — Byte-for-byte verbatim extraction of all `127` embedded JS snippets and `trackpad.html`.
- [audit/05_assets_and_config.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/05_assets_and_config.md) — Build scripts, entitlements, `Info.plist`, CI, bundled `Resources/`, `uBlockOriginLite` (`930` files), and runtime helpers (`yt-dlp`, `ffmpeg`, `libmpv`).
- [audit/06_logic_spec.md](file:///Users/harshshirke/local/projects/mooziac-main/audit/06_logic_spec.md) — Step-by-step runtime logic, formulas, timers, thresholds, edge cases, and pseudocode for every subsystem.

---

## Section D: Windows-Specific Lifecycle & Plumbing

### D.1 Single Instance & Deep-Link Activation (`mooziac://`)
- **macOS Behavior**: LaunchServices enforces single instance; `AppDelegate.applicationShouldHandleReopen` restores `MainVideoWindowController` in `.youtube` mode (`AppDelegate.swift:182-187`), and `application(_:open:)` handles `mooziac://jam/<code>` (`AppDelegate.swift:189-215`).
- **Windows Equivalent**:
  - Use `Microsoft.Windows.AppLifecycle.AppInstance.FindOrRegisterForKey("MooziacMain")` at the very start of `Program.Main` (with `<DefineConstants>DISABLE_XAML_GENERATED_MAIN</DefineConstants>`).
  - If `!instance.IsCurrent`, call `await instance.RedirectActivationToAsync(AppInstance.GetCurrent().GetActivatedEventArgs())` and `Environment.Exit(0)`.
  - On `AppInstance.Activated` in the primary instance: focus/restore the tray flyout or `YouTubeMainWindow`, and if `ExtendedActivationKind.Protocol` (`mooziac://jam/<code>`), show the `ContentDialog` confirmation and call `ListenTogetherManager.JoinRoom`.
  - Register `mooziac://` in `HKCU\Software\Classes\mooziac` (`URL Protocol = ""`, `shell\open\command = "\"<exe>\" \"%1\""`).

### D.2 Background / Tray Persistence, Sleep & Shutdown
- **Close / Hide**: Closing the YouTube Video window hides/returns to Music tray mode without exiting (`applicationShouldTerminateAfterLastWindowClosed` = `false`). Clicking outside the tray flyout closes it (`0.10s` fade) **only** when `!isDraggedFromDock && !isPinnedOnTop && modalDialog == null`.
- **Quit**: Selecting `Quit Mooziac` from the tray context menu fades the tray icon (`0.22s`), disposes `TaskbarIcon`, closes SQLite connections cleanly (`WAL` checkpoint), and calls `Application.Current.Exit()`.
- **Wake / Lock**: Subscribe to `Microsoft.Win32.SystemEvents.PowerModeChanged` (`Suspend`/`Resume`) and `SystemEvents.SessionSwitch` (`SessionLock`/`SessionUnlock`). On `Suspend`/`SessionLock`, save `lastTime` and pause playback; on `Resume`/`SessionUnlock`, record `lastWakeUnlockTimestamp` and suppress spurious SMTC/media-key play commands for `4.0s` when `preventAutoplayOnWake == true`.
- **Sleep Prevention**: Call Win32 `SetThreadExecutionState(EXECUTION_STATE.ES_CONTINUOUS | EXECUTION_STATE.ES_SYSTEM_REQUIRED)` while playing, and release (`ES_CONTINUOUS`) `2.0s` after pause/stop (`BackgroundMediaController`).

### D.3 Required Windows Plumbing (Exact APIs)
| Subsystem | Exact Windows API / Package |
| :--- | :--- |
| **Global Hotkeys** | Win32 `RegisterHotKey` / `UnregisterHotKey` (`user32.dll`) on a hidden message-only `HWND` (`HWND_MESSAGE`) or subclassed `WindowEx` `WndProc` handling `WM_HOTKEY` (`0x0312`) for `Ctrl+Alt+Space/Left/Right/L` and `Win+Shift+Space/Left/Right/L`. |
| **SMTC / Media Keys (Unpackaged)** | `Windows.Media.SystemMediaTransportControls` obtained via COM `ISystemMediaTransportControlsInterop.GetForWindow(hwnd)` (P/Invoke `WinRT.CastExtensions` on `SystemMediaTransportControls.As<ISystemMediaTransportControlsInterop>()`). **Do not** use `BackgroundMediaPlayer.Current` (throws in unpackaged apps). |
| **WebView2 Runtime Detection** | Call `CoreWebView2Environment.GetAvailableBrowserVersionString()` on startup; if `WebView2RuntimeNotFoundException` is thrown, prompt user and launch `MicrosoftEdgeWebview2Setup.exe` (Evergreen Bootstrapper). |
| **High-DPI** | `app.manifest` with `<dpiAwareness>PerMonitorV2</dpiAwareness>`; scale all pixel coordinates by `window.Content.XamlRoot.RasterizationScale` and snap `SetWindowPos` origins. |
| **Multi-Monitor** | `Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(appWindow.Id, DisplayAreaFallback.Nearest)` + `DisplayArea.WorkArea` clamping (`margin: 8` / `12` DIPs). |
| **Taskbar Behavior** | `appWindow.IsShownInSwitchers = false` in Music tray mode (`LSUIElement = true` parity); `true` when `YouTubeMainWindow` is open. |
| **Startup on Login** | `Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true)` setting `"Mooziac"` = `"\"<exe>\" --tray"`. |
| **Notifications** | `Microsoft.Windows.AppNotifications.AppNotificationManager.Default` (requires `RegisterActivator()` for unpackaged apps). |
| **Audio Route Monitor** | `NAudio.CoreAudioApi.MMDeviceEnumerator.RegisterEndpointNotificationCallback(IMMNotificationClient)` listening to `OnDefaultDeviceChanged` to auto-pause on headphone disconnect. |

---

## Section E: Known Issues & Fixes to Apply in Windows Port

1. **Download Queue Deadlock After Timeout/Cancel (FIXED in `DownloadManager.swift:909-910`)**: Ensure `finishTask` has an idempotency guard (`if task.isFinished return`) so timeout/cancellation and worker unwinding never double-finalize or leave `activeTask != nil`.
2. **Player Stuck Offline After Reconnect (FIXED in `NetworkMonitor.swift` + `NowPlayingManager.swift:176-198`)**: Subscribe to `NetworkAvailabilityChanged` and restore `engineMode = .online` + hide `OfflineOverlayView` when `isReachable` transitions `false -> true` and `NativeAudioPlayer` is not actively playing.
3. **Duplicate Downloads (FIXED in `DownloadManager.swift:292-377`)**: Always check `LocalLibraryManager.allTracks` by `ytVideoId` AND normalized `(cleanTitle|cleanArtist)` signature, plus active/queued tasks, before enqueuing.
4. **Spotify Search Hard-Navigate Fix**: Spotify search / Spotify DOM selectors are **NOT PRESENT IN CODE** (`URLFilter.swift:15` only blocks `spotify.com/` URLs pasted into search; `MainViewController.swift:742` is an empty stub). If Spotify web integration is ever added later, flag any Spotify DOM selectors as **UNVERIFIED against a live page**.
5. **`mooziacPlayer` vs `youtubeBridge` Channel Mismatch (`YouTubeUIScript.swift:277`)**: `YouTubeUIScript` posts `minimizeToMiniplayer` to `window.webkit.messageHandlers.mooziacPlayer`, while `YouTubePlayerBridge` registers `youtubeBridge`. In the Windows WebView2 `window.webkit` shim, forward both `youtubeBridge` and `mooziacPlayer` to `YouTubePlayerBridge`.
6. **Debug Artifacts to Omit**: Omit `YTMClient.dumpDebugPage` (`/tmp/ytm_<browseId>.json`, `YTMClient.swift:851-853`) and unused `commitTimer` fields in `HistoryManager.swift:10-13`.

---

## Section F: Sequential Build Roadmap (6 Compilable Phases)

### Phase 1: Unpackaged WinUI 3 Shell, Borderless Acrylic Window, Dragging & Tray Icon
- **NuGet Packages**:
  - `Microsoft.WindowsAppSDK` (`1.6.250205002` or latest 1.6.x)
  - `Microsoft.Windows.SDK.BuildTools` (`10.0.26100.1742`)
  - `WinUIEx` (`2.5.1`)
  - `H.NotifyIcon.WinUI` (`2.2.0`)
- **C#/XAML Files to Create**:
  - `Mooziac.csproj` (`<WindowsPackageType>None</WindowsPackageType>`), `app.manifest` (`PerMonitorV2`)
  - `Program.cs` (Single-instance `AppInstance` + protocol activation)
  - `App.xaml`, `App.xaml.cs`
  - `Views/Tray/TrayFlyoutWindow.xaml`, `Views/Tray/TrayFlyoutWindow.xaml.cs`
  - `Views/Tray/TrayContextMenu.xaml`, `Views/Tray/TrayContextMenu.xaml.cs`
  - `Services/Windowing/TrayIconManager.cs`, `Services/Windowing/DisplayManager.cs`
  - `Services/System/LaunchAtLoginManager.cs`
- **Swift Source Files to Read**: `AppDelegate.swift`, `StatusItemManager.swift`, `StatusItemPanel.swift`, `ContextMenu.swift`, `DisplayManager.swift`, `LaunchAtLoginManager.swift`.
- **Features Covered**: Unpackaged `.exe`, single instance, tray icon + right-click menu, borderless `360×120` Acrylic popover, drag-to-detach (`>20px`), clamp to monitor, auto-hide on focus loss, quit fade (`0.22s`), launch at login.
- **Logic Spec Sections**: §9 (Window Logic), §10 (Startup/Shutdown).
- **Verification**:
  1. Run `dotnet build -c Debug -p:Platform=x64`.
  2. Launch `Mooziac.exe`: tray icon appears with no taskbar button; left-click opens `360×120` Acrylic window below tray icon.
  3. Drag window `>20px` away and click desktop: stays open; click Dock/Reset: returns under tray; right-click tray -> Quit: exits cleanly.
- **Exit Criteria**: *Do not start Phase 2 until single-instance activation, tray flyout positioning, drag-detach, and clean quit are verified.*

### Phase 2: SQLite, Models & JSON Settings Persistence
- **NuGet Packages**:
  - `Microsoft.Data.Sqlite` (`9.0.2`)
- **C#/XAML Files to Create**:
  - `Models/*.cs` (all 11 Music models + 3 YouTube models + `NativeYTModels.cs` + `ManagedExtension.cs`)
  - `Services/Settings/SettingsService.cs` (`%LOCALAPPDATA%\Mooziac\settings.json` mirroring all `UserDefaults` keys)
  - `Data/LocalDatabaseManager.cs` (`library.sqlite3` v9 schema)
  - `Data/YouTubeDatabaseManager.cs` (`mooziactube.sqlite3` schema + `"Favorites"` seed)
  - `Services/Download/DownloadQueuePersistence.cs` (`pending_downloads.json`)
  - `Services/Library/PlaylistFileCodec.cs`, `Services/Library/LocalLibraryManager.cs`, `Services/Library/HistoryManager.cs`, `Services/Library/PlaylistManager.cs`
- **Swift Source Files to Read**: `Models/*.swift`, `LocalDatabaseManager.swift`, `YouTubeDatabaseManager.swift`, `DownloadQueuePersistence.swift`, `PlaylistFileCodec.swift`, `LocalLibraryManager.swift`, `HistoryManager.swift`, `PlaylistManager.swift`.
- **Features Covered**: Exact SQLite schemas/indexes, JSON settings persistence, local audio folder scanning, M3U8/JSON playlist codec, smart playlists, history.
- **Logic Spec Sections**: §5 (Library, Scanning, Playlists).
- **Verification**:
  1. Run `dotnet test` (port unit tests for `PlaylistFileCodecTests`, `DownloadQueuePersistenceTests`, `PlaylistOrderPlannerTests`).
  2. Launch app: verify `%LOCALAPPDATA%\Mooziac\library.sqlite3`, `mooziactube.sqlite3`, and `settings.json` are created with exact tables/indexes.
- **Exit Criteria**: *Do not start Phase 3 until all Phase 2 SQLite/JSON unit tests pass.*

### Phase 3: WebView2 YouTube Music Bridge, Session Persistence & JS Injection
- **NuGet Packages**:
  - `Microsoft.Web.WebView2` (`1.0.3065.39`)
- **C#/XAML Files to Create**:
  - `Controls/Web/YTMWebView.xaml`, `Controls/Web/YTMWebView.xaml.cs`
  - `Services/Web/DOMHealthMonitor.cs`, `Services/Web/URLFilter.cs`
  - `Services/Playback/ObserverBridge.cs`, `Services/Playback/PlayerControls.cs`, `Services/Playback/QueueBridge.cs`, `Services/Playback/QueueNodes.cs`
  - `Services/Network/YTMClient.cs`, `Services/Network/NetworkMonitor.cs`
  - `Services/Account/AccountSessionManager.cs`, `Services/Library/LikedSongsManager.cs`, `Services/Library/PlaylistSyncManager.cs`
- **Swift Source Files to Read**: `YTMWebView.swift`, `ObserverBridge.swift`, `PlayerControls.swift`, `Queue.swift`, `QueueNodes.swift`, `DOMHealthMonitor.swift`, `URLFilter.swift`, `YTMClient.swift`, `NetworkMonitor.swift`, `AccountSessionManager.swift`, `LikedSongsManager.swift`, `PlaylistSyncManager.swift`.
- **Features Covered**: WebView2 Runtime check, persistent `WebView2Data` login session, `window.webkit` -> `chrome.webview.postMessage` shim, all `atDocumentStart`/`atDocumentEnd` scripts from `audit/04_js_inventory.md`, ad muting/skipping, YTM InnerTube search & two-way playlist sync, crash recovery.
- **Logic Spec Sections**: §1 (Queue), §2 (Playback), §3 (Online/Offline), §6 (Search), §7 (Ad Muting).
- **Verification**:
  1. Launch app, open Web Browser mode (`360×650`), sign into Google/YTM, close and relaunch: session persists.
  2. Play a track, verify `ObserverBridge` receives `nowPlayingHandler` JSON every `1s`, Next/Prev/Seek/Like work, and ads are muted/skipped.
- **Exit Criteria**: *Do not start Phase 4 until YTM playback, session persistence, and JS bridge round-trips work reliably.*

### Phase 4: Local Audio Engine, SMTC Media Keys, Hotkeys & Unified Queue Manager
- **NuGet Packages**:
  - `NAudio` (`2.2.1`)
  - `TagLibSharp` (`2.3.0`)
- **C#/XAML Files to Create**:
  - `Services/Audio/NativeAudioPlayer.cs`, `Services/Audio/AppVolumeManager.cs`, `Services/Audio/VolumeController.cs`, `Services/Audio/AudioRouteMonitor.cs`, `Services/Audio/AudioDropValidator.cs`, `Services/Audio/ClickSound.cs`
  - `Services/Playback/NowPlayingManager.cs`, `Services/Power/BackgroundMediaController.cs`
  - `Services/Input/GlobalHotKeyManager.cs`, `Services/Input/KeyboardCommandHandler.cs`, `Services/Input/GestureMappingManager.cs`, `Services/Input/EdgeWheelController.cs`
  - `Services/Download/DependencyManager.cs`, `Services/Download/DownloadManager.cs`
- **Swift Source Files to Read**: `NativeAudioPlayer.swift`, `AppVolumeManager.swift`, `EdgeVolumeEngine.swift`, `AudioRouteMonitor.swift`, `AudioDropValidator.swift`, `NowPlayingManager.swift`, `GlobalHotKeyManager.swift`, `KeyboardCommandHandler.swift`, `GestureMappingManager.swift`, `BackgroundMediaController.swift`, `DownloadManager.swift`, `DependencyManager.swift`.
- **Features Covered**: Offline playback (FLAC/MP3/WAV/AAC/M4A), -14 LUFS normalization + 250ms cosine ramp, SMTC (`ISystemMediaTransportControlsInterop`), `RegisterHotKey`, mouse-wheel-on-hover volume, drag-drop ephemeral playback, serial `DownloadManager` (`yt-dlp.exe` + `ffmpeg.exe`).
- **Logic Spec Sections**: §1–§4, §11.
- **Verification**:
  1. Drop a `.flac` or `.mp3` onto the player: plays immediately while pausing WebView2; press Windows hardware media keys (`Play/Pause`, `Next`, `Prev`) and `Ctrl+Alt+Space`: SMTC & hotkeys respond.
  2. Disconnect internet: switches seamlessly to offline; reconnect: restores `.online`.
- **Exit Criteria**: *Do not start Phase 5 until dual-engine switching, SMTC, global hotkeys, and downloads pass verification.*

### Phase 5: Pixel-Exact XAML UI, Mini-Player & Composition Animations
- **NuGet Packages**:
  - `Microsoft.Graphics.Win2D` (`1.3.1`)
- **C#/XAML Files to Create**:
  - `Views/MainPage.xaml(.cs)`
  - `Views/Player/DynamicIslandPlayerView.xaml(.cs)`, `Views/Player/ArtworkTheme.cs`, `Views/Player/SearchResultsPanel.xaml(.cs)`, `Views/Player/SettingsPanel.xaml(.cs)`, `Views/Player/HeroLyricsView.xaml(.cs)`, `Views/Player/UpNextAndJamPanel.xaml(.cs)`
  - `Views/Libraries/OfflineLibraryView.xaml(.cs)`, `Views/Libraries/OfflineOverlayView.xaml(.cs)`, `Views/Libraries/PlaylistLibraryView.xaml(.cs)`
  - `Controls/WaveformProgressView.xaml(.cs)`, `Controls/CircularProgressDownloadButton.xaml(.cs)`, `Controls/LiquidSegmentedControl.xaml(.cs)`, `Controls/NativeCapsuleToggle.xaml(.cs)`, `Controls/SwipeToDeleteContainer.xaml(.cs)`, `Controls/GlassSearchField.xaml(.cs)`, `Controls/ReactiveIconButton.cs`
  - `Views/Windows/LaunchAnimationWindow.xaml(.cs)`, `Views/Windows/RatingPromptWindow.xaml(.cs)`, `Views/Windows/GestureTutorialWindow.xaml(.cs)`
  - `Services/Media/AppArtworkHelper.cs`
- **Swift Source Files to Read**: `MainViewController.swift`, `DynamicIslandPlayerView/*.swift`, `Views/Components/*.swift`, `Views/Libraries/*.swift`, `LaunchAnimationController.swift`, `LaunchOverlayView.swift`, `RatingPromptWindowController.swift`, `AppArtworkHelper.swift`.
- **Features Covered**: All 4 `PlayerDesign`s, 12×12 album-art color extraction, 4 `ProgressStyle`s, Hero Stage (`176`/`304`), 3D lyrics stage (`±14°`), swipe-to-delete rows, circular download ring, launch animation, rating prompt.
- **Logic Spec Sections**: §8 (Theme/Color), §9 (Window Logic).
- **Verification**:
  1. Switch through Adaptive, Dark, Glass Light, Liquid Fluid themes and all 4 waveform styles; verify dominant color extraction updates within `0.5s`.
  2. Click artwork -> Hero Stage expands (`360×176`/`304`) and controls auto-hide after `10s` idle.
- **Exit Criteria**: *Do not start Phase 6 until all player modes, themes, drawers, and Composition animations match `audit/02_ui_design_spec.md`.*

### Phase 6: Lyrics, SponsorBlock, Discord RPC, Scrobbling, Listen Along, YouTube Mode & Trimmer
- **NuGet Packages**:
  - `System.Security.Cryptography.ProtectedData` (`9.0.2`)
- **C#/XAML Files to Create**:
  - `Services/Lyrics/LyricsManager.cs`, `Services/Lyrics/SyncedLyricsParser.cs`, `Views/Windows/FloatingLyricsBarWindow.xaml(.cs)`
  - `Services/Integrations/DiscordRPCManager.cs`, `Services/Integrations/ListenTogetherManager.cs`
  - `Services/Scrobbling/ScrobbleManager.cs`, `Services/Scrobbling/ScrobbleServices.cs`, `Services/Scrobbling/ScrobbleSupport.cs`, `Views/Dialogs/ScrobbleConnectDialog.xaml.cs`
  - `Services/Trimmer/SmartTrimAnalyzer.cs`, `Services/Trimmer/SmartMediaExporter.cs`, `Services/Trimmer/SmartTrimmerCoordinator.cs`, `Views/Player/TrimmerStageSubView.xaml(.cs)`
  - `Services/System/UpdateManager.cs`, `Services/System/RatingPromptManager.cs`, `Services/System/TrackNotificationManager.cs`, `Services/Playback/UpNextAlertManager.cs`
  - `Views/YouTube/YouTubeMainWindow.xaml(.cs)`, `ShortsWindow.xaml(.cs)`, `FloatingHudWindow.xaml(.cs)`, `YouTubeDownloadDialog.xaml(.cs)`, `VideoTrimmerOverlay.xaml(.cs)`, `NativeShellView.xaml(.cs)`, `NativeBrowseView.xaml(.cs)`, `NativeLocalPlayerView.xaml(.cs)`
  - `Services/YouTube/*.cs` (`VideoPlayerCoordinator`, `InnerTubeClient`, `HoverPreviewManager`, `WebExtensionManager`, `YouTubeDownloadService`, `YouTubeAdBlocker`, `YouTubeSponsorBlock`, `YouTubeHighlightManager`, `YouTubePlayerBridge`, `YouTubeQualityManager`, `YouTubeGlassTheme`, `YouTubeUIScript`, `YouTubeSettings`)
- **Swift Source Files to Read**: `LyricsManager.swift`, `SyncedLyricsParser.swift`, `DiscordRPCManager.swift`, `ListenTogetherManager.swift`, `Scrobbling/*.swift`, `Trimmer/*.swift`, `UpdateManager.swift`, `RatingPromptManager.swift`, `TrackNotificationManager.swift`, `UpNextAlertManager.swift`, `YouTube/**/*.swift`.
- **Features Covered**: 5-tier synced lyrics + floating HUD, Discord named pipe RPC, Last.fm/ListenBrainz scrobbling, Listen Together Jam rooms, Smart Audio/Video Trimmer, full YouTube Video Mode + Native Browse + Shorts + `360×202.5` miniplayer + SponsorBlock + uBlockOriginLite.
- **Logic Spec Sections**: §6, §7, §11, §12.
- **Verification**:
  1. Play a song -> synced lyrics appear in Hero Stage & floating bar; Discord displays "Listening to ..."; scrobble triggers at `min(dur/2, 240s)`.
  2. Create/join a Listen Together room via `mooziac://jam/<code>`; open YouTube mode -> SponsorBlock skips sponsor segments; trim a clip -> exports `.m4a`/`.mp4`.
- **Exit Criteria**: *All `G` Parity Checklist items checked and full `dotnet test` suite passing.*

---

## Section G: Parity Checklist

| Feature | Swift Source | Logic Spec Section | Windows Phase | Status |
| :--- | :--- | :--- | :--- | :--- |
| Unpackaged Tray App & Single Instance | `AppDelegate.swift`, `StatusItemManager.swift` | §9, §10 | Phase 1 | [ ] |
| Borderless Acrylic Popover & Drag Detach | `StatusItemPanel.swift`, `StatusItemManager.swift` | §9 | Phase 1 | [ ] |
| Launch at Login & Quit Fade | `LaunchAtLoginManager.swift`, `StatusItemManager.swift` | §10 | Phase 1 | [ ] |
| SQLite Music & YouTube Databases | `LocalDatabaseManager.swift`, `YouTubeDatabaseManager.swift` | §5 | Phase 2 | [ ] |
| JSON Settings Mirroring UserDefaults | `PlayerDesign.swift`, `ProgressStyle.swift`, `YouTubeSettings.swift`, `StatusItemManager.swift`, `NowPlayingManager.swift`, `AppVolumeManager.swift`, `EdgeVolumeEngine.swift`, `GestureMappingManager.swift`, `GlobalHotKeyManager.swift`, `DiscordRPCManager.swift`, `ListenTogetherManager.swift`, `ScrobbleManager.swift`, `RatingPromptManager.swift`, `LocalLibraryManager.swift`, `YTMWebView.swift`, `ObserverBridge.swift` | §8, §10 | Phase 2 | [ ] |
| Local Library Scan & M3U8/JSON Codec | `LocalLibraryManager.swift`, `PlaylistFileCodec.swift` | §5 | Phase 2 | [ ] |
| WebView2 YTM Session & JS Bridge | `YTMWebView.swift`, `ObserverBridge.swift` | §2, §3 | Phase 3 | [ ] |
| Ad Muting, Skipper & JSON Ad Pruning | `YTMWebView.swift`, `ObserverBridge.swift` | §7 | Phase 3 | [ ] |
| YTM Search & Two-Way Playlist Sync | `YTMClient.swift`, `PlaylistSyncManager.swift` | §5, §6 | Phase 3 | [ ] |
| Local Audio Playback (FLAC/MP3/WAV/AAC/M4A) | `NativeAudioPlayer.swift` | §1, §2 | Phase 4 | [ ] |
| Unified Queue, Shuffle, Repeat & Up Next | `Queue.swift`, `PlaylistManager.swift` | §1 | Phase 4 | [ ] |
| -14 LUFS Loudness Leveling & Cosine Ramp | `AppVolumeManager.swift` | §2 | Phase 4 | [ ] |
| Ephemeral Drag-and-Drop Audio Playback | `AudioDropValidator.swift`, `NowPlayingManager.swift` | §2 | Phase 4 | [ ] |
| Online / Offline Auto-Switching | `NetworkMonitor.swift`, `NowPlayingManager.swift` | §3 | Phase 4 | [ ] |
| Global Hotkeys, SMTC Media Keys & Wheel Volume | `GlobalHotKeyManager.swift`, `EdgeVolumeEngine.swift` | §2 | Phase 4 | [ ] |
| Serial Downloads (`yt-dlp` + `ffmpeg`) | `DownloadManager.swift`, `DependencyManager.swift` | §4 | Phase 4 | [ ] |
| 4 Themes & 12×12 Album-Art Color Extraction | `ArtworkTheme.swift`, `DynamicIslandPlayerView/Core.swift` | §8 | Phase 5 | [ ] |
| 4 Waveform Progress Styles & Custom Controls | `WaveformProgressView.swift`, `Views/Components/*.swift` | §2 | Phase 5 | [ ] |
| Hero Stage & 3D Dynamic Lyrics | `SettingsPanel+VisualStage.swift` | §7, §9 | Phase 5 | [ ] |
| Library / Playlist / Offline Drawers & Swipe Delete | `PlaylistLibraryView.swift`, `SwipeToDeleteContainerView.swift` | §5 | Phase 5 | [ ] |
| 5-Tier Synced Lyrics & Floating Lyrics Bar | `LyricsManager.swift`, `CenteredMenuBarLyricsWindowController.swift` | §7 | Phase 6 | [ ] |
| Discord Rich Presence IPC | `DiscordRPCManager.swift` | §7 | Phase 6 | [ ] |
| Last.fm & ListenBrainz Scrobbling + Retry | `ScrobbleManager.swift`, `ScrobbleServices.swift` | §7 | Phase 6 | [ ] |
| Listen Together (Cloudflare Jam Rooms) | `ListenTogetherManager.swift` | §7 | Phase 6 | [ ] |
| Smart Audio & Video Trimmer | `SmartTrimmerCoordinator.swift`, `SmartMediaExporter.swift` | §7 | Phase 6 | [ ] |
| YouTube 4K Video Mode, Miniplayer & Shorts | `MainVideoWindowController.swift`, `ShortsWindowController.swift` | §9 | Phase 6 | [ ] |
| SponsorBlock, uBO Lite & Native Browse | `YouTubeSponsorBlock.swift`, `WebExtensionManager.swift`, `NativeBrowseView.swift` | §7 | Phase 6 | [ ] |
| Auto-Update Check & Rating Prompt | `UpdateManager.swift`, `RatingPromptManager.swift` | §12 | Phase 6 | [ ] |

---

## SELF-CHECK

- **Inventory Count (`audit/00_file_inventory.txt`)**: `1,132` files (`137` Swift sources + `17` Swift tests + `23` `Resources/` assets + `8` `assets/` screenshots + `17` root/CI/docs + `930` `Resources/Extensions/uBlockOriginLite/` files).
- **Audited Count (`audit/01_file_audit.md`)**: `1,132` files (`202` core files individually audited + `930` `uBlockOriginLite` files manifest/directory audited). **Match: 1,132 == 1,132**.
- **Files Not Read**: None. All `202` core files were read completely; `Resources/Terminal/xterm.js` (283,404 bytes) and `xterm-addon-fit.js` (1,503 bytes) were inspected for version/usage (unused in codebase); `Resources/Extensions/uBlockOriginLite/manifest.json` and top-level directory structure were inspected.
- **Open Questions**:
  1. **Last.fm API Keys**: `build_app.sh` injects `MOOZIAC_LASTFM_API_KEY` / `MOOZIAC_LASTFM_SECRET` from `.env`; if omitted, `ScrobbleServices` automatically routes through `https://mooziac.pages.dev/api/lastfm`. Confirm whether Windows builds will rely solely on the Cloudflare proxy.
  2. **`libmpv` Bundling on Windows**: `NativeLocalPlayerView` uses `libmpv` for local 4K AV1/VP9/MKV playback. Confirm whether the Windows release will bundle `libmpv-2.dll` or rely on `Windows.Media.Playback.MediaPlayer` + `ffmpeg` transcoding.
  3. **Spotify Search**: Not present in the macOS codebase (`NOT PRESENT IN CODE`). Confirm it remains out of scope for the 1:1 Windows port.
