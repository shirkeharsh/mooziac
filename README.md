<div align="center">

<a href="https://mooziac.pages.dev">
  <img src="assets/banner6.png" alt="Mooziac Banner" width="100%">
</a>

**The native, ad-free YouTube Music & 4K YouTube client for macOS, Windows, and Android. Zero Electron, zero telemetry.**

<p align="center">
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/shirkeharsh/mooziac?display_name=release&style=for-the-badge&color=fa4059"></a>
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest"><img alt="GitHub Downloads" src="https://img.shields.io/github/downloads/shirkeharsh/mooziac/total?style=for-the-badge&label=DOWNLOADS&color=30d158"></a>
  <a href="https://github.com/shirkeharsh/mooziac/stargazers"><img alt="GitHub Stars" src="https://img.shields.io/github/stars/shirkeharsh/mooziac?style=for-the-badge&color=8b7bff"></a>
  <a href="https://mooziac.pages.dev"><img alt="Website" src="https://img.shields.io/badge/WEBSITE-mooziac-fa4059?style=for-the-badge&logo=safari&logoColor=white"></a>
  <a href="https://discord.gg/hUYKMwc6pr"><img alt="Discord" src="https://img.shields.io/badge/Discord-Join%20Server-5865F2?style=for-the-badge&logo=discord&logoColor=white"></a>
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-GPLv3-34c759?style=for-the-badge"></a>
</p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13.0%2B%20(Swift)-000000?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%2F11%20(WinUI%203)-0078D6?style=for-the-badge&logo=windows&logoColor=white">
  <img alt="Android 8.0+" src="https://img.shields.io/badge/Android-8.0%2B%20(Compose)-3DDC84?style=for-the-badge&logo=android&logoColor=black">
</p>

<p align="center">
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.dmg">
    <img src="https://img.shields.io/badge/macOS-Mooziac.dmg-FA4059?style=for-the-badge&logo=apple&logoColor=white" height="36">
  </a>
  &nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.zip">
    <img src="https://img.shields.io/badge/macOS-Mooziac.zip-8B7BFF?style=for-the-badge&logo=zip&logoColor=white" height="36">
  </a>
  &nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-Setup-win-x64.exe">
    <img src="https://img.shields.io/badge/Windows-Installer-0078D6?style=for-the-badge&logo=windows&logoColor=white" height="36">
  </a>
  &nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.exe">
    <img src="https://img.shields.io/badge/Windows-Mooziac.exe-005A9E?style=for-the-badge&logo=windows&logoColor=white" height="36">
  </a>
  &nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-universal.apk">
    <img src="https://img.shields.io/badge/Android-APK-3DDC84?style=for-the-badge&logo=android&logoColor=black" height="36">
  </a>
</p>

**Mooziac** delivers a native, lightweight home for YouTube Music and 4K YouTube videos without the battery drain or RAM footprint of Chromium and Electron wrappers. Built natively for every platform — **Swift + AppKit** on macOS (`v1.3.2`), **WinUI 3 + NAudio** on Windows (`v1.0.2`), and **Kotlin + Jetpack Compose** on Android (`v1.0.3`) — with synchronized lyrics, private **Listen Along** rooms, SponsorBlock ad-skipping, and zero telemetry.

<p align="center">
  <a href="#platforms-at-a-glance">Platforms</a> •
  <a href="#screenshots">Screenshots</a> •
  <a href="#features">Features</a> •
  <a href="#installation">Installation</a> •
  <a href="#building-from-source">Build from Source</a>
</p>

</div>

---

## Platforms at a Glance

| Platform | Version | Tech Stack | Minimum OS | Distribution |
| :--- | :--- | :--- | :--- | :--- |
| **macOS** | `v1.3.2` | Swift 5.9, AppKit, VideoToolbox, AVFoundation | macOS 13.0+ (Apple Silicon & Intel) | `Mooziac.dmg`, `Mooziac.zip`, Homebrew Cask |
| **Windows** | `v1.0.2` | WinUI 3, .NET 8, WebView2, Win2D, NAudio | Windows 10 / 11 (`win-x64`) | `Mooziac-Setup-win-x64.exe` & Standalone `Mooziac.exe` |
| **Android** | `v1.0.3` | Kotlin, Jetpack Compose, InnerTube, Media3 | Android 8.0+ (API 26+) | `arm64-v8a`, `armeabi-v7a`, & `universal` APKs |

