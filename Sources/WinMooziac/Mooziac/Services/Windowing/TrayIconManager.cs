using System.Diagnostics;
using System.Drawing;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Input;
using H.NotifyIcon;
using Microsoft.UI.Xaml;
using Mooziac.Core.Data;
using Mooziac.Core.Services.Network;
using Mooziac.Services.Library;
using Mooziac.Core.Services.ListenTogether;
using Mooziac.Core.Services.Scrobbling;
using Mooziac.Services.Audio;
using Mooziac.Services.Downloads;
using Mooziac.Services.Gaming;
using Mooziac.Services.Input;
using Mooziac.Services.Integrations;
using Mooziac.Services.Lyrics;
using Mooziac.Services.Playback;
using Mooziac.Services.System;
using Mooziac.Services.YouTube;
using Mooziac.Views.Tray;
using Mooziac.Views.Windows;
using Mooziac.Views.YouTube;
using Windows.Graphics;
using WinRT.Interop;

namespace Mooziac.Services.Windowing;

/// <summary>
/// Manages the system tray TaskbarIcon, right-click TrayContextMenu, and TrayFlyoutWindow lifecycle.
/// Mirrors macOS StatusItemManager.swift.
/// </summary>
public sealed class TrayIconManager : IDisposable
{
    private readonly DisplayManager _displayManager;
    private TaskbarIcon? _taskbarIcon;
    private TrayFlyoutWindow? _flyoutWindow;
    private TrayContextMenu? _contextMenu;
    private Icon? _trayIconHandle;
    private WindowMessageSink? _messageSink;
    private TrayIconScrollHook? _trayScrollHook;
    private bool _isQuitting;

    public TrayIconManager(DisplayManager displayManager)
    {
        _displayManager = displayManager;
    }

