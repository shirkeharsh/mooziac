package app.mooziac.core.data

import java.util.concurrent.ConcurrentHashMap

object ArtworkUrl {
    const val PREVIEW_PX = 300

    private val G_W_H = Regex("""=w\d+-h\d+[^?]*""")
    private val G_S = Regex("""=s\d+[^?]*""")
    private val YT_THUMB = Regex("""/(default|mqdefault|hqdefault|sddefault|hq720|maxresdefault)\.jpg""")

    private val SPOTIFY_MOSAIC = Regex("""^https://mosaic\.scdn\.co/(?:60|300)/""")
    private val missingYtImgs = ConcurrentHashMap.newKeySet<String>()

    fun markMissing(url: String) {
        if ("i.ytimg.com" !in url && "img.youtube.com" !in url) return
        if (missingYtImgs.size >= 1024) missingYtImgs.clear()
        missingYtImgs.add(url.substringBefore('?'))
    }

    private fun resolveYtUrl(bare: String, target: String): String {
        var candidate = YT_THUMB.replace(bare, "/$target.jpg")
        while (candidate in missingYtImgs) {
            candidate = ytImgFallback(candidate) ?: break
        }
        return candidate
    }

    fun playlistCover(original: String, tile: Boolean): String {
        val url = original.trim()
        if (SPOTIFY_MOSAIC.containsMatchIn(url)) {
            return url.replaceFirst(SPOTIFY_MOSAIC, "https://mosaic.scdn.co/640/")
        }
        return highRes(url, sizePx = if (tile) 360 else 720)
    }

    /**
     * Canonical tiny preview URL shared across lists, MiniPlayer, palette/mesh extraction,
     * and Now Playing Stage 1 progressive loading so every track only fetches one small thumb.
     */
    fun preview(url: String?, videoId: String? = null): String {
        val raw = url?.trim().orEmpty()
        if (raw.isBlank()) {
            val id = videoId?.trim().orEmpty()
            return if (id.isNotBlank() && !id.startsWith("local:")) {
                "https://i.ytimg.com/vi/$id/hqdefault.jpg"
            } else {
                ""
            }
        }
        if (raw.startsWith("content://") || raw.startsWith("file://")) return raw

        if ("googleusercontent.com" in raw || "ggpht.com" in raw) {
            val clean = raw.substringBefore('?')
            return when {
                G_W_H.containsMatchIn(clean) -> clean.replace(G_W_H, "=w$PREVIEW_PX-h$PREVIEW_PX-l80-rw")
                G_S.containsMatchIn(clean) -> clean.replace(G_S, "=s$PREVIEW_PX-c-k-c0x00ffffff-no-rw")
                '=' in clean -> "${clean.substringBefore('=')}=w$PREVIEW_PX-h$PREVIEW_PX-l80-rw"
                else -> "$clean=w$PREVIEW_PX-h$PREVIEW_PX-l80-rw"
            }
        }

        if ("i.ytimg.com" in raw || "img.youtube.com" in raw) {
            return resolveYtUrl(raw.substringBefore('?'), "hqdefault")
        }

        return raw
    }

    fun highRes(url: String?, videoId: String? = null, sizePx: Int = 1080): String {
        val raw = url?.trim().orEmpty()
        if (raw.isBlank()) {
            val id = videoId?.trim().orEmpty()
            return if (id.isNotBlank() && !id.startsWith("local:")) {
                resolveYtUrl("https://i.ytimg.com/vi/$id/maxresdefault.jpg", "maxresdefault")
            } else {
                ""
            }
        }
        if (raw.startsWith("content://") || raw.startsWith("file://")) return raw

        if ("googleusercontent.com" in raw || "ggpht.com" in raw) {
            val clean = raw.substringBefore('?')
            val quality = if (sizePx <= PREVIEW_PX) 80 else 85
            return when {
                G_W_H.containsMatchIn(clean) -> clean.replace(G_W_H, "=w$sizePx-h$sizePx-l$quality-rw")
                G_S.containsMatchIn(clean) -> clean.replace(G_S, "=s$sizePx-c-k-c0x00ffffff-no-rw")
                '=' in clean -> "${clean.substringBefore('=')}=w$sizePx-h$sizePx-l$quality-rw"
                else -> "$clean=w$sizePx-h$sizePx-l$quality-rw"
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
            return resolveYtUrl(bare, target)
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
