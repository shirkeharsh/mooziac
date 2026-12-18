using System.Runtime.InteropServices;
using Mooziac.Core.Settings;
using Mooziac.Services.Playback;
using Mooziac.Services.System;

namespace Mooziac.Services.Input;

/// <summary>
/// Registers OS-level Windows global hotkeys via RegisterHotKey / WM_HOTKEY.
/// Ctrl+Alt or Ctrl+Shift + Space (Play/Pause), Right (Next/+10s), Left (Prev/-10s), L (Like), T (Clip/Bookmark).
/// Mirrors GlobalHotKeyManager.swift + Windows Ctrl+Shift+T Gamer clip hotkey.
/// </summary>
public sealed partial class GlobalHotKeyManager : IDisposable
{
    private static readonly Lazy<GlobalHotKeyManager> LazyInstance = new(() => new GlobalHotKeyManager());
    public static GlobalHotKeyManager Shared => LazyInstance.Value;

    private const uint MOD_ALT = 0x0001;
    private const uint MOD_CONTROL = 0x0002;
    private const uint MOD_SHIFT = 0x0004;
    private const uint MOD_NOREPEAT = 0x4000;

    private const uint VK_SPACE = 0x20;
    private const uint VK_LEFT = 0x25;
    private const uint VK_RIGHT = 0x27;
    private const uint VK_L = 0x4C;
    private const uint VK_T = 0x54;

    private const int ID_PLAY_PAUSE_ALT = 101;
    private const int ID_PLAY_PAUSE_SHIFT = 102;
    private const int ID_NEXT_ALT = 103;
    private const int ID_NEXT_SHIFT = 104;
    private const int ID_PREV_ALT = 105;
    private const int ID_PREV_SHIFT = 106;
    private const int ID_LIKE_ALT = 107;
    private const int ID_LIKE_SHIFT = 108;
    private const int ID_CLIP_TRACK = 109;

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool UnregisterHotKey(IntPtr hWnd, int id);

    private readonly List<int> _registeredIds = [];
    private IntPtr _hwnd;
    private WindowMessageSink? _sink;

    public event Action? StateChanged;
    public event Action? InstantTrackClipRequested;
    public event Action<string>? YouTubeCommandRequested;

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.GlobalShortcutsEnabled);
        set
        {
            if (IsEnabled == value) return;
            SettingsService.Shared.Update(d => d.GlobalShortcutsEnabled = value);
            if (value) RegisterAll();
            else UnregisterAll();
            StateChanged?.Invoke();
        }
    }

    private GlobalHotKeyManager() { }

    public void AttachSink(IntPtr hwnd, WindowMessageSink sink)
    {
        _hwnd = hwnd;
        _sink = sink;
        _sink.HotKeyPressed += OnHotKeyPressed;
        if (IsEnabled)
            RegisterAll();
    }

    public void StopMonitoring()
    {
        UnregisterAll();
        if (_sink is not null)
            _sink.HotKeyPressed -= OnHotKeyPressed;
        _sink = null;
        _hwnd = IntPtr.Zero;
    }

    private void RegisterAll()
    {
        if (_hwnd == IntPtr.Zero) return;
        UnregisterAll();

        uint ctrlAlt = MOD_CONTROL | MOD_ALT | MOD_NOREPEAT;
        uint ctrlShift = MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT;

        TryRegister(ID_PLAY_PAUSE_ALT, ctrlAlt, VK_SPACE);
        TryRegister(ID_PLAY_PAUSE_SHIFT, ctrlShift, VK_SPACE);
        TryRegister(ID_NEXT_ALT, ctrlAlt, VK_RIGHT);
        TryRegister(ID_NEXT_SHIFT, ctrlShift, VK_RIGHT);
        TryRegister(ID_PREV_ALT, ctrlAlt, VK_LEFT);
        TryRegister(ID_PREV_SHIFT, ctrlShift, VK_LEFT);
        TryRegister(ID_LIKE_ALT, ctrlAlt, VK_L);
        TryRegister(ID_LIKE_SHIFT, ctrlShift, VK_L);
        TryRegister(ID_CLIP_TRACK, ctrlShift, VK_T);
    }

    private void TryRegister(int id, uint mods, uint vk)
    {
        if (RegisterHotKey(_hwnd, id, mods, vk))
            _registeredIds.Add(id);
    }

    private void UnregisterAll()
    {
        if (_hwnd == IntPtr.Zero)
        {
            _registeredIds.Clear();
            return;
        }
        foreach (int id in _registeredIds)
            _ = UnregisterHotKey(_hwnd, id);
        _registeredIds.Clear();
    }

    private void OnHotKeyPressed(int id)
    {
        if (!IsEnabled) return;

        if (id == ID_CLIP_TRACK)
        {
            InstantTrackClipRequested?.Invoke();
            return;
        }

        if (Mooziac.Services.YouTube.VideoPlayerCoordinator.Shared.IsWindowVisible)
        {
            switch (id)
            {
                case ID_PLAY_PAUSE_ALT or ID_PLAY_PAUSE_SHIFT:
                    YouTubeCommandRequested?.Invoke("togglePlayPause");
                    break;
                case ID_NEXT_ALT or ID_NEXT_SHIFT:
                    YouTubeCommandRequested?.Invoke("seek+10");
                    break;
                case ID_PREV_ALT or ID_PREV_SHIFT:
                    YouTubeCommandRequested?.Invoke("seek-10");
                    break;
            }
            return;
        }

        switch (id)
        {
            case ID_PLAY_PAUSE_ALT or ID_PLAY_PAUSE_SHIFT:
                NowPlayingManager.Shared.TogglePlayPause();
                break;
            case ID_NEXT_ALT or ID_NEXT_SHIFT:
                NowPlayingManager.Shared.NextTrack();
                break;
            case ID_PREV_ALT or ID_PREV_SHIFT:
                NowPlayingManager.Shared.PreviousTrack();
                break;
            case ID_LIKE_ALT or ID_LIKE_SHIFT:
                NowPlayingManager.Shared.ToggleLike();
                break;
        }
    }

    public void Dispose() => StopMonitoring();
}
