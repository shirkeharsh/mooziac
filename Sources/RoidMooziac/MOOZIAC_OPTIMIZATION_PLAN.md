# Mooziac performance and YouTube sync plan

**For review · 15 December 2026**
Only this document changes. No build, benchmark, install or release has run. The findings below come from source review. Proposed defaults and performance targets still need approval and device testing.

## 1. Establish a baseline before optimizing

Target smooth motion at 60 Hz, with roughly 16.7 ms available per frame. Follow the display refresh rate on faster phones. Averages can hide the hitch when a cover loads or the player changes size. Look at slow frames and deadline misses using [Android rendering guidance](https://developer.android.com/topic/performance/vitals/render) and [Macrobenchmark frame metrics](https://developer.android.com/topic/performance/benchmarking/macrobenchmark-metrics).

During implementation, compare equivalent release builds on a lower-memory phone and a typical 60 Hz phone. Run each scenario five times under comparable thermal and network conditions, with cold and warm caches recorded separately.

| Scenario | What to record |
| --- | --- |
| Launch, scroll Home, Explore, Library and Search, reopen an album | First usable frame, slow frames, image bytes, duplicate requests |
| Open Now Playing, change tracks, show lyrics, dock and restore the mini player ten times | Frame deadlines, CPU time, layout passes and allocations |
| Swipe through 20 Shorts, minimize YouTube, switch to Music and return | UI frame misses, time to first video frame, rebuffer time, live decoders and audio ownership |
| Play music for ten minutes with screen on, then off. Repeat during downloads and sync | Process CPU, peak and settled memory (PSS), garbage collections, wakeups and any audio interruptions |

Use Perfetto to identify work on the main and render threads. Track P95 and P99 frame times. On Android 12+ also measure frame overruns. **Proposed acceptance target** is at least 99% of frames on time during repeatable warm scrolling and player transitions. Require lower CPU or memory use in the targeted scenario without a repeatable regression elsewhere. Investigate growing memory after repeated navigation. Record baseline and after values for every change.

## 2. Make two small, independent UI changes

### Remove the Liquid Glass progress style

- In `MooziacPreferences.kt`, replace both Liquid Glass defaults with **Classic**. Map saved `liquid_glass` values to Classic on first read and persist the migration once. Preserve valid choices.
- Remove the style from the enum, drawing and touch calculations in `PlayerProgress.kt`. The Settings picker uses the enum entries. Verify all seven remaining styles and previews.
- Keep progress visibility, seeking rules, track swipes, glass timer, artwork, mini player and navigation unchanged. Test upgrades with each saved style and a fresh install.

### Show only download progress

`DownloadService.kt` forwards `job.statusText` from `YtDlpDownloader.kt` for active and completed jobs. That exposes tool names, extraction stages and raw errors.

- Start with an indeterminate system progress bar. Once real progress is available, show only the bar and a percentage such as **64%**. Ignore placeholder percentages from preparation. Keep the Android app identity and per-job Cancel action.
- Build notification content from job state and numeric progress only. Exclude filenames, song titles, engine names, commands, URLs, logs and exception messages. Use a brief **Downloaded** or **Download failed** at the end and preserve tap-to-open. Put useful failure details inside Downloads.
- Keep the current half-second update limit for progress, skip unchanged values and deliver completion, failure and cancellation immediately. Test simultaneous jobs, queue handoff, retry, fallback, merging and service restart. Leave media playback and app update notifications alone.

## 3. Reduce CPU work during playback and animations

1. **Narrow UI updates.** `MooziacPlayerCoordinator.startPositionLoop()` publishes playback position every 250 ms. `MainActivity` observes the full player state and every download job. Give the app shell only the fields it renders. Collect changing time and progress in visible controls, lyrics and the active download row. Verify with recomposition counts.
2. **Preserve audio timing.** Keep the existing position loop for fades, SponsorBlock, scrobbling and sleep timing initially. Cache the current SponsorBlock preference and skip redundant controller volume writes after checking fades and normalization. Stop offscreen visual work independently of playback.
3. **Limit frame updates.** In `NowPlayingSheet.kt`, the disc clock can run in Full Artwork. Check which views need interpolated time. Animate only visible moving elements, stop when paused or hidden, and resynchronize on seek, speed change and resume. Read fast-changing values during drawing where possible, following [Compose performance guidance](https://developer.android.com/develop/ui/compose/performance/bestpractices).
4. **Keep the dock motion fluid.** `MiniPlayerDock.kt` changes dimensions each frame while `HomeScreen.kt` resizes a spacer beside History. Measure the endpoints once per layout change, animate an overlay using translation, clipping and scale, and settle the row once. Preserve the spring, artwork proportions, hit targets and swipe in both directions. Test interrupted drags and rotation.

## 4. Reduce image, blur and video overhead

- `MooziacApp.kt` rewrites supported image URLs to 1080 px or maximum resolution, including small covers. Request thumbnail sizes appropriate to the rendered size and screen density. Keep high resolution for Full Artwork and retain the existing 404 fallback. Reuse the current cover and cache palette extraction by artwork identity.
- Keep the foreground sharp. Reuse a smaller blurred background during motion if traces show blur is expensive. Retain the existing fallback on weaker devices. Measure cache hit rate and memory pressure before changing Coil’s current 25% memory cap.
- `ShortsPlayback.kt` already uses two player slots on low-memory phones and three otherwise, with a single-decoder fallback. Prioritize the visible clip, cancel obsolete prefetch during fast swipes and limit further preloading on poor connections or memory pressure. Compare buffering separately from frame rendering. Preserve one audible video, the floating YouTube player and paused, separate Music and YouTube sessions.

## 5. Add automatic YouTube sync in Settings

**Recommended first release** — automatically refresh supported account data into Mooziac after verified sign-in. Preserve existing actions such as explicitly liking a Short or subscribing. Keep automatic uploads, deletions and playback reporting separate for review.

### User controls

Under **Settings → YouTube account → Sync**, offer **Auto-sync** (on by default when signed in), **Sync now**, **Wi-Fi only** (off by default), category selection, last successful refresh and a short status with Retry. Explain what sync imports at sign-in. Turning auto-sync off cancels scheduled refreshes and keeps manual refresh available.

| Category | Implementation and limits |
| --- | --- |
| Music library | Verify liked songs, saved songs, albums, followed artists and saved or owned playlists with a signed-in account. Use `library` and `libraryContinuation` for supported collections. |
| Playlist contents | Read `playlist` and `playlistContinuation`. Preserve order and repeated tracks. Fetch metadata first and refresh changed contents in bounded batches. |
| YouTube | Verify subscriptions, liked videos, Watch Later and saved playlists separately. Enable each category only after its authenticated response and pagination are validated. |
| History | Refresh the available Music and video history separately using `musicHistory()` and `ytFeed("FEhistory")`. Identify limited results as recent history. Respect disabled history. Keep real repeat plays. |

Local files, downloaded media, private device playlists, Jam data and app preferences stay on the phone. Sync imports metadata and does not download whole music libraries.

### Implementation order

1. **Verify the account.** Connect the existing Settings sign-in and `AppGraph` session restore to one coordinator. Confirm the active account before syncing. The current `AccountInfo` model lacks a stable channel ID. Verify and expose one first, or isolate data by a random session identifier until identity is confirmed. Never use a display name as the key or put cookies in logs or work requests.
2. **Separate account data.** Add account-scoped tables and a tested upgrade from `MooziacDatabase` version 2. Keep local likes, playlists and history intact. Use remote IDs for collections and playlist entry IDs or ordered positions for members. The current local playlist key cannot represent repeated tracks.
3. **Handle partial results.** `YtmScreens.kt` currently reads one page and converts failures to an empty list. Stage pages on disk, detect repeated continuation tokens and publish a collection atomically after success. Distinguish a verified empty result from an expired login, missing field or failed request. Retain the last good copy on failure. Show cached results immediately in Library and History.
4. **Schedule efficiently.** Start after sign-in, refresh stale data on foreground return and propose a six-hour background interval when connected. Use [WorkManager unique work](https://developer.android.com/develop/background-work/background-tasks/persistent/how-to/manage-work) and one shared per-account lock across scheduled and manual requests. Prioritize playback, back off on timeouts or rate limits and stop retries on expired authorization.
5. **Handle account changes.** On logout or switch, cancel jobs, reject late responses, clear account-only caches from view and remove signed-out account data. Test switching mid-page and signing in again offline. Never clear the local library.
6. **Consider two-way sync separately.** If approved, add explicit controls for new likes, follows, playlist edits and watch-history reporting. Confirm endpoint behavior, handle conflicts and retry without duplicate writes. Offer a reviewed import for old local playlists before sending anything.

## 6. Verify each stage before release

Keep the notification, style, animation, image and sync changes independently reversible. Put background sync behind a switch and use additive database migrations. Check offline startup, flaky networks, empty and multi-page libraries, duplicate tracks, revoked sessions, process restart and account switching. Run playback checks for queue restoration, Bluetooth, lock screen, PiP, Jam, sleep timer, crossfade, seek gestures and downloads. Hold any stage that causes audio overlap, missing data or repeatable performance regressions.

## What the GitHub review informed

- BitChord builds native progress from queue state and keeps a cancellation action. Mooziac can use that separation while showing less text. Its playback tracker also illustrates why writing account history needs a separate decision. See [BitChord DownloadService](https://github.com/kushagrasinghx/BitChord/blob/main/app/src/main/java/com/music/bitchord/download/DownloadService.kt) and [PlaybackTracker](https://github.com/kushagrasinghx/BitChord/blob/main/app/src/main/java/com/music/bitchord/data/innertube/PlaybackTracker.kt).
- LiMusic documents account-backed music collections, local use while signed out and a deliberate transfer of local data. Its release notes mention screen-off resource use and duplicate play counts. See [LiMusic for Android](https://github.com/SimoHypers/limusic-android) and [LiMusic releases](https://github.com/SimoHypers/limusic-android/releases). Its implementation files were unavailable during this review. These are feature references, and neither repository establishes a performance result for Mooziac.
