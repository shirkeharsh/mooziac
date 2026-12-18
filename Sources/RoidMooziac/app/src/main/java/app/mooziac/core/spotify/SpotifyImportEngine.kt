package app.mooziac.core.spotify

import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.YouTube
import app.mooziac.innertube.models.SongItem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import okhttp3.OkHttpClient

sealed interface SpotifyImportState {
    data object Idle : SpotifyImportState
    data class Running(val name: String, val done: Int, val total: Int) : SpotifyImportState
    data class Done(
        val name: String,
        val added: Int,
        val total: Int,
        val missed: List<String>,
        val truncated: Boolean,
    ) : SpotifyImportState
    data class Failed(val message: String) : SpotifyImportState
}

/** Runs in its own scope so an import carries on while the user moves around the app. */
class SpotifyImportEngine(http: OkHttpClient, private val db: MooziacDatabase) {
    private val source = SpotifyPlaylistSource(http)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null

    private val mutable = MutableStateFlow<SpotifyImportState>(SpotifyImportState.Idle)
    val state = mutable.asStateFlow()

    /** Pass [playlistId] to refresh an existing playlist. Ignored while another import runs. */
    fun start(link: String, playlistId: Long? = null) {
        if (job?.isActive == true) return
        mutable.value = SpotifyImportState.Running("", 0, 0)
        job = scope.launch {
            try {
                mutable.value = run(link, playlistId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                mutable.value = SpotifyImportState.Failed(e.message ?: "Import failed. Try again.")
            }
        }
    }

    fun cancel() {
        job?.cancel()
        mutable.value = SpotifyImportState.Idle
    }

    fun dismiss() {
        if (job?.isActive != true) mutable.value = SpotifyImportState.Idle
    }

    private suspend fun run(link: String, playlistId: Long?): SpotifyImportState = coroutineScope {
        val playlist = source.fetch(link)
        ensureActive()
        val total = playlist.tracks.size
        mutable.value = SpotifyImportState.Running(playlist.name, 0, total)

        val gate = Semaphore(4)
        val finished = java.util.concurrent.atomic.AtomicInteger()
        // awaitAll keeps Spotify's order, whatever order the searches finish in.
        val results = playlist.tracks.map { track ->
            async {
                gate.withPermit {
                    val result = runCatching { match(track) }
                    result.exceptionOrNull()?.let { if (it is CancellationException) throw it }
                    val done = finished.incrementAndGet()
                    mutable.update {
                        if (it is SpotifyImportState.Running) it.copy(done = maxOf(it.done, done)) else it
                    }
                    result
                }
            }
        }.awaitAll()

        val errors = results.count { it.isFailure }
        val songs = results.mapNotNull { it.getOrNull() }.distinctBy { it.id }
        check(songs.isNotEmpty()) {
            if (errors > 0) "YouTube Music search failed. Check your connection." else "None of these songs were found."
        }
        // A refresh replaces the list, so never do it with a partial result.
        check(playlistId == null || (errors == 0 && !playlist.truncated)) {
            "Couldn't load the whole playlist, so your copy was left unchanged."
        }
        ensureActive()
        db.saveImportedPlaylist(playlist.name, playlist.coverUrl, playlist.url, songs, playlistId)

        val missed = playlist.tracks.zip(results)
            .filter { (_, result) -> result.getOrNull() == null }
            .map { (track, _) -> "${track.title} — ${track.artists.joinToString(", ")}" }
        SpotifyImportState.Done(playlist.name, songs.size, total, missed, playlist.truncated)
    }

    /** Null means no convincing match; a thrown error means the search itself failed. */
    private suspend fun match(track: SpotifyTrack): MooziacTrack? {
        val query = "${track.title} ${track.artists.firstOrNull().orEmpty()}".trim()
        var response = YouTube.search(query, YouTube.SearchFilter.FILTER_SONG)
        if (response.isFailure) {
            delay(1500)
            response = YouTube.search(query, YouTube.SearchFilter.FILTER_SONG)
        }
        return response.getOrThrow().items.filterIsInstance<SongItem>().take(8)
            .mapNotNull { song ->
                val candidate = SpotifyMatcher.Candidate(
                    song.title, song.artists.joinToString(", ") { it.name }, song.duration ?: 0,
                )
                SpotifyMatcher.score(track.title, track.artists, track.durationSec, candidate)?.let { song to it }
            }
            .maxByOrNull { it.second }
            ?.first?.toMooziacTrack()
    }
}
