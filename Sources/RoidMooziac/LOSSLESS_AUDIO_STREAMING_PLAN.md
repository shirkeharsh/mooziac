# Lossless Audio Streaming Implementation Plan

## Overview
Implement lossless audio streaming support in Mooziac, inspired by BitChord's approach and modern music streaming standards. This adds FLAC/ALAC streaming as an audio quality option alongside existing MP3/AAC/Opus formats.

## 1. Audio Format Definitions

### Add to `DownloadFormat` enum (`YtDlpDownloader.kt`):

```kotlin
enum class DownloadFormat(
    val label: String,
    val ytAudioFormat: String,   // yt-dlp format code/extension
    val defaultExt: String,     // file extension
    val mimeType: String,       // MIME type
    val isVideo: Boolean,
) {
    M4A("M4A", "m4a", "m4a", "audio/mp4", false),
    MP3("MP3", "mp3", "mp3", "audio/mpeg", false),
    OPUS("Opus", "opus", "opus", "audio/ogg", false),
    MP4_VIDEO("MP4 Video", "", "mp4", "video/mp4", true),
    
    // NEW: Lossless formats
    FLAC("FLAC", "flac", "flac", "audio/flac", false),
    ALAC("ALAC", "alac", "m4a", "audio/mp4", false),  // Apple Lossless in MP4 container
}
```

### Add `bitrate` property for display:

```kotlin
enum class DownloadFormat(
    ...
) {
    M4A(..., bitrate = 256),     // AAC default
    MP3(..., bitrate = 320),    // MP3 default  
    OPUS(..., bitrate = 160),
    MP4_VIDEO(..., bitrate = 0),
    
    // NEW:
    FLAC(..., bitrate = 1411),  // CD quality / lossless
    ALAC(..., bitrate = 1411),  // Apple lossless
}
```

## 2. Streaming Resolution (Core Change)

### Modify `StreamResolver.resolve()` to select lossless formats:

Current flow (line 802-806):
```kotlin
val bestAudio = formats.filter {
    val vc = it.vcodec.orEmpty()
    val ac = it.acodec.orEmpty()
    (vc.isBlank() || vc == "none") && ac.isNotBlank() && ac != "none"
}.sortedByDescending { it.abr }.firstOrNull()
```

**New flow**: When "Lossless" quality selected, filter for highest bitrate/audio quality:

```kotlin
private fun selectAudioFormat(formats: List<PlayerResponse.StreamingData.Format>,
                              quality: AudioQuality): PlayerResponse.StreamingData.Format? {
    return when (quality) {
        AudioQuality.LOSLESS -> formats.filter {
            it.acodec?.startsWith("FLAC") == true || 
            it.acodec?.startsWith("ALAC") == true ||
            it.bitrate?.coerceAtLeast(4000000L) != null  // 4Mbps+ = lossless tier
        }.sortedByDescending { it.bitrate ?: 0 }.firstOrNull()
        
        AudioQuality.HIGH -> formats.filter {
            it.abr >= 256_000 && it.abr < 400_000L
        }.sortedByDescending { it.abr }.firstOrNull()
        
        AudioQuality.STANDARD -> formats.filter {
            it.abr >= 128_000 && it.abr < 256_000L
        }.sortedByDescending { it.abr }.firstOrNull()
        
        AudioQuality.LOW -> formats.filter {
            it.abr < 128_000L
        }.sortedByDescending { it.abr }.firstOrNull()
    }
}
```

### Add `AudioQuality` enum:

```kotlin
enum class AudioQuality(
    val id: String,
    val title: String,
    val bitrateRange: String,
) {
    LOW("low", "Low", "Below 128 kbps"),
    STANDARD("standard", "Standard", "128–256 kbps"),
    HIGH("high", "High", "256–320 kbps"),
    LOSLESS("lossless", "Lossless", "FLAC/ALAC (1411 kbps)"),
}
```

## 3. Player Configuration for Lossless

### Modify `MooziacPlaybackService` or audio player setup:

Lossless audio requires:
- **ExoPlayer**: Use `AudioProcessor` chain with `LosslessAudioProcessor` (Android API 21+)
- **Buffer size**: Increase buffer for larger frame sizes (FLAC frames can be larger)
- **Network threshold**: Pre-warm/cache first 2-3 seconds due to larger initial data

**ExoPlayer initialization** (conceptual):

```kotlin
// In playback service or player coordinator
val audioSession = AudioAttributes.Builder()
    .setUsage(AudioAttributes.USAGE_MEDIA)
    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
    .build()

val format = AudioFormat.Builder()
    .setSampleRate(44100)  // CD quality
    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
    .build()

// For lossless streaming with ExoPlayer:
player.setAudioAttributes(audioSession)
player.setVideoScalingMode(VideoScalingMode.SCALE_TO_FIT_KEEP_ASPECT)
```

### Bandwidth-aware quality switching:

Similar to `ShortsPlayback.kt` line 161-164:

```kotlin
// In streaming resolution
fun targetBitrate(): Int = when {
    isLowPower -> 256_000L    // 256kbps max
    isMeteredConnection -> 1_411_000L  // Lossless only on Wi-Fi
    else -> 256_000L  // Default high quality
}
```

## 4. Settings Integration

### Add to SettingsScreen (`SettingsScreen.kt`):

**New section: "Audio Quality"** (added to the Playback or new section):

```kotlin
item {
    SettingsSection(title = "Audio Quality") {
        SettingsRow(
            icon = Icons.Rounded.Audio,
            title = "Streaming Quality",
            subtitle = "Select audio quality for streaming",
            trailing = { SettingsChevron() },
        ) {
            // Quality selector bottom sheet
        }
    }
}
```

