using Microsoft.UI.Xaml.Media;

namespace Mooziac.Services.UI;

/// <summary>
/// Resolves cross-OS icon fonts cleanly so Windows 10 Pro (Segoe MDL2 Assets) and Windows 11 (Segoe Fluent Icons)
/// both render crisp glyphs instead of missing-font boxes.
/// </summary>
public static class AppFonts
{
    public static bool IsWindows11OrGreater { get; } =
        OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000);

    public static FontFamily IconFont { get; } =
        new(IsWindows11OrGreater ? "Segoe Fluent Icons" : "Segoe MDL2 Assets");
}
