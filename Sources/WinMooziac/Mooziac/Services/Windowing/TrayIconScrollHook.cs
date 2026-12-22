using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using H.NotifyIcon;
using Microsoft.UI.Dispatching;

namespace Mooziac.Services.Windowing;

/// <summary>
/// Intercepts WM_MOUSEWHEEL events over the Windows notification-area (system tray) icon
/// using a low-level mouse hook (WH_MOUSE_LL) and Shell_NotifyIconGetRect, since
/// Shell_NotifyIcon does not forward WM_MOUSEWHEEL directly to tray icons.
/// Mirrors macOS StatusItemManager menu bar scroll-to-volume.
/// </summary>
public sealed class TrayIconScrollHook : IDisposable
{
    private const int WH_MOUSE_LL = 14;
    private const int WM_MOUSEWHEEL = 0x020A;

    private static readonly HashSet<string> TaskbarWindowClasses = new(StringComparer.OrdinalIgnoreCase)
    {
        "Shell_TrayWnd",
        "Shell_SecondaryTrayWnd",
        "TrayNotifyWnd",
        "SysPager",
        "ToolbarWindow32",
        "NotifyIconOverflowWindow",
        "TopLevelWindowForOverflowXamlIsland",
        "Windows.UI.Composition.DesktopWindowContentBridge",
        "XamlExplorerHostIslandWindow"
    };

