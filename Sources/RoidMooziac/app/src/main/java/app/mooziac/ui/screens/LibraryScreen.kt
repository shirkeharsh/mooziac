package app.mooziac.ui.screens

import androidx.compose.foundation.combinedClickable
import androidx.activity.compose.BackHandler
import android.Manifest
import android.content.Intent
import android.provider.Settings
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.SnackbarDuration
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.saveable.rememberSaveable
import app.mooziac.core.library.DownloadedAudio
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.delay
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import app.mooziac.core.sync.SyncGroup
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Album
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.FileDownload
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.QueueMusic
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FileOpen
import androidx.compose.material.icons.rounded.FileUpload
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.RangeSlider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.compose.ui.res.stringResource
import app.mooziac.R
import app.mooziac.AppGraph
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacPlaylist
import androidx.compose.material.icons.rounded.Link
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.download.DownloadFormat
import app.mooziac.core.download.DownloadJob
import app.mooziac.core.download.DownloadState
import app.mooziac.core.library.PlaylistFileCodec
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.SongItem
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.MooziacTimecodeStyle
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun LibraryScreen(
    graph: AppGraph,
    bottomInsetPadding: Dp,
    selected: Boolean,
    requestedPlaylist: Long? = null,
    playlistOpened: () -> Unit = {},
    onWatch: (MooziacTrack, List<MooziacTrack>) -> Unit,
) {
    val context = LocalContext.current
    val tokens = LocalMooziacTokens.current
    val scope = rememberCoroutineScope()

    var selectedSection by rememberSaveable { mutableIntStateOf(-1) }
    var groupFilter by rememberSaveable { mutableStateOf<String?>(null) }
    var folderPath by rememberSaveable { mutableStateOf("") }
    var liked by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    var playlists by remember { mutableStateOf<List<MooziacPlaylist>>(emptyList()) }
    var localTracks by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    var activeId by rememberSaveable { mutableStateOf<Long?>(null) }
    var activePlaylistTracks by remember(activeId) { mutableStateOf<Pair<MooziacPlaylist, List<MooziacTrack>>?>(null) }
    var showCreateDialog by remember { mutableStateOf(false) }
    var showAddPlaylistMenu by rememberSaveable { mutableStateOf(false) }
    var showSpotify by rememberSaveable { mutableStateOf(false) }
    val spotify by graph.spotifyImport.state.collectAsState()
    var showSoundCloud by rememberSaveable { mutableStateOf(false) }
    val soundCloud by graph.soundCloudImport.state.collectAsState()
    var trimTarget by remember { mutableStateOf<MooziacTrack?>(null) }

    var downloads by remember { mutableStateOf<List<DownloadedAudio>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var sheet by remember { mutableStateOf<String?>(null) }
    var songMenu by remember { mutableStateOf<MooziacTrack?>(null) }
    var playlistMenu by remember { mutableStateOf<MooziacPlaylist?>(null) }
    var exportId by rememberSaveable { mutableStateOf<Long?>(null) }
    val snackbar = remember { SnackbarHostState() }
    val revision by graph.db.libraryRevision.collectAsState()
    val sync by graph.accountSync.state.collectAsState()
    val jobs = graph.ytDlp.jobs.collectAsState()
    val isUpdatingYtdlp by graph.ytDlp.isUpdating.collectAsState()
    val ytdlpBanner by graph.ytDlp.bannerMessage.collectAsState()
    val downloadTick by graph.ytDlp.completedRefreshTick.collectAsState()
    val playerState by graph.player.displayState.collectAsState()

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = tokens.textPrimary,
        unfocusedTextColor = tokens.textPrimary,
        focusedLabelColor = tokens.accent,
        unfocusedLabelColor = tokens.textSecondary,
        cursorColor = tokens.accent,
        focusedBorderColor = tokens.accent,
        unfocusedBorderColor = tokens.fieldBorder,
        focusedContainerColor = tokens.fieldFill,
        unfocusedContainerColor = tokens.fieldFill,
    )

    val audioPerm = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE
    fun hasAccess() = ContextCompat.checkSelfPermission(context, audioPerm) == PackageManager.PERMISSION_GRANTED
    var canRead by remember { mutableStateOf(hasAccess()) }
    var refresh by remember { mutableIntStateOf(0) }
    val permissionPrefs = remember { context.getSharedPreferences("audio_access", 0) }
    var blocked by remember { mutableStateOf(permissionPrefs.getBoolean(audioPerm, false)) }
    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        canRead = granted
        blocked = !granted && (context as? android.app.Activity)?.shouldShowRequestPermissionRationale(audioPerm) == false
        permissionPrefs.edit().putBoolean(audioPerm, blocked).apply()
        refresh++
    }
    val accessLabel = if (blocked) "Open Settings" else "Allow Audio Access"
    val access: () -> Unit = {
        if (blocked) context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
        else permLauncher.launch(audioPerm)
    }
    DisposableEffect(context) {
        val lifecycle = (context as? androidx.lifecycle.LifecycleOwner)?.lifecycle
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                canRead = hasAccess()
                refresh++
            }
        }
        lifecycle?.addObserver(observer)
        onDispose { lifecycle?.removeObserver(observer) }
    }

    val importLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            val summary = withContext(Dispatchers.IO) {
                var playlistsCreated = 0
                var totalTracks = 0
                var lastName = ""
                for (uri in uris) {
                    val displayName = runCatching {
                        context.contentResolver.query(
                            uri,
                            arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                            null,
                            null,
                            null,
                        )?.use { c ->
                            if (c.moveToFirst()) c.getString(0)?.takeIf { it.isNotBlank() } else null
                        }
                    }.getOrNull()
                        ?: uri.lastPathSegment?.substringAfterLast('/')
                            ?.takeIf { !it.startsWith("msf:", ignoreCase = true) && !it.all(Char::isDigit) }
                        ?: "Imported Playlist.m3u8"
                    val content = runCatching {
                        context.contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }.orEmpty()
                    }.getOrDefault("")
                    val ext = displayName.substringAfterLast('.', "m3u8")
                    val entries = PlaylistFileCodec.parse(content, ext)
                    if (entries.isEmpty()) continue
                    val playlistName = PlaylistFileCodec.extractPlaylistName(content, ext)
                        ?: displayName.substringBeforeLast('.').trim().ifBlank { "Imported Playlist" }
                    val pid = graph.db.createPlaylist(playlistName)
                    var count = 0
                    entries.forEach { entry ->
                        val track = if (!entry.videoId.isNullOrBlank()) {
                            MooziacTrack(
                                id = entry.videoId,
                                title = entry.title,
                                artist = entry.artist,
                                artworkUrl = ArtworkUrl.highRes(null, entry.videoId, 1080),
                                durationSec = entry.durationSec,
                            )
                        } else {
                            val match = YouTube.search("${entry.title} ${entry.artist}", YouTube.SearchFilter.FILTER_SONG)
                                .getOrNull()?.items?.firstOrNull() as? SongItem
                            match?.toMooziacTrack()
                        }
                        if (track != null) {
                            graph.db.addTrackToPlaylist(pid, track)
                            count++
                        }
                    }
                    if (count > 0) {
                        playlistsCreated++
                        totalTracks += count
                        lastName = playlistName
                    }
                }
                Triple(playlistsCreated, totalTracks, lastName)
            }
            val (plCount, trCount, lastName) = summary
            val msg = when {
                plCount == 0 -> "No tracks found in selected file(s)"
                plCount == 1 -> "Imported $trCount tracks into $lastName"
                else -> "Imported $plCount playlists ($trCount tracks)"
            }
            Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
        }
    }

    val exportLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("audio/x-mpegurl")) { uri: Uri? ->
        val id = exportId ?: return@rememberLauncherForActivityResult
        exportId = null
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch(Dispatchers.IO) {
            val pl = graph.db.fetchPlaylists().find { it.id == id } ?: return@launch
            val m3u = PlaylistFileCodec.exportM3u8(pl.name, graph.db.fetchPlaylistTracks(id))
            context.contentResolver.openOutputStream(uri)?.bufferedWriter()?.use { it.write(m3u) }
        }
    }
    fun export(pl: MooziacPlaylist) {
        exportId = pl.id
        exportLauncher.launch("${pl.name}.m3u8")
    }

    LaunchedEffect(requestedPlaylist, selected) {
        if (selected && requestedPlaylist != null) {
            groupFilter = null
            selectedSection = if (requestedPlaylist == LOCAL_LIKES) 0 else 1
            activeId = requestedPlaylist.takeUnless { it == LOCAL_LIKES }
            playlistOpened()
        }
    }
    LaunchedEffect(sync.signedIn, sync.revision) {
        if (sync.signedIn) withContext(Dispatchers.IO) { graph.accountSync.mirrorCachedPlaylists() }
    }
    LaunchedEffect(revision, activeId) {
        val requestedId = activeId
        val data = withContext(Dispatchers.IO) {
            val lists = graph.db.fetchPlaylists()
            val active = lists.find { it.id == requestedId }?.let { it to graph.db.fetchPlaylistTracks(it.id) }
            Triple(graph.db.fetchLikedTracks(), lists, active)
        }
        liked = data.first
        playlists = data.second
        if (activeId == requestedId) {
            activePlaylistTracks = data.third
            if (data.third == null) activeId = null
        }
    }
    LaunchedEffect(selectedSection, downloadTick, refresh, canRead) {
        if (selectedSection !in listOf(2, 3, 4, 5, 7)) return@LaunchedEffect
        graph.localLibrary.changes.collectLatest {
            delay(150)
            if (selectedSection == 2) {
                try {
                    downloads = if (Build.VERSION.SDK_INT < 29 && !canRead) emptyList()
                        else graph.localLibrary.downloads()
                    failed = false
                } catch (e: Exception) {
                    if (e is kotlinx.coroutines.CancellationException) throw e
                    failed = true
                }
            } else {
                localTracks = if (canRead) runCatching { graph.localLibrary.scanDeviceAudio() }.getOrDefault(emptyList()) else emptyList()
            }
        }
    }
    val likedIds = remember(liked) { liked.mapTo(mutableSetOf()) { it.id } }
    fun marked(track: MooziacTrack) = track.copy(isLiked = track.id in likedIds)
    Box(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .padding(horizontal = 20.dp),
        ) {
            Spacer(Modifier.height(12.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = if (selectedSection == 2) stringResource(R.string.downloads) else stringResource(R.string.nav_library),
                    color = tokens.textPrimary,
                    fontFamily = AppDisplayFontFamily,
                    fontSize = 34.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.6).sp,
                )
                if (selectedSection == 2) {
                    IconButton(onClick = { sheet = "add" }) {
                        Icon(Icons.Rounded.Add, "New download", tint = tokens.accent)
                    }
                } else {
                    IconButton(onClick = { showAddPlaylistMenu = true }) {
                        Icon(Icons.Rounded.Add, contentDescription = "Add or import playlist", tint = tokens.accent)
                    }
                }
            }

            Spacer(Modifier.height(10.dp))

            (spotify as? app.mooziac.core.spotify.SpotifyImportState.Running)?.let { running ->
                Text(
                    "Importing from Spotify… ${running.done}/${running.total}", color = tokens.accent, fontSize = 13.sp,
                    modifier = Modifier.fillMaxWidth().clickable { showSpotify = true }.padding(vertical = 6.dp),
                )
            }
            (soundCloud as? app.mooziac.core.soundcloud.SoundCloudImportState.Running)?.let { running ->
                Text(
                    "Importing from SoundCloud… ${running.done}/${running.total}", color = tokens.accent, fontSize = 13.sp,
                    modifier = Modifier.fillMaxWidth().clickable { showSoundCloud = true }.padding(vertical = 6.dp),
                )
            }

            BackHandler(enabled = selected && selectedSection != -1) {
                when {
                    activeId != null -> activeId = null
                    selectedSection == 7 && folderPath.isNotEmpty() ->
                        folderPath = if (folderPath.contains('/')) folderPath.substringBeforeLast('/') else ""
                    groupFilter != null -> groupFilter = null
                    else -> selectedSection = -1
                }
            }
            if (selectedSection != -1) {
                Text(
                    when {
                        activeId != null -> "‹ " + stringResource(R.string.playlists)
                        selectedSection == 7 && folderPath.isNotEmpty() ->
                            "‹ " + (if (folderPath.contains('/')) folderPath.substringBeforeLast('/').substringAfterLast('/') else stringResource(R.string.folders))
                        groupFilter != null -> if (selectedSection == 4) "‹ " + stringResource(R.string.artists) else "‹ " + stringResource(R.string.albums)
                        else -> "‹ " + stringResource(R.string.nav_library)
                    }, color = tokens.accent, fontSize = 16.sp,
                    modifier = Modifier.clickable {
                        when {
                            activeId != null -> activeId = null
                            selectedSection == 7 && folderPath.isNotEmpty() ->
                                folderPath = if (folderPath.contains('/')) folderPath.substringBeforeLast('/') else ""
                            groupFilter != null -> groupFilter = null
                            else -> selectedSection = -1
                        }
                    }.padding(vertical = 8.dp),
                )
            }
            if (selectedSection == 2 || selectedSection == 3 || selectedSection == 7) {
                Row(Modifier.padding(bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(
                        stringResource(R.string.all_songs) to 3,
                        stringResource(R.string.folders) to 7,
                        stringResource(R.string.downloads) to 2,
                    ).forEach { (label, section) ->
                        FilterChip(
                            selected = selectedSection == section,
                            onClick = {
                                selectedSection = section
                                if (section == 7) folderPath = ""
                            },
                            label = { Text(label) },
                            colors = FilterChipDefaults.filterChipColors(
                                labelColor = tokens.textSecondary,
                                selectedContainerColor = tokens.accent,
                                selectedLabelColor = tokens.onAccent,
                            ),
                        )
                    }
                }
            }

            when {
                selectedSection == 6 && sync.signedIn -> AccountLibrary(graph, bottomInsetPadding, selected, onWatch)
                selectedSection == -1 -> Column(
                    Modifier.verticalScroll(rememberScrollState()).padding(bottom = bottomInsetPadding),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    val art = libraryBoxArt(graph, selected, canRead, downloadTick to refresh)
                    fun open(section: Int) {
                        selectedSection = section
                        groupFilter = null
                        if (section in 4..5 && !canRead && !blocked) permLauncher.launch(audioPerm)
                    }
                    val gap = Arrangement.spacedBy(10.dp)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = gap) {
                        val tile = Modifier.weight(1f).aspectRatio(1.45f)
                        LibraryTile(stringResource(R.string.ytm_liked), Icons.Rounded.Favorite, art[LibraryBox.YTM_LIKED], tile) {
                            openDetail = Detail("Liked Music", "LM", false)
                        }
                        LibraryTile(stringResource(R.string.ytm_history), Icons.Outlined.History, art[LibraryBox.YTM_HISTORY], tile) {
                            openDetail = Detail("History", "HISTORY", false)
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = gap) {
                        val tile = Modifier.weight(1f).aspectRatio(1.45f)
                        PickerLink(
                            label = stringResource(R.string.ytm_playlists),
                            key = "ytm",
                            trigger = { show ->
                                LibraryTile(stringResource(R.string.ytm_playlists), Icons.Outlined.QueueMusic,
                                    art[LibraryBox.YTM_PLAYLISTS], tile, show)
                            },
                        ) { ytmPlaylists(graph) }
                        LibraryTile(stringResource(R.string.playlists), Icons.Outlined.QueueMusic, art[LibraryBox.PLAYLISTS], tile) { open(1) }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = gap) {
                        val tile = Modifier.weight(1f).aspectRatio(1.45f)
                        LibraryTile(stringResource(R.string.artists), Icons.Outlined.Mic, art[LibraryBox.ARTISTS], tile) { open(4) }
                        LibraryTile(stringResource(R.string.albums), Icons.Outlined.Album, art[LibraryBox.ALBUMS], tile) { open(5) }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = gap) {
                        val tile = Modifier.weight(1f).aspectRatio(1.45f)
                        LibraryTile(stringResource(R.string.liked), Icons.Outlined.ThumbUp, art[LibraryBox.LIKED], tile) { open(0) }
                        LibraryTile(stringResource(R.string.on_this_device), Icons.Outlined.Computer, art[LibraryBox.DEVICE], tile) { open(3) }
                    }
                    if (sync.signedIn) {
                        Row(Modifier.fillMaxWidth().clickable { selectedSection = 6 }.padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(Icons.Rounded.Refresh, null, tint = tokens.accent, modifier = Modifier.size(19.dp))
                            Text(stringResource(R.string.synced_library), color = tokens.textPrimary, fontSize = 16.sp, modifier = Modifier.weight(1f))
                            Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textTertiary)
                        }
                    }
                }
                selectedSection == 4 || selectedSection == 5 -> {
                    val artists = selectedSection == 4
                    val favorites = liked
                    val device = localTracks
                    var index by remember(artists) {
                        mutableStateOf<Pair<List<MooziacTrack>, Map<String, List<MooziacTrack>>>?>(null)
                    }
                    LaunchedEffect(favorites, device, artists) {
                        index = withContext(Dispatchers.Default) {
                            val songs = (favorites + device).distinctBy { it.id }
                            songs to libraryGroups(songs, artists)
                        }
                    }
                    val allSongs = index?.first.orEmpty()
                    val groups = index?.second.orEmpty()
                    val names = remember(groups) { groups.keys.toList() }
                    val selectedGroup = groupFilter
                    if (index == null) {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = tokens.accent)
                        }
                    } else if (selectedGroup == null) {
                        val heading = if (artists) "Artists" else "Albums"
                        LazyColumn(contentPadding = PaddingValues(bottom = bottomInsetPadding)) {
                            item { LibraryHeader(heading, artist = artists, tracks = allSongs) }
                            if (groups.isEmpty()) item {
                                Text(if (canRead) "No ${heading.lowercase()} found" else "Allow audio access to include device music",
                                    color = tokens.textSecondary, modifier = Modifier.padding(12.dp))
                                if (!canRead) TextButton(onClick = access) { Text(accessLabel, color = tokens.accent) }
                            }
                            items(names, key = { it }) { name ->
                                val songs = groups.getValue(name)
                                val cover = songs.firstOrNull { it.artworkUrl.isNotBlank() } ?: songs.first()
                                Row(Modifier.fillMaxWidth().clickable { groupFilter = name }.padding(vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    LibraryThumb(ArtworkUrl.highRes(cover.artworkUrl, cover.id.takeUnless { cover.isLocal }, 240), artists)
                                    Column(Modifier.weight(1f)) {
                                        Text(name, color = tokens.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        val count = if (songs.size == 1) "1 song" else "${songs.size} songs"
                                        Text(if (artists || cover.artist.isBlank()) count else "${cover.artist} · $count",
                                            color = tokens.textSecondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textTertiary)
                                }
                                FadedTrackDivider(Modifier.padding(start = 66.dp))
                            }
                        }
                    } else {
                        val shown = groups[selectedGroup].orEmpty()
                        TrackList(
                            title = selectedGroup, artist = artists, tracks = shown,
                            emptyMessage = "No songs yet", bottomPadding = bottomInsetPadding,
                            onOptions = { songMenu = it }, downloadJobs = jobs.value,
                            onDownload = { graph.ytDlp.enqueueTrack(it) },
                        ) { track, queue -> graph.player.playTrack(track, queue) }
                    }
                }
                selectedSection == 0 -> {
                    TrackList(
                        title = "Liked songs", tracks = liked,
                        emptyMessage = "No liked songs yet",
                        bottomPadding = bottomInsetPadding,
                        onOptions = { songMenu = it },
                        downloadJobs = jobs.value,
                        onDownload = { t -> graph.ytDlp.enqueueTrack(t) },
                    ) { t, queue ->
                        graph.prefs.playedCollection("local/$LOCAL_LIKES")
                        graph.player.playTrack(t, queue)
                    }
                }
                selectedSection == 1 && activeId != null && activePlaylistTracks == null -> {
                    LinearProgressIndicator(Modifier.fillMaxWidth(), color = tokens.accent)
                }
                selectedSection == 1 && activePlaylistTracks != null -> {
                    val (pl, tracks) = activePlaylistTracks!!
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        MoreActions(pl.name) { playlistMenu = pl }
                        IconButton(onClick = { export(pl) }) {
                            Icon(Icons.Rounded.FileUpload, "Export playlist", tint = tokens.accent)
                        }
                    }
                    TrackList(
                        title = pl.name, artwork = pl.coverUrl, tracks = tracks,
                        emptyMessage = "Playlist is empty",
                        bottomPadding = bottomInsetPadding,
                        onOptions = { songMenu = it },
                        downloadJobs = jobs.value,
                        onDownload = { t -> graph.ytDlp.enqueueTrack(t) },
                    ) { t, queue ->
                        graph.prefs.playedCollection("local/${pl.id}")
                        graph.player.playTrack(t, queue)
                    }
                }
                selectedSection == 1 -> {
                    if (playlists.isEmpty()) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text(stringResource(R.string.no_playlists_yet), color = tokens.textSecondary, fontSize = 14.sp)
                        }
                    } else {
                        LazyColumn(contentPadding = PaddingValues(bottom = bottomInsetPadding)) {
                            item { LibraryHeader("Playlists", playlists.firstOrNull { it.coverUrl.isNotBlank() }?.coverUrl.orEmpty()) }
                            items(playlists, key = { it.id }) { pl ->
                                Column {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .combinedClickable(onLongClick = { playlistMenu = pl }) {
                                                activeId = pl.id
                                            }
                                            .padding(horizontal = 10.dp, vertical = 12.dp),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        LibraryThumb(pl.coverUrl)
                                        Spacer(Modifier.width(12.dp))
                                        Column(Modifier.weight(1f)) {
                                            Text(pl.name, color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                            val subtitle = if (pl.sourceUrl.startsWith("ytmusic:")) {
                                                "${pl.trackCount} tracks · YouTube Music"
                                            } else "${pl.trackCount} tracks"
                                            Text(subtitle, color = tokens.textSecondary, fontSize = 12.sp)
                                        }
                                        MoreActions(pl.name) { playlistMenu = pl }
                                    }
                                    Box(Modifier.fillMaxWidth().padding(start = 10.dp).height(0.5.dp).background(tokens.divider.copy(alpha = 0.62f)))
                                }
                            }
                        }
                    }
                }
                selectedSection == 7 -> {
                    if (!canRead) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Button(
                                onClick = access,
                                colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                                shape = RoundedCornerShape(18.dp),
                            ) {
                                Text(accessLabel, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    } else if (localTracks.isEmpty()) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text(stringResource(R.string.no_local_audio), color = tokens.textSecondary, fontSize = 14.sp)
                        }
                    } else {
                        val deviceSongs = remember(localTracks, likedIds) { localTracks.map(::marked) }
                        val rootTree = remember(deviceSongs) { app.mooziac.core.library.CueSheetParser.buildFolderTree(deviceSongs) }
                        val currentFolder = remember(rootTree, folderPath) {
                            if (folderPath.isEmpty()) rootTree else {
                                var node = rootTree
                                for (seg in folderPath.split('/').filter { it.isNotEmpty() }) {
                                    node = node.subfolders.firstOrNull { it.name.equals(seg, ignoreCase = true) } ?: break
                                }
                                node
                            }
                        }
                        LazyColumn(contentPadding = PaddingValues(bottom = bottomInsetPadding)) {
                            if (folderPath.isNotEmpty()) {
                                item(key = "folder-path") {
                                    Text(
                                        folderPath.replace("/", " / "),
                                        color = tokens.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                                    )
                                }
                            }
                            items(currentFolder.subfolders, key = { "dir:${it.path}" }) { dir ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { folderPath = dir.path }
                                        .padding(horizontal = 6.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Icon(Icons.Rounded.Folder, null, tint = tokens.accent, modifier = Modifier.size(28.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(dir.name, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        val count = dir.totalTracks
                                        Text(if (count == 1) "1 track" else "$count tracks", color = tokens.textSecondary, fontSize = 12.sp)
                                    }
                                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textTertiary)
                                }
                                FadedTrackDivider(Modifier.padding(start = 46.dp))
                            }
                            items(currentFolder.tracks, key = { "trk:${it.id}" }) { track ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .combinedClickable(
                                            onLongClick = { songMenu = track },
                                            onClick = { graph.player.playTrack(track, currentFolder.tracks) },
                                        )
                                        .padding(horizontal = 6.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Icon(Icons.Rounded.MusicNote, null, tint = tokens.textSecondary, modifier = Modifier.size(22.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(track.title, color = tokens.textPrimary, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        val meta = listOfNotNull(
                                            track.artist.takeIf { it.isNotBlank() },
                                            if (track.durationSec > 0) "%d:%02d".format(track.durationSec / 60, track.durationSec % 60) else null,
                                        ).joinToString(" · ")
                                        if (meta.isNotBlank()) Text(meta, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                FadedTrackDivider(Modifier.padding(start = 40.dp))
                            }
                        }
                    }
                }
                selectedSection == 2 -> {
                    val saved = remember(downloads, likedIds) { downloads?.map { it.copy(track = marked(it.track)) } }
                    OfflineSongs(graph, saved, failed,
                        jobs.value.count { it.state == DownloadState.QUEUED || it.state == DownloadState.RUNNING },
                        canRead, accessLabel, access, { refresh++ }, { sheet = "queue" }, { songMenu = it }, bottomInsetPadding)
                }
                else -> {
                    if (!canRead) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Button(
                                onClick = access,
                                colors = ButtonDefaults.buttonColors(containerColor = tokens.accent, contentColor = tokens.onAccent),
                                shape = RoundedCornerShape(18.dp),
                            ) {
                                Text(accessLabel, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    } else if (localTracks.isEmpty()) {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text(stringResource(R.string.no_local_audio), color = tokens.textSecondary, fontSize = 14.sp)
                        }
                    } else {
                        val deviceSongs = remember(localTracks, likedIds) { localTracks.map(::marked) }
                        TrackList(
                            title = "On this device", tracks = deviceSongs, emptyMessage = "No local songs",
                            bottomPadding = bottomInsetPadding, onOptions = { songMenu = it },
                            downloadJobs = emptyList(), onDownload = {},
                        ) { track, queue -> graph.player.playTrack(track, queue) }
                    }
                }
            }
        }

        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(bottom = bottomInsetPadding + 8.dp))
    }
    if (sheet != null) {
        LaunchedEffect(sheet) { if (sheet == "add") graph.ytDlp.warmUp() }
        ModalBottomSheet(onDismissRequest = { sheet = null }, containerColor = tokens.dialogSurface,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
                DownloadsSection(graph, jobs.value, isUpdatingYtdlp, ytdlpBanner, playerState.currentTrack,
                    bottomPadding = 24.dp, showForm = sheet == "add", showQueue = { sheet = "queue" })
            }
        }
    }
    playlistMenu?.let { PlaylistActions(graph, it, { playlistMenu = null }, ::export) { playlist ->
        graph.spotifyImport.start(playlist.sourceUrl, playlist.id)
        showSpotify = true
    } }
    if (showAddPlaylistMenu) {
        AlertDialog(
            onDismissRequest = { showAddPlaylistMenu = false },
            containerColor = tokens.dialogSurface,
            title = { Text("Add Playlist", color = tokens.textPrimary, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.fieldFill)
                            .clickable { showAddPlaylistMenu = false; showCreateDialog = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.Add, null, tint = tokens.accent, modifier = Modifier.size(22.dp))
                        Column(Modifier.weight(1f)) {
                            Text("New Playlist", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text("Create an empty local playlist", color = tokens.textSecondary, fontSize = 12.5.sp)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.fieldFill)
                            .clickable { showAddPlaylistMenu = false; showSpotify = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.Link, null, tint = tokens.accent, modifier = Modifier.size(22.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Import from Spotify Link", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text("Paste a public Spotify playlist URL", color = tokens.textSecondary, fontSize = 12.5.sp)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.fieldFill)
                            .clickable { showAddPlaylistMenu = false; showSoundCloud = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.Link, null, tint = tokens.accent, modifier = Modifier.size(22.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Import from SoundCloud Link", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text("Paste a public SoundCloud playlist or track URL", color = tokens.textSecondary, fontSize = 12.5.sp)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.fieldFill)
                            .clickable { showAddPlaylistMenu = false; importLauncher.launch(arrayOf("*/*")) }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.FileOpen, null, tint = tokens.accent, modifier = Modifier.size(22.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Import from File(s)", color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text("Select one or more .m3u, .m3u8, .csv, or .json files", color = tokens.textSecondary, fontSize = 12.5.sp)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showAddPlaylistMenu = false }) { Text("Close", color = tokens.textSecondary) }
            },
        )
    }
    if (showSpotify) SpotifyImportDialog(graph.spotifyImport) { showSpotify = false }
    if (showSoundCloud) SoundCloudImportDialog(graph.soundCloudImport) { showSoundCloud = false }
    songMenu?.let { song ->
        SongActions(graph, song, dismiss = { songMenu = null }, trim = { trimTarget = song },
            unlike = {
                graph.player.setLiked(song, false)
                scope.launch {
                    snackbar.currentSnackbarData?.dismiss()
                    if (snackbar.showSnackbar("Removed from liked songs", "Undo", duration = SnackbarDuration.Short) == SnackbarResult.ActionPerformed) {
                        graph.player.setLiked(song, true)
                    }
                }
            },
            remove = activeId?.let { id ->
                {
                    scope.launch {
                        val pos = withContext(Dispatchers.IO) { graph.db.removeFromPlaylist(id, song.id) }
                        if (pos != null) {
                            withContext(Dispatchers.IO) { graph.accountSync.onTrackRemovedFromPlaylist(id, song.id) }
                            snackbar.currentSnackbarData?.dismiss()
                            if (snackbar.showSnackbar("Removed from playlist", "Undo", duration = SnackbarDuration.Short) == SnackbarResult.ActionPerformed) {
                                withContext(Dispatchers.IO) {
                                    graph.db.restoreMembership(id, song.id, pos)
                                    graph.accountSync.onTrackAddedToPlaylist(id, song)
                                }
                            }
                        }
                    }
                    Unit
                }
            })
    }
    if (showCreateDialog) {
        var name by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { showCreateDialog = false },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            textContentColor = tokens.textSecondary,
            title = { Text("New Playlist") },
            text = {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Playlist Name") },
                    colors = fieldColors,
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch(Dispatchers.IO) { graph.db.createPlaylist(name) }
                    showCreateDialog = false
                }) { Text("Create", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { showCreateDialog = false }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }

    trimTarget?.let { target ->
        val maxSec = target.durationSec.takeIf { it > 0 }?.toFloat() ?: 10f
        var range by remember { mutableStateOf(0f..maxSec) }
        AlertDialog(
            onDismissRequest = { trimTarget = null },
            containerColor = tokens.dialogSurface,
            titleContentColor = tokens.textPrimary,
            textContentColor = tokens.textSecondary,
            title = { Text("Trim ${target.title}") },
            text = {
                Column {
                    Text(
                        text = "${range.start.toInt()}s – ${range.endInclusive.toInt()}s",
                        style = MooziacTimecodeStyle,
                        color = tokens.textPrimary,
                    )
                    RangeSlider(
                        value = range,
                        onValueChange = { range = it },
                        valueRange = 0f..maxSec,
                        colors = SliderDefaults.colors(
                            thumbColor = tokens.accent,
                            activeTrackColor = tokens.accent,
                            inactiveTrackColor = tokens.glassBorder,
                        ),
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val uri = target.localUri?.let { Uri.parse(it) }
                    if (uri != null) {
                        val outFile = File(context.cacheDir, "trimmed_${System.currentTimeMillis()}.m4a")
                        fun trim() = graph.trimmer.trim(
                            sourceUri = uri,
                            startMs = (range.start * 1000f).toLong(),
                            endMs = (range.endInclusive * 1000f).toLong(),
                            outputFile = outFile,
                        ) { res ->
                            if (res.isSuccess) graph.ytDlp.saveClip(outFile) { saved ->
                                val msg = if (saved) "Clip saved to Downloads" else "Couldn’t save clip"
                                Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
                            } else {
                                outFile.delete()
                                Toast.makeText(context, "Trim failed", Toast.LENGTH_SHORT).show()
                            }
                        }
                        if (Build.VERSION.SDK_INT < 29) graph.ytDlp.permissionGate?.invoke(::trim)
                        else trim()
                    }
                    trimTarget = null
                }) { Text("Save Clip", color = tokens.accent) }
            },
            dismissButton = {
                TextButton(onClick = { trimTarget = null }) { Text("Cancel", color = tokens.textSecondary) }
            },
        )
    }
}

@Composable
private fun DownloadsSection(
    graph: AppGraph,
    jobs: List<DownloadJob>,
    isUpdating: Boolean,
    bannerMessage: String?,
    currentTrack: MooziacTrack?,
    bottomPadding: Dp,
    showForm: Boolean,
    showQueue: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    var urlInput by remember { mutableStateOf("") }
    var selectedFormat by remember { mutableStateOf(graph.media.options.value.format) }
    var allowPlaylist by remember { mutableStateOf(false) }
    var clearHistory by remember { mutableStateOf(false) }
    if (clearHistory) {
        ConfirmRemoval("Clear download history?", "Remove finished, cancelled and failed jobs? Saved files and active downloads will stay.",
            "Clear", { clearHistory = false }) {
            graph.ytDlp.clearCompleted()
            clearHistory = false
        }
    }

    val doneGreen = if (tokens.isLightSurface) Color(0xFF1F9D38) else Color(0xFF32D74B)
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = tokens.textPrimary,
        unfocusedTextColor = tokens.textPrimary,
        focusedLabelColor = tokens.accent,
        unfocusedLabelColor = tokens.textSecondary,
        cursorColor = tokens.accent,
        focusedBorderColor = tokens.accent,
        unfocusedBorderColor = tokens.fieldBorder,
        focusedContainerColor = tokens.fieldFill,
        unfocusedContainerColor = tokens.fieldFill,
    )

    LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding)) {
        if (showForm) item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = "Downloads",
                            color = tokens.textPrimary,
                            fontFamily = AppDisplayFontFamily,
                            fontWeight = FontWeight.Bold,
                            fontSize = 15.sp,
                        )
                        Text(
                            text = if (selectedFormat.isVideo) "DCIM/Mooziac" else "Music/Mooziac",
                            color = tokens.textTertiary,
                            fontSize = 11.sp,
                        )
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (currentTrack != null && !currentTrack.isLocal) {
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(tokens.accent.copy(alpha = 0.16f))
                                    .clickable {
                                        graph.ytDlp.enqueueTrack(currentTrack, selectedFormat)
                                        showQueue()
                                    }
                                    .padding(horizontal = 10.dp, vertical = 4.dp),
                            ) {
                                Text(
                                    text = "+ Current",
                                    color = tokens.accent,
                                    fontSize = 11.5.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                        Box(
                            modifier = Modifier
                                .size(28.dp)
                                .clip(RoundedCornerShape(999.dp))
                                .background(tokens.fieldFill)
                                .clickable(enabled = !isUpdating) { graph.ytDlp.updateBinary() },
                            contentAlignment = Alignment.Center,
                        ) {
                            if (isUpdating) {
                                CircularProgressIndicator(modifier = Modifier.size(13.dp), strokeWidth = 2.dp, color = tokens.accent)
                            } else {
                                Icon(Icons.Rounded.Refresh, contentDescription = "Update downloader", tint = tokens.textSecondary, modifier = Modifier.size(15.dp))
                            }
                        }
                    }
                }

                bannerMessage?.let {
                    Text(it, color = tokens.accent, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }

                OutlinedTextField(
                    value = urlInput,
                    onValueChange = { urlInput = it },
                    placeholder = { Text("Paste YouTube link or song name", fontSize = 13.sp, color = tokens.textTertiary) },
                    singleLine = true,
                    colors = fieldColors,
                    shape = RoundedCornerShape(14.dp),
                    trailingIcon = {
                        IconButton(
                            onClick = {
                                if (urlInput.isNotBlank()) {
                                    graph.ytDlp.enqueueUrl(urlInput, selectedFormat, allowPlaylist)
                                    urlInput = ""
                                    showQueue()
                                }
                            },
                            enabled = urlInput.isNotBlank(),
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Download,
                                contentDescription = "Download",
                                tint = if (urlInput.isNotBlank()) tokens.accent else tokens.textTertiary,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )

                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    DownloadFormat.entries.forEach { fmt ->
                        val active = selectedFormat == fmt
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (active) tokens.accent.copy(alpha = 0.22f) else tokens.fieldFill)
                                .clickable { selectedFormat = fmt }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = fmt.label,
                                color = if (active) tokens.textPrimary else tokens.textSecondary,
                                fontSize = 11.5.sp,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                            )
                        }
                    }
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (allowPlaylist) tokens.accent.copy(alpha = 0.22f) else tokens.fieldFill)
                            .clickable { allowPlaylist = !allowPlaylist }
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = "Playlist",
                            color = if (allowPlaylist) tokens.textPrimary else tokens.textSecondary,
                            fontSize = 11.5.sp,
                            fontWeight = if (allowPlaylist) FontWeight.Bold else FontWeight.Medium,
                        )
                    }
                }
            }
        }

        if (showForm) {
            item { TextButton(onClick = showQueue) { Text("Queue & History", color = tokens.accent) } }
        } else if (jobs.isEmpty()) {
            item {
                Box(modifier = Modifier.fillMaxWidth().padding(vertical = 28.dp), contentAlignment = Alignment.Center) {
                    Text(
                        text = "No recent download jobs. Saved songs are in Downloads.",
                        color = tokens.textSecondary,
                        fontSize = 13.sp,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        } else {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Queue & History (${jobs.size})",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp,
                    )
                    if (jobs.any { it.state != DownloadState.RUNNING && it.state != DownloadState.QUEUED }) {
                        TextButton(onClick = { clearHistory = true }) {
                            Text("Clear", color = tokens.accent, fontSize = 12.sp)
                        }
                    }
                }
            }
            items(jobs, key = { it.id }) { job ->
                Column(modifier = Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(job.title, color = tokens.textPrimary, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(
                                text = "${job.format.label} • ${job.statusText}",
                                color = when (job.state) {
                                    DownloadState.DONE -> doneGreen
                                    DownloadState.FAILED -> Color(0xFFFF453A)
                                    else -> tokens.textSecondary
                                },
                                fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (job.state == DownloadState.QUEUED || job.state == DownloadState.RUNNING) {
                            IconButton(onClick = { graph.ytDlp.cancel(job.id) }) {
                                Icon(Icons.Rounded.Close, contentDescription = "Cancel", tint = tokens.controlTint)
                            }
                        } else if (job.state == DownloadState.FAILED) {
                            TextButton(onClick = { graph.ytDlp.retry(job) }) { Text("Retry", color = tokens.accent) }
                        } else if (job.state == DownloadState.DONE) {
                            Icon(Icons.Rounded.DownloadDone, contentDescription = "Saved", tint = doneGreen)
                        }
                    }
                    if (job.state == DownloadState.QUEUED || job.state == DownloadState.RUNNING) {
                        val percent = job.transferPercent
                        if (percent == null) LinearProgressIndicator(
                            color = tokens.accent,
                            trackColor = tokens.glassStrongFill,
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(4.dp)),
                        ) else LinearProgressIndicator(
                            progress = { percent / 100f },
                            color = tokens.accent,
                            trackColor = tokens.glassStrongFill,
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(4.dp)),
                        )
                    }
                }
                Box(Modifier.fillMaxWidth().height(0.5.dp).background(tokens.divider.copy(alpha = 0.62f)))
            }
        }
    }
}

