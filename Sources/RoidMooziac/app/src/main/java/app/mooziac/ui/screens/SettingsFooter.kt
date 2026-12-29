package app.mooziac.ui.screens

import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.mooziac.core.discord.DiscordInviteResolver
import app.mooziac.ui.theme.LocalMooziacTokens
import kotlinx.coroutines.launch

internal const val ProjectUrl = "https://github.com/shirkeharsh/mooziac"
internal const val CoffeeUrl = "https://buymeacoffee.com/shirkeharsh"
internal const val SupportUrl = "https://mooziac.pages.dev/support"
internal const val DiscordUrl = DiscordInviteResolver.FALLBACK_INVITE_URL
internal const val SubscribeUrl = "https://www.youtube.com/@threetenmooziac"

@Composable
internal fun SettingsFooter() {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        FooterIconLink(ProjectUrl, GitHubMark, "GitHub", Modifier.weight(1f))
        FooterIconLink(CoffeeUrl, CupMark, "Buy me a coffee", Modifier.weight(1f))
        FooterIconLink(SupportUrl, WriteUsMark, "Email & Support", Modifier.weight(1f))
        FooterIconLink(DiscordUrl, DiscordMark, "Join Discord", Modifier.weight(1f))
        FooterIconLink(SubscribeUrl, YouTubeMark, "Subscribe Us", Modifier.weight(1f))
    }
}

@Composable
private fun FooterIconLink(url: String, pathData: String, a11yLabel: String, modifier: Modifier) {
    val tokens = LocalMooziacTokens.current
    val context = LocalContext.current
    val links = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val coffee = url == CoffeeUrl
    val discord = url == DiscordUrl
    val youtube = url == SubscribeUrl
    val bgColor = when {
        coffee -> Color(0xFFFFDD00)
        discord -> Color(0xFF5865F2)
        youtube -> Color(0xFFFF0033)
        else -> tokens.fieldFill
    }
    val ink = when {
        coffee -> Color.Black
        discord || youtube -> Color.White
        else -> tokens.textPrimary
    }
    val mark = remember(pathData) {
        PathParser().parsePathString(pathData).toPath().apply {
            fillType = PathFillType.EvenOdd
        }
    }
    Box(
        modifier
            .height(46.dp)
            .clip(CircleShape)
            .background(bgColor)
            .semantics { contentDescription = a11yLabel }
            .clickable(role = Role.Button) {
                if (discord) {
                    scope.launch { DiscordInviteResolver.openInvite(context) }
                } else {
                    runCatching { links.openUri(url) }.onFailure {
                        Toast.makeText(context, "Couldn’t open the link", Toast.LENGTH_SHORT).show()
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(20.dp)) {
            scale(size.minDimension / 24f, pivot = Offset.Zero) { drawPath(mark, ink) }
        }
    }
}

private const val YouTubeMark = "M23.5 6.2a3.02 3.02 0 0 0-2.12-2.14C19.5 3.55 12 3.55 12 3.55s-7.5 0-9.38.51A3.02 3.02 0 0 0 .5 6.2C0 8.08 0 12 0 12s0 3.92.5 5.8a3.02 3.02 0 0 0 2.12 2.14c1.88.51 9.38.51 9.38.51s7.5 0 9.38-.51a3.02 3.02 0 0 0 2.12-2.14C24 15.92 24 12 24 12s0-3.92-.5-5.8zM9.6 15.6V8.4l6.24 3.6-6.24 3.6z"

private const val DiscordMark = "M20.317 4.37a19.791 19.791 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.21.375-.444.864-.608 1.25a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.25.077.077 0 0 0-.079-.037A19.736 19.736 0 0 0 3.677 4.37a.07.07 0 0 0-.032.027C.533 9.046-.32 13.58.099 18.057a.082.082 0 0 0 .031.057 19.9 19.9 0 0 0 5.993 3.03.078.078 0 0 0 .084-.028c.462-.63.874-1.295 1.226-1.994.021-.041.001-.09-.041-.106a13.107 13.107 0 0 1-1.872-.892.077.077 0 0 1-.008-.128 10.2 10.2 0 0 0 .372-.292.074.074 0 0 1 .077-.01c3.928 1.793 8.18 1.793 12.062 0a.074.074 0 0 1 .078.01c.12.098.246.198.373.292a.077.077 0 0 1-.006.127 12.299 12.299 0 0 1-1.873.892.077.077 0 0 0-.041.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.028 19.839 19.839 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.03zM8.02 15.33c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.956 2.418-2.157 2.418zm7.975 0c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.955-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.946 2.418-2.157 2.418z"

private const val WriteUsMark = "M4 4 H20 C21.1 4 22 4.9 22 6 V18 C22 19.1 21.1 20 20 20 H4 C2.9 20 2 19.1 2 18 V6 C2 4.9 2.9 4 4 4 Z " +
    "M4 6 L12 11.5 L20 6 V8 L12 13.5 L4 8 Z"

private const val CupMark = "M5 4 L6 1 Q12 0 18 1 L19 4 Q22 5 21 8 L19 9 L17 22 Q12 24 7 22 L5 9 L3 8 Q2 5 5 4 Z " +
    "M7 4 L7.4 2.7 Q12 2 16.6 2.7 L17 4 Z M5 6 H19 V7 H5 Z " +
    "M7 9 H17 L16.5 12 C13 10 10 15 7.5 13 Z M8.6 19 Q12 20 15.4 19 L15.2 20.6 Q12 21.5 8.8 20.6 Z"

private const val GitHubMark = "M12 .3C5.37 .3 0 5.67 0 12.3c0 5.3 3.44 9.8 8.2 11.38.6.11.82-.26.82-.58" +
    "v-2.24c-3.34.72-4.04-1.42-4.04-1.42-.54-1.39-1.33-1.76-1.33-1.76-1.09-.74.08-.73.08-.73" +
    " 1.2.09 1.84 1.24 1.84 1.24 1.07 1.83 2.81 1.3 3.49 1 .11-.78.42-1.3.76-1.6" +
    "-2.67-.3-5.47-1.33-5.47-5.93 0-1.31.47-2.38 1.24-3.22-.13-.3-.54-1.52.12-3.18" +
    " 0 0 1.01-.32 3.3 1.23a11.5 11.5 0 0 1 6 0c2.29-1.55 3.3-1.23 3.3-1.23.66 1.66.25 2.88.12 3.18" +
    ".77.84 1.23 1.91 1.23 3.22 0 4.61-2.8 5.62-5.48 5.92.43.37.82 1.1.82 2.22v3.3" +
    "c0 .32.22.7.83.58A12 12 0 0 0 24 12.3C24 5.67 18.63.3 12 .3Z"
