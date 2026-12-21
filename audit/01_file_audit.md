# File-by-File Audit (`audit/01_file_audit.md`)

**Total Repository Files (`audit/00_file_inventory.txt`)**: `1,132` (`202` core repo files + `930` bundled `uBlockOriginLite` extension files).

---

## 1. Third-Party Swift Dependencies & External Runtime Equivalents

`Package.swift` declares `dependencies: []` (**0 third-party Swift packages**). Mooziac relies solely on Apple system frameworks and optional external binaries:

| macOS Framework / Binary | Usage in Mooziac | Windows (.NET 8/9 + WinUI 3) Equivalent |
| :--- | :--- | :--- |
| AppKit / CoreAnimation / SwiftUI | Windows, views, animations, tray popover | `Microsoft.WindowsAppSDK` (WinUI 3) + `WinUIEx` + `H.NotifyIcon.WinUI` + `Microsoft.Graphics.Canvas` (Win2D) |
| WebKit (`WKWebView`, `WKWebExtensionController`) | YouTube Music & YouTube Video, uBO Lite | `Microsoft.Web.WebView2` (`CoreWebView2` + `AddBrowserExtensionAsync`) |
| AVFoundation (`AVPlayer`, `AVAssetExportSession`, `AVPictureInPictureController`) | Offline audio, local video, trimming | `NAudio` or `Windows.Media.Playback.MediaPlayer` + `SystemMediaTransportControls` + `FFmpeg` |
| CoreAudio / MultitouchSupport (private) | Volume control, 1mm edge gestures | `NAudio.CoreAudioApi` (`MMDeviceEnumerator`) + Mouse-wheel-on-hover + `RegisterHotKey` |
| Carbon (`RegisterEventHotKey`) | Global shortcuts | Win32 `RegisterHotKey` / `UnregisterHotKey` (`P/Invoke` `user32.dll`) |
| MediaPlayer (`MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`) | macOS Now Playing & media keys | `Windows.Media.SystemMediaTransportControls` (`SMTC` via `ISystemMediaTransportControlsInterop`) |
| `sqlite3` (C library) | `library.sqlite3` & `mooziactube.sqlite3` | `Microsoft.Data.Sqlite` |
| Network (`NWPathMonitor`, `NWConnection`) | Reachability & Cloudflare edge SNI fallback | `NetworkChange.NetworkAvailabilityChanged` + `System.Net.Sockets` / `SslStream` |
| ServiceManagement (`SMAppService`) | Launch at login | `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` registry key |
| UserNotifications (`UNUserNotificationCenter`) | Track change notifications | `Microsoft.Windows.AppNotifications.AppNotificationManager` |
| `yt-dlp` / `ffmpeg` / `libmpv.2.dylib` | Downloads, audio/video export, 4K local playback | `yt-dlp.exe`, `ffmpeg.exe`, `libmpv-2.dll` (or `MediaPlayer`) |

---

## 2. Core Swift Sources (`Sources/Mooziac/` — 137 files)

### App/ & Audio/ & Input/ & Web/ (14 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/App/AppDelegate.swift` | `@main` app entry, CLI args, startup timers, URL scheme `mooziac://`, main menu | None | `App.xaml.cs` | Unpackaged WinUI 3 `App`, `AppInstance` single-instance + URI activation |
| `Sources/Mooziac/App/BackgroundMediaController.swift` | Prevents idle sleep (`IOPMAssertion`) during playback (`2s` release timer) | None | `Services/Power/BackgroundMediaController.cs` | Win32 `SetThreadExecutionState(ES_CONTINUOUS \| ES_SYSTEM_REQUIRED)` |
| `Sources/Mooziac/Audio/AppVolumeManager.swift` | Per-app vs system volume, -14 LUFS normalization, `250ms` cosine web ramp | Volume overlay trigger | `Services/Audio/AppVolumeManager.cs` | `ISimpleAudioVolume` / `NAudio` + `WebView2.ExecuteScriptAsync` |
| `Sources/Mooziac/Audio/AudioDropValidator.swift` | Validates dropped audio file URLs (11 extensions) | None | `Services/Audio/AudioDropValidator.cs` | WinUI `DragEventArgs.DataView.GetStorageItemsAsync()` |
| `Sources/Mooziac/Audio/AudioRouteMonitor.swift` | Pauses playback on default audio output change / lock / sleep | Toast notification | `Services/Audio/AudioRouteMonitor.cs` | `IMMNotificationClient.OnDefaultDeviceChanged` + `SystemEvents.SessionSwitch`/`PowerModeChanged` |
| `Sources/Mooziac/Audio/ClickSound.swift` | Plays system sound `1104` on launch | None | `Services/Audio/ClickSound.cs` | `Windows.Media.Playback.MediaPlayer` or `SystemSounds` |
| `Sources/Mooziac/Audio/EdgeVolumeEngine.swift` | `VolumeController` (CoreAudio 35 Hz throttle) + `EdgeVolumeEngine` (MultitouchSupport) | None | `Services/Audio/VolumeController.cs`, `Services/Input/EdgeWheelController.cs` | `MMDeviceEnumerator` (`AudioEndpointVolume`) + mouse-wheel-on-hover over right 12px edge |
| `Sources/Mooziac/Audio/NativeAudioPlayer.swift` | `AVPlayer` offline audio engine, queue, shuffle, repeat, ephemeral drop, `0.25s` observer | None | `Services/Audio/NativeAudioPlayer.cs` | `NAudio` (`AudioFileReader` + `WasapiOut`) or `Windows.Media.Playback.MediaPlayer` |
| `Sources/Mooziac/Input/GestureMappingManager.swift` | Persists/executes 16 `GestureAction`s for Music & YouTube modes | None | `Services/Input/GestureMappingManager.cs` | JSON settings + mouse-wheel/corner-click/hotkey dispatch |
| `Sources/Mooziac/Input/GlobalHotKeyManager.swift` | Carbon global hotkeys (`Ctrl+Opt` / `Cmd+Shift` + Space/Left/Right/L) | None | `Services/Input/GlobalHotKeyManager.cs` | Win32 `RegisterHotKey` (`Ctrl+Alt` / `Win+Shift` + `VK_*`) + `HwndSource` / subclassed `WndProc` |
| `Sources/Mooziac/Input/KeyboardCommandHandler.swift` | In-app Music shortcuts (Space, Left/Right 4/8/15/30s, Up/Down ±5%) | None | `Services/Input/KeyboardCommandHandler.cs` | `UIElement.PreviewKeyDown` when no `TextBox` / WebView input focused |
| `Sources/Mooziac/Web/DOMHealthMonitor.swift` | `5s` timer detecting stalled YTM DOM updates (`>10s`, 3 misses) | Warning toast | `Services/Web/DOMHealthMonitor.cs` | `DispatcherTimer` (5s) |
| `Sources/Mooziac/Web/URLFilter.swift` | `NSDataDetector` + domain check blocking URLs in search | None | `Services/Web/URLFilter.cs` | C# `Regex` + `Uri.TryCreate` |
| `Sources/Mooziac/Web/YTMWebView.swift` | Hosts `WKWebView` (`music.youtube.com`), 6 `WKUserScript`s, content blocker, crash recovery | `progressView` (3pt), `OfflineOverlayView` | `Controls/Web/YTMWebView.xaml.cs` | `WebView2` (`AddScriptToExecuteOnDocumentCreatedAsync`, `WebResourceRequested`, `ProcessFailed`) |

