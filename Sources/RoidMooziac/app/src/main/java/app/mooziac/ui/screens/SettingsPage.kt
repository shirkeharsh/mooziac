package app.mooziac.ui.screens

import android.content.Context
import androidx.annotation.StringRes
import app.mooziac.R
import app.mooziac.core.data.AppFont
import app.mooziac.core.data.ButtonAnimation
import app.mooziac.core.data.CdStyle
import app.mooziac.core.data.LyricsStyle
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ProgressBarStyle
import app.mooziac.core.data.ProgressBarVisibility
import app.mooziac.core.sync.SyncGroup

internal enum class SettingsPage(@StringRes val titleRes: Int, val title: String, vararg val settings: String) {
    ACCOUNT(R.string.settings_page_account, "Account & Sync",
        "Google / YouTube Music", "Sign in", "Sign out", "Auto-sync", "Wi-Fi only", "What to sync", "Sync status", "Sync now",
        *SyncGroup.entries.map { it.label }.toTypedArray()),
    AUDIO(R.string.settings_page_audio, "Audio & Playback",
        "Streaming quality", "Audio quality", "Wi-Fi quality", "Mobile quality", "Home video quality", "Music videos", "Automatic", "Data Saver", "Current audio", "Codec", "Bitrate", "Lossless", "Lossless Addons", "Add Custom Addon", "Sources", "Provider URL", "FLAC", "ALAC",
        "Equalizer", "10-band Equalizer", "System Equalizer", "AutoEQ", "Headphone Preset", "Studio Clarity", "SponsorBlock", "Skip Silence", "Crossfade", "Gapless", "Background Playback"),
    APPEARANCE(R.string.settings_page_appearance, "Appearance & Player",
        "App Theme", "OLED", "Adaptive", "Crystal Glass", "Player Themes", "Progress Bar Style", "Progress Bar Visibility",
        "Lyrics style", *LyricsStyle.entries.map { it.title }.toTypedArray(),
        "Button animation", "Play", "Pause", "Next", "Previous", *ButtonAnimation.entries.map { it.title }.toTypedArray(),
        "App Font", "Fonts", *AppFont.entries.map { it.title }.toTypedArray(),
        *NowPlayingTheme.entries.map { it.title }.toTypedArray(),
        "CD Style", *CdStyle.entries.map { it.title }.toTypedArray(),
        *ProgressBarStyle.entries.map { it.title }.toTypedArray(),
        *ProgressBarVisibility.entries.map { it.title }.toTypedArray()),
    LANGUAGE(R.string.settings_page_language, "App Language & Lyrics",
        "Language", "App Language", "Locale", "Translation", "Hindi", "Spanish", "Portuguese", "French", "German", "Japanese", "Korean", "Arabic", "Chinese", "Russian", "Indonesian", "English",
        "Lyrics", "Lyrics Language", "Romanize", "Transliterate", "Word-by-Word", "Fallback", "Lyrics Providers", "BetterLyrics", "LyricsPlus", "SimpMusic", "LRCLIB", "KuGou", "NetEase", "lyrics.ovh"),
    SPACES(R.string.settings_page_spaces, "Mooziac Spaces", "Customize Home", "Home tiles", "Tile proportions", "Speed Dial", "Autoplay",
        "Thumbnail quality", "HD thumbnails", "Preview quality", "Adaptive layout", "Pinned playlist"),
    STORAGE(R.string.settings_page_storage, "Downloads & Storage",
        "Download quality", "Audio quality", "Default format", "Download format", "Automatic", "Saved downloads", "Wi-Fi only", "Original", "M4A", "Opus", "MP3", "Stream cache", "Cache limit", "Clear cache", "Backup", "Export JSON"),
    PERFORMANCE(R.string.settings_page_performance, "Performance", "Low Power Mode", "Keep Screen On", "Battery Optimization", "Data Saver"),
    PRIVACY(R.string.settings_page_privacy, "Library & Privacy", "Default Launch Tab", "Private Session", "Explicit Content Filter"),
    CONTROLS(R.string.settings_page_controls, "Controls & Devices", "MooziTouch", "Remote Control", "Connect", "Chromecast", "Cast", "TV", "Mac", "Windows", "Pause on Disconnect", "Resume on Bluetooth", "Offline Mode"),
    SOCIAL(R.string.settings_page_social, "Social & Integrations",
        "Listen together", "Display Name", "Start a Lounge", "Join a Lounge", "Lounge code", "Scrobbling", "Last.fm", "ListenBrainz", "Discord Rich Presence"),
    UPDATES(R.string.settings_page_updates, "Updates & About", "Auto Updates", "Check for Updates", "Version", "Discord", "Join Discord Server"),
}

private fun String.searchKey() = lowercase().filter { it.isLetterOrDigit() }

internal fun matchingPages(query: String, context: Context? = null): List<Pair<SettingsPage, String?>> {
    val term = query.searchKey()
    if (term.isEmpty()) return SettingsPage.entries.map { it to null }
    return SettingsPage.entries.mapNotNull { page ->
        val localTitle = context?.getString(page.titleRes).orEmpty()
        val hits = page.settings.filter { term in it.searchKey() }
        if (term !in page.title.searchKey() && term !in localTitle.searchKey() && hits.isEmpty()) null
        else page to hits.take(3).joinToString(" · ").ifEmpty { null }
    }
}
