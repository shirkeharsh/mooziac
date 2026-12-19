package app.mooziac.ui.player

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.download.DownloadJob
import app.mooziac.core.download.DownloadState
import app.mooziac.core.playback.MooziacRepeatMode
import app.mooziac.core.playback.PlayerUiState
import app.mooziac.core.playback.canSkipNext
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.screens.DownloadIndicator
import app.mooziac.ui.theme.LocalMooziacTokens

internal enum class DownloadAction(val label: String, val enabled: Boolean = false) {
    DOWNLOAD("Download", true), QUEUED("Queued"), RUNNING("Saving"), SAVED("Saved"), LOCAL("On device"),
    RETRY("Retry", true),
}

internal fun downloadAction(local: Boolean, state: DownloadState?): DownloadAction {
    if (local) return DownloadAction.LOCAL
    return when (state) {
        DownloadState.QUEUED -> DownloadAction.QUEUED
        DownloadState.RUNNING -> DownloadAction.RUNNING
        DownloadState.DONE -> DownloadAction.SAVED
        DownloadState.FAILED -> DownloadAction.RETRY
        DownloadState.CANCELLED, null -> DownloadAction.DOWNLOAD
    }
}

@Composable
internal fun PlayerQuickActions(
    state: PlayerUiState,
    download: DownloadJob?,
    onQueue: () -> Unit,
    onShuffle: () -> Unit,
    onRepeat: () -> Unit,
    onPlaylist: () -> Unit,
    onDownload: () -> Unit,
) {
    val track = state.currentTrack ?: return
    val action = downloadAction(track.isLocal, download?.state)
    val saving = action == DownloadAction.RUNNING
    val saved = action == DownloadAction.SAVED || action == DownloadAction.LOCAL
    val repeat = when (state.repeatMode) {
        MooziacRepeatMode.OFF -> "Off"
        MooziacRepeatMode.ALL -> "All"
        MooziacRepeatMode.ONE -> "One"
    }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        QuickAction("Queue", Icons.AutoMirrored.Rounded.QueueMusic, onQueue, enabled = state.queue.isNotEmpty())
        QuickAction("Shuffle", Icons.Rounded.Shuffle, onShuffle,
            active = state.isShuffleEnabled, status = if (state.isShuffleEnabled) "On" else "Off")
        QuickAction("Repeat", if (state.repeatMode == MooziacRepeatMode.ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
            onRepeat, active = state.repeatMode != MooziacRepeatMode.OFF, status = repeat)
        QuickAction("Playlist", Icons.AutoMirrored.Rounded.PlaylistAdd, onPlaylist)
        QuickAction(
            label = if (saving && download?.transferPercent != null) "${download.transferPercent}%" else action.label,
            icon = if (saved) Icons.Rounded.DownloadDone else Icons.Rounded.Download,
            onClick = onDownload, active = saved || saving || action == DownloadAction.QUEUED,
            enabled = action.enabled, status = if (saving) "Downloading" else null,
            progress = if (saving) download else null,
        )
    }
}

@Composable
private fun RowScope.QuickAction(
    label: String, icon: ImageVector, onClick: () -> Unit,
    enabled: Boolean = true, active: Boolean = false, status: String? = null,
    progress: DownloadJob? = null,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val tint = when {
        active -> tokens.accent
        enabled -> tokens.textPrimary
        else -> tokens.textTertiary
    }
    Column(
        modifier = Modifier.weight(1f).clip(RoundedCornerShape(14.dp))
            .background(if (active) tokens.accent.copy(alpha = 0.14f) else Color.Transparent)
            .semantics { if (status != null) stateDescription = status }
            .clickable(enabled = enabled, role = Role.Button) { haptics.click(); onClick() }
            .heightIn(min = 62.dp).padding(horizontal = 2.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterVertically),
    ) {
        if (progress != null) DownloadIndicator(progress.transferPercent)
        else Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
        Text(label, color = tint, fontWeight = FontWeight.SemiBold, maxLines = 1,
            autoSize = TextAutoSize.StepBased(9.sp, 12.sp), overflow = TextOverflow.Ellipsis)
    }
}