### Core/ (10 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/Core/DisplayManager.swift` | Multi-monitor lookup, notch detection, visible-bounds clamping | None | `Services/Windowing/DisplayManager.cs` | `Microsoft.UI.Windowing.DisplayArea` + `GetFromWindowId` |
| `Sources/Mooziac/Core/MainViewController.swift` | Hosts header, webview, `DynamicIslandPlayerView`, libraries, search autoplay | `360x120`..`360x650`, `380x420`, `cornerRadius=20` | `Views/MainPage.xaml(.cs)` | `Grid` switching visibility/size via `WindowEx.Resize` |
| `Sources/Mooziac/Core/NowPlayingManager/NowPlayingManager.swift` | Central playback coordinator, `.online`/`.offline` switching, wake/lock guards, `MPRemoteCommandCenter` | None | `Services/Playback/NowPlayingManager.cs` | `SystemMediaTransportControls` (`SMTC`) + `BackgroundMediaController` |
| `Sources/Mooziac/Core/NowPlayingManager/ObserverBridge.swift` | Injects `observerJS` (`.atDocumentEnd`), handles `nowPlayingHandler` messages, ad skip/mute | None | `Services/Playback/ObserverBridge.cs` | `CoreWebView2.WebMessageReceived` JSON dispatch |
| `Sources/Mooziac/Core/NowPlayingManager/PlayerControls.swift` | `MPNowPlayingInfoCenter` + play/pause/next/prev/seek/like/shuffle/repeat | None | `Services/Playback/PlayerControls.cs` | `SMTC.DisplayUpdater` + `ExecuteScriptAsync` |
| `Sources/Mooziac/Core/NowPlayingManager/Queue.swift` | Fetches/edits YTM Up Next queue & automix via JS | None | `Services/Playback/QueueBridge.cs` | `ExecuteScriptAsync` + `System.Text.Json` |
| `Sources/Mooziac/Core/NowPlayingManager/QueueNodes.swift` | `mooziacQueueNodes()` JS helper & `playQueueTarget` | None | `Services/Playback/QueueNodes.cs` | Embedded JS string |
| `Sources/Mooziac/Core/StatusItemManager/ContextMenu.swift` | Right-click menus for Music & YouTube modes, capsule toggle rows, import dialogs | `MenuCapsuleToggleRowView` `280x26`, `cornerRadius=4.5` | `Views/Tray/TrayContextMenu.xaml(.cs)` | `H.NotifyIcon.WinUI` `ContextFlyout` (`MenuFlyout` + custom `ToggleSwitch` items) |
| `Sources/Mooziac/Core/StatusItemManager/StatusItemManager.swift` | Tray icon, popover positioning, drag detach (`>20px`), scroll volume, mode switch | `0.12s`/`0.10s` fade, `0.42s` shake, `0.22s` quit | `Services/Windowing/TrayIconManager.cs` | `H.NotifyIcon.WinUI` `TaskbarIcon` + `WindowEx` |
| `Sources/Mooziac/Core/StatusItemManager/StatusItemPanel.swift` | Borderless transparent floating `NSPanel` (`360x120`) | Transparent, shadow, `.statusBar` level | `Views/Tray/TrayFlyoutWindow.xaml(.cs)` | `WinUIEx.WindowEx` (`IsTitleBarVisible=false`, `IsResizable=false`, `DesktopAcrylicBackdrop`) |

