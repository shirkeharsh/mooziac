package app.mooziac.core.update

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.io.File
import java.util.zip.ZipFile

@Suppress("DEPRECATION")
private fun PackageInfo.identity(): ApkIdentity {
    val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
    val certificates = if (modern) signingInfo?.apkContentsSigners else signatures
    return ApkIdentity(
        packageName,
        if (modern) longVersionCode else versionCode.toLong(),
        certificates.orEmpty().map { it.toCharsString() }.toSet(),
    )
}

/** Archive parsing and native library inspection run on Dispatchers.IO. */
@Suppress("DEPRECATION")
internal fun verifyUpdateApk(context: Context, file: File, release: UpdateRelease) {
    val pm = context.packageManager
    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else PackageManager.GET_SIGNATURES
    val installed = pm.getPackageInfo(context.packageName, flags)
    val candidate = requireNotNull(pm.getPackageArchiveInfo(file.absolutePath, flags)) {
        "The downloaded APK is unreadable. Please download it again."
    }
    checkUpdateIdentity(installed.identity(), candidate.identity(), release.versionCode)
    if (release.versionCode == 0) {
        require(candidate.versionName?.removePrefix("v") == release.versionName.removePrefix("v")) {
            "The downloaded version does not match the release tag."
        }
    }
    require((candidate.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE) <= Build.VERSION.SDK_INT) {
        "This update requires a newer Android version."
    }
    ZipFile(file).use { zip ->
        val abis = zip.entries().asSequence().map { it.name }
            .filter { it.startsWith("lib/") && it.endsWith(".so") }
            .map { it.substringAfter('/').substringBefore('/') }.toSet()
        require(Build.SUPPORTED_ABIS.any { it in abis }) { "This APK does not support your device." }
    }
}
