package app.mooziac.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.AppIconStyle
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens

@Composable
internal fun AppIconPreviewSwatch(
    style: AppIconStyle,
    modifier: Modifier = Modifier,
) {
    val tokens = LocalMooziacTokens.current
    val shape = RoundedCornerShape(7.dp)
    Image(
        painter = painterResource(style.previewRes),
        contentDescription = style.title,
        contentScale = ContentScale.Crop,
        modifier = modifier
            .clip(shape)
            .border(0.75.dp, tokens.glassBorder, shape),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppIconPicker(
    activeStyle: AppIconStyle,
    onSelectStyle: (AppIconStyle) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    val rows = AppIconStyle.entries.chunked(2)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 4.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Column(Modifier.padding(horizontal = 2.dp, vertical = 2.dp)) {
                    Text(
                        text = "App Icon",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.Bold,
                        fontSize = 24.sp,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "Choose how Mooziac looks on your home screen. Some launchers take a moment to refresh.",
                        color = tokens.textSecondary,
                        fontSize = 13.sp,
                    )
                }
            }
            items(rows) { pair ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    pair.forEach { style ->
                        val selected = style == activeStyle
                        val cardShape = RoundedCornerShape(18.dp)
                        val iconShape = RoundedCornerShape(20.dp)
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clip(cardShape)
                                .background(if (selected) tokens.accent.copy(alpha = 0.11f) else tokens.fieldFill)
                                .border(
                                    width = if (selected) 1.5.dp else 0.6.dp,
                                    color = if (selected) tokens.accent else tokens.divider,
                                    shape = cardShape,
                                )
                                .selectable(
                                    selected = selected,
                                    role = Role.RadioButton,
                                    onClick = {
                                        haptics.tab()
                                        onSelectStyle(style)
                                        onDismiss()
                                    },
                                )
                                .padding(12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Box(Modifier.fillMaxWidth()) {
                                Image(
                                    painter = painterResource(style.previewRes),
                                    contentDescription = style.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .align(Alignment.Center)
                                        .fillMaxWidth(0.76f)
                                        .aspectRatio(1f)
                                        .clip(iconShape)
                                        .border(0.75.dp, tokens.glassBorder, iconShape),
                                )
                                if (selected) {
                                    Icon(
                                        imageVector = Icons.Rounded.Check,
                                        contentDescription = null,
                                        tint = tokens.onAccent,
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .size(22.dp)
                                            .background(tokens.accent, CircleShape)
                                            .padding(3.dp),
                                    )
                                }
                            }
                            Spacer(Modifier.height(10.dp))
                            Text(
                                text = style.title,
                                color = tokens.textPrimary,
                                fontFamily = AppDisplayFontFamily,
                                fontWeight = FontWeight.SemiBold,
                                fontSize = 14.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = style.description,
                                color = tokens.textSecondary,
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    if (pair.size == 1) {
                        Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}
