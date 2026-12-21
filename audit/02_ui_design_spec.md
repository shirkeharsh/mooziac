# UI, Design System & Interaction Specification (`audit/02_ui_design_spec.md`)

---

## 1. Window Dimensions, Positioning & Focus Behavior

| Window / Panel | Default Size | Min / Max Size | Resizable | Always-on-Top / Level | Position Memory & Show/Hide / Lost-Focus Rules |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Compact Tray Popover (`StatusItemPanel`)** | `360 × 120` | Fixed per mode | No | `.statusBar` (`.floating` while `isTextEditing`, `.normal` if dragged from dock and not pinned) | Anchored centered under tray icon (`margin: 8–12px` clamped to screen). Launch resets `isDraggedFromDock = false`. Dragging `>20px` detaches & saves `playerFrameX/Y/TopY/MidX/savedDisplayID`. Auto-hides on lost focus (`didResignActive` / outside click) **only** when `!isDraggedFromDock && !isPinnedOnTop && modalWindow == nil`. Fade in `0.12s` `.easeOut`, fade out `0.10s` `.easeIn`. |
| **Expanded Settings / Search / Playlist** | `360 × 330` (`.visual`)<br>`360 × 420` (`.preferences`, `.search`)<br>`360 × 450` (`.playlist`) | Fixed per mode | No | Same as `StatusItemPanel` | `settingsContainerView` height `272` (prefs/search) or `305` (playlist). |
| **Hero Artwork Stage** | `360 × 176` (idle)<br>`360 × 304` (with controls) | Fixed | No | Same as `StatusItemPanel` | Controls auto-hide after `10.0s` idle (`heroIdleTimer`) if pointer not within `10pt` of controls. |
| **Browser / Library Drawers** | `360 × 650` (Web Browser)<br>`380 × 420` (Offline / Playlist Library) | Fixed per mode | No | Same as `StatusItemPanel` | Browser container stays at `alpha = 0.001` when hidden so WebView stays alive. |
| **YouTube Main Window (`MainVideoWindowController`)** | `min(1180, visibleW - 40) × min(700, visibleH - 40)` | Min `520 × 340` | Yes | Normal (`.fullScreenPrimary`) | Centered on launch; frame autosaved as `"MooziacMainWindow"`. Header bar `44pt` (`32pt` in fullscreen). |
| **YouTube Floating Miniplayer** | `360 × 202.5` (16:9) | Fixed | No | Inside `shell.contentArea` | Anchored bottom-right (`trailing: -16, bottom: -16`), `cornerRadius = 14`, border `1pt` `#FFFFFF` @ `0.18`. |
| **YouTube Shorts Window (`ShortsWindowController`)** | `316 × 617` | Min `280 × 500`<br>Max `540 × 960` | Yes | Normal | Centered; autosaved as `"MooziacShortsWindow"`. Top bar `38pt`. |
| **Menu Bar Lyrics HUD (`CenteredMenuBarLyricsWindowController`)** | `280 × 22` (dynamic `160–260` lyrics, `140–240` toast) | Fixed height `22` | No | `.statusBar`, click-through | Centered in menu bar, or floating capsule `3pt` below notch (`#000000` @ `0.72`, `cornerRadius = 11`). |
| **YouTube Floating HUD (`FloatingHUDWindowController`)** | `150–320 × 28` | Fixed height `28` | No | `.floating` | Top-center `34pt` below menu bar; fade-in `0.15s`, hold `1.3s`, fade-out `0.25s`. |
| **YouTube Download Sheet** | `380 × 410` | Fixed | No | Modal sheet | `cornerRadius = 14`. |
| **Gesture Tutorial (`NativeGestureTutorialWindowController`)** | `360 × 250` | Fixed | No | `.statusBar` | Positioned at player's frame; `cornerRadius = 16`, `#000000`. |
| **Rating Prompt (`RatingPromptWindowController`)** | `360 × 380` | Fixed | No | `.floating` | Centered; `cornerRadius = 24`. |
| **Launch Animation Overlay** | Full screen (`screen.frame`) | Full screen | No | `.screenSaver`, click-through | `380×380` icon flies to tray icon (`0.65s` spring). |

---

## 2. Blur, Acrylic & Material Tokens