---

## See Mooziac in Action

<p align="center">
  <img src="assets/gif.gif" alt="Mooziac macOS Interface & Preferences" width="100%" style="border-radius: 12px; box-shadow: 0 16px 40px rgba(0,0,0,0.4);">
  <br>
  <sub><i>Interactive player preferences, themes, live audio waveforms, and native playback controls.</i></sub>
</p>

---

## Screenshots

<table width="100%">
  <tr>
    <td width="50%" align="center" valign="middle">
      <img src="assets/android/android-home.jpg" alt="Mooziac Android Home & Adaptive Glass Carousel" width="100%" style="max-width: 280px;">
      <br><sub><i>Android — Home feed with adaptive glass theming, Radio, and carousel</i></sub>
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/android/android-foryou.jpg" alt="Mooziac Android For You & Up Next Queue" width="100%" style="max-width: 280px;">
      <br><sub><i>Android — For You player stage with Up Next queue and floating dock</i></sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="middle">
      <img src="assets/lyrics-heromode.png" alt="Mooziac 3D Dynamic Lyrics Hero Mode OLED Dark" width="100%" style="max-width: 390px;">
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/white-heromode.png" alt="Mooziac 3D Dynamic Lyrics Hero Mode Clean Light" width="100%" style="max-width: 390px;">
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="middle">
      <img src="assets/blackplayer.png" alt="Mooziac Compact Player OLED Dark" width="100%" style="max-width: 390px;">
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/whiteplayer.png" alt="Mooziac Compact Player Clean Light" width="100%" style="max-width: 390px;">
    </td>
  </tr>
</table>

---

## Features

### Core Cross-Platform Experience
- **Ad-Free YouTube Music Streaming:** Clean playback without interruptions.
- **Real-Time Synchronized Lyrics:** Line-by-line LRC lyrics via LRCLib & YouTube with local caching.
- **Listen Along (Private Rooms):** Host or join synchronized rooms via 6-character code or `mooziac://jam/<code>` link with host approvals, Queue-Only mode, Vote-Skip, and reactions.
- **Scrobbling:** Opt-in Last.fm and ListenBrainz scrobbling.
- **Offline & Local Playback:** Play local audio files (FLAC, ALAC, WAV, MP3, AAC, M4A) alongside your cloud library.
- **Zero Telemetry:** No analytics SDKs, trackers, or crash reporters — everything stays local-first.

### Platform-Specific Highlights

<table>
<tr>
<td width="33%" valign="top">

**macOS (Swift + AppKit)**
- Discreet menu bar Dynamic Island player
- 1mm trackpad edge volume slider with Taptic haptics & MultiTouch corner taps
- 4K YouTube video player with Apple VideoToolbox GPU decode (VP9, AV1, H.264)
- Native SponsorBlock & Smart Audio/Video Trimmer
- Drag & Drop instant local audio playback
- Native Discord Rich Presence via Unix socket

</td>
<td width="33%" valign="top">

**Windows (WinUI 3 + NAudio)**
- Installer (`Mooziac-Setup-win-x64.exe`) & standalone `Mooziac.exe` with system tray flyout
- Win2D waveforms, 4 themes, & Hero 3D lyrics
- 4K YouTube player with SponsorBlock, embedded uBlock Origin Lite, PiP, & Shorts window
- Smart Trimmer with `ffmpeg.exe` crop/fade export
- **Gamer & Streamer Mode:** OBS output files, WASAPI auto-ducking, sleep timer, & `Ctrl+Shift+T` instant 30s clip
- Discord Rich Presence via named pipe & SHA-256 self-updater

</td>
<td width="33%" valign="top">

**Android (Kotlin + Compose)**
- Native Jetpack Compose UI with liquid-glass styling & floating dock
- InnerTube-powered streaming, search, & Radio
- Built-in 10-band equalizer, crossfade (0–12s), gapless playback, & volume normalization via Media3
- **MooziTouch** floating mini-player overlay with Hero Mode lyrics/video, quick controls, & Bluetooth headset detection
- Multi-provider synchronized lyrics & offline audio caching
- Lightweight APKs (`arm64-v8a`, `armeabi-v7a`, & `universal`) with GitHub Releases updater

