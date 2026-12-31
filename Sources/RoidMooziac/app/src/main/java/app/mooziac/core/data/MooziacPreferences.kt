package app.mooziac.core.data

import android.content.Context
import android.content.SharedPreferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.floatPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map

private val Context.mooziacDataStore by preferencesDataStore(name = "mooziac_prefs")

// Older versions used "Android" when no Jam display name had been chosen.
internal fun jamDisplayName(raw: String): String = raw.trim().take(24).trimEnd()
    .takeUnless { it.equals("Android", ignoreCase = true) }.orEmpty()

enum class MooziacThemeMode(
    val id: String,
    val title: String,
    val description: String,
) {
    ADAPTIVE("adaptive", "Adaptive", "Live dynamic artwork backdrop"),
    OLED_DARK("oled", "OLED", "Deep pitch-black dark contrast"),
    CRYSTAL_GLASS("glass", "Crystal Glass", "Translucent frosted light panel");

    companion object {
        fun fromId(id: String?): MooziacThemeMode = entries.firstOrNull { it.id == id } ?: ADAPTIVE
    }
}

enum class ButtonAnimation(val id: String, val title: String) {
    MORPH("morph", "Morph"),
    BOUNCE("bounce", "Bounce"),
    SLIDE("slide", "Slide"),
    FLIP("flip", "Flip"),
    SPIN("spin", "Spin");

    companion object {
        fun fromId(id: String?) = entries.firstOrNull { it.id == id } ?: MORPH
    }
}

enum class LyricsStyle(val id: String, val title: String) {
    KARAOKE("karaoke", "Karaoke"),
    CENTERED("centered", "Centered"),
    SPOTLIGHT("spotlight", "Spotlight"),
    COMPACT("compact", "Compact"),
    SERIF("serif", "Serif");

    companion object {
        fun fromId(id: String?) = entries.firstOrNull { it.id == id } ?: KARAOKE
    }
}

enum class ProgressBarStyle(val id: String, val title: String) {
    CLASSIC("classic", "Classic"),
    WAVEFORM("waveform", "Waveform"),
    MINIMAL("minimal", "Minimal"),
    SPOTIFY("spotify", "Spotify"),
    DOTTED("dotted", "Dotted"),
    VINYL("vinyl", "Vinyl"),
    GRADIENT("gradient", "Gradient"),
}

enum class ProgressBarVisibility(val id: String, val title: String) {
    ALWAYS("always", "Always visible"),
    INTERACTING("interacting", "Show when interacting"),
    HIDDEN("hidden", "Hidden"),
}

enum class AppFont(val id: String, val title: String) {
    INTER("inter", "Inter"),
    SYSTEM("system", "System default"),
    POPPINS("poppins", "Poppins"),
    MANROPE("manrope", "Manrope"),
    OUTFIT("outfit", "Outfit"),
    NUNITO("nunito", "Nunito");

    companion object {
        fun fromId(id: String?) = entries.firstOrNull { it.id == id } ?: INTER
    }
}

data class ThemeSettings(
    val themeMode: MooziacThemeMode = MooziacThemeMode.ADAPTIVE,
    val nowPlayingTheme: NowPlayingTheme = NowPlayingTheme.FULL_ARTWORK,
    val cdStyle: CdStyle = CdStyle.ADAPTIVE,
    val progressStyle: ProgressBarStyle = ProgressBarStyle.CLASSIC,
    val progressVisibility: ProgressBarVisibility = ProgressBarVisibility.ALWAYS,
    val appFont: AppFont = AppFont.INTER,
    val buttonAnimation: ButtonAnimation = ButtonAnimation.MORPH,
    val lyricsStyle: LyricsStyle = LyricsStyle.KARAOKE,
    val accentMode: AccentMode = AccentMode.DYNAMIC,
    val customAccentHex: String = "#FA4059",
    val amoledOverride: Boolean = false,
    val appIconStyle: AppIconStyle = AppIconStyle.GLASS,
) {
    val pureOledBlack: Boolean get() = themeMode == MooziacThemeMode.OLED_DARK || amoledOverride
}

