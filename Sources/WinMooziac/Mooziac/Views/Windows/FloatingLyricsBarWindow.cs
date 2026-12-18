using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.Win32;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Lyrics;
using Mooziac.Core.Settings;
using Mooziac.Core.UI;
using Mooziac.Services.Lyrics;
using Mooziac.Services.Playback;
using Windows.Graphics;

namespace Mooziac.Views.Windows;

/// <summary>
/// Top-center borderless, click-through, no-pill floating desktop lyrics &amp; HUD toast overlay.
/// Samples background luminance to switch cleanly between crisp black and white text with soft shadow,
/// rendered via per-pixel ARGB UpdateLayeredWindow + GDI+ on both Windows 10 and Windows 11.
/// Mirrors CenteredMenuBarLyricsWindowController.swift.
/// </summary>
public sealed class FloatingLyricsBarWindow
{
    private static readonly Lazy<FloatingLyricsBarWindow> LazyInstance = new(() => new FloatingLyricsBarWindow());
    public static FloatingLyricsBarWindow Shared => LazyInstance.Value;

    private const uint WS_POPUP = 0x80000000;
    private const uint WS_EX_TOPMOST = 0x00000008;
    private const uint WS_EX_TRANSPARENT = 0x00000020;
    private const uint WS_EX_TOOLWINDOW = 0x00000080;
    private const uint WS_EX_LAYERED = 0x00080000;
    private const uint WS_EX_NOACTIVATE = 0x08000000;

    private const int SW_HIDE = 0;
    private const int SW_SHOWNOACTIVATE = 4;
    private const int ULW_ALPHA = 0x00000002;
    private const byte AC_SRC_OVER = 0x00;
    private const byte AC_SRC_ALPHA = 0x01;

    private readonly DispatcherQueue? _dispatcherQueue;
    private readonly DispatcherQueueTimer? _toastTimer;
    private readonly DispatcherQueueTimer? _lyricsTimer;

