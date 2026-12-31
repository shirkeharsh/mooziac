<div align="center">

<a href="https://mooziac.pages.dev">
  <img src="assets/banner6.png" alt="Mooziac Banner" width="100%">
</a>

**The native, ad-free YouTube Music & 4K YouTube client for macOS, Windows, and Android.**
**Direct InnerTube streaming · No persistent WebView playback · Lossless Addons · Zero telemetry.**

<p align="center">
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/shirkeharsh/mooziac?display_name=release&style=for-the-badge&color=fa4059"></a>
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest"><img alt="GitHub Downloads" src="https://img.shields.io/github/downloads/shirkeharsh/mooziac/total?style=for-the-badge&label=DOWNLOADS&color=30d158"></a>
  <a href="https://github.com/shirkeharsh/mooziac/stargazers"><img alt="GitHub Stars" src="https://img.shields.io/github/stars/shirkeharsh/mooziac?style=for-the-badge&color=8b7bff"></a>
  <a href="https://mooziac.pages.dev"><img alt="Website" src="https://img.shields.io/badge/WEBSITE-mooziac-fa4059?style=for-the-badge&logo=safari&logoColor=white"></a>
  <a href="https://discord.gg/hUYKMwc6pr"><img alt="Discord" src="https://img.shields.io/badge/Discord-Join%20Server-5865F2?style=for-the-badge&logo=discord&logoColor=white"></a>
  <a href="https://www.youtube.com/@threetenmooziac"><img alt="YouTube" src="https://img.shields.io/badge/YouTube-Subscribe-FF0000?style=for-the-badge&logo=youtube&logoColor=white"></a>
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

**Mooziac `v2.0.1`** delivers a native, ultra-lightweight home for YouTube Music, Hi-Res Lossless Addons, and 4K YouTube videos — built natively for every platform with **Swift + AppKit** on macOS, **WinUI 3 + libmpv + NAudio** on Windows, and **Kotlin + Jetpack Compose + Media3** on Android. Direct **InnerTube** streaming eliminates persistent WebView audio playback, bringing ~29 MB RAM usage, synchronized 3D lyrics with translation, **10-Band EQ & Audio Effects** (`Slowed + Reverb`, `8D Audio`, `Bass Boost`), private **Listen Along** rooms, **Mooziac Connect** LAN remote control, **Smart Audio/Video Trimmer**, **SponsorBlock**, **Spotify & SoundCloud playlist import**, **Discord Rich Presence**, **Gamer & Streamer Mode**, and zero telemetry.

<p align="center">
  <a href="#platforms-at-a-glance">Platforms</a> •
  <a href="#why-no-webview">Why No WebView</a> •
  <a href="#screenshots">Screenshots</a> •
  <a href="#lossless-addons">Lossless Addons</a> •
  <a href="#features">Features</a> •
  <a href="#download--install">Install</a> •
  <a href="#shortcuts--gestures-desktop">Shortcuts</a> •
  <a href="#building-from-source">Build</a> •
  <a href="#architecture--project-structure">Structure</a> •
  <a href="#support--community">Star History</a>
</p>

</div>

---

## Platforms at a Glance

| Platform | Version | Tech Stack | Minimum OS | Distribution |
| :--- | :--- | :--- | :--- | :--- |
| **macOS** | `v2.0.1` | Swift 5.9, AppKit, AVFoundation, Metal, VideoToolbox, InnerTube | macOS 13.0+ (Universal `arm64` + `x86_64`) | `Mooziac.dmg`, `Mooziac.zip`, Homebrew Cask |
| **Windows** | `v2.0.1` | WinUI 3, .NET 8, `libmpv`, NAudio, Win2D, InnerTube | Windows 10 / 11 (`win-x64`) | `Mooziac-Setup-win-x64.exe` & Standalone `Mooziac.exe` |
| **Android** | `v2.0.1` | Kotlin, Jetpack Compose, OpenGL ES, Media3, InnerTube | Android 8.0+ (API 26+) | `arm64-v8a`, `armeabi-v7a`, & `universal` APKs |

