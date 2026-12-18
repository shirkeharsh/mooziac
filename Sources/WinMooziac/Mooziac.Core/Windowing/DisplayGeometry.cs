namespace Mooziac.Core.Windowing;

public readonly record struct PointD(double X, double Y);

public readonly record struct SizeD(double Width, double Height);

public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double MidX => X + (Width / 2.0);
    public double MidY => Y + (Height / 2.0);

    public bool Contains(PointD p) =>
        p.X >= X && p.X <= Right && p.Y >= Y && p.Y <= Bottom;
}

/// <summary>
/// Pure-math display boundary clamping and tray flyout positioning logic.
/// Mirrors macOS DisplayManager.swift and StatusItemManager.swift positioning rules
/// adapted for Windows top-down screen coordinates.
/// </summary>
public static class DisplayGeometry
{
    public const double DefaultDetachThresholdDip = 20.0;
    public const double DefaultEdgeMarginDip = 8.0;
    public const double DefaultCompactWidthDip = 360.0;
    public const double DefaultCompactHeightDip = 120.0;

    /// <summary>
    /// Clamps a target window frame strictly inside a display's workArea with safe margin.
    /// </summary>
    public static RectD ClampToVisibleBounds(RectD frame, RectD workArea, double margin = 0.0)
    {
        double width = Math.Min(frame.Width, Math.Max(0.0, workArea.Width - (margin * 2.0)));
        double height = Math.Min(frame.Height, Math.Max(0.0, workArea.Height - (margin * 2.0)));

        double minX = workArea.X + margin;
        double maxX = Math.Max(minX, workArea.Right - width - margin);
        double x = Math.Clamp(frame.X, minX, maxX);

        double minY = workArea.Y + margin;
        double maxY = Math.Max(minY, workArea.Bottom - height - margin);
        double y = Math.Clamp(frame.Y, minY, maxY);

        return new RectD(x, y, width, height);
    }

    /// <summary>
    /// Computes the docked flyout frame anchored near the system tray (bottom-right on default Windows taskbar).
    /// </summary>
    public static RectD ComputeDockedFrame(
        RectD workArea,
        PointD? trayAnchor,
        SizeD size,
        bool taskbarAtBottom = true,
        double margin = DefaultEdgeMarginDip)
    {
        double desiredX = trayAnchor.HasValue
            ? trayAnchor.Value.X - (size.Width / 2.0)
            : workArea.Right - size.Width - margin;

        double desiredY = taskbarAtBottom
            ? workArea.Bottom - size.Height - margin
            : workArea.Y + margin;

        return ClampToVisibleBounds(new RectD(desiredX, desiredY, size.Width, size.Height), workArea, margin);
    }

    /// <summary>
    /// Computes the floating/detached flyout frame centered on the saved midX and anchored to savedTopY (or savedFrameY).
    /// </summary>
    public static RectD ComputeDetachedFrame(
        RectD workArea,
        SizeD size,
        double? savedMidX,
        double? savedTopY,
        double? savedFrameX,
        double? savedFrameY,
        double margin = DefaultEdgeMarginDip)
    {
        double midX = savedMidX ?? ((savedFrameX ?? (workArea.Right - size.Width - margin)) + (DefaultCompactWidthDip / 2.0));
        double desiredX = midX - (size.Width / 2.0);
        double desiredY = savedTopY ?? savedFrameY ?? (workArea.Bottom - size.Height - margin);

        return ClampToVisibleBounds(new RectD(desiredX, desiredY, size.Width, size.Height), workArea, margin);
    }

    /// <summary>
    /// Returns true when the user has dragged the window more than 20px away from the docked anchor.
    /// </summary>
    public static bool IsDraggedPastThreshold(
        PointD currentOrigin,
        PointD dockedOrigin,
        double threshold = DefaultDetachThresholdDip)
    {
        return Math.Abs(currentOrigin.X - dockedOrigin.X) > threshold
            || Math.Abs(currentOrigin.Y - dockedOrigin.Y) > threshold;
    }

    /// <summary>
    /// Snaps a coordinate to physical pixel boundaries given DPI scale factor.
    /// </summary>
    public static double SnapToPixel(double value, double scale)
    {
        if (scale <= 0.0) return value;
        return Math.Round(value * scale) / scale;
    }
}