### Models/ (11 files) & Support/ (4 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/Models/GestureMappingModels.swift` | `GestureType` (4) & `GestureAction` (16) enums | None | `Models/GestureMappingModels.cs` | C# enums + `JsonStringEnumConverter` |
| `Sources/Mooziac/Models/LaunchAnimationTimeline.swift` | Intro animation timing struct | None | `Models/LaunchAnimationTimeline.cs` | C# `record` |
| `Sources/Mooziac/Models/LikedSongRecord.swift` | Liked song DB record | None | `Models/LikedSongRecord.cs` | C# `record` |
| `Sources/Mooziac/Models/ListenTogetherModels.swift` | Jam room models + `sanitizingVideoIDs()` | None | `Models/ListenTogetherModels.cs` | C# `record`s |
| `Sources/Mooziac/Models/LocalTrack.swift` | Local audio track model | None | `Models/LocalTrack.cs` | C# `class` |
| `Sources/Mooziac/Models/PlaybackEngineMode.swift` | `.online` / `.offline` enum | None | `Models/PlaybackEngineMode.cs` | C# `enum` |
| `Sources/Mooziac/Models/PlaybackState.swift` | Active playback state + `getAccurateTime()` | None | `Models/PlaybackState.cs` | C# `class` (`Stopwatch.GetTimestamp()`) |
| `Sources/Mooziac/Models/PlayerDesign.swift` | 4 theme cases + `YTM_playerDesign` | None | `Models/PlayerDesign.cs` | C# `enum` |
| `Sources/Mooziac/Models/ProgressStyle.swift` | 4 progress styles + `YTM_progressStyle` | None | `Models/ProgressStyle.cs` | C# `enum` |
| `Sources/Mooziac/Models/RepeatMode.swift` | `.off = 0`, `.one = 1` | None | `Models/RepeatMode.cs` | C# `enum` |
| `Sources/Mooziac/Models/TrimCutRecord.swift` | `TrimCutRecord`, `NormalizedCropRect`, `TrimCutSQLiteStore` | None | `Models/TrimCutRecord.cs` | C# `record` + `Microsoft.Data.Sqlite` |
| `Sources/Mooziac/Support/AppExtensions.swift` | Hex color, `SystemAppearanceHelper`, `jsStringLiteral`, `isValidYouTubeVideoID` | Theme colors | `Support/AppExtensions.cs` | `JsonSerializer.Serialize` + Regex `[A-Za-z0-9_-]{11}` |
| `Sources/Mooziac/Support/Log.swift` | `os.Logger` categories | None | `Support/Log.cs` | `Microsoft.Extensions.Logging` |
| `Sources/Mooziac/Support/VisualMatrixSnapshotGenerator.swift` | Debug PNG screenshot matrix generator | Renders player states | Omit or `#if DEBUG` helper | Optional debug utility |
| `Sources/Mooziac/Support/VisualMatrixVideoGenerator.swift` | Debug 16s 1280x720@60fps demo video generator | Renders player frames | Omit or `#if DEBUG` helper | Optional debug utility |

