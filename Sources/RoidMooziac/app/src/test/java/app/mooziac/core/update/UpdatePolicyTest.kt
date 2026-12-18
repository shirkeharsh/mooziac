package app.mooziac.core.update

import org.junit.Assert.*
import org.junit.Test

class UpdatePolicyTest {
    private val installed = ApkIdentity(PRODUCTION_ID, 9, setOf("current"))
    private val next = installed.copy(versionCode = 10)

    @Test fun updateCompletionAlertsOnlyWhenThePromptIsOutOfView() {
        val download = UpdateState.Downloading(UpdateRelease(10, "beta-0.0.10"), null, showDialog = true)
        assertFalse(download.shouldNotifyOnCompletion(promptHostResumed = true))
        assertTrue(download.shouldNotifyOnCompletion(promptHostResumed = false))
        val hidden = download.copy(progress = 1f, showDialog = false)
        assertTrue(hidden.shouldNotifyOnCompletion(promptHostResumed = true))
        assertTrue(hidden.shouldNotifyOnCompletion(promptHostResumed = false))
        assertFalse(hidden.copy(showDialog = true).shouldNotifyOnCompletion(promptHostResumed = true))
    }

    @Test fun onlyProductionCanUseTheFeed() {
        assertTrue(acceptsProductionUpdates(PRODUCTION_ID, false))
        assertFalse(acceptsProductionUpdates("$PRODUCTION_ID.debug", true))
        assertFalse(acceptsProductionUpdates("$PRODUCTION_ID.debug", false))
        assertFalse(acceptsProductionUpdates(PRODUCTION_ID, true))
    }

    @Test fun validNextReleaseIsAccepted() {
        checkUpdateIdentity(installed, next, 10)
        checkUpdateIdentity(installed, next, 0)
    }

    @Test fun differentPackagesAreRejectedEvenWhenSigningKeysMatch() {
        assertThrows(IllegalArgumentException::class.java) {
            checkUpdateIdentity(installed, next.copy(packageName = "$PRODUCTION_ID.debug"), 10)
        }
    }

    @Test fun changedMissingAndExtraSignersAreRejected() {
        for (signers in listOf(emptySet(), setOf("new"), setOf("current", "extra"))) {
            assertThrows(IllegalArgumentException::class.java) {
                checkUpdateIdentity(installed, next.copy(signers = signers), 10)
            }
        }
    }

    @Test fun staleDowngradedAndMislabeledDownloadsAreRejected() {
        for (code in listOf(8L, 9L, 11L)) {
            assertThrows(IllegalArgumentException::class.java) {
                checkUpdateIdentity(installed, next.copy(versionCode = code), 10)
            }
        }
        assertThrows(IllegalArgumentException::class.java) { checkUpdateIdentity(installed, installed, 0) }
    }

    @Test fun apkSelectionUsesSupportedArchitecturesOnly() {
        val links = mapOf("arm64-v8a" to "64", "armeabi-v7a" to "32")
        assertEquals("64", compatibleApkUrl(listOf("arm64-v8a", "armeabi-v7a"), links, "all"))
        assertEquals("32", compatibleApkUrl(listOf("armeabi-v7a"), links, "all"))
        assertEquals("all", compatibleApkUrl(listOf("x86"), links, "all"))
        assertEquals("", compatibleApkUrl(listOf("x86"), links, ""))
    }
}
