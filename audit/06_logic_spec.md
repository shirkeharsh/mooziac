# Business & Runtime Logic Specification (`audit/06_logic_spec.md`)

All formulas, thresholds, timers, state transitions, edge cases, and failure handling are documented directly from the Swift codebase.

---

## 1. Queue Management (`PlaylistManager.swift`, `Queue.swift`, `QueueNodes.swift`, `NativeAudioPlayer.swift`)
- **Trigger**: Add/remove/reorder in Up Next or Playlist drawer, Next/Previous/End-of-track, Shuffle/Repeat toggle, Drag-and-drop audio file.
- **Step-by-step Flow**:
  1. **Unified Queue Priority (`NowPlayingManager.nextTrack` / `handleTrackEnded`)**:
     - `repeatMode == .one` -> seek to `0` and play.
     - `ListenTogetherManager.shared.isInRoom` -> `skipToNextInRoom()`.
     - `PlaylistManager.shared.playNextSearchQueuedTrack()` (FIFO `searchQueue`).
     - `PlaylistManager.shared.playNextTrackInPlaylist()` (advances `activeContext` index; respects `isShuffleActive` and `PlaylistOrderPlanner`).
     - `engineMode == .offline` -> `NativeAudioPlayer.shared.nextTrack()`.
     - `engineMode == .online` -> JS `evaluateNextTrackJS` (skips ads, clicks `.next-button`, next `ytmusic-player-queue-item`, or `player.nextVideo()`).
  2. **Mixing YouTube & Local Tracks (`PlaylistManager.resolve`)**:
     - If `engineMode == .online && NetworkMonitor.shared.isReachable` and `ytVideoId` exists -> `.online(videoId:)`.
     - Else checks `LocalLibraryManager` index (`byVideoId`, `byId`, `byFilePath`) -> `FileManager.fileExists` -> `.offline(LocalTrack)`.
     - Else if reachable -> `.online(videoId:)`; else `.unavailable` (skips to next track).
  3. **Up Next DOM Reorder/Remove (`Queue.swift`, `QueueNodes.swift`)**:
     - `mooziacQueueNodes()` scores `ytmusic-player-queue` groups (`visible.length * 1000 + items.length`).
     - `moveQueueItem(from:to:)` moves DOM node via `insertBefore` AND splices `queueObj.items` + `q.notifyPath('queue.items')`.
     - `removeQueueItem(at:)` clicks remove button or splices `queueObj.items`.
  4. **Previous Track (`NativeAudioPlayer.previousTrack` / `PlayerControls.previousTrack`)**:
     - If `currentTime > 3.0`s -> seeks to `0.0`s; else moves to `currentIndex - 1` (or wraps if queue non-empty).
- **Rules & Numbers**:
  - `isAdvancing` cooldown: `6.0`s (`PlaylistManager.swift`).
  - `triggerInfiniteFlow` (`RDAMVM` + `seedVid`, `params: 'wAEB'`) cooldown: `2.5`s (`PlaylistManager.swift`, `YTMWebView.swift:1490-1507`).
  - `ensurePlayingSoon` JS retries at `[500, 1200]`ms (`PlayerControls.swift:523,678`).
  - `upNextTimer`: polls every `3.0`s when Up Next drawer open (`SettingsPanel+UpNext.swift`).
- **Source**: `NowPlayingManager/Queue.swift:6-649`, `QueueNodes.swift:8-146`, `PlayerControls.swift:459-750`, `PlaylistManager.swift`, `NativeAudioPlayer.swift:478-505`.
- **Pseudocode**:
```
onTrackEnded(seekPastEnd):
  if isAd or PlaylistManager.isAdvancing: return
  if not seekPastEnd and (now - lastTrackChangeTime <= 5.0 or (dur > 20 and pos < dur - 4)): return
  RatingPromptManager.recordSongCompleted()
  if repeatMode == ONE: seek(0); play(); return
  if ListenTogether.inRoom: ListenTogether.advance(); return
  if PlaylistManager.popSearchQueue(): return
  if PlaylistManager.advanceActiveContext(): return
  if engineMode == OFFLINE: NativeAudioPlayer.next(); return
  WebView.eval(nextTrackJS)
```

---

