package app.mooziac

import android.app.Application
import android.content.Context
import app.mooziac.core.data.ArtworkUrl
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import okio.Path.Companion.toOkioPath
import timber.log.Timber
import java.io.File

class MooziacApp : Application(), SingletonImageLoader.Factory {
    lateinit var graph: AppGraph
        private set

    override fun onCreate() {
        super.onCreate()
        if (BuildConfig.DEBUG) {
            Timber.plant(Timber.DebugTree())
        }
        graph = AppGraph(this)
        sendVersionCheckPing()
        app.mooziac.core.touch.MooziTouch.restore(this)
    }

    private fun sendVersionCheckPing() {
        runCatching {
            val req = okhttp3.Request.Builder()
                .url("https://mooziac.pages.dev/api/version-check")
                .header("User-Agent", "Mooziac-Android/${BuildConfig.VERSION_NAME}")
                .header("Cache-Control", "no-cache")
                .build()
            graph.httpClient.newCall(req).enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) = Unit
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    response.close()
                }
            })
        }
    }

    override fun newImageLoader(context: Context): ImageLoader {
        val imageHttp = graph.httpClient.newBuilder()
            .addInterceptor { chain ->
                // Respect the requested thumbnail/cover size and Coil's matching cache key.
                var req = chain.request()
                var res = chain.proceed(req)
                while (!res.isSuccessful && res.code == 404) {
                    val nextUrl = ArtworkUrl.ytImgFallback(req.url.toString()) ?: break
                    res.close()
                    req = req.newBuilder().url(nextUrl).build()
                    res = chain.proceed(req)
                }
                res
            }
            .build()

        return ImageLoader.Builder(context)
            .components {
                add(OkHttpNetworkFetcherFactory(callFactory = { imageHttp }))
            }
            .memoryCache {
                MemoryCache.Builder()
                    .maxSizePercent(context, 0.25)
                    .build()
            }
            .diskCache {
                DiskCache.Builder()
                    .directory(File(context.cacheDir, "image_cache").toOkioPath())
                    .maxSizeBytes(128L * 1024L * 1024L)
                    .build()
            }
            .crossfade(true)
            .build()
    }
}
