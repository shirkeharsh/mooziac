package app.mooziac.core.soundcloud

import app.mooziac.core.data.MooziacDatabase
import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.core.spotify.SpotifyMatcher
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

sealed interface SoundCloudImportState {
    data object Idle : SoundCloudImportState
    data class Running(val name: String, val done: Int, val total: Int) : SoundCloudImportState
    data class Done(
        val name: String,
        val added: Int,
        val total: Int,
        val missed: List<String>,
        val truncated: Boolean,
    ) : SoundCloudImportState
    data class Failed(val message: String) : SoundCloudImportState
}

/** Imports public SoundCloud playlists/tracks by matching metadata onto YouTube Music. */
class SoundCloudImportEngine(http: OkHttpClient, private val db: MooziacDatabase) {
    private val source = SoundCloudPlaylistSource(http)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null

    private val mutable = MutableStateFlow<SoundCloudImportState>(SoundCloudImportState.Idle)
    val state = mutable.asStateFlow()

    fun start(link: String, playlistId: Long? = null) {
        if (job?.isActive == true) return
        mutable.value = SoundCloudImportState.Running("", 0, 0)
        job = scope.launch {
            try {
                mutable.value = run(link, playlistId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                mutable.value = SoundCloudImportState.Failed(e.message ?: "Import failed. Try again.")
            }
        }
    }

    fun cancel() {
        job?.cancel()
        mutable.value = SoundCloudImportState.Idle
    }

    fun dismiss() {
        if (job?.isActive != true) mutable.value = SoundCloudImportState.Idle
    }

    private suspend fun run(link: String, playlistId: Long?): SoundCloudImportState = coroutineScope {
        val playlist = source.fetch(link)
        ensureActive()
        val total = playlist.tracks.size
        mutable.value = SoundCloudImportState.Running(playlist.name, 0, total)

        val gate = Semaphore(4)
        val finished = java.util.concurrent.atomic.AtomicInteger()
        val results = playlist.tracks.map { track ->
            async {
                gate.withPermit {
                    val result = runCatching { match(track) }
                    result.exceptionOrNull()?.let { if (it is CancellationException) throw it }
                    val done = finished.incrementAndGet()
                    mutable.update {
                        if (it is SoundCloudImportState.Running) it.copy(done = maxOf(it.done, done)) else it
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
        check(playlistId == null || (errors == 0 && !playlist.truncated)) {
            "Couldn't load the whole playlist, so your copy was left unchanged."
        }
        ensureActive()
        db.saveImportedPlaylist(playlist.name, playlist.coverUrl.orEmpty(), playlist.url, songs, playlistId)

        val missed = playlist.tracks.zip(results)
            .filter { (_, result) -> result.getOrNull() == null }
            .map { (track, _) ->
                if (track.artist.isNotBlank()) "${track.title} — ${track.artist}" else track.title
            }
        SoundCloudImportState.Done(playlist.name, songs.size, total, missed, playlist.truncated)
    }

    private suspend fun match(track: SoundCloudTrack): MooziacTrack? {
        val query = "${track.title} ${track.artist}".trim()
        var response = YouTube.search(query, YouTube.SearchFilter.FILTER_SONG)
        if (response.isFailure) {
            delay(1500)
            response = YouTube.search(query, YouTube.SearchFilter.FILTER_SONG)
        }
        val artists = if (track.artist.isNotBlank()) listOf(track.artist) else emptyList()
        val songs = response.getOrThrow().items.filterIsInstance<SongItem>()
        if (songs.isEmpty()) return null
        val scored = songs.take(8)
            .mapNotNull { song ->
                val candidate = SpotifyMatcher.Candidate(
                    song.title,
                    song.artists.joinToString(", ") { it.name },
                    song.duration ?: 0,
                )
                SpotifyMatcher.score(track.title, artists, track.durationSec, candidate)?.let { song to it }
            }
            .maxByOrNull { it.second }
            ?.first
        return (scored ?: songs.firstOrNull())?.toMooziacTrack()
    }
}
