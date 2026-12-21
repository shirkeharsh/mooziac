# Data, State & Integrations Specification (`audit/03_data_state_integrations.md`)

---

## 1. SQLite Databases

Mooziac uses **two** separate SQLite3 databases via the C `sqlite3` API (`SQLITE_OPEN_FULLMUTEX` on a serial `DispatchQueue`), both located in `~/Library/Application Support/Mooziac/`.
On Windows, use `Microsoft.Data.Sqlite` with the exact same schemas and `%LOCALAPPDATA%\Mooziac\` paths.

### 1.1 Music Library Database (`library.sqlite3`)
- **macOS Path**: `~/Library/Application Support/Mooziac/library.sqlite3` (`LocalDatabaseManager.swift:243-254`)
- **Windows Path**: `%LOCALAPPDATA%\Mooziac\library.sqlite3`
- **Corrupt DB Backup**: Moves corrupt file to `Corrupt_Backups/<unix_timestamp>/library.sqlite3` (`LocalDatabaseManager.swift:301-315`)
- **PRAGMAs** (`LocalDatabaseManager.swift:280-286`):
  ```sql
  PRAGMA journal_mode = WAL;
  PRAGMA synchronous = NORMAL;
  PRAGMA foreign_keys = ON;
  PRAGMA busy_timeout = 5000;
  PRAGMA mmap_size = 16777216;
  PRAGMA cache_size = -2000;
  PRAGMA temp_store = MEMORY;
  ```
- **Verbatim DDL (after all migrations v1–v9)**:
  ```sql
  -- v1: tracks
  CREATE TABLE IF NOT EXISTS tracks (
      id TEXT PRIMARY KEY,
      file_path TEXT UNIQUE NOT NULL,
      title TEXT NOT NULL,
      artist TEXT NOT NULL,
      album TEXT NOT NULL,
      duration REAL NOT NULL,
      date_added REAL NOT NULL,
      date_modified REAL NOT NULL,
      file_size INTEGER NOT NULL,
      is_liked INTEGER NOT NULL DEFAULT 0,
      lrc_path TEXT,
      yt_video_id TEXT
  );
  CREATE INDEX IF NOT EXISTS idx_tracks_file_path ON tracks(file_path);
  CREATE INDEX IF NOT EXISTS idx_tracks_date_added ON tracks(date_added);
  CREATE INDEX IF NOT EXISTS idx_tracks_yt_video_id ON tracks(yt_video_id);

  -- v2 + v5 + v6 + v8: playlists
  CREATE TABLE IF NOT EXISTS playlists (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      created_at REAL NOT NULL,
      updated_at REAL NOT NULL,
      yt_playlist_id TEXT,
      synced INTEGER NOT NULL DEFAULT 0,
      dirty INTEGER NOT NULL DEFAULT 0,
      description_text TEXT NOT NULL DEFAULT '',
      artwork_path TEXT NOT NULL DEFAULT '',
      privacy_status TEXT NOT NULL DEFAULT 'private',
      sort_mode TEXT NOT NULL DEFAULT 'custom',
      folder_id TEXT
  );
  CREATE INDEX IF NOT EXISTS idx_playlists_yt_playlist_id ON playlists(yt_playlist_id);

  -- v2 + v6: playlist_items
  CREATE TABLE IF NOT EXISTS playlist_items (
      id TEXT PRIMARY KEY,
      playlist_id TEXT NOT NULL,
      sort_order INTEGER NOT NULL,
      ref_type TEXT NOT NULL,
      ref_id TEXT NOT NULL,
      yt_video_id TEXT,
      title TEXT NOT NULL,
      artist TEXT NOT NULL DEFAULT '',
      artwork_url TEXT NOT NULL DEFAULT '',
      duration TEXT NOT NULL DEFAULT '',
      is_liked INTEGER NOT NULL DEFAULT 0,
      date_added REAL NOT NULL,
      yt_set_video_id TEXT,
      FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist ON playlist_items(playlist_id, sort_order);
  CREATE INDEX IF NOT EXISTS idx_playlist_items_yt_video ON playlist_items(yt_video_id);

  -- v3 + v8: listening_history
  CREATE TABLE IF NOT EXISTS listening_history (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      artist TEXT NOT NULL DEFAULT '',
      album TEXT NOT NULL DEFAULT '',
      artwork_url TEXT NOT NULL DEFAULT '',
      yt_video_id TEXT,
      file_path TEXT,
      played_at REAL NOT NULL,
      duration REAL NOT NULL DEFAULT 0.0,
      source_type TEXT NOT NULL DEFAULT 'online'
  );
  CREATE INDEX IF NOT EXISTS idx_history_played_at ON listening_history(played_at DESC);
  CREATE INDEX IF NOT EXISTS idx_history_video_id ON listening_history(yt_video_id);
  CREATE INDEX IF NOT EXISTS idx_history_file_path ON listening_history(file_path);

  -- v4 + v8: liked_songs
  CREATE TABLE IF NOT EXISTS liked_songs (
      video_id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      artist TEXT NOT NULL DEFAULT '',
      album TEXT NOT NULL DEFAULT '',
      artwork_url TEXT NOT NULL DEFAULT '',
      duration REAL NOT NULL DEFAULT 0.0,
      date_liked REAL NOT NULL,
      synced INTEGER NOT NULL DEFAULT 0,
      source_type TEXT NOT NULL DEFAULT 'ytm'
  );
  CREATE INDEX IF NOT EXISTS idx_liked_songs_date ON liked_songs(date_liked DESC);

  -- v6 + v8: playlist_folders
  CREATE TABLE IF NOT EXISTS playlist_folders (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at REAL NOT NULL,
      updated_at REAL NOT NULL
  );

  -- v6 + v8: playlist_sync_tombstones
  CREATE TABLE IF NOT EXISTS playlist_sync_tombstones (
      id TEXT PRIMARY KEY,
      entity_type TEXT NOT NULL,
      yt_playlist_id TEXT NOT NULL,
      yt_video_id TEXT,
      yt_set_video_id TEXT,
      created_at REAL NOT NULL
  );

  -- v9: track_cuts (via TrimCutSQLiteStore.createTableSQL)
  CREATE TABLE IF NOT EXISTS track_cuts (
      media_key TEXT PRIMARY KEY,
      media_kind TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      start_time REAL NOT NULL,
      end_time REAL NOT NULL,
      fade_in REAL NOT NULL DEFAULT 0.35,
      fade_out REAL NOT NULL DEFAULT 0.50,
      is_loop_enabled INTEGER NOT NULL DEFAULT 0,
      is_playback_active INTEGER NOT NULL DEFAULT 1,
      preset_name TEXT NOT NULL DEFAULT 'Custom',
      crop_json TEXT,
      updated_at REAL NOT NULL
  );
  ```
- **Default Rows**: None inserted by migrations.
- **Migration Notes**: Windows starts cleanly at `PRAGMA user_version = 9;` with the schema above.

### 1.2 YouTube Video Database (`mooziactube.sqlite3`)
- **macOS Path**: `~/Library/Application Support/Mooziac/mooziactube.sqlite3` (`YouTubeDatabaseManager.swift`)
- **Windows Path**: `%LOCALAPPDATA%\Mooziac\mooziactube.sqlite3`
- **PRAGMAs**: `journal_mode = WAL; synchronous = NORMAL; foreign_keys = ON; busy_timeout = 5000;`
- **Verbatim DDL**:
  ```sql
  CREATE TABLE IF NOT EXISTS history (
      id TEXT PRIMARY KEY,
      video_id TEXT NOT NULL,
      title TEXT NOT NULL,
      channel TEXT DEFAULT '',
      artwork_url TEXT DEFAULT '',
      duration REAL DEFAULT 0,
      played_at REAL NOT NULL,
      last_position REAL DEFAULT 0
  );
  CREATE INDEX IF NOT EXISTS idx_history_played_at ON history(played_at DESC);
  CREATE INDEX IF NOT EXISTS idx_history_video_id ON history(video_id);

  CREATE TABLE IF NOT EXISTS playlists (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      created_at REAL NOT NULL,
      updated_at REAL NOT NULL,
      item_count INTEGER DEFAULT 0
  );

  CREATE TABLE IF NOT EXISTS playlist_items (
      id TEXT PRIMARY KEY,
      playlist_id TEXT NOT NULL,
      video_id TEXT NOT NULL,
      title TEXT NOT NULL,
      channel TEXT DEFAULT '',
      artwork_url TEXT DEFAULT '',
      duration REAL DEFAULT 0,
      date_added REAL NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
  );
  CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist ON playlist_items(playlist_id);

  CREATE TABLE IF NOT EXISTS liked_videos (
      video_id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      channel TEXT DEFAULT '',
      artwork_url TEXT DEFAULT '',
      duration REAL DEFAULT 0,
      date_liked REAL NOT NULL
  );
  CREATE INDEX IF NOT EXISTS idx_liked_videos_date ON liked_videos(date_liked DESC);

  CREATE TABLE IF NOT EXISTS video_cuts (
      media_key TEXT PRIMARY KEY,
      media_kind TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      start_time REAL NOT NULL,
      end_time REAL NOT NULL,
      fade_in REAL NOT NULL DEFAULT 0.35,
      fade_out REAL NOT NULL DEFAULT 0.50,
      is_loop_enabled INTEGER NOT NULL DEFAULT 0,
      is_playback_active INTEGER NOT NULL DEFAULT 1,
      preset_name TEXT NOT NULL DEFAULT 'Custom',
      crop_json TEXT,
      updated_at REAL NOT NULL
  );
  ```
- **Default Rows**: If `fetchPlaylists().isEmpty`, seeds a `"Favorites"` playlist (`YouTubeDatabaseManager.swift`).

---

## 2. UserDefaults Keys -> Windows JSON Settings (`%LOCALAPPDATA%\Mooziac\settings.json`)

| macOS `UserDefaults` Key | Type | Default | Where Read / Written | Windows JSON Key |
| :--- | :--- | :--- | :--- | :--- |
| `YTM_playerDesign` | `String` | `"adaptive"` | `PlayerDesign.swift:17-27` | `playerDesign` |
| `YTM_progressStyle` | `String` | `"waveform"` | `ProgressStyle.swift:19-29` | `progressStyle` |
| `YTM_v3_useWaveformProgress` | `Bool` | `true` | `ProgressStyle.swift:28` | `useWaveformProgress` |
| `YTM_isPlayerPinnedOnTop` | `Bool` | `false` | `StatusItemManager.swift:17,21,617` | `isPlayerPinnedOnTop` |
| `YTM_isDraggedFromDock` | `Bool` | `false` | `StatusItemManager.swift:211,229,310,328,634` | `isDraggedFromDock` |
| `YTM_playerFrameX` | `Double` | `0.0` (unset) | `StatusItemManager.swift:329,367,635` | `playerFrameX` |
| `YTM_playerFrameY` | `Double` | `0.0` (unset) | `StatusItemManager.swift:330,368,636` | `playerFrameY` |
| `YTM_playerTopY` | `Double` | `0.0` (unset) | `StatusItemManager.swift:331,372,637` | `playerTopY` |
| `YTM_playerMidX` | `Double` | `0.0` (unset) | `StatusItemManager.swift:332,371,638` | `playerMidX` |
| `YTM_savedDisplayID` | `UInt32` | `0` (unset) | `StatusItemManager.swift:250,334,373` | `savedDisplayID` |
| `YTM_hasLoggedInOnce` | `Bool` | `false` | `StatusItemManager.swift:954`, `YTMWebView.swift` | `hasLoggedInOnce` |
| `YTM_preventAutoplayOnWake` | `Bool` | `true` | `NowPlayingManager.swift:24-27` | `preventAutoplayOnWake` |
| `YTM_isAutoPauseOnDisconnectEnabled` | `Bool` | `true` | `AudioRouteMonitor.swift:8-9` | `autoPauseOnDisconnect` |
| `YTM_globalShortcutsEnabled` | `Bool` | `true` | `GlobalHotKeyManager.swift:16-19` | `globalShortcutsEnabled` |
| `YTM_v3_isCenteredLyricsEnabled` | `Bool` | `false` | `CenteredMenuBarLyricsWindowController.swift` | `centeredLyricsEnabled` |
| `YTM_v3_isEdgeEngineEnabled` | `Bool` | `false` | `EdgeVolumeEngine.swift:262-264` | `edgeEngineEnabled` (maps to hover wheel) |
| `YTM_v3_isRightEdgeVolumeEnabled` | `Bool` | `false` | `EdgeVolumeEngine.swift:273-274` | `rightEdgeVolumeEnabled` |
| `YTM_v3_isRightCornerTapsEnabled` | `Bool` | `false` | `EdgeVolumeEngine.swift:278-279` | `rightCornerTapsEnabled` |
| `YTM_v3_isLeftCornerTapsEnabled` | `Bool` | `false` | `EdgeVolumeEngine.swift:283-284` | `leftCornerTapsEnabled` |
| `YTM_gestureMapping_<gesture>` (4 keys) | `String` | `gesture.defaultAction` | `GestureMappingManager.swift:17-22,47-60` | `gestureMappingMusic.<gesture>` |
| `YouTube_gestureMapping_<gesture>` (4 keys) | `String` | `bottomLeftDoubleTap: togglePlayPause`, `bottomLeftTripleTap: seekBackward`, `bottomRightDoubleTap: seekForward`, `bottomRightTripleTap: seekForward30` | `GestureMappingManager.swift:27-42,53-61` | `gestureMappingYouTube.<gesture>` |
| `YTM_preMuteVolume` | `Double` | `0.3` (fallback) | `GestureMappingManager.swift:114-119`, `VideoPlayerCoordinator.swift` | `preMuteVolume` |
| `YTM_lastKnownSystemVolume` | `Float` | `0.3` | `EdgeVolumeEngine.swift:29,155,167` | `lastKnownSystemVolume` |
| `YTM_downloadsFolder` | `String?` | `nil` (`~/Music/Mooziac`) | `LocalLibraryManager.swift:39-78`, `ContextMenu.swift:566` | `downloadsFolder` |
| `YTM_lastTitle` | `String` | `""` | `ObserverBridge.swift:1210`, `YTMWebView.swift`, `HistoryManager.swift:93` | `lastTitle` |
| `YTM_lastArtist` | `String` | `""` | `ObserverBridge.swift:1211`, `HistoryManager.swift:94` | `lastArtist` |
| `YTM_lastArtwork` | `String` | `""` | `ObserverBridge.swift:1212`, `HistoryManager.swift:96` | `lastArtwork` |
| `YTM_lastIsLiked` | `Bool` | `false` | `ObserverBridge.swift:1213` | `lastIsLiked` |
| `YTM_lastVideoId` | `String` | `""` | `ObserverBridge.swift:1214`, `YTMWebView.swift:957,1215` | `lastVideoId` |
| `YTM_lastUrl` | `String` | `""` | `ObserverBridge.swift:1215`, `YTMWebView.swift:960,1230` | `lastUrl` |
| `YTM_lastTime` | `Double` | `0.0` | `ObserverBridge.swift:1241`, `YTMWebView.swift:978,1095`, `PlayerControls.swift:286` | `lastTime` |
| `YTM_likedTrackKeysSet` | `[String]` | `[]` | `NowPlayingManager.swift:363-380` | `likedTrackKeysSet` |
| `YTM_discordRPC_enabled` | `Bool` | `true` | `DiscordRPCManager.swift:29` | `discordRpcEnabled` |
| `YTM_discord_hideBranding` | `Bool` | `false` | `DiscordRPCManager.swift:47` | `discordHideBranding` |
| `YTM_discord_hideListenButton` | `Bool` | `false` | `DiscordRPCManager.swift:55` | `discordHideListenButton` |
| `YTM_discord_hideTimestamps` | `Bool` | `false` | `DiscordRPCManager.swift:63` | `discordHideTimestamps` |
| `YTM_rating_firstLaunchDate` | `Double` | `0` | `RatingPromptManager.swift` | `ratingFirstLaunchDate` |
| `YTM_rating_launchCount` | `Int` | `0` | `RatingPromptManager.swift` | `ratingLaunchCount` |
| `YTM_rating_songsCompletedCount` | `Int` | `0` | `RatingPromptManager.swift` | `ratingSongsCompletedCount` |
| `YTM_rating_hasInteracted` | `Bool` | `false` | `RatingPromptManager.swift` | `ratingHasInteracted` |
| `YTM_rating_promptShownCount` | `Int` | `0` | `RatingPromptManager.swift` | `ratingPromptShownCount` |
| `YTM_rating_lastPromptDate` | `Double` | `0` | `RatingPromptManager.swift` | `ratingLastPromptDate` |
| `Mooziac_LoudnessNormalizationEnabled` | `Bool` | `true` | `AppVolumeManager.swift:10-13` | `loudnessNormalizationEnabled` |
| `Mooziac_IsAppVolumeOnly` | `Bool` | `false` | `AppVolumeManager.swift:28-31` | `isAppVolumeOnly` |
| `Mooziac_MediaVolume` | `Float` | `1.0` | `AppVolumeManager.swift:44-51` | `mediaVolume` |
| `Mooziac_LastPlayedLocalTrackId` | `String?` | `nil` | `NativeAudioPlayer.swift:153,202,228,241` | `lastPlayedLocalTrackId` |
| `Mooziac_LastPlayedLocalTrackTitle` | `String?` | `nil` | `NativeAudioPlayer.swift:155,242` | `lastPlayedLocalTrackTitle` |
| `Mooziac_AccountDisplayIdentity` | `String?` | `nil` | `AccountSessionManager.swift` | `accountDisplayIdentity` |
| `Mooziac_lastHelperUpdateCheckTimestamp` | `Double` | `0.0` | `DependencyManager.swift:12,82` | `lastHelperUpdateCheckTimestamp` |
| `Mooziac_lastUpdateCheckTimestamp` | `Double` | `0.0` | `UpdateManager.swift` | `lastUpdateCheckTimestamp` |
| `Mooziac_LastNotifiedVersion` | `String?` | `nil` | `DynamicIslandPlayerView/Core.swift` | `lastNotifiedVersion` |
| `Mooziac_ApplySavedCuts` | `Bool` | `true` | `SmartTrimmerCoordinator.swift` | `applySavedCuts` |
| `Mooziac_isUpNextAlertEnabled` | `Bool` | `true` | `UpNextAlertManager.swift` | `isUpNextAlertEnabled` |
| `Mooziac_CleanedPresetPlaylists_v1` | `Bool` | `false` | `PlaylistManager.swift` | `cleanedPresetPlaylistsV1` |
| `MooziacDownloadsCustomOrder` | `[String]` | `[]` | `PlaylistManager.swift`, `PlaylistLibraryView.swift` | `downloadsCustomOrder` |
| `MooziacLikedSongsCustomOrder` | `[String]` | `[]` | `PlaylistManager.swift`, `PlaylistLibraryView.swift` | `likedSongsCustomOrder` |
| `MooziacHistoryCustomOrder` | `[String]` | `[]` | `SettingsPanel+Drawers.swift` | `historyCustomOrder` |
| `Mooziac_JamServerURL` | `String` | `"https://mooziac.pages.dev/api/jam"` | `ListenTogetherManager.swift:18` | `jamServerUrl` |
| `Mooziac_JamDisplayName` | `String` | `""` | `ListenTogetherManager.swift:19` | `jamDisplayName` |
| `Mooziac_JamClientID` | `String` | Auto UUID | `ListenTogetherManager.swift:20` | `jamClientId` |
| `Mooziac_JamPrivacyAccepted` | `Bool` | `false` | `ListenTogetherManager.swift:21` | `jamPrivacyAccepted` |
| `Mooziac_scrobble_pending_v1` | `Data` (JSON) | `[]` | `ScrobbleManager.swift` | `scrobblePending` (or `scrobble_pending.json`) |
| `Mooziac_scrobble_enabled_<provider>` | `Bool` | `false` | `ScrobbleManager.swift` | `scrobbleEnabled.<provider>` |
| `Mooziac_scrobble_username_<provider>` | `String?` | `nil` | `ScrobbleManager.swift` | `scrobbleUsername.<provider>` |
| `Mooziac_scrobble_credential_<account>` | `String?` | `nil` | `ScrobbleSupport.swift:90-92` | `scrobbleCredential.<account>` (DPAPI-protected) |
| `Mooziac_lastfm_apiKey` / `Mooziac_lastfm_secret` | `String?` | `nil` | `ScrobbleSupport.swift` | `lastfmApiKey` / `lastfmSecret` |
| `Mooziac_SQLite_Liked_Migration_V1_Done` | `Bool` | `false` | `LocalDatabaseManager.swift:891` | Not needed on fresh Windows port |
| `app.mooziac.youtube.settings.adBlockEnabled` | `Bool` | `true` | `YouTubeSettings.swift` | `youtube.adBlockEnabled` |
| `app.mooziac.youtube.settings.sponsorBlockEnabled` | `Bool` | `true` | `YouTubeSettings.swift` | `youtube.sponsorBlockEnabled` |
| `app.mooziac.youtube.settings.distractionFreeEnabled` | `Bool` | `false` | `YouTubeSettings.swift` | `youtube.distractionFreeEnabled` |
| `app.mooziac.youtube.settings.defaultPlaybackSpeed` | `Double` | `1.0` | `YouTubeSettings.swift` | `youtube.defaultPlaybackSpeed` |
| `app.mooziac.youtube.settings.playerTheme` | `String` | `"Liquid Transparent Vibrancy"` | `YouTubeSettings.swift` | `youtube.playerTheme` |
| `app.mooziac.youtube.settings.hasUserExplicitlySetAdBlock` | `Bool` | `false` | `YouTubeSettings.swift` | `youtube.hasUserExplicitlySetAdBlock` |
| `app.mooziac.youtube.settings.hasAppliedPremiumDefault` | `Bool` | `false` | `YouTubeSettings.swift` | `youtube.hasAppliedPremiumDefault` |
| `app.mooziac.youtube.settings.pipKeepAcrossSpaces` | `Bool` | `true` | `YouTubeSettings.swift` | `youtube.pipKeepAcrossSpaces` |
| `app.mooziac.youtube.settings.nativeUIEnabled` | `Bool` | `true` | `YouTubeSettings.swift` | `youtube.nativeUIEnabled` |
| `app.mooziac.youtube.settings.theaterModeDefault` | `Bool` | `false` | `YouTubeSettings.swift` | `youtube.theaterModeDefault` |
| `MooziacYouTube_preferredQuality` | `String` | `"hd1080"` | `YouTubeQualityManager.swift` | `youtube.preferredQuality` |
| `app.mooziac.localPlayer.progress.<filename>` | `Double` | `0.0` | `NativeLocalPlayerView.swift` | `youtube.localPlayerProgress.<filename>` |
| `NSWindow Frame MooziacMainWindow` / `MooziacShortsWindow` | `String` | `nil` | `MainVideoWindowController.swift`, `ShortsWindowController.swift` | `windowFrames.mainWindow` / `shortsWindow` |

---

## 3. Other Persistence & File Paths

| Category | macOS Path / Mechanism | Windows Equivalent |
| :--- | :--- | :--- |
| **WebView Cookies & Storage** | `WKWebsiteDataStore.default()` (shared across YTMusic, YouTube, InnerTube) | `CoreWebView2Environment.CreateAsync(userDataFolder: "%LOCALAPPDATA%\\Mooziac\\WebView2Data")` shared across all `WebView2` instances |
| **Scrobble Credentials** | `UserDefaults` (`ScrobbleKeychain` intentionally avoids macOS Keychain prompts on ad-hoc builds) | Windows `ProtectedData.Protect(..., DataProtectionScope.CurrentUser)` (DPAPI) stored in `settings.json` or `PasswordVault` |
| **Pending Download Queue** | `~/Library/Application Support/Mooziac/pending_downloads.json` | `%LOCALAPPDATA%\Mooziac\pending_downloads.json` |
| **Offline Music Folder** | `~/Music/Mooziac` (or `YTM_downloadsFolder`), sandbox `.downloading/<UUID>/` | `%USERPROFILE%\Music\Mooziac` (or `downloadsFolder`), `.downloading\<UUID>\` |
| **YouTube Video Downloads** | `~/Downloads/MooziacTube` | `%USERPROFILE%\Downloads\MooziacTube` |
| **Trimmed Clips Export** | `~/Downloads/MooziacClips` | `%USERPROFILE%\Downloads\MooziacClips` |
| **Thumbnail Cache** | `~/Library/Caches/Mooziac/Thumbnails/<sha256>.jpg` (80 items / 12 MB RAM `NSCache`) | `%LOCALAPPDATA%\Mooziac\Cache\Thumbnails\<sha256>.jpg` |
| **Lyrics Cache** | `~/Library/Caches/Mooziac/Lyrics/*.lrc` | `%LOCALAPPDATA%\Mooziac\Cache\Lyrics\*.lrc` |
| **Helper Binaries** | `~/Library/Application Support/Mooziac/bin/yt-dlp` | `%LOCALAPPDATA%\Mooziac\bin\yt-dlp.exe` (+ `ffmpeg.exe`) |
| **Web Extensions** | `~/Library/Application Support/MooziacTube/Extensions/uBlockOriginLite` + `extensions.json` | `%LOCALAPPDATA%\Mooziac\Extensions\uBlockOriginLite` + `extensions.json` |
| **Temp Notification Art** | `NSTemporaryDirectory()/ytm_art_<UUID>.jpg` | `%TEMP%\ytm_art_<UUID>.jpg` |

---

## 4. Unified Playback State Machine (YouTube WebView2 vs. Local Audio Engine)

Mooziac runs a **single shared playback state** (`NowPlayingManager.currentState: PlaybackState`) with two mutually exclusive audio engines (`PlaybackEngineMode`: `.online` vs. `.offline`) plus an overarching App Mode (`AppPlaybackMode`: `.music` vs. `.youtube`).

| Current State | Event | Transition / Action | Other Engine Action | Now Playing / Media Keys |
| :--- | :--- | :--- | :--- | :--- |
| `.online` (Music) | `playOfflineTrack(track)` | Sets `engineMode = .offline`, calls `NativeAudioPlayer.shared.play(track)` | Evaluates JS pausing `<video>` & `#movie_player.pauseVideo()` | `MPNowPlayingInfoCenter` populated from `LocalTrack`; SMTC active |
| `.offline` (Music) | `playOnlineVideoId` / WebKit `isPlaying` with valid title | Sets `engineMode = .online`, navigates/plays in WebView | `NativeAudioPlayer.shared.pause()` (clears ephemeral if active) | Clears `MPNowPlayingInfoCenter` on macOS (WebKit owns it); on Windows, WebView2 MediaSession or SMTC updates |
| `.online` or `.offline` | `playEphemeralDroppedFile(url)` | Saves snapshot (`engineMode`, `offlineTrack`, `offlineTime`), plays dropped file in `NativeAudioPlayer` without modifying queue | Pauses WebKit if `.online` | Updates SMTC/NowPlaying with `AVURLAsset` metadata |
| Ephemeral finished | End of track (`AVPlayerItemDidPlayToEndTime`) | `finishEphemeralPlaybackPaused()` restores previous `.online` (paused) or seeks previous `.offline` track back to saved time (paused) | — | Restores previous track metadata paused |
| `.online` (idle) | `NetworkMonitor` goes offline (`!isReachable`) | Switches `engineMode = .offline` and primes `NativeAudioPlayer` if local tracks exist | WebView shows `OfflineOverlayView` | Switches to offline track metadata |
| `.online` (playing) | `NetworkMonitor` goes offline | Preserves `.online` while buffer plays; on next track/play if offline & local tracks exist, switches `.offline` | — | — |
| `.offline` (idle) | `NetworkMonitor` reconnects (`isReachable == true`) | If `!NativeAudioPlayer.shared.isPlaying`, restores `engineMode = .online` | — | — |
| `.music` | Switch to `.youtube` mode | `suspendMooziacForYouTube()`: pauses audio, sets `window.__mooziacPlaybackSuppressed = true`, closes panel | Music WebView paused; `MainVideoWindowController` active | SMTC / `MPRemoteCommandCenter` routes exclusively to `VideoPlayerCoordinator` |
| `.youtube` | Switch to `.music` mode | `resumeMooziacFromYouTube()`: clears suppression flag, restores panel frame & `.music` | `MainVideoWindowController` hidden/paused | SMTC routes back to `NowPlayingManager` |

- **Progress & Duration Sync**:
  - Online: `ObserverBridge.swift` throttles `nowPlayingHandler` updates to `1000ms` when panel visible (`2000ms` background), forcing immediate posts on seek (`>1.2s`), play/pause, title change, or loop wrap. `PlaybackState.getAccurateTime()` interpolates using `CACurrentMediaTime() - hostTimestamp`.
  - Offline: `NativeAudioPlayer` uses a `0.25s` periodic time observer (`4 Hz`).
- **Volume Sync**: `AppVolumeManager.shared` applies `mediaVolume * currentLoudnessAttenuation` (-14 LUFS clamping `lDb` to `[-14, 0]`, `10^(clampedDb/20)`) to `NativeAudioPlayer.volume` AND via `250ms` cosine-eased JS ramp on `<video>.volume` + `#movie_player.setVolume()`.
- **Shuffle & Repeat**: `NowPlayingManager.isShuffleActive` & `repeatMode` (`.off = 0`, `.one = 1`) sync to `NativeAudioPlayer` in `.offline` mode and click `.shuffle-button` / `.repeat-button` in `.online` mode.

---

## 5. WKWebView-to-WebView2 Bridge Specification

| macOS `WKWebView` Feature | Implementation in Mooziac | Windows `WebView2` Equivalent |
| :--- | :--- | :--- |
| **User-Agent** | `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15` (`YTMWebView.swift:1545`) | Use default Edge/Chromium UA on Windows (better Widevine/VP9/AV1 support) or override `CoreWebView2Settings.UserAgent` only if needed |
| **Cookie & Session Store** | `WKWebsiteDataStore.default()` shared across YTM, YouTube, InnerTube | Single `CoreWebView2Environment` with `UserDataFolder = %LOCALAPPDATA%\Mooziac\WebView2Data` shared by all WebView2 controls |
| **Document-Start Scripts** | `WKUserScript(..., injectionTime: .atDocumentStart, forMainFrameOnly: true)` | `await webView.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(script)` |
| **Document-End Scripts** | `WKUserScript(..., injectionTime: .atDocumentEnd, forMainFrameOnly: true)` | Wrap script in `document.addEventListener('DOMContentLoaded', ...)` inside `AddScriptToExecuteOnDocumentCreatedAsync`, OR execute in `NavigationCompleted` |
| **JS -> Native Bridge** | `window.webkit.messageHandlers.<name>.postMessage(obj)` | `window.chrome.webview.postMessage(obj)` (can shim `window.webkit = { messageHandlers: { ... } }` at document start so all JS works unmodified!) |
| **Native -> JS Eval** | `webView.evaluateJavaScript(js)` | `await webView.CoreWebView2.ExecuteScriptAsync(js)` |
| **Message Channels** | 1. `nowPlayingHandler` (`ObserverBridge.swift`)<br>2. `youtubeBridge` (`YouTubePlayerBridge.swift`)<br>3. `mooziacHoverPreview` (`HoverPreviewManager.swift`)<br>4. `mooziacPlayer` (bug in `YouTubeUIScript.swift:277`; should route to `youtubeBridge`) | All received via `CoreWebView2.WebMessageReceived` (deserialize JSON envelope `{ channel, payload }` from shim) |
| **Content Blocking** | `WKContentRuleListStore` (`YTMBlockRules`, `MooziacYouTubePerfRules`, `mooziac-innertube-lite`) | `CoreWebView2.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All)` + cancel `args.Response = env.CreateWebResourceResponse(null, 403, "Blocked", "")` |
| **Navigation / Popup Policy** | `decidePolicyFor` loads `targetFrame == nil` in same webview; blocks `ManageAccount` | `CoreWebView2.NewWindowRequested` (`e.Handled = true; CoreWebView2.Navigate(e.Uri);`) + `NavigationStarting` filter |
| **WebExtension** | `WKWebExtensionController` (`uBlockOriginLite`) | `CoreWebView2Profile.AddBrowserExtensionAsync` (`AreBrowserExtensionsEnabled = true`) |
| **DRM / Widevine** | Native FairPlay/WebKit | WebView2 includes Widevine CDM out-of-the-box |

---

## 6. External APIs & Network Calls

| Service | Endpoint & Method | Auth / Headers / Params | Response & Caching / Rate Limit / Error Handling |
| :--- | :--- | :--- | :--- |
| **YTM InnerTube** (`YTMClient.swift`) | `POST https://music.youtube.com/youtubei/v1/<endpoint>?alt=json&key=AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8` | `WEB_REMIX` (`1.20250101.01.00`), `SAPISIDHASH` SHA1 from `SAPISID` cookie; prefers in-page `fetch()` | Endpoints: `browse`, `search`, `playlist/create`, `browse/edit_playlist`, `playlist/delete`, `playlist/add`, `like/like`, `like/removeLike`. Pagination capped at 10–15 pages |
| **YTM Direct Stream** (`YTMClient.swift`) | `POST .../youtubei/v1/player?alt=json&key=...&prettyPrint=false` | `VISIONOS` (`0.1`, `X-YouTube-Client-Name: 101`) | Extracts `adaptiveFormats` audio URL (itag `140` -> `251` -> first audio) & `loudnessDb` |
| **YTM Timed Lyrics** (`YTMClient.swift`) | `POST /next` -> `POST /browse` | `IOS_MUSIC` (`7.01.05`, `X-YouTube-Client-Name: 26`) | Extracts `MUSIC_PAGE_TYPE_TRACK_LYRICS` -> `timedLyricsData` (`startTimeMilliseconds`/`endTimeMilliseconds`) |
| **YouTube InnerTube** (`InnerTubeClient.swift`) | In-page `fetch('/youtubei/v1/<endpoint>?key=...')` inside hidden `2x2` WebView | `SAPISIDHASH` from `SAPISID`/`__Secure-3PAPISID`, `X-Origin: https://www.youtube.com` | `browse`, `search`, `subscription/subscribe`, `subscription/unsubscribe`, `account/account_menu`; 60s idle teardown |
| **YouTube Hover Preview** (`HoverPreviewManager.swift`) | `POST https://www.youtube.com/youtubei/v1/player?prettyPrint=false` | `ANDROID_VR` (`1.60.19`), timeout `3.5s` | Direct MP4/HLS stream cached 300s in memory; falls back to muted WebView |
| **Google Search Suggest** (`NativeChrome.swift`) | `GET https://suggestqueries.google.com/complete/search?client=firefox&ds=yt&ie=utf-8&oe=utf-8&q=<q>` | None | 140ms debounce, max 8 suggestions |
| **LRCLib** (`LyricsManager.swift`) | `GET https://lrclib.net/api/get?artist_name=...&track_name=...` & `GET /api/search?q=...` | None | Synced LRC + plain fallback; cached in RAM + `Lyrics/*.lrc`; duration diff `<= 12s` |
| **Lyrics.ovh** (`LyricsManager.swift`) | `GET https://api.lyrics.ovh/v1/<artist>/<title>` | None | Plain text fallback when LRCLib misses |
| **SponsorBlock** (`YouTubeSponsorBlock.swift`, `YouTubeHighlightManager.swift`, `SmartTrimAnalyzer.swift`) | `GET https://sponsor.ajay.app/api/skipSegments?videoID=<id>&categories=[...]` | None (`5s` timeout in analyzer) | Categories: `sponsor, intro, outro, selfpromo, interaction, preview` and `poi_highlight` |
| **YouTube Heatmap** (`SmartTrimAnalyzer.swift`, `YouTubeHighlightManager.swift`) | `GET https://www.youtube.com/watch?v=<id>` | Chrome UA + `CONSENT=YES+...` cookie, `8s` timeout | Regex parses `timeRangeStartMillis` & `intensityScoreNormalized` (>0.1) |
| **Last.fm** (`ScrobbleServices.swift`) | `https://ws.audioscrobbler.com/2.0/` or proxy `https://mooziac.pages.dev/api/lastfm` | MD5 `api_sig` (direct) or server-signed (proxy); `15s` timeout | `auth.getToken`, `auth.getSession`, `track.updateNowPlaying`, `track.scrobble`; 500-item / 14-day retry queue |
| **ListenBrainz** (`ScrobbleServices.swift`) | `GET https://api.listenbrainz.org/1/validate-token`, `POST /submit-listens` | `Authorization: Token <token>`, `15s` timeout | `playing_now` & `single`; 401 disconnects, 429/5xx retries |
| **Listen Together** (`ListenTogetherManager.swift`) | `POST /rooms`, `GET /rooms/<code>`, `wss://.../ws/<code>` (`https://mooziac.pages.dev/api/jam`) | `clientId`, `name` query params; Cloudflare edge IP TLS/SNI fallback (`104.21.84.76`, `172.67.188.166`) | 15s WS ping, 2s drift check (`>1.8s` seek), exponential reconnect (`1..15s`) |
| **Updates & Telemetry** (`UpdateManager.swift`, `RatingPromptManager.swift`) | `GET https://api.github.com/repos/shirkeharsh/mooziac/releases/latest` (`10s`), `GET https://mooziac.pages.dev/api/version-check` (`4s`), `GET .../api/track?event=...` (`3s`) | `User-Agent: Mooziac/<ver>`, `httpShouldHandleCookies = false` | Checks semver `tag_name`, downloads `.zip` release asset |
| **yt-dlp Helper** (`DependencyManager.swift`) | `GET https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos` | `60s` req / `300s` resource timeout | Checked once per 7 days on launch |
| **Discord Rich Presence** (`DiscordRPCManager.swift`) | Unix socket `/tmp/discord-ipc-0..9` (`\\.\pipe\discord-ipc-0..9` on Windows) | `client_id: "1537169013174435870"`, `SO_RCVTIMEO/SNDTIMEO = 2s` | Opcode 0 handshake, Opcode 1 `SET_ACTIVITY` (Listening, type 2), 4s timer / 12s refresh, backoff `4..60s` |