## 2. Playback, Seek, Volume, Loudness & Resume (`NowPlayingManager.swift`, `ObserverBridge.swift`, `PlayerControls.swift`, `AppVolumeManager.swift`, `NativeAudioPlayer.swift`, `YTMWebView.swift`)
- **Trigger**: Play/Pause, Seek/FF/RW, Volume change, App relaunch, End-of-track, Ephemeral file drop.
- **Step-by-step Flow**:
  1. **Play/Pause**: Guards `StatusItemManager.currentMode != .youtube`. If offline network + idle + local tracks exist -> switches to `.offline` and plays. If on `accounts.google.com` -> toast `"Finish Google sign-in first"`. If not on `music.youtube.com` -> loads home with `autoPlayRandom: true` (polls `200ms` up to `25` attempts).
  2. **Seek / FF / RW**: Default FF/RW step `10.0`s (keyboard: `4.0`s single, `8.0`s repeat, `15.0`s Alt, `30.0`s Shift). If `dur > 5.0 && target >= dur - 1.5`, triggers `videoEnded` (`source: 'seekPastEnd'`).
  3. **Loudness Normalization (`AppVolumeManager.swift:107-126`)**: Fetches `loudnessDb` from `ObserverBridge` or `YTMClient.fetchDirectStreamURL`. If `lDb < -0.2`, `clamped = clamp(lDb, -14.0, 0.0)`, `attenuation = 10^(clamped / 20.0)`. Applies `mediaVolume * attenuation` to `NativeAudioPlayer` and via `250ms` cosine ramp (`0.5 - 0.5 * cos(pi * progress)`) to WebView `<video>.volume` + `#movie_player.setVolume()`.
  4. **Resume After Relaunch**: `YTMWebView` reads `YTM_lastVideoId`, `YTM_lastUrl`, `YTM_lastTime`. `buildRestorePlaybackJS` polls `250ms` (up to `20` attempts) and seeks to `targetTime` if `targetTime > 2.0`, paused (`resume: false`). Offline mode reads `Mooziac_LastPlayedLocalTrackId`.
  5. **Ephemeral Drag-and-Drop (`NowPlayingManager.playEphemeralDroppedFile`)**: Snapshots current engine/track/time, plays dropped file (`ID: "DROP_<path>"`) in `NativeAudioPlayer`, restores paused snapshot on completion.
- **Source**: `PlayerControls.swift:129-450,863-983`, `ObserverBridge.swift:114-225,883-945`, `AppVolumeManager.swift:107-227`, `YTMWebView.swift:1095-1194`.

---

## 3. Online / Offline Switching (`NetworkMonitor.swift`, `NowPlayingManager.swift`, `YTMWebView.swift`)
- **Trigger**: `NWPathMonitor.pathUpdateHandler` (`NetworkMonitor`) or user selecting local/online track.
- **Step-by-step Flow**:
  1. `NetworkMonitor` sets `isReachable = (path.status == .satisfied)` and posts `NetworkMonitorStatusChanged` (plus `NetworkMonitorReconnected` on `false -> true`) on main queue.
  2. When `!isReachable` and `engineMode == .online`: if playing, lets current buffer finish; if idle, switches `engineMode = .offline`, primes `NativeAudioPlayer` if local tracks exist, and shows `OfflineOverlayView` over WebView.
  3. When `isReachable` becomes `true`: if `engineMode == .offline && !NativeAudioPlayer.shared.isPlaying`, restores `engineMode = .online` and hides `OfflineOverlayView`.
  4. **Mutual Exclusivity**: Starting `NativeAudioPlayer` pauses WebKit `<video>` & `#movie_player.pauseVideo()`; WebKit starting playback (`isPlaying && validTitle`) pauses `NativeAudioPlayer` and switches to `.online`.
- **Source**: `NetworkMonitor.swift:1-88`, `NowPlayingManager.swift:43-74,176-198`, `ObserverBridge.swift:1021-1032`.

---

## 4. Downloads (`DownloadManager.swift`, `DownloadQueuePersistence.swift`, `YouTubeDownloadService.swift`)
- **Trigger**: Download button click, batch playlist download, or YouTube Download Sheet.
- **Step-by-step Flow (Music `DownloadManager`)**:
  1. **Duplicate Check**: Checks `LocalLibraryManager.allTracks` by `ytVideoId` OR normalized `(cleanTitle|cleanArtist)`, plus `activeTask` and `tasksQueue`.
  2. **Persistence**: Saves queue to `pending_downloads.json` on enqueue/finish/cancel; reloads on launch.
  3. **Concurrency**: Strictly **1** active task (`activeTask != nil` blocks dequeue).
  4. **Execution**:
     - **Tier 1 (Native)**: `YTMClient.fetchDirectStreamURL` (`VISIONOS` client) -> `URLSession` download (`60s` request / `600s` resource timeout) into `<musicFolder>/.downloading/<UUID>/`.
     - **Tier 2 (`yt-dlp`)**: Fallback on Tier 1 failure. Args: `--newline --no-update --extractor-args youtube:player_client=android,web,web_safari --no-playlist` + `ffmpeg` `-x --audio-format m4a --audio-quality 0 --embed-thumbnail --embed-metadata` (or `-f ba[ext=m4a]/ba/b`).
     - **Auto-Heal**: If `yt-dlp` exits non-zero with `403: forbidden`, `confirm you're not a bot`, or `po token`, updates `yt-dlp` once (`hasRetriedWithFreshHelper`) and retries.
  5. **Validation & Finalize**: Requires extension in `[m4a, mp3, aac, wav, flac, ogg, opus]`, `fileSize > 10240` bytes, `duration > 1.0`s, `asset.isPlayable`. Fetches synced `.lrc` via `LyricsManager` & moves to `<Artist> - <Title>.<ext>`.
