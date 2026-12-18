package app.mooziac.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.*
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.mooziacSwitchColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

internal val TileKind.icon get() = when (this) {
    TileKind.SPEED_DIAL -> Icons.Rounded.GridView
    TileKind.YOUTUBE -> Icons.Rounded.SmartDisplay
    TileKind.MUSIC_VIDEOS -> Icons.Rounded.MusicVideo
    TileKind.PLAYLIST -> Icons.Rounded.LibraryMusic
    TileKind.RECENT -> Icons.Rounded.History
    TileKind.LIKES -> Icons.Rounded.Favorite
    TileKind.PODCASTS -> Icons.Rounded.Podcasts
    TileKind.DISCOVER -> Icons.Rounded.Explore
    TileKind.DOWNLOADS -> Icons.Rounded.Download
    TileKind.ARTIST -> Icons.Rounded.Mic
    TileKind.LYRICS -> Icons.Rounded.Lyrics
    TileKind.QUEUE -> Icons.AutoMirrored.Rounded.QueueMusic
    TileKind.LOUNGE, TileKind.COMPANION -> Icons.Rounded.Group
    TileKind.PLAYER -> Icons.Rounded.GraphicEq
}

@Composable
internal fun SpacesSettings(graph: AppGraph) {
    val spaces by graph.spaces.layouts.collectAsState()
    val media by graph.media.options.collectAsState()
    val tokens = LocalMooziacTokens.current
    var docked by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<Int?>(null) }
    val layout = spaces.layout(docked)
    val preset = SpacePreset.entries.firstOrNull { it != SpacePreset.CUSTOM && it.layout() == spaces }
        ?: SpacePreset.CUSTOM
    Column {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(false, true).forEach { mode ->
                FilterChip(selected = mode == docked, onClick = { docked = mode },
                    label = { Text(if (mode) "Docked playback" else "Normal Home") })
            }
        }
        Text("Tap a tile to edit it. Add more sources to swipe between them on Home.",
            color = tokens.textSecondary, fontSize = 13.sp)
        Column(Modifier.fillMaxWidth().height(236.dp).padding(vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            repeat(2) { index ->
                val tile = layout.tile(index)
                val source = tile.sources.first()
                val fraction = layout.split.fraction
                val color = if (index == 0) tokens.accent else tokens.textSecondary
                Row(Modifier.weight(if (index == 0) fraction else 1f - fraction).fillMaxWidth()
                    .clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(
                        listOf(color.copy(0.26f), tokens.glassFill))).clickable { editing = index }
                    .padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Icon(source.kind.icon, null, Modifier.size(30.dp), tint = tokens.textPrimary)
                    Column(Modifier.weight(1f)) {
                        Text("TILE ${index + 1}", color = tokens.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        Text(tile.sources.joinToString("  ·  ") { it.title }, color = tokens.textPrimary,
                            fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Icon(Icons.Rounded.Edit, "Edit tile ${index + 1}", tint = tokens.textSecondary)
                }
            }
        }
        SettingsSection("Customize Home") {
            SettingsRow(Icons.Rounded.SwapVert, "Swap tiles", onClick = {
                graph.spaces.save(spaces.edit(docked, layout.swap()))
            }) { SettingsChevron() }
            SettingsDivider()
            ChoiceRow("Tile proportions", Icons.Rounded.ViewAgenda, layout.split, TileSplit.entries, { it.label },
                "Adaptive gives the docked music player a widescreen shape.") {
                graph.spaces.save(spaces.edit(docked, layout.copy(split = it)))
            }
            SettingsDivider()
            SettingsRow(Icons.Rounded.AutoAwesome, "Adaptive layout",
                "Switch layouts when you dock the mini player on Home.") {
                Switch(spaces.adaptive, { graph.spaces.save(spaces.copy(adaptive = it)) }, colors = mooziacSwitchColors(tokens))
            }
            SettingsDivider()
            ChoiceRow("Preset", Icons.Rounded.Dashboard, preset, SpacePreset.entries.filter { it != SpacePreset.CUSTOM },
                { it.label }, "Choosing a preset replaces both layouts. Edit any tile to create a custom layout.") {
                graph.spaces.save(it.layout())
            }
        }
        SettingsSection("Home media") {
            ChoiceRow("Thumbnail quality", Icons.Rounded.Photo, media.thumbnail, ThumbnailQuality.entries, { it.label },
                "Auto uses the largest artwork on unmetered Wi-Fi. Data Saver and Low Power use Standard.") {
                graph.media.update { copy(thumbnail = it) }
            }
            SettingsDivider()
            SettingsRow(Icons.Rounded.SignalCellularAlt, "HD thumbnails on mobile data") {
                Switch(media.mobileHd, { graph.media.update { copy(mobileHd = it) } }, colors = mooziacSwitchColors(tokens))
            }
            SettingsDivider()
            ChoiceRow("Preview quality", Icons.Rounded.Videocam, media.homeVideo, HomeVideoQuality.entries, { it.label },
                "Shared with Home video quality in Audio & Playback. Autoplay is set inside each tile.") {
                graph.media.update { copy(homeVideo = it) }
            }
        }
        TextButton(onClick = { graph.spaces.save(HomeSpaces()); docked = false },
            modifier = Modifier.align(Alignment.CenterHorizontally)) { Text("Restore original layouts", color = tokens.accent) }
    }
    editing?.let { slot -> TileEditor(graph, docked, slot) { editing = null } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TileEditor(graph: AppGraph, docked: Boolean, slot: Int, close: () -> Unit) {
    val spaces by graph.spaces.layouts.collectAsState()
    val layout = spaces.layout(docked)
    val original = layout.tile(slot)
    val tokens = LocalMooziacTokens.current
    var tile by remember(original) { mutableStateOf(original) }
    var choosing by remember { mutableStateOf<TileKind?>(null) }
    var replace by remember { mutableIntStateOf(0) }
    fun select(source: TileSource) {
        val list = tile.sources.toMutableList()
        if (tile.player || source.kind == TileKind.PLAYER) {
            list.clear()
            list.add(source)
        } else if (replace < list.size) {
            val other = list.indexOf(source)
            if (other >= 0) list[other] = list[replace]
            list[replace] = source
        } else if (source !in list) list.add(source)
        tile = tile.copy(sources = list)
        replace = list.lastIndex + 1
        choosing = null
    }
    ModalBottomSheet(onDismissRequest = close, containerColor = tokens.dialogSurface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        val kind = choosing
        if (kind != null) {
            SourcePicker(graph, kind, { choosing = null }, ::select)
        } else {
            Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Tile ${slot + 1}", Modifier.weight(1f), color = tokens.textPrimary,
                    fontSize = 22.sp, fontWeight = FontWeight.Bold)
                TextButton(onClick = close) { Text("Cancel", color = tokens.textSecondary) }
                Button(onClick = {
                    graph.spaces.save(spaces.edit(docked, layout.replace(slot, tile)))
                    close()
                }) { Text("Save") }
            }
            LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp)) {
                itemsIndexed(tile.sources) { index, source ->
                    SettingsRow(source.kind.icon, source.title,
                        if (index == replace) "Choose a replacement below" else "Page ${index + 1} · Tap to replace",
                        onClick = { replace = index }) {
                        if (tile.sources.size > 1) IconButton(onClick = {
                            tile = tile.copy(sources = tile.sources.filterIndexed { i, _ -> i != index })
                            replace = tile.sources.size
                        }) { Icon(Icons.Rounded.Close, "Remove ${source.title}", tint = tokens.textSecondary) }
                    }
                }
                if (!tile.player) item {
                    SettingsRow(Icons.Rounded.Add, "Add a swipe page", onClick = { replace = tile.sources.size }) {
                        if (replace >= tile.sources.size) Icon(Icons.Rounded.Check, null, tint = tokens.accent)
                    }
                }
                if (tile.sources.any { it.kind in listOf(TileKind.YOUTUBE, TileKind.PLAYER, TileKind.MUSIC_VIDEOS) }) item {
                    ChoiceRow("Autoplay previews", Icons.Rounded.PlayCircle, tile.autoplay, PreviewMode.entries,
                        { it.label }, "Data Saver and Low Power pause silent previews.") { tile = tile.copy(autoplay = it) }
                }
                item {
                    Text(if (replace >= tile.sources.size) "Add a source" else "Replace page ${replace + 1}",
                        Modifier.padding(14.dp), color = tokens.textPrimary, fontWeight = FontWeight.Bold)
                }
                items(TileKind.entries.filter { it != TileKind.PLAYER ||
                    docked && !layout.tile(1 - slot).player && tile.sources.size == 1 }) { source ->
                    SettingsRow(source.icon, source.label, when (source) {
                        TileKind.PLAYER -> "Standalone tile with track swipe controls"
                        TileKind.COMPANION -> "Shows Lounge when connected"
                        else -> null
                    }, onClick = {
                        if (source == TileKind.PLAYLIST || source == TileKind.ARTIST) choosing = source
                        else select(TileSource(source))
                    }) {
                        if (tile.sources.any { it.kind == source }) Icon(Icons.Rounded.Check, null, tint = tokens.accent)
                        else SettingsChevron()
                    }
                }
            }
        }
    }
}

