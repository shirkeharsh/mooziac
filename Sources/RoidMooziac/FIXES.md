# Mooziac – YouTube fixes

## 1. Feed refreshed every time you tapped YouTube
Cause: feed, tab, search text and scroll position were `remember {}` state inside `YouTubeHomeScreen`. Leaving the
screen (Settings, Music <-> YouTube switch, rotation) threw it away and `LaunchedEffect(Unit)` reloaded from scratch.
Fix: state moved to `core/youtube/YouTubeFeedState.kt` (held by `AppGraph.ytFeed`).
- Re-entering the screen restores feed + scroll position, no network call.
- Each tab (For You, Trending, Music...) is cached 20 min, switching between tabs is instant.
- Refresh happens only when: first launch, feed older than 45 min, you tap the already-selected tab, or you
  close the player after watching something new (For You only).
- Clearing a search returns to the tab you were on instead of forcing "For You".

## 2. Recommendations that learn from what you watch
New `core/youtube/YouTubeTasteStore.kt` (stored in `files/yt_taste.json`, on-device only).
- Records each video you open; counts it as "engaged" after ~20 s / 30 %; a Like boosts it more.
- For You = "Up next" lists of your latest watches (newest strongest) + YouTube's own feed, ranked by channel and
  title-keyword affinity, already-watched videos removed, same channel never 3 in a row.
- Infinite scroll keeps expanding older watches' "Up next" lists first, then YouTube's continuation.
- "Saved" tab now also shows your recent watch history.

## 3. Videos taking forever to start (StreamResolver / player)
- Video resolved through WEB first, which waited for the PoToken WebView (up to 15 s) + cipher solving + up to
  6 sequential 6 s probes. Now: ANDROID_VR (direct URLs, no PoToken) first; other clients are staggered in
  (1.8 s video / 1.2 s audio) and the first success wins, losers are cancelled.
- Audio and video probes run in parallel; probe timeout 6 s -> 4 s; PoToken timeout 15 s -> 8 s;
  yt-dlp last resort capped at 20 s; whole resolve capped at 45 s (fails fast with "Tap to retry").
- Resolved URLs cached (until their `expire`, max 4 h) and concurrent resolves de-duplicated, so replays, quality
  or audio/video toggles and retries are instant.
- A playback error now triggers one automatic retry with a freshly resolved URL; manual retry invalidates cache.
- Prefers H.264 (avc1) among same-resolution video streams (hardware decoded everywhere, fast start).
- Native clients use 4 MiB range requests instead of 512 KiB (web/PoToken clients keep 512 KiB).
- ExoPlayer starts after 0.8 s buffered (was 2.5 s).
- Lyrics lookup skipped for video playback.

## 4. Shorts repeat when reopening the feed
- Pulling down at the first Short refreshes the feed; there is no refresh button. Refreshing or re-entering Shorts asks for a fresh batch and avoids the current batch and watched Shorts when fresh results exist.
- Home Shorts and `#shorts` are fetched in parallel; the base Shorts appear immediately, then history-based related Shorts are appended in the background.
- Shorts playback has a dedicated YouTube-client resolver with a 14-second bound and no yt-dlp or NewPipe fallback.
- Shorts plays are saved in the on-device taste profile. Watch completion, likes and dislikes influence future Shorts ranking across app launches.
- Refreshed batches return the pager to the first card; loading another page does not reset the current card.

## 5. Next action missing from lock-screen and notification controls
- The media session exposes a custom Next action because the service's ExoPlayer only contains the current item while Mooziac keeps its queue separately.
- The action calls Mooziac's queue skip logic.

## 6. Downloads failing without a useful reason
- Download failures now retain and display the yt-dlp error (and stream-fallback error when one occurs) instead of collapsing to a generic “failed to produce media file” message.
- If MP3 transcoding fails, the direct-stream fallback no longer saves an AAC/M4A file under an MP3 label.
- Device logs identified the common failure: R8 altered Apache Commons Compress classes that yt-dlp's ZIP extractor loads reflectively during `YoutubeDL.init()` (`class ... is not a concrete class`). Added keep rules for those classes in `app/proguard-rules.pro`.
- Rebuild/install and retry downloads to verify the R8 keep rules resolve the initialization failure.

## 7. Apple Music-style lists and player controls
- Settings and Library sections no longer sit in rounded glass cards; they use open, grouped rows with subtle theme-aware hairline dividers.
- Track, playlist, local audio, and download history rows use the same flat list styling.
- Now Playing controls and the bottom action dock no longer have glass button/pill backgrounds. Existing player dividers use the same lighter line treatment.
- Colors use the active theme tokens, so this styling carries across all themes.

## 8. Dynamic YouTube Music Home recommendations
- `FEmusic_home` sections are parsed from all available section renderer types, including songs, albums, artists, playlists, and browse tiles; section titles, artwork, endpoints, and item browse IDs are retained.
- Guest requests work without Google login. An available cookie is used for signed-in recommendations; in-memory results are cached by session and locale for 20 minutes.
- Continuation pages append as the user reaches the end of the homepage. Repeated sections/tokens are guarded, and a failed continuation can be retried without discarding loaded content.
- The existing Home carousels connect songs to playback and albums, artists, playlists, and browse tiles to their existing detail/browse flows.

## 9. Compact Library categories
- Reduced shortcut/category row padding and kept thin dividers with centered icons, labels, and chevrons.
- Added monochrome outline category icons; retained a filled heart for YouTube Music Liked.
- Removed the Songs category row.

## 10. Explore and consistent list styling
- Renamed the Browse destination to Explore and load its dynamic `FEmusic_explore` sections using the same InnerTube section parser as Home.
- Added signed-in cookie support, guest access, locale/session caching, continuation loading, retry handling, and additional chart shelves.
- Songs play into the existing player; albums, playlists, artists, and genre/mood tiles open their existing detail and browse flows.
- History, Search results, collection track lists, Settings, and Library use compact open rows with theme-aware hairline dividers. Artwork and carousel tiles remain visually distinct content cards.

## Not verified
The Gradle wrapper could not start: it was blocked from creating its lock file under `~/.gradle`. The changes have not been compiled or tested on a device yet.

## Planned for later: beta app updater
- Add an App Updates section in Settings with the installed version, beta channel, Check for updates, release notes, download progress, and Install update.
- Publish a version manifest containing version code/name, release notes, ABI-specific APK URLs, and SHA-256 checksums. Increment `versionCode` for every release.
- Check on app launch and periodically. Add Firebase Cloud Messaging later for release notifications while the app is closed; notification permission is required on Android 13+.
- Preserve the signing certificate for seamless APK updates. Current release builds use the debug signing key, so decide whether to retain it for existing testers or migrate them before wider beta distribution.
- APK updates should verify the package and checksum, then use Android's user-approved installer flow. Consider Google Play internal testing as a lower-maintenance alternative.
