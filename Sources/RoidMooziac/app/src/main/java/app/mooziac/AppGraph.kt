package app.mooziac

import android.content.Context
import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacPreferences
import app.mooziac.core.discord.DiscordPresenceClient
import app.mooziac.core.download.YtDlpDownloader
import app.mooziac.core.jam.MooziacJamClient
import app.mooziac.core.library.LocalLibraryManager
import app.mooziac.core.library.MediaTrimmer
import app.mooziac.core.lyrics.UnifiedLyricsEngine
import app.mooziac.core.playback.MooziacPlayerCoordinator
import app.mooziac.core.scrobble.ScrobbleManager
import app.mooziac.core.stream.StreamResolver
import app.mooziac.core.update.AppUpdateManager
import app.mooziac.core.youtube.PreviewHistory
import app.mooziac.core.youtube.YouTubeFeedState
import app.mooziac.core.youtube.YouTubeExploreState
import app.mooziac.core.youtube.YouTubeMusicHomeState
import app.mooziac.core.youtube.YouTubeTasteStore
import app.mooziac.core.video.SponsorBlockClient
import app.mooziac.innertube.YouTube
import kotlinx.serialization.json.Json
import okhttp3.Dns
import okhttp3.OkHttpClient
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.TimeUnit

class AppGraph(context: Context) {
    val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    val httpClient: OkHttpClient = OkHttpClient.Builder()
        .dns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                if (hostname.equals("mooziac.pages.dev", ignoreCase = true)) {
                    val sys = runCatching {
                        Dns.SYSTEM.lookup(hostname).filterIsInstance<Inet4Address>()
                    }.getOrDefault(emptyList())
                    val cf = listOf(
                        InetAddress.getByAddress(hostname, byteArrayOf(104, 21, 84, 76)),
                        InetAddress.getByAddress(hostname, byteArrayOf(172.toByte(), 67, 188.toByte(), 166.toByte())),
                    )
                    return (sys + cf).distinct()
                }
                return Dns.SYSTEM.lookup(hostname)
            }
        })
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .pingInterval(20, TimeUnit.SECONDS)
        .build()

    val prefs = MooziacPreferences(context)
    val fonts = app.mooziac.ui.theme.AppFontStore(context, httpClient)
    val db = MooziacDatabase(context)
    val spotifyImport by lazy { app.mooziac.core.spotify.SpotifyImportEngine(httpClient, db) }
    val soundCloudImport by lazy { app.mooziac.core.soundcloud.SoundCloudImportEngine(httpClient, db) }
    val accountSync = app.mooziac.core.sync.AccountSync(context, prefs, db)
    val media = app.mooziac.core.data.MediaPreferences(context)
    internal val spaces = app.mooziac.core.data.SpacePreferences(context, json)
    val streamCache by lazy { app.mooziac.core.playback.StreamCache(context, media) }
    val streamResolver by lazy {
        StreamResolver(context, httpClient, media).apply {
            allowHighResCodecs = videos.options.allowHighResCodecs
        }
    }
    val lyricsEngine = UnifiedLyricsEngine(db).also {
        app.mooziac.core.lyrics.LyricsSettings.load(context)
        // Keep YouTube Music's region (gl) & API language (hl) pinned to the device's system
        // locale so language-only per-app locales ("en", "hi") never send an empty gl=""
        // (which causes HTTP 400 INVALID_ARGUMENT on Home / Explore / Charts).
        val sysLocale = android.content.res.Resources.getSystem().configuration.locales
            .takeIf { !it.isEmpty }?.get(0)
        val sysCountry = sysLocale?.country.orEmpty()
            .ifBlank { java.util.Locale.getDefault().country }
            .ifBlank { "US" }
        val sysLang = sysLocale?.toLanguageTag().orEmpty()
            .takeIf { it.isNotBlank() && it != "und" } ?: "en"
        app.mooziac.innertube.YouTube.locale = app.mooziac.innertube.models.YouTubeLocale(
            gl = sysCountry,
            hl = sysLang,
        )
    }
    val sponsorBlock = SponsorBlockClient(httpClient, json)
    val localLibrary = LocalLibraryManager(context)
    val trimmer = MediaTrimmer(context)
    val ytDlp by lazy { YtDlpDownloader(context, httpClient, streamResolver, media) }
    internal val openVideoRoom = kotlinx.coroutines.flow.MutableStateFlow(false)
    val jamClient = MooziacJamClient(httpClient, json).apply { startNotifications(context) }
    val scrobbleManager = ScrobbleManager(httpClient, json, prefs, db)
    val discordClient = DiscordPresenceClient(httpClient, json)
    val updater = AppUpdateManager(context, httpClient, json, prefs)

    private val previews = context.getSharedPreferences("home_previews", Context.MODE_PRIVATE)
    private fun history(key: String) = PreviewHistory(previews.getString(key, null)) {
        previews.edit().putString(key, it).apply()
    }

    internal val videos = app.mooziac.core.youtube.VideoLibrary(context, json)
    val ytTaste = YouTubeTasteStore(context) { videos.rememberWatch }
    val ytFeed = YouTubeFeedState(ytTaste, db, history("videos"), videos, accountSync)
    val musicHome = YouTubeMusicHomeState(history("music"))
    val musicExplore = YouTubeExploreState(history("explore"))
    val appCloseSignal = kotlinx.coroutines.flow.MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    val player by lazy { MooziacPlayerCoordinator(
        context = context,
        prefs = prefs,
        db = db,
        accountSync = accountSync,
        streamResolver = streamResolver,
        lyricsEngine = lyricsEngine,
        sponsorBlock = sponsorBlock,
        jamClient = jamClient,
        scrobbleManager = scrobbleManager,
        discordClient = discordClient,
        ytTaste = ytTaste,
        videoHeight = {
            val net = media.homeNetwork()
            if (media.options.value.dataSaver) 360
            else {
                val chosen = if (net.wifi) videos.options.wifi else videos.options.mobile
                if (chosen > 0) chosen
                else when {
                    net.wifi || !net.metered -> 1080
                    net.downstreamKbps >= 6000 -> 720
                    else -> 480
                }
            }
        },
        resumeVideo = { id -> if (videos.options.resume && !videos.privateSession)
            ytTaste.unfinished().firstOrNull { it.id == id }?.positionMs ?: 0L else 0L },
        privateVideo = { videos.privateSession },
        videoFeedback = videos::rate,
    ) }

    fun changeAccount(cookie: String?) {
        accountSync.accountChanged(cookie)
        ytFeed.invalidateAccount()
        musicHome.invalidateAccount()
        musicExplore.invalidateAccount()
    }

    private val warmStreams by lazy { streamResolver.warmUp() }

    fun onForeground() {
        if (!prefs.lowPower.value) warmStreams
        accountSync.onForeground()
    }

    init {
        prefs.googleCookie?.let { YouTube.cookie = it }
        prefs.googleVisitorData?.let { YouTube.visitorData = it }
        prefs.googleDataSyncId?.let { YouTube.dataSyncId = it }
    }
}