### Managers/ (30 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/Managers/AccountSessionManager.swift` | Shared `WKWebsiteDataStore` sign-out & display identity | None | `Services/Account/AccountSessionManager.cs` | `CoreWebView2Profile.ClearBrowsingDataAsync()` |
| `Sources/Mooziac/Managers/AppArtworkHelper.swift` | Thumbnail extraction, `4:3->16:9` crop, 80-item/12MB RAM + disk cache, `3.5` blur | `360x202` blurred art | `Services/Media/AppArtworkHelper.cs` | `TagLibSharp` + `Win2D` `GaussianBlurEffect` |
| `Sources/Mooziac/Managers/DependencyManager.swift` | Downloads `yt-dlp` weekly (`7d`) | None | `Services/Download/DependencyManager.cs` | `HttpClient` downloading `yt-dlp.exe` |
| `Sources/Mooziac/Managers/DiscordRPCManager.swift` | Discord IPC socket (`discord-ipc-0..9`), `SET_ACTIVITY` | None | `Services/Integrations/DiscordRPCManager.cs` | `NamedPipeClientStream(".", "discord-ipc-0", PipeDirection.InOut)` |
| `Sources/Mooziac/Managers/DownloadManager.swift` | Serial download queue (1 active), native stream + `yt-dlp` fallback, `1200s` timeout | Progress callbacks | `Services/Download/DownloadManager.cs` | `Channel<DownloadJob>` + `HttpClient` + `Process` (`yt-dlp.exe`) |
| `Sources/Mooziac/Managers/DownloadQueuePersistence.swift` | `pending_downloads.json` atomic persistence | None | `Services/Download/DownloadQueuePersistence.cs` | `System.Text.Json` |
| `Sources/Mooziac/Managers/HistoryManager.swift` | Logs `listening_history` with dedup | None | `Services/Library/HistoryManager.cs` | `LocalDatabaseManager` |
| `Sources/Mooziac/Managers/LaunchAtLoginManager.swift` | `SMAppService.mainApp` wrapper | None | `Services/System/LaunchAtLoginManager.cs` | `HKCU\...\CurrentVersion\Run` |
| `Sources/Mooziac/Managers/LikedSongsManager.swift` | Liked songs DB + YTM cookie check + DOM sync | None | `Services/Library/LikedSongsManager.cs` | `CoreWebView2CookieManager` + `LocalDatabaseManager` |
| `Sources/Mooziac/Managers/ListenTogetherManager.swift` | Cloudflare Jam WebSocket client, `15s` ping, `2s` drift check (`>1.80s`), edge IP fallback | None | `Services/Integrations/ListenTogetherManager.cs` | `ClientWebSocket` + `HttpClient` |
| `Sources/Mooziac/Managers/LocalDatabaseManager.swift` | SQLite3 `library.sqlite3` (v1–v9) | None | `Data/LocalDatabaseManager.cs` | `Microsoft.Data.Sqlite` |
| `Sources/Mooziac/Managers/LocalLibraryManager.swift` | Coalesced folder scanner, SQLite sync, metadata | None | `Services/Library/LocalLibraryManager.cs` | `Directory.EnumerateFiles` + `TagLibSharp` |
| `Sources/Mooziac/Managers/LyricsManager.swift` | 5-tier lyrics waterfall (sidecar, cache, YTM, LRCLib, Lyrics.ovh) | None | `Services/Lyrics/LyricsManager.cs` | `HttpClient` + `Lyrics/*.lrc` |
| `Sources/Mooziac/Managers/NetworkMonitor.swift` | `NWPathMonitor` reachability & reconnect events | None | `Services/Network/NetworkMonitor.cs` | `NetworkChange.NetworkAvailabilityChanged` |
| `Sources/Mooziac/Managers/PlaylistFileCodec.swift` | `.m3u`/`.m3u8`/`.json` v1 codec | None | `Services/Library/PlaylistFileCodec.cs` | `StreamReader` + `JsonSerializer` |
| `Sources/Mooziac/Managers/PlaylistManager.swift` | Playlist CRUD, smart playlists, folders, resolution, Infinite Flow | None | `Services/Library/PlaylistManager.cs` | `LocalDatabaseManager` |
| `Sources/Mooziac/Managers/PlaylistSyncManager.swift` | Two-way YTM playlist/liked sync (`Push` then `Pull`) | None | `Services/Library/PlaylistSyncManager.cs` | `YTMClient` + `PlaylistOrderPlanner` |
| `Sources/Mooziac/Managers/RatingPromptManager.swift` | Support prompt cadence (`3d`, `5` launches, `50` songs, `14d` snooze, max `2`) | Triggers window | `Services/System/RatingPromptManager.cs` | `settings.json` |
| `Sources/Mooziac/Managers/SyncedLyricsParser.swift` | LRC parser, acoustic word weights, `0.15s` lead, interlude hiding | None | `Services/Lyrics/SyncedLyricsParser.cs` | C# `Regex` |
| `Sources/Mooziac/Managers/TrackNotificationManager.swift` | `UNUserNotificationCenter` track banners | System banner | `Services/System/TrackNotificationManager.cs` | `AppNotificationManager` |
| `Sources/Mooziac/Managers/UpNextAlertManager.swift` | `1s` timer showing Up Next alert at `remaining <= min(12s, 0.3*dur)` | Menu bar overlay | `Services/Playback/UpNextAlertManager.cs` | `DispatcherTimer` |
| `Sources/Mooziac/Managers/UpdateManager.swift` | GitHub Releases + `version-check` + in-app `.zip` updater | Update dialog | `Services/System/UpdateManager.cs` | `HttpClient` + `ZipFile` + batch relauncher |
| `Sources/Mooziac/Managers/YTMClient.swift` | YTM InnerTube API (`WEB_REMIX`, `VISIONOS` stream, `IOS_MUSIC` lyrics) | None | `Services/Network/YTMClient.cs` | `WebView2.ExecuteScriptAsync` `fetch` + `HttpClient` |
| `Sources/Mooziac/Managers/Scrobbling/ScrobbleConnectUI.swift` | Last.fm OAuth & ListenBrainz token dialogs | `NSAlert` | `Views/Dialogs/ScrobbleConnectDialog.xaml.cs` | WinUI `ContentDialog` |
| `Sources/Mooziac/Managers/Scrobbling/ScrobbleManager.swift` | `1s` timer, Now Playing (`3s`), Scrobble (`min(dur/2, 240s)`), 500-item retry queue | Toast on 401 | `Services/Scrobbling/ScrobbleManager.cs` | `DispatcherTimer` + `scrobble_pending.json` |
| `Sources/Mooziac/Managers/Scrobbling/ScrobbleServices.swift` | Last.fm (direct/proxy) & ListenBrainz HTTP clients | None | `Services/Scrobbling/ScrobbleServices.cs` | `HttpClient` + `MD5.HashData` |
| `Sources/Mooziac/Managers/Scrobbling/ScrobbleSupport.swift` | Token storage, metadata cleaning, listen threshold | None | `Services/Scrobbling/ScrobbleSupport.cs` | DPAPI `ProtectedData` |
| `Sources/Mooziac/Managers/Trimmer/SmartMediaExporter.swift` | Exports `.m4a`/`.m4r`/`.mp3`/`.wav`/`.mp4` with fades & `-14` LUFS | Progress callback | `Services/Trimmer/SmartMediaExporter.cs` | `ffmpeg.exe` (`afade`, `loudnorm`, `crop`) |
| `Sources/Mooziac/Managers/Trimmer/SmartTrimAnalyzer.swift` | DSP peaks (`180` buckets), zero-crossing, heatmap & SponsorBlock POI | None | `Services/Trimmer/SmartTrimAnalyzer.cs` | `NAudio` PCM reader + `HttpClient` |
| `Sources/Mooziac/Managers/Trimmer/SmartTrimmerCoordinator.swift` | Cut persistence, `0.75s` debounce boundary loop/advance, fade gain | None | `Services/Trimmer/SmartTrimmerCoordinator.cs` | `LocalDatabaseManager` / `YouTubeDatabaseManager` |

