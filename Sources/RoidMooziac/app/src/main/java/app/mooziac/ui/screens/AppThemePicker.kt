package app.mooziac.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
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
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mooziac.core.data.MooziacThemeMode
import app.mooziac.ui.chrome.rememberMooziacHaptics
import app.mooziac.ui.theme.AppDisplayFontFamily
import app.mooziac.ui.theme.LocalMooziacTokens
import app.mooziac.ui.theme.previewTokensForMode

private val DefaultPreviewColors = listOf(Color(0xFFFA2D48), Color(0xFF4F6BFF))

@Composable
internal fun AppThemePreviewSwatch(
    mode: MooziacThemeMode,
    meshColors: List<Color>,
    modifier: Modifier = Modifier,
) {
    val palette = meshColors.ifEmpty { DefaultPreviewColors }
    val tokens = remember(mode, palette) { previewTokensForMode(mode, palette) }
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier = modifier
            .clip(shape)
            .background(tokens.canvasBg)
            .border(0.75.dp, tokens.glassBorder, shape),
        contentAlignment = Alignment.Center,
    ) {
        if (mode == MooziacThemeMode.ADAPTIVE) {
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(
                    brush = Brush.radialGradient(
                        listOf(palette.first().copy(alpha = 0.55f), Color.Transparent),
                        center = Offset(size.width * 0.25f, size.height * 0.25f),
                        radius = size.maxDimension * 0.9f,
                    ),
                )
            }
        }
        Box(
            Modifier
                .size(10.dp)
                .clip(CircleShape)
                .background(tokens.accent),
        )
    }
}

