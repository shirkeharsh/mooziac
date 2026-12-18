using System.Runtime.InteropServices;

namespace Mooziac.Services.System;

/// <summary>
/// Subclasses a Win32 HWND via ComCtl32 SetWindowSubclass so Mooziac receives OS messages:
/// WM_HOTKEY, WM_POWERBROADCAST (sleep/wake), WM_WTSSESSION_CHANGE (lock/unlock), WM_MOUSEWHEEL.
/// </summary>
public sealed partial class WindowMessageSink : IDisposable
{
    public const int WM_MOUSEWHEEL = 0x020A;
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

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSRegisterSessionNotification(IntPtr hWnd, uint dwFlags);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSUnRegisterSessionNotification(IntPtr hWnd);

    private readonly IntPtr _hwnd;
    private readonly SubclassProcDelegate _procDelegate;
    private readonly UIntPtr _subclassId = new(0x4D4F4F5Au);
    private bool _disposed;

    public event Action<int>? HotKeyPressed;
    public event Action? SystemSuspending;
    public event Action? SystemResumed;
    public event Action? SessionLocked;
    public event Action? SessionUnlocked;
    public event Action<int>? MouseWheelScrolled;
    public event Action? SizeMoveExited;

    public WindowMessageSink(IntPtr hwnd)
    {
        _hwnd = hwnd;
        _procDelegate = WndProc;
        SetWindowSubclass(_hwnd, _procDelegate, _subclassId, UIntPtr.Zero);
        try { WTSRegisterSessionNotification(_hwnd, NOTIFY_FOR_THIS_SESSION); } catch { }
    }

    private IntPtr WndProc(
        IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData)
    {
        switch (uMsg)
        {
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

            case WM_EXITSIZEMOVE:
                SizeMoveExited?.Invoke();
                break;
        }

        return DefSubclassProc(hWnd, uMsg, wParam, lParam);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { WTSUnRegisterSessionNotification(_hwnd); } catch { }
        try { RemoveWindowSubclass(_hwnd, _procDelegate, _subclassId); } catch { }
    }
}