| macOS Material / Layer | Usage | WinUI 3 Equivalent |
| :--- | :--- | :--- |
| `NSVisualEffectView(.hudWindow, .behindWindow, .active)` | Dynamic Island `.liquidFluid` dark, Library drawers, Rating Prompt | `DesktopAcrylicBackdrop` (WinUIEx `WindowEx.SystemBackdrop`) or `AcrylicBrush` (`BackgroundSource="HostBackdrop"`, `TintColor="#14141A"`, `TintOpacity=0.72`, `LuminosityOpacity=0.85`) |
| `NSVisualEffectView(.popover, .behindWindow, .active)` | Dynamic Island `.liquidFluid` light, Library drawers light | `AcrylicBrush` (`TintColor="#F0F2F2"`, `TintOpacity=0.80`, `LuminosityOpacity=0.90`) |
| `NSVisualEffectView(.hudWindow, .withinWindow, .active)` | `LiquidSegmentedControl` thumb, `MooziacHeaderBarView`, `VideoTrimmerOverlayView`, `Shorts` top bar | `AcrylicBrush` (`BackgroundSource="Backdrop"`, `TintOpacity=0.65`) |
| `NSVisualEffectView(.sheet)` + `white(0.10, 0.94)` | `YouTubeDownloadSheetController` | `AcrylicBrush` (`TintColor="#1A1A1A"`, `TintOpacity=0.94`) |
| `.liquidFluid` Glass Sheen (`CAGradientLayer`) | 4-stop vertical sheen (`locations: [0, 0.14, 0.86, 1.0]`, dark white alphas `[0.65, 0.16, 0.00, 0.28]`; light `[0.85, 0.35, 0.00, 0.08]`) | XAML `LinearGradientBrush` overlay `Border` with `IsHitTestVisible="False"` |
| `.liquidFluid` Cylindrical Lens (`CAGradientLayer`) | 6-stop vertical lens (`locations: [0, 0.18, 0.36, 0.44, 0.50, 1.0]`) | XAML `LinearGradientBrush` overlay `Border` |

---

## 3. Album-Art Dominant Color Extraction (`ArtworkTheme.swift`)

Re-implement this exact step-by-step algorithm in C# (using `BitmapDecoder` / `SoftwareBitmap` BGRA8 pixel buffer):
1. **Fetch & Resize**: Decode artwork to max pixel size `256` (`kCGImageSourceThumbnailMaxPixelSize = 256`), crop 4:3 letterboxed YouTube thumbnails (`1.30 <= ratio <= 1.36`) to 16:9, then center-crop to square (`AppArtworkHelper.cropToCenterSquare`).
2. **Grid Sampling (`ambientDominantColor`)**:
   - If `width <= 0 || height <= 0`: return system blue (`#007AFF`).
   - If pixel buffer unavailable: return `#3399FF` (`rgb(0.20, 0.60, 1.0)`).
   - Compute `stepX = max(1, width / 12)`, `stepY = max(1, height / 12)` (~12×12 grid, up to ~144 samples).
3. **Saturation & Brightness Filter**:
   - For each sampled pixel `(r, g, b)` normalized to `[0.0, 1.0]`:
     - `maxC = max(r, g, b)`, `minC = min(r, g, b)`
     - `sat = maxC > 0 ? (maxC - minC) / maxC : 0`
     - Keep pixel **only if** `sat > 0.15 && maxC > 0.15`.
4. **Average & Fallback**:
   - If `count == 0`: return `#3399FF` (`rgb(0.20, 0.60, 1.0)`).
   - Else `R = totalR / count`, `G = totalG / count`, `B = totalB / count`.
5. **Theme Derivation (`updateAmbientGlow`)**:
   - **Dark Background (`darkBg`)**:
     - `r = max(0.06, min(1.0, R * 0.24))`
     - `g = max(0.06, min(1.0, G * 0.24))`
     - `b = max(0.08, min(1.0, B * 0.26))`
     - `alpha = 0.96`
   - **Border Glow (`borderGlow`)**:
     - `br = max(0.20, min(1.0, R * 0.85))`
     - `bg = max(0.20, min(1.0, G * 0.85))`
     - `bb = max(0.25, min(1.0, B * 0.85))`
     - `alpha = 0.45`
   - **Transition**: Animate `containerPill` background, `1.0px` border, and `WaveformProgressView.accentColor` over `0.5s` when `PlayerDesign == .adaptive`.

---

## 4. Color Tokens, Typography, Spacing & Icon Mapping

