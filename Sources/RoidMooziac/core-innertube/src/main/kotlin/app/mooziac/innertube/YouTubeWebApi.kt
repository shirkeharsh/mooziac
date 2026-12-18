package app.mooziac.innertube

import app.mooziac.innertube.utils.parseTime
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

enum class WebKind { VIDEO, CHANNEL, PLAYLIST, SHORT, LIVE }

data class YtVideoItem(
    val id: String,
    val title: String,
    val channelName: String,
    val channelId: String? = null,
    val channelAvatarUrl: String = "",
    val durationText: String = "",
    val durationSec: Int = 0,
    val viewCountText: String = "",
    val publishedTimeText: String = "",
    val thumbnailUrl: String = "",
    val likeCountText: String = "",
    val kind: WebKind = WebKind.VIDEO,
)

data class YtFeedChip(
    val label: String,
    val continuation: String,
    val selected: Boolean = false,
)

data class YtVideoFeed(
    val videos: List<YtVideoItem>,
    val chips: List<YtFeedChip> = emptyList(),
    val continuation: String? = null,
)

data class YtWatchInfo(
    val videoId: String,
    val title: String,
    val channelName: String,
    val channelId: String = "",
    val channelAvatarUrl: String = "",
    val subscriberCountText: String = "",
    val viewCountText: String = "",
    val publishedText: String = "",
    val likeCountText: String = "",
    val isSubscribed: Boolean = false,
    val description: String = "",
    val related: List<YtVideoItem> = emptyList(),
)

data class YtVoteCounts(
    val likes: Long = 0L,
    val dislikes: Long = 0L,
    val rating: Double = 0.0,
)

data class YtChannelInfo(
    val channelId: String,
    val title: String,
    val handle: String = "",
    val subscriberCountText: String = "",
    val videoCountText: String = "",
    val description: String = "",
    val avatarUrl: String = "",
    val bannerUrl: String = "",
    val isSubscribed: Boolean = false,
    val videos: List<YtVideoItem> = emptyList(),
    val sortChips: List<YtFeedChip> = emptyList(),
    val continuation: String? = null,
)

/**
 * Lightweight parser for standard YouTube WEB InnerTube payloads (FEwhat_to_watch, search, watch/next).
 * Supports both classic *VideoRenderer objects and modern lockupViewModel cards without login.
 */
object YouTubeWebApi {

    fun parseChannels(root: JsonObject): Pair<List<YtChannelInfo>, String?> {
        val channels = linkedMapOf<String, YtChannelInfo>()
        var next: String? = null
        fun walk(element: JsonElement) {
            when (element) {
                is JsonArray -> element.forEach { walk(it) }
                is JsonObject -> {
                    val card = (element["channelRenderer"] ?: element["gridChannelRenderer"])?.asObj()
                    if (card != null) {
                        val id = card.str("channelId") ?: return
                        val title = extractText(card["title"])
                        if (title.isNotBlank()) channels[id] = YtChannelInfo(
                            channelId = id, title = title, avatarUrl = extractLastThumb(card["thumbnail"]),
                        )
                        return
                    }
                    element["continuationItemRenderer"]?.asObj()?.let {
                        next = it.str("continuationEndpoint", "continuationCommand", "token") ?: next
                    }
                    element.values.forEach { walk(it) }
                }
                else -> Unit
            }
        }
        walk(root["contents"] ?: root["onResponseReceivedActions"] ?: root["onResponseReceivedEndpoints"]
            ?: error("Missing channel list"))
        return channels.values.toList() to next
    }

