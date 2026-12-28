using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Mooziac.Controls.Web;
using Mooziac.Services.Bridge;
using Mooziac.Services.Integrations;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Views.Components;
using Mooziac.Views.Libraries;
using Mooziac.Views.Windows;
using Mooziac.Views.YouTube;

namespace Mooziac.Views.Player;

/// <summary>
/// Unified root content view inside TrayFlyoutWindow:
/// hosts DynamicIslandPlayerView, embedded YTM WebView2 Browser (360x650),
/// OfflineLibraryView (380x420), and PlaylistLibraryView (380x420).
/// Mirrors MainViewController.swift.
/// </summary>
public sealed class MainShellView : Grid
{
    public enum ShellMode { Player, Browser, OfflineLibrary, PlaylistLibrary }

    private readonly DynamicIslandPlayerView _playerView;
    private readonly Grid _browserContainer = new();
    private readonly HeaderView _headerView;
    private readonly YTMWebView _ytmWebView;
    private readonly OfflineLibraryView _offlineLibrary;
    private readonly PlaylistLibraryView _playlistLibrary;

    private ShellMode _mode = ShellMode.Player;

    public Func<IntPtr>? GetOwnerWindowHandle
    {
        get => _offlineLibrary.GetOwnerWindowHandle;
        set
        {
            _offlineLibrary.GetOwnerWindowHandle = value;
            _playlistLibrary.GetOwnerWindowHandle = value;
            _playerView.GetOwnerWindowHandle = value;
        }
    }

    public ShellMode CurrentMode => _mode;
    internal FrameworkElement BrowserCaptionRegion => _headerView.CaptionRegion;
    public DynamicIslandPlayerView PlayerView => _playerView;
    public YTMWebView WebView => _ytmWebView;
    public bool IsTextEditing => _playerView.IsTextEditing || _playlistLibrary.IsTextEditing;
    public bool IsWebViewDisplayed => _mode == ShellMode.Browser || _playerView.IsHeroVideoActive;

    public event Action<double, double>? WindowSizeRequested;
    public event Action? QuitRequested;
    public event Action? WebViewVisibilityChanged;

    public MainShellView()
    {
        Program.LogStartup("MainShellView ctor: creating DynamicIslandPlayerView");
        _playerView = new DynamicIslandPlayerView();
        Program.LogStartup("MainShellView ctor: creating HeaderView");
        _headerView = new HeaderView();
        Program.LogStartup("MainShellView ctor: creating YTMWebView");
        _ytmWebView = new YTMWebView();
        Program.LogStartup("MainShellView ctor: creating OfflineLibraryView");
        _offlineLibrary = new OfflineLibraryView();
        Program.LogStartup("MainShellView ctor: creating PlaylistLibraryView");
        _playlistLibrary = new PlaylistLibraryView();
        Program.LogStartup("MainShellView ctor: building layout");

        AppArtworkHelper.Shared.SetUiDispatcher(DispatcherQueue);
        ListenTogetherManager.Shared.AttachUiDispatcher(DispatcherQueue);

        BuildLayout();
        WireEvents();
        SetMode(ShellMode.Player);
        // YTMWebView is NOT initialized at startup (0 MB WebView2 RAM during music playback).
        // Music uses Stream Bridge (InnerTube / Addons / JioSaavn); WebView2 is strictly for one-shot login & YouTube video window.
        Program.LogStartup("MainShellView ctor: completed");
    }

    private void BuildLayout()
    {
        // Background Browser Container (always alive so WebView2 plays continuously even in compact mini-player)
        _browserContainer.CornerRadius = new CornerRadius(22);
        _browserContainer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _browserContainer.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        _headerView.Visibility = Visibility.Collapsed;
        Grid.SetRow(_headerView, 0);
        _browserContainer.Children.Add(_headerView);

        Grid.SetRow(_ytmWebView, 1);
        _browserContainer.Children.Add(_ytmWebView);

        // Backed by TrayFlyoutWindow region clip; always keep YTMWebView permanently inside _browserContainer so WinUI3 never tears down CoreWebView2 surface
        ApplyBrowserContainerPlacement(isBrowser: false);

        Children.Add(_browserContainer);
        Children.Add(_offlineLibrary);
        Children.Add(_playlistLibrary);
        Children.Add(_playerView);
    }

