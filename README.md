<div align="center">

<a href="https://mooziac.pages.dev">
  <img src="assets/banner6.png" alt="Mooziac Banner" width="100%">
</a>

**The native, ad-free YouTube Music & 4K YouTube client for macOS, Windows, and Android.**
**Direct InnerTube streaming · No persistent WebView playback · Lossless Addons · Replay '26 · Zero telemetry.**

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
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.dmg"><img src="https://img.shields.io/badge/macOS-Mooziac.dmg-FA4059?style=for-the-badge&logo=apple&logoColor=white" height="36"></a>&nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.zip"><img src="https://img.shields.io/badge/macOS-Mooziac.zip-8B7BFF?style=for-the-badge&logo=zip&logoColor=white" height="36"></a>&nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-Setup-win-x64.exe"><img src="https://img.shields.io/badge/Windows-Installer-0078D6?style=for-the-badge&logo=windows&logoColor=white" height="36"></a>&nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.exe"><img src="https://img.shields.io/badge/Windows-Mooziac.exe-005A9E?style=for-the-badge&logo=windows&logoColor=white" height="36"></a>&nbsp;
  <a href="https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-universal.apk"><img src="https://img.shields.io/badge/Android-APK-3DDC84?style=for-the-badge&logo=android&logoColor=black" height="36"></a>
</p>

<p align="center">
  <a href="#why-no-webview">Why No WebView</a> •
  <a href="#platforms">Platforms</a> •
  <a href="#lossless-addons">Lossless Addons</a> •
  <a href="#features">Features</a> •
  <a href="#replay-26">Replay '26</a> •
  <a href="#installation">Install</a> •
  <a href="#legacy-webview-releases">Legacy WebView</a> •
  <a href="#building-from-source">Build</a>
</p>

</div>

---

## Why No WebView?

Older music wrappers (and early Mooziac builds) kept a hidden **WebKit / Chromium / WebView2** browser tab alive just to play audio. That meant hundreds of megabytes of RAM, idle JavaScript timers, slow seeks, and battery drain.

Modern Mooziac replaces continuous WebView playback with a **native InnerTube direct-streaming pipeline**:
- **macOS (`v2.0.0`):** Swift 5.9 + AppKit + `AVFoundation` + VideoToolbox (`~29 MB RSS`, `0.1% CPU` measured on the running native app process).
- **Windows (`v2.0.0`):** WinUI 3 + .NET 8 + `libmpv` + `NAudio` (native audio output, zero Chromium playback loop).
- **Android (`v2.0.0`):** Kotlin + Jetpack Compose + `Media3 / ExoPlayer` + HTTP/1.1 Range-verified progressive streaming.

