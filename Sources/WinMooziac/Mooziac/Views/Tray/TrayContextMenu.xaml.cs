using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Mooziac.Core.Services.Scrobbling;
using Mooziac.Core.Settings;
using Mooziac.Services.Account;
using Mooziac.Services.Audio;
using Mooziac.Services.Input;
using Mooziac.Services.Integrations;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;

namespace Mooziac.Views.Tray;

public sealed partial class TrayContextMenu : MenuFlyout
{
    public event Action? ShowPlayerRequested;
    public event Action? OpenMusicRequested;
    public event Action? OpenYouTubeRequested;
    public event Action<bool>? FloatingLyricsToggled;
    public event Action<int>? SleepTimerMinutesRequested;
    public event Action? SleepTimerEndTrackRequested;
    public event Action? SleepTimerCancelRequested;
    public event Action<bool>? PinOnTopToggled;
    public event Action? DockPlayerRequested;
    public event Action<bool>? LaunchAtLoginToggled;
    public event Action<ScrobbleProvider>? ScrobbleConnectRequested;
    public event Action<ScrobbleProvider>? ScrobbleDisconnectRequested;
    public event Action<ScrobbleProvider, bool>? ScrobbleToggled;
    public event Action? GoogleSignInRequested;
    public event Action? ConnectRequested;
    public event Action? SyncRequested;
    private void OnSyncClick(object sender, RoutedEventArgs e) => SyncRequested?.Invoke();
    private void OnAutoSyncClick(object sender, RoutedEventArgs e)
    {
        SettingsService.Shared.Update(d => d.AutoLibrarySync = AutoSyncItem.IsChecked);
        PlaylistSyncManager.Shared.Schedule();
    }
    public event Action? CheckForUpdatesRequested;
    public event Action? AboutRequested;
    public event Action? SupportRequested;
    public event Action? JoinDiscordRequested;
    public event Action? QuitRequested;

    public TrayContextMenu()
    {
        InitializeComponent();
        Opening += OnMenuOpening;
    }

    public Func<bool>? GetIsPinnedOnTop { get; set; }
    public Func<bool>? GetIsDraggedFromDock { get; set; }
    public Func<bool>? GetIsLaunchAtLoginEnabled { get; set; }
    public Func<bool>? GetIsFloatingLyricsEnabled { get; set; }
    public Func<bool>? GetIsUpdateReady { get; set; }