    private delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MSLLHOOKSTRUCT
    {
        public POINT Pt;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public UIntPtr DwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NOTIFYICONIDENTIFIER
    {
        public uint CbSize;
        public IntPtr HWnd;
        public uint UID;
        public Guid GuidItem;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetWindowsHookExW(int idHook, LowLevelMouseProc lpfn, IntPtr hMod, uint dwThreadId);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hhk);

    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr GetModuleHandleW(string? lpModuleName);

    [DllImport("shell32.dll")]
    private static extern int Shell_NotifyIconGetRect(ref NOTIFYICONIDENTIFIER identifier, out RECT iconLocation);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(POINT point);

    [DllImport("user32.dll")]
    private static extern IntPtr GetParent(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassNameW(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    private readonly TaskbarIcon _taskbarIcon;
    private readonly DispatcherQueue _dispatcher;
    private readonly Action<int> _onWheel;
    private readonly LowLevelMouseProc _hookProc; // Keep rooted so GC never collects the delegate
    private IntPtr _hookHandle;
    private Guid _iconGuid;
    private IntPtr _iconHwnd;
    private uint _iconUid;
    private bool _identityResolved;
    private bool _loggedFirstRect;
    private bool _disposed;

    public TrayIconScrollHook(TaskbarIcon taskbarIcon, DispatcherQueue dispatcher, Action<int> onWheel)
    {
        _taskbarIcon = taskbarIcon;
        _dispatcher = dispatcher;
        _onWheel = onWheel;
        _hookProc = HookCallback;

        TryResolveIconIdentity();

        IntPtr hMod = GetModuleHandleW(null);
        _hookHandle = SetWindowsHookExW(WH_MOUSE_LL, _hookProc, hMod, 0);
        if (_hookHandle == IntPtr.Zero)
        {
            Program.LogStartup($"TrayIconScrollHook failed to install (err={Marshal.GetLastWin32Error()})");
        }
        else
        {
            Program.LogStartup($"TrayIconScrollHook installed (guid={_iconGuid}, hwnd=0x{_iconHwnd:X}, uid={_iconUid})");
        }
    }

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        try
        {
            if (nCode >= 0 && wParam == (IntPtr)WM_MOUSEWHEEL && lParam != IntPtr.Zero)
            {
                var info = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
                if (IsPointOverTrayIcon(info.Pt))
                {
                    int delta = (short)((info.MouseData >> 16) & 0xFFFF);
                    if (delta != 0)
                    {
                        _dispatcher.TryEnqueue(() => _onWheel(delta));
                        return (IntPtr)1;
                    }
                }
            }
        }
        catch
        {
            // Never disrupt system mouse input on unexpected hook errors.
        }

        return CallNextHookEx(_hookHandle, nCode, wParam, lParam);
    }

    private bool IsPointOverTrayIcon(POINT pt)
    {
        if (!IsPointOverTaskbarChrome(pt))
            return false;

        if (!_identityResolved && !TryResolveIconIdentity())
            return false;

        if (TryGetIconRect(out RECT rect))
        {
            if (!_loggedFirstRect)
            {
                _loggedFirstRect = true;
                Program.LogStartup($"TrayIconScrollHook rect=({rect.Left},{rect.Top},{rect.Right},{rect.Bottom})");
            }
            return pt.X >= rect.Left && pt.X < rect.Right && pt.Y >= rect.Top && pt.Y < rect.Bottom;
        }

        return false;
    }

    private bool TryGetIconRect(out RECT rect)
    {
        rect = default;
        uint structSize = (uint)Marshal.SizeOf<NOTIFYICONIDENTIFIER>();

        if (_iconGuid != Guid.Empty)
        {
            var byGuid = new NOTIFYICONIDENTIFIER
            {
                CbSize = structSize,
                GuidItem = _iconGuid
            };
            if (Shell_NotifyIconGetRect(ref byGuid, out rect) == 0 && IsValidRect(rect))
                return true;
        }

        if (_iconHwnd != IntPtr.Zero)
        {
            var byHwnd = new NOTIFYICONIDENTIFIER
            {
                CbSize = structSize,
                HWnd = _iconHwnd,
                UID = _iconUid
            };
            if (Shell_NotifyIconGetRect(ref byHwnd, out rect) == 0 && IsValidRect(rect))
                return true;
        }

        // Re-resolve once later in case H.NotifyIcon recreated the underlying icon (e.g. Explorer restart).
        _identityResolved = false;
        return false;
    }

    private static bool IsValidRect(in RECT r) =>
        r.Right > r.Left && r.Bottom > r.Top;

    private static bool IsPointOverTaskbarChrome(POINT pt)
    {
        IntPtr hwnd = WindowFromPoint(pt);
        if (hwnd == IntPtr.Zero) return false;

        var sb = new StringBuilder(128);
        for (int depth = 0; depth < 6 && hwnd != IntPtr.Zero; depth++)
        {
            sb.Clear();
            int len = GetClassNameW(hwnd, sb, sb.Capacity);
            if (len > 0 && TaskbarWindowClasses.Contains(sb.ToString()))
                return true;
            hwnd = GetParent(hwnd);
        }

        return false;
    }

    private bool TryResolveIconIdentity()
    {
        try
        {
            object? trayObj = _taskbarIcon.GetType()
                .GetProperty("TrayIcon", BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance)
                ?.GetValue(_taskbarIcon);

            if (trayObj is null) return false;

            Type trayType = trayObj.GetType();
            const BindingFlags flags = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance;

            object? idVal = trayType.GetProperty("Id", flags)?.GetValue(trayObj);
            if (idVal is Guid g)
                _iconGuid = g;

            // Try common H.NotifyIcon / Core.TrayIcon handle property names.
            object? hwndVal = trayType.GetProperty("WindowHandle", flags)?.GetValue(trayObj)
                ?? trayType.GetProperty("Handle", flags)?.GetValue(trayObj);
            if (hwndVal is IntPtr h && h != IntPtr.Zero)
                _iconHwnd = h;

            if (_iconHwnd == IntPtr.Zero)
            {
                object? msgWin = trayType.GetProperty("MessageWindow", flags)?.GetValue(trayObj)
                    ?? trayType.GetField("_messageWindow", flags)?.GetValue(trayObj);
                if (msgWin is not null)
                {
                    object? mwHandle = msgWin.GetType().GetProperty("Handle", flags)?.GetValue(msgWin)
                        ?? msgWin.GetType().GetProperty("WindowHandle", flags)?.GetValue(msgWin);
                    if (mwHandle is IntPtr mh && mh != IntPtr.Zero)
                        _iconHwnd = mh;
                }
            }

            object? uidVal = trayType.GetProperty("UniqueId", flags)?.GetValue(trayObj)
                ?? trayType.GetProperty("IconId", flags)?.GetValue(trayObj);
            if (uidVal is uint u) _iconUid = u;
            else if (uidVal is int i && i >= 0) _iconUid = (uint)i;

            _identityResolved = _iconGuid != Guid.Empty || _iconHwnd != IntPtr.Zero;
            return _identityResolved;
        }
        catch
        {
            return false;
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_hookHandle != IntPtr.Zero)
        {
            UnhookWindowsHookEx(_hookHandle);
            _hookHandle = IntPtr.Zero;
        }
    }
}