    fun parsePlaylists(root: JsonObject): YtVideoFeed {
        val cards = linkedMapOf<String, YtVideoItem>()
        var token: String? = null
        fun walk(value: JsonElement) {
            when (value) {
                is JsonArray -> value.forEach { walk(it) }
                is JsonObject -> {
                    value["continuationItemRenderer"]?.asObj()?.let {
                        token = it.str("continuationEndpoint", "continuationCommand", "token") ?: token
                    }
                    val legacy = value["playlistRenderer"]?.asObj()
                    val lockup = value["lockupViewModel"]?.asObj()
                    val id = legacy?.str("playlistId") ?: lockup?.takeIf {
                        it.str("contentType")?.endsWith("PLAYLIST") == true
                    }?.str("contentId")
                    if (!id.isNullOrBlank()) {
                        val title = legacy?.let { extractText(it["title"]) }
                            ?: lockup?.str("metadata", "lockupMetadataViewModel", "title", "content").orEmpty()
                        val thumb = legacy?.let { extractLastThumb(it["thumbnails"]?.asArr()?.firstOrNull()) }
                            ?: lockup?.str("contentImage","collectionThumbnailViewModel","primaryThumbnail",
                                "thumbnailViewModel","image","sources","0","url").orEmpty()
                        if (title.isNotBlank()) cards[id] = YtVideoItem(id, title, "Playlist", thumbnailUrl = thumb, kind = WebKind.PLAYLIST)
                    } else value.values.forEach { walk(it) }
                }
                else -> Unit
            }
        }
        walk(root)
        return YtVideoFeed(cards.values.toList(), continuation = token)
    }

    fun parseFeed(root: JsonObject): YtVideoFeed {
        val videos = LinkedHashMap<String, YtVideoItem>()
        val chips = mutableListOf<YtFeedChip>()
        var continuation: String? = null

        fun walk(el: JsonElement, insideLockupSkip: Boolean = false) {
            when (el) {
                is JsonArray -> el.forEach { walk(it, insideLockupSkip) }
                is JsonObject -> {
                    // Skip Shorts shelves cleanly so the feed shows clean 16:9 videos
                    if (el.containsKey("reelShelfRenderer") || el.containsKey("reelItemRenderer") || el.containsKey("shortsLockupViewModel")) {
                        return
                    }
                    el["chipCloudChipRenderer"]?.asObj()?.let { chip ->
                        val label = extractText(chip["text"])
                        val token = chip.str("navigationEndpoint", "continuationCommand", "token")
                            ?: chip["navigationEndpoint"]?.asObj()?.get("commandExecutorCommand")?.asObj()
                                ?.get("commands")?.asArr()?.firstNotNullOfOrNull { cmd ->
                                    cmd.asObj()?.str("continuationCommand", "token")
                                        ?: cmd.asObj()?.str("reloadContinuationItemsCommand", "continuationItems", "0")
                                }
                            ?: chip.str("onTap", "innertubeCommand", "continuationCommand", "token")
                        val selected = chip["isSelected"]?.asBool() ?: false
                        if (label.isNotBlank() && !token.isNullOrBlank()) {
                            chips += YtFeedChip(label = label, continuation = token, selected = selected)
                        }
                    }
                    el["continuationItemRenderer"]?.asObj()?.let { cont ->
                        if (continuation == null) {
                            continuation = cont.str("continuationEndpoint", "continuationCommand", "token")
                                ?: cont.str("button", "buttonRenderer", "command", "continuationCommand", "token")
                        }
                    }
                    for (key in listOf("videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer")) {
                        el[key]?.asObj()?.let { vr ->
                            parseLegacyVideo(vr)?.let { videos.putIfAbsent(it.id, it) }
                        }
                    }
                    el["lockupViewModel"]?.asObj()?.let { lv ->
                        parseLockupVideo(lv)?.let { videos.putIfAbsent(it.id, it) }
                    }
                    for ((k, v) in el) {
                        if (k != "videoRenderer" && k != "compactVideoRenderer" && k != "gridVideoRenderer" && k != "lockupViewModel") {
                            walk(v, insideLockupSkip)
                        }
                    }
                }
                else -> Unit
            }
        }

        walk(root)
        return YtVideoFeed(
            videos = videos.values.toList(),
            chips = chips.distinctBy { it.label },
            continuation = continuation,
        )
    }