### 4.1 Color Tokens
- **Adaptive Fallback**: Bg `rgba(20, 20, 28, 0.98)` (`#14141CFA`), Border `rgba(255, 255, 255, 0.20)`, Accent `#66B8FF` (`rgb(0.40, 0.72, 1.0)`).
- **Glass Light**: Bg `rgba(219, 224, 227, 0.96)` (player) / `rgba(239, 242, 240, 0.98)` (library), Border `rgba(166, 173, 179, 1.0)`.
- **Cyber Cyan Accent (Dark Controls)**: `#00D9FF` (`rgb(0.0, 0.85, 1.0)`).
- **Heart / Waveform / Delete Red**: `#FA4059` (`rgb(0.98, 0.25, 0.35)`), Delete `#EB3338` (`rgb(0.92, 0.20, 0.22)`).
- **YouTube Native Backdrop**: Linear `#2B141D -> #3D1C29 -> #542637`, Radial glows `rgba(214, 84, 105, 0.38)` & `rgba(166, 56, 84, 0.34)`.
- **YouTube Window Base**: `#1B1538` (`rgb(0.105, 0.082, 0.220)`).

### 4.2 Typography Hierarchy
- **Hero Video Card Title**: `30pt Bold` (YouTube Native)
- **Offline Overlay Title**: `18pt Bold`
- **Rating Prompt Title**: `16.5pt Bold`
- **Hero 3D Lyrics Active / Inactive**: `15.5pt Heavy` (rounded) / `12.0pt Medium`
- **YouTube Sidebar Row**: `14pt Semibold`
- **Player Track Title**: `13pt Bold` (`Heavy` in Glass Light)
- **Library Header**: `12.5pt Bold`; **Library Row Title**: `12pt Semibold` (`12.5pt` Offline)
- **Player Artist / Toast / Search**: `11pt Medium` (`11pt Bold` Glass Light; `11pt Semibold` Toast)
- **Menu Bar Lyrics**: `11.5pt Semibold`
- **Time / Duration**: `10pt–11pt Regular MonospacedDigit`
- **Badges (`VIDEO`, `HQ`)**: `8pt–8.5pt Bold`

### 4.3 SF Symbols -> Segoe Fluent Icons Mapping
| SF Symbol | Segoe Fluent Glyph | Usage |
| :--- | :--- | :--- |
| `play.fill` / `pause.fill` | `\uE768` / `\uE769` | Play / Pause |
| `backward.fill` / `forward.fill` | `\uE892` / `\uE893` | Previous / Next |
| `heart` / `heart.fill` | `\uEB51` / `\uEB52` | Like / Unlike |
| `repeat` / `repeat.1` | `\uE8EE` / `\uE8ED` | Repeat Off / One |
| `shuffle` | `\uE8B1` | Shuffle |
| `magnifyingglass` | `\uE721` | Search |
| `xmark` / `xmark.circle.fill` | `\uE711` / `\uEA39` | Close / Cancel |
| `arrow.down.circle` / `arrow.down.circle.fill` | `\uE896` / `\uEBD3` | Download |
| `checkmark.circle.fill` | `\uE73E` | Completed / Selected |
| `headphones` / `headphones.circle.fill` | `\uE7F6` | Listen Together |
| `list.bullet` | `\uE8FD` | Up Next / Queue |
| `plus` / `plus.circle.fill` | `\uE710` / `\uECC8` | Add / Create |
| `trash` / `trash.fill` | `\uE74D` | Delete |
| `folder` | `\uE8B7` | Folder |
| `pencil` | `\uE70F` | Edit / Rename |
| `chevron.left` / `chevron.right` | `\uE76B` / `\uE76C` | Back / Forward |
| `arrow.clockwise` | `\uE72C` | Reload |
| `house` | `\uE80F` | Home |
| `person.circle.fill` | `\uE77B` | Account |
| `speaker.wave.2.fill` | `\uE767` | Volume / Playing |
| `wifi.slash` | `\uF384` | Offline |
| `quote.bubble` | `\uE8F2` | Lyrics |
| `paintbrush.fill` | `\uE790` | Theme |
| `waveform.path.ecg` | `\uE9D9` | Waveform Style |
| `hand.tap` | `\uE961` | Gestures / Hotkeys |
| `star.fill` | `\uE735` | GitHub Star |
| `cup.and.saucer.fill` | `\uEC32` | Support Coffee |
| `envelope.fill` | `\uE715` | Support Email |
| `ellipsis` / `ellipsis.circle.fill` | `\uE712` | More Options |
| `square.and.arrow.up` / `square.and.arrow.down` | `\uE72D` / `\uE896` | Export / Import |