    private void WireEvents()
    {
        NowPlayingManager.Shared.AddObserver(state => DispatcherQueue?.TryEnqueue(() => _playerView.UpdateState(state)));

        _playerView.DesiredSizeChanged += (w, h) =>
        {
            if (_mode == ShellMode.Player)
                WindowSizeRequested?.Invoke(w, h);
        };
        _playerView.BrowserModeRequested += () => SetMode(ShellMode.Browser);
        _playerView.OfflineLibraryRequested += () => SetMode(ShellMode.OfflineLibrary);
        _playerView.PlaylistLibraryRequested += () => SetMode(ShellMode.PlaylistLibrary);
        _playerView.VisualStageActiveChanged += SetVisualStageActive;

        _playerView.Settings.OpenRatingPromptRequested += () => new RatingPromptWindow().Activate();
        _playerView.UpNextPanel.OpenRatingPromptRequested += () => new RatingPromptWindow().Activate();

        _offlineLibrary.CloseRequested += () => SetMode(ShellMode.Player);
        _playlistLibrary.CloseRequested += () => SetMode(ShellMode.Player);

        _headerView.BackRequested += () => { if (_ytmWebView.Core?.CanGoBack == true) _ytmWebView.Core.GoBack(); };
        _headerView.ForwardRequested += () => { if (_ytmWebView.Core?.CanGoForward == true) _ytmWebView.Core.GoForward(); };
        _headerView.ReloadRequested += () => _ytmWebView.Core?.Reload();
        _headerView.HomeRequested += () => _ytmWebView.LoadMusicHome();
        _headerView.AccountRequested += () => _ytmWebView.LoadGoogleSignIn();
        _headerView.PlayerOnlyRequested += () => SetMode(ShellMode.Player);
        _headerView.QuitRequested += () => QuitRequested?.Invoke();

        LikedSongsManager.Shared.SignInStatusChanged += signedIn =>
            DispatcherQueue?.TryEnqueue(() => _headerView.UpdateAccountTint(signedIn));
        _ytmWebView.SizeChanged += (_, _) => { if (IsWebViewDisplayed) WebViewVisibilityChanged?.Invoke(); };
    }

    public void OpenBrowser() => SetMode(ShellMode.Browser);

    public async void OpenGoogleSignIn()
    {
        // Login-only WebView2 capture: opens briefly to capture cookies/SAPISID into DPAPI, then disposes immediately.
        await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync();
    }

    public void SetVisualStageActive(bool active, Grid? targetHost)
    {
        bool showHeroVideo = active && _mode == ShellMode.Player;
        if (showHeroVideo)
        {
            _headerView.Visibility = Visibility.Collapsed;
            Canvas.SetZIndex(_browserContainer, 5);
            _browserContainer.HorizontalAlignment = HorizontalAlignment.Left;
            _browserContainer.VerticalAlignment = VerticalAlignment.Top;
            _browserContainer.Width = 360;
            _browserContainer.Height = DynamicIslandPlayerView.HeroVisualHeight;
            _browserContainer.Margin = new Thickness(0);
            _browserContainer.Opacity = 1.0;
            _browserContainer.IsHitTestVisible = false;

            _ytmWebView.Opacity = 1.0;
            _ytmWebView.IsHitTestVisible = false;
            _ytmWebView.SetCompactModeEnabled(false);
            _ytmWebView.SetDrawerVideoModeEnabled(true);
            _browserContainer.InvalidateMeasure();
            WebViewVisibilityChanged?.Invoke();
        }
        else if (_mode != ShellMode.Browser)
        {
            ApplyBrowserContainerPlacement(isBrowser: false);
            _ytmWebView.Opacity = 1.0;
            _ytmWebView.IsHitTestVisible = false;
            _ytmWebView.SetDrawerVideoModeEnabled(false);
            _ytmWebView.SetCompactModeEnabled(true);
            WebViewVisibilityChanged?.Invoke();
        }
    }

