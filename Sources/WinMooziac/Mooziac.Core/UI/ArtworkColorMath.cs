namespace Mooziac.Core.UI;

public readonly record struct RgbColor(byte R, byte G, byte B, byte A = 255);

public readonly record struct AmbientThemeColors(RgbColor DominantAccent, RgbColor DarkBackground, RgbColor BorderGlow);

public readonly record struct PixelRect(int X, int Y, int Width, int Height);

/// <summary>
/// Pure 12x12 album-art color extraction, 4:3 YouTube thumbnail square cropping, and OSD title truncation.
/// Mirrors ArtworkTheme.swift, AppArtworkHelper.swift, and CenteredMenuBarLyricsWindowController.truncateTitle.
/// </summary>
public static class ArtworkColorMath
{
    public static readonly RgbColor FallbackBlue = new(51, 153, 255, 255);

    /// <summary>
    /// Samples an RGBA/BGRA buffer on a 12x12 grid, averaging saturated non-dark pixels (sat > 0.15, maxC > 0.15).
    /// </summary>
    public static AmbientThemeColors ExtractAmbientTheme(ReadOnlySpan<byte> pixels, int width, int height, bool isBgra = true)
    {
        if (width <= 0 || height <= 0 || pixels.Length < width * height * 4)
            return ComputeThemeFromDominant(FallbackBlue);

        double totalR = 0, totalG = 0, totalB = 0;
        int count = 0;

        int stepX = Math.Max(1, width / 12);
        int stepY = Math.Max(1, height / 12);
        int stride = width * 4;

        for (int y = 0; y < height; y += stepY)
        {
            for (int x = 0; x < width; x += stepX)
            {
                int offset = (y * stride) + (x * 4);
                double b = (isBgra ? pixels[offset] : pixels[offset + 2]) / 255.0;
                double g = pixels[offset + 1] / 255.0;
                double r = (isBgra ? pixels[offset + 2] : pixels[offset]) / 255.0;

                double maxC = Math.Max(r, Math.Max(g, b));
                double minC = Math.Min(r, Math.Min(g, b));
                double sat = maxC > 0 ? (maxC - minC) / maxC : 0.0;

                if (sat > 0.15 && maxC > 0.15)
                {
                    totalR += r;
                    totalG += g;
                    totalB += b;
                    count++;
                }
            }
        }

        if (count == 0)
            return ComputeThemeFromDominant(FallbackBlue);

        var dom = new RgbColor(
            (byte)Math.Clamp(Math.Round((totalR / count) * 255.0), 0, 255),
            (byte)Math.Clamp(Math.Round((totalG / count) * 255.0), 0, 255),
            (byte)Math.Clamp(Math.Round((totalB / count) * 255.0), 0, 255));

        return ComputeThemeFromDominant(dom);
    }

    public static AmbientThemeColors ComputeThemeFromDominant(RgbColor dominant)
    {
        double dr = dominant.R / 255.0;
        double dg = dominant.G / 255.0;
        double db = dominant.B / 255.0;

        double bgR = Math.Clamp(dr * 0.24, 0.06, 1.0);
        double bgG = Math.Clamp(dg * 0.24, 0.06, 1.0);
        double bgB = Math.Clamp(db * 0.26, 0.08, 1.0);

        double bdR = Math.Clamp(dr * 0.85, 0.20, 1.0);
        double bdG = Math.Clamp(dg * 0.85, 0.20, 1.0);
        double bdB = Math.Clamp(db * 0.85, 0.25, 1.0);

        return new AmbientThemeColors(
            dominant,
            new RgbColor((byte)Math.Round(bgR * 255), (byte)Math.Round(bgG * 255), (byte)Math.Round(bgB * 255), 245),
            new RgbColor((byte)Math.Round(bdR * 255), (byte)Math.Round(bdG * 255), (byte)Math.Round(bdB * 255), 115));
    }

    /// <summary>
    /// Computes center-square crop bounds, first stripping top/bottom black bars on 4:3 YouTube thumbnails.
    /// </summary>
    public static PixelRect ComputeCenterSquareCrop(int width, int height)
    {
        if (width <= 0 || height <= 0) return new PixelRect(0, 0, Math.Max(0, width), Math.Max(0, height));
        if (Math.Abs(width - height) <= 2) return new PixelRect(0, 0, width, height);

        double ratio = (double)width / height;
        int activeX = 0, activeY = 0, activeW = width, activeH = height;

        if (ratio >= 1.30 && ratio <= 1.36)
        {
            double sixteenNineH = width * 9.0 / 16.0;
            activeY = (int)Math.Round((height - sixteenNineH) / 2.0);
            activeH = (int)Math.Round(sixteenNineH);
        }

        int side = Math.Min(activeW, activeH);
        int cropX = activeX + (activeW - side) / 2;
        int cropY = activeY + (activeH - side) / 2;
        return new PixelRect(cropX, cropY, side, side);
    }

    /// <summary>
    /// Crops a packed BGRA8 pixel buffer into a centered square, stripping 4:3 YouTube letterbox bars first.
    /// Done in managed code because WinRT BitmapTransform applies ScaledWidth/ScaledHeight BEFORE Bounds.
    /// </summary>
    public static (byte[] Pixels, int Side) CropSquareBgraPixels(byte[] bgraPixels, int width, int height)
    {
        if (width <= 0 || height <= 0 || bgraPixels.Length < width * height * 4)
            return (Array.Empty<byte>(), 0);

        var crop = ComputeCenterSquareCrop(width, height);
        int x = Math.Clamp(crop.X, 0, Math.Max(0, width - 1));
        int y = Math.Clamp(crop.Y, 0, Math.Max(0, height - 1));
        int side = Math.Max(1, Math.Min(crop.Width, Math.Min(width - x, height - y)));

        if (x == 0 && y == 0 && side == width && side == height && bgraPixels.Length == width * height * 4)
            return (bgraPixels, side);

        byte[] output = new byte[side * side * 4];
        int srcStride = width * 4;
        int dstStride = side * 4;
        int rowOffsetBytes = x * 4;

        for (int row = 0; row < side; row++)
        {
            Buffer.BlockCopy(bgraPixels, ((y + row) * srcStride) + rowOffsetBytes, output, row * dstStride, dstStride);
        }

        return (output, side);
    }

    public static string TruncateTitle(string title, int maxLength = 30)
    {
        if (string.IsNullOrEmpty(title) || title.Length <= maxLength)
            return title;

        int cut = Math.Max(1, maxLength - 3);
        return title[..cut].TrimEnd() + "...";
    }
}