    fun parseShorts(root: JsonObject, includeShortVideos: Boolean = false): YtVideoFeed {
        val shorts = LinkedHashMap<String, YtVideoItem>()
        var continuation: String? = null

        fun parseShortsLockup(sl: JsonObject): YtVideoItem? {
            val id = sl.str("onTap", "innertubeCommand", "reelWatchEndpoint", "videoId")
                ?: sl["entityId"]?.asStr()?.removePrefix("shorts-shelf-item-")?.takeIf { it.length == 11 }
                ?: return null
            val overlayMeta = sl["overlayMetadata"]?.asObj()
            val title = overlayMeta?.str("primaryText", "content")
                ?.takeIf { it.isNotBlank() }
                ?: sl["accessibilityText"]?.asStr()?.substringBefore(" - play Short")?.trim()
                ?: "YouTube Short"
            val views = overlayMeta?.str("secondaryText", "content").orEmpty()
            val thumb = sl["thumbnail"]?.asObj()?.get("sources")?.asArr()
                ?.lastOrNull()?.asObj()?.get("url")?.asStr()
                ?.takeIf { it.isNotBlank() }
                ?: "https://i.ytimg.com/vi/$id/hqdefault.jpg"
            return YtVideoItem(
                id = id,
                title = title,
                channelName = "YouTube Shorts",
                viewCountText = views,
                durationText = "Short",
                durationSec = 45,
                thumbnailUrl = thumb,
            )
        }

        fun parseReelItem(ri: JsonObject): YtVideoItem? {
            val id = ri["videoId"]?.asStr()?.takeIf { it.isNotBlank() }
                ?: ri.str("navigationEndpoint", "reelWatchEndpoint", "videoId")
                ?: return null
            val title = extractText(ri["headline"]).ifBlank { "YouTube Short" }
            val views = extractText(ri["viewCountText"])
            val thumb = extractLastThumb(ri["thumbnail"]).ifBlank { "https://i.ytimg.com/vi/$id/hqdefault.jpg" }
            return YtVideoItem(
                id = id,
                title = title,
                channelName = "YouTube Shorts",
                viewCountText = views,
                durationText = "Short",
                durationSec = 45,
                thumbnailUrl = thumb,
            )
        }

        fun walk(el: JsonElement) {
            when (el) {
                is JsonArray -> el.forEach(::walk)
                is JsonObject -> {
                    el["continuationItemRenderer"]?.asObj()?.let { cont ->
                        if (continuation == null) {
                            continuation = cont.str("continuationEndpoint", "continuationCommand", "token")
                                ?: cont.str("button", "buttonRenderer", "command", "continuationCommand", "token")
                        }
                    }
                    el["shortsLockupViewModel"]?.asObj()?.let { sl ->
                        parseShortsLockup(sl)?.let { shorts.putIfAbsent(it.id, it) }
                    }
                    el["reelItemRenderer"]?.asObj()?.let { ri ->
                        parseReelItem(ri)?.let { shorts.putIfAbsent(it.id, it) }
                    }
                    if (includeShortVideos) {
                        for (key in listOf("videoRenderer", "compactVideoRenderer")) {
                            el[key]?.asObj()?.let { vr ->
                                parseLegacyVideo(vr)?.let { v ->
                                    if (v.durationSec in 1..75 || v.title.contains("#short", ignoreCase = true)) {
                                        shorts.putIfAbsent(v.id, v)
                                    }
                                }
                            }
                        }
                        el["lockupViewModel"]?.asObj()?.let { lv ->
                            parseLockupVideo(lv)?.let { v ->
                                if (v.durationSec in 1..75 || v.title.contains("#short", ignoreCase = true)) {
                                    shorts.putIfAbsent(v.id, v)
                                }
                            }
                        }
                    }
                    for ((k, v) in el) {
                        if (k != "shortsLockupViewModel" && k != "reelItemRenderer") {
                            walk(v)
                        }
                    }
                }
                else -> Unit
            }
        }

        walk(root)
        return YtVideoFeed(videos = shorts.values.toList(), continuation = continuation)
    }