    public void SetMode(ShellMode mode)
    {
        _mode = mode;
        SetVisualStageActive(false, null);
        _playerView.CollapseAll();

        _playerView.Visibility = mode == ShellMode.Player ? Visibility.Visible : Visibility.Collapsed;
        _offlineLibrary.Visibility = mode == ShellMode.OfflineLibrary ? Visibility.Visible : Visibility.Collapsed;
        _playlistLibrary.Visibility = mode == ShellMode.PlaylistLibrary ? Visibility.Visible : Visibility.Collapsed;

        bool isBrowser = mode == ShellMode.Browser;
        _headerView.Visibility = isBrowser ? Visibility.Visible : Visibility.Collapsed;
        ApplyBrowserContainerPlacement(isBrowser);
        _ytmWebView.SetDrawerVideoModeEnabled(false);
        _ytmWebView.SetCompactModeEnabled(!isBrowser);
        _ytmWebView.IsHitTestVisible = isBrowser;

        if (isBrowser)
        {
            if (_ytmWebView.Core is null)
                _ = InitializeWebViewAsync();
            else if (string.IsNullOrEmpty(_ytmWebView.CurrentUrl) ||
                     _ytmWebView.CurrentUrl.Equals("about:blank", StringComparison.OrdinalIgnoreCase))
                _ytmWebView.LoadMusicHome();
            _browserContainer.InvalidateMeasure();
            _ytmWebView.InvalidateMeasure();
        }

        switch (mode)
        {
            case ShellMode.Player:
                WindowSizeRequested?.Invoke(360, DynamicIslandPlayerView.CompactHeight);
                break;
            case ShellMode.Browser:
                WindowSizeRequested?.Invoke(360, 650);
                break;
            case ShellMode.OfflineLibrary:
                _offlineLibrary.RefreshLibrary();
                WindowSizeRequested?.Invoke(380, 420);
                break;
            case ShellMode.PlaylistLibrary:
                _playlistLibrary.Reload();
                WindowSizeRequested?.Invoke(380, 420);
                break;
        }
        WebViewVisibilityChanged?.Invoke();
    }

    private void ApplyBrowserContainerPlacement(bool isBrowser)
    {
        if (isBrowser)
        {
            Canvas.SetZIndex(_browserContainer, 5);
            _browserContainer.CornerRadius = new CornerRadius(0);
            _browserContainer.HorizontalAlignment = HorizontalAlignment.Stretch;
            _browserContainer.VerticalAlignment = VerticalAlignment.Stretch;
            _browserContainer.Width = double.NaN;
            _browserContainer.Height = double.NaN;
            _browserContainer.Margin = new Thickness(0);
            _browserContainer.Opacity = 1.0;
            _browserContainer.IsHitTestVisible = true;
        }
        else
        {
            // Keep full 640x360 desktop viewport off-screen so YTM renders complete queue DOM
            Canvas.SetZIndex(_browserContainer, -1);
            _browserContainer.CornerRadius = new CornerRadius(22);
            _browserContainer.HorizontalAlignment = HorizontalAlignment.Left;
            _browserContainer.VerticalAlignment = VerticalAlignment.Top;
            _browserContainer.Width = 640;
            _browserContainer.Height = 360;
            _browserContainer.Margin = new Thickness(-3200, -3200, 0, 0);
            _browserContainer.Opacity = 0.001;
            _browserContainer.IsHitTestVisible = false;
        }
    }

    private async Task InitializeWebViewAsync()
    {
        await _ytmWebView.InitializeAsync();
        NowPlayingManager.Shared.AttachWebView(_ytmWebView);
    }
}