---

## Why No WebView?

Older desktop music wrappers — and early Mooziac `v1.x` releases — kept a hidden **WebKit / Chromium / WebView2** browser process alive continuously just to play audio. That meant hundreds of megabytes of RAM, idle JavaScript timers, sluggish seeking, and battery drain.

Starting with **`v2.0.0`**, Mooziac replaces continuous WebView audio playback with a **native InnerTube direct-streaming pipeline**:
- **macOS (`v2.0.0`):** Swift 5.9 + AppKit + `AVFoundation` + VideoToolbox (`~29–30 MB RSS`, `0.1% CPU` measured on the running native app). Optional sign-in uses an isolated token bridge without running a persistent playback tab.
- **Windows (`v2.0.0`):** WinUI 3 + .NET 8 + `libmpv` + `NAudio` native audio pipeline (zero persistent Chromium playback loop; WebView2 is reserved only for optional login and embedded Shorts/YouTube views).
- **Android (`v2.0.0`):** Kotlin + Jetpack Compose + `Media3 / ExoPlayer` with HTTP/1.1 Range-verified progressive streaming and multi-client failover.

> **Looking for the legacy WebView version (macOS & Windows)?**
> Development on the WebView-based playback engine has officially **stopped**. If you specifically need the old WebView build for **macOS or Windows**, download the final legacy WebView release **[`v1.3.3`](https://github.com/shirkeharsh/mooziac/releases/tag/v1.3.3)** (or earlier tags on [GitHub Releases](https://github.com/shirkeharsh/mooziac/releases)).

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
      <br><sub><i>Hero Mode — 3D Dynamic Lyrics (OLED Dark)</i></sub>
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/white-heromode.png" alt="Mooziac 3D Dynamic Lyrics Hero Mode Clean Light" width="100%" style="max-width: 390px;">
      <br><sub><i>Hero Mode — 3D Dynamic Lyrics (Crystal Glass Light)</i></sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="middle">
      <img src="assets/blackplayer.png" alt="Mooziac Compact Player OLED Dark" width="100%" style="max-width: 390px;">
      <br><sub><i>Compact Dynamic Island Player (OLED Dark)</i></sub>
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/whiteplayer.png" alt="Mooziac Compact Player Clean Light" width="100%" style="max-width: 390px;">
      <br><sub><i>Compact Dynamic Island Player (Clean Light)</i></sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="middle">
      <img src="assets/whiteexpandedplayer.png" alt="Mooziac Expanded Player Controls" width="100%" style="max-width: 390px;">
      <br><sub><i>Expanded Player with Queue & Preferences</i></sub>
    </td>
    <td width="50%" align="center" valign="middle">
      <img src="assets/youtube.png" alt="Mooziac Native 4K YouTube Player" width="100%" style="max-width: 390px;">
      <br><sub><i>Native 4K YouTube Video Player with SponsorBlock</i></sub>
    </td>
  </tr>
</table>

---

## Lossless Addons

Mooziac supports **multiple custom audio addons** across macOS, Windows, and Android so you can stream your own **FLAC, ALAC, WAV, or high-bitrate M4A** servers seamlessly inside the player:

- **Multi-Addon Priority & Failover:** Enable multiple addon endpoints at once and switch sources on the fly. Mooziac ranks candidates by quality, runs a **`4 MiB` HTTP `Range` pre-flight check** on lossless tracks to detect truncated or capped proxy responses before tracks cut off, and automatically fails over to the next healthy enabled addon — or full-length YouTube.
- **Audio & Pipeline Screen (Honest Quality Readout):** Displays real computed bitrate (`kbps`), sample rate (`kHz`), bit depth, container/codec, and the active signal chain (`Source → Decoder → Resampler → DSP → Output`). Never displays a fake lossless badge after falling back.
- **Instant Source Switching & Presets:** Tap and hold the quality badge or source selector for Liquid Glass haptic menus to jump between YouTube, enabled addons, and audio effect presets.
- **Opt-In JioSaavn Fallback:** Disabled by default. Only queried when explicitly turned on in Settings and only used if enabled addons fail.
- **Self-Hosted Bridge:** Pair with any local or LAN HTTP server returning `Accept-Ranges: bytes` and HTTP `206 Partial Content` (see [`tools/selfhosted_bridge.py`](tools/selfhosted_bridge.py)).

---

## Features

### Core Cross-Platform Experience
- **Direct InnerTube Audio Streaming:** Fast, ad-free playback without keeping a heavy browser tab alive.
- **Multi-Addon Lossless FLAC Support:** Bring your own Hi-Res audio servers with pre-flight Range verification and seamless failover.
- **Real-Time Synchronized Lyrics:** Line-by-line LRC lyrics via LRCLib, SimpMusic, KuGou, NetEase, BetterLyrics, and LyricsPlus with local caching and timestamp-preserving translation.
- **Audio Effects & 10-Band EQ:** Preamp, Bass Boost, Reverb, Muffle, 8D Orbit, Speed, Pitch Shift/Link, instant presets (`Slowed + Reverb`, `8D Audio`, `Nightcore`, `Bass Boost`, `Lo-Fi Muffle`), and one-tap **Reset All**.
- **Listen Along (Private Rooms):** Host or join synchronized rooms via 6-character code or `mooziac://jam/<code>` link with host approvals, Queue-Only mode, Vote-Skip, and live emoji reactions.
- **Mooziac Connect & Cast:** Local Wi-Fi remote control and playback handoff between Android, macOS, and Windows (AES-256-GCM encrypted LAN protocol), plus Cast to TVs and speakers.
- **Scrobbling & Playlist Imports:** Opt-in Last.fm and ListenBrainz scrobbling, plus Spotify and SoundCloud playlist imports.
- **Offline & Local Playback:** Play local audio files (`FLAC`, `ALAC`, `WAV`, `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`) alongside your cloud library.
- **Liquid Glass UI & True Light/Dark Themes:** Crisp Crystal Glass light and OLED dark themes across Hub, Settings, Audio & Pipeline, and context menus.
- **Zero Telemetry:** No analytics SDKs, trackers, or crash reporters — everything stays local-first.

### Platform-Specific Highlights

<table>
<tr>
<td width="33%" valign="top">

**macOS (`v2.0.1` · Swift + AppKit)**
- Discreet menu bar Dynamic Island player (`~29–30 MB RSS`)
- Native **InnerTube** + **AVFoundation** engine + **Mooziac Hub**
- **Audio & Pipeline** readout, 10-band EQ & DSP effects (`Slowed + Reverb`, `8D Audio`, `Muffle`)
- 1mm trackpad edge volume slider with Taptic haptics & MultiTouch corner taps
- 4K YouTube video player with Apple VideoToolbox GPU decode (`VP9`, `AV1`, `H.264`)
- Native **SponsorBlock**, **uBlock Origin Lite** & **Smart Audio/Video Trimmer**
- Drag & Drop instant local audio playback (`FLAC`, `ALAC`, `WAV`, `MP3`, `CUE`)
- **Mooziac Connect**, Discord Rich Presence & Last.fm / ListenBrainz scrobbling

</td>
<td width="33%" valign="top">

**Windows (`v2.0.1` · WinUI 3 + libmpv)**
- Installer (`Mooziac-Setup-win-x64.exe`) & standalone `Mooziac.exe` with system tray flyout
- Native **`libmpv` + `NAudio`** audio engine & **Mooziac Hub**
- Win2D waveforms, 4 themes, & Hero 3D lyrics
- 4K YouTube player with SponsorBlock, embedded uBlock Origin Lite, PiP, & Shorts window
- Smart Trimmer with `ffmpeg.exe` crop/fade export
- **Gamer & Streamer Mode:** OBS output files, WASAPI auto-ducking, sleep timer, & `Ctrl+Shift+T` instant 30s clip
- Discord Rich Presence via named pipe & SHA-256 self-updater

</td>
<td width="33%" valign="top">

**Android (`v2.0.1` · Kotlin + Compose)**
- Native Jetpack Compose UI with Liquid Glass panels, capsule controls & floating dock
- InnerTube-powered streaming, search, Radio & **Multi-Addon Hi-Res FLAC** failover
- **Mooziac Connect** encrypted LAN remote control, handoff & **Chromecast** casting
- **Audio & Pipeline** readout, 10-band EQ, `Slowed + Reverb`, `8D Audio`, `Muffle`, crossfade & gapless playback
- **Spotify & SoundCloud** playlist import, synced lyrics & live translation
- **MooziTouch** floating mini-player overlay with Hero Mode lyrics/video & Bluetooth device icons
- Split APKs (`arm64-v8a`, `armeabi-v7a`, & `universal`) with GitHub Releases auto-updater

</td>
</tr>
</table>

---

## Why Mooziac?

Most desktop players are heavy Electron wrappers that bundle a full Chromium browser, devouring system resources and draining battery life. Mooziac is built natively for each OS:

| Feature | Mooziac `v2.0.1` (Native) | Web & Electron Wrappers |
| :--- | :--- | :--- |
| **Architecture** | **Swift (macOS) · WinUI 3 + libmpv (Windows) · Compose (Android)** | Heavy Chromium + Node.js |
| **Audio Engine** | **Direct InnerTube + AVFoundation / libmpv / Media3** | Hidden browser tab |
| **RAM Footprint** | **~29–30 MB (macOS)** / lightweight native | 500 MB – 1.2+ GB |
| **Lossless Addons** | **Multi-addon FLAC/ALAC/WAV with Range check & failover** | Not supported |
| **Audio Effects & EQ** | **10-band EQ, Slowed + Reverb, 8D Audio, Muffle, Speed/Pitch** | None or basic web EQ |
| **Remote Control & Cast** | **Mooziac Connect (LAN handoff) + Chromecast / speakers** | Cloud-only or none |
| **Smart Trimmer** | **Waveform audio & video cuts with `ffmpeg` fade export** | None |
| **Gamer & Streamer Mode** | **OBS text/art outputs, WASAPI auto-duck & 30s clip** | None |
| **YouTube 4K Video** | **Hardware GPU Decode + SponsorBlock** | High CPU in Browser / Electron |
| **Synchronized Lyrics** | **Real-time 3D Dynamic Lyrics Stage + Translation** | None or basic unsynced text |
| **Offline Audio** | **Lossless FLAC, ALAC, WAV, MP3, AAC, M4A** | Cloud only |
| **Scrobbling** | **Built-in Last.fm & ListenBrainz** | Needs a third-party plugin |
| **Listen Together** | **Private synced rooms (No account needed)** | Paid subscription or extension |
| **Privacy & Telemetry** | **100% Local-First (Zero tracking SDKs)** | Extensive tracking |

---

## Download & Install

### macOS (`v2.0.1`)
1. Download [`Mooziac.dmg`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.dmg) or [`Mooziac.zip`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.zip) (or install via Homebrew: `brew install --cask shirkeharsh/tap/mooziac`).
2. Open `Mooziac.dmg` and drag **Mooziac** into **Applications**.
3. If macOS Gatekeeper prompts on first launch, right-click `Mooziac.app` → **Open**, or run:
   ```bash
   xattr -cr /Applications/Mooziac.app
   ```

### Windows (`v2.0.1`)
1. Download [`Mooziac-Setup-win-x64.exe`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-Setup-win-x64.exe) (recommended installer) or [`Mooziac.exe`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.exe) (portable single-file) from [GitHub Releases](https://github.com/shirkeharsh/mooziac/releases/latest).
2. Run the installer or launch `Mooziac.exe` directly — no extra runtime setup required.

### Android (`v2.0.1`)
1. Download [`Mooziac-arm64-v8a.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-arm64-v8a.apk) (modern 64-bit devices), [`Mooziac-armeabi-v7a-32bit.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-armeabi-v7a-32bit.apk) (32-bit devices), or [`Mooziac-universal.apk`](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-universal.apk) from Releases.
2. Open the APK on your Android device (Android 8.0+) and allow installation from your browser or file manager.

**Auto-update with [Obtainium](https://github.com/ImranR98/Obtainium):**
- App source URL: `https://github.com/shirkeharsh/mooziac`
- APK Filter RegEx: `arm64-v8a\.apk$` (or `armeabi-v7a.*\.apk$` for 32-bit / `universal\.apk$` for universal)

### Legacy WebView Releases (macOS & Windows)
Development on the old WebView/WebKit-based playback path has stopped. For the final **macOS** (`Mooziac.dmg` / `Mooziac.zip`) and **Windows** (`Mooziac-Setup-win-x64.exe` / `Mooziac.exe`) WebView build, use **[`v1.3.3`](https://github.com/shirkeharsh/mooziac/releases/tag/v1.3.3)** (or browse earlier archived tags at **[github.com/shirkeharsh/mooziac/releases](https://github.com/shirkeharsh/mooziac/releases)**).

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

Produces a Universal (`arm64` + `x86_64`) `Mooziac.app`, `dist/Mooziac.dmg`, and `dist/Mooziac.zip`.

</details>

<details>
<summary><b>Windows (.NET 8 / WinUI 3)</b></summary>

```powershell
git clone https://github.com/shirkeharsh/mooziac.git
cd mooziac
dotnet test Sources/WinMooziac/Mooziac.sln -c Release -p:Platform=x64
dotnet publish Sources/WinMooziac/Mooziac/Mooziac.csproj -c Release -r win-x64 -p:Platform=x64 --self-contained -p:PublishSingleFile=true -o publish
```

> Official Windows releases are built automatically via GitHub Actions (`.github/workflows/windows-build.yml`), which bundles `libmpv-2.dll` and packages `Mooziac-Setup-win-x64.exe` with Inno Setup.

</details>

<details>
<summary><b>Android (Gradle, JDK 21)</b></summary>

```bash
git clone https://github.com/shirkeharsh/mooziac.git
cd mooziac/Sources/RoidMooziac
./gradlew :app:assembleRelease -Pmooziac.versionCode=11 -Pmooziac.versionName=2.0.1
```

Produces signed split APKs (`arm64-v8a`, `armeabi-v7a`, and `universal`) under `app/build/outputs/apk/release/`.

</details>

---

## Security & Privacy

- **Zero Telemetry / Zero Tracking:** All playlists, cache, preferences, and listening history are stored locally in on-device SQLite databases / DataStore with zero external analytics servers.
- **No Unnecessary Folder Prompts:** Mooziac keeps all caches and audio data strictly inside its own app data directory — never silently scans your Desktop or Downloads folders.
- **Hardened & Encrypted:** macOS uses Apple's Hardened Runtime; Windows encrypts scrobble tokens with DPAPI; **Mooziac Connect** LAN remote control uses AES-256-GCM encryption.
- **Opt-In Integrations:** Scrobbling (Last.fm / ListenBrainz), JioSaavn fallback, custom Lossless Addons, and Listen Along rooms only send traffic when you explicitly enable or join them.

---

## Deep Dive: Platform Architectures

<details>
<summary><b>macOS — Pure Swift 5.9, AppKit & Metal (Zero Third-Party Dependencies)</b></summary>

- **Menu Bar Dynamic Island & Hub:** Discreet status-bar player (`~29–30 MB RSS`) with expanded Liquid Glass Hub (`LiquidGlassDockWindowController`), live audio waveforms, and drag-and-drop instant local playback (`FLAC`, `ALAC`, `WAV`, `MP3`, `AAC`, `M4A`, `CUE`).
- **Native InnerTube Audio Bridge:** Direct InnerTube stream resolution and multi-addon Hi-Res failover (`BridgePlayerEngine`) paired with `AVFoundation`, `CoreAudio` volume hooks, loudness leveling, crossfade, and gapless transitions.
- **Audio Effects & 10-Band EQ:** Real-time DSP processing with Preamp, Bass Boost, Reverb, Muffle, 8D Orbit, Speed, Pitch Shift/Link, presets, and one-tap Reset All.
- **4K YouTube Video Player:** Hardware-accelerated `VideoToolbox` decoding (`VP9`, `AV1`, `H.264`), native SponsorBlock auto-skipping, distraction-free focus mode, PiP, and edge-to-edge fullscreen (`F`).
- **Trackpad MultiTouch & Haptics:** Invisible 1mm right-edge trackpad volume slider with Taptic Engine feedback, corner-tap track controls, and global keyboard shortcuts.
- **Smart Audio & Video Trimmer:** Inline waveform trimmer in Hero Mode and video cut-point trimmer in YouTube Mode.
- **Integrations:** Native Discord Rich Presence via Unix domain socket, **Mooziac Connect** LAN server, Cast support, `yt-dlp` downloader, and SQLite local caching.

</details>

<details>
<summary><b>Windows — WinUI 3, .NET 8, libmpv & NAudio (Standalone Single-File & Installer)</b></summary>

- **Unpackaged WinUI 3 Shell:** Single-file `Mooziac.exe` (`win-x64`) & `Mooziac-Setup-win-x64.exe` installer with system tray flyout (`H.NotifyIcon.WinUI`), single-instance protocol, clean restored icons, and launch-at-login.
- **Native Audio & DSP Engine:** `libmpv-2.dll` + `NAudio` playback pipeline with `-14 LUFS` loudness normalization, `250ms` cosine ramp, COM SMTC integration, global hotkeys, and `TagLibSharp` metadata tagging.
- **Dynamic Island, Hub & Win2D Visuals:** 4 themes, Win2D real-time waveforms, Hero 3D lyrics stage, and a 5-tier lyrics cascade with a no-focus transparent OSD bar (`WS_EX_NOACTIVATE | WS_EX_TRANSPARENT`).
- **4K YouTube & Shorts:** `WebView2` player (used only for optional login, YouTube video, and Shorts) with embedded `uBlockOriginLite`, Creator Whitelist, SponsorBlock, seekbar markers, Return YouTube Dislike, PiP (`360x203`), cinema dim, and a dedicated `ShortsWindow` (`316x617`).
- **Smart Trimmer:** `NAudio` DSP + YouTube Heatmap + `ffmpeg.exe` crop/fade export.
- **Gamer & Streamer Mode:** `StreamerModeService` (OBS text/art output files + WASAPI endpoint list), `AutoDuckService`, `SleepTimerService`, and `GamerModeService` (`Ctrl+Shift+T` instant 30s clip).
- **Integrations:** Discord Rich Presence via named pipe, DPAPI-encrypted Last.fm/ListenBrainz scrobbling with 14-day retry queue, WebSocket Listen Along rooms, **Mooziac Connect** LAN server, and SHA-256 self-updater.

</details>

<details>
<summary><b>Android — Kotlin, Jetpack Compose, OpenGL ES & InnerTube (API 26+)</b></summary>

- **Modern Liquid Glass Compose UI:** Material 3 & Jetpack Compose interface with `Haze` blur, `ComposeMeshGradient`, `Coil 3` artwork loading, `Palette` dynamic theming, capsule bottom controls, and light/dark readability tuning.
- **InnerTube, Lossless Addons & Media3 Engine:** `core-innertube` module powered by `NewPipeExtractor` + `Ktor`/`OkHttp` for ad-free streaming, paired with AndroidX `Media3` (`ExoPlayer`, `MediaSession`, `Transformer`), multi-addon HTTP `Range` pre-flight failover, and honest **Audio & Pipeline** telemetry.
- **Mooziac Connect & Chromecast:** AES-256-GCM encrypted LAN remote control and playback handoff between Android, macOS, and Windows, plus Chromecast discovery with local LAN streaming proxy.
- **Multi-Provider Lyrics & Translation:** `core-lyrics` module supporting synchronized lyrics from LRCLIB, KuGou, BetterLyrics, and LyricsPlus.
- **Audio Effects & Offline:** 10-band EQ, Reverb, Muffle, 8D Orbit, Speed, Pitch Shift, instant presets, one-tap Reset All, offline audio caching, **Mooziac Connect** LAN remote control, GitHub Releases updater, and split APKs (`arm64-v8a`, `armeabi-v7a`, and `universal`).

</details>

---

## Architecture & Project Structure

```text
mooziac/
├── .github/workflows/                        # CI pipelines (macOS Universal & Windows libmpv builds)
├── assets/                                   # README banner, GIF, & macOS/Android screenshots
│   └── android/                              # Android Home & For You screenshots
├── docs/                                     # Technical guides & release documentation
├── mooziac-jam-worker/                       # Cloudflare Worker relay for Listen Along rooms
├── mooziac-site/                             # Official website (mooziac.pages.dev)
├── Resources/                                # macOS bundle assets, AppIcon & Web Extensions
├── tools/
│   └── selfhosted_bridge.py                  # Reference LAN Range-capable lossless audio bridge
├── Package.swift                             # SwiftPM manifest (macOS 13+, Swift 5.9)
├── Mooziac.entitlements                      # macOS Hardened Runtime entitlements
├── build_app.sh                              # macOS Universal build & DMG/ZIP packaging pipeline
├── Sources/
│   ├── Mooziac/                              # macOS app (Swift 5.9 + AppKit + Metal)
│   │   ├── App/                              # AppDelegate, lifecycle, media keys, NewYearGreetingNotifier
│   │   ├── Audio/                            # CoreAudio volume hooks, AVFoundation & DSP player
│   │   ├── Bridge/                           # Native InnerTube engine, BridgePlayerEngine & Liquid Glass Hub
│   │   ├── Cast/                             # Cast discovery & playback integration
│   │   ├── Connect/                          # Encrypted LAN Mooziac Connect server
│   │   ├── Core/                             # NowPlaying, StatusItemManager & context menus
│   │   ├── Input/                            # MultiTouch gesture engine & global shortcuts
│   │   ├── Managers/                         # SQLite3, YTMClient, ListenTogether, RatingPrompt, UpdateManager
│   │   ├── Models/                           # State, ListenTogether, TrimCutRecord
│   │   ├── Resources/                        # Embedded Swift target resources
│   │   ├── Support/                          # Shared logging & utility helpers
│   │   ├── Views/                            # Dynamic Island UI, Listen Along, Trimmer, Lyrics HUD, Prompts
│   │   ├── Web/                              # Optional WebKit token/sign-in bridge
│   │   └── YouTube/                          # Native 4K YouTube video player subsystem
│   ├── WinMooziac/                           # Windows app (WinUI 3 + .NET 8 + libmpv + NAudio)
│   │   ├── Mooziac.sln                       # Visual Studio / .NET solution
│   │   ├── installer/Mooziac.iss             # Inno Setup script (Mooziac-Setup-win-x64.exe)
│   │   ├── Mooziac/                          # Unpackaged WinUI 3 shell, Hub, Tray, Settings & Connect
│   │   └── Mooziac.Core/                     # Shared .NET core services, updates & logic
│   └── RoidMooziac/                          # Android app (Kotlin + Jetpack Compose + OpenGL ES)
│       ├── build.gradle.kts                  # Root Gradle build configuration
│       ├── settings.gradle.kts               # Multi-module project settings
│       ├── app/                              # Compose UI, Media3, DSP, Audio Pipeline, Connect, Updater
│       │   └── src/main/java/app/mooziac/
│       │       ├── core/                     # Playback, addons, greeting notifier, storage & sync
│       │       └── ui/                       # Liquid Glass screens, Home, For You, Settings & Player
│       ├── core-innertube/                   # InnerTube API & NewPipeExtractor client
│       └── core-lyrics/                      # Multi-provider synchronized lyrics & translation
├── Tests/
│   ├── MooziacTests/                         # Swift unit test suite
│   └── WinMooziacTests/                      # xUnit test suite
├── CHANGELOG.md                              # Full release changelog
├── SECURITY.md                               # Vulnerability reporting policy
└── LICENSE                                   # GNU General Public License v3.0 (GPL-3.0)
```

---

## Frequently Asked Questions (FAQ)

<details>
<summary><b>What is the best native YouTube Music desktop app for Mac and Windows without Electron?</b></summary>

Mooziac is built natively with **Swift + AppKit** on macOS (`~29–30 MB RSS`) and **WinUI 3 + `libmpv` + `NAudio`** on Windows. Starting with `v2.0.0`, continuous WebView/Chromium audio playback is gone — music streams directly via InnerTube and native OS audio pipelines.

</details>

<details>
<summary><b>Does Mooziac support lossless FLAC / Hi-Res audio?</b></summary>

Yes. You can connect one or more custom **Lossless Addon** servers (FLAC, ALAC, WAV, M4A) with automatic HTTP `Range` pre-flight verification and failover, plus full offline playback for local lossless files and CUE sheets.

</details>

<details>
<summary><b>How does Listen Along (synchronized group listening) work?</b></summary>

Create or join a private room with a 6-character code or `mooziac://jam/<code>` link — no account required. Play together across macOS, Windows, and Android with Vote-Skip, Queue-Only mode, host approvals, and emoji reactions.

</details>

<details>
<summary><b>Can I import playlists from Spotify or SoundCloud?</b></summary>

Yes. Mooziac supports importing playlists from Spotify and SoundCloud, plus optional Last.fm and ListenBrainz scrobbling.

</details>

<details>
<summary><b>Where can I download the older WebView version for macOS or Windows?</b></summary>

Development on the old WebView playback path has ended. The final legacy WebView build for both macOS and Windows is **[`v1.3.3`](https://github.com/shirkeharsh/mooziac/releases/tag/v1.3.3)**.

</details>

<details>
<summary><b>Is Mooziac free, open source, and private?</b></summary>

Yes — 100% free and open source under the **GNU General Public License v3.0 (GPL-3.0)** with zero telemetry SDKs, zero ads, and local-first storage.

</details>

---

## Support & Community

If you find Mooziac useful, please consider **starring the repository**!

[![Star History Chart](https://api.star-history.com/svg?repos=shirkeharsh/mooziac&type=Date)](https://star-history.com/#shirkeharsh/mooziac&Date)

- **Subscribe on YouTube:** [@threetenmooziac](https://www.youtube.com/@threetenmooziac)
- **Join the Community:** [Discord Server](https://discord.gg/hUYKMwc6pr)
- **Buy Me a Coffee:** [buymeacoffee.com/shirkeharsh](https://buymeacoffee.com/shirkeharsh)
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
- **[mpv / libmpv](https://github.com/mpv-player/mpv)** (GPL / LGPL) — Native high-quality audio & stream playback engine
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
- **Changelog & Security:** See [CHANGELOG.md](CHANGELOG.md) for full release notes and [SECURITY.md](SECURITY.md) for security reporting.
- **Disclaimer:** YouTube Music is a trademark of Google LLC. Mooziac is an independent open-source project and is not affiliated with, authorized, or endorsed by Google LLC.
