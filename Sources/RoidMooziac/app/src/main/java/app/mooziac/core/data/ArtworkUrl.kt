package app.mooziac.core.data

object ArtworkUrl {
    private val G_W_H = Regex("""=w\d+-h\d+[^?]*""")
    private val G_S = Regex("""=s\d+[^?]*""")
    private val YT_THUMB = Regex("""/(default|mqdefault|hqdefault|sddefault|hq720|maxresdefault)\.jpg""")

    private val SPOTIFY_MOSAIC = Regex("""^https://mosaic\.scdn\.co/(?:60|300)/""")

    fun playlistCover(original: String, tile: Boolean): String {
        val url = original.trim()
        if (SPOTIFY_MOSAIC.containsMatchIn(url)) {
            return url.replaceFirst(SPOTIFY_MOSAIC, "https://mosaic.scdn.co/640/")
        }
        return highRes(url, sizePx = if (tile) 360 else 720)
    }

    fun highRes(url: String?, videoId: String? = null, sizePx: Int = 1080): String {
        val raw = url?.trim().orEmpty()
        if (raw.isBlank()) {
            val id = videoId?.trim().orEmpty()
            return if (id.isNotBlank() && !id.startsWith("local:")) {
                "https://i.ytimg.com/vi/$id/maxresdefault.jpg"
            } else {
                ""
            }
        }
        if (raw.startsWith("content://") || raw.startsWith("file://")) return raw

        if ("googleusercontent.com" in raw || "ggpht.com" in raw) {
            val clean = raw.substringBefore('?')
            return when {
                G_W_H.containsMatchIn(clean) -> clean.replace(G_W_H, "=w$sizePx-h$sizePx-l100-rj")
                G_S.containsMatchIn(clean) -> clean.replace(G_S, "=s$sizePx-c-k-c0x00ffffff-no-rj")
                '=' in clean -> "${clean.substringBefore('=')}=w$sizePx-h$sizePx-l100-rj"
                else -> "$clean=w$sizePx-h$sizePx-l100-rj"
            }
        }

        if ("i.ytimg.com" in raw || "img.youtube.com" in raw) {
            val bare = raw.substringBefore('?')
            val target = when {
                sizePx <= 320 -> "mqdefault"
                sizePx <= 480 -> "hqdefault"
                sizePx < 720 -> "hq720"
                else -> "maxresdefault"
            }
            return YT_THUMB.replace(bare, "/$target.jpg")
        }

        return raw
    }

    fun ytImgFallback(url: String): String? {
        if ("i.ytimg.com" !in url && "img.youtube.com" !in url) return null
        return when {
            "/mqdefault.jpg" in url -> url.replace("/mqdefault.jpg", "/hqdefault.jpg")
            "/maxresdefault.jpg" in url -> url.replace("/maxresdefault.jpg", "/hq720.jpg")
            "/hq720.jpg" in url -> url.replace("/hq720.jpg", "/sddefault.jpg")
            "/sddefault.jpg" in url -> url.replace("/sddefault.jpg", "/hqdefault.jpg")
            else -> null
        }
    }
}
