package app.mooziac.core.download

import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File

data class DownloadUsage(val files: Int, val bytes: Long)

/** Only count completed exports in our two folders, including downloads from earlier runs. */
fun downloadUsage(context: Context): DownloadUsage? = runCatching {
    var count = 0
    var bytes = 0L
    for (root in listOf(Environment.DIRECTORY_MUSIC, Environment.DIRECTORY_DCIM)) {
        if (Build.VERSION.SDK_INT < 29) {
            val dir = File(Environment.getExternalStoragePublicDirectory(root), "Mooziac")
            if (!dir.exists()) continue
            for (file in dir.listFiles() ?: return null) {
                if (file.isFile) {
                    count++
                    bytes += file.length()
                }
            }
        } else {
            val uri = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            context.contentResolver.query(
                uri, arrayOf(MediaStore.MediaColumns.SIZE),
                "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 0",
                arrayOf("$root/Mooziac/"), null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    count++
                    bytes += cursor.getLong(0)
                }
            } ?: return null
        }
    }
    DownloadUsage(count, bytes)
}.getOrNull()
