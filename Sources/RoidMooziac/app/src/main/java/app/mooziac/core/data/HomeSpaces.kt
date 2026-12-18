package app.mooziac.core.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

internal enum class TileKind(val label: String) {
    SPEED_DIAL("Speed Dial"), YOUTUBE("YouTube"), MUSIC_VIDEOS("Music videos"),
    PLAYLIST("Pinned playlist"), RECENT("Recently played"), LIKES("Liked songs"),
    PODCASTS("Podcasts"), DISCOVER("Discover"), DOWNLOADS("Downloads"), ARTIST("Artist"),
    LYRICS("Live lyrics"), QUEUE("Up next"), LOUNGE("Lounge"), PLAYER("Music player"),
    COMPANION("Up next or Lounge"),
}

@Serializable
internal data class TileSource(val kind: TileKind, val id: String = "", val name: String = "") {
    val title get() = name.ifBlank { kind.label }
}

internal enum class PreviewMode(val label: String) { ALWAYS("Always"), WIFI("Wi-Fi only"), OFF("Off") }

@Serializable
internal data class SpaceTile(val sources: List<TileSource>, val autoplay: PreviewMode = PreviewMode.ALWAYS) {
    constructor(kind: TileKind) : this(listOf(TileSource(kind)))
    val player get() = sources.firstOrNull()?.kind == TileKind.PLAYER
    val valid get() = sources.isNotEmpty() && sources.distinct().size == sources.size &&
        sources.all { it.kind != TileKind.PLAYER || sources.size == 1 } &&
        sources.all { it.kind !in listOf(TileKind.PLAYLIST, TileKind.ARTIST) || it.id.isNotBlank() }
}

internal enum class TileSplit(val label: String, val fraction: Float) {
    AUTO("Adaptive", .5f), EVEN("50 / 50", .5f), FIRST("60 / 40", .6f), SECOND("40 / 60", .4f)
}

@Serializable
internal data class SpaceLayout(
    val first: SpaceTile, val second: SpaceTile, val split: TileSplit = TileSplit.AUTO,
) {
    fun tile(index: Int) = if (index == 0) first else second
    fun replace(index: Int, tile: SpaceTile) = if (index == 0) copy(first = tile) else copy(second = tile)
    fun swap() = copy(first = second, second = first)
    val playerSlot get() = when {
        first.player -> 0
        second.player -> 1
        else -> null
    }
    val valid get() = first.valid && second.valid && !(first.player && second.player)
}

internal enum class SpacePreset(val label: String) {
    DEFAULT("Original"), MUSIC("Music Focus"), VIDEO("Video Focus"), MINIMAL("Minimal"), CUSTOM("Custom")
}

@Serializable
internal data class HomeSpaces(
    val normal: SpaceLayout = SpaceLayout(SpaceTile(TileKind.SPEED_DIAL), SpaceTile(TileKind.YOUTUBE)),
    val playback: SpaceLayout = SpaceLayout(SpaceTile(TileKind.PLAYER), SpaceTile(TileKind.COMPANION)),
    val adaptive: Boolean = true,
) {
    fun layout(docked: Boolean) = if (docked) playback else normal
    fun edit(docked: Boolean, value: SpaceLayout) =
        if (docked) copy(playback = value) else copy(normal = value)
    val valid get() = normal.valid && normal.playerSlot == null && playback.valid
}

internal fun SpacePreset.layout(): HomeSpaces = when (this) {
    SpacePreset.MUSIC -> HomeSpaces(
        normal = SpaceLayout(SpaceTile(TileKind.SPEED_DIAL), SpaceTile(TileKind.DISCOVER)),
        playback = SpaceLayout(SpaceTile(TileKind.PLAYER), SpaceTile(TileKind.QUEUE)),
    )
    SpacePreset.VIDEO -> HomeSpaces(
        normal = SpaceLayout(SpaceTile(TileKind.YOUTUBE), SpaceTile(TileKind.MUSIC_VIDEOS), TileSplit.FIRST),
        playback = SpaceLayout(SpaceTile(TileKind.PLAYER), SpaceTile(TileKind.YOUTUBE)),
    )
    SpacePreset.MINIMAL -> HomeSpaces(
        normal = SpaceLayout(SpaceTile(TileKind.RECENT), SpaceTile(TileKind.LIKES)),
        playback = SpaceLayout(SpaceTile(TileKind.LYRICS), SpaceTile(TileKind.QUEUE)),
    )
    else -> HomeSpaces()
}

internal fun readSpaces(json: Json, saved: String?): HomeSpaces =
    saved?.let { runCatching { json.decodeFromString<HomeSpaces>(it) }.getOrNull() }
        ?.takeIf { it.valid } ?: HomeSpaces()

internal class SpacePreferences(context: Context, private val json: Json) {
    private val store = context.getSharedPreferences("home_spaces", Context.MODE_PRIVATE)
    private val current = MutableStateFlow(readSpaces(json, store.getString("layouts", null)))
    val layouts = current.asStateFlow()

    fun save(value: HomeSpaces) {
        if (!value.valid || current.value == value) return
        store.edit().putString("layouts", json.encodeToString(value)).apply()
        current.value = value
    }
}
