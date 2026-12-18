package app.mooziac.ui.screens

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import app.mooziac.AppGraph
import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.sync.SyncGroup
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// SQLite allocates positive playlist IDs. Reserve zero for the Library's Liked tab.
internal const val LOCAL_LIKES = 0L

internal data class ExploreCollection(
    val key: String,
    val title: String,
    val subtitle: String,
    val covers: List<String>,
    val liked: Boolean = false,
)

internal fun chooseCollection(last: String?, available: List<ExploreCollection>): ExploreCollection? =
    available.firstOrNull { it.key == last } ?: available.firstOrNull()

private fun List<MooziacTrack>.covers() = take(4).map {
    it.artworkUrl.ifBlank { ArtworkUrl.highRes(null, it.id) }
}.filter { it.isNotBlank() }.distinct()

@Composable
internal fun exploreCollection(graph: AppGraph, active: Boolean): ExploreCollection? {
    val last by graph.prefs.lastCollection.collectAsState()
    val revision by graph.db.libraryRevision.collectAsState()
    val sync by graph.accountSync.state.collectAsState()
    var card by remember(sync.signedIn, sync.groups) { mutableStateOf<ExploreCollection?>(null) }
    LaunchedEffect(active, last, revision, sync.revision, sync.signedIn, sync.groups) {
        if (!active) return@LaunchedEffect
        card = withContext(Dispatchers.IO) {
            val playlists = graph.db.fetchPlaylists().filter { it.trackCount > 0 }
            val choices = buildList {
                for (list in playlists) {
                    add(ExploreCollection("local/${list.id}", list.name, "My playlist",
                        listOf(list.coverUrl).filter { it.isNotBlank() }))
                }
                val liked = graph.db.fetchLikedTracks(limit = 4)
                if (liked.isNotEmpty()) {
                    add(ExploreCollection("local/$LOCAL_LIKES", "Liked Songs", "Your library", liked.covers(), true))
                }
                val remote = graph.accountSync.read(SyncGroup.LIKES)
                if (remote.isNotEmpty()) {
                    add(ExploreCollection("yt/LM", "Liked Songs", "YouTube Music", remote.covers(), true))
                }
                for (list in graph.accountSync.read(SyncGroup.PLAYLISTS)) {
                    if (list.id == "LM") continue
                    add(ExploreCollection("yt/${list.id}", list.title, "YouTube Music",
                        listOf(list.artworkUrl).filter { it.isNotBlank() }))
                }
            }
            val pick = chooseCollection(last, choices) ?: return@withContext null
            if (!pick.liked && pick.covers.isEmpty() && pick.key.startsWith("local/")) {
                val id = pick.key.substringAfter('/').toLong()
                pick.copy(covers = graph.db.fetchPlaylistTracks(id, limit = 4).covers())
            } else pick
        }
    }
    return card
}