@Composable
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private fun TrackList(
    title: String, artist: Boolean = false, artwork: String = "",
    tracks: List<MooziacTrack>,
    emptyMessage: String,
    bottomPadding: Dp,
    onOptions: (MooziacTrack) -> Unit,
    downloadJobs: List<DownloadJob>,
    onDownload: (MooziacTrack) -> Unit,
    onClick: (MooziacTrack, List<MooziacTrack>) -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val doneGreen = if (tokens.isLightSurface) Color(0xFF1F9D38) else Color(0xFF32D74B)
    if (tracks.isEmpty()) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text(emptyMessage, color = tokens.textSecondary, fontSize = 14.sp)
        }
        return
    }
    val haptics = rememberMooziacHaptics()
    val jobsByTrack = remember(downloadJobs) { downloadJobs.asReversed().associateBy { it.trackId } }
    LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding)) {
        item { LibraryHeader(title, artwork, artist, tracks, onClick) }
        items(tracks, key = { it.id }) { track ->
            Column {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .combinedClickable(onLongClick = { haptics.longPress(); onOptions(track) }) { haptics.click(); onClick(track, tracks) }
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)).background(tokens.glassStrongFill),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (track.artworkUrl.isNotBlank() || !track.isLocal) {
                            AsyncImage(
                                model = ArtworkUrl.highRes(track.artworkUrl, track.id, 300),
                                contentDescription = track.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = tokens.textTertiary)
                        }
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(track.title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(track.artist, color = tokens.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    MoreActions(track.title) { onOptions(track) }
                    if (!track.isLocal) {
                        val dl = jobsByTrack[track.id]
                        IconButton(onClick = { onDownload(track) }) {
                            when (dl?.state) {
                                DownloadState.QUEUED, DownloadState.RUNNING -> {
                                    DownloadIndicator(dl.transferPercent)
                                }
                                DownloadState.DONE -> {
                                    Icon(Icons.Rounded.DownloadDone, contentDescription = "Saved", tint = doneGreen)
                                }
                                else -> {
                                    Icon(Icons.Rounded.Download, contentDescription = "Download", tint = tokens.controlTint)
                                }
                            }
                        }
                    }
                }
                FadedTrackDivider(Modifier.padding(start = 70.dp))
            }
        }
    }
}