@Composable
private fun SourcePicker(graph: AppGraph, kind: TileKind, back: () -> Unit, select: (TileSource) -> Unit) {
    val tokens = LocalMooziacTokens.current
    var query by remember { mutableStateOf("") }
    var options by remember { mutableStateOf<List<TileSource>?>(null) }
    LaunchedEffect(query) {
        val term = query.trim()
        options = null
        if (term.isNotEmpty()) delay(320)
        options = withContext(Dispatchers.IO) {
            if (kind == TileKind.ARTIST) {
                if (term.isEmpty()) graph.accountSync.read(app.mooziac.core.sync.SyncGroup.ARTISTS)
                    .map { TileSource(kind, it.id, it.title) }
                else searchArtists(term).filterIsInstance<ArtistItem>().map { TileSource(kind, it.id, it.title) }
            } else {
                val local = graph.db.fetchPlaylists().filter { it.name.contains(term, true) }
                    .map { TileSource(kind, "local/${it.id}", it.name) }
                val online = if (term.isEmpty()) ytmPlaylists(graph) else searchCollections(term, false)
                local + online.filterIsInstance<PlaylistItem>().map { TileSource(kind, it.id, it.title) }
            }
        }.filter { it.id.isNotBlank() }.distinctBy { it.id }
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp).imePadding()) {
        TextButton(onClick = back) { Text("‹  Back to tile", color = tokens.accent) }
        OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true,
            label = { Text(if (kind == TileKind.ARTIST) "Search artists" else "Search playlists") })
        LazyColumn(Modifier.fillMaxWidth().heightIn(min = 156.dp, max = 420.dp)) {
            if (options.isNullOrEmpty()) item {
                Text(when {
                    options == null -> "Loading…"
                    query.isBlank() -> "Type a name to search."
                    else -> "No matches. Try another name."
                }, Modifier.padding(16.dp), color = tokens.textSecondary)
            }
            items(options.orEmpty(), key = { it.id }) { option ->
                SettingsRow(kind.icon, option.title, if (option.id.startsWith("local/")) "On this device" else "YouTube Music",
                    onClick = { select(option) }) { SettingsChevron() }
            }
        }
    }
}