- **Timeouts & Cancellation**: `downloadTimeout = 1200`s (20 min) -> `SIGTERM`, then `SIGKILL` after `3.0`s; user cancel -> `SIGTERM`, `SIGKILL` after `2.0`s. `finishTask` has an idempotency guard so timeout/cancel + worker unwinding never double-finalize (preventing queue deadlock).
- **Source**: `DownloadManager.swift:87-1306`, `DownloadQueuePersistence.swift:1-63`.

---

## 5. Local Library, Scanning, Sorting & Playlists (`LocalLibraryManager.swift`, `LocalDatabaseManager.swift`, `PlaylistManager.swift`, `PlaylistSyncManager.swift`, `PlaylistFileCodec.swift`)
- **Scanning**: `LocalLibraryManager.scanLibrary` coalesces concurrent calls (1 active scan, `scanGeneration` counter). Enumerates `musicFolder` (`~/Music/Mooziac` or `YTM_downloadsFolder`), skips `/.downloading/`, reuses SQLite row if `abs(dateModified - fileMod) < 0.001 && fileSize == cachedSize`, deletes missing paths, upserts new/changed in 1 SQLite transaction, deduplicates by `cleanTitle|cleanArtist`, sorts newest first.
- **Playlists & Two-Way YTM Sync**: `PlaylistSyncManager.syncNow` (single-flight) runs **Push** (tombstones -> unsynced playlists -> dirty metadata/additions/`PlaylistOrderPlanner` `ACTION_MOVE_VIDEO_BEFORE` -> unsynced likes) then **Pull** (`FEmusic_liked_playlists` + `FEmusic_liked_songs`, merge-only).
- **Import/Export**: `PlaylistFileCodec` supports version `1` JSON and UTF-8 BOM `.m3u`/`.m3u8`.

---

## 6. Search (`MainViewController.swift`, `YTMClient.swift`, `SearchResultsPanel.swift`, `NativeChrome.swift`)
- **YouTube Music Search**:
  - Live search panel debounces `0.35`s (`SearchResultsPanel.swift`).
  - Prefix `/`, `/v `, or `/video ` switches filter to `.videos`; otherwise `.songs`.
  - Paste (`Ctrl+V` / `Cmd+V`) blocks URLs via `URLFilter.containsLink` and shows warning toast.
  - Fast path (`MainViewController.playSearchQuery`): `YTMClient.searchTopTrack` -> `navigateToVideo`; fallback loads `music.youtube.com/search?q=...` and runs `safeSearchAutoPlayJS` (`250ms` poll, max `25` attempts).
- **YouTube Video Search Suggest**: `NativeChrome.swift` queries `suggestqueries.google.com` with `140ms` debounce, max `8` suggestions.
- **Local Search (`findBestLocalTrack`)**: Exact title `+1000`, prefix `+500`, contains `+300`, artist+title `+400`, per-word title `+50`, artist `+30`, album `+10`.
- **Spotify Search**: **NOT PRESENT IN CODE**.

---

## 7. Lyrics, SponsorBlock, Ad Muting, Scrobbling, Discord & Listen Along
- **Lyrics (`LyricsManager.swift`, `SyncedLyricsParser.swift`)**:
  - Waterfall: Tier 0 (local `.lrc` sidecar, `confidentLRCNameMatch` title `>=0.8`, artist `>=0.5`) -> Tier 0.5 (disk cache `~/Library/Caches/Mooziac/Lyrics/`) -> Tier 0.8 (`YTMClient.fetchOfficialLyrics`) -> Tier 1 (`lrclib.net/api/get`) -> Tier 2 (`lrclib.net/api/search` title+artist, `preferSynced` then plain) -> Tier 3 (`lrclib.net/api/search` title only) -> Tier 4 (`api.lyrics.ovh/v1/...`).
  - Duration gate: rejects candidates with `abs(dur - targetDur) > 12.0`s.
  - `SyncedLyricsParser`: `leadOffset = 0.15`s; acoustic word weights (vowels `2`, consonants `1`); hides line during instrumental gaps `> 3.0`s (`effectiveTime > lineEnd + 1.2`s).
