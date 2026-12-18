# Mooziac Android smoothness review

This is a source review. It includes a repeatable test plan for the interactions most likely to drop frames. On-device frame times are still unmeasured.

## Changes to verify first

- Dismiss lyrics slowly by dragging, then with the arrow. The outgoing lyrics should keep their layout until the sheet clears the screen. Cancel a drag halfway and check that highlighting resumes at the current word.
- Scroll the Artists and Albums lists with thousands of tracks. Deduplication and grouping now run on a background dispatcher. Download status uses an index by song ID. Check that the list updates after device scans.
- Return to Home after playing a music video. Recently played videos move out of the fresh results when alternatives exist. The Home video tile also drops the currently playing item when possible. YouTube may still return the same candidates.
- Switch between a playlist and YouTube in a stack. The shortcut beside Account should disappear only when a YouTube page is showing. Confirm autoplay stops while editing, in power saver and in data saver.
- Change Lounge lock settings while music plays. A change to membership or moderation alone should leave playback uninterrupted.

## Where to profile next

| Area | Trace to inspect | Next experiment if the trace shows missed frames |
| --- | --- | --- |
| Mini player entering or leaving Home | In MiniPlayerDock.kt, MovingMiniPlayer reads motion.progress during composition and changes requiredSize. HomeScreen.kt also animates margins and tile dimensions. | Isolate the moving overlay, read translation and alpha inside graphicsLayer and measure changing bounds in layout. Check text and cover proportions at both ends. |
| Karaoke | In KaraokeLyricsStage.kt, watch composition during word boundaries and GPU time for blurred inactive lines. | Update the highlight in drawing, keep line layout stable and test the existing reduced-effects path on a budget phone. |
| Home video previews | Watch decoder creation, memory peaks and garbage collection when both slots show video. Compare Maximum with Standard and autoplay off. | If two decoders cause dropped frames, let only the most recently touched tile autoplay on constrained devices. Reduce prefetch before reducing visible image quality. |
| Library and artwork | Compare cold and warm artwork caches and the first scroll after a scan. | Check image decode size against the displayed bounds. Cache the grouping index across visits if grouping is still costly. |

Android recommends [deferring state reads until the latest possible phase](https://developer.android.com/develop/ui/compose/performance/bestpractices) and [loading images at the size they will be displayed](https://developer.android.com/develop/ui/compose/graphics/images/optimization).

## Measurement and regression checks

1. Compare equivalent release-like, profileable builds with the same tracks, connection, settings and thermal conditions on a budget 60 Hz phone and a 90 or 120 Hz phone. Repeat each interaction at least ten times with a warm cache and capture cold starts separately.
2. Use Macrobenchmark [FrameTimingMetric](https://developer.android.com/topic/performance/benchmarking/macrobenchmark-metrics). Compare p50, p95 and p99 frameDurationCpuMs. On Android 12 and later, also compare frameOverrunMs and count frames above zero. Look at the slow frames in Perfetto to distinguish main-thread work, rendering and decoder stalls.
3. Repeat after disabling autoplay, then with low power mode. Verify that each change reduces slow frames without cutting off audio or breaking gestures. Check landscape, split screen, larger fonts and a small display.
4. After identifying stable startup and playback paths, record an app-specific [Baseline Profile](https://developer.android.com/topic/performance/baselineprofiles/overview) for startup, Home, player, lyrics and Library. Measure its effect separately.

## Lounge interoperability checks

Run once with Android hosting and again with Mac hosting. Approve a guest, then try play, pause, seek, skip and selecting a queued song. With host-only controls enabled, the guest should still be able to append songs and Sync locally. A locked lobby should block new arrivals while existing guests remain connected. Background the Android host, request access from another device and tap the alert. Check both approval and denial. This alert requires a live room connection and notification permission.