    fun parseWatch(videoId: String, root: JsonObject): YtWatchInfo {
        var title = ""
        var viewCount = ""
        var published = ""
        var channelName = ""
        var channelId = ""
        var channelAvatar = ""
        var subscriberCount = ""
        var likeCount = ""
        var isSubscribed = false
        var description = ""

        val twoCol = root["contents"]?.asObj()?.get("twoColumnWatchNextResults")?.asObj()
        val primaryContents = twoCol?.get("results")?.asObj()?.get("results")?.asObj()?.get("contents")?.asArr()
        primaryContents?.forEach { item ->
            val obj = item.asObj() ?: return@forEach
            obj["videoPrimaryInfoRenderer"]?.asObj()?.let { p ->
                title = extractText(p["title"]).ifBlank { title }
                val vc = p["viewCount"]?.asObj()?.get("videoViewCountRenderer")?.asObj()
                viewCount = extractText(vc?.get("shortViewCount")).ifBlank { extractText(vc?.get("viewCount")) }
                published = extractText(p["relativeDateText"]).ifBlank { extractText(p["dateText"]) }
                p["videoActions"]?.asObj()?.get("menuRenderer")?.asObj()?.get("topLevelButtons")?.asArr()?.forEach { btn ->
                    val b = btn.asObj() ?: return@forEach
                    val vmLike = b["segmentedLikeDislikeButtonViewModel"]?.asObj()
                        ?.get("likeButtonViewModel")?.asObj()
                        ?.get("likeButtonViewModel")?.asObj()
                        ?.get("toggleButtonViewModel")?.asObj()
                        ?.get("toggleButtonViewModel")?.asObj()
                        ?.get("defaultButtonViewModel")?.asObj()
                        ?.get("buttonViewModel")?.asObj()
                        ?.get("title")?.asStr()
                    if (!vmLike.isNullOrBlank()) likeCount = vmLike
                    val legacyLike = b["segmentedLikeDislikeButtonRenderer"]?.asObj()
                        ?.get("likeButton")?.asObj()
                        ?.get("toggleButtonRenderer")?.asObj()
                    if (legacyLike != null && likeCount.isBlank()) {
                        likeCount = extractText(legacyLike["defaultText"])
                    }
                }
            }
            obj["videoSecondaryInfoRenderer"]?.asObj()?.let { s ->
                val owner = s["owner"]?.asObj()?.get("videoOwnerRenderer")?.asObj()
                if (owner != null) {
                    channelName = extractText(owner["title"]).ifBlank { channelName }
                    channelId = owner.str("navigationEndpoint", "browseEndpoint", "browseId").orEmpty().ifBlank { channelId }
                    channelAvatar = extractLastThumb(owner["thumbnail"]).ifBlank { channelAvatar }
                    subscriberCount = extractText(owner["subscriberCountText"]).ifBlank { subscriberCount }
                }
                s["subscribeButton"]?.asObj()?.get("subscribeButtonRenderer")?.asObj()?.let { sb ->
                    isSubscribed = sb["subscribed"]?.asBool() ?: isSubscribed
                    if (channelId.isBlank()) channelId = sb["channelId"]?.asStr().orEmpty()
                }
                description = s.str("attributedDescription", "content")
                    ?: extractText(s["description"]).ifBlank { description }
            }
        }

        val relatedMap = LinkedHashMap<String, YtVideoItem>()
        val secondaryResults = twoCol?.get("secondaryResults")?.asObj()?.get("secondaryResults")?.asObj()
        if (secondaryResults != null) {
            parseFeed(secondaryResults).videos.forEach { v ->
                if (v.id != videoId) relatedMap.putIfAbsent(v.id, v)
            }
        }
        if (relatedMap.isEmpty()) {
            parseFeed(root).videos.forEach { v ->
                if (v.id != videoId) relatedMap.putIfAbsent(v.id, v)
            }
        }

        return YtWatchInfo(
            videoId = videoId,
            title = title,
            channelName = channelName,
            channelId = channelId,
            channelAvatarUrl = channelAvatar,
            subscriberCountText = subscriberCount,
            viewCountText = viewCount,
            publishedText = published,
            likeCountText = likeCount,
            isSubscribed = isSubscribed,
            description = description,
            related = relatedMap.values.toList(),
        )
    }

