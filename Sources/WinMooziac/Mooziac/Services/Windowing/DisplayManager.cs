using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.Win32;
using Mooziac.Core.Windowing;
using Windows.Graphics;

namespace Mooziac.Services.Windowing;

/// <summary>
/// Centralized WinUI 3 display detection, DPI scaling, and work-area boundary manager.
/// Mirrors macOS DisplayManager.swift.
/// </summary>
public sealed class DisplayManager : IDisposable
{
    public event Action? DisplayConfigurationChanged;

    public DisplayManager()
    {
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e)
    {
        DisplayConfigurationChanged?.Invoke();
    }

    public uint GetDisplayId(DisplayArea display) => (uint)display.DisplayId.Value;

    public DisplayArea FindDisplayArea(uint? savedDisplayId, PointInt32? fallbackOrigin = null)
    {
        if (savedDisplayId.HasValue && savedDisplayId.Value != 0)
        {
            try
            {
                // Index loop on purpose: foreach over DisplayArea.FindAll() throws InvalidCastException in WinUI 3.
                var all = DisplayArea.FindAll();
                for (int i = 0; i < all.Count; i++)
                {
                    var d = all[i];
                    if ((uint)d.DisplayId.Value == savedDisplayId.Value)
                        return d;
                }
            }
            catch (Exception ex)
            {
                Program.LogStartup($"FindDisplayArea failed, using nearest display: {ex.Message}");
            }
        }

        if (fallbackOrigin.HasValue)
        {
            return DisplayArea.GetFromPoint(fallbackOrigin.Value, DisplayAreaFallback.Nearest);
        }

        return DisplayArea.Primary;
    }

    public DisplayArea GetDisplayForWindow(AppWindow appWindow)
    {
        return DisplayArea.GetFromWindowId(appWindow.Id, DisplayAreaFallback.Nearest);
    }

    public double GetScaleFactor(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return 1.0;
        uint dpi = GetDpiForWindow(hwnd);
        return dpi > 0 ? dpi / 96.0 : 1.0;
    }

    public RectInt32 ClampPixelFrameToWorkArea(RectInt32 framePx, DisplayArea display, int marginPx = 0)
    {
        var work = display.WorkArea;
        var rectD = DisplayGeometry.ClampToVisibleBounds(
            new RectD(framePx.X, framePx.Y, framePx.Width, framePx.Height),
            new RectD(work.X, work.Y, work.Width, work.Height),
            marginPx);

        return new RectInt32(
            (int)Math.Round(rectD.X),
            (int)Math.Round(rectD.Y),
            (int)Math.Round(rectD.Width),
            (int)Math.Round(rectD.Height));
    }

    public bool IsTaskbarAtBottom(DisplayArea display)
    {
        // If WorkArea starts below OuterBounds top, taskbar is likely at top; otherwise default bottom.
        return display.WorkArea.Y <= display.OuterBounds.Y + 4;
    }

    public void Dispose()
    {
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
    }

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);
}