</td>
</tr>
</table>

---

## Why Mooziac?

Most desktop players are heavy Electron wrappers that bundle a full Chromium browser, devouring system resources and draining battery life. Mooziac is built natively for each OS:

| Feature | Mooziac (Native) | Web & Electron Wrappers |
| :--- | :--- | :--- |
| **Architecture** | **Swift (macOS) · WinUI 3 (Windows) · Compose (Android)** | Heavy Chromium + Node.js |
| **RAM Footprint** | **< 50 MB (macOS)** / lightweight native | 500 MB – 1.2+ GB |
| **YouTube 4K Video** | **Hardware GPU Decode + SponsorBlock** | High CPU in Browser / Electron |
| **Synchronized Lyrics** | **Real-time 3D Dynamic Lyrics Stage** | None or basic unsynced text |
| **Offline Audio** | **Lossless FLAC, WAV, MP3, AAC, M4A** | Cloud only |
| **Scrobbling** | **Built-in Last.fm & ListenBrainz** | Needs a third-party plugin |
| **Listen Together** | **Private synced rooms (No account needed)** | Paid subscription or extension |
| **Privacy & Telemetry** | **100% Local-First (Zero tracking SDKs)** | Extensive tracking |

---

## Download & Install

### macOS (`v1.3.2`)
1. Download [`Mooziac.dmg`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.dmg) or [`Mooziac.zip`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.zip) (or install via Homebrew: `brew install shirkeharsh/tap/mooziac`).
2. Open `Mooziac.dmg` and drag **Mooziac** into **Applications**.
3. If macOS Gatekeeper prompts on first launch, right-click `Mooziac.app` → **Open**, or run:
   ```bash
   xattr -cr /Applications/Mooziac.app
   ```