- **Ad Muting & Skipping**:
  - YTM (`ObserverBridge.swift:870-875`): `250ms` interval mutes `<video>` during ads & clicks skip/close buttons; `3500ms` interval dismisses promo dialogs; `adShieldScript` strips `adPlacements`/`playerAds`/`adSlots`/`adBreakHeartbeatParams`/`adPlacementConfig` from `JSON.parse`/`Response.json`.
  - YouTube (`YouTubeAdBlocker.swift`): hides ad CSS, mutes during `ad-showing`, clicks native skip buttons, dismisses anti-adblock dialogs.
- **SponsorBlock (`YouTubeSponsorBlock.swift`, `YouTubeHighlightManager.swift`)**: Queries `sponsor.ajay.app/api/skipSegments` (`sponsor, intro, outro, selfpromo, interaction, preview`); on `timeupdate`, seeks to `seg.end` when `time >= seg.start && time < seg.end - 0.2` (`0.5s` dedup).
- **Scrobbling (`ScrobbleManager.swift`, `ScrobbleServices.swift`)**: `1.0s` timer (`dt` clamped `[0, 2.0]`). Ignores ads. Sends Now Playing at `>= 3s`; scrobbles at `duration >= 30 && listened >= min(duration / 2.0, 240.0)`. Retry queue: max `500` items, `14` days, flushes every `60s`. Last.fm uses Cloudflare proxy `https://mooziac.pages.dev/api/lastfm` if local keys absent.
- **Discord RPC (`DiscordRPCManager.swift`)**: Connects to `discord-ipc-0..9` (`\\.\pipe\discord-ipc-0..9` on Windows), `client_id: "1537169013174435870"`. Sends `SET_ACTIVITY` (type `2` Listening) on `4s` timer / `12s` refresh; exponential backoff `4s -> 60s` (`* 1.5`).
- **Listen Together (`ListenTogetherManager.swift`)**: Cloudflare Durable Object rooms (`https://mooziac.pages.dev/api/jam`, edge IP TLS/SNI fallback `104.21.84.76`, `172.67.188.166`). `15s` WS ping (`rtt <= bestRTT * 1.35` clock sync), `2s` drift check (`abs(local - expected) > 1.80s` seeks with `1.2s` outbound suppression), reconnect backoff `1, 2, 4, 8, 15s`.

---

## 8. Theme & Color Logic (`ArtworkTheme.swift`, `PlayerDesign.swift`)
- 4 `PlayerDesign`s: `.adaptive`, `.darkMode`, `.glassMode` (light), `.liquidFluid`.
- Album-art color extraction: `256px` square crop -> 12×12 grid sample -> filter `sat > 0.15 && maxC > 0.15` -> average -> `darkBg = clamp(rgb * 0.24/0.26, floor 0.06/0.08, 1.0) @ 0.96`, `border = clamp(rgb * 0.85, floor 0.20/0.25, 1.0) @ 0.45` -> `0.5s` animated transition.

---

## 9. Window Logic (`StatusItemManager.swift`, `DisplayManager.swift`, `MainVideoWindowController.swift`)
- **Tray Popover**: Anchored below tray icon, clamped with `8–12px` margin. Dragging `>20px` detaches (`isDraggedFromDock = true`) and saves frame + display ID. Auto-hides on outside click / deactivation only if `!isDraggedFromDock && !isPinnedOnTop && modalWindow == nil`.
- **Mode Switch**: Switching to `.youtube` suspends Music WebView (`__mooziacPlaybackSuppressed = true`), hides popover, shows YouTube window. Switching back restores Music popover at saved frame.
- **YouTube Miniplayer**: Navigating back to Native Home while video plays shrinks WebView to `360×202.5` bottom-right overlay; closing web player starts `600s` idle teardown timer.

---

