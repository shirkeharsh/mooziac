package app.mooziac.ui.screens

import app.mooziac.core.data.AppFont
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ProgressBarStyle
import app.mooziac.core.data.ProgressBarVisibility
import app.mooziac.core.sync.SyncGroup

internal enum class SettingsPage(val title: String, vararg val settings: String) {
    ACCOUNT("Account & Sync",
        "Google / YouTube Music", "Sign in", "Sign out", "Auto-sync", "Wi-Fi only", "What to sync", "Sync status", "Sync now",
        *SyncGroup.entries.map { it.label }.toTypedArray()),
    AUDIO("Audio & Playback",
        "Streaming quality", "Audio quality", "Wi-Fi quality", "Mobile quality", "Home video quality", "Music videos", "Automatic", "Data Saver", "Current audio", "Codec", "Bitrate", "Lossless", "FLAC", "ALAC",
        "Equalizer", "10-band Equalizer", "System Equalizer", "Studio Clarity", "SponsorBlock", "Skip Silence", "Background Playback"),
    APPEARANCE("Appearance & Player",
        "App Theme", "OLED", "Adaptive", "Crystal Glass", "Player Themes", "Progress Bar Style", "Progress Bar Visibility",
        "Lyrics style", *LyricsStyle.entries.map { it.title }.toTypedArray(),
        "Button animation", "Play", "Pause", "Next", "Previous", *ButtonAnimation.entries.map { it.title }.toTypedArray(),
        "App Font", "Fonts", *AppFont.entries.map { it.title }.toTypedArray(),
        *NowPlayingTheme.entries.map { it.title }.toTypedArray(),
        *ProgressBarStyle.entries.map { it.title }.toTypedArray(),
        *ProgressBarVisibility.entries.map { it.title }.toTypedArray()),
    SPACES("Mooziac Spaces", "Customize Home", "Home tiles", "Tile proportions", "Speed Dial", "Autoplay",
        "Thumbnail quality", "HD thumbnails", "Preview quality", "Adaptive layout", "Pinned playlist"),
    STORAGE("Downloads & Storage",
        "Download quality", "Audio quality", "Default format", "Download format", "Automatic", "Saved downloads", "Wi-Fi only", "Original", "M4A", "Opus", "MP3", "Stream cache", "Cache limit", "Clear cache"),
    PERFORMANCE("Performance", "Low Power Mode", "Keep Screen On", "Battery Optimization", "Data Saver"),
    PRIVACY("Library & Privacy", "Default Launch Tab", "Private Session", "Explicit Content Filter"),
    CONTROLS("Controls & Touch", "MooziTouch", "Pause on Disconnect", "Resume on Bluetooth", "Offline Mode"),
    SOCIAL("Social & Integrations",
        "Listen together", "Display Name", "Start a Lounge", "Join a Lounge", "Lounge code", "Scrobbling", "Last.fm", "ListenBrainz", "Discord Rich Presence"),
    UPDATES("Updates & About", "Auto Updates", "Check for Updates", "Version"),
}

private fun String.searchKey() = lowercase().filter { it.isLetterOrDigit() }

internal fun matchingPages(query: String): List<Pair<SettingsPage, String?>> {
    val term = query.searchKey()
    if (term.isEmpty()) return SettingsPage.entries.map { it to null }
    return SettingsPage.entries.mapNotNull { page ->
        val hits = page.settings.filter { term in it.searchKey() }
        if (term !in page.title.searchKey() && hits.isEmpty()) null
        else page to hits.take(3).joinToString(" · ").ifEmpty { null }
    }
}
