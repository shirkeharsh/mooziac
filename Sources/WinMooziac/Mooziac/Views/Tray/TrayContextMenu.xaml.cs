using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mooziac.Views.Tray;

/// <summary>
/// Slimmed-down Windows tray right-click menu.
/// All preferences, Account/Sync, Scrobbling, EQ, Bridge, Addons, Gamer options, and Connect settings
/// now live inside MooziacHubWindow.
/// </summary>
public sealed partial class TrayContextMenu : MenuFlyout
{
    public event Action? ShowPlayerRequested;
    public event Action? OpenHubRequested;
    public event Action? OpenYouTubeRequested;
    public event Action<int>? SleepTimerMinutesRequested;
    public event Action? SleepTimerEndTrackRequested;
    public event Action? SleepTimerCancelRequested;
    public event Action<bool>? PinOnTopToggled;
    public event Action? DockPlayerRequested;
    public event Action? CheckForUpdatesRequested;
    public event Action? AboutRequested;
    public event Action? SupportRequested;
    public event Action? JoinDiscordRequested;
    public event Action? SubscribeRequested;
    public event Action? QuitRequested;

    public TrayContextMenu()
    {
        InitializeComponent();
        Opening += OnMenuOpening;
    }

    public Func<bool>? GetIsPinnedOnTop { get; set; }
    public Func<bool>? GetIsDraggedFromDock { get; set; }
    public Func<bool>? GetIsUpdateReady { get; set; }

    private void OnMenuOpening(object? sender, object e)
    {
        if (GetIsPinnedOnTop is not null) PinOnTopItem.IsChecked = GetIsPinnedOnTop();
        if (GetIsDraggedFromDock is not null) DockPlayerItem.IsEnabled = GetIsDraggedFromDock();
        if (GetIsUpdateReady is not null)
            CheckUpdatesItem.Text = GetIsUpdateReady() ? "Install Update & Restart" : "Check for Updates...";
    }

    private void OnShowPlayerClick(object sender, RoutedEventArgs e) => ShowPlayerRequested?.Invoke();
    private void OnOpenHubClick(object sender, RoutedEventArgs e) => OpenHubRequested?.Invoke();
    private void OnOpenYouTubeClick(object sender, RoutedEventArgs e) => OpenYouTubeRequested?.Invoke();
    private void OnPinOnTopClick(object sender, RoutedEventArgs e) => PinOnTopToggled?.Invoke(PinOnTopItem.IsChecked);
    private void OnDockPlayerClick(object sender, RoutedEventArgs e) => DockPlayerRequested?.Invoke();
    private void OnSleep15Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(15);
    private void OnSleep30Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(30);
    private void OnSleep60Click(object sender, RoutedEventArgs e) => SleepTimerMinutesRequested?.Invoke(60);
    private void OnSleepTrackEndClick(object sender, RoutedEventArgs e) => SleepTimerEndTrackRequested?.Invoke();
    private void OnSleepCancelClick(object sender, RoutedEventArgs e) => SleepTimerCancelRequested?.Invoke();
    private void OnCheckUpdatesClick(object sender, RoutedEventArgs e) => CheckForUpdatesRequested?.Invoke();
    private void OnAboutClick(object sender, RoutedEventArgs e) => AboutRequested?.Invoke();
    private void OnSupportClick(object sender, RoutedEventArgs e) => SupportRequested?.Invoke();
    private void OnJoinDiscordClick(object sender, RoutedEventArgs e) => JoinDiscordRequested?.Invoke();
    private void OnSubscribeClick(object sender, RoutedEventArgs e) => SubscribeRequested?.Invoke();
    private void OnQuitClick(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();
}
