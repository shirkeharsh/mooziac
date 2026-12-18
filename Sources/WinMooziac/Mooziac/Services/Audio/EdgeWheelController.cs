using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Mooziac.Core.Settings;
using Windows.Graphics;

namespace Mooziac.Services.Audio;

/// <summary>
/// Windows replacement for macOS EdgeVolumeEngine:
/// supports mouse-wheel volume over the tray icon / flyout and cursor-hover right-edge strip detection.
/// </summary>
public sealed partial class EdgeWheelController : IDisposable
{
    private static readonly Lazy<EdgeWheelController> LazyInstance = new(() => new EdgeWheelController());
    public static EdgeWheelController Shared => LazyInstance.Value;

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetCursorPos(out POINT lpPoint);

    public bool IsRightEdgeEnabled
    {
        get => SettingsService.Shared.Read(d => d.RightEdgeVolumeEnabled);
        set => SettingsService.Shared.Update(d => d.RightEdgeVolumeEnabled = value);
    }

    public event Action<float>? YouTubeVolumeAdjusted;
    public Func<bool>? IsYouTubeModeActive { get; set; }

    public bool IsCursorInTopRightEdge()
    {
        if (!IsRightEdgeEnabled || !GetCursorPos(out var pt))
            return false;

        var display = DisplayArea.GetFromPoint(new PointInt32(pt.X, pt.Y), DisplayAreaFallback.Nearest);
        var bounds = display.OuterBounds;
        int right = bounds.X + bounds.Width;
        bool nearRightEdge = pt.X >= (right - 3) && pt.X <= right;
        bool inTop30 = pt.Y >= bounds.Y && pt.Y <= bounds.Y + (int)(bounds.Height * 0.30);
        return nearRightEdge && inTop30;
    }

    /// <summary>
    /// Handles Win32 WM_MOUSEWHEEL delta (standard notch = 120 -> ±5% volume).
    /// Returns true if consumed by edge/tray wheel control.
    /// </summary>
    public bool HandleWheelDelta(int delta, bool fromTrayOrFlyout = false)
    {
        if (!fromTrayOrFlyout && !IsCursorInTopRightEdge())
            return false;

        float steps = delta / 120.0f;
        float deltaVol = steps * 0.05f;
        float current = AppVolumeManager.Shared.GetEffectiveVolume();
        float next = Math.Clamp(current + deltaVol, 0.0f, 1.0f);

        AppVolumeManager.Shared.SetEffectiveVolume(next);
        if (IsYouTubeModeActive?.Invoke() == true)
            YouTubeVolumeAdjusted?.Invoke(next);

        return true;
    }

    public void PersistVolumeState()
    {
        SystemVolumeController.Shared.PersistVolumeToDefaults();
        AppVolumeManager.Shared.ResetVolumeOverlayTracking();
    }

    public void Dispose() { }
}
