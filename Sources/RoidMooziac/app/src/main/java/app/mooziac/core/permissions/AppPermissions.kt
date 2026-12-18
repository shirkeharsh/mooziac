package app.mooziac.core.permissions

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build

object AppPermissions {

    /** Asked once when the app is opened. */
    fun missingOnLaunch(context: Context): Array<String> =
        buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filterNot { isGranted(context, it) }.toTypedArray()

    /** Asked again when Download is tapped, if still missing. */
    fun missingForDownload(context: Context): Array<String> =
        forDownload().filterNot { isGranted(context, it) }.toTypedArray()

    /** Android 10+ saves through MediaStore without a storage permission. */
    fun canSaveFiles(context: Context): Boolean =
        Build.VERSION.SDK_INT >= 29 || isGranted(context, Manifest.permission.WRITE_EXTERNAL_STORAGE)

    private fun forDownload(): List<String> = buildList {
        if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        if (Build.VERSION.SDK_INT < 29) add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
    }

    private fun isGranted(context: Context, permission: String): Boolean =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
}