---

## 5. Animations Inventory (Mapped to WinUI Composition / Storyboard)

| Element | Trigger | Property & From -> To | Duration & Curve | WinUI 3 Equivalent |
| :--- | :--- | :--- | :--- | :--- |
| Tray Popover | Show / Hide | `Opacity` `0 -> 1` / `1 -> 0` | `0.12s` EaseOut / `0.10s` EaseIn | `ScalarKeyFrameAnimation` on `Visual.Opacity` |
| Theme Change | `PlayerDesign` switch | Background, Border, Accent colors | `0.35s` (`0.50s` ambient glow) | `ColorAnimation` / `CompositionColorBrush` |
| Hero / Settings / Search | Expand / Collapse | Height & Bounds | `0.28s` (`0.22s` collapse) EaseInEaseOut | `Storyboard` height or `CompositionScopedBatch` |
| Artwork Change | New track loaded | Crossfade `Opacity` | `0.35s` EaseInEaseOut | `Opacity` `Storyboard` |
| ReactiveIconButton | Hover / Press | `Scale` `1.0 -> 1.18` / `0.85` | `0.15s` EaseOut / `0.08s` | `Vector3KeyFrameAnimation` on `Visual.Scale` |
| Button Pop / Success | Click / Download done | `Scale` `0.70 -> 1.0` | Spring (`k=320, d=12`) | `SpringVector3NaturalMotionAnimation` |
| Heart Like | Toggle Like | `Scale` `[1, 1.48, 0.85, 1.1, 1]` | `0.35s` EaseInEaseOut | `Vector3KeyFrameAnimation` |
| Download Ring | `.queued` / `.downloading` | `Rotation` `0 -> 2π` / `strokeEnd` | `1.15s` loop / `0.20–0.42s` EaseOut | `Win2D` / `CompositionPathGeometry` `TrimEnd` |
| Capsule Toggle | Toggle click | Knob `X` `2 -> 16` | `0.18s` EaseInEaseOut | `ScalarKeyFrameAnimation` on `Offset.X` |
| Segmented Slider | Segment click | Thumb `X` | `0.25s` EaseInEaseOut | `ScalarKeyFrameAnimation` on `Offset.X` |
| Swipe Row / Shake | Swipe / Error | `Offset.X` (`±bounds` / shake array) | `0.22s` EaseOut / `0.38s` Linear | `ScalarKeyFrameAnimation` on `Offset.X` |
| 3D Hero Lyrics | Active line change | `Offset.Z`, `RotationAngleInDegrees` (`±14°`), `Scale` | `0.32s` `cubic-bezier(0.22,1,0.36,1)` | `Visual.RotationAxis = (1,0,0)` + `Vector3` `Scale` |
| Tray Icon Quit | Quit from menu | `Opacity` `1 -> 0`, `Scale` `1 -> 0.7` | `0.22s` EaseOut | Close animation before `Application.Exit()` |

---

## 6. Shortcuts, Hotkeys, Mouse & Scroll Gestures

### 6.1 Global Hotkeys (Windows `RegisterHotKey` — replaces macOS Carbon `RegisterEventHotKey`)
| macOS Shortcut | Windows Global Hotkey | Action (Music Mode) | Action (YouTube Mode) |
| :--- | :--- | :--- | :--- |
| `Ctrl+Opt+Space` / `Cmd+Shift+Space` | `Ctrl+Alt+Space` & `Win+Shift+Space` (plus hardware `VK_MEDIA_PLAY_PAUSE`) | `togglePlayPause()` | `togglePlayPause()` |
| `Ctrl+Opt+Right` / `Cmd+Shift+Right` | `Ctrl+Alt+Right` & `Win+Shift+Right` (plus `VK_MEDIA_NEXT_TRACK`) | `nextTrack()` | `seekBy(+10s)` |
| `Ctrl+Opt+Left` / `Cmd+Shift+Left` | `Ctrl+Alt+Left` & `Win+Shift+Left` (plus `VK_MEDIA_PREV_TRACK`) | `previousTrack()` | `seekBy(-10s)` |
| `Ctrl+Opt+L` / `Cmd+Shift+L` | `Ctrl+Alt+L` & `Win+Shift+L` | `toggleLike()` | No-op |

