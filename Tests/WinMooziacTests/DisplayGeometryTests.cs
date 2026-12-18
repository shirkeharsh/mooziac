using Mooziac.Core.Windowing;
using Xunit;

namespace Mooziac.Tests;

public class DisplayGeometryTests
{
    [Fact]
    public void ClampToVisibleBounds_ClampsOutOfBoundsFrameInsideWorkArea()
    {
        var workArea = new RectD(0, 0, 1920, 1032);
        var frame = new RectD(1800, 990, 360, 120);

        var clamped = DisplayGeometry.ClampToVisibleBounds(frame, workArea, margin: 8);

        Assert.Equal(1920 - 360 - 8, clamped.X);
        Assert.Equal(1032 - 120 - 8, clamped.Y);
        Assert.Equal(360, clamped.Width);
        Assert.Equal(120, clamped.Height);
    }

    [Fact]
    public void ClampToVisibleBounds_ClampsNegativeOriginOnSecondaryLeftMonitor()
    {
        var workArea = new RectD(-1920, 0, 1920, 1032);
        var frame = new RectD(-2000, -50, 360, 120);

        var clamped = DisplayGeometry.ClampToVisibleBounds(frame, workArea, margin: 12);

        Assert.Equal(-1920 + 12, clamped.X);
        Assert.Equal(12, clamped.Y);
    }

    [Fact]
    public void ComputeDockedFrame_CentersOnTrayAnchorAboveBottomTaskbar()
    {
        var workArea = new RectD(0, 0, 1920, 1032);
        var anchor = new PointD(1700, 1050);
        var size = new SizeD(360, 120);

        var docked = DisplayGeometry.ComputeDockedFrame(workArea, anchor, size, taskbarAtBottom: true, margin: 8);

        Assert.Equal(1700 - 180, docked.X);
        Assert.Equal(1032 - 120 - 8, docked.Y);
    }

    [Fact]
    public void ComputeDetachedFrame_PreservesMidXWhenExpandingWidth()
    {
        var workArea = new RectD(0, 0, 1920, 1032);
        var size = new SizeD(380, 420);

        var frame = DisplayGeometry.ComputeDetachedFrame(
            workArea,
            size,
            savedMidX: 900,
            savedTopY: 200,
            savedFrameX: 720,
            savedFrameY: 200,
            margin: 8);

        Assert.Equal(900 - 190, frame.X);
        Assert.Equal(200, frame.Y);
        Assert.Equal(380, frame.Width);
        Assert.Equal(420, frame.Height);
    }

    [Fact]
    public void IsDraggedPastThreshold_RequiresStrictlyMoreThan20Px()
    {
        var docked = new PointD(1552, 904);

        Assert.False(DisplayGeometry.IsDraggedPastThreshold(new PointD(1572, 904), docked));
        Assert.False(DisplayGeometry.IsDraggedPastThreshold(new PointD(1552, 924), docked));
        Assert.True(DisplayGeometry.IsDraggedPastThreshold(new PointD(1573, 904), docked));
        Assert.True(DisplayGeometry.IsDraggedPastThreshold(new PointD(1552, 883), docked));
    }
}