### Views/ (34 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/Views/Components/CircularProgressDownloadButton.swift` | 5-state circular progress download button | `15x15`, `1.8/2pt` arcs, `1.15s` spin, spring check | `Controls/CircularProgressDownloadButton.xaml(.cs)` | `Win2D` / `Shapes.Path` + `Storyboard` |
| `Sources/Mooziac/Views/Components/GestureMappingRowView.swift` | Row for configuring `GestureType` -> `GestureAction` | `h=38`, `r=8`, `20x20` icon, `180+` dropdown, `50x22` Reset | `Controls/GestureMappingRow.xaml(.cs)` | `UserControl` (`ComboBox` + `Button`) |
| `Sources/Mooziac/Views/Components/GlassSearchField.swift` | Custom search field blocking pasted URLs | `r=8`/`14`, `11pt`, `0.18s` focus border | `Controls/GlassSearchField.xaml(.cs)` | `TextBox` subclass intercepting `Paste` |
| `Sources/Mooziac/Views/Components/HeaderView.swift` | Web mode top nav bar | `h=36`, `24x24` buttons, `12pt bold` title | `Controls/HeaderBar.xaml(.cs)` | `Grid` + `Button`s |
| `Sources/Mooziac/Views/Components/LiquidGlassSegmentedSlider.swift` | `SettingsTone` + 3-segment glass slider | Pill `r=h/2`, `0.25s` thumb slide | `Controls/LiquidSegmentedControl.xaml(.cs)` | `Grid` + `Composition` `Offset.X` animation |
| `Sources/Mooziac/Views/Components/NativeCapsuleStepToggleView.swift` | 3-step capsule toggle | `32x18`, `14x14` knob, `0.18s` | `Controls/NativeCapsuleStepToggle.xaml(.cs)` | `UserControl` + `Border` |
| `Sources/Mooziac/Views/Components/NativeCapsuleToggleView.swift` | Binary capsule switch | `32x18`, `14x14` knob, `0.18s` | `Controls/NativeCapsuleToggle.xaml(.cs)` | `ToggleSwitch` custom `ControlTemplate` |
| `Sources/Mooziac/Views/Components/ReactiveIconButton.swift` | Hover/press/pop/bounce/heart/shake button | `1.18` hover (`0.15s`), `0.85` press (`0.08s`) | `Controls/ReactiveIconButton.cs` | `Button` + `Composition` `Scale` animations |
| `Sources/Mooziac/Views/Components/WaveformProgressView.swift` | 4-style interactive progress scrubber | `32` bars / `24` dots / neon / line, `9x9` thumb | `Controls/WaveformProgressView.xaml(.cs)` | `Win2D` `CanvasControl` + `Pointer*` events |
| `Sources/Mooziac/Views/Libraries/OfflineLibraryView.swift` | Downloads/Offline library view + drag-drop | `380x420`, `r=16`, `rowHeight=44`, `32x32` art | `Views/Libraries/OfflineLibraryView.xaml(.cs)` | `ListView` + `AllowDrop` |
| `Sources/Mooziac/Views/Libraries/OfflineOverlayView.swift` | Offline status overlay with Retry button | `wifi.slash` 44pt `#FF5966`, `18pt bold` | `Views/Libraries/OfflineOverlayView.xaml(.cs)` | `Grid` overlay |
| `Sources/Mooziac/Views/Libraries/PlaylistLibraryView.swift` | Unified 4-tab Library + Detail view | `380x420`, `r=16`, `rowHeight=40`, `0.35s` theme | `Views/Libraries/PlaylistLibraryView.xaml(.cs)` | `Pivot`/segmented bar + `ListView` |
| `Sources/Mooziac/Views/Libraries/PlaylistLibraryView+Cells.swift` | 5 custom table cell views | `28x28` art, `12pt` title, `10pt` artist | `Views/Libraries/PlaylistRowTemplates.xaml(.cs)` | `DataTemplate`s |
| `Sources/Mooziac/Views/Libraries/PlaylistLibraryView+ContextMenu.swift` | Single & multi-select context menus | Standard menu | `Views/Libraries/PlaylistContextMenu.cs` | `MenuFlyout` |
| `Sources/Mooziac/Views/Libraries/PlaylistLibraryView+TableView.swift` | Drag-reorder, pagination (`-10`), search | Reorder indicator | `Views/Libraries/PlaylistLibraryView.xaml.cs` | `ListView.CanReorderItems="True"` |
| `Sources/Mooziac/Views/Libraries/SwipeToDeleteContainerView.swift` | Horizontal swipe-to-delete (`54pt`, `50%` full) + swipe-to-play | `#EB3338` / `#33C759`, `0.22s` easeOut, `0.38s` shake | `Controls/SwipeToDeleteContainer.xaml(.cs)` | `SwipeControl` or `ManipulationDelta` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/ArtworkTheme.swift` | Artwork fetch, 12×12 dominant color extraction, 4 themes | `0.35s` crossfade, `0.5s` glow, glass sheen/lens | `Views/Player/ArtworkTheme.cs` | `SoftwareBitmap` sampler + `Storyboard` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/Core.swift` | Main compact/expanded/hero/settings/jam player | `360x120`..`304`..`450`, `r=20`, `44x44` art, `24pt` toast | `Views/Player/DynamicIslandPlayerView.xaml(.cs)` | `UserControl` + `VisualStateManager` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/InteractiveArtworkImageView.swift` | Artwork click (hero) & 2-finger tap (trimmer) | `r=8`, `0.22s` bounce | `Views/Player/InteractiveArtworkView.cs` | `Image` + `Tapped` / `RightTapped` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SearchResultsPanel.swift` | Live YTM search (`0.35s` debounce) | `h=272`, `42pt` rows, `32x32` art, `VIDEO` badge | `Views/Player/SearchResultsPanel.xaml(.cs)` | `ListView` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel.swift` | Preferences & 5-tab Library drawer shell | `11pt` header, `48pt` nav buttons, `16pt` footer | `Views/Player/SettingsPanel.xaml(.cs)` | `UserControl` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+Appearance.swift` | Preference row builders & `SettingsTone` sync | `35pt` rows, `r=8`, `12pt` title, `10pt` desc | `Views/Player/SettingsPanel.Appearance.cs` | XAML styles |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+ContextMenu.swift` | Drawer context menus & file/folder import | Standard menu | `Views/Player/SettingsPanel.ContextMenu.cs` | `MenuFlyout` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+Drawers.swift` | Virtualized library drawers & drag-reorder | `40/44pt` rows, `0.22s` search expand | `Views/Player/SettingsPanel.Drawers.cs` | `ItemsRepeater` / `ListView` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+Gestures.swift` | Gesture mapping subview + Reset All | `28pt` header, `6pt` spacing | `Views/Player/GestureMappingSubView.xaml(.cs)` | `StackPanel` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+Rows.swift` | Drawer row views & vertical pan recognizer | `40pt` rows, `r=14`, `20x20` play, `22x22` dl | `Views/Player/DrawerRowViews.xaml(.cs)` | `DataTemplate`s |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+UpNext.swift` | Up Next (`3s` poll) & Listen Together Jam UI | `40pt` rows, emoji bar, listener chips | `Views/Player/UpNextAndJamPanel.xaml(.cs)` | `ListView` + `StackPanel` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/SettingsPanel+VisualStage.swift` | 3D Hero Lyrics stage (`±14°`, `0.32s` push, `2.4s` pulse) | `15.5pt heavy` active, `12pt` prev/next | `Views/Player/HeroLyricsView.xaml(.cs)` | `CompositeTransform3D` + `Composition` |
| `Sources/Mooziac/Views/Player/DynamicIslandPlayerView/TrimmerStageSubView.swift` | Inline Hero waveform trimmer (`76` bars) | `h=42`, `r=11`, `7pt` handles, `#FA4059` Extract | `Views/Player/TrimmerStageSubView.xaml(.cs)` | `Win2D` `CanvasControl` |
| `Sources/Mooziac/Views/Windows/CenteredMenuBarLyricsWindowController.swift` | Floating menu bar lyrics / toast capsule | `160–260x22`, `11.5pt semibold`, `r=11` | `Views/Windows/FloatingLyricsBarWindow.xaml(.cs)` | `WindowEx` (`WS_EX_TRANSPARENT \| WS_EX_TOOLWINDOW`) |
| `Sources/Mooziac/Views/Windows/LaunchAnimationController.swift` | Full-screen intro animation to tray icon | `0.65s` spring fly-to-tray | `Views/Windows/LaunchAnimationWindow.xaml(.cs)` | `WindowEx` fullscreen transparent |
| `Sources/Mooziac/Views/Windows/LaunchOverlayView.swift` | SwiftUI radial glow, 4 edge ribbons, `380x380` logo | `#F24052` glow, `blur(25)` | `Views/Windows/LaunchAnimationWindow.xaml` | `Composition` `SpriteVisual` + `GaussianBlur` |
| `Sources/Mooziac/Views/Windows/NativeGestureTutorialWindowController.swift` | Loads `trackpad.html` in `360x250` black panel | `360x250`, `r=16`, `#000000` | `Views/Windows/GestureTutorialWindow.xaml(.cs)` | `WindowEx` + `WebView2` |
| `Sources/Mooziac/Views/Windows/RatingPromptWindowController.swift` | Bento Grid Star/Coffee/Support prompt | `360x380`, `r=24`, 3 Bento cards `r=15` | `Views/Windows/RatingPromptWindow.xaml(.cs)` | `WindowEx` (`DesktopAcrylicBackdrop`) |