### 6.2 Trackpad Edge & Corner Gestures -> Windows Mouse-Wheel-on-Hover + Hotkeys
- **Right-Edge Volume Slide (`EdgeVolumeEngine`)** -> **Windows**: Mouse-wheel scroll while hovering over the **rightmost 12px edge** of the player window or **over the System Tray icon** adjusts volume by `±4%` (`0.04`) per wheel notch (or `±2%` per `6px` precision touchpad delta), clamped `[0.0, 1.0]`.
- **Corner Taps (`bottomRightDoubleTap`, `bottomRightTripleTap`, `bottomLeftDoubleTap`, `bottomLeftTripleTap`)** -> **Windows**: Mapped to configurable global media hotkeys + mouse-wheel-on-hover / double-click corner hotzones on the player card, preserving the exact 16 `GestureAction`s (`nextTrack`, `previousTrack`, `togglePlayPause`, `toggleLyrics`, `volumeUp`, `volumeDown`, `toggleMute`, `togglePlayer`, `seekForward` 10/15/30s, `seekBackward` 10/15/30s, `toggleShuffle`, `toggleRepeat`).

### 6.3 In-App Keyboard Shortcuts
- **Music Mode (`KeyboardCommandHandler.swift`)**: `Space` (play/pause), `Left`/`Right` (`±4s`, `±8s` on key repeat, `Alt` `±15s`, `Shift` `±30s`; ignored if `Ctrl`/`Cmd` held), `Up`/`Down` (volume `±5%`). Disabled when any text/search field or WebView input has focus.
- **YouTube Video Mode (`KeyboardShortcutHandler.swift`)**: `Space`/`K` (play/pause, swallows KeyUp), `J`/`L` (`±10s`), `Left`/`Right` (`±5s`), `Up`/`Down` (`±5%`), `M` (mute), `F` (fullscreen), `T` (theater), `C` (captions), `[` / `]` or `<` / `>` (`±0.25x` speed), `Esc` (exit fullscreen), `Ctrl+D` (download), `Ctrl+C` (copy link), `Ctrl+Shift+C` (copy timestamped link), `Ctrl+Shift+B` (AdBlock), `Ctrl+Shift+S` (SponsorBlock), `Ctrl+Shift+F` (Distraction-Free), `Ctrl+R` (reload), `Ctrl+L`/`Ctrl+K` (focus search), `Ctrl+[` / `Ctrl+]` (back/forward), `Ctrl+Left`/`Ctrl+Right` (prev/next), `Ctrl+W` (return to Music).

### 6.4 Drag-and-Drop
- Drop local audio files (`.mp3`, `.m4a`, `.wav`, `.flac`, `.aac`, `.alac`, `.aiff`, `.aif`, `.m4r`, `.ogg`, `.opus`) onto `DynamicIslandPlayerView` (`PillContainerView`) -> instant ephemeral playback without disturbing queue (`borderWidth = 2.0`, `#FA4059`).
- Drop local audio files onto `OfflineLibraryView` or `PlaylistLibraryView` -> imports files into library / playlist.
- Vertical drag-to-reorder rows in `PlaylistLibraryView` (`NSTableView`) and `SettingsPanel` drawers (`VerticalPanGestureRecognizer`).

---

## 7. Custom Controls WinUI 3 Implementation Guide
- **`WaveformProgressView`**: Implement using `Microsoft.Graphics.Canvas` (`Win2D` `CanvasControl`) or `Composition` `SpriteVisual`s for the 32 animated waveform bars, 24 cyber dots, neon glow blur (`GaussianBlurEffect`), and minimal line, with `PointerPressed`/`PointerMoved`/`PointerReleased` (`CapturePointer`) for scrubbing.
- **`SwipeToDeleteContainerView`**: Use WinUI 3 `SwipeControl` (or custom `ManipulationDelta` `TranslateTransform` with `54px` trailing Delete `#EB3338` and `50%` full-swipe threshold + leading Play `#33C759`).
- **`CircularProgressDownloadButton`**: `Win2D` or `Shapes.Path` arc with `StrokeDashArray` / `CompositionPathGeometry.TrimEnd` + `Storyboard` scale spring on completion.
- **`HeroLyricsView`**: 3 stacked `Border`s with `UIElement.Transform3D` (`PerspectiveTransform3D` + `CompositeTransform3D` `RotationX = ±14°`, `TranslateZ = -26 / +22`).
- **`CenteredMenuBarLyricsWindowController`**: Unpackaged borderless `WindowEx` (`IsAlwaysOnTop = true`, `IsTitleBarVisible = false`, `WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW`) positioned top-center above taskbar or screen top.
