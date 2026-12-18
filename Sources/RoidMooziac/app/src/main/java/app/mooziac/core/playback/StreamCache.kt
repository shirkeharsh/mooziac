package app.mooziac.core.playback

import android.content.Context
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheEvictor
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.SimpleCache
import app.mooziac.core.data.MediaPreferences
import java.io.File
import java.util.TreeSet

/** One process-wide cache. Both playback and settings use the same Media3 index. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class StreamCache(context: Context, private val preferences: MediaPreferences) {
    private val evictor = AdjustableLru()
    internal val cache = SimpleCache(
        File(context.cacheDir, "media_cache"), evictor, StandaloneDatabaseProvider(context.applicationContext)
    )

    fun size() = cache.cacheSpace

    fun clear() {
        cache.keys.forEach { cache.removeResource(it) }
    }

    fun setLimit(mib: Int) {
        preferences.update { copy(cacheMiB = mib) }
        synchronized(cache) { evictor.trim(cache) }
    }

    // SimpleCache serializes callbacks on its own monitor, including notifications during removal.
    private inner class AdjustableLru : CacheEvictor {
        private val spans = TreeSet(compareBy<CacheSpan> { it.lastTouchTimestamp }
            .thenBy { it.key }.thenBy { it.position })

        override fun requiresCacheSpanTouches() = true
        override fun onCacheInitialized() = Unit
        override fun onStartFile(cache: Cache, key: String, position: Long, length: Long) {
            trim(cache, length.coerceAtLeast(0))
        }
        override fun onSpanAdded(cache: Cache, span: CacheSpan) {
            spans.add(span)
            trim(cache)
        }
        override fun onSpanRemoved(cache: Cache, span: CacheSpan) {
            spans.remove(span)
        }
        override fun onSpanTouched(cache: Cache, oldSpan: CacheSpan, newSpan: CacheSpan) {
            spans.remove(oldSpan)
            spans.add(newSpan)
        }
        fun trim(cache: Cache, incoming: Long = 0) {
            val limit = preferences.options.value.cacheMiB * 1024L * 1024L
            while (cache.cacheSpace + incoming > limit && spans.isNotEmpty()) {
                cache.removeSpan(spans.pollFirst() ?: break)
            }
        }
    }
}