### YouTube/ (34 files)

| Original Path | Role & Responsibilities | UI / Visual Behavior | Target Windows Path | Windows Implementation Notes |
| :--- | :--- | :--- | :--- | :--- |
| `Sources/Mooziac/YouTube/Core/MainVideoWindowController.swift` | Main YouTube window, native shell, `360x202.5` miniplayer, fullscreen, PiP, `600s` teardown | `1180x700` (min `520x340`), `#1B1538`, `r=22` | `Views/YouTube/YouTubeMainWindow.xaml(.cs)` | `WindowEx` (`AppWindowPresenterKind.FullScreen`) |
| `Sources/Mooziac/YouTube/Core/VideoPlayerCoordinator.swift` | `MPRemoteCommandCenter` + JS bridge for YouTube video | None | `Services/YouTube/VideoPlayerCoordinator.cs` | `SMTC` + `ExecuteScriptAsync` |
| `Sources/Mooziac/YouTube/Database/YouTubeDatabaseManager.swift` | SQLite3 `mooziactube.sqlite3` | None | `Data/YouTubeDatabaseManager.cs` | `Microsoft.Data.Sqlite` |
| `Sources/Mooziac/YouTube/Extensions/ManagedExtension.swift` | WebExtension metadata model | None | `Models/ManagedExtension.cs` | C# `record` |
| `Sources/Mooziac/YouTube/Extensions/WebExtensionHost.swift` | `WKWebExtensionTab` / `Window` adapter | None | Not needed (WebView2 manages tabs natively) | Omit |
| `Sources/Mooziac/YouTube/Extensions/WebExtensionManager.swift` | Installs/loads `uBlockOriginLite` + `extensions.json` | Options `640x480` | `Services/YouTube/WebExtensionManager.cs` | `CoreWebView2Profile.AddBrowserExtensionAsync` |
| `Sources/Mooziac/YouTube/Input/KeyboardShortcutHandler.swift` | YouTube window hotkeys (Space/K/J/L/M/F/T/C/`[`/`]`/Esc/Ctrl+*) | None | `Services/YouTube/YouTubeShortcutHandler.cs` | `PreviewKeyDown`/`PreviewKeyUp` |
| `Sources/Mooziac/YouTube/Models/PlayerTheme.swift` | `PlayerTheme` enum | None | `Models/PlayerTheme.cs` | C# `enum` |
| `Sources/Mooziac/YouTube/Models/VideoPlaybackState.swift` | Video playback state + formatters | None | `Models/VideoPlaybackState.cs` | C# `class` |
| `Sources/Mooziac/YouTube/Models/VideoQuality.swift` | `VideoQuality` enum (`auto`..`tiny`) | None | `Models/VideoQuality.cs` | C# `enum` |
| `Sources/Mooziac/YouTube/Native/HoverPreviewManager.swift` | `0.42s` hover video preview (`ANDROID_VR` + fallback WebView) | `16:9` muted overlay | `Services/YouTube/HoverPreviewManager.cs` | `DispatcherTimer` + `MediaPlayerElement` / `WebView2` |
| `Sources/Mooziac/YouTube/Native/InnerTubeClient.swift` | Hidden `2x2` WebView running YouTube InnerTube `fetch` | `2x2` hidden | `Services/YouTube/InnerTubeClient.cs` | Offscreen `WebView2` |
| `Sources/Mooziac/YouTube/Native/MPVPlayerLayer.swift` | `dlopen("libmpv.2.dylib")` OpenGL 4K player | Hardware video surface | `Controls/YouTube/MpvVideoHost.cs` | `libmpv-2.dll` P/Invoke (`--wid` HWND) or `MediaPlayerElement` |
| `Sources/Mooziac/YouTube/Native/NativeBrowseView.swift` | Native YouTube Home/Subscriptions/Channel/Downloads/History grid | `r=28` hero (`220–340`), `r=18` cards | `Views/YouTube/NativeBrowseView.xaml(.cs)` | `GridView` / `ItemsView` |
| `Sources/Mooziac/YouTube/Native/NativeChrome.swift` | Sidebar (`224`/`76pt`), top bar (`54pt`), search suggestions (`140ms`), chips (`40pt`) | `r=24` sidebar, `r=14` rows | `Views/YouTube/NativeChrome.xaml(.cs)` | `NavigationView` / custom `Grid` |
| `Sources/Mooziac/YouTube/Native/NativeGlassKit.swift` | `NativeTheme`, `GradientBackdropView`, `ImageLoader` (300-item cache) | `#2B141D->#542637` + radial glows | `Views/YouTube/NativeGlassKit.cs` | `AcrylicBrush` + `LinearGradientBrush` |
| `Sources/Mooziac/YouTube/Native/NativeLocalPlayerView.swift` | Offline 4K video player (`libmpv`/`AVPlayer`/`ffmpeg` transcode) + PiP | `44pt` top, `82pt` bottom dock, `2.8s` auto-hide | `Views/YouTube/NativeLocalPlayerView.xaml(.cs)` | `MediaPlayerElement` / `MpvVideoHost` |
| `Sources/Mooziac/YouTube/Native/NativeShellView.swift` | Coordinates native browse, local player, pagination | Full window | `Views/YouTube/NativeShellView.xaml(.cs)` | `Grid` |
| `Sources/Mooziac/YouTube/Native/NativeYTModels.swift` | `NativeVideo`, `NativeChip`, `NativeFeedPage`, `NativeDestination` | None | `Models/NativeYTModels.cs` | C# `record`s |
| `Sources/Mooziac/YouTube/Services/YouTubeDownloadService.swift` | `yt-dlp` format probe (`-J`) & download (`MooziacTube`) | None | `Services/YouTube/YouTubeDownloadService.cs` | `Process` (`yt-dlp.exe`) |
| `Sources/Mooziac/YouTube/Settings/YouTubeSettings.swift` | YouTube `UserDefaults` + premium detection JS | None | `Services/YouTube/YouTubeSettings.cs` | `settings.json` |
| `Sources/Mooziac/YouTube/Views/FloatingHUDWindowController.swift` | Top-center YouTube OSD pill | `150–320x28`, `r=14`, `0.15s`/`1.3s`/`0.25s` | `Views/YouTube/FloatingHudWindow.xaml(.cs)` | `WindowEx` (`WS_EX_TRANSPARENT`) |
| `Sources/Mooziac/YouTube/Views/MooziacHeaderBarView.swift` | Custom window titlebar + controls | `h=44`, traffic lights, drag/zoom | `Views/YouTube/YouTubeHeaderBar.xaml(.cs)` | `AppWindowTitleBar` + `SetDragRectangles` |
| `Sources/Mooziac/YouTube/Views/ShortsWindowController.swift` | Dedicated 9:16 Shorts window | `316x617` (`280x500`..`540x960`), `h=38` bar | `Views/YouTube/ShortsWindow.xaml(.cs)` | `WindowEx` + `WebView2` |
| `Sources/Mooziac/YouTube/Views/VideoTrimmerOverlayView.swift` | Liquid-glass Smart Video Trimmer + 9:16 crop guide | `h=46` timeline, `r=16`, `2pt` cyan crop | `Views/YouTube/VideoTrimmerOverlay.xaml(.cs)` | `Win2D` + `AcrylicBrush` |
| `Sources/Mooziac/YouTube/Views/YouTubeDownloadSheetController.swift` | Frosted download format selector sheet | `380x410`, `r=14`, `38pt` cards | `Views/YouTube/YouTubeDownloadDialog.xaml(.cs)` | `ContentDialog` |
| `Sources/Mooziac/YouTube/Web/YouTubeAdBlocker.swift` | CSS ad hiding + JS skipper/popup dismisser | None | `Services/YouTube/YouTubeAdBlocker.cs` | `AddScriptToExecuteOnDocumentCreatedAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubeGlassTheme.swift` | `Glass · Modern` YouTube CSS injection | Glass CSS | `Services/YouTube/YouTubeGlassTheme.cs` | `AddScriptToExecuteOnDocumentCreatedAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubeHighlightManager.swift` | Heatmap / SponsorBlock `poi_highlight` extractor | None | `Services/YouTube/YouTubeHighlightManager.cs` | `AddScriptToExecuteOnDocumentCreatedAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubePlayerBridge.swift` | `youtubeBridge` handler + `window.__mooziacPlayer` + fullscreen polyfill | None | `Services/YouTube/YouTubePlayerBridge.cs` | `WebMessageReceived` |
| `Sources/Mooziac/YouTube/Web/YouTubeQualityManager.swift` | Quality enforcement (`__mooziacSetQuality`) | None | `Services/YouTube/YouTubeQualityManager.cs` | `ExecuteScriptAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubeSponsorBlock.swift` | SponsorBlock `skipSegments` auto-skipper | None | `Services/YouTube/YouTubeSponsorBlock.cs` | `AddScriptToExecuteOnDocumentCreatedAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubeUIScript.swift` | UI CSS, Spacebar handler, miniplayer logo intercept | None | `Services/YouTube/YouTubeUIScript.cs` | `AddScriptToExecuteOnDocumentCreatedAsync` |
| `Sources/Mooziac/YouTube/Web/YouTubeWebView.swift` | `WKWebView` config (AV1 block, telemetry filter, extensions) | None | `Controls/Web/YouTubeWebView.xaml.cs` | `WebView2` |