@Composable
private fun AppThemePreviewCard(
    mode: MooziacThemeMode,
    meshColors: List<Color>,
    modifier: Modifier = Modifier,
) {
    val palette = meshColors.ifEmpty { DefaultPreviewColors }
    val preview = remember(mode, palette) { previewTokensForMode(mode, palette) }
    val primaryGlow = palette.firstOrNull() ?: preview.accent
    val secondaryGlow = palette.getOrElse(1) { preview.accent }
    val shape = RoundedCornerShape(14.dp)

    Box(
        modifier = modifier
            .clip(shape)
            .background(preview.canvasBg)
            .border(0.75.dp, preview.glassBorder, shape),
    ) {
        when (mode) {
            MooziacThemeMode.ADAPTIVE -> {
                Canvas(Modifier.fillMaxSize()) {
                    drawCircle(
                        brush = Brush.radialGradient(
                            listOf(primaryGlow.copy(alpha = 0.42f), Color.Transparent),
                            center = Offset(size.width * 0.22f, size.height * 0.18f),
                            radius = size.maxDimension * 0.78f,
                        ),
                    )
                    drawCircle(
                        brush = Brush.radialGradient(
                            listOf(secondaryGlow.copy(alpha = 0.28f), Color.Transparent),
                            center = Offset(size.width * 0.85f, size.height * 0.76f),
                            radius = size.maxDimension * 0.70f,
                        ),
                    )
                }
            }
            MooziacThemeMode.CRYSTAL_GLASS -> {
                Canvas(Modifier.fillMaxSize()) {
                    drawCircle(
                        brush = Brush.radialGradient(
                            listOf(Color.White.copy(alpha = 0.85f), Color.Transparent),
                            center = Offset(size.width * 0.20f, size.height * 0.15f),
                            radius = size.maxDimension * 0.8f,
                        ),
                    )
                }
            }
            MooziacThemeMode.OLED_DARK -> Unit
        }

        Column(
            modifier = Modifier.fillMaxSize().padding(10.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            // Mini top header bar
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Box(
                    Modifier
                        .width(44.dp)
                        .height(7.dp)
                        .clip(CircleShape)
                        .background(preview.textPrimary.copy(alpha = 0.85f)),
                )
                Box(
                    Modifier
                        .size(14.dp)
                        .clip(CircleShape)
                        .background(preview.fieldFill)
                        .border(0.5.dp, preview.glassBorder, CircleShape),
                )
            }

            // Mini card showing track/content surface
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(preview.cardBg.copy(alpha = if (mode == MooziacThemeMode.CRYSTAL_GLASS) 0.92f else 0.88f))
                    .border(0.6.dp, preview.glassBorder, RoundedCornerShape(10.dp))
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    Modifier
                        .size(24.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(
                            Brush.linearGradient(
                                listOf(preview.accent, secondaryGlow.copy(alpha = 0.7f)),
                            ),
                        ),
                )
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(
                        Modifier
                            .fillMaxWidth(0.72f)
                            .height(6.dp)
                            .clip(CircleShape)
                            .background(preview.textPrimary.copy(alpha = 0.88f)),
                    )
                    Box(
                        Modifier
                            .fillMaxWidth(0.45f)
                            .height(4.dp)
                            .clip(CircleShape)
                            .background(preview.textSecondary.copy(alpha = 0.7f)),
                    )
                }
                Box(
                    Modifier
                        .size(16.dp)
                        .clip(CircleShape)
                        .background(preview.accent),
                )
            }

            // Mini floating bottom nav pill
            Row(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .fillMaxWidth(0.78f)
                    .height(16.dp)
                    .clip(CircleShape)
                    .background(preview.glassFill)
                    .border(0.6.dp, preview.glassBorder, CircleShape)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Box(
                    Modifier
                        .width(18.dp)
                        .height(6.dp)
                        .clip(CircleShape)
                        .background(preview.accent),
                )
                repeat(3) {
                    Box(
                        Modifier
                            .size(5.dp)
                            .clip(CircleShape)
                            .background(preview.textTertiary),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppThemePicker(
    activeMode: MooziacThemeMode,
    meshColors: List<Color>,
    onSelectMode: (MooziacThemeMode) -> Unit,
    onDismiss: () -> Unit,
) {
    val tokens = LocalMooziacTokens.current
    val haptics = rememberMooziacHaptics()
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = tokens.dialogSurface,
        shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
    ) {
        LazyColumn(
            contentPadding = PaddingValues(start = 18.dp, end = 18.dp, bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Column(Modifier.padding(horizontal = 2.dp, vertical = 2.dp)) {
                    Text(
                        text = "App Theme",
                        color = tokens.textPrimary,
                        fontFamily = AppDisplayFontFamily,
                        fontWeight = FontWeight.Bold,
                        fontSize = 24.sp,
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "Preview how surfaces, glass, and contrast look across the app.",
                        color = tokens.textSecondary,
                        fontSize = 13.sp,
                    )
                }
            }
            items(MooziacThemeMode.entries, key = { it.id }) { mode ->
                val selected = mode == activeMode
                val shape = RoundedCornerShape(18.dp)
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(if (selected) tokens.accent.copy(alpha = 0.10f) else tokens.fieldFill)
                        .border(
                            width = if (selected) 1.5.dp else 0.6.dp,
                            color = if (selected) tokens.accent else tokens.divider,
                            shape = shape,
                        )
                        .selectable(
                            selected = selected,
                            role = Role.RadioButton,
                            onClick = {
                                haptics.tab()
                                onSelectMode(mode)
                                onDismiss()
                            },
                        )
                        .padding(8.dp),
                ) {
                    Box {
                        AppThemePreviewCard(
                            mode = mode,
                            meshColors = meshColors,
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(2.35f),
                        )
                        if (selected) {
                            Icon(
                                imageVector = Icons.Rounded.Check,
                                contentDescription = null,
                                tint = tokens.onAccent,
                                modifier = Modifier
                                    .align(Alignment.TopEnd)
                                    .padding(8.dp)
                                    .size(22.dp)
                                    .background(tokens.accent, CircleShape)
                                    .padding(3.dp),
                            )
                        }
                    }
                    Column(Modifier.padding(horizontal = 8.dp, vertical = 9.dp)) {
                        Text(
                            text = mode.title,
                            color = tokens.textPrimary,
                            fontFamily = AppDisplayFontFamily,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 15.sp,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = mode.description,
                            color = tokens.textSecondary,
                            fontSize = 13.sp,
                        )
                    }
                }
            }
        }
    }
}
