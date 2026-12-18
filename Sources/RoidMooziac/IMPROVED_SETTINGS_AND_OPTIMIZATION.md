# Mooziac Settings Redesign & BitChord Integration Plan

## 1. Settings UI Redesign

### Current Issues
- 9 top-level sections with flat structure
- `YouTube Sync` nested under `Account` but could be standalone
- `Listen Together` has complex conditional rendering
- No search functionality
- Inconsistent spacing and visual hierarchy
- `Performance` section only has "Low Power Mode"

### Professional Redesign

**Restructured Sections** (based on user behavior patterns):

| Current | Proposed | Rationale |
|---------|----------|-----------|
| Account | **Accounts & Sync** | Merge Google sign-in + YouTube sync settings |
| YouTube Sync | (merged above) | Reduces redundancy |
| Performance | **Playback Performance** | Add sponsor block, skip silence alongside low power |
| Now Playing | Keep | Core aesthetic settings |
| Playback | **Audio Features** | SponsorBlock, skip silence, background playback |
| Listen Together | **Social** | Group jam features together |
| Scrobbling & Integrations | **Social & Sharing** | Last.fm, ListenBrainz, Discord |
| Storage | Keep | Storage management |
| Updates | Keep | Auto-update checking |

**Visual Design Improvements:**

- **Search bar at top** (iOS-style): `TextField` with "Search settings" placeholder, always visible
- **Section headers**: Uppercase, 11.5sp SemiBold with letter-spacing, padded start 16dp, color `textTertiary`
- **List items**: `heightIn(min = 56.dp)` for taller, more tappable items
- **Spacing**: Consistent 8dp vertical rhythm between rows, 16dp section margins
- **Toggle switches**: Use `switchColors` consistently, add `onClick` ripple effect
- **Chevron indicators**: `Icons.Rounded.ChevronRight` size 20dp, tint `textTertiary`
- **Progress indicators**: When downloading/update available, show circular progress with `tokens.accent` color

**iOS-Material Hybrid Pattern:**

```
┌─────────────────────────────────────┐
| 🔍 Search settings                    │
├─────────────────────────────────────┤
| ACCOUNTS & SYNC                       │
| • Google / YouTube Music              │
|   → Signed in / Sign out              │
| • Auto-sync                           │
|   • Wi‑Fi only                        │
|   • What to sync ▼                    │
| LOW POWER MODE                       │
| • Reduce blur, animations…           │
│─────────────────────────────────────│
| NOW PLAYING                           │
| • Player Themes → ►                   │
| • Progress Bar Style → ►              │
| • Progress Bar Visibility → ►         │
│─────────────────────────────────────│
| PLAYBACK                              │
| • SponsorBlock ✓                     │
| • Skip Silence                         │
| • Background Playback ✓               │
│─────────────────────────────────────│
| SOCIAL                                │
| • Listen Together                      │
| • Scrobbling & Integrations            │
│─────────────────────────────────────│
| STORAGE                               │
| • Stream Cache: 120 MB • 5 downloads  │
│─────────────────────────────────────│
| UPDATES                               │
| • Auto Updates ✓                     │
| • Check for Updates                   │
└─────────────────────────────────────┘
```

**Key UX Improvements:**

- **Progressive disclosure**: Sync groups collapse/expand on tap
- **Context-aware subtitles**: Show current state (e.g., "Last synced 2h ago")
- **Inline actions**: "Sync now" appears only when sync is idle with groups selected
- **Quick preferences**: Auto-update switch always visible with subtle subtitle
- **Theme preview**: Inline swatch next to "Player Themes" title

## 2. BitChord Integration & Learnings

### Why BitChord is Better (From `MOOZIAC_OPTIMIZATION_PLAN.md`)

**Line 82 Reference:**
> BitChord builds native progress from queue state and keeps a cancellation action. Mooziac can use that separation while showing less text. Its playback tracker also illustrates why writing account history needs a separate decision.

### Key BitChord Advantages

| BitChord Feature | Mooziac Current | Improvement |
|------------------|-----------------|-------------|
| **Native progress from queue state** | Player position loop every 250ms (`MooziacPlayerCoordinator.startPositionLoop()`) | Less CPU overhead, more accurate progress when queue changes |
| **Explicit cancellation actions** | Download service exposes raw errors, tool names, commands, URLs | Cleaner UI, better error handling, can dismiss operations gracefully |
| **Playback tracker separation** | Mixed sync/playback state in `MooziacPreferences.kt` | Clearer architecture, easier to reason about data consistency |
| **Download progress sanitization** | Exposes filenames, song titles, engine names, commands, URLs, logs | Professional UI, respects user privacy, faster rendering (show only bar + percentage) |
| **Concern separation** | Tight coupling in preferences and download service | Independent optimization, safer migrations, less risk of regressions |

### Applied Features from BitChord

**1. Download Cache Section** (Settings → Storage)
```
- **Before**: "Stream Cache: X MB • Y downloads" with raw error details
- **After** (BitChord-style): Show only indeterminate bar + percentage
  - e.g., "64% downloaded" 
  - Ignore placeholder percentages from preparation
  - Keep Android app identity and per-job Cancel action
  - Exclude: filenames, song titles, engine names, commands, URLs, logs
```

**2. Progress Style Cleanup**
- **Remove Liquid Glass** from enum and drawing code (already planned)
- Map saved `liquid_glass` values to `Classic` on first read
- Keep 7 remaining styles: Classic, Waveform, Minimal, Spotify, Dotted, Vinyl, Gradient

**3. Playback Tracker Decoupling**
- Separate: playback tracker, download progress, account history
- Mooziac currently has tighter coupling in `MooziacPreferences.kt` and `DownloadService.kt`
- **Benefit**: Independent optimization, safer database migrations

**4. Account History Separation** (Optimization Plan Item 5)
- Per the plan: "Consider two-way sync separately"
- Add explicit controls for new likes, follows, playlist edits
- Confirm endpoint behavior, handle conflicts and retry without duplicate writes
- Offer reviewed import for old local playlists before sending anything

## 3. Implementation Roadmap

### Phase 1: Foundation (Weeks 1-2)
- [ ] Add search bar at top of SettingsScreen
- [ ] Restructure sections per the new grouping
- [ ] Apply visual design improvements (spacing, typography, shadows)
- [ ] Remove Liquid Glass progress style, migrate to Classic

### Phase 2: BitChord Features (Weeks 3-4)
- [ ] Sanitize download progress display (bar + percentage only)
- [ ] Decouple playback tracker from position loop
- [ ] Add explicit cancellation actions for downloads
- [ ] Separate account history sync from core playback state

### Phase 3: Advanced (Weeks 5-6)
- [ ] Implement queue-state-based progress (BitChord approach)
- [ ] Add two-way sync controls (likes, follows, playlist edits)
- [ ] Implement progressive sync with six-hour background interval
- [ ] Add account change handling (logout/switch cleanup)

### Phase 4: Polish (Weeks 7-8)
- [ ] Bottom sheet enhancements for theme picker
- [ ] Dialog improvements (Discord, Last.fm token entry)
- [ ] Expandable sections for complex groups (sync categories)
- [ ] Performance verification across all changes

## 4. Key Principles (Combined)

1. **Separate concerns at the data layer** - BitChord + optimization plan
2. **Show only what users need** - iOS/Material hybrid patterns
3. **Progressive disclosure** - Complex options collapse by default
4. **Professional error handling** - Sanitized messages, graceful dismissal
5. **Independent optimization** - Each feature can be optimized without breaking others
6. **Privacy-first UI** - Don't expose raw technical details to users