using Microsoft.UI;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.Win32;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Core.UI;
using Windows.UI;

namespace Mooziac.Services.UI;

public sealed record ResolvedThemePalette(
    PlayerDesign Design,
    bool IsLightSurface,
    Color BackgroundColor,
    Color BorderColor,
    Color AccentColor,
    Color PrimaryTextColor,
    Color SecondaryTextColor,
    Color TertiaryTextColor,
    Color ButtonTintColor,
    Color UnplayedBarColor)
{
    /// <summary>
    /// High-contrast foreground color guaranteed legible over AccentColor pills/buttons.
    /// </summary>
    public Color AccentForegroundColor =>
        GetRelativeLuminance(AccentColor) > 0.52
            ? Color.FromArgb(255, 16, 16, 22)
            : Colors.White;

    private static double GetRelativeLuminance(Color c) =>
        (0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B) / 255.0;
}

/// <summary>
/// Central UI theme coordinator across Adaptive, DarkMode, GlassMode, and LiquidFluid themes
/// plus the 4 ProgressStyles. Mirrors ArtworkTheme.swift & SystemAppearanceHelper.
/// </summary>
public sealed class ArtworkThemeManager
{
    private static readonly Lazy<ArtworkThemeManager> LazyInstance = new(() => new ArtworkThemeManager());
    public static ArtworkThemeManager Shared => LazyInstance.Value;

    public AmbientThemeColors CurrentAmbient { get; private set; } =
        ArtworkColorMath.ComputeThemeFromDominant(new RgbColor(102, 184, 255, 255));

    public event Action<ResolvedThemePalette>? ThemeChanged;
    public event Action<ProgressStyle>? ProgressStyleChanged;

    private ArtworkThemeManager() { }

    public PlayerDesign CurrentDesign
    {
        get => PlayerDesignExtensions.Parse(SettingsService.Shared.Read(d => d.PlayerDesign));
        set
        {
            SettingsService.Shared.Update(d => d.PlayerDesign = value.ToStorageString());
            NotifyThemeChanged();
        }
    }

    public ProgressStyle CurrentProgressStyle
    {
        get => ProgressStyleExtensions.Parse(SettingsService.Shared.Read(d => d.ProgressStyle));
        set
        {
            SettingsService.Shared.Update(d => d.ProgressStyle = value.ToStorageString());
            ProgressStyleChanged?.Invoke(value);
        }
    }

    public static bool IsLiquidAcrylicSupported
    {
        get
        {
            try { return DesktopAcrylicController.IsSupported(); }
            catch { return false; }
        }
    }

    public static bool IsSystemDarkTheme
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                if (key?.GetValue("AppsUseLightTheme") is int appLight)
                    return appLight == 0;
            }
            catch { }
            return Application.Current?.RequestedTheme == ApplicationTheme.Dark;
        }
    }

    public void UpdateAmbientColors(AmbientThemeColors ambient)
    {
        CurrentAmbient = ambient;
        NotifyThemeChanged();
    }

    public void NotifyThemeChanged()
    {
        ThemeChanged?.Invoke(GetCurrentPalette());
    }

    public ResolvedThemePalette GetCurrentPalette()
    {
        var design = CurrentDesign;

        switch (design)
        {
            case PlayerDesign.Adaptive:
            {
                var bg = ToColor(CurrentAmbient.DarkBackground);
                var border = ToColor(CurrentAmbient.BorderGlow);
                var accent = ToColor(CurrentAmbient.DominantAccent);
                return new ResolvedThemePalette(
                    design,
                    IsLightSurface: false,
                    BackgroundColor: bg,
                    BorderColor: border,
                    AccentColor: accent,
                    PrimaryTextColor: Color.FromArgb(255, 248, 248, 252),
                    SecondaryTextColor: Color.FromArgb(220, 224, 224, 232),
                    TertiaryTextColor: Color.FromArgb(180, 195, 195, 206),
                    ButtonTintColor: Color.FromArgb(230, 235, 235, 245),
                    UnplayedBarColor: Color.FromArgb(51, 255, 255, 255));
            }

            case PlayerDesign.DarkMode:
                // True OLED Pitch Black (#000000) with crisp low-alpha white hairline (#1AFFFFFF)
                return new ResolvedThemePalette(
                    design,
                    IsLightSurface: false,
                    BackgroundColor: Color.FromArgb(255, 0, 0, 0),
                    BorderColor: Color.FromArgb(26, 255, 255, 255),
                    AccentColor: Color.FromArgb(255, 240, 242, 248),
                    PrimaryTextColor: Color.FromArgb(255, 255, 255, 255),
                    SecondaryTextColor: Color.FromArgb(190, 255, 255, 255),
                    TertiaryTextColor: Color.FromArgb(145, 255, 255, 255),
                    ButtonTintColor: Color.FromArgb(235, 242, 244, 248),
                    UnplayedBarColor: Color.FromArgb(46, 255, 255, 255));

            case PlayerDesign.GlassMode:
                // Exact macOS Crystal Glass White theme (#DBE0E5 light translucent surface + crisp dark ink)
                return new ResolvedThemePalette(
                    design,
                    IsLightSurface: true,
                    BackgroundColor: Color.FromArgb(245, 219, 224, 229),
                    BorderColor: Color.FromArgb(255, 166, 173, 178),
                    AccentColor: Color.FromArgb(255, 18, 20, 24),
                    PrimaryTextColor: Color.FromArgb(255, 13, 13, 15),
                    SecondaryTextColor: Color.FromArgb(225, 38, 38, 42),
                    TertiaryTextColor: Color.FromArgb(195, 64, 66, 72),
                    ButtonTintColor: Color.FromArgb(235, 20, 20, 24),
                    UnplayedBarColor: Color.FromArgb(107, 87, 92, 102));

            case PlayerDesign.LiquidFluid:
            default:
                // Dark smoked glass in both Windows modes: a light backdrop washed out to solid white.
                return new ResolvedThemePalette(
                    design,
                    IsLightSurface: false,
                    BackgroundColor: Color.FromArgb(IsLiquidAcrylicSupported ? (byte)36 : (byte)248, 16, 20, 30),
                    BorderColor: Color.FromArgb(80, 255, 255, 255),
                    AccentColor: Color.FromArgb(255, 0, 212, 255),
                    PrimaryTextColor: Color.FromArgb(255, 248, 250, 255),
                    SecondaryTextColor: Color.FromArgb(228, 216, 224, 238),
                    TertiaryTextColor: Color.FromArgb(190, 182, 196, 214),
                    ButtonTintColor: Color.FromArgb(240, 236, 244, 254),
                    UnplayedBarColor: Color.FromArgb(70, 255, 255, 255));
        }
    }

    private static Color ToColor(RgbColor c) => Color.FromArgb(c.A, c.R, c.G, c.B);
}