### Windows (`v1.0.2`)
1. Download [`Mooziac-Setup-win-x64.exe`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-Setup-win-x64.exe) (recommended installer) or [`Mooziac.exe`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.exe) (portable single-file) from [GitHub Releases](https://github.com/shirkeharsh/mooziac/releases/latest).
2. Run the installer or launch `Mooziac.exe` directly — no extra runtime setup required.

### Android (`v1.0.3`)
1. Download [`Mooziac-arm64-v8a.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-arm64-v8a.apk) (modern 64-bit devices), [`Mooziac-armeabi-v7a-32bit.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-armeabi-v7a-32bit.apk) (32-bit devices), or [`Mooziac-universal.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-universal.apk) from Releases.
2. Open the APK on your Android device (Android 8.0+) and allow installation from your browser or file manager.

**Auto-update with [Obtainium](https://github.com/ImranR98/Obtainium):**
- App source URL: `https://github.com/shirkeharsh/mooziac`
- APK Filter RegEx: `arm64-v8a\.apk$` (or `armeabi-v7a.*\.apk$` for 32-bit / `universal\.apk$` for universal)

---

## Shortcuts & Gestures (Desktop)

### macOS Trackpad Gestures
| Gesture & Region | Action |
| :--- | :--- |
| **Edge Slide** (Far-right 1mm border) | Smooth volume adjustment with tactile haptics |
| **Double Tap** (Bottom-right corner) | Next Track |
| **Triple Tap** (Bottom-right corner) | Previous Track |
| **Double Tap** (Bottom-left corner) | Play / Pause Toggle |
| **Scroll** (Over Menu Bar Icon) | Fast Volume Stepping |

### Keyboard Shortcuts (macOS & Windows)
| Action | macOS | Windows |
| :--- | :--- | :--- |
| **Play / Pause (Global)** | `Control + Option + Space` / `Cmd + Shift + Space` | Global Hotkey |
| **Next / Previous (Global)** | `Control + Option + Right/Left` | Global Hotkey |
| **Like Song** | `L` (in-app) / `Cmd + Shift + L` | In-app |
| **Instant 30s Clip (Gamer Mode)** | — | `Ctrl + Shift + T` |
| **Toggle Fullscreen (Video)** | `F` | `F` |
| **Toggle SponsorBlock (Video)** | `Cmd + Shift + S` | In-app |

---

## Building from Source

<details>
<summary><b>macOS (Swift 5.9+, Xcode 15+)</b></summary>

```bash
git clone https://github.com/shirkeharsh/mooziac.git
cd mooziac
swift test --parallel
./build_app.sh
```

</details>

<details>
<summary><b>Windows (.NET 8 / WinUI 3)</b></summary>

```powershell
git clone https://github.com/shirkeharsh/mooziac.git
cd mooziac
dotnet test Sources/WinMooziac/Mooziac.sln -c Release -p:Platform=x64
dotnet publish Sources/WinMooziac/Mooziac/Mooziac.csproj -c Release -r win-x64 -p:Platform=x64 --self-contained -p:PublishSingleFile=true -o publish
```

</details>

<details>
<summary><b>Android (Gradle, JDK 21)</b></summary>

```bash
git clone https://github.com/shirkeharsh/mooziac.git
cd mooziac/Sources/RoidMooziac
./gradlew :app:assembleRelease -Pmooziac.versionCode=1 -Pmooziac.versionName=1.0.0
```

</details>

---

## Security & Privacy

- **Zero Telemetry / Zero Tracking:** All playlists, cache, and history are stored locally in on-device SQLite databases with zero external analytics servers.
- **Hardened & Isolated:** macOS uses Apple's Hardened Runtime and isolated `WKWebsiteDataStore`; Windows encrypts scrobble tokens with DPAPI.
- **Opt-In Integrations:** Scrobbling (Last.fm / ListenBrainz) and Listen Along rooms only transmit data when you explicitly enable or join them.

---

## Deep Dive: Platform Architectures

<details>
<summary><b>macOS — Pure Swift 5.9 & AppKit (Zero Third-Party Dependencies)</b></summary>

- **Menu Bar Dynamic Island:** Discreet status-bar player with expanded preferences drawer, live audio waveforms, and drag-and-drop instant local audio playback (`FLAC`, `ALAC`, `WAV`, `MP3`, `AAC`, `M4A`).
- **Dual Audio Engine:** `AVFoundation` + `CoreAudio` volume hooks for lossless offline playback with loudness leveling and gapless transitions, paired with an isolated `WKWebView` bridge for YouTube Music.
- **4K YouTube Video Player:** Hardware-accelerated `VideoToolbox` decoding (`VP9`, `AV1`, `H.264`), native SponsorBlock auto-skipping, distraction-free focus mode, PiP, and edge-to-edge fullscreen (`F`).
- **Trackpad MultiTouch & Haptics:** Invisible 1mm right-edge trackpad volume slider with Taptic Engine feedback, corner-tap track controls, and global keyboard shortcuts.
- **Smart Audio & Video Trimmer:** Inline waveform trimmer in Hero Mode and video cut-point trimmer in YouTube Mode.
- **Integrations:** Native Discord Rich Presence via Unix domain socket, `yt-dlp` downloader with automatic tagging, and SQLite local caching.

</details>

<details>
<summary><b>Windows — WinUI 3, .NET 8 & NAudio (Standalone Single-File & Installer)</b></summary>

- **Unpackaged WinUI 3 Shell:** Single-file `Mooziac.exe` (`win-x64`) & `Mooziac-Setup-win-x64.exe` installer with system tray flyout (`H.NotifyIcon.WinUI`), single-instance protocol, and launch-at-login.
- **Audio & DSP Engine:** `NAudio` local playback with `-14 LUFS` loudness normalization, `250ms` cosine ramp, COM SMTC integration, global hotkeys, and `TagLibSharp` metadata tagging.
- **Dynamic Island & Win2D Visuals:** 4 themes, Win2D real-time waveforms, Hero 3D lyrics stage, and a 5-tier lyrics cascade with a no-focus transparent OSD bar (`WS_EX_NOACTIVATE | WS_EX_TRANSPARENT`).
- **4K YouTube & Shorts:** `WebView2` player with embedded `uBlockOriginLite`, Creator Whitelist, SponsorBlock, seekbar markers, Return YouTube Dislike, PiP (`360x203`), cinema dim, and a dedicated `ShortsWindow` (`316x617`).
- **Smart Trimmer:** `NAudio` DSP + YouTube Heatmap + `ffmpeg.exe` crop/fade export.
- **Gamer & Streamer Mode:** `StreamerModeService` (OBS text/art output files + WASAPI endpoint list), `AutoDuckService`, `SleepTimerService`, and `GamerModeService` (`Ctrl+Shift+T` instant 30s clip).
- **Integrations:** Discord Rich Presence via named pipe, DPAPI-encrypted Last.fm/ListenBrainz scrobbling with 14-day retry queue, WebSocket Listen Along rooms, and SHA-256 self-updater.

</details>

<details>
<summary><b>Android — Kotlin, Jetpack Compose & InnerTube (API 26+)</b></summary>

- **Modern Compose UI:** Liquid-glass inspired Jetpack Compose & Material 3 interface with `Haze` blur effects, `ComposeMeshGradient`, `Coil 3` artwork loading, and `Palette` dynamic theming.
- **InnerTube & Media3 Engine:** `core-innertube` module powered by `NewPipeExtractor` + `Ktor`/`OkHttp` for ad-free streaming, paired with AndroidX `Media3` (`ExoPlayer`, `MediaSession`, `Transformer`) for background playback and audio processing.
- **Multi-Provider Lyrics:** `core-lyrics` module supporting synchronized lyrics from LRCLIB, KuGou, BetterLyrics, and LyricsPlus.
- **Audio & Offline:** Built-in equalizer, offline audio caching, GitHub Releases self-updater, and split APKs (`arm64-v8a`, `armeabi-v7a`, and `universal`).

</details>

---

## Architecture & Project Structure

```text
mooziac/
├── .github/workflows/                        # CI pipelines (macOS & Windows)
├── assets/                                   # Shared README, banner6.png & platform screenshots
├── Resources/                                # macOS bundle assets, AppIcon, & Web Extensions
├── Package.swift                             # SwiftPM manifest (macOS 13+, Swift 5.9)
├── Mooziac.entitlements                      # macOS Hardened Runtime entitlements
├── build_app.sh                              # macOS Universal build & packaging pipeline
├── Sources/
│   ├── Mooziac/                              # macOS app (Swift 5.9 + AppKit)
│   │   ├── App/                              # AppDelegate, lifecycle, media keys
│   │   ├── Audio/                            # CoreAudio volume hooks, AVFoundation player
│   │   ├── Core/                             # NowPlaying, StatusItemManager
│   │   ├── Input/                            # MultiTouch gesture engine & shortcuts
│   │   ├── Managers/                         # SQLite3, YTMClient, ListenTogether, Trimmer, UpdateManager
│   │   ├── Models/                           # State, ListenTogether, TrimCutRecord
│   │   ├── Views/                            # Dynamic Island UI, Listen Along, Trimmer, Lyrics HUD
│   │   ├── Web/                              # WebKit bridge for YouTube Music
│   │   └── YouTube/                          # Native 4K YouTube video player subsystem
│   ├── WinMooziac/                           # Windows app (WinUI 3 + .NET 8 + NAudio)
│   │   ├── Mooziac.sln                       # Visual Studio / .NET solution
│   │   ├── installer/Mooziac.iss             # Inno Setup script (Mooziac-Setup-win-x64.exe)
│   │   ├── Mooziac/                          # Unpackaged WinUI 3 shell (win-x64)
│   │   └── Mooziac.Core/                     # Shared .NET core services & logic
│   └── RoidMooziac/                          # Android app (Kotlin + Jetpack Compose)
│       ├── build.gradle.kts                  # Root Gradle build configuration
│       ├── settings.gradle.kts               # Multi-module project settings
│       ├── app/                              # Compose UI, Media3 ExoPlayer, Equalizer, Updater
│       ├── core-innertube/                   # InnerTube API & NewPipeExtractor client
│       └── core-lyrics/                      # Multi-provider synchronized lyrics
├── Tests/
│   ├── MooziacTests/                         # Swift unit test suite
│   └── WinMooziacTests/                      # xUnit test suite
└── LICENSE                                   # GNU General Public License v3.0 (GPL-3.0)
```

---

## Support & Community

If you find Mooziac useful, please consider **starring the repository**!

[![Star History Chart](https://api.star-history.com/svg?repos=shirkeharsh/mooziac&type=Date)](https://star-history.com/#shirkeharsh/mooziac&Date)

- **Join the Community:** [Discord Server](https://discord.gg/hUYKMwc6pr)
- **Write Us (Help & Feedback):** [mooziac.pages.dev/support](https://mooziac.pages.dev/support)
- **Found a bug?** [Open an issue](https://github.com/shirkeharsh/mooziac/issues)
- **Official Website:** [mooziac.pages.dev](https://mooziac.pages.dev)

---

## Credits & Third-Party Attributions

Mooziac is licensed under the **GNU General Public License v3.0 (GPL-3.0)** and incorporates or adapts open-source software across its platforms:

### macOS
- **[yt-dlp](https://github.com/yt-dlp/yt-dlp)** (Unlicense) — Media downloading and metadata extraction
- **[SponsorBlock](https://github.com/ajayyy/SponsorBlock)**, **[LRCLIB](https://github.com/tranxuanthang/lrclib)**, **SimpMusic**, **NetEase**, **KuGou**, **lyrics.ovh**, & **SoundCloud oEmbed** — Community-powered segment skipping, synced lyrics, and playlist metadata

### Windows
- **[uBlock Origin Lite](https://github.com/uBlockOrigin/uBOL-home)** (GPL-3.0) — Embedded ad-blocking extension
- **[FFmpeg](https://github.com/FFmpeg/FFmpeg)** (LGPL / GPL) — Audio/video trimming and fade export
- **[TagLibSharp](https://github.com/mono/taglib-sharp)** (LGPL-2.1) — Audio metadata tagging
- **[NAudio](https://github.com/naudio/NAudio)** (MIT), **[WinUIEx](https://github.com/dotMorten/WinUIEx)** (Apache-2.0), **[H.NotifyIcon](https://github.com/HavenDV/H.NotifyIcon)** (MIT), **Microsoft.Data.Sqlite** (MIT), **Windows App SDK**, **WebView2**, & **[Win2D](https://github.com/microsoft/Win2D)**
- **[LRCLIB](https://github.com/tranxuanthang/lrclib)**, **[SimpMusic](https://github.com/maxrave-dev/SimpMusic)**, **NetEase**, **KuGou**, **lyrics.ovh**, & **SoundCloud oEmbed** — Synchronized lyrics fallbacks and playlist metadata

### Android
- **[NewPipeExtractor](https://github.com/TeamNewPipe/NewPipeExtractor)** (`TeamNewPipe/NewPipeExtractor`, GPL-3.0) — Stream extraction
- **InnerTube & Multi-Provider Lyrics Ecosystems** (GPL-3.0) — `core-innertube` and `core-lyrics` adapted from open-source YouTube Music clients including **[Metrolist](https://github.com/mostafaalagamy/Metrolist)**, **[InnerTune](https://github.com/z-huang/InnerTune)**, **[SimpMusic](https://github.com/maxrave-dev/SimpMusic)**, **Akai / Echo**, **BetterLyrics**, **LyricsPlus**, **[LRCLIB](https://github.com/tranxuanthang/lrclib)**, **NetEase**, **KuGou**, **lyrics.ovh**, and **SoundCloud oEmbed**
- **AndroidX Media3** (`ExoPlayer`, `MediaSession`, `Transformer`), **Jetpack Compose**, **Material 3**, **Palette**, **DataStore**, **Security-Crypto** (Apache-2.0)
- **[Haze](https://github.com/chrisbanes/haze)** (`chrisbanes/haze`), **[Coil 3](https://github.com/coil-kt/coil)**, **[OkHttp](https://github.com/square/okhttp)**, **[Ktor](https://github.com/ktorio/ktor)**, **[Timber](https://github.com/JakeWharton/timber)**, **Kotlinx Serialization / Coroutines** (Apache-2.0)
- **ComposeMeshGradient** (MIT / Apache-2.0)

---

## License & Disclaimer

- **License:** Distributed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE). Copyright (c) 2026 ThreeTen.
- **Disclaimer:** YouTube Music is a trademark of Google LLC. Mooziac is an independent open-source project and is not affiliated with, authorized, or endorsed by Google LLC.