    private void OnMenuOpening(object? sender, object e)
    {
        if (GetIsPinnedOnTop is not null) PinOnTopItem.IsChecked = GetIsPinnedOnTop();
        if (GetIsDraggedFromDock is not null) DockPlayerItem.IsEnabled = GetIsDraggedFromDock();
        if (GetIsLaunchAtLoginEnabled is not null) LaunchAtLoginItem.IsChecked = GetIsLaunchAtLoginEnabled();
        if (GetIsFloatingLyricsEnabled is not null) FloatingLyricsItem.IsChecked = GetIsFloatingLyricsEnabled();
        if (GetIsUpdateReady is not null)
            CheckUpdatesItem.Text = GetIsUpdateReady() ? "Install Update & Restart" : "Check for Updates...";

        // Audio / System / Gamer toggles
        FocusAudioItem.IsChecked = AppVolumeManager.Shared.IsAppVolumeOnly;
        AutoPauseItem.IsChecked = AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled;
        ShortcutsItem.IsChecked = GlobalHotKeyManager.Shared.IsEnabled;
        PreventWakeItem.IsChecked = NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled;
        EdgeScrollItem.IsChecked = EdgeWheelController.Shared.IsRightEdgeEnabled;
        DiscordBrandingHideItem.IsChecked = DiscordRPCManager.Shared.IsBrandingHidden;

        var cfg = SettingsService.Shared.Read(d => (d.GamerLowCpuMode, d.StreamerModeEnabled, d.AutoDuckEnabled, d.AutoUpdateEnabled));
        GamerModeItem.IsChecked = cfg.GamerLowCpuMode;
        StreamerModeItem.IsChecked = cfg.StreamerModeEnabled;
        AutoDuckItem.IsChecked = cfg.AutoDuckEnabled;
        AutoUpdateItem.IsChecked = cfg.AutoUpdateEnabled;

        // Google Account
        string? identity = AccountSessionManager.Shared.DisplayIdentity;
        bool googleSignedIn = LikedSongsManager.Shared.IsSignedIn || !string.IsNullOrEmpty(identity);
        GoogleStatusItem.Text = googleSignedIn
            ? (!string.IsNullOrEmpty(identity) ? $"Google: {identity}" : "Google: Signed In")
            : "Google: Not Signed In";
        GoogleSignInItem.Text = googleSignedIn ? "Manage Google Account…" : "Sign In with Google…";

        var sync = PlaylistSyncManager.Shared;
        SyncItem.Text = sync.IsSyncInProgress ? "Syncing…" : "Sync playlists and likes now";
        SyncItem.IsEnabled = sync.IsSignedIn && !sync.IsSyncInProgress;
        AutoSyncItem.IsEnabled = sync.IsSignedIn;
        AutoSyncItem.IsChecked = sync.Automatic;

        // Last.fm & ListenBrainz
        bool lfmConn = ScrobbleManager.Shared.IsConnected(ScrobbleProvider.LastFm);
        string? lfmUser = ScrobbleManager.Shared.GetUsername(ScrobbleProvider.LastFm);
        LastFmToggleItem.IsChecked = lfmConn && ScrobbleManager.Shared.IsEnabled(ScrobbleProvider.LastFm);
        LastFmStatusItem.Text = lfmConn ? $"Last.fm: Connected{(!string.IsNullOrEmpty(lfmUser) ? $" (@{lfmUser})" : "")}" : "Last.fm: Not Connected";
        LastFmConnectItem.Text = lfmConn ? "Disconnect Last.fm" : "Connect Last.fm…";

        bool lbConn = ScrobbleManager.Shared.IsConnected(ScrobbleProvider.ListenBrainz);
        string? lbUser = ScrobbleManager.Shared.GetUsername(ScrobbleProvider.ListenBrainz);
        ListenBrainzToggleItem.IsChecked = lbConn && ScrobbleManager.Shared.IsEnabled(ScrobbleProvider.ListenBrainz);
        ListenBrainzStatusItem.Text = lbConn ? $"ListenBrainz: Connected{(!string.IsNullOrEmpty(lbUser) ? $" (@{lbUser})" : "")}" : "ListenBrainz: Not Connected";
        ListenBrainzConnectItem.Text = lbConn ? "Disconnect ListenBrainz" : "Connect ListenBrainz…";
    }

    private void OnShowPlayerClick(object sender, RoutedEventArgs e) => ShowPlayerRequested?.Invoke();
    private void OnOpenMusicClick(object sender, RoutedEventArgs e) => OpenMusicRequested?.Invoke();
    private void OnOpenYouTubeClick(object sender, RoutedEventArgs e) => OpenYouTubeRequested?.Invoke();
    private void OnFloatingLyricsClick(object sender, RoutedEventArgs e) => FloatingLyricsToggled?.Invoke(FloatingLyricsItem.IsChecked);

    private void OnLastFmToggleClick(object sender, RoutedEventArgs e) =>
        ScrobbleToggled?.Invoke(ScrobbleProvider.LastFm, LastFmToggleItem.IsChecked);

    private void OnListenBrainzToggleClick(object sender, RoutedEventArgs e) =>
        ScrobbleToggled?.Invoke(ScrobbleProvider.ListenBrainz, ListenBrainzToggleItem.IsChecked);

    private void OnLastFmAccountActionClick(object sender, RoutedEventArgs e)
    {
        if (ScrobbleManager.Shared.IsConnected(ScrobbleProvider.LastFm))
            ScrobbleDisconnectRequested?.Invoke(ScrobbleProvider.LastFm);
        else
            ScrobbleConnectRequested?.Invoke(ScrobbleProvider.LastFm);
    }

