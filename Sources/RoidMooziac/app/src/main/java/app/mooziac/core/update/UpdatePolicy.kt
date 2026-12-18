package app.mooziac.core.update

internal const val PRODUCTION_ID = "app.mooziac.android"

internal fun UpdateState.Downloading.shouldNotifyOnCompletion(promptHostResumed: Boolean) =
    !showDialog || !promptHostResumed

internal fun acceptsProductionUpdates(packageName: String, debug: Boolean) =
    !debug && packageName == PRODUCTION_ID

internal fun compatibleApkUrl(abis: List<String>, apks: Map<String, String>, fallback: String): String =
    (abis + "universal").firstNotNullOfOrNull { abi -> apks[abi]?.takeIf(String::isNotBlank) } ?: fallback

internal data class ApkIdentity(
    val packageName: String,
    val versionCode: Long,
    val signers: Set<String>,
)

/** Compare the APK with both the installed app and the release the user selected. */
internal fun checkUpdateIdentity(installed: ApkIdentity, candidate: ApkIdentity, advertisedCode: Int) {
    require(installed.packageName == PRODUCTION_ID && candidate.packageName == installed.packageName) {
        "This APK belongs to a different app."
    }
    require(installed.signers.isNotEmpty() && candidate.signers == installed.signers) {
        "The update was signed with a different key. Your installation was kept."
    }
    require(candidate.versionCode > installed.versionCode) {
        "This APK is already installed or older."
    }
    // GitHub releases may have only a tag. The actual APK must still increase the installed code.
    require(advertisedCode == 0 || candidate.versionCode == advertisedCode.toLong()) {
        "The downloaded version does not match the announced update."
    }
}