    public void Initialize()
    {
        _flyoutWindow = new TrayFlyoutWindow(_displayManager);
        _flyoutWindow.PositionWindow(360, 120);
        _flyoutWindow.QuitRequested += () => _ = QuitAsync();

        var launchAnim = new LaunchAnimationWindow();
        _ = launchAnim.PlayAsync();

        _contextMenu = new TrayContextMenu
        {
            GetIsPinnedOnTop = () => _flyoutWindow.IsPinnedOnTop,
            GetIsDraggedFromDock = () => _flyoutWindow.IsDraggedFromDock,
            GetIsLaunchAtLoginEnabled = () => LaunchAtLoginManager.IsEnabled,
            GetIsFloatingLyricsEnabled = () => FloatingLyricsBarWindow.Shared.IsEnabled,
            GetIsUpdateReady = () => UpdateManager.Shared.Stage == UpdateStage.ReadyToRestart
        };

        _contextMenu.ShowPlayerRequested += ShowFlyout;
        _contextMenu.OpenMusicRequested += () =>
        {
            ShowFlyout();
            _flyoutWindow?.Shell.OpenBrowser();
        };
        _contextMenu.OpenYouTubeRequested += () => YouTubeMainWindow.Shared.ShowAndInitialize();
        _contextMenu.FloatingLyricsToggled += en => FloatingLyricsBarWindow.Shared.IsEnabled = en;
        _contextMenu.SleepTimerMinutesRequested += m => SleepTimerService.Shared.StartMinutes(m);
        _contextMenu.SleepTimerEndTrackRequested += () => SleepTimerService.Shared.StopAfterCurrentTrack();
        _contextMenu.SleepTimerCancelRequested += () => SleepTimerService.Shared.Cancel();
        _contextMenu.PinOnTopToggled += pinned => _flyoutWindow.SetPinnedOnTop(pinned);
        _contextMenu.DockPlayerRequested += () => _flyoutWindow.DockBack();
        _contextMenu.LaunchAtLoginToggled += enabled => LaunchAtLoginManager.SetEnabled(enabled);
        _contextMenu.ScrobbleToggled += (provider, enabled) =>
        {
            if (enabled && !ScrobbleManager.Shared.IsConnected(provider))
            {
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"Connect {provider.GetDisplayName()} first");
                ScrobbleConnectWindow.ShowConnect(provider, msg => FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(msg));
                return;
            }
            ScrobbleManager.Shared.SetEnabled(provider, enabled);
            FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(
                enabled ? $"✓ {provider.GetDisplayName()} Scrobbling: On" : $"{provider.GetDisplayName()} Scrobbling: Off");
        };
        _contextMenu.ScrobbleConnectRequested += provider =>
            ScrobbleConnectWindow.ShowConnect(provider, msg => FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(msg));
        _contextMenu.ScrobbleDisconnectRequested += provider =>
        {
            ScrobbleManager.Shared.Disconnect(provider);
            FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"{provider.GetDisplayName()} disconnected");
        };
        _contextMenu.GoogleSignInRequested += () =>
        {
            ShowFlyout();
            _flyoutWindow?.Shell.OpenGoogleSignIn();
        };
        _contextMenu.SyncRequested += async () =>
        {
            FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("Syncing YouTube Music…");
            var (count, error) = await PlaylistSyncManager.Shared.SyncNowAsync();
            if (!_isQuitting) FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(error is null
                ? $"Synced likes and {count} playlists" : "Sync incomplete. Check sign-in and retry.");
        };
        LikedSongsManager.Shared.SignInStatusChanged += PlaylistSyncManager.Shared.SignInChanged;
        NetworkMonitor.Shared.Reconnected += OnReconnected;
        Core.Services.PlaylistManager.Shared.TracksEdited += PlaylistSyncManager.Shared.Schedule;
        if (LikedSongsManager.Shared.IsSignedIn) PlaylistSyncManager.Shared.Schedule();
        _contextMenu.AboutRequested += () => new RatingPromptWindow().Activate();
        _contextMenu.ConnectRequested += () => MooziacConnectWindow.ShowSingleton();
        _contextMenu.SupportRequested += () =>
        {
            try { Process.Start(new ProcessStartInfo("https://mooziac.pages.dev/support.html") { UseShellExecute = true }); } catch { }
        };
        _contextMenu.JoinDiscordRequested += () => _ = Core.Services.UpdatesAndRatings.DiscordInviteService.Shared.OpenInviteAsync();
        _contextMenu.CheckForUpdatesRequested += () => _ = UpdateManager.Shared.CheckAndStageUpdateAsync(userInitiated: true);
        _contextMenu.QuitRequested += () => _ = QuitAsync();

        _trayIconHandle = LoadTrayIcon();

        _taskbarIcon = new TaskbarIcon
        {
            ToolTipText = "Mooziac Music Player (Scroll to adjust volume)",
            NoLeftClickDelay = true,
            ContextMenuMode = ContextMenuMode.SecondWindow,
            ContextFlyout = _contextMenu,
            LeftClickCommand = new RelayCommand(OnTrayLeftClick)
        };

        if (_trayIconHandle is not null)
        {
            _taskbarIcon.UpdateIcon(_trayIconHandle);
        }

        _taskbarIcon.ForceCreate(enablesEfficiencyMode: false);

        _trayScrollHook = new TrayIconScrollHook(
            _taskbarIcon,
            _flyoutWindow.DispatcherQueue,
            delta => EdgeWheelController.Shared.HandleWheelDelta(delta, fromTrayOrFlyout: true));

        IntPtr flyoutHwnd = WindowNative.GetWindowHandle(_flyoutWindow);
        if (flyoutHwnd != IntPtr.Zero)
        {
            _messageSink = new WindowMessageSink(flyoutHwnd, keepMaximizedClientInWorkArea: true);
            _messageSink.MouseWheelScrolled += delta =>
                EdgeWheelController.Shared.HandleWheelDelta(delta, fromTrayOrFlyout: true);
            _messageSink.SizeMoveEntered += _flyoutWindow.OnWindowMoveOrSizeStarted;
            _messageSink.SizeMoveExited += resized => _flyoutWindow.OnWindowMoveOrSizeEnded(userResized: resized);

            NowPlayingManager.Shared.Initialize(flyoutHwnd, _flyoutWindow.DispatcherQueue, _messageSink);
            GlobalHotKeyManager.Shared.AttachSink(flyoutHwnd, _messageSink);
        }

        DownloadManager.Shared.SyncedLrcFetcherAsync = (a, t, vid) => LyricsManager.Shared.FetchRawSyncedLrcAsync(a, t, vid);
        NowPlayingManager.Shared.PrefetchLyricsRequested += (a, t, dur, tid, vid) => _ = LyricsManager.Shared.PrefetchLyricsAsync(a, t, dur, tid, vid);
        AppVolumeManager.Shared.VolumeOverlayRequested += (pct, appOnly) => FloatingLyricsBarWindow.Shared.ShowVolumeOverlay(pct, appOnly);
        AppVolumeManager.Shared.StatusOverlayRequested += txt => FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(txt);
        AudioRouteMonitor.Shared.DeviceChangedOverlayRequested += txt => FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(txt);
        GlobalHotKeyManager.Shared.YouTubeCommandRequested += cmd =>
        {
            switch (cmd)
            {
                case "togglePlayPause": _ = VideoPlayerCoordinator.Shared.TogglePlayPauseAsync(); break;
                case "seek+10": _ = VideoPlayerCoordinator.Shared.SeekByAsync(10); break;
                case "seek-10": _ = VideoPlayerCoordinator.Shared.SeekByAsync(-10); break;
            }
        };

        DownloadManager.Shared.ResumePendingDownloadsFromDisk();
        DownloadManager.Shared.UpdateHelperIfNeededOnLaunch();

        ScrobbleManager.Shared.Start();
        TrackAndUpNextAlertService.Shared.Start();
        GamerModeService.Shared.Start();
        _ = DiscordRPCManager.Shared;
        _ = ListenTogetherManager.Shared;
        UpdateManager.Shared.RequestGracefulShutdownAsync = QuitAsync;
        _ = Task.Run(async () =>
        {
            await Task.Delay(3500);
            await UpdateManager.Shared.CheckAndStageUpdateAsync(userInitiated: false);
        });
        _ = RatingPromptManager.Shared;
        if (Core.Services.UpdatesAndRatings.DiscordInviteService.Shared.TryConsumeFirstLaunchPopup())
            new DiscordPromptWindow().Activate();
        ChristmasGiftWindow.ShowIfNeeded();
    }

    private void OnTrayLeftClick()
    {
        if (_flyoutWindow is null) return;
        PointInt32? anchor = GetCursorPos(out var pt) ? new PointInt32(pt.X, pt.Y) : null;
        _flyoutWindow.Toggle(anchor);
    }

    public void ShowFlyout() => ShowFlyout(useCursorAnchor: true);

    public void ShowFlyout(bool useCursorAnchor)
    {
        if (_flyoutWindow is null) return;
        PointInt32? anchor = useCursorAnchor && GetCursorPos(out var pt) ? new PointInt32(pt.X, pt.Y) : null;
        _flyoutWindow.ShowAnimated(anchor);
    }

    private void OnReconnected() => _flyoutWindow?.DispatcherQueue.TryEnqueue(PlaylistSyncManager.Shared.Schedule);

    private bool _showingInvite;
    public async void HandleProtocolUri(Uri uri)
    {
        if (_showingInvite || _flyoutWindow is null || uri.Scheme != "mooziac" ||
            ListenTogetherLogic.ExtractInviteLinkInfo(uri.AbsoluteUri) is not { } invite) return;
        _showingInvite = true;
        try
        {
            var jam = ListenTogetherManager.Shared;
            var preview = await jam.FetchRoomPreviewAsync(invite.Code);
            if (_isQuitting) return;
            ShowFlyout();
            if (!Program.ConfirmInvite($"Join Lounge {invite.Code}?",
                ListenTogetherLogic.InviteDescription(invite, preview) + $"\n\nJoin Lounge {invite.Code}?") || _isQuitting) return;
            jam.AcceptPrivacyNotice();
            await jam.JoinRoomAsync(invite.Code);
        }
        catch (Exception ex)
        {
            Program.LogStartup($"Invite failed: {ex.GetType().Name}");
        }
        finally { _showingInvite = false; }
    }

    public async Task QuitAsync()
    {
        if (_isQuitting) return;
        _isQuitting = true;
        LikedSongsManager.Shared.SignInStatusChanged -= PlaylistSyncManager.Shared.SignInChanged;
        NetworkMonitor.Shared.Reconnected -= OnReconnected;
        Core.Services.PlaylistManager.Shared.TracksEdited -= PlaylistSyncManager.Shared.Schedule;

        if (_flyoutWindow is not null)
        {
            var tcs = new TaskCompletionSource();
            _flyoutWindow.HideAnimated(() => tcs.TrySetResult());
            await tcs.Task;
        }

        // 0.22s clean tray fadeout delay parity with StatusItemManager.quitFromMenu
        await Task.Delay(220);

        _trayScrollHook?.Dispose();
        _trayScrollHook = null;

        _taskbarIcon?.Dispose();
        _taskbarIcon = null;

        if (_flyoutWindow is not null)
        {
            _flyoutWindow.SetAllowClose(true);
            _flyoutWindow.Close();
            _flyoutWindow = null;
        }

        GlobalHotKeyManager.Shared.StopMonitoring();
        BackgroundMediaController.Shared.StopMonitoring();
        AudioRouteMonitor.Shared.StopMonitoring();
        ScrobbleManager.Shared.Dispose();
        DiscordRPCManager.Shared.Dispose();
        ListenTogetherManager.Shared.Dispose();
        AutoDuckService.Shared.Dispose();
        _messageSink?.Dispose();
        _messageSink = null;
        NativeAudioPlayer.Shared.Dispose();

        _trayIconHandle?.Dispose();
        _trayIconHandle = null;
        _displayManager.Dispose();

        LocalDatabaseManager.Shared.CheckpointAndClose();
        YouTubeDatabaseManager.Shared.CheckpointAndClose();

        Application.Current.Exit();
    }

    private static Icon? LoadTrayIcon()
    {
        try
        {
            var asm = Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream("Mooziac.Assets.TrayIcon.ico")
                ?? asm.GetManifestResourceStream("Mooziac.Assets.AppIcon.ico");
            if (stream is not null)
            {
                return new Icon(stream);
            }

            var filePath = Path.Combine(AppContext.BaseDirectory, "Assets", "TrayIcon.ico");
            if (File.Exists(filePath))
            {
                return new Icon(filePath);
            }
        }
        catch
        {
            // Fallback handled gracefully
        }

        return null;
    }

    public void Dispose()
    {
        _trayScrollHook?.Dispose();
        _trayScrollHook = null;
        _taskbarIcon?.Dispose();
        _trayIconHandle?.Dispose();
        _displayManager.Dispose();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    private sealed class RelayCommand : ICommand
    {
        private readonly Action _execute;

        public RelayCommand(Action execute) => _execute = execute;

        public event EventHandler? CanExecuteChanged
        {
            add { }
            remove { }
        }

        public bool CanExecute(object? parameter) => true;

        public void Execute(object? parameter) => _execute();
    }
}
