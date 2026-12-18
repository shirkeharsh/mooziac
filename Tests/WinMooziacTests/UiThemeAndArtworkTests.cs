using Mooziac.Core.Models;
using Mooziac.Core.UI;
using Xunit;

namespace Mooziac.Tests;

public sealed class UiThemeAndArtworkTests
{
    [Fact]
    public void ExtractAmbientTheme_AveragesSaturatedPixelsAndAppliesMinimumFloor()
    {
        // Solid bright crimson 24x24 BGRA image
        int w = 24, h = 24;
        byte[] bgra = new byte[w * h * 4];
        for (int i = 0; i < w * h; i++)
        {
            bgra[i * 4 + 0] = 40;  // B
            bgra[i * 4 + 1] = 20;  // G
            bgra[i * 4 + 2] = 240; // R
            bgra[i * 4 + 3] = 255; // A
        }

        var theme = ArtworkColorMath.ExtractAmbientTheme(bgra, w, h, isBgra: true);
        Assert.Equal(240, theme.DominantAccent.R);
        Assert.Equal(20, theme.DominantAccent.G);
        Assert.Equal(40, theme.DominantAccent.B);
        Assert.True(theme.DarkBackground.R >= 15);
        Assert.True(theme.DarkBackground.G >= 15);
        Assert.True(theme.DarkBackground.B >= 20);
    }

    [Fact]
    public void ExtractAmbientTheme_PureBlackFallsBackToDefaultBlue()
    {
        byte[] bgra = new byte[12 * 12 * 4];
        var theme = ArtworkColorMath.ExtractAmbientTheme(bgra, 12, 12, isBgra: true);
        Assert.Equal(ArtworkColorMath.FallbackBlue, theme.DominantAccent);
    }

    [Fact]
    public void ComputeCenterSquareCrop_StripsLetterboxOnFourByThreeYouTubeThumbnail()
    {
        // 480x360 YouTube thumbnail has 45px black bars top and bottom -> active 480x270 -> center 270x270 square
        var crop = ArtworkColorMath.ComputeCenterSquareCrop(480, 360);
        Assert.Equal(105, crop.X);
        Assert.Equal(45, crop.Y);
        Assert.Equal(270, crop.Width);
        Assert.Equal(270, crop.Height);
    }

    [Fact]
    public void CropSquareBgraPixels_ProducesExactCenterSquareWithoutOutOfBounds()
    {
        // Simulated scaled 341x256 (4:3) BGRA image: active 341x192 -> 192x192 center square
        int w = 341, h = 256;
        byte[] src = new byte[w * h * 4];
        var centerCrop = ArtworkColorMath.ComputeCenterSquareCrop(w, h);
        // Mark the center crop region with distinct BGRA bytes
        for (int y = centerCrop.Y; y < centerCrop.Y + centerCrop.Height; y++)
        {
            for (int x = centerCrop.X; x < centerCrop.X + centerCrop.Width; x++)
            {
                int idx = (y * w + x) * 4;
                src[idx + 0] = 90;
                src[idx + 1] = 180;
                src[idx + 2] = 240;
                src[idx + 3] = 255;
            }
        }

        var (sq, side) = ArtworkColorMath.CropSquareBgraPixels(src, w, h);
        Assert.Equal(centerCrop.Width, side);
        Assert.Equal(side * side * 4, sq.Length);
        Assert.Equal(90, sq[0]);
        Assert.Equal(180, sq[1]);
        Assert.Equal(240, sq[2]);
        Assert.Equal(255, sq[3]);
    }

    [Fact]
    public void TruncateTitle_MirrorsSwiftMenuBarTruncationTests()
    {
        Assert.Equal("Short Song", ArtworkColorMath.TruncateTitle("Short Song"));
        Assert.Equal("123456789012345678901234567890", ArtworkColorMath.TruncateTitle("123456789012345678901234567890"));
        Assert.Equal("", ArtworkColorMath.TruncateTitle(""));

        string truncated = ArtworkColorMath.TruncateTitle("This is a very long YouTube song title that takes up way too much space");
        Assert.EndsWith("...", truncated);
        Assert.Equal(30, truncated.Length);
        Assert.Equal("This is a very long YouTube...", truncated);

        Assert.Equal("123456789012345678901234567...", ArtworkColorMath.TruncateTitle("123456789012345678901234567 901234567890"));
        Assert.Equal("Hello W...", ArtworkColorMath.TruncateTitle("Hello World From Mooziac", maxLength: 10));
    }

    [Fact]
    public void PlayerDesignAndProgressStyle_CoverAllVariants()
    {
        var designs = Enum.GetValues<PlayerDesign>();
        Assert.Contains(PlayerDesign.Adaptive, designs);
        Assert.Contains(PlayerDesign.DarkMode, designs);
        Assert.Contains(PlayerDesign.GlassMode, designs);
        Assert.Contains(PlayerDesign.LiquidFluid, designs);
        Assert.True(PlayerDesign.GlassMode.IsGlass());
        Assert.False(PlayerDesign.DarkMode.IsGlass());

        var styles = Enum.GetValues<ProgressStyle>();
        Assert.Equal(4, styles.Length);
    }
}