    fun parseChannel(channelId: String, root: JsonObject): YtChannelInfo {
        var title = ""
        var handle = ""
        var subCount = ""
        var videoCount = ""
        var description = ""
        var avatar = ""
        var banner = ""
        var isSubscribed = false

        val header = root["header"]?.asObj()
        header?.get("c4TabbedHeaderRenderer")?.asObj()?.let { c4 ->
            title = extractText(c4["title"]).ifBlank { title }
            handle = extractText(c4["channelHandleText"]).ifBlank { handle }
            subCount = extractText(c4["subscriberCountText"]).ifBlank { subCount }
            videoCount = extractText(c4["videosCountText"]).ifBlank { videoCount }
            avatar = extractLastThumb(c4["avatar"]).ifBlank { avatar }
            banner = extractLastThumb(c4["banner"]).ifBlank { banner }
            c4["subscribeButton"]?.asObj()?.get("subscribeButtonRenderer")?.asObj()?.let { sb ->
                isSubscribed = sb["subscribed"]?.asBool() ?: isSubscribed
            }
        }

        header?.get("pageHeaderRenderer")?.asObj()?.let { phr ->
            title = phr.str("pageTitle").orEmpty().ifBlank { title }
            val vm = phr["content"]?.asObj()?.get("pageHeaderViewModel")?.asObj()
            if (vm != null) {
                title = vm.str("title", "dynamicTextViewModel", "text", "content").orEmpty().ifBlank { title }
                avatar = vm["image"]?.asObj()?.get("decoratedAvatarViewModel")?.asObj()
                    ?.get("avatar")?.asObj()?.get("avatarViewModel")?.asObj()
                    ?.get("image")?.asObj()?.get("sources")?.asArr()
                    ?.lastOrNull()?.asObj()?.get("url")?.asStr().orEmpty().ifBlank { avatar }
                banner = vm["banner"]?.asObj()?.get("imageBannerViewModel")?.asObj()
                    ?.get("image")?.asObj()?.get("sources")?.asArr()
                    ?.lastOrNull()?.asObj()?.get("url")?.asStr().orEmpty().ifBlank { banner }
                description = vm.str("description", "descriptionPreviewViewModel", "description", "content")
                    .orEmpty().ifBlank { description }

                val metaRows = vm["metadata"]?.asObj()?.get("contentMetadataViewModel")?.asObj()?.get("metadataRows")?.asArr()
                metaRows?.forEach { row ->
                    row.asObj()?.get("metadataParts")?.asArr()?.forEach { part ->
                        val text = part.asObj()?.str("text", "content").orEmpty()
                        when {
                            text.startsWith("@") && handle.isBlank() -> handle = text
                            text.contains("subscriber", ignoreCase = true) && subCount.isBlank() -> subCount = text
                            text.contains("video", ignoreCase = true) && videoCount.isBlank() -> videoCount = text
                        }
                    }
                }
            }
        }

        root["metadata"]?.asObj()?.get("channelMetadataRenderer")?.asObj()?.let { meta ->
            title = meta["title"]?.asStr().orEmpty().ifBlank { title }
            description = meta["description"]?.asStr().orEmpty().ifBlank { description }
            if (avatar.isBlank()) avatar = extractLastThumb(meta["avatar"])
        }

        val feed = parseFeed(root)
        return YtChannelInfo(
            channelId = channelId,
            title = title,
            handle = handle,
            subscriberCountText = subCount,
            videoCountText = videoCount,
            description = description,
            avatarUrl = avatar,
            bannerUrl = banner,
            isSubscribed = isSubscribed,
            videos = feed.videos,
            sortChips = feed.chips,
            continuation = feed.continuation,
        )
    }