@Composable
internal fun FadedTrackDivider(modifier: Modifier = Modifier) {
    val line = LocalMooziacTokens.current.divider.copy(alpha = 0.52f)
    Box(
        modifier
            .fillMaxWidth()
            .height(0.5.dp)
            .background(
                Brush.horizontalGradient(
                    0f to Color.Transparent,
                    0.12f to line,
                    0.88f to line,
                    1f to Color.Transparent,
                ),
            ),
    )
}


@Composable
private fun AccountLibrary(
    graph: AppGraph,
    bottom: Dp,
    tabSelected: Boolean,
    onWatch: (MooziacTrack, List<MooziacTrack>) -> Unit,
) {
    val sync by graph.accountSync.state.collectAsState()
    val tokens = LocalMooziacTokens.current
    var group by rememberSaveable { mutableStateOf<SyncGroup?>(null) }
    var channel by remember { mutableStateOf<String?>(null) }
    val selected = group
    BackHandler(enabled = tabSelected && selected != null && channel == null) { group = null }
    channel?.let { id ->
        app.mooziac.ui.youtube.YouTubeChannelSheet(
            graph = graph,
            channelId = id, onDismiss = { channel = null },
            onSelectVideo = { video, queue ->
                channel = null
                onWatch(video.toMooziacTrack(), queue.map { it.toMooziacTrack() })
            },
        )
    }
    var rows by remember(selected) { mutableStateOf<List<MooziacTrack>?>(null) }
    LaunchedEffect(selected, sync.revision, sync.groups) {
        if (selected != null) rows = withContext(Dispatchers.IO) { graph.accountSync.read(selected) }
    }
    androidx.compose.runtime.key(selected) {
        LazyColumn(contentPadding = PaddingValues(bottom = bottom)) {
            item {
                Text(selected?.let { "‹ " + it.label } ?: "Synced library", color = tokens.textPrimary,
                    fontSize = 21.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.fillMaxWidth().clickable(enabled = selected != null) { group = null }.padding(vertical = 12.dp))
                if (selected == null) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(sync.message.ifBlank { "YouTube account" }, color = tokens.textSecondary,
                        fontSize = 13.sp, modifier = Modifier.weight(1f))
                    TextButton(enabled = !sync.running && sync.groups.isNotEmpty(), onClick = graph.accountSync::syncNow) {
                        Text(stringResource(R.string.sync_now), color = tokens.accent)
                    }
                }
            }
            if (selected == null) {
                items(sync.groups.toList()) { category ->
                    Row(Modifier.fillMaxWidth().clickable { group = category }.padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(category.label, color = tokens.textPrimary, modifier = Modifier.weight(1f))
                        Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textTertiary)
                    }
                }
                if (sync.groups.isEmpty()) item { Text(stringResource(R.string.choose_categories_settings), color = tokens.textSecondary) }
            } else {
                val list = rows.orEmpty()
                if (list.isNotEmpty()) item {
                    LibraryHeader(selected.label, list.firstOrNull { it.artworkUrl.isNotBlank() }?.artworkUrl.orEmpty(),
                        artist = selected == SyncGroup.ARTISTS || selected == SyncGroup.CHANNELS)
                }
                if (list.isEmpty()) item {
                    Text(if (rows == null || sync.running) stringResource(R.string.loading) else stringResource(R.string.no_synced_items), color = tokens.textSecondary)
                }
                items(list) { row ->
                    Row(Modifier.fillMaxWidth().clickable {
                        when (selected) {
                            SyncGroup.PLAYLISTS -> openDetail = Detail(row.title, row.id, false, artworkUrl = row.artworkUrl)
                            SyncGroup.ARTISTS -> openDetail = Detail(row.title, row.id, false, isArtist = true, artworkUrl = row.artworkUrl)
                            SyncGroup.ALBUMS -> openDetail = Detail(row.title, row.id, true, artworkUrl = row.artworkUrl)
                            SyncGroup.CHANNELS -> channel = row.id
                            else -> if (selected.video) onWatch(row, list) else {
                                if (selected == SyncGroup.LIKES) graph.prefs.playedCollection("yt/LM")
                                graph.player.playTrack(row, list)
                            }
                        }
                    }.padding(vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        val vid = row.id.takeIf {
                            selected != SyncGroup.CHANNELS && selected != SyncGroup.PLAYLISTS &&
                                selected != SyncGroup.ALBUMS && selected != SyncGroup.ARTISTS
                        }
                        AsyncImage(model = ArtworkUrl.highRes(row.artworkUrl, vid, sizePx = 300), contentDescription = null,
                            contentScale = ContentScale.Crop, modifier = Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)))
                        Column(Modifier.weight(1f)) {
                            Text(row.title, color = tokens.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (row.artist.isNotBlank()) Text(row.artist, color = tokens.textSecondary, fontSize = 13.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
}


@Composable
internal fun DownloadIndicator(percent: Int?) {
    val color = LocalMooziacTokens.current.accent
    if (percent == null) CircularProgressIndicator(Modifier.size(20.dp), color, 2.dp)
    else CircularProgressIndicator(progress = { percent / 100f }, modifier = Modifier.size(20.dp), color = color, strokeWidth = 2.dp)
}

internal fun libraryGroups(songs: List<MooziacTrack>, artists: Boolean): Map<String, List<MooziacTrack>> =
    songs.groupBy { (if (artists) it.artist else it.album).trim() }
        .filterKeys { it.isNotEmpty() && !it.equals("<unknown>", true) }
        .toSortedMap(compareBy<String> { it.lowercase() }.thenBy { it })

@Composable
private fun LibraryThumb(url: String, artist: Boolean = false) {
    val tokens = LocalMooziacTokens.current
    Box(Modifier.size(54.dp).clip(if (artist) androidx.compose.foundation.shape.CircleShape else RoundedCornerShape(10.dp))
        .background(tokens.glassStrongFill), contentAlignment = Alignment.Center) {
        Icon(if (artist) Icons.Outlined.Mic else Icons.Outlined.Album, null, tint = tokens.textTertiary)
        if (url.isNotBlank()) AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}
