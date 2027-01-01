using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Mooziac.Controls.Custom;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Services.Downloads;
using Mooziac.Services.Trimmer;
using Mooziac.Services.UI;
using Mooziac.Services.Web;
using Mooziac.Services.YouTube;
using Windows.Graphics;
using Windows.UI;
using WinRT.Interop;
using WinUIEx;

namespace Mooziac.Views.YouTube;

/// <summary>
/// Full 1180x700 YouTube 4K WebView2 Window supporting:
/// 360x202.5 miniplayer toggle, Always-on-Top PiP with opacity slider & click-through,
/// Cinema Dim, SponsorBlock + colored seekbar, uBlock Origin Lite, RYD, Creator Whitelist,
/// Quality selector (4K/1080p), and Shorts handoff. Mirrors MainVideoWindowController.swift.
/// </summary>
public sealed partial class YouTubeMainWindow : WindowEx
{
    private static readonly Lazy<YouTubeMainWindow> LazyInstance = new(() => new YouTubeMainWindow());
    public static YouTubeMainWindow Shared => LazyInstance.Value;

    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TRANSPARENT = 0x00000020;

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);

    [DllImport("user32.dll")]
    private static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hWnd);

    private readonly WebView2 _webView = new();
    private readonly Grid _cinemaDimOverlay = new();
    private readonly Border _topBar = new();
    private readonly RowDefinition _topBarRow = new() { Height = new GridLength(38) };
    private Grid? _rootGrid;
    private readonly Border _miniFloatingBar = new();
    private readonly TextBlock _qualityBadge = new();
    private readonly Slider _opacitySlider = new();
    private readonly ToggleButton _clickThroughBtn = new();

    private bool _initialized;
    private bool _isMiniplayer;
    private RectInt32 _normalFrame = new(120, 80, 1180, 700);

    private YouTubeMainWindow()
    {
        Title = "Mooziac YouTube";
        IsResizable = true;
        IsMaximizable = true;
        if (AppWindow.Presenter is OverlappedPresenter initialPresenter)
        {
            initialPresenter.IsResizable = true;
            initialPresenter.IsMaximizable = true;
        }
        if (Mooziac.Services.UI.AppFonts.IsWindows11OrGreater)
            SystemBackdrop = new DesktopAcrylicBackdrop();
        AppWindow.Resize(new SizeInt32(1180, 700));
        this.CenterOnScreen();

        BuildLayout();
        ApplyOledOrGlassChrome();
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyOledOrGlassChrome);
        AppWindow.Closing += (_, args) =>
        {
            args.Cancel = true;
            VideoPlayerCoordinator.Shared.IsWindowVisible = false;
            this.Hide();
        };
    }

    private void BuildLayout()
    {
        var root = new Grid
        {
            Background = new SolidColorBrush(Color.FromArgb(255, 18, 16, 26))
        };
        _rootGrid = root;
        root.RowDefinitions.Add(_topBarRow);
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        // Top Bar
        _topBar.Background = new SolidColorBrush(Color.FromArgb(245, 18, 16, 26));
        _topBar.Padding = new Thickness(10, 4, 10, 4);
        var barGrid = new Grid();
        barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        barGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var leftNav = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var backBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE76B", IconFontSize = 12, IconForeground = new SolidColorBrush(Colors.White) };
        backBtn.Click += (_, _) => { if (_webView.CoreWebView2?.CanGoBack == true) _webView.CoreWebView2.GoBack(); };
        var fwdBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE76C", IconFontSize = 12, IconForeground = new SolidColorBrush(Colors.White) };
        fwdBtn.Click += (_, _) => { if (_webView.CoreWebView2?.CanGoForward == true) _webView.CoreWebView2.GoForward(); };
        var reloadBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE72C", IconFontSize = 12, IconForeground = new SolidColorBrush(Colors.White) };
        ToolTipService.SetToolTip(reloadBtn, "Reload");
        reloadBtn.Click += (_, _) => _webView.CoreWebView2?.Reload();
        var homeBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE80F", IconFontSize = 12, IconForeground = new SolidColorBrush(Colors.White) };
        homeBtn.Click += (_, _) => _webView.CoreWebView2?.Navigate("https://www.youtube.com");
        var shortsBtn = new Button { Content = "Shorts", FontSize = 11, Padding = new Thickness(8, 2, 8, 2) };
        shortsBtn.Click += (_, _) => ShortsWindow.Shared.OpenShorts("https://www.youtube.com/shorts");

        leftNav.Children.Add(backBtn);
        leftNav.Children.Add(fwdBtn);
        leftNav.Children.Add(reloadBtn);
        leftNav.Children.Add(homeBtn);
        leftNav.Children.Add(shortsBtn);
        Grid.SetColumn(leftNav, 0);
        barGrid.Children.Add(leftNav);

        _qualityBadge.Text = "FHD";
        _qualityBadge.FontSize = 11;
        _qualityBadge.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _qualityBadge.Foreground = new SolidColorBrush(Color.FromArgb(255, 102, 184, 255));
        _qualityBadge.HorizontalAlignment = HorizontalAlignment.Center;
        _qualityBadge.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_qualityBadge, 1);
        barGrid.Children.Add(_qualityBadge);

        var rightTools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };

        // Quality selector flyout
        var qBtn = new Button { Content = "Quality", FontSize = 11, Padding = new Thickness(8, 2, 8, 2) };
        var qFlyout = new MenuFlyout();
        foreach (var q in new[] { VideoQuality.Uhd2160, VideoQuality.Qhd1440, VideoQuality.Fhd1080, VideoQuality.Hd720, VideoQuality.Auto })
        {
            var mi = new MenuFlyoutItem { Text = q.GetDisplayName() };
            mi.Click += (_, _) =>
            {
                _ = VideoPlayerCoordinator.Shared.SetQualityAsync(q);
                _qualityBadge.Text = q.GetShortLabel();
            };
            qFlyout.Items.Add(mi);
        }
        qBtn.Flyout = qFlyout;

        // Whitelist Creator toggle
        var whitelistBtn = new Button { Content = "+Whitelist Channel", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
        whitelistBtn.Click += (_, _) =>
        {
            string ch = VideoPlayerCoordinator.Shared.CurrentState.Channel.Trim();
            if (string.IsNullOrEmpty(ch)) return;
            SettingsService.Shared.Update(d =>
            {
                if (!d.YouTube.WhitelistedChannels.Contains(ch, StringComparer.OrdinalIgnoreCase))
                    d.YouTube.WhitelistedChannels.Add(ch);
            });
            Windows.FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"✓ Whitelisted {ch} for Ads");
        };

        // Cinema Dim
        var dimBtn = new ToggleButton { Content = "Dim", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
        dimBtn.Click += (_, _) => _cinemaDimOverlay.Visibility = dimBtn.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;

        // Best Part (Most-Replayed Heatmap jump matching macOS YouTube)
        var bestBtn = new Button { Content = "★ Best", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
        ToolTipService.SetToolTip(bestBtn, "Jump to Most-Replayed Best Part");
        bestBtn.Click += async (_, _) =>
        {
            string vid = VideoPlayerCoordinator.Shared.CurrentState.VideoId;
            if (string.IsNullOrEmpty(vid)) return;
            var markers = await SmartTrimmerCoordinator.Shared.FetchYouTubeHeatmapAsync(vid);
            if (markers.Count > 0)
            {
                var peak = markers.OrderByDescending(m => m.Intensity).First();
                if (_webView.CoreWebView2 is { } core)
                    await core.ExecuteScriptAsync($"var v=document.querySelector('video'); if(v) v.currentTime={peak.Time.ToString(System.Globalization.CultureInfo.InvariantCulture)};");
                Windows.FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("★ Jumped to Best Part");
            }
            else
            {
                Windows.FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("No Most-Replayed data for video");
            }
        };

        // Mute & Subtitles (CC)
        var muteBtn = new ReactiveIconButton { Width = 24, Height = 24, Glyph = "\uE767", IconFontSize = 12, IconForeground = new SolidColorBrush(Colors.White) };
        ToolTipService.SetToolTip(muteBtn, "Mute / Unmute");
        muteBtn.Click += (_, _) => _ = VideoPlayerCoordinator.Shared.ToggleMuteAsync();

        var ccBtn = new Button { Content = "CC", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
        ToolTipService.SetToolTip(ccBtn, "Toggle Captions");
        ccBtn.Click += (_, _) => _ = VideoPlayerCoordinator.Shared.ToggleSubtitlesAsync();

        // PiP Opacity Slider
        _opacitySlider.Width = 60;
        _opacitySlider.Minimum = 30;
        _opacitySlider.Maximum = 100;
        _opacitySlider.Value = 100;
        ToolTipService.SetToolTip(_opacitySlider, "Window / PiP Opacity");
        _opacitySlider.ValueChanged += (_, e) => this.SetWindowOpacity((byte)Math.Clamp(e.NewValue * 2.55, 76, 255));

        // Click-Through toggle (when Miniplayer PiP)
        _clickThroughBtn.Content = "Ghost";
        _clickThroughBtn.FontSize = 10.5;
        _clickThroughBtn.Padding = new Thickness(6, 2, 6, 2);
        ToolTipService.SetToolTip(_clickThroughBtn, "Toggle PiP Mouse Click-Through");
        _clickThroughBtn.Click += (_, _) => ApplyClickThrough(_clickThroughBtn.IsChecked == true);

        // Native Browser Picture-in-Picture + Floating Miniplayer PiP (360x203 Always-on-Top)
        var sysPipBtn = new Button { Content = "Sys PiP", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
        ToolTipService.SetToolTip(sysPipBtn, "Toggle OS Video Picture-in-Picture");
        sysPipBtn.Click += (_, _) => _ = _webView.CoreWebView2?.ExecuteScriptAsync(
            "(function(){if(document.pictureInPictureElement){document.exitPictureInPicture().catch(function(){});return;}var vs=Array.from(document.querySelectorAll('video'));var v=vs.find(function(x){return !x.paused&&x.readyState>=2;})||vs[0];if(!v)return;try{v.disablePictureInPicture=false;v.removeAttribute('disablePictureInPicture');}catch(e){}if(v.requestPictureInPicture)v.requestPictureInPicture().catch(function(){});})();");

        var miniBtn = new Button { Content = "PiP", FontSize = 10.5, Padding = new Thickness(8, 2, 8, 2) };
        ToolTipService.SetToolTip(miniBtn, "Floating Borderless 16:9 Miniplayer PiP");
        miniBtn.Click += (_, _) => ToggleMiniplayer();

        // Download audio button
        var dlBtn = new Button { Content = "Download", FontSize = 10.5, Padding = new Thickness(8, 2, 8, 2) };
        dlBtn.Click += (_, _) =>
        {
            var st = VideoPlayerCoordinator.Shared.CurrentState;
            if (!string.IsNullOrEmpty(st.VideoId))
                DownloadManager.Shared.DownloadTrack(st.VideoId, st.Title, st.Channel);
        };

        rightTools.Children.Add(qBtn);
        rightTools.Children.Add(bestBtn);
        rightTools.Children.Add(muteBtn);
        rightTools.Children.Add(ccBtn);
        rightTools.Children.Add(whitelistBtn);
        rightTools.Children.Add(dimBtn);
        rightTools.Children.Add(_opacitySlider);
        rightTools.Children.Add(_clickThroughBtn);
        rightTools.Children.Add(sysPipBtn);
        rightTools.Children.Add(miniBtn);
        rightTools.Children.Add(dlBtn);
        Grid.SetColumn(rightTools, 2);
        barGrid.Children.Add(rightTools);

        _topBar.Child = barGrid;
        Grid.SetRow(_topBar, 0);
        root.Children.Add(_topBar);

        var webHost = new Grid();
        webHost.Children.Add(_webView);

        _cinemaDimOverlay.Background = new SolidColorBrush(Color.FromArgb(145, 0, 0, 0));
        _cinemaDimOverlay.Visibility = Visibility.Collapsed;
        _cinemaDimOverlay.IsHitTestVisible = false;
        webHost.Children.Add(_cinemaDimOverlay);

        // Floating Miniplayer PiP hover controls (Expand + Close) matching MainVideoWindowController.swift
        _miniFloatingBar.HorizontalAlignment = HorizontalAlignment.Right;
        _miniFloatingBar.VerticalAlignment = VerticalAlignment.Top;
        _miniFloatingBar.Margin = new Thickness(0, 8, 8, 0);
        _miniFloatingBar.Padding = new Thickness(4, 2, 4, 2);
        _miniFloatingBar.CornerRadius = new CornerRadius(12);
        _miniFloatingBar.Background = new SolidColorBrush(Color.FromArgb(205, 16, 16, 22));
        _miniFloatingBar.BorderThickness = new Thickness(1);
        _miniFloatingBar.BorderBrush = new SolidColorBrush(Color.FromArgb(65, 255, 255, 255));
        _miniFloatingBar.Visibility = Visibility.Collapsed;

        var miniBtns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        var expandMiniBtn = new ReactiveIconButton { Width = 22, Height = 22, Glyph = "\uE740", IconFontSize = 11, IconForeground = new SolidColorBrush(Colors.White) };
        ToolTipService.SetToolTip(expandMiniBtn, "Return to Full Player");
        expandMiniBtn.Click += (_, _) => { if (_isMiniplayer) ToggleMiniplayer(); };
        var closeMiniBtn = new ReactiveIconButton { Width = 22, Height = 22, Glyph = "\uE711", IconFontSize = 11, IconForeground = new SolidColorBrush(Colors.White) };
        ToolTipService.SetToolTip(closeMiniBtn, "Close PiP Window");
        closeMiniBtn.Click += (_, _) =>
        {
            if (_isMiniplayer) ToggleMiniplayer();
            VideoPlayerCoordinator.Shared.IsWindowVisible = false;
            this.Hide();
        };
        miniBtns.Children.Add(expandMiniBtn);
        miniBtns.Children.Add(closeMiniBtn);
        _miniFloatingBar.Child = miniBtns;
        webHost.Children.Add(_miniFloatingBar);

        Grid.SetRow(webHost, 1);
        root.Children.Add(webHost);
        Content = root;
        UiCursorHelper.InstallAutoHandCursor(root);
    }

    public async void ShowAndInitialize(string? initialUrl = null)
    {
        VideoPlayerCoordinator.Shared.IsWindowVisible = true;
        this.Show();
        this.Activate();

        if (!_initialized)
        {
            _initialized = true;
            await InitializeWebViewAsync(initialUrl ?? "https://www.youtube.com");
        }
        else if (!string.IsNullOrEmpty(initialUrl))
        {
            _webView.CoreWebView2?.Navigate(initialUrl);
        }
    }

    private async Task InitializeWebViewAsync(string url)
    {
        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _)) return;
        var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
        await _webView.EnsureCoreWebView2Async(env);

        var core = _webView.CoreWebView2;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        core.NavigationCompleted += (_, _) => DispatcherQueue?.TryEnqueue(ApplyOledOrGlassChrome);
        VideoPlayerCoordinator.Shared.EvaluateJsAsync = async js => await core.ExecuteScriptAsync(js);

        await WebExtensionManager.Shared.EnsureAndAttachAsync(core);

        var ytCfg = SettingsService.Shared.Read(d => d.YouTube);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BeforeUnloadShieldScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BuildAdShieldScript(ytCfg.AdBlockEnabled));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildMiniEmbedCssScript());
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildBridgeShimAndObserver(ytCfg.HideShorts));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildAdBlockerAndWhitelistScript(ytCfg.AdBlockEnabled, ytCfg.WhitelistedChannels));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildSponsorBlockScript(ytCfg.SponsorBlockEnabled));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildReturnYouTubeDislikeScript(ytCfg.RydEnabled));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildQualityControlScript(ytCfg.PreferredQuality));

        core.ScriptDialogOpening += (_, args) =>
        {
            if (args.Kind == CoreWebView2ScriptDialogKind.Beforeunload ||
                args.Kind == CoreWebView2ScriptDialogKind.Confirm)
            {
                args.Accept();
            }
        };

        core.WebMessageReceived += (_, args) =>
        {
            try
            {
                using var doc = JsonDocument.Parse(args.WebMessageAsJson);
                if (doc.RootElement.TryGetProperty("payload", out var payload))
                    VideoPlayerCoordinator.Shared.HandleBridgeMessage(payload);
            }
            catch { }
        };

        core.NavigationStarting += (_, args) =>
        {
            if (args.Uri.Contains("youtube.com/shorts/", StringComparison.OrdinalIgnoreCase))
            {
                args.Cancel = true;
                ShortsWindow.Shared.OpenShorts(args.Uri);
            }
        };

        core.Navigate(url);
    }

    private void ToggleMiniplayer()
    {
        _isMiniplayer = !_isMiniplayer;
        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        double scale = hwnd != IntPtr.Zero ? Math.Max(1.0, GetDpiForWindow(hwnd) / 96.0) : 1.0;

        if (_isMiniplayer)
        {
            _normalFrame = new RectInt32(AppWindow.Position.X, AppWindow.Position.Y, AppWindow.Size.Width, AppWindow.Size.Height);
            _topBarRow.Height = new GridLength(0);
            _topBar.Visibility = Visibility.Collapsed;
            _miniFloatingBar.Visibility = Visibility.Visible;

            if (AppWindow.Presenter is OverlappedPresenter presenter)
            {
                presenter.SetBorderAndTitleBar(false, false);
                presenter.IsResizable = false;
            }
            this.IsAlwaysOnTop = true;

            var work = DisplayArea.Primary.WorkArea;
            int w = (int)Math.Round(360 * scale);
            int h = (int)Math.Round(203 * scale);
            AppWindow.MoveAndResize(new RectInt32(work.X + work.Width - w - 20, work.Y + work.Height - h - 20, w, h));

            if (hwnd != IntPtr.Zero)
            {
                if (Mooziac.Services.UI.AppFonts.IsWindows11OrGreater)
                {
                    _ = SetWindowRgn(hwnd, IntPtr.Zero, true);
                    int round = 2; // DWMWCP_ROUND (hardware anti-aliased rounded corners)
                    _ = DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref round, sizeof(int));
                }
                else
                {
                    int diam = (int)Math.Round(28 * scale);
                    _ = SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, w + 1, h + 1, diam, diam), true);
                }
            }
            _ = _webView.CoreWebView2?.ExecuteScriptAsync("document.documentElement.classList.add('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));");
        }
        else
        {
            ApplyClickThrough(false);
            _clickThroughBtn.IsChecked = false;
            _topBarRow.Height = new GridLength(38);
            _topBar.Visibility = Visibility.Visible;
            _miniFloatingBar.Visibility = Visibility.Collapsed;
            if (hwnd != IntPtr.Zero)
            {
                _ = SetWindowRgn(hwnd, IntPtr.Zero, true);
                if (Mooziac.Services.UI.AppFonts.IsWindows11OrGreater)
                {
                    int def = 0; // DWMWCP_DEFAULT
                    _ = DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref def, sizeof(int));
                }
            }

            if (AppWindow.Presenter is OverlappedPresenter presenter)
            {
                presenter.IsResizable = true;
                presenter.SetBorderAndTitleBar(true, true);
            }
            this.IsAlwaysOnTop = false;
            AppWindow.MoveAndResize(_normalFrame);
            _ = _webView.CoreWebView2?.ExecuteScriptAsync("document.documentElement.classList.remove('mooziac-mini-embed'); window.dispatchEvent(new Event('resize'));");
        }
    }

    private void ApplyOledOrGlassChrome()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;
        if (_rootGrid is not null)
        {
            _rootGrid.Background = new SolidColorBrush(isOled
                ? Color.FromArgb(255, 0, 0, 0)
                : Color.FromArgb(255, 18, 16, 26));
        }
        _topBar.Background = new SolidColorBrush(isOled
            ? Color.FromArgb(255, 0, 0, 0)
            : Color.FromArgb(245, 18, 16, 26));
        _topBar.BorderThickness = isOled ? new Thickness(0, 0, 0, 1) : new Thickness(0);
        _topBar.BorderBrush = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255));
        _miniFloatingBar.Background = new SolidColorBrush(isOled
            ? Color.FromArgb(255, 0, 0, 0)
            : Color.FromArgb(205, 16, 16, 22));
        _miniFloatingBar.BorderBrush = new SolidColorBrush(isOled
            ? Color.FromArgb(26, 255, 255, 255)
            : Color.FromArgb(65, 255, 255, 255));

        if (_webView.CoreWebView2 is { } core)
        {
            string css = isOled
                ? "html,body,ytd-app,ytd-masthead,#content,#page-manager,#guide-content,ytd-watch-flexy,ytd-playlist-panel-renderer,#items.ytd-playlist-panel-renderer{background:#000000!important;background-color:#000000!important;}"
                : "";
            string js = isOled
                ? $"(function(){{let s=document.getElementById('mooziac-oled-css');if(!s){{s=document.createElement('style');s.id='mooziac-oled-css';document.head.appendChild(s);}}s.textContent={JsonSerializer.Serialize(css)};}})();"
                : "document.getElementById('mooziac-oled-css')?.remove();";
            _ = core.ExecuteScriptAsync(js);
        }
    }

    private void ApplyClickThrough(bool enable)
    {
        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        if (hwnd == IntPtr.Zero) return;
        int ex = GetWindowLong(hwnd, GWL_EXSTYLE);
        SetWindowLong(hwnd, GWL_EXSTYLE, enable ? (ex | WS_EX_TRANSPARENT) : (ex & ~WS_EX_TRANSPARENT));
    }
}
