using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Services.Scrobbling;
using Mooziac.Core.Settings;
using Mooziac.Services.Account;
using Mooziac.Services.Audio;
using Mooziac.Services.Bridge;
using Mooziac.Services.Connect;
using Mooziac.Services.Downloads;
using Mooziac.Services.Input;
using Mooziac.Services.Integrations;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.System;
using Mooziac.Services.UI;
using Mooziac.Controls.Custom;
using Mooziac.Views.Components;
using Mooziac.Views.YouTube;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Full macOS-parity standalone Liquid Glass / OLED Black (#000000) Mooziac Hub window
/// mirroring LiquidGlassDockWindowController.swift:
/// - Exact GlassPalette tokens (contrast-safe >= 4.2:1)
/// - 5 Tabs: Home, Playlists, Downloads, Settings (10 colored squircle categories + fuzzy keyword search), Quick Apps
/// - Live NowPlayingSourceBadge (full source + quality + cache detail pill)
/// - Async deduped artwork thumbnails via AppArtworkHelper
/// - Zero YTMusic WebView (WebView2 strictly for one-shot login capture & YouTube Video Mode)
/// </summary>
public sealed class MooziacHubWindow : WindowEx
{
    public enum HubTab { Home, Playlists, Downloads, Settings, QuickApps }

    private enum SettingsCategory
    {
        Account, Audio, Video, Lyrics, Appearance, Privacy, Shortcuts, Gestures, Library, Updates
    }

    private sealed record GlassTokens(
        bool IsLight,
        bool IsOled,
        Color CanvasBg,
        Color SidebarBg,
        Color CardBg,
        Color PillBg,
        Color SelectedBg,
        Color Divider,
        Color TextPrimary,
        Color TextSecondary,
        Color TextTertiary,
        Color Accent);

    private sealed record SettingEntry(
        SettingsCategory Category,
        string SectionTitle,
        string Title,
        string Subtitle,
        string Keywords,
        Func<FrameworkElement> MakeView);

    private static MooziacHubWindow? _instance;

    public static void ShowInstance()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new MooziacHubWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private readonly Grid _root = new();
    private readonly Border _sidebar = new();
    private readonly Border _mainPane = new();
    private readonly TextBlock _headerTitle = new() { FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.Bold };
    private readonly TextBlock _headerSubtitle = new() { FontSize = 11.5 };
    private readonly TextBox _searchBox = new() { Width = 280, VerticalAlignment = VerticalAlignment.Center };
    private readonly ScrollViewer _mainScroll = new();
    private readonly StackPanel _mainContent = new() { Spacing = 12, Padding = new Thickness(24, 10, 24, 24) };
    private readonly Dictionary<HubTab, Button> _navButtons = [];
    private readonly TextBlock _loginStatusTb = new();
    private readonly Button _loginBtn = new();
    private readonly TextBlock _nowPlayingTitle = new() { FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly TextBlock _nowPlayingArtist = new() { FontSize = 10, TextTrimming = TextTrimming.CharacterEllipsis };

    private HubTab _activeTab = HubTab.Home;
    private SettingsCategory? _selectedCategory;
    private string _searchQuery = "";
    private string _lastHomeQuery = "Trending songs";
    private int _searchGen;
    private GlassTokens _tokens;

    private MooziacHubWindow()
    {
        Title = "Mooziac Hub";
        IsResizable = true;
        IsMaximizable = true;
        MinWidth = 780;
        MinHeight = 560;
        AppWindow.Resize(new SizeInt32(1100, 720));
        this.CenterOnScreen();

        _tokens = ComputeTokens(ArtworkThemeManager.Shared.GetCurrentPalette());
        BuildShell();
        ApplyTheme();

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(() =>
        {
            _tokens = ComputeTokens(ArtworkThemeManager.Shared.GetCurrentPalette());
            ApplyTheme();
            RenderActiveView();
        });
        NowPlayingManager.Shared.StateChanged += st => DispatcherQueue?.TryEnqueue(() =>
        {
            _nowPlayingTitle.Text = string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title;
            _nowPlayingArtist.Text = st.Artist ?? "";
        });

        RenderActiveView();
    }

    private static GlassTokens ComputeTokens(ResolvedThemePalette p)
    {
        if (p.Design == PlayerDesign.DarkMode)
        {
            return new GlassTokens(
                IsLight: false,
                IsOled: true,
                CanvasBg: Color.FromArgb(255, 0, 0, 0),
                SidebarBg: Color.FromArgb(255, 9, 9, 12),
                CardBg: Color.FromArgb(255, 16, 16, 20),
                PillBg: Color.FromArgb(30, 255, 255, 255),
                SelectedBg: Color.FromArgb(42, 255, 255, 255),
                Divider: Color.FromArgb(28, 255, 255, 255),
                TextPrimary: Colors.White,
                TextSecondary: Color.FromArgb(184, 255, 255, 255),
                TextTertiary: Color.FromArgb(128, 255, 255, 255),
                Accent: Colors.White);
        }
        if (p.IsLightSurface)
        {
            return new GlassTokens(
                IsLight: true,
                IsOled: false,
                CanvasBg: Color.FromArgb(255, 231, 236, 233),
                SidebarBg: Color.FromArgb(245, 239, 242, 240),
                CardBg: Color.FromArgb(255, 247, 249, 248),
                PillBg: Color.FromArgb(20, 0, 0, 0),
                SelectedBg: Color.FromArgb(30, 0, 0, 0),
                Divider: Color.FromArgb(26, 0, 0, 0),
                TextPrimary: Color.FromArgb(255, 10, 10, 10),
                TextSecondary: Color.FromArgb(255, 57, 62, 64),
                TextTertiary: Color.FromArgb(255, 80, 86, 89),
                Accent: Color.FromArgb(255, 10, 10, 10));
        }
        return new GlassTokens(
            IsLight: false,
            IsOled: false,
            CanvasBg: Color.FromArgb(255, p.BackgroundColor.R, p.BackgroundColor.G, p.BackgroundColor.B),
            SidebarBg: Color.FromArgb(240, 16, 17, 24),
            CardBg: Color.FromArgb(22, 255, 255, 255),
            PillBg: Color.FromArgb(30, 255, 255, 255),
            SelectedBg: Color.FromArgb(46, 255, 255, 255),
            Divider: Color.FromArgb(30, 255, 255, 255),
            TextPrimary: Colors.White,
            TextSecondary: Color.FromArgb(196, 255, 255, 255),
            TextTertiary: Color.FromArgb(136, 255, 255, 255),
            Accent: p.AccentColor);
    }

    private void BuildShell()
    {
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(258) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // Sidebar (matching macOS 258px width)
        var sideGrid = new Grid { Padding = new Thickness(16, 18, 16, 16), RowSpacing = 12 };
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // brand
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // account
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // nav
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // live source card

        var brandRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(4, 0, 0, 4) };
        var brandLogoPath = AppArtworkHelper.EnsureAssetFile("MenuBarIcon.png") ?? AppArtworkHelper.EnsureAssetFile("MOOZIAC_transparent.png");
        if (!string.IsNullOrEmpty(brandLogoPath))
        {
            brandRow.Children.Add(new Image
            {
                Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(brandLogoPath)),
                Width = 18,
                Height = 18,
                Stretch = Stretch.Uniform,
                VerticalAlignment = VerticalAlignment.Center
            });
        }
        brandRow.Children.Add(new TextBlock { Text = "Mooziac", FontSize = 18, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = -20, VerticalAlignment = VerticalAlignment.Center });
        Grid.SetRow(brandRow, 0);
        sideGrid.Children.Add(brandRow);

        // Login-only WebView2 account card
        var accountCard = new Border { CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Padding = new Thickness(12, 10, 12, 10) };
        var accStack = new StackPanel { Spacing = 5 };
        accStack.Children.Add(new TextBlock { Text = "YouTube Music Account", FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        _loginStatusTb.FontSize = 10;
        _loginStatusTb.TextWrapping = TextWrapping.Wrap;
        RefreshLoginStatus();
        _loginBtn.Content = WebViewTokenBridge.Shared.HasValidAuth ? "Re-authenticate" : "Sign In (Once)";
        _loginBtn.HorizontalAlignment = HorizontalAlignment.Stretch;
        _loginBtn.Padding = new Thickness(8, 4, 8, 4);
        _loginBtn.FontSize = 11;
        _loginBtn.Click += async (_, _) =>
        {
            _loginBtn.IsEnabled = false;
            try
            {
                await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync();
                RefreshLoginStatus();
            }
            finally { _loginBtn.IsEnabled = true; }
        };
        accStack.Children.Add(_loginStatusTb);
        accStack.Children.Add(_loginBtn);
        accountCard.Child = accStack;
        accountCard.Tag = "card";
        Grid.SetRow(accountCard, 1);
        sideGrid.Children.Add(accountCard);

        // 5 Exact macOS Tabs
        var navStack = new StackPanel { Spacing = 3 };
        AddNavButton(navStack, HubTab.Home, "Home", "\uE80F");
        AddNavButton(navStack, HubTab.Playlists, "Playlists", "\uE8FD");
        AddNavButton(navStack, HubTab.Downloads, "Downloads", "\uE896");
        AddNavButton(navStack, HubTab.Settings, "Settings", "\uE713");
        AddNavButton(navStack, HubTab.QuickApps, "Quick Apps", "\uF0E2");

        // Exact macOS Sidebar Quick Actions (History, YouTube, Equalizer, Support, Quit Mooziac)
        AddSidebarAction(navStack, "History", "\uE81C", null, ShowHistoryView);
        AddSidebarAction(navStack, "YouTube", "\uE714", null, () => YouTubeMainWindow.Shared.ShowAndInitialize());
        AddSidebarAction(navStack, "Equalizer", "\uE9E9", null, ShowEqualizerView);
        AddSidebarAction(navStack, "Support", "\uE897", null, () => OpenUrl("https://mooziac.pages.dev/support"));
        AddSidebarAction(navStack, "Quit Mooziac", "\uE7E8", Color.FromArgb(255, 255, 92, 97), () => Application.Current.Exit());

        Grid.SetRow(navStack, 2);
        sideGrid.Children.Add(navStack);

        // Live Source & Quality Badge Card at bottom of sidebar
        var liveCard = new Border { CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Padding = new Thickness(12, 10, 12, 10) };
        var liveStack = new StackPanel { Spacing = 5 };
        liveStack.Children.Add(new TextBlock { Text = "ACTIVE STREAM SOURCE", FontSize = 9, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = 60, Opacity = 0.65 });
        liveStack.Children.Add(new NowPlayingSourceBadge(showDetail: true));
        var stInit = NowPlayingManager.Shared.CurrentState;
        _nowPlayingTitle.Text = string.IsNullOrWhiteSpace(stInit.Title) ? "Not Playing" : stInit.Title;
        _nowPlayingArtist.Text = stInit.Artist ?? "";
        liveStack.Children.Add(_nowPlayingTitle);
        liveStack.Children.Add(_nowPlayingArtist);
        liveCard.Child = liveStack;
        liveCard.Tag = "card";
        Grid.SetRow(liveCard, 3);
        sideGrid.Children.Add(liveCard);

        _sidebar.BorderThickness = new Thickness(0, 0, 1, 0);
        _sidebar.Child = sideGrid;
        Grid.SetColumn(_sidebar, 0);
        _root.Children.Add(_sidebar);

        // Main Pane (Header + Search + Scrollable Content)
        var mainGrid = new Grid();
        mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        mainGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var headerBar = new Grid { Padding = new Thickness(24, 18, 24, 10), ColumnSpacing = 12 };
        headerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        headerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        headerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var titleStack = new StackPanel { Spacing = 1 };
        titleStack.Children.Add(_headerTitle);
        titleStack.Children.Add(_headerSubtitle);
        Grid.SetColumn(titleStack, 0);
        headerBar.Children.Add(titleStack);

        _searchBox.TextChanged += (_, _) =>
        {
            _searchQuery = _searchBox.Text ?? "";
            if (_activeTab == HubTab.Settings || _activeTab == HubTab.Downloads || _activeTab == HubTab.Playlists)
                RenderActiveView();
        };
        _searchBox.KeyDown += (_, e) =>
        {
            if (e.Key == global::Windows.System.VirtualKey.Enter && _activeTab == HubTab.Home && !string.IsNullOrWhiteSpace(_searchBox.Text))
            {
                _lastHomeQuery = _searchBox.Text.Trim();
                RenderActiveView();
            }
        };
        Grid.SetColumn(_searchBox, 1);
        headerBar.Children.Add(_searchBox);

        var pillRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        pillRow.Children.Add(MakeHeaderIconBtn("\uE72C", "Refresh", () => RenderActiveView()));
        pillRow.Children.Add(MakeHeaderIconBtn("\uE8F2", "Join Discord", () => OpenUrl("https://discord.gg/mooziac")));
        pillRow.Children.Add(MakeHeaderIconBtn("\uE943", "GitHub", () => OpenUrl("https://github.com/shirkeharsh/mooziac")));
        pillRow.Children.Add(MakeHeaderIconBtn("\uE713", "Settings", () => SwitchTab(HubTab.Settings)));
        Grid.SetColumn(pillRow, 2);
        headerBar.Children.Add(pillRow);

        Grid.SetRow(headerBar, 0);
        mainGrid.Children.Add(headerBar);

        _mainScroll.Content = _mainContent;
        Grid.SetRow(_mainScroll, 1);
        mainGrid.Children.Add(_mainScroll);

        _mainPane.Child = mainGrid;
        Grid.SetColumn(_mainPane, 1);
        _root.Children.Add(_mainPane);

        Content = _root;
    }

    private void AddNavButton(StackPanel parent, HubTab tab, string label, string glyph)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        row.Children.Add(new FontIcon { Glyph = glyph, FontSize = 14 });
        row.Children.Add(new TextBlock { Text = label, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center });

        var btn = new Button
        {
            Content = row,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(12, 9, 12, 9),
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(0)
        };
        btn.Click += (_, _) => SwitchTab(tab);
        _navButtons[tab] = btn;
        parent.Children.Add(btn);
    }

    private void AddSidebarAction(StackPanel parent, string label, string glyph, Color? tint, Action onClick)
    {
        var fg = new SolidColorBrush(tint ?? _tokens.TextSecondary);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        row.Children.Add(new FontIcon { Glyph = glyph, FontSize = 13, Foreground = fg });
        row.Children.Add(new TextBlock { Text = label, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.Normal, Foreground = fg, VerticalAlignment = VerticalAlignment.Center });
        var btn = new Button
        {
            Content = row,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(12, 6, 12, 6),
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent)
        };
        btn.Click += (_, _) => onClick();
        parent.Children.Add(btn);
    }

    private void ShowHistoryView()
    {
        _headerTitle.Text = "History";
        _headerSubtitle.Text = "Recently played tracks";
        _mainContent.Children.Clear();
        var items = HistoryManager.Shared.FetchHistory(100);
        if (items.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No listening history yet.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
        }
        else
        {
            for (int i = 0; i < items.Count; i++)
            {
                var h = items[i];
                _mainContent.Children.Add(CreateArtworkTrackRow(i + 1, h.YtVideoId ?? "", h.Title, h.Artist, h.ArtworkUrl, ""));
            }
        }
        AnimateContentEntrance();
    }

    private void ShowEqualizerView()
    {
        _headerTitle.Text = "10-band Equalizer";
        _headerSubtitle.Text = "Parametric peaking EQ & preamp for online and local playback";
        _mainContent.Children.Clear();
        _mainContent.Children.Add(MakeEqualizerInlinePanel());
        AnimateContentEntrance();
    }

    private void SwitchTab(HubTab tab)
    {
        _activeTab = tab;
        if (tab != HubTab.Settings) _selectedCategory = null;
        _searchQuery = "";
        _searchBox.Text = "";
        _searchBox.PlaceholderText = tab switch
        {
            HubTab.Home => "Search InnerTube (Enter)...",
            HubTab.Playlists => "Filter playlists...",
            HubTab.Downloads => "Filter offline tracks...",
            HubTab.Settings => "Search all 10 settings categories...",
            _ => "Search..."
        };
        UpdateNavHighlight();
        RenderActiveView();
    }

    private void RefreshLoginStatus()
    {
        bool ok = WebViewTokenBridge.Shared.HasValidAuth;
        _loginStatusTb.Text = ok
            ? "Signed in (DPAPI encrypted). 0 MB WebView2."
            : "Not signed in. WebView2 runs once, then closes.";
        _loginBtn.Content = ok ? "Re-authenticate" : "Sign In (Once)";
    }

    private void ApplyTheme()
    {
        _root.RequestedTheme = _tokens.IsLight ? ElementTheme.Light : ElementTheme.Dark;
        _root.Background = new SolidColorBrush(_tokens.CanvasBg);
        _mainPane.Background = new SolidColorBrush(_tokens.CanvasBg);
        _sidebar.Background = new SolidColorBrush(_tokens.SidebarBg);
        _sidebar.BorderBrush = new SolidColorBrush(_tokens.Divider);
        _headerTitle.Foreground = new SolidColorBrush(_tokens.TextPrimary);
        _headerSubtitle.Foreground = new SolidColorBrush(_tokens.TextSecondary);
        _nowPlayingTitle.Foreground = new SolidColorBrush(_tokens.TextPrimary);
        _nowPlayingArtist.Foreground = new SolidColorBrush(_tokens.TextSecondary);
        _loginStatusTb.Foreground = new SolidColorBrush(_tokens.TextSecondary);
        if (_sidebar.Child is Grid sg)
        {
            foreach (var child in sg.Children)
            {
                if (child is Border b && Equals(b.Tag, "card"))
                {
                    b.Background = new SolidColorBrush(_tokens.CardBg);
                    b.BorderBrush = new SolidColorBrush(_tokens.Divider);
                }
            }
        }
        UpdateNavHighlight();
    }

    private void UpdateNavHighlight()
    {
        foreach (var (tab, btn) in _navButtons)
        {
            bool active = tab == _activeTab;
            btn.Background = new SolidColorBrush(active ? _tokens.SelectedBg : Colors.Transparent);
            btn.Foreground = new SolidColorBrush(active ? _tokens.TextPrimary : _tokens.TextSecondary);
        }
    }

    private void RenderActiveView()
    {
        _mainContent.Children.Clear();
        switch (_activeTab)
        {
            case HubTab.Home:
                _headerTitle.Text = "Home";
                _headerSubtitle.Text = "Discover music, moods & live InnerTube results (no WebView2)";
                BuildHomeTab();
                break;
            case HubTab.Playlists:
                _headerTitle.Text = "Playlists";
                _headerSubtitle.Text = "Your library, smart mixes & Spotify import";
                BuildPlaylistsTab();
                break;
            case HubTab.Downloads:
                _headerTitle.Text = "Downloads";
                _headerSubtitle.Text = $"Offline library · Cache: {StreamAudioCache.Shared.FormattedSummary}";
                BuildDownloadsTab();
                break;
            case HubTab.Settings:
                _headerTitle.Text = _selectedCategory is { } cat && string.IsNullOrWhiteSpace(_searchQuery)
                    ? CategoryTitle(cat)
                    : "Settings";
                _headerSubtitle.Text = string.IsNullOrWhiteSpace(_searchQuery)
                    ? "Every Mooziac preference in 10 organized categories"
                    : $"Filtering settings for \"{_searchQuery}\"";
                BuildSettingsTab();
                break;
            case HubTab.QuickApps:
                _headerTitle.Text = "Quick Apps";
                _headerSubtitle.Text = "Fast access to YouTube Video Mode, Equalizer, Connect, Cast & tools";
                BuildQuickAppsTab();
                break;
        }
        AnimateContentEntrance();
    }

    private void AnimateContentEntrance()
    {
        try
        {
            var tt = new TranslateTransform { Y = 10 };
            _mainContent.RenderTransform = tt;
            _mainContent.Opacity = 0.0;

            var sb = new Storyboard();
            var fade = new DoubleAnimation { From = 0.0, To = 1.0, Duration = new Duration(TimeSpan.FromMilliseconds(220)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(fade, _mainContent);
            Storyboard.SetTargetProperty(fade, "Opacity");

            var slide = new DoubleAnimation { From = 10.0, To = 0.0, Duration = new Duration(TimeSpan.FromMilliseconds(240)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(slide, tt);
            Storyboard.SetTargetProperty(slide, "Y");

            sb.Children.Add(fade);
            sb.Children.Add(slide);
            sb.Begin();
        }
        catch { _mainContent.Opacity = 1.0; }
    }

    // ─── TAB 1: HOME (InnerTube + Async Rounded Artwork) ───────────────────────
    private void BuildHomeTab()
    {
        var moodRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        foreach (string mood in new[] { "Trending", "Chill", "Lo-Fi", "Workout", "Focus", "Podcasts", "Bollywood" })
        {
            var chip = new Button { Content = mood, CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 5, 12, 5), FontSize = 11.5 };
            chip.Click += (_, _) => { _lastHomeQuery = mood + " music"; _searchBox.Text = _lastHomeQuery; RenderActiveView(); };
            moodRow.Children.Add(chip);
        }
        _mainContent.Children.Add(moodRow);

        var statusTb = new TextBlock { FontSize = 11.5, Foreground = new SolidColorBrush(_tokens.TextTertiary), Text = $"Loading \"{_lastHomeQuery}\"..." };
        var list = new StackPanel { Spacing = 6 };
        _mainContent.Children.Add(statusTb);
        _mainContent.Children.Add(list);

        int gen = ++_searchGen;
        string q = _lastHomeQuery;
        _ = Task.Run(async () =>
        {
            try
            {
                var tracks = await YtmClient.Shared.SearchTracksAsync(q, YtmSearchFilter.Songs, 20).ConfigureAwait(false);
                DispatcherQueue?.TryEnqueue(() =>
                {
                    if (gen != _searchGen || _activeTab != HubTab.Home) return;
                    statusTb.Text = $"{tracks.Count} results for \"{q}\"";
                    list.Children.Clear();
                    for (int i = 0; i < tracks.Count; i++)
                        list.Children.Add(CreateArtworkTrackRow(i + 1, tracks[i].VideoId, tracks[i].Title, tracks[i].Artist, tracks[i].ArtworkUrl, tracks[i].Duration));
                });
            }
            catch (Exception ex)
            {
                DispatcherQueue?.TryEnqueue(() =>
                {
                    if (gen != _searchGen) return;
                    statusTb.Text = $"InnerTube search failed: {ex.Message}";
                });
            }
        });
    }

    private Border CreateArtworkTrackRow(int index, string videoId, string title, string artist, string artworkUrl, string duration)
    {
        var card = MakeCard(new Thickness(10, 8, 12, 8));
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var num = new TextBlock { Text = index.ToString(), FontSize = 11.5, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
        Grid.SetColumn(num, 0);

        var art = CreateRoundedArtworkTile(44, artworkUrl, fallbackVideoId: videoId);
        Grid.SetColumn(art, 1);

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        text.Children.Add(new TextBlock { Text = artist, FontSize = 11, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        Grid.SetColumn(text, 2);

        var durTb = new TextBlock { Text = duration, FontSize = 11, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
        Grid.SetColumn(durTb, 3);

        var playBtn = new Button { Content = "Play", Padding = new Thickness(12, 4, 12, 4), FontSize = 11.5 };
        playBtn.Click += (_, _) => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(videoId, title, artist, artworkUrl, autoplay: true);
        Grid.SetColumn(playBtn, 4);

        var saveBtn = new Button { Content = "Save", Padding = new Thickness(10, 4, 10, 4), FontSize = 11.5 };
        saveBtn.Click += (_, _) => DownloadManager.Shared.DownloadTrack(videoId, title, artist, artworkUrl);
        Grid.SetColumn(saveBtn, 5);

        grid.Children.Add(num);
        grid.Children.Add(art);
        grid.Children.Add(text);
        grid.Children.Add(durTb);
        grid.Children.Add(playBtn);
        grid.Children.Add(saveBtn);
        card.Child = grid;
        return card;
    }

    private Border CreateRoundedArtworkTile(double size, string? urlOrPath, string? localFile = null, string? fallbackVideoId = null)
    {
        var img = new Image { Stretch = Stretch.UniformToFill, Width = size, Height = size };
        var frame = new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new CornerRadius(8),
            Background = new SolidColorBrush(Color.FromArgb(24, 255, 255, 255)),
            Child = img
        };
        UiClipHelper.ApplyRoundedClip(frame, 8f, 8f);
        _ = LoadArtworkIntoImageAsync(img, urlOrPath, localFile, fallbackVideoId);
        return frame;
    }

    private async Task LoadArtworkIntoImageAsync(Image target, string? urlOrPath, string? localFile, string? fallbackVideoId)
    {
        try
        {
            var res = await AppArtworkHelper.Shared.LoadArtworkAsync(urlOrPath, localFile, fallbackVideoId: fallbackVideoId);
            if (!res.IsDefaultPlaceholder && res.ImageSource is not null)
                DispatcherQueue?.TryEnqueue(() => target.Source = res.ImageSource);
        }
        catch { }
    }

    // ─── TAB 2: PLAYLISTS (New Playlist + Spotify Import + Artwork Grid) ───────
    private void BuildPlaylistsTab()
    {
        var toolsCard = MakeCard(new Thickness(14, 12, 14, 12));
        var toolsStack = new StackPanel { Spacing = 10 };

        // Create playlist row
        var createRow = new Grid { ColumnSpacing = 8 };
        createRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        createRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var nameBox = new TextBox { PlaceholderText = "New playlist name..." };
        var createBtn = new Button { Content = "+ New Playlist" };
        createBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(nameBox.Text)) return;
            PlaylistManager.Shared.CreatePlaylist(nameBox.Text.Trim());
            nameBox.Text = "";
            RenderActiveView();
        };
        Grid.SetColumn(nameBox, 0);
        Grid.SetColumn(createBtn, 1);
        createRow.Children.Add(nameBox);
        createRow.Children.Add(createBtn);
        toolsStack.Children.Add(createRow);

        // Spotify import row
        var spRow = new Grid { ColumnSpacing = 8 };
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var spBox = new TextBox { PlaceholderText = "Import public Spotify playlist URL (open.spotify.com/playlist/... or spotify.link/...)" };
        var spBtn = new Button { Content = "Import Spotify" };
        var spStatus = new TextBlock { FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary), TextWrapping = TextWrapping.Wrap };
        spBtn.Click += async (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(spBox.Text)) return;
            spBtn.IsEnabled = false;
            spStatus.Text = "Fetching Spotify playlist...";
            try
            {
                var data = await SpotifyPlaylistImporter.FetchPlaylistAsync(spBox.Text.Trim());
                string? newPlId = PlaylistManager.Shared.CreatePlaylist(data.Name);
                int matched = 0;
                if (!string.IsNullOrEmpty(newPlId))
                {
                    for (int i = 0; i < data.Tracks.Count; i++)
                    {
                        var st = data.Tracks[i];
                        string q = $"{st.Title} {string.Join(' ', st.Artists)}".Trim();
                        spStatus.Text = $"Matching {i + 1}/{data.Tracks.Count}: {st.Title}...";
                        var hit = await YtmClient.Shared.SearchTopTrackAsync(q, YtmSearchFilter.Songs);
                        if (hit is not null)
                        {
                            PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                                Id: Guid.NewGuid().ToString(),
                                PlaylistId: newPlId,
                                SortOrder: matched,
                                RefType: "online",
                                RefId: hit.VideoId,
                                YtVideoId: hit.VideoId,
                                YtSetVideoId: null,
                                Title: hit.Title,
                                Artist: hit.Artist,
                                ArtworkUrl: hit.ArtworkUrl,
                                Duration: hit.Duration,
                                DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                            matched++;
                        }
                    }
                }
                spStatus.Text = $"Saved \"{data.Name}\" — matched {matched}/{data.Tracks.Count} tracks{(data.Truncated ? " (partial)" : "")}.";
                RenderActiveView();
            }
            catch (Exception ex)
            {
                spStatus.Text = $"Import failed: {ex.Message}";
            }
            finally { spBtn.IsEnabled = true; }
        };
        Grid.SetColumn(spBox, 0);
        Grid.SetColumn(spBtn, 1);
        spRow.Children.Add(spBox);
        spRow.Children.Add(spBtn);
        toolsStack.Children.Add(spRow);
        toolsStack.Children.Add(spStatus);
        toolsCard.Child = toolsStack;
        _mainContent.Children.Add(toolsCard);

        // Playlist cards
        string filter = _searchQuery.Trim();
        var playlists = PlaylistManager.Shared.FetchPlaylists()
            .Where(pl => string.IsNullOrEmpty(filter) || pl.Name.Contains(filter, StringComparison.OrdinalIgnoreCase))
            .ToList();

        if (playlists.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No playlists match.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }
        foreach (var pl in playlists)
        {
            var card = MakeCard(new Thickness(12, 10, 12, 10));
            var grid = new Grid { ColumnSpacing = 12 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(48) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var art = CreateRoundedArtworkTile(48, pl.ArtworkPath);
            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
            info.Children.Add(new TextBlock { Text = pl.Name, FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            info.Children.Add(new TextBlock { Text = $"{pl.ItemCount} tracks{(pl.Synced ? " · Synced" : "")}", FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            Grid.SetColumn(art, 0);
            Grid.SetColumn(info, 1);
            grid.Children.Add(art);
            grid.Children.Add(info);
            card.Child = grid;
            _mainContent.Children.Add(card);
        }
    }

    // ─── TAB 3: DOWNLOADS & CACHE ──────────────────────────────────────────────
    private void BuildDownloadsTab()
    {
        var cacheCard = MakeCard(new Thickness(14, 10, 14, 10));
        var cr = new Grid { ColumnSpacing = 10 };
        cr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        cr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        cr.Children.Add(new TextBlock
        {
            Text = $"Stream Disk Cache: {StreamAudioCache.Shared.FormattedSummary}",
            FontSize = 12,
            VerticalAlignment = VerticalAlignment.Center,
            Foreground = new SolidColorBrush(_tokens.TextSecondary)
        });
        var clearBtn = new Button { Content = "Clear Cache", FontSize = 11.5 };
        clearBtn.Click += (_, _) => { StreamAudioCache.Shared.Clear(); RenderActiveView(); };
        Grid.SetColumn(clearBtn, 1);
        cr.Children.Add(clearBtn);
        cacheCard.Child = cr;
        _mainContent.Children.Add(cacheCard);

        string filter = _searchQuery.Trim();
        var tracks = LocalLibraryManager.Shared.AllTracks
            .Where(t => string.IsNullOrEmpty(filter)
                || t.Title.Contains(filter, StringComparison.OrdinalIgnoreCase)
                || t.Artist.Contains(filter, StringComparison.OrdinalIgnoreCase))
            .Take(120)
            .ToList();

        if (tracks.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No offline tracks yet.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }
        foreach (var t in tracks)
        {
            var card = MakeCard(new Thickness(10, 8, 12, 8));
            var grid = new Grid { ColumnSpacing = 12 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var art = CreateRoundedArtworkTile(44, t.ArtworkPath, t.FilePath, t.YtVideoId);
            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
            info.Children.Add(new TextBlock { Text = t.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            info.Children.Add(new TextBlock { Text = t.Artist, FontSize = 11, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            var playBtn = new Button { Content = "Play", Padding = new Thickness(12, 4, 12, 4) };
            playBtn.Click += (_, _) => NowPlayingManager.Shared.PlayOfflineTrackDirect(t, tracks);
            Grid.SetColumn(art, 0);
            Grid.SetColumn(info, 1);
            Grid.SetColumn(playBtn, 2);
            grid.Children.Add(art);
            grid.Children.Add(info);
            grid.Children.Add(playBtn);
            card.Child = grid;
            _mainContent.Children.Add(card);
        }
    }

    // ─── TAB 4: SETTINGS (10 Colored Squircle Categories + Fuzzy Keyword Search) ─
    private void BuildSettingsTab()
    {
        var entries = BuildAllSettingEntries();
        string q = _searchQuery.Trim();

        if (!string.IsNullOrEmpty(q))
        {
            var matches = entries.Where(e =>
                e.Title.Contains(q, StringComparison.OrdinalIgnoreCase)
                || e.Subtitle.Contains(q, StringComparison.OrdinalIgnoreCase)
                || e.Keywords.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();

            if (matches.Count == 0)
            {
                _mainContent.Children.Add(new TextBlock { Text = $"No settings match \"{q}\".", FontSize = 12.5, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
                return;
            }
            foreach (var grp in matches.GroupBy(m => m.SectionTitle))
            {
                _mainContent.Children.Add(MakeSectionHeader(grp.Key));
                foreach (var item in grp) _mainContent.Children.Add(item.MakeView());
            }
            return;
        }

        if (_selectedCategory is null)
        {
            foreach (SettingsCategory cat in Enum.GetValues<SettingsCategory>())
                _mainContent.Children.Add(MakeCategoryRow(cat));
            return;
        }

        var backBtn = new Button { Content = "← All Settings", Padding = new Thickness(10, 4, 10, 4), Margin = new Thickness(0, 0, 0, 4) };
        backBtn.Click += (_, _) => { _selectedCategory = null; RenderActiveView(); };
        _mainContent.Children.Add(backBtn);

        var catEntries = entries.Where(e => e.Category == _selectedCategory.Value);
        foreach (var grp in catEntries.GroupBy(e => e.SectionTitle))
        {
            _mainContent.Children.Add(MakeSectionHeader(grp.Key));
            foreach (var item in grp) _mainContent.Children.Add(item.MakeView());
        }
    }

    private Border MakeCategoryRow(SettingsCategory cat)
    {
        var card = MakeCard(new Thickness(14, 11, 14, 11));
        var grid = new Grid { ColumnSpacing = 14 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var squircle = new Border
        {
            Width = 34,
            Height = 34,
            CornerRadius = new CornerRadius(9),
            Background = new SolidColorBrush(CategoryTint(cat)),
            Child = new FontIcon { Glyph = CategoryGlyph(cat), FontSize = 15, Foreground = new SolidColorBrush(Colors.White) }
        };
        Grid.SetColumn(squircle, 0);

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = CategoryTitle(cat), FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        text.Children.Add(new TextBlock { Text = CategorySubtitle(cat), FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        Grid.SetColumn(text, 1);

        var chevron = new FontIcon { Glyph = "\uE76C", FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextTertiary), VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(chevron, 2);

        grid.Children.Add(squircle);
        grid.Children.Add(text);
        grid.Children.Add(chevron);
        card.Child = grid;
        card.Tapped += (_, _) => { _selectedCategory = cat; RenderActiveView(); };
        return card;
    }

    private List<SettingEntry> BuildAllSettingEntries()
    {
        var list = new List<SettingEntry>();
        bool signedIn = WebViewTokenBridge.Shared.HasValidAuth;

        // 1. Account & Sync
        list.Add(new(SettingsCategory.Account, "GOOGLE ACCOUNT (LOGIN ONLY)", signedIn ? "Google Account Signed In" : "Sign In with Google", "One-shot WebView2 cookie capture, disposed right after", "google login signin signout account cookies", () =>
            MakeActionRow("Google Account", signedIn ? "Cookies encrypted with DPAPI (0 MB WebView2)" : "Capture once for InnerTube auth", signedIn ? "Re-login" : "Sign In", async () => { await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync(); RefreshLoginStatus(); RenderActiveView(); })));
        list.Add(new(SettingsCategory.Account, "YOUTUBE MUSIC SYNC", "Sync Playlists & Likes", "Pull latest library from YouTube Music", "sync playlists likes refresh", () =>
            MakeActionRow("Sync Library", "Update synced playlists and liked songs", "Sync Now", () => { PlaylistSyncManager.Shared.Schedule(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Account, "YOUTUBE MUSIC SYNC", "Auto-Sync Playlists & Likes", "Keep playlists synced automatically in background", "auto sync playlists likes background", () =>
            MakeToggleRow("Auto-Sync Library", "Sync automatically when signed in", SettingsService.Shared.Read(d => d.AutoLibrarySync), on =>
            {
                SettingsService.Shared.Update(d => d.AutoLibrarySync = on);
                PlaylistSyncManager.Shared.Schedule();
            })));
        foreach (var prov in Enum.GetValues<ScrobbleProvider>())
        {
            bool conn = ScrobbleManager.Shared.IsConnected(prov);
            string pName = prov == ScrobbleProvider.LastFm ? "Last.fm" : "ListenBrainz";
            list.Add(new(SettingsCategory.Account, "SCROBBLING", $"{pName} Scrobbling", conn ? "Connected" : "Tap to connect", $"scrobble {pName.ToLowerInvariant()}", () =>
                MakeToggleRow($"Scrobble to {pName}", conn ? "Active" : "Connect below first", ScrobbleManager.Shared.IsEnabled(prov), on =>
                {
                    if (on && !ScrobbleManager.Shared.IsConnected(prov)) { ScrobbleConnectWindow.ShowConnect(prov); return; }
                    ScrobbleManager.Shared.SetEnabled(prov, on);
                })));
            list.Add(new(SettingsCategory.Account, "SCROBBLING", conn ? $"Disconnect {pName}" : $"Connect {pName}", conn ? "Unlink account" : "Open sign-in dialog", $"connect disconnect {pName.ToLowerInvariant()}", () =>
                MakeActionRow(pName, conn ? "Linked account" : "Not connected", conn ? "Disconnect" : "Connect", () =>
                {
                    if (conn) ScrobbleManager.Shared.Disconnect(prov);
                    else ScrobbleConnectWindow.ShowConnect(prov);
                    RenderActiveView();
                    return Task.CompletedTask;
                })));
        }

        // 2. Audio & Playback (+ EQ + Cache + Addons + AutoMix + Smart Radio)
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "Stream Source Routing", "Auto, InnerTube First, or JioSaavn First", "stream source routing jiosaavn innertube bridge", () => MakeRoutingRow()));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "Enable JioSaavn (320k Audio)", "Optional 320 kbps DES-decrypted fallback", "jiosaavn saavn 320 audio", () =>
            MakeToggleRow("Enable JioSaavn 320k", "OFF by default (uses InnerTube primary)", SettingsService.Shared.Read(d => d.BridgeJioSaavnEnabled), on =>
            {
                SettingsService.Shared.Update(d => d.BridgeJioSaavnEnabled = on, "bridgeJioSaavnEnabled");
                StreamBridgeResolver.Shared.IsJioSaavnEnabled = on;
                StreamBridgeResolver.Shared.ClearCaches();
            })));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "AutoMix (5s Equal-Power Crossfade)", "Cosine/sine blend between tracks", "automix crossfade transition blend", () =>
            MakeToggleRow("AutoMix (5s Crossfade)", "Smooth equal-power transitions", AutoMixEngine.Shared.IsEnabled, on => AutoMixEngine.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "Auto-Suggest Next (Smart Radio)", "Keep playing matching tracks via WatchNext", "smart radio autosuggest queue next", () =>
            MakeToggleRow("Smart Radio", "Auto-suggests matching next songs", SmartRadioService.Shared.IsEnabled, on => SmartRadioService.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "EQUALIZER", "10-Band Equalizer", $"Preset: {EqualizerEngine.Shared.ActivePresetName}", "equalizer eq bass treble autoeq presets", MakeEqualizerInlinePanel));
        list.Add(new(SettingsCategory.Audio, "STREAM AUDIO CACHE", "Audio Cache Storage", StreamAudioCache.Shared.FormattedSummary, "cache disk storage limit clear", () =>
            MakeActionRow("Stream Audio Cache", StreamAudioCache.Shared.FormattedSummary, "Clear Cache", () => { StreamAudioCache.Shared.Clear(); RenderActiveView(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Audio, "STREAMING ADDONS", "Custom Audio Addons (Muzo Data)", "Add HTTPS addon URLs & DPAPI keys", "addons muzo lossless flac kouzu", MakeAddonsInlinePanel));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Focus Audio (App-Only Volume)", "Control Mooziac independently of Windows volume", "volume focus app only", () =>
            MakeToggleRow("Focus Audio", "Independent app volume", AppVolumeManager.Shared.IsAppVolumeOnly, on => AppVolumeManager.Shared.IsAppVolumeOnly = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Auto-Pause on Output Disconnect", "Pause when headphones disconnect", "auto pause headphones disconnect", () =>
            MakeToggleRow("Auto-Pause on Disconnect", "Protects speakers when unplugging", AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled, on => AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Loudness Leveling", "Consistent volume across tracks (-14 LUFS)", "loudness leveling normalization volume", () =>
            MakeToggleRow("Loudness Leveling", "Consistent perceived loudness", AppVolumeManager.Shared.IsLoudnessNormalizationEnabled, on => AppVolumeManager.Shared.IsLoudnessNormalizationEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Prevent Wake Auto-Play", "Block automatic resume after sleep/unlock", "wake sleep autoplay prevent", () =>
            MakeToggleRow("Prevent Wake Auto-Play", "Suppresses spurious media keys", NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled, on => NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "GAMER & STREAMER", "Gamer Mode (Low-CPU)", "Reduce CPU usage when minimized or in games", "gamer low cpu mode fps", () =>
            MakeToggleRow("Gamer Mode (Low-CPU)", "Minimal background resource use", SettingsService.Shared.Read(d => d.GamerLowCpuMode), on => SettingsService.Shared.Update(d => d.GamerLowCpuMode = on, "gamerLowCpuMode"))));
        list.Add(new(SettingsCategory.Audio, "GAMER & STREAMER", "Streamer Mode (DMCA Lock)", "Protect live streams from copyrighted audio", "streamer dmca lock obs", () =>
            MakeToggleRow("Streamer Mode (DMCA Lock)", "DMCA-safe playback guard", SettingsService.Shared.Read(d => d.StreamerModeEnabled), on => SettingsService.Shared.Update(d => d.StreamerModeEnabled = on))));
        list.Add(new(SettingsCategory.Audio, "GAMER & STREAMER", "Auto-Duck Game Volume", "Lower volume smoothly during voice activity", "auto duck game voice volume", () =>
            MakeToggleRow("Auto-Duck Volume", "Smart ducking during calls/games", SettingsService.Shared.Read(d => d.AutoDuckEnabled), on => SettingsService.Shared.Update(d => d.AutoDuckEnabled = on))));

        // 3. Video & Hero Mode (Zero-WebView Fullscreen Video + WebView2 YouTube Window)
        list.Add(new(SettingsCategory.Video, "FULLSCREEN VIDEO STAGE", "Open Zero-WebView Video Stage", "MP4 muted video synced to NativeAudioPlayer (Z = crop)", "fullscreen video hero stage mp4 crop", () =>
            MakeActionRow("Fullscreen Video Stage", "Fill / Crop 1.2× / Crop 1.4× / Fit (press Z)", "Launch Stage", () => { FullscreenVideoWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Video, "FULLSCREEN VIDEO STAGE", "Hero Video Quality Cap", $"{SettingsService.Shared.Read(d => d.HeroVideoMaxHeight)}p", "hero video quality cap 480 720 1080", MakeHeroVideoCapRow));
        list.Add(new(SettingsCategory.Video, "YOUTUBE VIDEO MODE", "Open YouTube Video Window", "WebView2 kept strictly for watching YouTube videos", "youtube video mode window", () =>
            MakeActionRow("YouTube Video Mode", "Opens the dedicated video window", "Open YouTube", () => { YouTubeMainWindow.Shared.ShowAndInitialize(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Video, "YOUTUBE VIDEO MODE", "YouTube Preferred Quality", SettingsService.Shared.Read(d => d.YouTube.PreferredQuality), "quality 4k 1080 720 resolution", () => MakeYtQualityRow()));

        // 4. Lyrics
        list.Add(new(SettingsCategory.Lyrics, "LIVE LYRICS", "Fullscreen Lyrics Stage", "Apple Music-style blurred poster + word-synced lyrics", "fullscreen lyrics stage word ttml", () =>
            MakeActionRow("Fullscreen Lyrics Stage", "BetterLyrics TTML word sync + click-to-seek", "Launch Lyrics", () => { FullscreenLyricsStageWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Lyrics, "LIVE LYRICS", "Live Lyric Flow (Floating Bar)", "Always-on-top synced lyrics HUD", "lyrics floating bar hud", () =>
            MakeToggleRow("Live Lyric Flow", "Synced lyric strip on desktop", FloatingLyricsBarWindow.Shared.IsEnabled, on => FloatingLyricsBarWindow.Shared.IsEnabled = on)));

        // 5. Appearance & Window
        list.Add(new(SettingsCategory.Appearance, "THEME", "Player Design", ArtworkThemeManager.Shared.CurrentDesign.ToStorageString(), "theme oled dark glass liquid adaptive", MakeThemeRow));
        list.Add(new(SettingsCategory.Appearance, "WINDOW", "Launch at Login", "Start Mooziac automatically in tray", "startup login launch boot", () =>
            MakeToggleRow("Launch at Login", "Auto-start with Windows", LaunchAtLoginManager.IsEnabled, on => _ = LaunchAtLoginManager.SetEnabled(on))));

        // 6. Ad Block & Privacy
        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "Ad Blocker", "Block YouTube video ads in Video Mode", "adblock ads privacy", () =>
            MakeToggleRow("Ad Blocker", "Enabled for YouTube Video Mode", SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled), on => SettingsService.Shared.Update(d => d.YouTube.AdBlockEnabled = on))));
        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "SponsorBlock Auto-Skip", "Skip sponsored video segments automatically", "sponsorblock skip sponsor", () =>
            MakeToggleRow("SponsorBlock", "Community segment skipping", SettingsService.Shared.Read(d => d.YouTube.SponsorBlockEnabled), on => SettingsService.Shared.Update(d => d.YouTube.SponsorBlockEnabled = on))));
        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "Hide YouTube Shorts", "Clean video feed without Shorts shelves", "shorts hide privacy", () =>
            MakeToggleRow("Hide Shorts", "Hide Shorts in YouTube Video Mode", SettingsService.Shared.Read(d => d.YouTube.HideShorts), on => SettingsService.Shared.Update(d => d.YouTube.HideShorts = on))));

        // 7. Shortcuts & Connect
        list.Add(new(SettingsCategory.Shortcuts, "GLOBAL HOTKEYS", "Global Media Hotkeys", "Ctrl+Alt & Win+Shift media shortcuts", "hotkeys shortcuts keyboard", () =>
            MakeToggleRow("Global Hotkeys", "Works inside games & fullscreen apps", GlobalHotKeyManager.Shared.IsEnabled, on => GlobalHotKeyManager.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Shortcuts, "GLOBAL HOTKEYS", "Keyboard Shortcuts Guide", "View all active hotkeys", "shortcuts keys list", () =>
            MakeActionRow("Keyboard Shortcuts", "Open full shortcut reference", "Open", () => { KeyboardShortcutsWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Shortcuts, "MOOZIAC CONNECT (ANDROID HANDOFF)", "Zero-PIN LAN Auto-Connect", $"IP: {MooziacConnectServer.Shared.GetLocalIp()} · PIN: {MooziacConnectServer.Shared.Pin}", "android connect remote handoff lan pin", () =>
            MakeToggleRow("Zero-PIN LAN Auto-Connect", $"IP {MooziacConnectServer.Shared.GetLocalIp()} · PIN {MooziacConnectServer.Shared.Pin}", SettingsService.Shared.Read(d => d.ConnectZeroPinLan), on => SettingsService.Shared.Update(d => d.ConnectZeroPinLan = on, "connectZeroPinLan"))));
        list.Add(new(SettingsCategory.Shortcuts, "DEVICES & CAST", "Cast to Device", "Stream playback to Chromecast on Wi-Fi", "cast chromecast tv speaker", () =>
            MakeActionRow("Cast to Device", "Enter Chromecast IP on LAN", "Open Cast", () => { new MooziacCastWindow().Activate(); return Task.CompletedTask; })));

        // 8. Gestures
        list.Add(new(SettingsCategory.Gestures, "CONTROLS", "Edge Scroll Volume", "Scroll tray icon / edge for volume", "gesture scroll volume edge", () =>
            MakeToggleRow("Edge Scroll Volume", "Smooth wheel volume adjustment", EdgeWheelController.Shared.IsRightEdgeEnabled, on => EdgeWheelController.Shared.IsRightEdgeEnabled = on)));
        list.Add(new(SettingsCategory.Gestures, "CONTROLS", "Gesture Guide", "Visual guide to drag, drop & swipe actions", "gesture guide tutorial", () =>
            MakeActionRow("Gesture Guide", "Open visual guide", "Open", () => { GestureTutorialWindow.ShowInstance(); return Task.CompletedTask; })));

        // 9. Library & Downloads
        list.Add(new(SettingsCategory.Library, "HISTORY", "Clear Listening History", "Remove recently played items", "history clear reset", () =>
            MakeActionRow("Listening History", $"{HistoryManager.Shared.FetchHistoryCount()} items saved", "Clear", () => { HistoryManager.Shared.ClearHistory(); RenderActiveView(); return Task.CompletedTask; })));

        // 10. Updates & Support (NO "Open YTMusic"!)
        list.Add(new(SettingsCategory.Updates, "DISCORD PRESENCE", "Discord Status", "Broadcast live playing track on Discord", "discord rpc status presence", () =>
            MakeToggleRow("Discord Rich Presence", "Show active song on Discord", DiscordRPCManager.Shared.IsEnabled, on => DiscordRPCManager.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Updates, "DISCORD PRESENCE", "Hide Mooziac Branding (Discord)", "Show only song title without Mooziac tag", "discord hide branding privacy", () =>
            MakeToggleRow("Hide Discord Branding", "Cleaner Discord status card", DiscordRPCManager.Shared.IsBrandingHidden, on => DiscordRPCManager.Shared.IsBrandingHidden = on)));
        list.Add(new(SettingsCategory.Updates, "UPDATES & HELP", "Auto-Update Mooziac", "Check for newer releases automatically", "auto update version", () =>
            MakeToggleRow("Auto-Update", "Check automatically on launch", SettingsService.Shared.Read(d => d.AutoUpdateEnabled), on => SettingsService.Shared.Update(d => d.AutoUpdateEnabled = on, "autoUpdateEnabled"))));
        list.Add(new(SettingsCategory.Updates, "UPDATES & HELP", "Check for Updates", $"Current version v{UpdateManager.Shared.CurrentVersion}", "update version check", () =>
            MakeActionRow($"Mooziac v{UpdateManager.Shared.CurrentVersion}", "Check GitHub for newer Windows builds", "Check Now", async () => { await UpdateManager.Shared.CheckAndStageUpdateAsync(userInitiated: true); })));
        list.Add(new(SettingsCategory.Updates, "UPDATES & HELP", "Join Discord", "Community support & bug reports", "discord community help", () =>
            MakeActionRow("Discord Server", "Join the Mooziac community", "Open", () => { OpenUrl("https://discord.gg/mooziac"); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Updates, "APPS", "Open YouTube (Video Mode)", "Watch YouTube videos in dedicated window", "youtube video mode", () =>
            MakeActionRow("YouTube Video Mode", "Dedicated WebView2 video window", "Open", () => { YouTubeMainWindow.Shared.ShowAndInitialize(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Updates, "APP", "Quit Mooziac", "Close Mooziac completely", "quit exit close", () =>
            MakeActionRow("Quit Mooziac", "Stop playback and exit", "Quit", () => { Application.Current.Exit(); return Task.CompletedTask; })));

        return list;
    }

    // ─── TAB 5: QUICK APPS (Exact macOS LiquidGlassDockWindowController groups) ──
    private void BuildQuickAppsTab()
    {
        var items = new (string Group, string Glyph, string Title, string Sub, Color? Tint, Action OnClick)[]
        {
            ("APPS & MODES", "\uE714", "YouTube Mode", "Open dedicated YouTube Video window", null, () => YouTubeMainWindow.Shared.ShowAndInitialize()),

            ("DEVICES & CONTROLS", "\uE8EA", "Remote Control", "Control Mooziac from your phone (Connect)", null, () => MooziacConnectWindow.ShowSingleton()),
            ("DEVICES & CONTROLS", "\uEC15", "Cast to Device", "Stream playback to speakers or TVs", null, () => new MooziacCastWindow().Activate()),
            ("DEVICES & CONTROLS", "\uE765", "Customize Shortcuts", "Edit global media & lyrics hotkeys", null, () => KeyboardShortcutsWindow.ShowInstance()),
            ("DEVICES & CONTROLS", "\uE8B0", "Gesture Tutorial", "Visual guide for edge gestures & controls", null, () => GestureTutorialWindow.ShowInstance()),

            ("SYSTEM & COMMUNITY", "\uE896", "Check for Updates", "Look for newer Mooziac builds", null, () => _ = UpdateManager.Shared.CheckAndStageUpdateAsync(userInitiated: true)),
            ("SYSTEM & COMMUNITY", "\uE897", "Support", "Open Mooziac documentation & help", null, () => OpenUrl("https://mooziac.pages.dev/support")),
            ("SYSTEM & COMMUNITY", "\uE8F2", "Join Discord", "Community updates & feedback", null, () => OpenUrl("https://discord.gg/mooziac")),
            ("SYSTEM & COMMUNITY", "\uE7E8", "Quit Mooziac", "Stop playback and exit cleanly", Color.FromArgb(255, 255, 92, 97), () => Application.Current.Exit()),
        };

        string q = _searchQuery.Trim();
        var filtered = string.IsNullOrEmpty(q)
            ? items
            : items.Where(it => it.Title.Contains(q, StringComparison.OrdinalIgnoreCase)
                             || it.Sub.Contains(q, StringComparison.OrdinalIgnoreCase)
                             || it.Group.Contains(q, StringComparison.OrdinalIgnoreCase)).ToArray();

        if (filtered.Length == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No matching quick apps.", FontSize = 12.5, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }

        foreach (var grp in filtered.GroupBy(it => it.Group))
        {
            _mainContent.Children.Add(MakeSectionHeader(grp.Key));
            foreach (var item in grp)
            {
                var card = MakeCard(new Thickness(14, 10, 14, 10));
                var row = new Grid { ColumnSpacing = 12 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(32) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                var accent = item.Tint ?? _tokens.Accent;
                var iconBox = new Border
                {
                    Width = 30,
                    Height = 30,
                    CornerRadius = new CornerRadius(8),
                    Background = new SolidColorBrush(Color.FromArgb(40, accent.R, accent.G, accent.B)),
                    Child = new FontIcon { Glyph = item.Glyph, FontSize = 14, Foreground = new SolidColorBrush(accent) }
                };
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
                text.Children.Add(new TextBlock { Text = item.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(item.Tint ?? _tokens.TextPrimary) });
                text.Children.Add(new TextBlock { Text = item.Sub, FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
                var chevron = new FontIcon { Glyph = "\uE76C", FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextTertiary), VerticalAlignment = VerticalAlignment.Center };

                Grid.SetColumn(iconBox, 0);
                Grid.SetColumn(text, 1);
                Grid.SetColumn(chevron, 2);
                row.Children.Add(iconBox);
                row.Children.Add(text);
                row.Children.Add(chevron);
                card.Child = row;
                var action = item.OnClick;
                card.Tapped += (_, _) => action();
                _mainContent.Children.Add(card);
            }
        }
    }

    // ─── Inline Setting Row Builders ───────────────────────────────────────────
    private FrameworkElement MakeSectionHeader(string text) => new TextBlock
    {
        Text = text,
        FontSize = 10,
        FontWeight = Microsoft.UI.Text.FontWeights.Bold,
        CharacterSpacing = 70,
        Margin = new Thickness(4, 8, 0, 2),
        Foreground = new SolidColorBrush(_tokens.TextTertiary)
    };

    private Border MakeToggleRow(string title, string sub, bool initial, Action<bool> onChanged)
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var t = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        t.Children.Add(new TextBlock { Text = title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        t.Children.Add(new TextBlock { Text = sub, FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var sw = new ToggleSwitch { IsOn = initial, OnContent = "", OffContent = "", MinWidth = 44 };
        sw.Toggled += (_, _) => onChanged(sw.IsOn);
        Grid.SetColumn(t, 0);
        Grid.SetColumn(sw, 1);
        grid.Children.Add(t);
        grid.Children.Add(sw);
        card.Child = grid;
        return card;
    }

    private Border MakeActionRow(string title, string sub, string btnText, Func<Task> onClick)
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var t = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        t.Children.Add(new TextBlock { Text = title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        t.Children.Add(new TextBlock { Text = sub, FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var btn = new Button { Content = btnText, Padding = new Thickness(12, 4, 12, 4) };
        btn.Click += async (_, _) => { btn.IsEnabled = false; try { await onClick(); } finally { btn.IsEnabled = true; } };
        Grid.SetColumn(t, 0);
        Grid.SetColumn(btn, 1);
        grid.Children.Add(t);
        grid.Children.Add(btn);
        card.Child = grid;
        return card;
    }

    private FrameworkElement MakeRoutingRow()
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var combo = new ComboBox { Header = "Stream Routing Mode", Width = 240 };
        foreach (var mode in new[] { StreamRoutingMode.Auto, StreamRoutingMode.InnerTubeFirst, StreamRoutingMode.JioSaavnFirst })
            combo.Items.Add(mode.DisplayName());
        var cur = StreamRoutingModeExtensions.Parse(SettingsService.Shared.Read(d => d.BridgeRoutingMode));
        combo.SelectedIndex = cur switch { StreamRoutingMode.InnerTubeFirst => 1, StreamRoutingMode.JioSaavnFirst => 2, _ => 0 };
        combo.SelectionChanged += (_, _) =>
        {
            var next = combo.SelectedIndex switch { 1 => StreamRoutingMode.InnerTubeFirst, 2 => StreamRoutingMode.JioSaavnFirst, _ => StreamRoutingMode.Auto };
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = next.ToStorageString(), "bridgeRoutingMode");
            StreamBridgeResolver.Shared.RoutingMode = next;
        };
        card.Child = combo;
        return card;
    }

    private FrameworkElement MakeThemeRow()
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        foreach (var (design, label) in new[] { (PlayerDesign.Adaptive, "Adaptive"), (PlayerDesign.DarkMode, "OLED Black"), (PlayerDesign.GlassMode, "Crystal Glass"), (PlayerDesign.LiquidFluid, "Liquid Glass") })
        {
            var btn = new Button { Content = label, Padding = new Thickness(12, 5, 12, 5) };
            btn.Click += (_, _) => ArtworkThemeManager.Shared.CurrentDesign = design;
            row.Children.Add(btn);
        }
        card.Child = row;
        return card;
    }

    private FrameworkElement MakeHeroVideoCapRow()
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var combo = new ComboBox { Header = "Hero Video Max Resolution", Width = 200 };
        int[] caps = [480, 720, 1080];
        foreach (int h in caps) combo.Items.Add($"{h}p");
        int cur = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        combo.SelectedIndex = Math.Max(0, Array.IndexOf(caps, cur));
        combo.SelectionChanged += (_, _) =>
        {
            if (combo.SelectedIndex >= 0 && combo.SelectedIndex < caps.Length)
                SettingsService.Shared.Update(d => d.HeroVideoMaxHeight = caps[combo.SelectedIndex], "heroVideoMaxHeight");
        };
        card.Child = combo;
        return card;
    }

    private FrameworkElement MakeYtQualityRow()
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var combo = new ComboBox { Header = "Preferred Video Quality", Width = 200 };
        foreach (string q in new[] { "hd2160", "hd1440", "hd1080", "hd720", "auto" }) combo.Items.Add(q);
        combo.SelectedItem = SettingsService.Shared.Read(d => d.YouTube.PreferredQuality);
        combo.SelectionChanged += (_, _) =>
        {
            if (combo.SelectedItem is string s) SettingsService.Shared.Update(d => d.YouTube.PreferredQuality = s);
        };
        card.Child = combo;
        return card;
    }

    private FrameworkElement MakeEqualizerInlinePanel()
    {
        var card = MakeCard(new Thickness(14, 12, 14, 12));
        var stack = new StackPanel { Spacing = 10 };
        var top = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        var en = new ToggleSwitch { Header = "EQ Enabled", IsOn = EqualizerEngine.Shared.IsEnabled };
        en.Toggled += (_, _) => EqualizerEngine.Shared.IsEnabled = en.IsOn;
        var ah = new ToggleSwitch { Header = "Auto Headroom", IsOn = EqualizerEngine.Shared.AutoHeadroom };
        ah.Toggled += (_, _) => EqualizerEngine.Shared.AutoHeadroom = ah.IsOn;
        var reset = new Button { Content = "Reset", VerticalAlignment = VerticalAlignment.Bottom };
        reset.Click += (_, _) => { EqualizerEngine.Shared.Reset(); RenderActiveView(); };
        top.Children.Add(en);
        top.Children.Add(ah);
        top.Children.Add(reset);
        stack.Children.Add(top);
        stack.Children.Add(new EqCurveCanvas());

        var bands = new Grid { ColumnSpacing = 4 };
        float[] gains = EqualizerEngine.Shared.GetGains();
        for (int i = 0; i < EqualizerEngine.BandCount; i++)
        {
            bands.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int idx = i;
            var col = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Spacing = 2 };
            var valTb = new TextBlock { Text = $"{gains[i]:+0;-0;0}", FontSize = 9.5, HorizontalAlignment = HorizontalAlignment.Center };
            var sl = new Slider { Orientation = Orientation.Vertical, Height = 120, Minimum = -EqualizerEngine.MaxDb, Maximum = EqualizerEngine.MaxDb, StepFrequency = 0.5, Value = gains[i] };
            sl.ValueChanged += (_, e) => { EqualizerEngine.Shared.SetBandGain(idx, (float)e.NewValue); valTb.Text = $"{e.NewValue:+0.0;-0.0;0}"; };
            col.Children.Add(valTb);
            col.Children.Add(sl);
            col.Children.Add(new TextBlock { Text = EqualizerEngine.Labels[i], FontSize = 9.5, HorizontalAlignment = HorizontalAlignment.Center });
            Grid.SetColumn(col, i);
            bands.Children.Add(col);
        }
        stack.Children.Add(bands);

        var presets = new ComboBox { Header = "Preset", Width = 200 };
        foreach (var pr in EqualizerEngine.Presets) presets.Items.Add(pr.Name);
        presets.SelectedItem = EqualizerEngine.Shared.ActivePresetName;
        presets.SelectionChanged += (_, _) =>
        {
            if (presets.SelectedItem is string s) { EqualizerEngine.Shared.ApplyPreset(s); RenderActiveView(); }
        };
        stack.Children.Add(presets);
        card.Child = stack;
        return card;
    }

    private FrameworkElement MakeAddonsInlinePanel()
    {
        var card = MakeCard(new Thickness(14, 12, 14, 12));
        var st = new StackPanel { Spacing = 8 };
        var en = new ToggleSwitch { Header = "Enable Addons", IsOn = AddonStreamProvider.Shared.IsEnabled };
        en.Toggled += (_, _) => { AddonStreamProvider.Shared.IsEnabled = en.IsOn; WebViewTokenBridge.Shared.PersistAddons(); };
        var urlBox = new TextBox { PlaceholderText = "https://data.kouzu.in or custom addon URL" };
        var keyBox = new PasswordBox { PlaceholderText = "Optional API key (DPAPI encrypted)" };
        var addBtn = new Button { Content = "Add Addon" };
        addBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(urlBox.Text)) return;
            AddonStreamProvider.Shared.Add(new AudioAddon { Name = urlBox.Text.Trim(), Url = urlBox.Text.Trim() }, keyBox.Password);
            WebViewTokenBridge.Shared.PersistAddons();
            RenderActiveView();
        };
        st.Children.Add(en);
        st.Children.Add(urlBox);
        st.Children.Add(keyBox);
        st.Children.Add(addBtn);
        foreach (var a in AddonStreamProvider.Shared.Addons)
        {
            var r = new Grid();
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.Children.Add(new TextBlock { Text = a.Url, FontSize = 11, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            var rem = new Button { Content = "Remove", FontSize = 10.5 };
            string id = a.Id;
            rem.Click += (_, _) => { AddonStreamProvider.Shared.Remove(id); WebViewTokenBridge.Shared.PersistAddons(); RenderActiveView(); };
            Grid.SetColumn(rem, 1);
            r.Children.Add(rem);
            st.Children.Add(r);
        }
        card.Child = st;
        return card;
    }

    private Border MakeCard(Thickness padding) => new()
    {
        CornerRadius = new CornerRadius(14),
        Padding = padding,
        BorderThickness = new Thickness(1),
        Background = new SolidColorBrush(_tokens.CardBg),
        BorderBrush = new SolidColorBrush(_tokens.Divider)
    };

    private static Button MakeHeaderIconBtn(string glyph, string tooltip, Action onClick)
    {
        var btn = new Button
        {
            Width = 32,
            Height = 32,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(16),
            Content = new FontIcon { Glyph = glyph, FontSize = 13 }
        };
        ToolTipService.SetToolTip(btn, tooltip);
        btn.Click += (_, _) => onClick();
        return btn;
    }

    private static string CategoryTitle(SettingsCategory c) => c switch
    {
        SettingsCategory.Account => "Account & Sync",
        SettingsCategory.Audio => "Audio & Playback",
        SettingsCategory.Video => "Video & Hero Mode",
        SettingsCategory.Lyrics => "Lyrics",
        SettingsCategory.Appearance => "Appearance & Window",
        SettingsCategory.Privacy => "Ad Block & Privacy",
        SettingsCategory.Shortcuts => "Shortcuts & Connect",
        SettingsCategory.Gestures => "Gestures",
        SettingsCategory.Library => "Library & Downloads",
        SettingsCategory.Updates => "Updates & Support",
        _ => ""
    };

    private static string CategorySubtitle(SettingsCategory c) => c switch
    {
        SettingsCategory.Account => "Google sign-in, YTM sync, Last.fm & ListenBrainz",
        SettingsCategory.Audio => "Routing, JioSaavn 320k, 10-Band EQ, Addons & Cache",
        SettingsCategory.Video => "YouTube Video Mode quality & launcher",
        SettingsCategory.Lyrics => "Live Lyric Flow floating desktop HUD",
        SettingsCategory.Appearance => "Themes, OLED Black & Launch at Login",
        SettingsCategory.Privacy => "Ad Blocker, SponsorBlock & Hide Shorts",
        SettingsCategory.Shortcuts => "Global hotkeys, Android LAN handoff & Cast",
        SettingsCategory.Gestures => "Edge scroll volume & gesture guide",
        SettingsCategory.Library => "Downloads folder & listening history",
        SettingsCategory.Updates => "Updates, Discord, Support & Quit",
        _ => ""
    };

    private static string CategoryGlyph(SettingsCategory c) => c switch
    {
        SettingsCategory.Account => "\uE77B",
        SettingsCategory.Audio => "\uE7F6",
        SettingsCategory.Video => "\uE714",
        SettingsCategory.Lyrics => "\uE8F2",
        SettingsCategory.Appearance => "\uE790",
        SettingsCategory.Privacy => "\uE72E",
        SettingsCategory.Shortcuts => "\uE765",
        SettingsCategory.Gestures => "\uE8B0",
        SettingsCategory.Library => "\uE8B7",
        SettingsCategory.Updates => "\uE896",
        _ => "\uE713"
    };

    private static Color CategoryTint(SettingsCategory c) => c switch
    {
        SettingsCategory.Account => Color.FromArgb(255, 51, 143, 250),
        SettingsCategory.Audio => Color.FromArgb(255, 245, 71, 107),
        SettingsCategory.Video => Color.FromArgb(255, 158, 92, 245),
        SettingsCategory.Lyrics => Color.FromArgb(255, 250, 143, 46),
        SettingsCategory.Appearance => Color.FromArgb(255, 89, 112, 250),
        SettingsCategory.Privacy => Color.FromArgb(255, 46, 184, 107),
        SettingsCategory.Shortcuts => Color.FromArgb(255, 122, 128, 143),
        SettingsCategory.Gestures => Color.FromArgb(255, 41, 179, 194),
        SettingsCategory.Library => Color.FromArgb(255, 235, 173, 41),
        SettingsCategory.Updates => Color.FromArgb(255, 82, 153, 219),
        _ => Color.FromArgb(255, 120, 120, 128)
    };

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