> **Looking for the legacy WebView version?**
> Development on the WebView-based playback engine has **stopped**. If you specifically need the old WebView build, download a prior tagged release from [GitHub Releases](https://github.com/shirkeharsh/mooziac/releases).

---

## Platforms

| Platform | Version | Stack | Minimum OS | Downloads |
| :--- | :--- | :--- | :--- | :--- |
| **macOS** | `v2.0.0` | Swift 5.9, AppKit, AVFoundation, VideoToolbox, InnerTube | macOS 13.0+ (Universal `arm64` + `x86_64`) | `Mooziac.dmg`, `Mooziac.zip` |
| **Windows** | `v2.0.0` | WinUI 3, .NET 8, libmpv, NAudio, Win2D, InnerTube | Windows 10 / 11 (`x64`) | `Mooziac-Setup-win-x64.exe`, `Mooziac.exe` |
| **Android** | `v2.0.0` | Kotlin, Jetpack Compose, Media3, InnerTube | Android 8.0+ (API 26+) | `arm64-v8a`, `armeabi-v7a`, `universal` APKs |

---

## See Mooziac in Action

<p align="center">
  <img src="assets/gif.gif" alt="Mooziac macOS Interface" width="100%">
</p>

<table width="100%">
  <tr>
    <td width="50%" align="center"><img src="assets/android/android-home.jpg" alt="Android Home" width="260"><br><sub><i>Android — Home feed & adaptive glass UI</i></sub></td>
    <td width="50%" align="center"><img src="assets/android/android-foryou.jpg" alt="Android For You" width="260"><br><sub><i>Android — For You stage & floating dock</i></sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="assets/lyrics-heromode.png" alt="Hero Mode Dark" width="380"></td>
    <td width="50%" align="center"><img src="assets/white-heromode.png" alt="Hero Mode Light" width="380"></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="assets/blackplayer.png" alt="Compact Player Dark" width="380"></td>
    <td width="50%" align="center"><img src="assets/whiteplayer.png" alt="Compact Player Light" width="380"></td>
  </tr>
</table>

---

## Lossless Addons

Mooziac supports **multiple custom audio addons** across macOS, Windows, and Android so you can stream your own **FLAC, ALAC, WAV, or high-bitrate M4A** servers straight inside the player:

- **Multi-Addon Priority & Failover:** Enable multiple addon endpoints at once. Mooziac ranks candidates by quality, runs a **`4 MiB` HTTP `Range` pre-flight check** on lossless tracks, skips hosts that truncate responses (like misconfigured proxy workers), and falls back smoothly to the next healthy enabled addon — or full-length YouTube.
- **Honest Quality Readout:** Displays real computed bitrate (`kbps`), sample rate (`kHz`), bit depth, format, and active signal chain inside **Audio & Pipeline** — never fakes a lossless badge when falling back.
- **Opt-In JioSaavn Fallback (OFF by Default):** Disabled out of the box. Only queried when manually enabled in Settings and only used if enabled addons fail.
- **Self-Hosted Bridge:** Pair with any local or LAN HTTP server returning `Accept-Ranges: bytes` and HTTP `206 Partial Content` (see `tools/selfhosted_bridge.py`).

---

## Replay '26

- **Cache-First Preparation:** Computes your top tracks, top artists, minutes listened, peak month, and listening personality in the background before ever showing an entry point.
- **Animated Gift-Wrapped Mooziac Icon:**
  - **macOS:** Once ready, your **menu bar icon** drops in as a crisp gift-wrapped Mooziac icon. Click to unwrap instantly; right-click anytime to replay or share.
  - **Android:** Your **Home / For You** logo transforms into an animated gift-wrapped Mooziac icon until opened; long-press anytime to replay.
- **Single-Clock Motion & Haptics:** Every animation and haptic beat (`NSHapticFeedbackManager` on macOS Force Touch trackpads / `VibrationEffect` on Android) locks to one shared monotonic slide clock. Hold to pause freezes visuals and haptics together.
- **Fast Sharing:** Hardware VideoToolbox `1080×1920` H.264 MP4 export on macOS (cached on disk for instant AirDrop/Messages) and crisp 9:16 PNG card sharing on Android.

---

## Features

- **Native InnerTube Streaming:** Fast, ad-free audio & video resolution with multi-client rotation and automatic failover.
- **Liquid Glass UI & Light/Dark Themes:** Crisp Apple-neutral light (`CRYSTAL_GLASS`) and OLED dark aesthetics across Hub, Settings, Audio & Pipeline, and hold-to-switch Source menus.
- **Audio Effects & 10-Band EQ:** Preamp, Bass Boost, Reverb, Muffle, 8D Orbit, Speed, Pitch Shift/Link, instant presets (`Slowed + Reverb`, `8D Audio`, `Nightcore`, `Bass Boost`, `Lo-Fi Muffle`), and one-tap **Reset All**.
- **Synchronized Lyrics & Translation:** Line-by-line LRC lyrics with caching, 3D Hero Stage, and timestamp-preserving translation.
- **Listen Along (Private Rooms):** Synchronized group listening via 6-character code or `mooziac://jam/<code>` link with Queue-Only mode, Vote-Skip, and reactions.
- **Mooziac Connect & Cast:** Local Wi-Fi remote control & handoff between Android, macOS, and Windows (AES-256-GCM encrypted LAN protocol), plus Cast to TV/speakers.
- **Scrobbling & Imports:** Opt-in Last.fm & ListenBrainz scrobbling, Spotify & SoundCloud playlist import, and drag-and-drop local audio playback (`FLAC`, `MP3`, `WAV`, `M4A`, `OGG`, `OPUS`).
- **4K Video Stage & SponsorBlock:** Hardware-accelerated video playback with quality selection, fullscreen controls, and automatic sponsor skipping.
- **Zero Telemetry:** No analytics SDKs, no tracking beacons, no background ad frameworks.

---

## Installation

### macOS (Apple Silicon & Intel)
Download [Mooziac.dmg](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac.dmg) and drag **Mooziac** into `/Applications`, or via Homebrew:
```bash
brew install --cask shirkeharsh/tap/mooziac
```

### Windows 10 / 11 (`x64`)
Download [Mooziac-Setup-win-x64.exe](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-Setup-win-x64.exe) (installer) or standalone `Mooziac.exe`.

### Android 8.0+
Download [Mooziac-universal.apk](https://github.com/shirkeharsh/mooziac/releases/latest/download/Mooziac-universal.apk) (or the smaller `arm64-v8a` APK) from [Releases](https://github.com/shirkeharsh/mooziac/releases/latest).

---

## Legacy WebView Releases

Development on the old WebView/WebKit-based playback path has officially stopped. If you need an older build that used embedded WebView playback, browse archived tags at **[github.com/shirkeharsh/mooziac/releases](https://github.com/shirkeharsh/mooziac/releases)**.

---

## Building from Source

### macOS (`Sources/Mooziac/`)
```bash
./build_app.sh
```
Produces a Universal (`arm64` + `x86_64`) `/Applications/Mooziac.app`.

### Android (`Sources/RoidMooziac/`)
```bash
cd Sources/RoidMooziac
./gradlew :app:assembleRelease
```

### Windows (`Sources/WinMooziac/`)
```powershell
dotnet build Sources/WinMooziac/Mooziac/Mooziac.csproj -c Release -r win-x64
```

---

## License

Licensed under **GPLv3** — see [LICENSE](LICENSE). Read [CHANGELOG.md](CHANGELOG.md) for full release notes and [SECURITY.md](SECURITY.md) for security reporting.
