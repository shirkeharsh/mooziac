using System.Runtime.InteropServices;

namespace Mooziac.Services.System;

/// <summary>
/// Subclasses a Win32 HWND via ComCtl32 SetWindowSubclass so Mooziac receives OS messages:
/// WM_HOTKEY, WM_POWERBROADCAST (sleep/wake), WM_WTSSESSION_CHANGE (lock/unlock), WM_MOUSEWHEEL.
/// </summary>
public sealed partial class WindowMessageSink : IDisposable
{
    private const int WM_NCCALCSIZE = 0x0083;
    public const int WM_MOUSEWHEEL = 0x020A;
    private const int WM_SIZING = 0x0214;
    public const int WM_ENTERSIZEMOVE = 0x0231;
    public const int WM_EXITSIZEMOVE = 0x0232;
    public const int WM_POWERBROADCAST = 0x0218;
    public const int PBT_APMSUSPEND = 0x0004;
    public const int PBT_APMRESUMESUSPEND = 0x0007;
    public const int PBT_APMRESUMEAUTOMATIC = 0x0012;
    public const int WM_WTSSESSION_CHANGE = 0x02B1;
    public const int WTS_SESSION_LOCK = 0x7;
    public const int WTS_SESSION_UNLOCK = 0x8;
    public const int WM_HOTKEY = 0x0312;

    private const uint NOTIFY_FOR_THIS_SESSION = 0;
    private const uint MONITOR_DEFAULTTONEAREST = 2;

    private delegate IntPtr SubclassProcDelegate(
        IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData);

    [DllImport("comctl32.dll", SetLastError = true)]
    private static extern bool SetWindowSubclass(
        IntPtr hWnd, SubclassProcDelegate pfnSubclass, UIntPtr uIdSubclass, UIntPtr dwRefData);

    [DllImport("comctl32.dll", SetLastError = true)]
    private static extern bool RemoveWindowSubclass(
        IntPtr hWnd, SubclassProcDelegate pfnSubclass, UIntPtr uIdSubclass);

    [DllImport("comctl32.dll")]
    private static extern IntPtr DefSubclassProc(
        IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsZoomed(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromRect(in NativeRect rect, uint flags);

    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW")]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSRegisterSessionNotification(IntPtr hWnd, uint dwFlags);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSUnRegisterSessionNotification(IntPtr hWnd);

    private readonly IntPtr _hwnd;
    private readonly SubclassProcDelegate _procDelegate;
    private readonly UIntPtr _subclassId = new(0x4D4F4F5Au);
    private readonly bool _keepMaximizedClientInWorkArea;
    private bool _disposed;
    private bool _wasSizing;

    public event Action<int>? HotKeyPressed;
    public event Action? SystemSuspending;
    public event Action? SystemResumed;
    public event Action? SessionLocked;
    public event Action? SessionUnlocked;
    public event Action<int>? MouseWheelScrolled;
    public event Action? SizeMoveEntered;
    public event Action<bool>? SizeMoveExited;

    public WindowMessageSink(IntPtr hwnd, bool keepMaximizedClientInWorkArea = false)
    {
        _hwnd = hwnd;
        _keepMaximizedClientInWorkArea = keepMaximizedClientInWorkArea;
        _procDelegate = WndProc;
        SetWindowSubclass(_hwnd, _procDelegate, _subclassId, UIntPtr.Zero);
        try { WTSRegisterSessionNotification(_hwnd, NOTIFY_FOR_THIS_SESSION); } catch { }
    }

    private IntPtr WndProc(
        IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData)
    {
        switch (uMsg)
        {
            case WM_NCCALCSIZE when _keepMaximizedClientInWorkArea && lParam != IntPtr.Zero && IsZoomed(hWnd):
            {
                // Both forms begin with a RECT. Use the proposed frame to pick the monitor.
                var proposedFrame = Marshal.PtrToStructure<NativeRect>(lParam);
                var result = DefSubclassProc(hWnd, uMsg, wParam, lParam);
                return LimitClientToWorkArea(lParam, proposedFrame) ? IntPtr.Zero : result;
            }

            case WM_HOTKEY:
                HotKeyPressed?.Invoke(wParam.ToInt32());
                break;

            case WM_POWERBROADCAST:
            {
                int evt = wParam.ToInt32();
                if (evt == PBT_APMSUSPEND) SystemSuspending?.Invoke();
                else if (evt is PBT_APMRESUMESUSPEND or PBT_APMRESUMEAUTOMATIC) SystemResumed?.Invoke();
                break;
            }

            case WM_WTSSESSION_CHANGE:
            {
                int evt = wParam.ToInt32();
                if (evt == WTS_SESSION_LOCK) SessionLocked?.Invoke();
                else if (evt == WTS_SESSION_UNLOCK) SessionUnlocked?.Invoke();
                break;
            }

            case WM_MOUSEWHEEL:
            {
                int delta = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
                MouseWheelScrolled?.Invoke(delta);
                break;
            }

            case WM_ENTERSIZEMOVE:
                _wasSizing = false;
                SizeMoveEntered?.Invoke();
                break;

            case WM_SIZING:
                _wasSizing = true;
                break;

            case WM_EXITSIZEMOVE:
                SizeMoveExited?.Invoke(_wasSizing);
                break;
        }

        return DefSubclassProc(hWnd, uMsg, wParam, lParam);
    }

    private static bool LimitClientToWorkArea(IntPtr clientRectAddress, NativeRect proposedFrame)
    {
        var monitor = MonitorFromRect(in proposedFrame, MONITOR_DEFAULTTONEAREST);
        var info = new MonitorInfo { Size = (uint)Marshal.SizeOf<MonitorInfo>() };
        if (monitor == IntPtr.Zero || !GetMonitorInfo(monitor, ref info)) return false;

        var client = Marshal.PtrToStructure<NativeRect>(clientRectAddress);
        var workArea = info.WorkArea;
        if (client.Left >= workArea.Left && client.Top >= workArea.Top &&
            client.Right <= workArea.Right && client.Bottom <= workArea.Bottom)
            return false;

        client.Left = Math.Max(client.Left, workArea.Left);
        client.Top = Math.Max(client.Top, workArea.Top);
        client.Right = Math.Min(client.Right, workArea.Right);
        client.Bottom = Math.Min(client.Bottom, workArea.Bottom);
        if (client.Left >= client.Right || client.Top >= client.Bottom) return false;

        Marshal.StructureToPtr(client, clientRectAddress, fDeleteOld: false);
        return true;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo
    {
        public uint Size;
        public NativeRect MonitorArea;
        public NativeRect WorkArea;
        public uint Flags;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { WTSUnRegisterSessionNotification(_hwnd); } catch { }
        try { RemoveWindowSubclass(_hwnd, _procDelegate, _subclassId); } catch { }
    }
}
