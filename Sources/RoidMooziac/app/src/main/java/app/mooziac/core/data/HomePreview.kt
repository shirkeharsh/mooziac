package app.mooziac.core.data

enum class ThumbnailQuality(val label: String) {
    AUTO("Auto"), STANDARD("Standard"), HIGH("High"), MAXIMUM("Maximum")
}

internal data class HomeNetwork(val wifi: Boolean, val metered: Boolean, val downstreamKbps: Int)

internal fun PreviewMode.enabled(wifi: Boolean, dataSaver: Boolean, lowPower: Boolean) =
    !dataSaver && !lowPower && (this == PreviewMode.ALWAYS || this == PreviewMode.WIFI && wifi)

internal fun MediaOptions.thumbnailFor(network: HomeNetwork, lowPower: Boolean): ThumbnailQuality = when {
    dataSaver || lowPower || !network.wifi && !mobileHd -> ThumbnailQuality.STANDARD
    thumbnail != ThumbnailQuality.AUTO -> thumbnail
    network.downstreamKbps in 1..999 -> ThumbnailQuality.STANDARD
    network.metered || !network.wifi -> ThumbnailQuality.HIGH
    else -> ThumbnailQuality.MAXIMUM
}

internal fun ThumbnailQuality.videoUrl(id: String): String {
    val size = when (this) {
        ThumbnailQuality.MAXIMUM -> "maxresdefault"
        ThumbnailQuality.HIGH -> "hq720"
        else -> "hqdefault"
    }
    return "https://i.ytimg.com/vi/$id/$size.jpg"
}