    private void OnListenBrainzAccountActionClick(object sender, RoutedEventArgs e)
    {
        if (ScrobbleManager.Shared.IsConnected(ScrobbleProvider.ListenBrainz))
            ScrobbleDisconnectRequested?.Invoke(ScrobbleProvider.ListenBrainz);
        else
            ScrobbleConnectRequested?.Invoke(ScrobbleProvider.ListenBrainz);
    }

    private void OnFocusAudioClick(object sender, RoutedEventArgs e) =>
        AppVolumeManager.Shared.IsAppVolumeOnly = FocusAudioItem.IsChecked;

    private void OnAutoPauseClick(object sender, RoutedEventArgs e) =>
        AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled = AutoPauseItem.IsChecked;

    private void OnShortcutsClick(object sender, RoutedEventArgs e) =>
        GlobalHotKeyManager.Shared.IsEnabled = ShortcutsItem.IsChecked;

    private void OnConnectClick(object sender, RoutedEventArgs e) => ConnectRequested?.Invoke();

    private void OnCastClick(object sender, RoutedEventArgs e) =>
        new Mooziac.Views.Windows.MooziacCastWindow().Activate();

    private void OnPreventWakeClick(object sender, RoutedEventArgs e) =>
        NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled = PreventWakeItem.IsChecked;

    private void OnEdgeScrollClick(object sender, RoutedEventArgs e) =>
        EdgeWheelController.Shared.IsRightEdgeEnabled = EdgeScrollItem.IsChecked;

    private void OnDiscordBrandingHideClick(object sender, RoutedEventArgs e) =>
        DiscordRPCManager.Shared.IsBrandingHidden = DiscordBrandingHideItem.IsChecked;

    private void OnGamerModeClick(object sender, RoutedEventArgs e) =>
        SettingsService.Shared.Update(d => d.GamerLowCpuMode = GamerModeItem.IsChecked, "gamerLowCpuMode");

    private void OnStreamerModeClick(object sender, RoutedEventArgs e) =>
        SettingsService.Shared.Update(d => d.StreamerModeEnabled = StreamerModeItem.IsChecked);

    private void OnAutoDuckClick(object sender, RoutedEventArgs e) =>
        SettingsService.Shared.Update(d => d.AutoDuckEnabled = AutoDuckItem.IsChecked);

    private void OnAutoUpdateClick(object sender, RoutedEventArgs e) =>
        SettingsService.Shared.Update(d => d.AutoUpdateEnabled = AutoUpdateItem.IsChecked, "autoUpdateEnabled");

    private void OnGoogleSignInClick(object sender, RoutedEventArgs e) => GoogleSignInRequested?.Invoke();

    private void OnSleep15Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(15);
    private void OnSleep30Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(30);
    private void OnSleep60Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(60);
    private void OnSleepTrackEndClick(object sender, RoutedEventArgs e) => SleepTimerEndTrackRequested?.Invoke();
    private void OnSleepCancelClick(object sender, RoutedEventArgs e) => SleepTimerCancelRequested?.Invoke();
    private void OnPinOnTopClick(object sender, RoutedEventArgs e) => PinOnTopToggled?.Invoke(PinOnTopItem.IsChecked);
    private void OnDockPlayerClick(object sender, RoutedEventArgs e) => DockPlayerRequested?.Invoke();
    private void OnLaunchAtLoginClick(object sender, RoutedEventArgs e) => LaunchAtLoginToggled?.Invoke(LaunchAtLoginItem.IsChecked);
    private void OnCheckUpdatesClick(object sender, RoutedEventArgs e) => CheckForUpdatesRequested?.Invoke();
    private void OnAboutClick(object sender, RoutedEventArgs e) => AboutRequested?.Invoke();
    private void OnSupportClick(object sender, RoutedEventArgs e) => SupportRequested?.Invoke();
    private void OnJoinDiscordClick(object sender, RoutedEventArgs e) => JoinDiscordRequested?.Invoke();
    private void OnQuitClick(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();
}
