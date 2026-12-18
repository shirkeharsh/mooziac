package app.mooziac.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import app.mooziac.AppGraph
import app.mooziac.core.data.MooziacPlaylist
import app.mooziac.core.data.MooziacTrack
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.withContext

internal data class LibraryMatches(
    val songs: List<MooziacTrack> = emptyList(),
    val lists: List<MooziacPlaylist> = emptyList(),
)

// Reuse the device scan as the query changes. Only search files the app already has access to.
@Composable
internal fun libraryMatches(graph: AppGraph, query: String, active: Boolean): LibraryMatches {
    val context = LocalContext.current
    val revision by graph.db.libraryRevision.collectAsState()
    var saved by remember { mutableStateOf(LibraryMatches()) }
    var device by remember { mutableStateOf<List<MooziacTrack>>(emptyList()) }
    val search = active && query.isNotBlank()
    LaunchedEffect(search, revision) {
        if (search) saved = withContext(Dispatchers.IO) {
            LibraryMatches(graph.db.searchableTracks(), graph.db.fetchPlaylists())
        }
    }
    LaunchedEffect(search) {
        if (!search) return@LaunchedEffect
        val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
            else Manifest.permission.READ_EXTERNAL_STORAGE
        val allowed = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        graph.localLibrary.changes.collectLatest {
            device = try {
                when {
                    allowed -> graph.localLibrary.scanDeviceAudio()
                    Build.VERSION.SDK_INT >= 29 -> graph.localLibrary.downloads().map { it.track }
                    else -> emptyList()
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) { emptyList() }
        }
    }
    val result = remember(query) { mutableStateOf(LibraryMatches()) }
    LaunchedEffect(search, query, saved, device) {
        if (!search) return@LaunchedEffect
        result.value = withContext(Dispatchers.Default) {
            val words = query.split(Regex("\\s+"))
            fun matches(text: String) = words.all { text.contains(it, ignoreCase = true) }
            fun rank(title: String) = when {
                title.equals(query, true) -> 0
                title.startsWith(query, true) -> 1
                title.contains(query, true) -> 2
                else -> 3
            }
            val songs = (saved.songs + device).filter { matches("${it.title} ${it.artist} ${it.album}") }
                .distinctBy { it.id }.sortedBy { rank(it.title) }
            LibraryMatches(songs, saved.lists.filter { matches(it.name) }.sortedBy { rank(it.name) })
        }
    }
    return result.value
}