## 10. Startup, Shutdown & Crash Recovery (`AppDelegate.swift`, `YTMWebView.swift`, `NowPlayingManager.swift`)
- **Startup Order**:
  1. CLI flags (`--generate-screenshots`, `--generate-video`, `--youtube-url`, `--open-youtube`).
  2. `AppDelegate` purges 13 legacy `UserDefaults` keys, initializes `BackgroundMediaController`, `EdgeVolumeEngine`, `UpNextAlertManager`, `AudioRouteMonitor`, `DownloadManager`, `NetworkMonitor`, `DiscordRPCManager`, `ScrobbleManager`, `StatusItemManager`, `LaunchAnimationController` (plays `1.4s` intro), `RatingPromptManager`.
  3. `MainViewController` loads `YTMWebView` (`https://music.youtube.com/` or `YTM_lastUrl`), starts `GlobalHotKeyManager`.
  4. Delayed background tasks: `3.0s` `PlaylistSyncManager.syncNow()`, `6.0s` `UpdateManager.checkForUpdates`, `10.0s` `DependencyManager.updateHelperIfNeededOnLaunch`.
- **WebContent Crash Recovery (`YTMWebView.swift:1210-1275`)**: Captures `videoId` & `lastTime`, sets `isRestoringAfterTermination = true`, reloads page with `45s` `recoveryWatchdog`.
- **Shutdown**: `quitFromMenu` animates tray icon (`0.22s`), terminates app cleanly.

---

## 11. Background Tasks & Timers Inventory

| Owner | Mechanism | Interval / Delay | Purpose |
| :--- | :--- | :--- | :--- |
| `ObserverBridge` (JS) | `setInterval` | `250ms` / `2500ms` / `3500ms` | Ad skip & mute / bind video & error UI / dismiss promos |
| `ObserverBridge` (JS) | Throttle | `1000ms` (visible) / `2000ms` (bg) / `5000ms` (stats) | Post `nowPlayingHandler` state to native |
| `NativeAudioPlayer` | `AVPlayer` periodic observer | `0.25s` | Broadcast offline playback time |
| `DOMHealthMonitor` | `Timer` | `5.0s` | Detect YTM DOM updates stalled `>10s` (3 misses) |
| `CenteredMenuBarLyricsWindowController` | `Timer` | `0.04s–1.0s` / `1.5s` | Synced lyrics line advance / toast dismiss |
| `UpNextAlertManager` | `Timer` | `1.0s` | Check `remaining <= min(12s, 0.3 * dur)` |
| `ScrobbleManager` | `Timer` | `1.0s` (`60` ticks = `60s` flush) | Track listen time & flush offline retry queue |
| `DiscordRPCManager` | `Timer` | `4.0s` (`12s` refresh; `4–60s` backoff) | IPC connect, ping/pong drain, `SET_ACTIVITY` |
| `ListenTogetherManager` | `Timer` | `15.0s` (ping) / `2.0s` (drift) | Clock sync & `>1.80s` playback drift correction |
| `EdgeVolumeEngine` | `Timer` | `10.0s` (reconnect) / `0.30s` (taps) | Reconnect trackpad / disambiguate double vs triple tap |
| `WaveformProgressView` | `Timer` | `0.20s` | Animate waveform/cyberDots phase |
| `DynamicIslandPlayerView` | `Timer` | `10.0s` (idle) / `2.8s` (toast) / `0.18s` (lyrics) / `3.0s` (Up Next) / `0.12s` (trimmer) | Hero idle, toast, 3D lyrics, Up Next poll, trimmer playhead |
| `BackgroundMediaController` | `Timer` | `2.0s` | Release sleep assertion after pause |
| `MainVideoWindowController` | `DispatchWorkItem` / `Timer` | `600s` (WebView idle) / header hover timers | Teardown idle YouTube WebView / auto-hide fullscreen bar |
| `HoverPreviewManager` | `DispatchWorkItem` | `0.42s` (hover) / `60.0s` (idle) | Start preview / teardown preview WebView |
| `InnerTubeClient` | `DispatchWorkItem` | `60.0s` | Teardown idle hidden InnerTube WebView |
| `DownloadManager` | `DispatchWorkItem` | `1200s` | Kill hung download task |

---

## 12. Update Checks & Launch Network Calls
- `AppDelegate`: `6.0s` after launch calls `UpdateManager.checkForUpdates(userInitiated: false)` -> `GET https://mooziac.pages.dev/api/version-check` (`4s` timeout) + `GET https://api.github.com/repos/shirkeharsh/mooziac/releases/latest` (`10s` timeout).
- `AppDelegate`: `10.0s` after launch calls `DependencyManager.updateHelperIfNeededOnLaunch()` (if `>= 7 days` since `Mooziac_lastHelperUpdateCheckTimestamp`, downloads `yt-dlp`).
- `AppDelegate`: `3.0s` after launch calls `PlaylistSyncManager.syncNow()` if signed in.
- `RatingPromptManager`: On user clicking Star/Coffee/Support in Bento prompt -> `GET https://mooziac.pages.dev/api/track?event=...` (`3s` timeout, no cookies).
