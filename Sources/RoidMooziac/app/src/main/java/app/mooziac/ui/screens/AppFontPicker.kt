package app.mooziac.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.AppFont
import app.mooziac.ui.theme.AppFontStore
import app.mooziac.ui.theme.InterDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppFontPicker(store: AppFontStore, selected: AppFont, choose: (AppFont) -> Unit, close: () -> Unit) {
    val tokens = LocalMooziacTokens.current
    ModalBottomSheet(
        onDismissRequest = close,
        containerColor = tokens.dialogSurface,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        LazyColumn(contentPadding = PaddingValues(start = 18.dp, end = 18.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item {
                Text("App font", style = MaterialTheme.typography.headlineMedium, color = tokens.textPrimary)
                Text("Extra fonts download once and stay available offline.", color = tokens.textSecondary,
                    style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(vertical = 8.dp))
            }
            items(AppFont.entries, key = { it.id }) { font ->
                var retry by remember { mutableIntStateOf(0) }
                var face by remember { mutableStateOf(if (font == AppFont.INTER) InterDisplayFontFamily else store.cached(font)) }
                var failed by remember { mutableStateOf(false) }
                LaunchedEffect(retry) {
                    if (face == null) {
                        failed = false
                        face = store.load(font)
                        failed = face == null
                    }
                }
                val active = font == selected
                val action = if (failed) Modifier.clickable(onClickLabel = "Retry ${font.title}") { retry++ }
                    else Modifier.selectable(active, enabled = face != null, role = Role.RadioButton) { choose(font) }
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(if (active) tokens.accent.copy(alpha = 0.14f) else tokens.fieldFill)
                    .then(action).padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("Aa", fontFamily = face, fontWeight = FontWeight.Bold, fontSize = 25.sp, color = tokens.textPrimary)
                    Column(Modifier.weight(1f)) {
                        Text(font.title, fontFamily = face, fontWeight = FontWeight.SemiBold, color = tokens.textPrimary)
                        Text(if (failed) "Tap to retry" else "Mooziac · Listen together", fontFamily = face,
                            fontSize = 13.sp, color = tokens.textSecondary)
                    }
                    when {
                        failed -> Icon(Icons.Rounded.Refresh, "Retry", tint = tokens.textPrimary)
                        face == null -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = tokens.accent)
                        active -> Icon(Icons.Rounded.Check, null, tint = tokens.accent)
                    }
                }
            }
        }
    }
}
