# Mooziac Settings Roadmap

All missing settings from major music players (Spotify, Apple Music, YouTube Music, Poweramp), mapped cleanly onto Mooziac's existing `SettingsPage` structure **without cluttering or breaking the current UI**.

## Design Rule (Zero UI Clutter)
- **No new 1-item sections** and **no extra rows on the top-level Settings screen**.
- Every new item lives inside an existing `SettingsPage` tab (`Playback`, `Appearance`, `Data & Storage`, `Account & Sync`, `Performance`).
- Use consistent trailing indicators:
  - **Toggle (`Switch`)** → instant on/off
  - **Chevron (`>`)** → opens a sub-sheet/dialog
  - **Value + Chevron** → picks from a list

---

## 1. Audio & Playback (`SettingsPage.PLAYBACK`)

| Setting | Control | Default | Notes |
| --- | --- | --- | --- |
| **Crossfade** | Slider (`0–12s`) | `0s` (off) | Smooth overlap between consecutive tracks |
| **Gapless playback** | Toggle | `On` | Zero silence between album/live tracks |
| **Volume normalization / ReplayGain** | Toggle + mode picker (`Off` / `Track` / `Album`) | `Off` | Balances loudness across tracks |
| **Playback speed & pitch** | Sheet (`0.5× – 2.0×`, lock pitch toggle) | `1.0×` | Global or per-track |
| **Mono audio** | Toggle | `Off` | Combines stereo channels for single-ear listening |
| **L/R audio balance** | Slider (`-1.0` to `+1.0`) | `0.0` (center) | Helpful for asymmetrical headphones |
| **Resume on Bluetooth / headset connect** | Toggle | `Off` | Auto-resumes last track when audio output connects |
| **Pause on disconnect** | Toggle | `On` | Pauses immediately when headphones unplug/disconnect |

## 2. Queue & Controls (`SettingsPage.PLAYBACK` → *Controls* sub-sheet)

| Setting | Control | Default | Notes |
| --- | --- | --- | --- |
| **Autoplay similar songs** | Toggle | `On` | Continues with radio when queue finishes |
| **Swipe gestures on track rows** | Picker (`Off` / `Queue` / `Like` / `Playlist`) | `Queue` | Separate left/right swipe actions |
| **Notification / lock screen 3rd action** | Picker (`Like` / `Shuffle` / `Radio` / `None`) | `Like` | Customizes media notification button |
| **Volume-button skip (screen off)** | Toggle | `Off` | Long-press Volume Up/Down to skip tracks |
| **Sleep timer options** | Sheet (`End of track`, `Fade out 10s`) | `Fade out on` | Extends existing sleep timer |

## 3. Data, Storage & Offline (`SettingsPage.STORAGE` or *Data & Storage* sub-sheet)

| Setting | Control | Default | Notes |
| --- | --- | --- | --- |
| **Streaming quality (Wi-Fi)** | Picker (`Low` / `Normal` / `High` / `Max`) | `High` | Separate from cellular |
| **Streaming quality (Cellular)** | Picker (`Low` / `Normal` / `High` / `Max`) | `Normal` | Saves mobile data |
| **Download quality** | Picker (`Normal` / `High` / `Max`) | `High` | Applies to newly downloaded tracks |
| **Download over Wi-Fi only** | Toggle | `On` | Prevents accidental cellular downloads |
| **Offline mode** | Toggle | `Off` | Shows/plays only downloaded & cached tracks |
| **Cache size limit** | Picker (`250 MB` / `500 MB` / `1 GB` / `2 GB` / `Unlimited`) | `1 GB` | Separate limits for audio vs. image cache |
| **Clear audio cache** | Action row + size label | — | Shows current MB used |
| **Clear image cache** | Action row + size label | — | Shows current MB used |

## 4. Library & Discovery (`SettingsPage.ACCOUNT`)

| Setting | Control | Default | Notes |
| --- | --- | --- | --- |
| **Default launch tab** | Picker (`For You` / `Home` / `Search` / `Library`) | `For You` | Tab shown on cold app launch |
| **Explicit content filter** | Toggle | `Allow` | Skips/hides tracks flagged explicit |
| **Private session (pause history)** | Toggle | `Off` | Listens won't affect sync history or recommendations |
| **Backup & Restore** | Action rows (`Export JSON` / `Import JSON`) | — | Saves settings, likes, and local playlists |

## 5. Accessibility & Polish (`SettingsPage.APPEARANCE` / `SettingsPage.PERFORMANCE`)

| Setting | Control | Default | Notes |
| --- | --- | --- | --- |
| **Reduced motion / animations** | Toggle | `Off` | Independent of Low Power Mode |
| **Keep screen on (Now Playing / Lyrics)** | Toggle | `Off` | Prevents screen timeout while reading lyrics |

---

## Suggested Implementation Order
1. **Phase 1 (Quick Wins)**: `Pause on disconnect`, `Keep screen on`, `Default launch tab`, `Clear image/audio cache`, `Reduced motion`.
2. **Phase 2 (Audio & Data)**: `Wi-Fi vs. Cellular streaming quality`, `Download over Wi-Fi only`, `Offline mode`, `Crossfade (0–12s)`, `Gapless playback`, `Sleep timer fade-out / end-of-track`.
3. **Phase 3 (Power Features)**: `Volume normalization / ReplayGain`, `Playback speed & pitch`, `Mono / L-R balance`, `Volume-button skip`, `Swipe gestures`, `Backup & Restore JSON`.
