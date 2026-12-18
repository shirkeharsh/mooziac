@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.mooziac.ui.youtube

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.AppGraph
import app.mooziac.core.data.*
import app.mooziac.core.youtube.*
import app.mooziac.innertube.*
import app.mooziac.ui.theme.LocalMooziacTokens
import coil3.compose.AsyncImage
import kotlinx.coroutines.*


@Composable
internal fun ShortProgress(id: String, player: androidx.media3.common.Player, captions: Boolean, modifier: Modifier) {
    var pos by remember(id) { mutableLongStateOf(0) }
    var duration by remember(id) { mutableLongStateOf(0) }
    var drag by remember(id) { mutableStateOf<Float?>(null) }
    val lines by produceState<List<Cue>>(emptyList(), id, captions) {
        value = emptyList()
        if (captions) value = withContext(Dispatchers.IO) { transcriptCues(YouTube.transcript(id).getOrNull().orEmpty()) }
    }
    LaunchedEffect(player,id) {
        while (isActive) {
            pos = player.currentPosition
            duration = player.duration
            delay(250)
        }
    }
    Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        if (captions) CaptionOverlay(lines.at(pos), Modifier.padding(bottom = 132.dp, end = 68.dp))
        if (duration > 0) Slider(drag ?: pos.coerceIn(0L,duration).toFloat(), { drag = it },
            Modifier.fillMaxWidth().height(20.dp), valueRange = 0f..duration.toFloat(),
            onValueChangeFinished = { drag?.let { player.seekTo(it.toLong()) }; drag = null },
            colors = SliderDefaults.colors(thumbColor = YT_CRIMSON, activeTrackColor = YT_CRIMSON))
    }
}