data class PlaybackPrefs(
    val skipSilence: Boolean = false,
    val sponsorBlockEnabled: Boolean = true,
    val autoplayEnabled: Boolean = true,
    val backgroundPlaybackEnabled: Boolean = true,
    val crossfadeSec: Int = 0,
    val gaplessPlayback: Boolean = true,
    val volumeNormalization: Boolean = false,
    val pauseOnDisconnect: Boolean = true,
    val resumeOnBluetooth: Boolean = false,
    val keepScreenOn: Boolean = false,
    val reducedMotion: Boolean = false,
    val privateSession: Boolean = false,
    val offlineMode: Boolean = false,
    val explicitFilter: Boolean = false,
    val defaultLaunchTab: String = "BROWSE",
    val sleepTimerFadeOut: Boolean = true,
    val sleepTimerEndOfTrack: Boolean = false,
)

class MooziacPreferences(private val context: Context) {

    private object Keys {
        val APP_FONT = stringPreferencesKey("app_font")
        val APP_ICON_STYLE = stringPreferencesKey("app_icon_style")
        val THEME_MODE = stringPreferencesKey("theme_mode")
        val PURE_OLED = booleanPreferencesKey("pure_oled")
        val NOW_PLAYING_THEME = stringPreferencesKey("now_playing_theme")
        val CD_STYLE = stringPreferencesKey("cd_style")
        val PROGRESS_STYLE = stringPreferencesKey("progress_bar_style")
        val PROGRESS_VISIBILITY = stringPreferencesKey("progress_bar_visibility")
        val LYRICS_STYLE = stringPreferencesKey("lyrics_style")
        val BUTTON_ANIMATION = stringPreferencesKey("button_animation")
        val YOUTUBE_MODE = booleanPreferencesKey("youtube_mode_enabled")
        val SKIP_SILENCE = booleanPreferencesKey("skip_silence")
        val SPONSOR_BLOCK = booleanPreferencesKey("sponsor_block")
        val AUTOPLAY = booleanPreferencesKey("autoplay_enabled")
        val BACKGROUND_PLAYBACK = booleanPreferencesKey("background_playback")
        val DISPLAY_NAME = stringPreferencesKey("jam_display_name")
        val LASTFM_USER = stringPreferencesKey("lastfm_user")
        val LASTFM_ENABLED = booleanPreferencesKey("lastfm_enabled")
        val LB_ENABLED = booleanPreferencesKey("lb_enabled")
        val DISCORD_ENABLED = booleanPreferencesKey("discord_enabled")
        val DISCORD_SHOW_PAUSED = booleanPreferencesKey("discord_show_paused")
        val VOCAL_REDUCTION = floatPreferencesKey("vocal_reduction")
        val AUTO_UPDATE = booleanPreferencesKey("auto_update_enabled")
        val CROSSFADE_SEC = intPreferencesKey("crossfade_sec")
        val GAPLESS_PLAYBACK = booleanPreferencesKey("gapless_playback")
        val VOLUME_NORMALIZATION = booleanPreferencesKey("volume_normalization")
        val PAUSE_ON_DISCONNECT = booleanPreferencesKey("pause_on_disconnect")
        val RESUME_ON_BLUETOOTH = booleanPreferencesKey("resume_on_bluetooth")
        val KEEP_SCREEN_ON = booleanPreferencesKey("keep_screen_on")
        val REDUCED_MOTION = booleanPreferencesKey("reduced_motion")
        val PRIVATE_SESSION = booleanPreferencesKey("private_session")
        val OFFLINE_MODE = booleanPreferencesKey("offline_mode")
        val EXPLICIT_FILTER = booleanPreferencesKey("explicit_filter")
        val DEFAULT_LAUNCH_TAB = stringPreferencesKey("default_launch_tab")
        val SLEEP_TIMER_FADE_OUT = booleanPreferencesKey("sleep_timer_fade_out")
        val SLEEP_TIMER_END_OF_TRACK = booleanPreferencesKey("sleep_timer_end_of_track")
    }

    private val syncPrefs: SharedPreferences by lazy {
        context.applicationContext.getSharedPreferences("mooziac_sync_flags", Context.MODE_PRIVATE)
    }

    @Volatile
    var backgroundPlaybackCache: Boolean = syncPrefs.getBoolean("background_playback", true)
        private set