### Quality selector bottom sheet:

```kotlin
@Composable
private fun AudioQualityPicker(
    selectedQuality: AudioQuality,
    onSelect: (AudioQuality) -> Unit,
    tokens: MooziacTokens,
) {
    ModalBottomSheet(
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Streaming Audio Quality", fontWeight = FontWeight.Bold)
            Divider()
            val choices = listOf(
                AudioQuality.LOW to "Data Saver",
                AudioQuality.STANDARD to "Normal",
                AudioQuality.HIGH to "High Quality",
                AudioQuality.LOSLESS to "Lossless (FLAC/ALAC)",
            )
            choices.forEach { (quality, label) ->
                ProgressChoice(
                    title = label,
                    selected = selectedQuality == quality,
                    onClick = { onSelect(quality) }
                )
            }
        }
    }
}
```

## 5. Download Quality Integration

### Update `YtDlpDownloader.enqueueTrack()`:

Add format selection parameter:

```kotlin
fun enqueueTrack(
    track: MooziacTrack, 
    format: DownloadFormat = DownloadFormat.M4A,
    quality: AudioQuality = AudioQuality.STANDARD
) {
    // Pass quality to yt-dlp via format selection
    val ytFormat = when (quality) {
        AudioQuality.LOSLESS -> "-x -f bestaudio[acodec^=FLAC]"  // or similar yt-dlp filter
        AudioQuality.HIGH -> "-f best[bitaudio>256k]"
        else -> format.ytAudioFormat  // M4A/MP3/OPUS default
    }
    // ... existing enqueue logic
}
```

### Update Library download options:

```kotlin
// In LibraryScreen.kt format chooser
choices.forEach { (fmt, label) ->
    // Add AudioQuality option alongside DownloadFormat
}
```

## 6. Bandwidth & Data Saving Features

### Metered connection handling (from `ShortsPlayback.kt` pattern):

```kotlin
// In StreamResolver or playback service
val isMetered = connectivityManager.isActiveNetworkMetered

// When auto-selecting quality:
fun autoSelectQuality(networkType: NetworkType): AudioQuality = when {
    networkType == NetworkType.METERED -> AudioQuality.STANDARD
    networkType == NetworkType.UNKNOWN -> AudioQuality.LOW
    isLowPower -> AudioQuality.LOW
    else -> AudioQuality.HIGH
}
```

### Cache strategies for lossless:

- **Pre-buffer**: Cache first 10-15 seconds of lossless stream
- **Adaptive**: Start standard, upgrade to lossless if bandwidth allows
- **Download fallback**: Offer "Download lossless" option in three-dot menu

## 7. BitChord Integration Patterns

Per `MOOZIAC_OPTIMIZATION_PLAN.md` line 82:
> BitChord builds native progress from queue state and keeps a cancellation action.

Apply to lossless streaming:
- **Queue-state progress**: Build progress from queue position, not position loop
- **Cancellation action**: Explicit stop/clear for lossless streams
- **Playback tracker separation**: Keep lossless tracker separate from standard audio

## 8. Performance Considerations

| Consideration | Standard (MP3/AAC) | Lossless (FLAC/ALAC) |
|--------------|-------------------|---------------------|
| **Bitrate** | 128-320 kbps | 1411 kbps (CD quality) |
| **Data usage** | 1 MB/minute | 10 MB/minute |
| **Buffer requirement** | 2-3 seconds | 10-15 seconds |
| **CPU for decode** | Lightweight | Moderate (FLAC decode) |
| **Network requirement** | 3G/4G OK | Wi-Fi recommended |
| **Quality loss** | None perceptible to most | Bit-perfect from source |

## 9. Implementation Roadmap

### Phase 1: Foundation (Weeks 1-2)
- [ ] Add `AudioQuality` enum
- [ ] Extend `DownloadFormat` with FLAC/ALAC
- [ ] Modify `StreamResolver` to filter by audio quality
- [ ] Add audio quality setting in SettingsScreen

### Phase 2: Streaming (Weeks 3-4)
- [ ] Implement quality-aware format resolution
- [ ] Add bandwidth metered connection handling
- [ ] Update ExoPlayer/audio source configuration
- [ ] Test lossless streaming on devices

### Phase 3: UI/UX (Weeks 5-6)
- [ ] Add Audio Quality picker bottom sheet
- [ ] Integrate into Playback screen
- [ ] Add data usage warnings
- [ ] Default quality per network type

### Phase 4: Downloads (Weeks 7-8)
- [ ] Add quality selection in download sheet
- [ ] yt-dlp format filtering for lossless
- [ ] Convert existing downloads to lossless if source allows
- [ ] Manage storage warnings for large files

## 10. User Controls

### Quality defaults per scenario:
- **Mobile data**: Standard (256kbps)
- **Wi-Fi**: High (320kbps) or Lossless (toggle)
- **Low Power Mode**: Low (128kbps)
- **Metered network**: Standard with warning

### User overrides:
- "Always stream lossless on Wi-Fi"
- "Data saver mode: limit to 256kbps"
- "Upgrade to lossless when on Wi-Fi"

## Summary

By implementing lossless audio streaming, Mooziac can:
1. **Competitive parity**: Match Spotify "Lossless", Apple Music Lossless, Tidal qualities
2. **User choice**: Let power users hear full fidelity when hardware/network allows
3. **Data awareness**: Automatic quality downgrade on mobile/low power
4. **BitChord alignment**: Separate playback tracker, queue-state progress, explicit cancellation

The key is **quality-aware format selection** at the stream resolution layer, with **bandwidth-aware defaults** and **user-configurable preferences** per network type.