---

## 3. Unit Tests (`Tests/MooziacTests/` — 17 files)

| Original Path | Coverage & Windows xUnit/MSTest Target |
| :--- | :--- |
| `Tests/MooziacTests/DownloadManagerURLTests.swift` | `extractVideoID(from:)` URL/Shorts/timestamp parsing -> `Mooziac.Tests/DownloadManagerUrlTests.cs` |
| `Tests/MooziacTests/DownloadQueuePersistenceTests.swift` | `pending_downloads.json` save/load/clear -> `Mooziac.Tests/DownloadQueuePersistenceTests.cs` |
| `Tests/MooziacTests/HeroPlayerTests.swift` | Blur cache, `WaveformProgressView` theming, `PlayerDesign` -> `Mooziac.Tests/HeroPlayerTests.cs` |
| `Tests/MooziacTests/JSStringLiteralTests.swift` | `jsStringLiteral` injection safety & 11-char ID validation -> `Mooziac.Tests/JsStringLiteralTests.cs` |
| `Tests/MooziacTests/ListenTogetherTests.swift` | Jam room Codable, anchor math, monotonic version, invite parsing -> `Mooziac.Tests/ListenTogetherTests.cs` |
| `Tests/MooziacTests/MenuBarTruncationTests.swift` | 30-char title truncation & trailing-space trim -> `Mooziac.Tests/TrayLyricsTruncationTests.cs` |
| `Tests/MooziacTests/MooziacTests.swift` | Hotkey toggle, seek modifiers (4/15/30s), `PlaylistManager` context -> `Mooziac.Tests/CorePlaybackTests.cs` |
| `Tests/MooziacTests/PlaylistFileCodecTests.swift` | JSON v1 & UTF-8 BOM M3U8 import/export -> `Mooziac.Tests/PlaylistFileCodecTests.cs` |
| `Tests/MooziacTests/PlaylistOrderPlannerTests.swift` | `PlaylistOrderPlanner.moveActions` with duplicate IDs -> `Mooziac.Tests/PlaylistOrderPlannerTests.cs` |
| `Tests/MooziacTests/PlaylistReorderTests.swift` | SQLite reorder & anchor tracking -> `Mooziac.Tests/PlaylistReorderTests.cs` |
| `Tests/MooziacTests/RatingPromptManagerTests.swift` | Rating prompt cadence & snooze -> `Mooziac.Tests/RatingPromptManagerTests.cs` |
| `Tests/MooziacTests/ScrobbleTests.swift` | Last.fm MD5 signature, `requiredListenTime`, title cleaning -> `Mooziac.Tests/ScrobbleTests.cs` |
| `Tests/MooziacTests/SmartTrimmerTests.swift` | SQLite `TrimCutRecord`, DSP peaks, heatmap regex, zero-crossing, export -> `Mooziac.Tests/SmartTrimmerTests.cs` |
| `Tests/MooziacTests/SyncedLyricsParserTests.swift` | LRC timestamps, acoustic word weights, `[mm:ss:cc]` -> `Mooziac.Tests/SyncedLyricsParserTests.cs` |
| `Tests/MooziacTests/URLFilterTests.swift` | `URLFilter.containsLink` -> `Mooziac.Tests/UrlFilterTests.cs` |
| `Tests/MooziacTests/YTMClientSearchTests.swift` | `YTMClient.parseTopTrack(from:)` -> `Mooziac.Tests/YtmClientSearchTests.cs` |
| `Tests/MooziacTests/YouTubeVideoTests.swift` | `VideoQuality`, `.fhd1080` default, `VideoPlaybackState`, `YouTubeSettings` -> `Mooziac.Tests/YouTubeVideoTests.cs` |

