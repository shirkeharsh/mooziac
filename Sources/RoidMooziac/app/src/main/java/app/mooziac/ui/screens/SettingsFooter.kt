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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.ui.theme.LocalMooziacTokens

internal const val ProjectUrl = "https://github.com/shirkeharsh/mooziac"
internal const val CoffeeUrl = "https://buymeacoffee.com/shirkeharsh"
internal const val SupportUrl = "https://mooziac.pages.dev/support"

@Composable
internal fun SettingsFooter() {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        FooterLink("GitHub", ProjectUrl, Modifier.weight(1f))
        FooterLink("", SupportUrl, Modifier.size(44.dp), a11yLabel = "Write Us")
        FooterLink("Buy me a coffee", CoffeeUrl, Modifier.weight(1.45f))
    }
}

@Composable
private fun FooterLink(label: String, url: String, modifier: Modifier, a11yLabel: String = label) {
    val tokens = LocalMooziacTokens.current
    val context = LocalContext.current
    val links = LocalUriHandler.current
    val coffee = url == CoffeeUrl
    val iconOnly = label.isEmpty()
    val ink = if (coffee) Color.Black else tokens.textPrimary
    val mark = remember(url) {
        val pathData = when (url) {
            CoffeeUrl -> CupMark
            SupportUrl -> WriteUsMark
            else -> GitHubMark
        }
        PathParser().parsePathString(pathData).toPath().apply {
            fillType = PathFillType.EvenOdd
        }
    }
    Row(
        modifier
            .clip(CircleShape)
            .background(if (coffee) Color(0xFFFFDD00) else tokens.fieldFill)
            .semantics { contentDescription = a11yLabel }
            .clickable(role = Role.Button) {
                runCatching { links.openUri(url) }.onFailure {
                    Toast.makeText(context, "Couldn’t open the link", Toast.LENGTH_SHORT).show()
                }
            }
            .heightIn(min = 44.dp)
            .padding(horizontal = if (iconOnly) 0.dp else 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Canvas(Modifier.size(19.dp)) {
            scale(size.minDimension / 24f, pivot = Offset.Zero) { drawPath(mark, ink) }
        }
        if (!iconOnly) {
            Text(
                label,
                color = ink,
                fontWeight = FontWeight.SemiBold,
                fontSize = 12.5.sp,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
        }
    }
}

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