    private IntPtr _hwnd;
    private UIntPtr _gdipToken;
    private IReadOnlyList<LrcLine> _lines = [];
    private bool _showingToast;
    private bool _isWindowShown;
    private string _currentText = string.Empty;
    private string _lastTrackSig = string.Empty;

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.CenteredLyricsEnabled);
        set
        {
            SettingsService.Shared.Update(d => d.CenteredLyricsEnabled = value);
            DispatchUi(EvaluateVisibility);
        }
    }

    private FloatingLyricsBarWindow()
    {
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();

        var input = new GdiplusStartupInput { GdiplusVersion = 1 };
        _ = GdiplusStartup(out _gdipToken, ref input, IntPtr.Zero);

        EnsureNativeWindowCreated();

        if (_dispatcherQueue is not null)
        {
            _toastTimer = _dispatcherQueue.CreateTimer();
            _toastTimer.Interval = TimeSpan.FromSeconds(1.8);
            _toastTimer.IsRepeating = false;
            _toastTimer.Tick += (_, _) =>
            {
                _showingToast = false;
                EvaluateVisibility();
            };

            _lyricsTimer = _dispatcherQueue.CreateTimer();
            _lyricsTimer.Interval = TimeSpan.FromMilliseconds(150);
            _lyricsTimer.IsRepeating = true;
            _lyricsTimer.Tick += (_, _) => RefreshLyricLine();
        }

        NowPlayingManager.Shared.StateChanged += state => DispatchUi(() => OnStateChanged(state));
        LyricsManager.Shared.LyricsUpdated += lines => DispatchUi(() =>
        {
            _lines = lines;
            RefreshLyricLine();
        });
    }

    private void DispatchUi(Action action)
    {
        if (_dispatcherQueue is { } dq && !dq.HasThreadAccess)
            dq.TryEnqueue(() => action());
        else
            action();
    }

    private void EnsureNativeWindowCreated()
    {
        if (_hwnd != IntPtr.Zero) return;
        _hwnd = CreateWindowExW(
            WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST,
            "Static",
            string.Empty,
            WS_POPUP,
            0, 0, 1, 1,
            IntPtr.Zero,
            IntPtr.Zero,
            IntPtr.Zero,
            IntPtr.Zero);
    }

    public void ToggleOverlay() => IsEnabled = !IsEnabled;

    public void ShowCustomTextOverlay(string text)
    {
        DispatchUi(() =>
        {
            _showingToast = true;
            RenderTextTopCenter(text);
            ShowNativeWindow();
            if (_toastTimer is not null)
            {
                _toastTimer.Stop();
                _toastTimer.Start();
            }
        });
    }

    public void ShowVolumeOverlay(int volumePercent, bool isAppOnly)
    {
        string prefix = isAppOnly ? "App Sound" : "Volume";
        ShowCustomTextOverlay(volumePercent == 0 ? (isAppOnly ? "App Muted" : "Muted") : $"{prefix}: {volumePercent}%");
    }

    private void OnStateChanged(PlaybackState state)
    {
        string sig = $"{state.TrackId}|{state.Title}";
        if (sig != _lastTrackSig && !string.IsNullOrEmpty(state.Title) && state.Title != "Not Playing")
        {
            _lastTrackSig = sig;
            if (IsEnabled)
            {
                string? localPath = state.EngineMode == PlaybackEngineMode.Offline && Uri.TryCreate(state.PageUrl, UriKind.Absolute, out var u)
                    ? u.LocalPath
                    : null;
                LyricsManager.Shared.FetchLyrics(state.Artist, state.Title, state.Duration, state.TrackId, state.VideoId, localPath);
            }
        }
        EvaluateVisibility();
    }

    private void EvaluateVisibility()
    {
        if (_showingToast) return;
        bool shouldRun = IsEnabled && NowPlayingManager.Shared.CurrentState.IsPlaying;
        if (shouldRun)
        {
            RefreshLyricLine(forceRender: true);
            ShowNativeWindow();
            _lyricsTimer?.Start();
        }
        else
        {
            _lyricsTimer?.Stop();
            HideNativeWindow();
        }
    }

    private void RefreshLyricLine(bool forceRender = false)
    {
        if (_showingToast || !IsEnabled) return;
        var st = NowPlayingManager.Shared.CurrentState;
        string display;
        if (_lines.Count > 0)
        {
            double now = st.GetAccurateTime() + 0.15;
            LrcLine? active = null;
            foreach (var l in _lines)
            {
                if (l.Timestamp <= now) active = l;
                else break;
            }
            if (active is not null && !string.IsNullOrWhiteSpace(active.Text))
            {
                string trimmed = active.Text.Trim();
                display = trimmed is "♪" or "♪♪" or "(Instrumental)" or "[Instrumental]"
                    ? $"♪ {ArtworkColorMath.TruncateTitle(st.Title, 30)}"
                    : trimmed;
            }
            else
            {
                display = FormatFallbackTitle(st);
            }
        }
        else
        {
            display = FormatFallbackTitle(st);
        }

        if (forceRender || _currentText != display)
        {
            RenderTextTopCenter(display);
        }
    }

    private static string FormatFallbackTitle(PlaybackState st)
    {
        string title = string.IsNullOrEmpty(st.Title) ? "Mooziac" : ArtworkColorMath.TruncateTitle(st.Title, 24);
        string artist = string.IsNullOrEmpty(st.Artist) || st.Artist == "YouTube Music" ? "" : ArtworkColorMath.TruncateTitle(st.Artist, 18);
        return string.IsNullOrEmpty(artist) ? $"♪ {title}" : $"♪ {title} • {artist}";
    }

    private void ShowNativeWindow()
    {
        EnsureNativeWindowCreated();
        if (_hwnd != IntPtr.Zero && !_isWindowShown)
        {
            _isWindowShown = true;
            _ = ShowWindow(_hwnd, SW_SHOWNOACTIVATE);
        }
    }

    private void HideNativeWindow()
    {
        if (_hwnd != IntPtr.Zero && _isWindowShown)
        {
            _isWindowShown = false;
            _ = ShowWindow(_hwnd, SW_HIDE);
        }
    }

    private void RenderTextTopCenter(string text)
    {
        _currentText = text ?? string.Empty;
        EnsureNativeWindowCreated();
        if (_hwnd == IntPtr.Zero) return;

        var work = DisplayArea.Primary.WorkArea;
        uint dpi = GetDpiForWindow(_hwnd);
        double scale = dpi > 0 ? Math.Max(1.0, dpi / 96.0) : 1.0;

        int estWidthDip = Math.Clamp((int)Math.Ceiling(_currentText.Length * 7.8) + 28, 160, 480);
        int w = (int)Math.Round(estWidthDip * scale);
        int h = (int)Math.Round(28 * scale);
        int x = work.X + (work.Width - w) / 2;
        int y = work.Y + (int)Math.Round(8 * scale);

        bool lightBg = IsBackgroundBrightAt(work.X + work.Width / 2, Math.Max(0, y - 2));

        // Crisp wallpaper-adaptive black or white text with soft subtle shadow (NO pill background!)
        uint fgArgb = lightBg ? 0xF5111216 : 0xF5F6F8FC;
        uint shadowArgb = lightBg ? 0x66FFFFFF : 0x80000000;

        IntPtr screenDc = GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero) return;
        IntPtr memDc = CreateCompatibleDC(screenDc);
        IntPtr hBitmap = IntPtr.Zero;
        IntPtr oldBitmap = IntPtr.Zero;

        try
        {
            var bmi = new BITMAPINFO
            {
                bmiHeader = new BITMAPINFOHEADER
                {
                    biSize = Marshal.SizeOf<BITMAPINFOHEADER>(),
                    biWidth = w,
                    biHeight = -h, // top-down DIB
                    biPlanes = 1,
                    biBitCount = 32,
                    biCompression = 0 // BI_RGB
                }
            };

            hBitmap = CreateDIBSection(memDc, ref bmi, 0, out _, IntPtr.Zero, 0);
            if (hBitmap == IntPtr.Zero) return;
            oldBitmap = SelectObject(memDc, hBitmap);

            if (GdipCreateFromHDC(memDc, out IntPtr graphics) == 0 && graphics != IntPtr.Zero)
            {
                try
                {
                    _ = GdipGraphicsClear(graphics, 0x00000000);
                    _ = GdipSetTextRenderingHint(graphics, 4); // AntiAliasGridFit

                    _ = GdipCreateFontFamilyFromName("Segoe UI", IntPtr.Zero, out IntPtr family);
                    IntPtr font = IntPtr.Zero;
                    if (family != IntPtr.Zero)
                        _ = GdipCreateFont(family, (float)(12.5 * scale), 1 /* Bold/SemiBold */, 2 /* UnitPixel */, out font);

                    _ = GdipCreateStringFormat(0, 0, out IntPtr strFormat);
                    if (strFormat != IntPtr.Zero)
                    {
                        _ = GdipSetStringFormatAlign(strFormat, 1);     // Center
                        _ = GdipSetStringFormatLineAlign(strFormat, 1); // Middle
                        _ = GdipSetStringFormatFlags(strFormat, 0x1000); // NoWrap
                        _ = GdipSetStringFormatTrimming(strFormat, 3);   // EllipsisCharacter
                    }

                    if (font != IntPtr.Zero && strFormat != IntPtr.Zero)
                    {
                        _ = GdipCreateSolidFill(shadowArgb, out IntPtr shadowBrush);
                        _ = GdipCreateSolidFill(fgArgb, out IntPtr fgBrush);

                        float off = (float)Math.Max(1.0, scale * 0.9);
                        var shadowRect = new RectF { X = 0, Y = off, Width = w, Height = h };
                        var fgRect = new RectF { X = 0, Y = 0, Width = w, Height = h };

                        if (shadowBrush != IntPtr.Zero)
                        {
                            _ = GdipDrawString(graphics, _currentText, _currentText.Length, font, ref shadowRect, strFormat, shadowBrush);
                            _ = GdipDeleteBrush(shadowBrush);
                        }
                        if (fgBrush != IntPtr.Zero)
                        {
                            _ = GdipDrawString(graphics, _currentText, _currentText.Length, font, ref fgRect, strFormat, fgBrush);
                            _ = GdipDeleteBrush(fgBrush);
                        }
                    }

                    if (strFormat != IntPtr.Zero) _ = GdipDeleteStringFormat(strFormat);
                    if (font != IntPtr.Zero) _ = GdipDeleteFont(font);
                    if (family != IntPtr.Zero) _ = GdipDeleteFontFamily(family);
                }
                finally
                {
                    _ = GdipDeleteGraphics(graphics);
                }
            }

            var ptDst = new POINT { X = x, Y = y };
            var ptSrc = new POINT { X = 0, Y = 0 };
            var sz = new SIZE { cx = w, cy = h };
            var blend = new BLENDFUNCTION
            {
                BlendOp = AC_SRC_OVER,
                BlendFlags = 0,
                SourceConstantAlpha = 255,
                AlphaFormat = AC_SRC_ALPHA
            };
            _ = UpdateLayeredWindow(_hwnd, screenDc, ref ptDst, ref sz, memDc, ref ptSrc, 0, ref blend, ULW_ALPHA);
        }
        finally
        {
            if (oldBitmap != IntPtr.Zero) _ = SelectObject(memDc, oldBitmap);
            if (hBitmap != IntPtr.Zero) _ = DeleteObject(hBitmap);
            if (memDc != IntPtr.Zero) _ = DeleteDC(memDc);
            _ = ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    private static bool IsBackgroundBrightAt(int centerX, int sampleY)
    {
        IntPtr dc = GetDC(IntPtr.Zero);
        if (dc != IntPtr.Zero)
        {
            try
            {
                double totalLum = 0;
                int count = 0;
                for (int dx = -40; dx <= 40; dx += 20)
                {
                    uint colorRef = GetPixel(dc, Math.Max(0, centerX + dx), sampleY);
                    if (colorRef != 0xFFFFFFFF) // CLR_INVALID
                    {
                        byte r = (byte)(colorRef & 0xFF);
                        byte g = (byte)((colorRef >> 8) & 0xFF);
                        byte b = (byte)((colorRef >> 16) & 0xFF);
                        totalLum += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
                        count++;
                    }
                }
                if (count > 0)
                    return (totalLum / count) > 0.54;
            }
            catch { }
            finally
            {
                _ = ReleaseDC(IntPtr.Zero, dc);
            }
        }

        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            if (key?.GetValue("SystemUsesLightTheme") is int val)
                return val == 1;
        }
        catch { }

        return false;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct SIZE { public int cx; public int cy; }

    [StructLayout(LayoutKind.Sequential)]
    private struct BLENDFUNCTION
    {
        public byte BlendOp;
        public byte BlendFlags;
        public byte SourceConstantAlpha;
        public byte AlphaFormat;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAPINFOHEADER
    {
        public int biSize;
        public int biWidth;
        public int biHeight;
        public short biPlanes;
        public short biBitCount;
        public int biCompression;
        public int biSizeImage;
        public int biXPelsPerMeter;
        public int biYPelsPerMeter;
        public int biClrUsed;
        public int biClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAPINFO
    {
        public BITMAPINFOHEADER bmiHeader;
        public uint bmiColors;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GdiplusStartupInput
    {
        public uint GdiplusVersion;
        public IntPtr DebugEventCallback;
        public int SuppressBackgroundThread;
        public int SuppressExternalCodecs;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RectF
    {
        public float X;
        public float Y;
        public float Width;
        public float Height;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr CreateWindowExW(
        uint dwExStyle, string lpClassName, string lpWindowName, uint dwStyle,
        int x, int y, int nWidth, int nHeight,
        IntPtr hWndParent, IntPtr hMenu, IntPtr hInstance, IntPtr lpParam);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("user32.dll")]
    private static extern bool UpdateLayeredWindow(
        IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize,
        IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);

    [DllImport("gdi32.dll")]
    private static extern uint GetPixel(IntPtr hdc, int x, int y);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateCompatibleDC(IntPtr hdc);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteDC(IntPtr hdc);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFO pbmi, uint iUsage, out IntPtr ppvBits, IntPtr hSection, uint dwOffset);

    [DllImport("gdi32.dll")]
    private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);

    [DllImport("gdiplus.dll")]
    private static extern int GdiplusStartup(out UIntPtr token, ref GdiplusStartupInput input, IntPtr output);

    [DllImport("gdiplus.dll")]
    private static extern int GdipCreateFromHDC(IntPtr hdc, out IntPtr graphics);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteGraphics(IntPtr graphics);

    [DllImport("gdiplus.dll")]
    private static extern int GdipGraphicsClear(IntPtr graphics, uint color);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSetTextRenderingHint(IntPtr graphics, int mode);

    [DllImport("gdiplus.dll", CharSet = CharSet.Unicode)]
    private static extern int GdipCreateFontFamilyFromName(string name, IntPtr fontCollection, out IntPtr fontFamily);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteFontFamily(IntPtr fontFamily);

    [DllImport("gdiplus.dll")]
    private static extern int GdipCreateFont(IntPtr fontFamily, float emSize, int style, int unit, out IntPtr font);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteFont(IntPtr font);

    [DllImport("gdiplus.dll")]
    private static extern int GdipCreateStringFormat(int formatAttributes, int language, out IntPtr format);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteStringFormat(IntPtr format);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSetStringFormatAlign(IntPtr format, int align);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSetStringFormatLineAlign(IntPtr format, int align);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSetStringFormatFlags(IntPtr format, int flags);

    [DllImport("gdiplus.dll")]
    private static extern int GdipSetStringFormatTrimming(IntPtr format, int trimming);

    [DllImport("gdiplus.dll")]
    private static extern int GdipCreateSolidFill(uint color, out IntPtr brush);

    [DllImport("gdiplus.dll")]
    private static extern int GdipDeleteBrush(IntPtr brush);

    [DllImport("gdiplus.dll", CharSet = CharSet.Unicode)]
    private static extern int GdipDrawString(
        IntPtr graphics, string text, int length, IntPtr font,
        ref RectF layoutRect, IntPtr stringFormat, IntPtr brush);
}