---

## 4. Config, Docs, Root, Resources & Bundled Extension (978 files)

- **Root & CI/Docs (17 files)**: `.gitattributes`, `.gitignore`, `.github/FUNDING.yml`, `.github/ISSUE_TEMPLATE/bug_report.md`, `.github/ISSUE_TEMPLATE/feature_request.md`, `.github/workflows/ci.yml`, `.github/workflows/pages.yml`, `CHANGELOG.md`, `LICENSE`, `Mooziac.entitlements`, `Package.swift`, `README.md`, `SECURITY.md`, `build_app.sh`, `docs/DISCLAIMER.md`, `docs/PRIVACY.md`, `docs/TERMS.md`.
- **`Resources/` (23 files)** & **`assets/` (8 files)**: Every file individually audited in `audit/05_assets_and_config.md`.
- **`Resources/Extensions/uBlockOriginLite/` (930 files)**: Bundled third-party MV3 WebExtension (`uBO Lite` v2026.1012.1545), comprising 12 top-level files (`manifest.json`, `dashboard.html`, `popup.html`, `strictblock.html`, `picker-ui.html`, `unpicker-ui.html`, `zapper-ui.html`, `matched-rules.html`, `report.html`, `managed_storage.json`, `LICENSE.txt`, `README.md`) and 918 files across `_locales/`, `css/`, `img/`, `js/`, `lib/`, `rulesets/`, and `web_accessible_resources/`. Target on Windows: `%LOCALAPPDATA%\Mooziac\Extensions\uBlockOriginLite\` loaded via `CoreWebView2Profile.AddBrowserExtensionAsync`.
