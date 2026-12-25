package app.mooziac.core.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import app.mooziac.core.download.DownloadFormat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class HomeVideoQuality(val label: String, private val height: Int? = null) {
    OFF("Off", 0),
    AUTO("Auto"),
    P240("240p", 240),
    P360("360p", 360),
    P480("480p", 480),
    P720("720p", 720),
    P1080("1080p", 1080),
    P1440("1440p", 1440),
    P2160("4K (2160p)", 2160);

    val shortLabel: String
        get() = when (this) {
            P2160 -> "4K"
            P1440 -> "2K"
            else -> label
        }

    fun targetHeight(metered: Boolean, downstreamKbps: Int, dataSaver: Boolean, lowPower: Boolean): Int {
        if (this == OFF) return 0
        val target = height ?: when {
            downstreamKbps in 1..999 -> 240
            metered || downstreamKbps < 3500 -> 360
            downstreamKbps < 8000 -> 720
            downstreamKbps < 18000 -> 1080
            else -> 2160
        }
        return when {
            dataSaver -> 240
            lowPower -> minOf(target, 360)
            else -> target
        }
    }
}

data class MediaOptions(
    val wifi: AudioQuality = AudioQuality.BEST,
    val mobile: AudioQuality = AudioQuality.AUTOMATIC,
    val download: AudioQuality = AudioQuality.BEST,
    val format: DownloadFormat = DownloadFormat.M4A,
    val dataSaver: Boolean = false,
    val wifiDownloads: Boolean = false,
    val cacheMiB: Int = 512,
    val homeVideo: HomeVideoQuality = HomeVideoQuality.AUTO,
    val homeAutoplay: Boolean = true,
    val showHeaderLogo: Boolean = true,
    val showHeaderGreeting: Boolean = true,
    val showHeaderNowPlaying: Boolean = true,
    val showHeaderYouTube: Boolean = true,
    val showHeaderSupport: Boolean = true,
    val thumbnail: ThumbnailQuality = ThumbnailQuality.AUTO,
    val mobileHd: Boolean = false,
)

class MediaPreferences(context: Context) {
    private val store = context.getSharedPreferences("media_options", Context.MODE_PRIVATE)
    private val network = context.getSystemService(ConnectivityManager::class.java)
    private fun quality(key: String, default: AudioQuality) =
        AudioQuality.entries.find { it.name == store.getString(key, null) } ?: default

    private val current = MutableStateFlow(MediaOptions(
        wifi = quality("wifi", AudioQuality.BEST),
        mobile = quality("mobile", AudioQuality.AUTOMATIC),
        download = quality("download", AudioQuality.BEST),
        format = DownloadFormat.entries.find { !it.isVideo && it.name == store.getString("format", null) }
            ?: DownloadFormat.M4A,
        dataSaver = store.getBoolean("saver", false),
        wifiDownloads = store.getBoolean("wifiDownloads", false),
        cacheMiB = store.getInt("cacheMiB", 512),
        thumbnail = ThumbnailQuality.entries.find { it.name == store.getString("thumbnail", null) }
            ?: ThumbnailQuality.AUTO,
        mobileHd = store.getBoolean("mobileHd", false),
        homeVideo = HomeVideoQuality.entries.find { it.name == store.getString("homeVideo", null) }
            ?: HomeVideoQuality.AUTO,
        homeAutoplay = store.getBoolean("homeAutoplay", true),
        showHeaderLogo = store.getBoolean("showHeaderLogo", true),
        showHeaderGreeting = store.getBoolean("showHeaderGreeting", true),
        showHeaderNowPlaying = store.getBoolean("showHeaderNowPlaying", true),
        showHeaderYouTube = store.getBoolean("showHeaderYouTube", true),
        showHeaderSupport = store.getBoolean("showHeaderSupport", true),
    ))
    val options = current.asStateFlow()
    val playingFormat = MutableStateFlow<String?>(null)

    @Synchronized
    fun update(change: MediaOptions.() -> MediaOptions) {
        val next = current.value.change()
        store.edit().putString("wifi", next.wifi.name).putString("mobile", next.mobile.name)
            .putString("download", next.download.name).putString("format", next.format.name)
            .putBoolean("saver", next.dataSaver).putBoolean("wifiDownloads", next.wifiDownloads)
            .putInt("cacheMiB", next.cacheMiB).putString("homeVideo", next.homeVideo.name)
            .putBoolean("homeAutoplay", next.homeAutoplay)
            .putBoolean("showHeaderLogo", next.showHeaderLogo)
            .putBoolean("showHeaderGreeting", next.showHeaderGreeting)
            .putBoolean("showHeaderNowPlaying", next.showHeaderNowPlaying)
            .putBoolean("showHeaderYouTube", next.showHeaderYouTube)
            .putBoolean("showHeaderSupport", next.showHeaderSupport)
            .putString("thumbnail", next.thumbnail.name).putBoolean("mobileHd", next.mobileHd).apply()
        current.value = next
    }

    private fun capabilities() = network?.getNetworkCapabilities(network.activeNetwork)

    internal fun homeNetwork(): HomeNetwork {
        val caps = capabilities()
        return HomeNetwork(caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true,
            network?.isActiveNetworkMetered != false, caps?.linkDownstreamBandwidthKbps ?: 0)
    }

    internal val networkChanges = callbackFlow {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                trySend(HomeNetwork(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI),
                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED), caps.linkDownstreamBandwidthKbps))
            }
            override fun onLost(network: Network) { trySend(HomeNetwork(false, true, 0)) }
        }
        network?.registerDefaultNetworkCallback(callback)
        trySend(homeNetwork())
        awaitClose { network?.unregisterNetworkCallback(callback) }
    }.distinctUntilChanged()

    fun canDownload() = !current.value.wifiDownloads ||
        capabilities()?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true

    fun homeVideoHeight(lowPower: Boolean): Int {
        val options = current.value
        return options.homeVideo.targetHeight(
            network?.isActiveNetworkMetered != false, capabilities()?.linkDownstreamBandwidthKbps ?: 0,
            options.dataSaver, lowPower,
        )
    }

    fun qualityFor(download: Boolean = false): AudioQuality {
        val options = current.value
        if (!download && options.dataSaver) return AudioQuality.SAVER
        val caps = capabilities()
        val preferred = when {
            download -> options.download
            caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true -> options.wifi
            else -> options.mobile
        }
        return preferred.resolve(network?.isActiveNetworkMetered != false, caps?.linkDownstreamBandwidthKbps ?: 0)
    }
}