    private fun parseLegacyVideo(vr: JsonObject): YtVideoItem? {
        val id = vr["videoId"]?.asStr()?.takeIf { it.isNotBlank() } ?: return null
        // Ignore pure reel navigation items
        if (vr.str("navigationEndpoint", "reelWatchEndpoint", "videoId") != null) return null
        val title = extractText(vr["title"]).takeIf { it.isNotBlank() } ?: return null

        val ownerRuns = vr["ownerText"]?.asObj()?.get("runs")?.asArr()
            ?: vr["longBylineText"]?.asObj()?.get("runs")?.asArr()
            ?: vr["shortBylineText"]?.asObj()?.get("runs")?.asArr()
        val channelName = extractText(vr["ownerText"])
            .ifBlank { extractText(vr["longBylineText"]) }
            .ifBlank { extractText(vr["shortBylineText"]) }
        val channelId = ownerRuns?.firstOrNull()?.asObj()?.str("navigationEndpoint", "browseEndpoint", "browseId")
        val avatar = extractLastThumb(
            vr["channelThumbnailSupportedRenderers"]?.asObj()
                ?.get("channelThumbnailWithLinkRenderer")?.asObj()
                ?.get("thumbnail"),
        ).ifBlank { extractLastThumb(vr["channelThumbnail"]) }

        val durationText = extractText(vr["lengthText"]).ifBlank {
            findTexts(vr["thumbnailOverlays"], "thumbnailOverlayTimeStatusRenderer")
                .firstOrNull { TIMECODE.matches(it) }.orEmpty()
        }
        val durationSec = runCatching { durationText.parseTime() }.getOrNull() ?: 0
        val views = extractText(vr["shortViewCountText"]).ifBlank { extractText(vr["viewCountText"]) }
        val published = extractText(vr["publishedTimeText"])
        val thumb = extractLastThumb(vr["thumbnail"]).ifBlank { "https://i.ytimg.com/vi/$id/hqdefault.jpg" }

        return YtVideoItem(
            id = id,
            title = title,
            channelName = channelName,
            channelId = channelId,
            channelAvatarUrl = avatar,
            durationText = durationText,
            durationSec = durationSec,
            viewCountText = views,
            likeCountText = extractText(vr["likeCountText"]).ifBlank { extractText(vr["shortLikeCountText"]) },
            publishedTimeText = published,
            thumbnailUrl = thumb,
        )
    }

