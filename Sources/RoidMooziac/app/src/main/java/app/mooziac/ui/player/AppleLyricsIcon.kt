package app.mooziac.ui.player

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/**
 * Apple Music style lyrics glyph: a filled speech bubble with a tail at the
 * bottom-left and two quotation marks cut out of it. Tinted by [Icon]'s `tint`.
 */
internal val AppleLyricsIcon: ImageVector by lazy {
    ImageVector.Builder(
        name = "AppleLyrics",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).path(
        fill = SolidColor(Color.Black),
        pathFillType = PathFillType.EvenOdd,
    ) {
        // Bubble with tail
        moveTo(6.5f, 3f)
        horizontalLineTo(17.5f)
        arcTo(4.5f, 4.5f, 0f, false, true, 22f, 7.5f)
        verticalLineTo(12.5f)
        arcTo(4.5f, 4.5f, 0f, false, true, 17.5f, 17f)
        horizontalLineTo(10.6f)
        lineTo(6.9f, 20.5f)
        quadTo(6.5f, 20.9f, 6.5f, 20.3f)
        verticalLineTo(17f)
        arcTo(4.5f, 4.5f, 0f, false, true, 2f, 12.5f)
        verticalLineTo(7.5f)
        arcTo(4.5f, 4.5f, 0f, false, true, 6.5f, 3f)
        close()
        // Left quote mark (cut out)
        moveTo(10.4f, 8.9f)
        arcTo(1.55f, 1.55f, 0f, true, false, 8.85f, 10.5f)
        curveTo(8.8f, 11.2f, 8.4f, 11.7f, 7.5f, 12.1f)
        lineTo(7.9f, 12.9f)
        curveTo(9.5f, 12.3f, 10.4f, 11.1f, 10.4f, 8.9f)
        close()
        // Right quote mark (cut out)
        moveTo(16.5f, 8.9f)
        arcTo(1.55f, 1.55f, 0f, true, false, 14.95f, 10.5f)
        curveTo(14.9f, 11.2f, 14.5f, 11.7f, 13.6f, 12.1f)
        lineTo(14f, 12.9f)
        curveTo(15.6f, 12.3f, 16.5f, 11.1f, 16.5f, 8.9f)
        close()
    }.build()
}