    private val encryptedPrefs: SharedPreferences by lazy {
        val masterKey = MasterKey.Builder(context)
            .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
            .build()
        EncryptedSharedPreferences.create(
            context,
            "mooziac_secure_prefs",
            masterKey,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    }

    private val _googleSignedIn = MutableStateFlow(!encryptedPrefs.getString("google_cookie", null).isNullOrBlank())
    val googleSignedInFlow: StateFlow<Boolean> = _googleSignedIn.asStateFlow()

    private val power = MutableStateFlow(syncPrefs.getBoolean("low_power", false))
    val lowPower = power.asStateFlow()

    fun setLowPower(enabled: Boolean) {
        syncPrefs.edit().putBoolean("low_power", enabled).apply()
        power.value = enabled
    }

    private val collection = MutableStateFlow(syncPrefs.getString("last_collection", null))
    internal val lastCollection = collection.asStateFlow()

    internal fun playedCollection(key: String?) {
        collection.value = key
        syncPrefs.edit().putString("last_collection", key).apply()
    }

    fun lastTabName(): String = syncPrefs.getString("last_tab", null) ?: "BROWSE"

    fun setLastTabName(name: String) {
        syncPrefs.edit().putString("last_tab", name).apply()
    }

    suspend fun migrateProgressStyle() {
        context.mooziacDataStore.edit { values ->
            if (values[Keys.PROGRESS_STYLE] == "liquid_glass") {
                values[Keys.PROGRESS_STYLE] = ProgressBarStyle.CLASSIC.id
            }
        }
    }

    val themeFlow: Flow<ThemeSettings> = context.mooziacDataStore.data.map { p ->
        val mode = MooziacThemeMode.fromId(p[Keys.THEME_MODE])
        val rawThemeId = p[Keys.NOW_PLAYING_THEME]
        val npTheme = NowPlayingTheme.fromId(rawThemeId)
        val cdStyle = CdStyle.fromId(p[Keys.CD_STYLE] ?: rawThemeId)
        ThemeSettings(
            themeMode = mode,
            appFont = AppFont.fromId(p[Keys.APP_FONT]),
            appIconStyle = AppIconStyle.fromId(p[Keys.APP_ICON_STYLE]),
            nowPlayingTheme = npTheme,
            cdStyle = cdStyle,
            buttonAnimation = ButtonAnimation.fromId(p[Keys.BUTTON_ANIMATION]),
            lyricsStyle = LyricsStyle.fromId(p[Keys.LYRICS_STYLE]),
            progressStyle = ProgressBarStyle.entries.firstOrNull { it.id == p[Keys.PROGRESS_STYLE] }
                ?: ProgressBarStyle.CLASSIC,
            progressVisibility = ProgressBarVisibility.entries.firstOrNull { it.id == p[Keys.PROGRESS_VISIBILITY] }
                ?: ProgressBarVisibility.ALWAYS,
        )
    }

    val youtubeModeFlow: Flow<Boolean> = context.mooziacDataStore.data.map { p ->
        p[Keys.YOUTUBE_MODE] ?: false
    }

    val playbackFlow: Flow<PlaybackPrefs> = context.mooziacDataStore.data.map { p ->
        val bg = p[Keys.BACKGROUND_PLAYBACK] ?: true
        backgroundPlaybackCache = bg
        PlaybackPrefs(
            skipSilence = p[Keys.SKIP_SILENCE] ?: false,
            sponsorBlockEnabled = p[Keys.SPONSOR_BLOCK] ?: true,
            autoplayEnabled = p[Keys.AUTOPLAY] ?: true,
            backgroundPlaybackEnabled = bg,
            crossfadeSec = (p[Keys.CROSSFADE_SEC] ?: 0).coerceIn(0, 12),
            gaplessPlayback = p[Keys.GAPLESS_PLAYBACK] ?: true,
            volumeNormalization = p[Keys.VOLUME_NORMALIZATION] ?: false,
            pauseOnDisconnect = p[Keys.PAUSE_ON_DISCONNECT] ?: true,
            resumeOnBluetooth = p[Keys.RESUME_ON_BLUETOOTH] ?: false,
            keepScreenOn = p[Keys.KEEP_SCREEN_ON] ?: false,
            reducedMotion = p[Keys.REDUCED_MOTION] ?: false,
            privateSession = p[Keys.PRIVATE_SESSION] ?: false,
            offlineMode = p[Keys.OFFLINE_MODE] ?: false,
            explicitFilter = p[Keys.EXPLICIT_FILTER] ?: false,
            defaultLaunchTab = p[Keys.DEFAULT_LAUNCH_TAB] ?: "BROWSE",
            sleepTimerFadeOut = p[Keys.SLEEP_TIMER_FADE_OUT] ?: true,
            sleepTimerEndOfTrack = p[Keys.SLEEP_TIMER_END_OF_TRACK] ?: false,
        )
    }

    val displayNameFlow: Flow<String> = context.mooziacDataStore.data.map { p ->
        jamDisplayName(p[Keys.DISPLAY_NAME].orEmpty())
    }

    val integrationFlagsFlow: Flow<IntegrationFlags> = context.mooziacDataStore.data.map { p ->
        IntegrationFlags(
            lastFmEnabled = p[Keys.LASTFM_ENABLED] ?: false,
            lastFmUsername = p[Keys.LASTFM_USER].orEmpty(),
            listenBrainzEnabled = p[Keys.LB_ENABLED] ?: false,
            discordEnabled = p[Keys.DISCORD_ENABLED] ?: false,
            discordShowPaused = p[Keys.DISCORD_SHOW_PAUSED] ?: false,
        )
    }

    val autoUpdateFlow: Flow<Boolean> = context.mooziacDataStore.data.map { p ->
        p[Keys.AUTO_UPDATE] ?: true
    }

    suspend fun setAppFont(font: AppFont) {
        context.mooziacDataStore.edit { it[Keys.APP_FONT] = font.id }
    }

    suspend fun setAppIconStyle(style: AppIconStyle) {
        context.mooziacDataStore.edit { it[Keys.APP_ICON_STYLE] = style.id }
    }

    suspend fun setThemeMode(mode: MooziacThemeMode) {
        context.mooziacDataStore.edit {
            it[Keys.THEME_MODE] = mode.id
            it[Keys.PURE_OLED] = (mode == MooziacThemeMode.OLED_DARK)
        }
    }

    suspend fun setNowPlayingTheme(theme: NowPlayingTheme) {
        context.mooziacDataStore.edit {
            it[Keys.NOW_PLAYING_THEME] = theme.id
        }
    }

    suspend fun setCdStyle(style: CdStyle) {
        context.mooziacDataStore.edit {
            it[Keys.CD_STYLE] = style.id
        }
    }

    suspend fun setButtonAnimation(animation: ButtonAnimation) {
        context.mooziacDataStore.edit { it[Keys.BUTTON_ANIMATION] = animation.id }
    }

    suspend fun setLyricsStyle(style: LyricsStyle) {
        context.mooziacDataStore.edit { it[Keys.LYRICS_STYLE] = style.id }
    }

    suspend fun setProgressStyle(style: ProgressBarStyle) {
        context.mooziacDataStore.edit { it[Keys.PROGRESS_STYLE] = style.id }
    }

    suspend fun setProgressVisibility(visibility: ProgressBarVisibility) {
        context.mooziacDataStore.edit { it[Keys.PROGRESS_VISIBILITY] = visibility.id }
    }

    suspend fun setYouTubeMode(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.YOUTUBE_MODE] = enabled }
    }

    suspend fun setSponsorBlock(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.SPONSOR_BLOCK] = enabled }
    }

    suspend fun setSkipSilence(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.SKIP_SILENCE] = enabled }
    }

    suspend fun setAutoplayEnabled(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.AUTOPLAY] = enabled }
    }

    suspend fun setCrossfadeSec(seconds: Int) {
        context.mooziacDataStore.edit { it[Keys.CROSSFADE_SEC] = seconds.coerceIn(0, 12) }
    }

    suspend fun setGaplessPlayback(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.GAPLESS_PLAYBACK] = enabled }
    }

    suspend fun setVolumeNormalization(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.VOLUME_NORMALIZATION] = enabled }
    }

    suspend fun setPauseOnDisconnect(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.PAUSE_ON_DISCONNECT] = enabled }
    }

    suspend fun setResumeOnBluetooth(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.RESUME_ON_BLUETOOTH] = enabled }
    }

    suspend fun setKeepScreenOn(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.KEEP_SCREEN_ON] = enabled }
    }

    suspend fun setReducedMotion(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.REDUCED_MOTION] = enabled }
    }

    suspend fun setPrivateSession(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.PRIVATE_SESSION] = enabled }
    }

    suspend fun setOfflineMode(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.OFFLINE_MODE] = enabled }
    }

    suspend fun setExplicitFilter(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.EXPLICIT_FILTER] = enabled }
    }

    suspend fun setDefaultLaunchTab(tab: String) {
        context.mooziacDataStore.edit { it[Keys.DEFAULT_LAUNCH_TAB] = tab }
    }

    suspend fun setSleepTimerFadeOut(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.SLEEP_TIMER_FADE_OUT] = enabled }
    }

    suspend fun setSleepTimerEndOfTrack(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.SLEEP_TIMER_END_OF_TRACK] = enabled }
    }

    suspend fun setBackgroundPlayback(enabled: Boolean) {
        backgroundPlaybackCache = enabled
        syncPrefs.edit().putBoolean("background_playback", enabled).apply()
        context.mooziacDataStore.edit { it[Keys.BACKGROUND_PLAYBACK] = enabled }
    }

    suspend fun setDisplayName(name: String) {
        val clean = jamDisplayName(name)
        if (clean.isNotEmpty()) context.mooziacDataStore.edit { it[Keys.DISPLAY_NAME] = clean }
    }

    suspend fun setLastFm(enabled: Boolean, username: String? = null) {
        context.mooziacDataStore.edit {
            it[Keys.LASTFM_ENABLED] = enabled
            if (username != null) it[Keys.LASTFM_USER] = username
        }
    }

    suspend fun setListenBrainzEnabled(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.LB_ENABLED] = enabled }
    }

    suspend fun setDiscordEnabled(enabled: Boolean, showPaused: Boolean? = null) {
        context.mooziacDataStore.edit {
            it[Keys.DISCORD_ENABLED] = enabled
            if (showPaused != null) it[Keys.DISCORD_SHOW_PAUSED] = showPaused
        }
    }

    suspend fun setAutoUpdate(enabled: Boolean) {
        context.mooziacDataStore.edit { it[Keys.AUTO_UPDATE] = enabled }
    }

    var dismissedUpdateVersionCode: Int
        get() = syncPrefs.getInt("dismissed_update_version", 0)
        set(value) = syncPrefs.edit().putInt("dismissed_update_version", value).apply()

    var discordFirstLaunchPopupShown: Boolean
        get() = syncPrefs.getBoolean("discord_first_launch_popup_shown", false)
        set(value) = syncPrefs.edit().putBoolean("discord_first_launch_popup_shown", value).apply()

    // The account response has no immutable channel ID. Scope imports to one login.
    val loginSession: String?
        get() {
            if (!_googleSignedIn.value) return null
            return encryptedPrefs.getString("login_session", null) ?: java.util.UUID.randomUUID().toString().also {
                encryptedPrefs.edit().putString("login_session", it).apply()
            }
        }

    var googleCookie: String?
        get() = encryptedPrefs.getString("google_cookie", null)
        set(value) {
            encryptedPrefs.edit().putString("google_cookie", value)
                .putString("login_session", value?.let { java.util.UUID.randomUUID().toString() })
                .remove("google_visitor_data").remove("google_data_sync_id").apply()
            if (collection.value?.startsWith("yt/") == true) playedCollection(null)
            _googleSignedIn.value = !value.isNullOrBlank()
        }

    var googleVisitorData: String?
        get() = encryptedPrefs.getString("google_visitor_data", null)
        set(value) = encryptedPrefs.edit().putString("google_visitor_data", value).apply()

    var googleDataSyncId: String?
        get() = encryptedPrefs.getString("google_data_sync_id", null)
        set(value) = encryptedPrefs.edit().putString("google_data_sync_id", value).apply()

    var lastFmSessionKey: String?
        get() = encryptedPrefs.getString("lastfm_sk", null)
        set(value) = encryptedPrefs.edit().putString("lastfm_sk", value).apply()

    var listenBrainzToken: String?
        get() = encryptedPrefs.getString("lb_token", null)
        set(value) = encryptedPrefs.edit().putString("lb_token", value).apply()

    var discordToken: String?
        get() = encryptedPrefs.getString("discord_token", null)
        set(value) = encryptedPrefs.edit().putString("discord_token", value).apply()
}

data class IntegrationFlags(
    val lastFmEnabled: Boolean = false,
    val lastFmUsername: String = "",
    val listenBrainzEnabled: Boolean = false,
    val discordEnabled: Boolean = false,
    val discordShowPaused: Boolean = false,
)