    private fun parseLockupVideo(lv: JsonObject): YtVideoItem? {
        val contentType = lv["contentType"]?.asStr()
        if (contentType != null && contentType != "LOCKUP_CONTENT_TYPE_VIDEO") return null
        val id = lv["contentId"]?.asStr()?.takeIf { it.length == 11 } ?: return null
        val meta = lv["metadata"]?.asObj()?.get("lockupMetadataViewModel")?.asObj() ?: return null
        val title = meta.str("title", "content")?.takeIf { it.isNotBlank() } ?: return null

        val rows = meta["metadata"]?.asObj()
            ?.get("contentMetadataViewModel")?.asObj()
            ?.get("metadataRows")?.asArr()
        val parts = mutableListOf<String>()
        rows?.forEach { row ->
            row.asObj()?.get("metadataParts")?.asArr()?.forEach { part ->
                val txt = part.asObj()?.str("text", "content")
                if (!txt.isNullOrBlank()) parts += txt
            }
        }
        val channelName = parts.getOrNull(0).orEmpty()
        val views = parts.firstOrNull { it.contains("view", ignoreCase = true) || it.contains("watching", ignoreCase = true) }.orEmpty()
        val likes = parts.drop(1).firstOrNull { it.contains("like", ignoreCase = true) && it.any(Char::isDigit) }.orEmpty()
        val published = parts.lastOrNull { it != channelName && it != views && it != likes }.orEmpty()

        val decoratedAvatar = meta["image"]?.asObj()?.get("decoratedAvatarViewModel")?.asObj()
        val avatar = decoratedAvatar
            ?.get("avatar")?.asObj()
            ?.get("avatarViewModel")?.asObj()
            ?.get("image")?.asObj()
            ?.get("sources")?.asArr()
            ?.lastOrNull()?.asObj()?.get("url")?.asStr().orEmpty()
        val channelId = decoratedAvatar?.str("rendererContext", "commandContext", "onTap", "innertubeCommand", "browseEndpoint", "browseId")

        val thumbModel = lv["contentImage"]?.asObj()?.get("thumbnailViewModel")?.asObj()
        val thumb = thumbModel?.get("image")?.asObj()?.get("sources")?.asArr()
            ?.lastOrNull()?.asObj()?.get("url")?.asStr()
            ?: "https://i.ytimg.com/vi/$id/hqdefault.jpg"

        // The badge sits under different overlay wrappers depending on the layout YouTube serves,
        // so search the whole thumbnail model for it.
        val badges = findTexts(thumbModel, "thumbnailBadgeViewModel")
        val durationText = badges.firstOrNull { TIMECODE.matches(it) }
            ?: badges.firstOrNull { it.equals("LIVE", ignoreCase = true) }.orEmpty()
        val durationSec = runCatching { durationText.parseTime() }.getOrNull() ?: 0

        return YtVideoItem(
            id = id,
            title = title,
            channelName = channelName,
            channelId = channelId,
            channelAvatarUrl = avatar,
            durationText = durationText,
            durationSec = durationSec,
            viewCountText = views,
            likeCountText = likes,
            publishedTimeText = published,
            thumbnailUrl = thumb,
        )
    }

    private val TIMECODE = Regex("""\d{1,2}(:\d{2}){1,2}""")

    /** Collects the "text" of every object stored under [key], at any depth. */
    private fun findTexts(el: JsonElement?, key: String): List<String> = when (el) {
        is JsonArray -> el.flatMap { findTexts(it, key) }
        is JsonObject -> el.entries.flatMap { (k, v) ->
            if (k == key) {
                val text = v.asObj()?.get("text")
                listOf(text?.asStr() ?: extractText(text))
            } else {
                findTexts(v, key)
            }
        }
        else -> emptyList()
    }

    private fun extractLastThumb(el: JsonElement?): String {
        val list = el?.asObj()?.get("thumbnails")?.asArr() ?: return ""
        return list.lastOrNull()?.asObj()?.get("url")?.asStr().orEmpty()
    }

    private fun extractText(el: JsonElement?): String {
        val obj = el?.asObj() ?: return el?.asStr().orEmpty()
        obj["simpleText"]?.asStr()?.let { return it }
        val runs = obj["runs"]?.asArr() ?: return obj["content"]?.asStr().orEmpty()
        return runs.mapNotNull { it.asObj()?.get("text")?.asStr() }.joinToString("")
    }

    private fun JsonElement.asObj(): JsonObject? = this as? JsonObject
    private fun JsonElement.asArr(): JsonArray? = this as? JsonArray
    private fun JsonElement.asStr(): String? = (this as? JsonPrimitive)?.contentOrNull
    private fun JsonElement.asBool(): Boolean? = (this as? JsonPrimitive)?.booleanOrNull
    private fun JsonObject.str(vararg keys: String): String? {
        var cur: JsonElement = this
        for (k in keys) {
            cur = (cur as? JsonObject)?.get(k) ?: return null
        }
        return cur.asStr()
    }
}
