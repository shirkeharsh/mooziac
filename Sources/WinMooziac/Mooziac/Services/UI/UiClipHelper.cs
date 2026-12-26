using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace Mooziac.Services.UI;

/// <summary>
/// Hardware-accelerated, anti-aliased Microsoft.UI.Composition rounded clipping for WinUI 3 containers
/// and child Images/Panels (which Border.CornerRadius alone does not clip), plus child WebView2 HWND rounding.
/// </summary>
public static class UiClipHelper
{
    private sealed class ClipSpec
    {
        public float TopRadius;
        public float BottomRadius;
        public bool Wired;
    }

    private static readonly ConditionalWeakTable<FrameworkElement, ClipSpec> Specs = new();

    public static void ApplyRoundedClip(FrameworkElement element, float topRadius, float bottomRadius)
    {
        var spec = Specs.GetOrCreateValue(element);
        spec.TopRadius = topRadius;
        spec.BottomRadius = bottomRadius;

        void Update()
        {
            float w = (float)element.ActualWidth;
            float h = (float)element.ActualHeight;
            if (w <= 0f || h <= 0f) return;

            var visual = ElementCompositionPreview.GetElementVisual(element);
            var clip = visual.Compositor.CreateRectangleClip();
            clip.Left = 0f;
            clip.Top = 0f;
            clip.Right = w;
            clip.Bottom = h;
            clip.TopLeftRadius = new Vector2(spec.TopRadius, spec.TopRadius);
            clip.TopRightRadius = new Vector2(spec.TopRadius, spec.TopRadius);
            clip.BottomLeftRadius = new Vector2(spec.BottomRadius, spec.BottomRadius);
            clip.BottomRightRadius = new Vector2(spec.BottomRadius, spec.BottomRadius);
            visual.Clip = clip;
        }

        if (!spec.Wired)
        {
            spec.Wired = true;
            element.SizeChanged += (_, _) => Update();
            element.Loaded += (_, _) => Update();
        }
        Update();
    }

    public static void ClearRoundedClip(FrameworkElement element)
    {
        try
        {
            ElementCompositionPreview.GetElementVisual(element).Clip = null;
        }
        catch { }
    }

    public static void ClipWebViewChildHwnds(IntPtr parentHwnd, double scale, bool enable, int cornerRadiusDip = 22)
    {
        if (parentHwnd == IntPtr.Zero) return;

        int diam = Math.Max(16, (int)Math.Round(cornerRadiusDip * 2.0 * scale));
        EnumChildWindows(parentHwnd, (childHwnd, lParam) =>
        {
            var sb = new StringBuilder(64);
            GetClassName(childHwnd, sb, sb.Capacity);
            string cls = sb.ToString();
            if (cls.StartsWith("Chrome_WidgetWin", StringComparison.Ordinal))
            {
                if (!enable || cornerRadiusDip <= 0)
                {
                    SetWindowRgn(childHwnd, IntPtr.Zero, true);
                }
                else if (GetClientRect(childHwnd, out var rect))
                {
                    int w = rect.Right - rect.Left;
                    int h = rect.Bottom - rect.Top;
                    if (w > 16 && h > 16)
                    {
                        IntPtr rgn = CreateRoundRectRgn(0, 0, w, h, diam, diam);
                        if (rgn != IntPtr.Zero && SetWindowRgn(childHwnd, rgn, true) == 0)
                            DeleteObject(rgn);
                    }
                }
            }
            return true;
        }, IntPtr.Zero);
    }

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    private static extern bool EnumChildWindows(IntPtr hwndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);
}
