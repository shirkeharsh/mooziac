using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Web.WebView2.Core;
using Mooziac.Controls.Custom;
using Mooziac.Core.Data;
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
using Mooziac.Services.Trimmer;
using Mooziac.Services.UI;
using Mooziac.Services.Web;
using Mooziac.Services.YouTube;
using Mooziac.Views.Components;
using Mooziac.Views.YouTube;
using Windows.Graphics;
using Windows.Storage.Pickers;
using Windows.UI;
using WinRT.Interop;
using WinUIEx;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Mooziac.Views.Windows;

/// <summary>
/// Full macOS-parity standalone Liquid Glass / OLED Black (#000000) Mooziac Hub window
/// mirroring LiquidGlassDockWindowController.swift:
/// - Hides the floating miniplayer while open and restores it on close / bottom-left card click
/// - Bottom-left SquareMiniPlayerCard (artwork, title/artist, interactive seekbar, Prev/Play-Pause/Next)
/// - Embedded YouTube Mode inside the same right pane with exact macOS left-panel sections
/// - Cached shelves, debounced search, ImageBrush hardware clipping & zero full-page rebuild on play/type
/// - Speed Dial (exponential recency decay), Recently Played, Suggested, Music Videos & Mood pills
/// </summary>
public sealed class MooziacHubWindow : WindowEx
{
    public enum HubTab { Home, Playlists, Downloads, Settings }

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
        Color Accent,
        Color OnAccent);

    private sealed record SettingEntry(
        SettingsCategory Category,
        string SectionTitle,
        string Title,
        string Subtitle,
        string Keywords,
        Func<FrameworkElement> MakeView);

    private sealed record SpeedDialItem(
        string VideoId,
        string Title,
        string Artist,
        string ArtworkUrl,
        string Duration,
        Action Play);

    private static MooziacHubWindow? _instance;
    public static bool IsOpen => _instance is not null;

    public static void ShowInstance(string? openYouTubeUrl = null)
    {
        // Hide the floating miniplayer while Hub is docked (exact macOS behavior).
        (Application.Current as App)?.TrayIconManager?.HideFlyout();
        (Application.Current as App)?.TrayIconManager?.MarkHubActive();

        if (_instance is not null)
        {
            _instance.Activate();
            if (!string.IsNullOrEmpty(openYouTubeUrl))
                _instance.EnterYouTubeMode(openYouTubeUrl);
            return;
        }
        _instance = new MooziacHubWindow();
        _instance.Closed += (_, _) =>
        {
            _instance = null;
            (Application.Current as App)?.TrayIconManager?.ShowFlyout(useCursorAnchor: false);
        };
        _instance.Activate();
        if (!string.IsNullOrEmpty(openYouTubeUrl))
            _instance.EnterYouTubeMode(openYouTubeUrl);
    }

    // Shell layout
    private readonly Grid _root = new();
    private readonly Border _sidebar = new();
    private readonly Border _mainPane = new();
    private readonly TextBlock _headerTitle = new() { FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.Bold };
    private readonly TextBlock _headerSubtitle = new() { FontSize = 11.5 };
    private readonly TextBox _searchBox = new() { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly Border _searchBarHost = new() { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Padding = new Thickness(12, 2, 10, 2), Height = 38 };
    private readonly Border _searchWrap = new() { Padding = new Thickness(24, 2, 24, 10) };
    private readonly FontIcon _searchIcon = new() { Glyph = "\uE721", FontSize = 13, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
    private readonly Button _quickNewPlaylistBtn = new() { Content = "+ New Playlist", CornerRadius = new CornerRadius(15), Padding = new Thickness(12, 5, 12, 5), FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Visibility = Visibility.Collapsed };
    private readonly TextBlock _brandTitleTb = new() { Text = "Mooziac", FontSize = 18, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = -20, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _accountTitleTb = new() { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
    private readonly FontIcon _accountIcon = new() { Glyph = "\uE77B", FontSize = 14 };
    private readonly FontIcon _accountChevron = new() { Glyph = "\uE76C", FontSize = 10, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _accountAvatar = new() { Width = 30, Height = 30, CornerRadius = new CornerRadius(15) };
    private readonly List<(Button Btn, Color? FixedTint)> _headerIconButtons = [];
    private readonly List<(Button Btn, FontIcon Icon, TextBlock Label, Color? FixedTint)> _sidebarActionRefs = [];
    private readonly Grid _headerDragRegion = new() { Background = new SolidColorBrush(Colors.Transparent) };
    private readonly ScrollViewer _mainScroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly StackPanel _mainContent = new() { Spacing = 14, Padding = new Thickness(24, 10, 24, 24) };
    private readonly StackPanel _musicNavStack = new() { Spacing = 3 };
    private readonly StackPanel _youtubeNavStack = new() { Spacing = 2, Visibility = Visibility.Collapsed };
    private readonly Dictionary<HubTab, Button> _navButtons = [];
    private readonly TextBlock _loginStatusTb = new();

    // Embedded YouTube host (same screen, lazy single WebView2)
    private readonly Border _ytHost = new() { CornerRadius = new CornerRadius(14), Visibility = Visibility.Collapsed, Margin = new Thickness(16, 4, 16, 16) };
    private readonly Grid _ytGrid = new();
    private readonly WebView2 _ytWebView = new();
    private readonly Grid _ytCinemaDim = new() { Background = new SolidColorBrush(Color.FromArgb(145, 0, 0, 0)), Visibility = Visibility.Collapsed, IsHitTestVisible = false };
    private bool _ytInitialized;
    private bool _isYouTubeMode;
    private bool _ytDimOn;
    private string _ytHeaderTitle = "YouTube";
    private string _ytHeaderSubtitle = "Watch, Shorts, Playlists & Subscriptions";

    // Bottom-left SquareMiniPlayerCard (exact macOS layout)
    private readonly Border _miniCard = new() { CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Padding = new Thickness(10) };
    private readonly Border _miniArtBox = new() { Width = 44, Height = 44, CornerRadius = new CornerRadius(9) };
    private readonly FontIcon _miniArtFallback = new() { Glyph = "\uE8D6", FontSize = 16, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _miniTitleTb = new() { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Bold, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1 };
    private readonly TextBlock _miniArtistTb = new() { FontSize = 10.5, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1 };
    private readonly Grid _miniSeekHost = new() { Height = 14, Background = new SolidColorBrush(Colors.Transparent), Margin = new Thickness(0, 2, 0, 2) };
    private readonly Border _miniSeekTrack = new() { Height = 3, CornerRadius = new CornerRadius(1.5), VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _miniSeekFill = new() { Height = 3, CornerRadius = new CornerRadius(1.5), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Width = 0 };
    private readonly Border _miniSeekThumb = new() { Width = 8, Height = 8, CornerRadius = new CornerRadius(4), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
    private double _miniProgressFraction;
    private readonly Button _miniPrevBtn = new();
    private readonly Button _miniPlayBtn = new();
    private readonly Button _miniNextBtn = new();
    private readonly Microsoft.UI.Xaml.Shapes.Path _miniPrevPath = AppIcons.CreateIconPath(AppIcons.Previous, 10.5);
    private readonly Microsoft.UI.Xaml.Shapes.Path _miniPlayPath = AppIcons.CreateIconPath(AppIcons.Play, 9.5);
    private readonly Microsoft.UI.Xaml.Shapes.Path _miniNextPath = AppIcons.CreateIconPath(AppIcons.Next, 10.5);
    private string _miniLastArtworkUrl = "";
    private string _miniLastVideoId = "";
    private string _miniLastTitle = "";
    private string _miniLastArtist = "";
    private bool? _miniLastPlaying;
    private string _lastAppliedThemeKey = "";
    private double _miniDurationSec;
    private bool _miniIsSeeking;
    private readonly DispatcherQueueTimer _miniProgressTimer;

    // Performance caches & debounce
    private readonly DispatcherQueueTimer _searchDebounceTimer;
    private readonly Dictionary<string, List<YtmTrackRef>> _trackCache = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, ImageSource> _hubArtCache = new(StringComparer.Ordinal);
    private readonly Dictionary<string, List<string>> _playlistCollageCache = new(StringComparer.Ordinal);
    private string? _cachedDetailPlaylistId;
    private List<PlaylistItemRecord> _cachedDetailItems = [];
    private int _playlistDetailVisibleCount = 60;
    private const int PlaylistPageSize = 60;
    private List<YtmTrackRef> _suggestedTracks = [];
    private List<YtmTrackRef> _musicVideos = [];
    private bool _discoverLoaded;
    private bool _discoverLoading;
    private int _activeMoodIndex;
    private string _searchQuery = "";
    private int _searchGen;
    private bool _suppressSearchChange;
    private bool _isUndocking;

    private HubTab _activeTab = HubTab.Home;
    private SettingsCategory? _selectedCategory;
    private bool _romanizeLyricsEnabled;
    private PlaylistRecord? _selectedPlaylist;
    private readonly HashSet<string> _hiddenVideoIds = new(StringComparer.Ordinal);
    private bool _showingHistory;
    private bool _showingEqualizer;
    private GlassTokens _tokens;

    private static readonly (string Label, string? Query)[] DiscoverMoods =
    [
        ("All", null),
        ("Trending", "trending hits songs"),
        ("Chill", "chill vibes music"),
        ("Lo-Fi", "lofi beats study"),
        ("Workout", "workout gym music"),
        ("Focus", "deep focus instrumental"),
        ("Podcasts", "popular podcast episodes"),
        ("Bollywood", "bollywood hits latest"),
    ];

    private MooziacHubWindow()
    {
        Title = "Mooziac Hub";
        IsResizable = true;
        IsMaximizable = true;
        MinWidth = 820;
        MinHeight = 580;
        ExtendsContentIntoTitleBar = true;
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter op)
        {
            op.SetBorderAndTitleBar(true, false);
            op.IsResizable = true;
            op.IsMaximizable = true;
            op.IsMinimizable = true;
        }
        AppWindow.Resize(new SizeInt32(1140, 740));
        this.CenterOnScreen();

        _tokens = ComputeTokens(ArtworkThemeManager.Shared.GetCurrentPalette());

        _searchDebounceTimer = DispatcherQueue.CreateTimer();
        _searchDebounceTimer.Interval = TimeSpan.FromMilliseconds(260);
        _searchDebounceTimer.IsRepeating = false;
        _searchDebounceTimer.Tick += (_, _) => OnSearchDebounced();

        _miniProgressTimer = DispatcherQueue.CreateTimer();
        _miniProgressTimer.Interval = TimeSpan.FromMilliseconds(500);
        _miniProgressTimer.IsRepeating = true;
        _miniProgressTimer.Tick += (_, _) => UpdateMiniSeekProgress();

        BuildShell();
        ApplyTheme();
        PrepareDarkFrameNoFlash();

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(() =>
        {
            _tokens = ComputeTokens(ArtworkThemeManager.Shared.GetCurrentPalette());
            ApplyTheme();
            if (_isYouTubeMode) ApplyEmbeddedYouTubeOledCss();
        });
        NowPlayingManager.Shared.StateChanged += st => DispatcherQueue?.TryEnqueue(() => UpdateMiniPlayer(st));
        AppWindow.Changed += (_, _) =>
        {
            if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter p &&
                p.State == Microsoft.UI.Windowing.OverlappedPresenterState.Minimized)
            {
                ExitEmbeddedYouTubePiP();
            }
        };
        Closed += (_, _) =>
        {
            _miniProgressTimer.Stop();
            _searchDebounceTimer.Stop();
            LikedSongsManager.Shared.LikedSongsUpdated -= OnLibraryDataUpdated;
            PlaylistManager.Shared.PlaylistsUpdated -= OnLibraryDataUpdated;
            CleanupEmbeddedYouTube();
        };
        LikedSongsManager.Shared.LikedSongsUpdated += OnLibraryDataUpdated;
        PlaylistManager.Shared.PlaylistsUpdated += OnLibraryDataUpdated;

        UpdateMiniPlayer(NowPlayingManager.Shared.CurrentState);
        _miniProgressTimer.Start();
        RenderActiveView(animate: false);
        EnsureDiscoverLoaded(force: false);
    }

    private void OnLibraryDataUpdated() => DispatcherQueue?.TryEnqueue(() =>
    {
        if (!_isYouTubeMode && (_activeTab == HubTab.Home || _activeTab == HubTab.Playlists))
            RenderActiveView(animate: false);
    });

    private static GlassTokens ComputeTokens(ResolvedThemePalette p)
    {
        if (p.Design == PlayerDesign.DarkMode)
        {
            return new GlassTokens(
                IsLight: false, IsOled: true,
                CanvasBg: Color.FromArgb(255, 0, 0, 0),
                SidebarBg: Color.FromArgb(255, 10, 10, 12),
                CardBg: Color.FromArgb(255, 20, 20, 24),
                PillBg: Color.FromArgb(30, 255, 255, 255),
                SelectedBg: Color.FromArgb(46, 255, 255, 255),
                Divider: Color.FromArgb(30, 255, 255, 255),
                TextPrimary: Colors.White,
                TextSecondary: Color.FromArgb(204, 255, 255, 255),
                TextTertiary: Color.FromArgb(148, 255, 255, 255),
                Accent: Colors.White,
                OnAccent: Color.FromArgb(255, 14, 14, 16));
        }
        if (p.IsLightSurface)
        {
            return new GlassTokens(
                IsLight: true, IsOled: false,
                CanvasBg: Color.FromArgb(255, 238, 241, 240),
                SidebarBg: Color.FromArgb(255, 246, 248, 247),
                CardBg: Color.FromArgb(255, 255, 255, 255),
                PillBg: Color.FromArgb(18, 0, 0, 0),
                SelectedBg: Color.FromArgb(26, 0, 0, 0),
                Divider: Color.FromArgb(28, 0, 0, 0),
                TextPrimary: Color.FromArgb(255, 18, 18, 20),
                TextSecondary: Color.FromArgb(255, 68, 71, 76),
                TextTertiary: Color.FromArgb(255, 104, 108, 114),
                Accent: Color.FromArgb(255, 18, 18, 20),
                OnAccent: Colors.White);
        }
        // Exact macOS Hub charcoal frosted dark palette (matching user screenshot)
        return new GlassTokens(
            IsLight: false, IsOled: false,
            CanvasBg: Color.FromArgb(255, 31, 31, 33),
            SidebarBg: Color.FromArgb(255, 42, 42, 44),
            CardBg: Color.FromArgb(255, 46, 46, 49),
            PillBg: Color.FromArgb(28, 255, 255, 255),
            SelectedBg: Color.FromArgb(46, 255, 255, 255),
            Divider: Color.FromArgb(28, 255, 255, 255),
            TextPrimary: Colors.White,
            TextSecondary: Color.FromArgb(204, 255, 255, 255),
            TextTertiary: Color.FromArgb(148, 255, 255, 255),
            Accent: Colors.White,
            OnAccent: Color.FromArgb(255, 22, 22, 24));
    }

    private void BuildShell()
    {
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(240) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // Sidebar (exact macOS 240px matching screenshot)
        var sideGrid = new Grid { Padding = new Thickness(12, 12, 12, 12), RowSpacing = 12 };
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // traffic lights + brand
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // compact account pill
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // nav
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // bottom-left miniplayer

        var topSideStack = new StackPanel { Spacing = 10 };
        topSideStack.Children.Add(BuildTrafficLightButtons());

        var brandRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(6, 0, 0, 0) };
        var brandLogoPath = AppArtworkHelper.EnsureAssetFile("MOOZIAC_transparent.png") ?? AppArtworkHelper.EnsureAssetFile("MenuBarIcon.png");
        if (!string.IsNullOrEmpty(brandLogoPath))
        {
            brandRow.Children.Add(new Image
            {
                Source = new BitmapImage(new Uri(brandLogoPath)),
                Width = 24,
                Height = 24,
                Stretch = Stretch.Uniform,
                VerticalAlignment = VerticalAlignment.Center
            });
        }
        brandRow.Children.Add(_brandTitleTb);
        brandRow.Tapped += (_, _) => { if (_isYouTubeMode) ExitYouTubeMode(); _activeMoodIndex = 0; SwitchTab(HubTab.Home); };
        UiCursorHelper.SetHandCursor(brandRow);
        topSideStack.Children.Add(brandRow);
        Grid.SetRow(topSideStack, 0);
        sideGrid.Children.Add(topSideStack);

        // Compact macOS Account Pill (Avatar + Sign In / Tap to sign in + Chevron)
        var accountCard = new Border { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), Padding = new Thickness(10, 8, 10, 8), Tag = "card" };
        var accGrid = new Grid { ColumnSpacing = 10 };
        accGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        accGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        accGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _accountAvatar.Child = _accountIcon;
        Grid.SetColumn(_accountAvatar, 0);

        var accText = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 0 };
        _loginStatusTb.FontSize = 10;
        _loginStatusTb.MaxLines = 1;
        _loginStatusTb.TextTrimming = TextTrimming.CharacterEllipsis;
        accText.Children.Add(_accountTitleTb);
        accText.Children.Add(_loginStatusTb);
        Grid.SetColumn(accText, 1);

        Grid.SetColumn(_accountChevron, 2);
        accGrid.Children.Add(_accountAvatar);
        accGrid.Children.Add(accText);
        accGrid.Children.Add(_accountChevron);
        accountCard.Child = accGrid;
        accountCard.Tapped += async (_, _) =>
        {
            await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync(clearExistingCookies: WebViewTokenBridge.Shared.HasValidAuth);
            RefreshLoginStatus();
            if (_ytInitialized) _ytWebView.CoreWebView2?.Reload();
        };
        UiCursorHelper.SetHandCursor(accountCard);
        RefreshLoginStatus();
        Grid.SetRow(accountCard, 1);
        sideGrid.Children.Add(accountCard);

        // Navigation container (exact 8 macOS visible items OR YouTube nav)
        var navHost = new StackPanel();
        BuildMusicNavStack();
        BuildYouTubeNavStack();
        navHost.Children.Add(_musicNavStack);
        navHost.Children.Add(_youtubeNavStack);
        var navScroll = new ScrollViewer { Content = navHost, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        Grid.SetRow(navScroll, 2);
        sideGrid.Children.Add(navScroll);

        // Bottom-left SquareMiniPlayerCard (exact macOS dock card — no extra source box on top!)
        BuildMiniPlayerCard();
        Grid.SetRow(_miniCard, 3);
        sideGrid.Children.Add(_miniCard);

        _sidebar.BorderThickness = new Thickness(0, 0, 1, 0);
        _sidebar.Child = sideGrid;
        Grid.SetColumn(_sidebar, 0);
        _root.Children.Add(_sidebar);

        // Right Main Pane (Row 0: Title + Source Pill + Icons, Row 1: Full-width Search Bar, Row 2: Content)
        var mainGrid = new Grid();
        mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        mainGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var headerBar = new Grid { Padding = new Thickness(24, 16, 24, 8), ColumnSpacing = 12 };
        headerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        headerBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var titleStack = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        titleStack.Children.Add(_headerTitle);
        titleStack.Children.Add(_headerSubtitle);
        _headerDragRegion.Children.Add(titleStack);
        _headerDragRegion.VerticalAlignment = VerticalAlignment.Stretch;
        _headerDragRegion.HorizontalAlignment = HorizontalAlignment.Stretch;
        _headerDragRegion.MinHeight = 36;
        Grid.SetColumn(_headerDragRegion, 0);
        headerBar.Children.Add(_headerDragRegion);

        var rightBar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        _quickNewPlaylistBtn.Click += async (_, _) => await PromptCreatePlaylistAsync();
        rightBar.Children.Add(_quickNewPlaylistBtn);
        // Exact macOS placement: live source & quality badge pill lives in the top-right header!
        rightBar.Children.Add(new NowPlayingSourceBadge(showDetail: true));
        rightBar.Children.Add(MakeHeaderVectorIconBtn(AppIcons.DiscordClyde, "Join Discord", Color.FromArgb(255, 0x58, 0x65, 0xF2), () => OpenUrl("https://discord.gg/mooziac")));
        rightBar.Children.Add(MakeHeaderVectorIconBtn(AppIcons.CoffeeCup, "Buy Me a Coffee", Color.FromArgb(255, 0xFF, 0xDD, 0x00), () => OpenUrl("https://buymeacoffee.com/shirkeharsh")));
        rightBar.Children.Add(MakeHeaderVectorIconBtn(AppIcons.GitHubOctocat, "GitHub", null, () => OpenUrl("https://github.com/shirkeharsh/mooziac")));
        rightBar.Children.Add(MakeHeaderIconBtn("\uE713", "Settings", () => SwitchTab(HubTab.Settings)));
        Grid.SetColumn(rightBar, 1);
        headerBar.Children.Add(rightBar);
        Grid.SetRow(headerBar, 0);
        mainGrid.Children.Add(headerBar);
        try { SetTitleBar(_headerDragRegion); } catch { }

        // Exact macOS Row 2: Full-width rounded search bar below header
        _searchBox.BorderThickness = new Thickness(0);
        _searchBox.Background = new SolidColorBrush(Colors.Transparent);
        _searchBox.TextChanged += (_, _) =>
        {
            if (_suppressSearchChange) return;
            _searchQuery = _searchBox.Text ?? "";
            _searchDebounceTimer.Stop();
            _searchDebounceTimer.Start();
        };
        _searchBox.KeyDown += (_, e) =>
        {
            if (e.Key == global::Windows.System.VirtualKey.Enter)
            {
                _searchDebounceTimer.Stop();
                if (_isYouTubeMode)
                {
                    string q = (_searchBox.Text ?? "").Trim();
                    if (!string.IsNullOrEmpty(q))
                        NavigateEmbeddedYouTube($"https://www.youtube.com/results?search_query={Uri.EscapeDataString(q)}");
                }
                else
                {
                    OnSearchDebounced();
                }
            }
        };
        var searchGrid = new Grid();
        searchGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        searchGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_searchIcon, 0);
        Grid.SetColumn(_searchBox, 1);
        searchGrid.Children.Add(_searchIcon);
        searchGrid.Children.Add(_searchBox);
        _searchBarHost.Child = searchGrid;
        _searchWrap.Child = _searchBarHost;
        Grid.SetRow(_searchWrap, 1);
        mainGrid.Children.Add(_searchWrap);

        _mainScroll.Content = _mainContent;
        Grid.SetRow(_mainScroll, 2);
        mainGrid.Children.Add(_mainScroll);

        _ytGrid.Children.Add(_ytWebView);
        _ytGrid.Children.Add(_ytCinemaDim);
        _ytHost.Child = _ytGrid;
        Grid.SetRow(_ytHost, 2);
        mainGrid.Children.Add(_ytHost);

        _mainPane.Child = mainGrid;
        Grid.SetColumn(_mainPane, 1);
        _root.Children.Add(_mainPane);

        Content = _root;
        UiCursorHelper.InstallAutoHandCursor(_root);
    }

    private void BuildMusicNavStack()
    {
        // EXACT 8 visible macOS sidebar items from screenshot (Settings is top-right gear icon; Quick Apps is inside Settings)
        AddNavButton(_musicNavStack, HubTab.Home, "Home", "\uE80F");
        AddNavButton(_musicNavStack, HubTab.Playlists, "Playlists", "\uE8FD");
        AddNavButton(_musicNavStack, HubTab.Downloads, "Downloads", "\uE896");

        AddSidebarAction(_musicNavStack, "History", "\uE81C", null, ShowHistoryView);
        AddSidebarAction(_musicNavStack, "YouTube", "\uE714", null, () => EnterYouTubeMode());
        AddSidebarAction(_musicNavStack, "Equalizer", "\uE9E9", null, ShowEqualizerView);
        AddSidebarAction(_musicNavStack, "Support", "\uE897", null, () => OpenUrl("https://mooziac.pages.dev/support"));
        AddSidebarAction(_musicNavStack, "Quit Mooziac", "\uE7E8", Color.FromArgb(255, 255, 92, 97), () => Application.Current.Exit());
    }

    private void BuildYouTubeNavStack()
    {
        AddSidebarAction(_youtubeNavStack, "Back to Music", "\uE72B", Color.FromArgb(255, 110, 185, 255), ExitYouTubeMode);

        AddSidebarSectionLabel(_youtubeNavStack, "BROWSE");
        AddSidebarAction(_youtubeNavStack, "Home", "\uE80F", null, () => NavigateEmbeddedYouTube("https://www.youtube.com", "YouTube", "Watch, Shorts, Playlists & Subscriptions"));
        AddSidebarAction(_youtubeNavStack, "Shorts", "\uE714", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/shorts", "YouTube · Shorts", "Embedded YouTube Mode"));
        AddSidebarAction(_youtubeNavStack, "Subscriptions", "\uE716", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/subscriptions", "YouTube · Subscriptions", "Embedded YouTube Mode"));
        AddSidebarAction(_youtubeNavStack, "You", "\uE77B", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/you", "YouTube · You", "Embedded YouTube Mode"));

        AddSidebarSectionLabel(_youtubeNavStack, "YOUR COLLECTION");
        AddSidebarAction(_youtubeNavStack, "Library", "\uE8F1", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/library", "YouTube · Library", "Embedded YouTube Mode"));
        AddSidebarAction(_youtubeNavStack, "Playlists", "\uE8FD", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/playlists", "YouTube · Playlists", "Embedded YouTube Mode"));
        AddSidebarAction(_youtubeNavStack, "History", "\uE81C", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/history", "YouTube · History", "Embedded YouTube Mode"));
        AddSidebarAction(_youtubeNavStack, "Downloads", "\uE896", null, () => NavigateEmbeddedYouTube("https://www.youtube.com/feed/downloads", "YouTube · Downloads", "Embedded YouTube Mode"));

        AddSidebarSectionLabel(_youtubeNavStack, "TOOLS");
        AddSidebarAction(_youtubeNavStack, "Best Part (Heatmap)", "\uE734", null, () => _ = JumpEmbeddedBestPartAsync());
        AddSidebarAction(_youtubeNavStack, "Quality (4K / 1080p)", "\uE713", null, () => CycleEmbeddedQuality());
        AddSidebarAction(_youtubeNavStack, "Ad Shield Toggle", "\uE72E", null, () => ToggleEmbeddedAdShield());
        AddSidebarAction(_youtubeNavStack, "Picture in Picture", "\uE8A7", null, () => PopOutEmbeddedYouTube());
        AddSidebarAction(_youtubeNavStack, "Theater / Dim", "\uE740", null, () => { _ytDimOn = !_ytDimOn; _ytCinemaDim.Visibility = _ytDimOn ? Visibility.Visible : Visibility.Collapsed; });
        AddSidebarAction(_youtubeNavStack, "Mute / Unmute", "\uE767", null, () => _ = VideoPlayerCoordinator.Shared.ToggleMuteAsync());
    }

    private void BuildMiniPlayerCard()
    {
        var cardGrid = new Grid { RowSpacing = 4 };
        cardGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // art + text
        cardGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // seekbar
        cardGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // controls

        var topRow = new Grid { ColumnSpacing = 10 };
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        _miniArtBox.Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255));
        _miniArtBox.Child = _miniArtFallback;
        _miniArtBox.Tapped += (_, e) =>
        {
            e.Handled = true;
            FullscreenVideoWindow.ShowInstance();
        };
        UiCursorHelper.SetHandCursor(_miniArtBox);
        ToolTipService.SetToolTip(_miniArtBox, "Click to open fullscreen (Video / Lyrics)");
        Grid.SetColumn(_miniArtBox, 0);

        var textCol = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        textCol.Children.Add(_miniTitleTb);
        textCol.Children.Add(_miniArtistTb);
        textCol.Tapped += (_, _) => UndockAndRestoreMiniPlayer();
        UiCursorHelper.SetHandCursor(textCol);
        ToolTipService.SetToolTip(textCol, "Click to return to miniplayer");
        Grid.SetColumn(textCol, 1);

        topRow.Children.Add(_miniArtBox);
        topRow.Children.Add(textCol);
        Grid.SetRow(topRow, 0);
        cardGrid.Children.Add(topRow);

        // Custom 14px interactive seekbar (avoids WinUI Slider MinHeight=32 clipping/overlap!).
        _miniSeekHost.Children.Add(_miniSeekTrack);
        _miniSeekHost.Children.Add(_miniSeekFill);
        _miniSeekHost.Children.Add(_miniSeekThumb);
        UiCursorHelper.SetHandCursor(_miniSeekHost);
        _miniSeekHost.SizeChanged += (_, _) => RenderMiniSeekVisuals();
        _miniSeekHost.PointerPressed += (_, e) =>
        {
            _miniIsSeeking = true;
            _miniSeekHost.CapturePointer(e.Pointer);
            UpdateMiniSeekFromPointer(e.GetCurrentPoint(_miniSeekHost).Position.X);
        };
        _miniSeekHost.PointerMoved += (_, e) =>
        {
            if (!_miniIsSeeking) return;
            UpdateMiniSeekFromPointer(e.GetCurrentPoint(_miniSeekHost).Position.X);
        };
        _miniSeekHost.PointerReleased += (_, e) =>
        {
            if (!_miniIsSeeking) return;
            _miniIsSeeking = false;
            _miniSeekHost.ReleasePointerCapture(e.Pointer);
            UpdateMiniSeekFromPointer(e.GetCurrentPoint(_miniSeekHost).Position.X);
            if (_miniDurationSec > 0)
                NowPlayingManager.Shared.Seek(_miniProgressFraction * _miniDurationSec);
        };
        _miniSeekHost.PointerCaptureLost += (_, _) => _miniIsSeeking = false;
        Grid.SetRow(_miniSeekHost, 1);
        cardGrid.Children.Add(_miniSeekHost);

        var controls = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Spacing = 16 };
        _miniPrevBtn.Content = _miniPrevPath;
        _miniPrevBtn.Width = 24; _miniPrevBtn.Height = 24; _miniPrevBtn.Padding = new Thickness(0);
        _miniPrevBtn.CornerRadius = new CornerRadius(12); _miniPrevBtn.BorderThickness = new Thickness(0);
        _miniPrevBtn.Background = new SolidColorBrush(Colors.Transparent);
        _miniPrevBtn.Click += (_, _) => NowPlayingManager.Shared.PreviousTrack();

        _miniPlayBtn.Content = _miniPlayPath;
        _miniPlayBtn.Width = 26; _miniPlayBtn.Height = 26; _miniPlayBtn.Padding = new Thickness(0);
        _miniPlayBtn.CornerRadius = new CornerRadius(13); _miniPlayBtn.BorderThickness = new Thickness(0);
        _miniPlayBtn.Click += (_, _) => NowPlayingManager.Shared.TogglePlayPause();

        _miniNextBtn.Content = _miniNextPath;
        _miniNextBtn.Width = 24; _miniNextBtn.Height = 24; _miniNextBtn.Padding = new Thickness(0);
        _miniNextBtn.CornerRadius = new CornerRadius(12); _miniNextBtn.BorderThickness = new Thickness(0);
        _miniNextBtn.Background = new SolidColorBrush(Colors.Transparent);
        _miniNextBtn.Click += (_, _) => NowPlayingManager.Shared.NextTrack();

        controls.Children.Add(_miniPrevBtn);
        controls.Children.Add(_miniPlayBtn);
        controls.Children.Add(_miniNextBtn);
        Grid.SetRow(controls, 2);
        cardGrid.Children.Add(controls);

        _miniCard.Child = cardGrid;
    }

    private void UndockAndRestoreMiniPlayer()
    {
        if (_isUndocking) return;
        _isUndocking = true;
        try { Close(); }
        catch { _isUndocking = false; }
    }

    private void UpdateMiniPlayer(PlaybackState st)
    {
        string title = string.IsNullOrWhiteSpace(st.Title) ? "Nothing Playing" : st.Title;
        if (title != _miniLastTitle) { _miniLastTitle = title; _miniTitleTb.Text = title; }
        string artist = string.IsNullOrWhiteSpace(st.Artist) ? "Play something you love" : st.Artist;
        if (artist != _miniLastArtist) { _miniLastArtist = artist; _miniArtistTb.Text = artist; }
        if (_miniLastPlaying != st.IsPlaying)
        {
            _miniLastPlaying = st.IsPlaying;
            _miniPlayPath.Data = AppIcons.ParseGeometry(st.IsPlaying ? AppIcons.Pause : AppIcons.Play);
        }
        _miniDurationSec = st.Duration;

        string art = st.ArtworkUrl ?? "";
        string vid = st.VideoId ?? "";
        if (art != _miniLastArtworkUrl || (!string.IsNullOrEmpty(vid) && vid != _miniLastVideoId))
        {
            _miniLastArtworkUrl = art;
            _miniLastVideoId = vid;
            if (string.IsNullOrWhiteSpace(art) && string.IsNullOrWhiteSpace(vid))
            {
                _miniArtBox.Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255));
                _miniArtBox.Child = _miniArtFallback;
            }
            else
            {
                _ = ApplyArtworkBrushAsync(_miniArtBox, art, fallbackVideoId: vid, hideChild: _miniArtFallback);
            }
        }
        UpdateMiniSeekProgress();
    }

    private void UpdateMiniSeekFromPointer(double x)
    {
        double w = Math.Max(1.0, _miniSeekHost.ActualWidth);
        _miniProgressFraction = Math.Clamp(x / w, 0.0, 1.0);
        RenderMiniSeekVisuals();
    }

    private void RenderMiniSeekVisuals()
    {
        double w = Math.Max(0.0, _miniSeekHost.ActualWidth);
        double fillW = w * Math.Clamp(_miniProgressFraction, 0.0, 1.0);
        _miniSeekFill.Width = fillW;
        double thumbX = Math.Clamp(fillW - 4.0, 0.0, Math.Max(0.0, w - 8.0));
        _miniSeekThumb.Margin = new Thickness(thumbX, 0, 0, 0);
    }

    private void UpdateMiniSeekProgress()
    {
        if (_miniIsSeeking) return;
        var st = NowPlayingManager.Shared.CurrentState;
        _miniDurationSec = st.Duration;
        _miniProgressFraction = st.Duration > 0 ? Math.Clamp(st.GetAccurateTime() / st.Duration, 0.0, 1.0) : 0.0;
        RenderMiniSeekVisuals();
    }

    // ─── EMBEDDED YOUTUBE MODE (Same Screen, Exact macOS Sidebar) ──────────────
    private async void EnterYouTubeMode(string? url = null)
    {
        // Cancel any pending bridge resolve & pause music so audio never clashes or plays after switching to YouTube.
        BridgePlayerEngine.Shared.CancelPending();
        NativeAudioPlayer.Shared.Pause();
        NowPlayingManager.Shared.Pause();

        _isYouTubeMode = true;
        _musicNavStack.Visibility = Visibility.Collapsed;
        _youtubeNavStack.Visibility = Visibility.Visible;
        _searchWrap.Visibility = Visibility.Collapsed; // Keep YouTube's own native search bar only
        _mainScroll.Visibility = Visibility.Collapsed;
        _ytHost.Visibility = Visibility.Visible;

        _suppressSearchChange = true;
        try
        {
            _searchBox.Text = "";
            _searchQuery = "";
            _searchBox.PlaceholderText = "Search YouTube (Enter)...";
        }
        finally { _suppressSearchChange = false; }

        _headerTitle.Text = _ytHeaderTitle;
        _headerSubtitle.Text = _ytHeaderSubtitle;

        if (!_ytInitialized)
        {
            _ytInitialized = true;
            await InitializeEmbeddedYouTubeAsync(url ?? "https://www.youtube.com");
        }
        else if (!string.IsNullOrEmpty(url))
        {
            _ytWebView.CoreWebView2?.Navigate(url);
        }
    }

    private void ExitYouTubeMode()
    {
        if (!_isYouTubeMode) return;
        _isYouTubeMode = false;
        ExitEmbeddedYouTubePiP();
        PauseEmbeddedYouTubeMedia();
        _ytDimOn = false;
        _ytCinemaDim.Visibility = Visibility.Collapsed;
        _ytHost.Visibility = Visibility.Collapsed;
        _searchWrap.Visibility = Visibility.Visible;
        _mainScroll.Visibility = Visibility.Visible;
        _youtubeNavStack.Visibility = Visibility.Collapsed;
        _musicNavStack.Visibility = Visibility.Visible;
        UpdateSearchPlaceholder();
        UpdateHeaderForCurrentMusicView();
    }

    private void ExitEmbeddedYouTubePiP()
    {
        if (!_ytInitialized || _ytWebView.CoreWebView2 is not { } core) return;
        try
        {
            _ = core.ExecuteScriptAsync("if(document.pictureInPictureElement){document.exitPictureInPicture().catch(function(){});}");
        }
        catch { }
    }

    private void PauseEmbeddedYouTubeMedia()
    {
        if (!_ytInitialized || _ytWebView.CoreWebView2 is not { } core) return;
        try
        {
            _ = core.ExecuteScriptAsync("document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();}catch(e){}});");
        }
        catch { }
    }

    private void CleanupEmbeddedYouTube()
    {
        if (!_ytInitialized) return;
        _ytInitialized = false;
        try
        {
            if (_ytWebView.CoreWebView2 is { } core)
            {
                _ = core.ExecuteScriptAsync("if(document.pictureInPictureElement){document.exitPictureInPicture().catch(function(){});}document.querySelectorAll('video,audio').forEach(function(m){try{m.pause();m.src='';}catch(e){}});");
            }
        }
        catch { }
        try { _ytWebView.Close(); } catch { }
    }

    private void NavigateEmbeddedYouTube(string url, string? title = null, string? subtitle = null)
    {
        if (title is not null) _ytHeaderTitle = title;
        if (subtitle is not null) _ytHeaderSubtitle = subtitle;
        _headerTitle.Text = _ytHeaderTitle;
        _headerSubtitle.Text = _ytHeaderSubtitle;
        if (_ytInitialized) _ytWebView.CoreWebView2?.Navigate(url);
        else EnterYouTubeMode(url);
    }

    private async Task InitializeEmbeddedYouTubeAsync(string url)
    {
        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _)) return;
        // Eliminate white flash before WebView2 finishes first paint
        _ytWebView.DefaultBackgroundColor = _tokens.IsOled ? Colors.Black : Color.FromArgb(255, 18, 18, 20);
        var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
        await _ytWebView.EnsureCoreWebView2Async(env);

        var core = _ytWebView.CoreWebView2;
        core.Settings.AreDefaultScriptDialogsEnabled = false;
        try
        {
            // Force server-side dark theme via YouTube PREF cookie (f6=400) before first navigation
            var prefCookie = core.CookieManager.CreateCookie("PREF", "f6=400&hl=en", ".youtube.com", "/");
            prefCookie.IsSecure = true;
            core.CookieManager.AddOrUpdateCookie(prefCookie);
        }
        catch { }
        core.NavigationCompleted += (_, _) => DispatcherQueue?.TryEnqueue(ApplyEmbeddedYouTubeOledCss);
        VideoPlayerCoordinator.Shared.EvaluateJsAsync = async js => await core.ExecuteScriptAsync(js);

        await WebExtensionManager.Shared.EnsureAndAttachAsync(core);
        var ytCfg = SettingsService.Shared.Read(d => d.YouTube);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(BuildEmbeddedYouTubeDarkBootScript());
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BeforeUnloadShieldScript);
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildMiniEmbedCssScript());
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildBridgeShimAndObserver(ytCfg.HideShorts));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildAdBlockerAndWhitelistScript(ytCfg.AdBlockEnabled, ytCfg.WhitelistedChannels));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildSponsorBlockScript(ytCfg.SponsorBlockEnabled));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildReturnYouTubeDislikeScript(ytCfg.RydEnabled));
        await core.AddScriptToExecuteOnDocumentCreatedAsync(YouTubeInjectedScripts.BuildQualityControlScript(ytCfg.PreferredQuality));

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
        core.Navigate(url);
    }

    private string BuildEmbeddedYouTubeDarkBootScript()
    {
        string bg = _tokens.IsOled ? "#000000" : "#121214";
        string css = $"html,body,ytd-app,ytd-masthead,#content,#page-manager,#guide-content,ytd-watch-flexy,ytd-playlist-panel-renderer,#items.ytd-playlist-panel-renderer,ytd-rich-grid-renderer,tp-yt-app-drawer{{background:{bg}!important;background-color:{bg}!important;color-scheme:dark!important;}}";
        return $$"""
            (function(){
                try {
                    document.documentElement.setAttribute('dark','');
                    document.documentElement.style.colorScheme = 'dark';
                    document.documentElement.style.background = {{JsonSerializer.Serialize(bg)}};
                    var inject = function(){
                        var s = document.getElementById('mooziac-oled-css');
                        if (!s) {
                            s = document.createElement('style');
                            s.id = 'mooziac-oled-css';
                            (document.head || document.documentElement).appendChild(s);
                        }
                        s.textContent = {{JsonSerializer.Serialize(css)}};
                    };
                    inject();
                    document.addEventListener('DOMContentLoaded', inject, { once: true });
                } catch(e) {}
            })();
            """;
    }

    private void ApplyEmbeddedYouTubeOledCss()
    {
        if (_ytWebView.CoreWebView2 is not { } core) return;
        string bg = _tokens.IsOled ? "#000000" : "#121214";
        _ytWebView.DefaultBackgroundColor = _tokens.IsOled ? Colors.Black : Color.FromArgb(255, 18, 18, 20);
        string css = $"html,body,ytd-app,ytd-masthead,#content,#page-manager,#guide-content,ytd-watch-flexy,ytd-playlist-panel-renderer,#items.ytd-playlist-panel-renderer,ytd-rich-grid-renderer,tp-yt-app-drawer{{background:{bg}!important;background-color:{bg}!important;color-scheme:dark!important;}}";
        string js = $"(function(){{document.documentElement.setAttribute('dark','');let s=document.getElementById('mooziac-oled-css');if(!s){{s=document.createElement('style');s.id='mooziac-oled-css';(document.head||document.documentElement).appendChild(s);}}s.textContent={JsonSerializer.Serialize(css)};}})();";
        _ = core.ExecuteScriptAsync(js);
    }

    private async Task JumpEmbeddedBestPartAsync()
    {
        string vid = VideoPlayerCoordinator.Shared.CurrentState.VideoId;
        if (string.IsNullOrEmpty(vid)) return;
        var markers = await SmartTrimmerCoordinator.Shared.FetchYouTubeHeatmapAsync(vid);
        if (markers.Count > 0 && _ytWebView.CoreWebView2 is { } core)
        {
            var peak = markers.OrderByDescending(m => m.Intensity).First();
            await core.ExecuteScriptAsync($"var v=document.querySelector('video'); if(v) v.currentTime={peak.Time.ToString(CultureInfo.InvariantCulture)};");
            FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay("★ Jumped to Best Part");
        }
    }

    private void CycleEmbeddedQuality()
    {
        var order = new[] { VideoQuality.Uhd2160, VideoQuality.Qhd1440, VideoQuality.Fhd1080, VideoQuality.Hd720, VideoQuality.Auto };
        string cur = SettingsService.Shared.Read(d => d.YouTube.PreferredQuality);
        int idx = Array.FindIndex(order, q => q.ToStorageString().Equals(cur, StringComparison.OrdinalIgnoreCase));
        var next = order[(idx + 1) % order.Length];
        SettingsService.Shared.Update(d => d.YouTube.PreferredQuality = next.ToStorageString());
        _ = VideoPlayerCoordinator.Shared.SetQualityAsync(next);
        FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"YouTube Quality: {next.GetDisplayName()}");
    }

    private void ToggleEmbeddedAdShield()
    {
        bool next = !SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled);
        SettingsService.Shared.Update(d => d.YouTube.AdBlockEnabled = next);
        FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(next ? "Ad Shield: ON (reload to apply)" : "Ad Shield: OFF");
    }

    private void PopOutEmbeddedYouTube()
    {
        if (!_ytInitialized || _ytWebView.CoreWebView2 is not { } core) return;
        _ = core.ExecuteScriptAsync("""
            (function(){
                if (document.pictureInPictureElement) {
                    document.exitPictureInPicture().catch(function(){});
                    return;
                }
                var videos = Array.from(document.querySelectorAll('video'));
                var v = videos.find(function(x){ return !x.paused && x.readyState >= 2; }) || videos[0];
                if (!v) return;
                try { v.disablePictureInPicture = false; v.removeAttribute('disablePictureInPicture'); } catch(e) {}
                if (v.requestPictureInPicture) {
                    v.requestPictureInPicture().catch(function(){});
                }
            })();
            """);
    }

    // ─── Sidebar Helpers ───────────────────────────────────────────────────────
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
            Padding = new Thickness(12, 8, 12, 8),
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
        var icon = new FontIcon { Glyph = glyph, FontSize = 13, Foreground = fg };
        var lbl = new TextBlock { Text = label, FontSize = 12.8, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = fg, VerticalAlignment = VerticalAlignment.Center };
        row.Children.Add(icon);
        row.Children.Add(lbl);
        var btn = new Button
        {
            Content = row,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(12, 8, 12, 8),
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent)
        };
        btn.Click += (_, _) => onClick();
        _sidebarActionRefs.Add((btn, icon, lbl, tint));
        parent.Children.Add(btn);
    }

    private void AddSidebarSectionLabel(StackPanel parent, string text) => parent.Children.Add(new TextBlock
    {
        Text = text,
        FontSize = 9.5,
        FontWeight = Microsoft.UI.Text.FontWeights.Bold,
        CharacterSpacing = 60,
        Margin = new Thickness(12, 10, 0, 2),
        Foreground = new SolidColorBrush(_tokens.TextTertiary)
    });

    private void ShowHistoryView()
    {
        if (_isYouTubeMode) ExitYouTubeMode();
        _showingHistory = true;
        _showingEqualizer = false;
        _selectedCategory = null;
        UpdateNavHighlight();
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
                _mainContent.Children.Add(CreateCompactTrackRow(i + 1, h.YtVideoId ?? "", h.Title, h.Artist, h.ArtworkUrl, h.Duration > 0 ? FormatTime(h.Duration) : ""));
            }
        }
        AnimateContentEntrance();
    }

    private void ShowEqualizerView()
    {
        if (_isYouTubeMode) ExitYouTubeMode();
        _showingHistory = false;
        _showingEqualizer = true;
        _selectedCategory = null;
        UpdateNavHighlight();
        _headerTitle.Text = "Audio, Pipeline & EQ";
        _headerSubtitle.Text = "Live pipeline, instant source switching, 10-band EQ & audio effects";
        _mainContent.Children.Clear();
        _mainContent.Children.Add(MakeSectionHeader("AUDIO & PIPELINE"));
        _mainContent.Children.Add(MakeAudioPipelineCard());
        _mainContent.Children.Add(MakeSectionHeader("10-BAND EQUALIZER"));
        _mainContent.Children.Add(MakeEqualizerInlinePanel());
        AnimateContentEntrance();
    }

    private void SwitchTab(HubTab tab)
    {
        if (_isYouTubeMode) ExitYouTubeMode();
        _showingHistory = false;
        _showingEqualizer = false;
        _activeTab = tab;
        if (tab != HubTab.Settings) _selectedCategory = null;
        if (tab != HubTab.Playlists) _selectedPlaylist = null;
        _suppressSearchChange = true;
        try
        {
            _searchQuery = "";
            _searchBox.Text = "";
        }
        finally { _suppressSearchChange = false; }
        UpdateSearchPlaceholder();
        UpdateNavHighlight();
        RenderActiveView(animate: true);
        if (tab == HubTab.Home) EnsureDiscoverLoaded(force: false);
    }

    private void OnSearchDebounced()
    {
        if (_isYouTubeMode) return;
        if (_showingHistory || _showingEqualizer) return;
        RenderActiveView(animate: false);
    }

    private void UpdateSearchPlaceholder() => _searchBox.PlaceholderText = _activeTab switch
    {
        HubTab.Home => "Search songs, artists or videos...",
        HubTab.Playlists => "Filter playlists...",
        HubTab.Downloads => "Filter offline tracks...",
        HubTab.Settings => "Search all 10 settings categories...",
        _ => "Search..."
    };

    private bool _fetchingAccountAvatar;
    private string? _appliedAccountAvatarUrl;

    private void RefreshLoginStatus()
    {
        bool ok = WebViewTokenBridge.Shared.HasValidAuth;
        string? identity = ok ? AccountSessionManager.Shared.DisplayIdentity : null;
        _accountTitleTb.Text = ok ? (identity ?? "Signed In") : "Sign In";
        _loginStatusTb.Text = ok ? "Google Account · Synced" : "Tap to sign in";

        if (ok)
        {
            string? cachedUrl = AccountSessionManager.Shared.CachedAvatarUrl;
            if (!string.IsNullOrEmpty(cachedUrl))
            {
                ApplyAccountAvatarUrl(cachedUrl);
            }
            else if (!_fetchingAccountAvatar)
            {
                _ = FetchAccountAvatarAsync();
            }
        }
        else
        {
            _appliedAccountAvatarUrl = null;
            _accountAvatar.Background = new SolidColorBrush(_tokens.PillBg);
            _accountIcon.Visibility = Visibility.Visible;
        }
    }

    private void ApplyAccountAvatarUrl(string url)
    {
        if (string.IsNullOrWhiteSpace(url)) return;
        if (_appliedAccountAvatarUrl == url && _accountAvatar.Background is ImageBrush) return;
        try
        {
            _accountAvatar.Background = new ImageBrush
            {
                ImageSource = new BitmapImage(new Uri(url)),
                Stretch = Stretch.UniformToFill
            };
            _accountIcon.Visibility = Visibility.Collapsed;
            _appliedAccountAvatarUrl = url;
        }
        catch
        {
            _accountIcon.Visibility = Visibility.Visible;
        }
    }

    private async Task FetchAccountAvatarAsync()
    {
        if (_fetchingAccountAvatar) return;
        _fetchingAccountAvatar = true;
        try
        {
            var (avatarUrl, displayName) = await YtmClient.Shared.FetchAccountMenuInfoAsync().ConfigureAwait(false);
            if (!string.IsNullOrEmpty(displayName))
                AccountSessionManager.Shared.UpdateDisplayIdentity(displayName);
            if (!string.IsNullOrEmpty(avatarUrl))
                AccountSessionManager.Shared.CachedAvatarUrl = avatarUrl;

            DispatcherQueue?.TryEnqueue(() =>
            {
                if (!WebViewTokenBridge.Shared.HasValidAuth) return;
                if (!string.IsNullOrEmpty(displayName))
                    _accountTitleTb.Text = displayName;
                if (!string.IsNullOrEmpty(avatarUrl))
                    ApplyAccountAvatarUrl(avatarUrl);
            });
        }
        catch { }
        finally
        {
            _fetchingAccountAvatar = false;
        }
    }

    private void ApplyTheme()
    {
        var primaryBrush = new SolidColorBrush(_tokens.TextPrimary);
        var secondaryBrush = new SolidColorBrush(_tokens.TextSecondary);
        var tertiaryBrush = new SolidColorBrush(_tokens.TextTertiary);

        _root.RequestedTheme = _tokens.IsLight ? ElementTheme.Light : ElementTheme.Dark;
        _root.Background = new SolidColorBrush(_tokens.CanvasBg);
        _mainPane.Background = new SolidColorBrush(_tokens.CanvasBg);
        _sidebar.Background = new SolidColorBrush(_tokens.SidebarBg);
        _sidebar.BorderBrush = new SolidColorBrush(_tokens.Divider);
        _brandTitleTb.Foreground = primaryBrush;
        _headerTitle.Foreground = primaryBrush;
        _headerSubtitle.Foreground = secondaryBrush;
        _accountTitleTb.Foreground = primaryBrush;
        _loginStatusTb.Foreground = secondaryBrush;
        _accountIcon.Foreground = primaryBrush;
        _accountChevron.Foreground = tertiaryBrush;
        if (!WebViewTokenBridge.Shared.HasValidAuth || string.IsNullOrEmpty(_appliedAccountAvatarUrl) || _accountAvatar.Background is not ImageBrush)
            _accountAvatar.Background = new SolidColorBrush(_tokens.PillBg);

        _searchBarHost.Background = new SolidColorBrush(_tokens.CardBg);
        _searchBarHost.BorderBrush = new SolidColorBrush(_tokens.Divider);
        _searchIcon.Foreground = tertiaryBrush;
        _searchBox.Foreground = primaryBrush;
        _searchBox.RequestedTheme = _tokens.IsLight ? ElementTheme.Light : ElementTheme.Dark;

        _quickNewPlaylistBtn.Background = new SolidColorBrush(_tokens.Accent);
        _quickNewPlaylistBtn.Foreground = new SolidColorBrush(_tokens.OnAccent);
        foreach (var (hb, fixedTint) in _headerIconButtons)
        {
            var fg = fixedTint is { } c ? new SolidColorBrush(c) : secondaryBrush;
            hb.Foreground = fg;
            hb.Background = new SolidColorBrush(Colors.Transparent);
            hb.BorderThickness = new Thickness(0);
            if (hb.Content is Microsoft.UI.Xaml.Shapes.Path p) p.Fill = fg;
            else if (hb.Content is FontIcon fi) fi.Foreground = fg;
        }

        foreach (var (_, icon, lbl, fixedTint) in _sidebarActionRefs)
        {
            var brush = fixedTint is { } c ? new SolidColorBrush(c) : secondaryBrush;
            icon.Foreground = brush;
            lbl.Foreground = brush;
        }

        _miniCard.Background = new SolidColorBrush(_tokens.CardBg);
        _miniCard.BorderBrush = new SolidColorBrush(_tokens.Divider);
        _miniTitleTb.Foreground = primaryBrush;
        _miniArtistTb.Foreground = secondaryBrush;
        _miniPlayBtn.Background = new SolidColorBrush(_tokens.Accent);
        _miniPlayPath.Fill = new SolidColorBrush(_tokens.OnAccent);
        _miniSeekTrack.Background = new SolidColorBrush(_tokens.IsLight ? Color.FromArgb(40, 0, 0, 0) : Color.FromArgb(48, 255, 255, 255));
        _miniSeekFill.Background = new SolidColorBrush(_tokens.Accent);
        _miniSeekThumb.Background = new SolidColorBrush(_tokens.Accent);
        _miniPrevPath.Fill = primaryBrush;
        _miniNextPath.Fill = primaryBrush;

        if (_sidebar.Child is Grid sg)
        {
            foreach (var child in sg.Children)
                if (child is Border b && Equals(b.Tag, "card"))
                {
                    b.Background = new SolidColorBrush(_tokens.CardBg);
                    b.BorderBrush = new SolidColorBrush(_tokens.Divider);
                }
        }
        UpdateNavHighlight();
        string themeKey = $"{_tokens.IsLight}|{_tokens.IsOled}|{_tokens.CanvasBg}|{_tokens.CardBg}|{_tokens.Accent}";
        if (themeKey != _lastAppliedThemeKey)
        {
            _lastAppliedThemeKey = themeKey;
            RenderActiveView(animate: false);
        }
    }

    private void UpdateNavHighlight()
    {
        foreach (var (tab, btn) in _navButtons)
        {
            bool active = !_showingHistory && !_showingEqualizer && !_isYouTubeMode && tab == _activeTab;
            btn.Background = new SolidColorBrush(active ? _tokens.SelectedBg : Colors.Transparent);
            var brush = new SolidColorBrush(active ? _tokens.TextPrimary : _tokens.TextSecondary);
            btn.Foreground = brush;
            if (btn.Content is StackPanel sp)
            {
                foreach (var child in sp.Children)
                {
                    if (child is FontIcon fi) fi.Foreground = brush;
                    else if (child is TextBlock tb) tb.Foreground = brush;
                }
            }
        }
    }

    private void UpdateHeaderForCurrentMusicView()
    {
        _quickNewPlaylistBtn.Visibility = _activeTab == HubTab.Playlists && !_showingHistory && !_showingEqualizer && !_isYouTubeMode
            ? Visibility.Visible
            : Visibility.Collapsed;
        switch (_activeTab)
        {
            case HubTab.Home:
                _headerTitle.Text = TimeOfDayGreeting();
                _headerSubtitle.Text = "Speed Dial, fresh music & videos — zero WebView2 playback";
                break;
            case HubTab.Playlists:
                _headerTitle.Text = "Playlists";
                _headerSubtitle.Text = "Your library, smart mixes & imports";
                break;
            case HubTab.Downloads:
                _headerTitle.Text = "Downloads";
                _headerSubtitle.Text = $"Offline library · Cache: {StreamAudioCache.Shared.FormattedSummary}";
                break;
            case HubTab.Settings:
                _headerTitle.Text = _selectedCategory is { } cat && string.IsNullOrWhiteSpace(_searchQuery) ? CategoryTitle(cat) : "Settings";
                _headerSubtitle.Text = string.IsNullOrWhiteSpace(_searchQuery)
                    ? "Every Mooziac preference in 10 organized categories"
                    : $"Filtering settings for \"{_searchQuery}\"";
                break;
        }
    }

    private void RenderActiveView(bool animate)
    {
        if (_isYouTubeMode) return;
        UpdateHeaderForCurrentMusicView();
        _mainContent.Children.Clear();
        switch (_activeTab)
        {
            case HubTab.Home: BuildHomeTab(); break;
            case HubTab.Playlists: BuildPlaylistsTab(); break;
            case HubTab.Downloads: BuildDownloadsTab(); break;
            case HubTab.Settings: BuildSettingsTab(); break;
        }
        if (animate) AnimateContentEntrance();
    }

    private void AnimateContentEntrance()
    {
        try
        {
            var tt = new TranslateTransform { Y = 8 };
            _mainContent.RenderTransform = tt;
            _mainContent.Opacity = 0.0;

            var sb = new Storyboard();
            var fade = new DoubleAnimation { From = 0.0, To = 1.0, Duration = new Duration(TimeSpan.FromMilliseconds(160)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(fade, _mainContent);
            Storyboard.SetTargetProperty(fade, "Opacity");

            var slide = new DoubleAnimation { From = 8.0, To = 0.0, Duration = new Duration(TimeSpan.FromMilliseconds(180)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(slide, tt);
            Storyboard.SetTargetProperty(slide, "Y");

            sb.Children.Add(fade);
            sb.Children.Add(slide);
            sb.Begin();
        }
        catch { _mainContent.Opacity = 1.0; }
    }

    // ─── TAB 1: HOME (macOS Cards + Speed Dial + Cached Shelves) ───────────────
    private void EnsureDiscoverLoaded(bool force)
    {
        if (_discoverLoading || (_discoverLoaded && !force)) return;
        _discoverLoading = true;
        _ = Task.Run(async () =>
        {
            try
            {
                var songsTask = YtmClient.Shared.SearchTracksAsync("top hits trending songs", YtmSearchFilter.Songs, 16);
                var videosTask = YtmClient.Shared.SearchTracksAsync("official music video 2025", YtmSearchFilter.Videos, 12);
                await Task.WhenAll(songsTask, videosTask).ConfigureAwait(false);
                var songs = songsTask.Result;
                var videos = videosTask.Result;
                DispatcherQueue?.TryEnqueue(() =>
                {
                    _suggestedTracks = songs;
                    _musicVideos = videos;
                    _discoverLoaded = true;
                    _discoverLoading = false;
                    if (!_isYouTubeMode && !_showingHistory && !_showingEqualizer && _activeTab == HubTab.Home && string.IsNullOrWhiteSpace(_searchQuery) && _activeMoodIndex == 0)
                        RenderActiveView(animate: false);
                });
            }
            catch
            {
                DispatcherQueue?.TryEnqueue(() => _discoverLoading = false);
            }
        });
    }

    private void BuildHomeTab()
    {
        // Scrollable mood chips
        var moodScroll = new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var moodRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        for (int i = 0; i < DiscoverMoods.Length; i++)
        {
            int idx = i;
            var (label, query) = DiscoverMoods[i];
            bool selected = idx == _activeMoodIndex && string.IsNullOrWhiteSpace(_searchQuery);
            var chip = new Button
            {
                Content = label,
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(14, 5, 14, 5),
                FontSize = 11.5,
                FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
                Background = new SolidColorBrush(selected ? _tokens.Accent : _tokens.PillBg),
                Foreground = new SolidColorBrush(selected ? _tokens.OnAccent : _tokens.TextPrimary),
                BorderThickness = new Thickness(0)
            };
            chip.Click += (_, _) =>
            {
                _activeMoodIndex = idx;
                _suppressSearchChange = true;
                try { _searchBox.Text = ""; _searchQuery = ""; } finally { _suppressSearchChange = false; }
                RenderActiveView(animate: false);
            };
            moodRow.Children.Add(chip);
        }
        moodScroll.Content = moodRow;
        _mainContent.Children.Add(WrapHorizontalShelf(moodScroll, showArrows: false));

        // Search Results Mode (cached + debounced)
        string q = _searchQuery.Trim();
        if (!string.IsNullOrEmpty(q))
        {
            RenderCachedOrFetchSearch(q, YtmSearchFilter.Songs, isMood: false);
            return;
        }

        // Mood chip selection
        if (_activeMoodIndex > 0 && DiscoverMoods[_activeMoodIndex].Query is { } moodQuery)
        {
            RenderCachedOrFetchSearch(moodQuery, YtmSearchFilter.Songs, isMood: true);
            return;
        }

        // 1. Music Videos (16:9 shelf — click opens native zero-WebView FullscreenVideoWindow!)
        var visibleVideos = _musicVideos.Where(v => !_hiddenVideoIds.Contains(v.VideoId)).ToList();
        if (visibleVideos.Count > 0)
        {
            _mainContent.Children.Add(MakeSectionHeader("MUSIC VIDEOS"));
            _mainContent.Children.Add(MakeVideoShelf(visibleVideos));
        }

        // 2. Fetch SQLite history ONCE (reused for both Recently Played and Speed Dial — half the DB I/O).
        var history120 = HistoryManager.Shared.FetchHistory(120)
            .Where(h => string.IsNullOrEmpty(h.YtVideoId) || !_hiddenVideoIds.Contains(h.YtVideoId))
            .ToList();
        var recent = history120.Take(14).ToList();
        if (recent.Count > 0)
        {
            _mainContent.Children.Add(MakeSectionHeader("RECENTLY PLAYED"));
            _mainContent.Children.Add(MakeSquareShelf(recent.Select(h => new SpeedDialItem(
                h.YtVideoId ?? "", h.Title, string.IsNullOrEmpty(h.Artist) ? "Recently Played" : h.Artist,
                h.ArtworkUrl, h.Duration > 0 ? FormatTime(h.Duration) : "",
                () => { if (!string.IsNullOrEmpty(h.YtVideoId)) _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(h.YtVideoId, h.Title, h.Artist, h.ArtworkUrl, true); })).ToList(), 126));
        }

        // 3. Speed Dial 9-grid (3 columns × 3 rows, exact macOS YouTubeTasteStore decay algorithm)
        var speedDial = ComputeSpeedDial(
            history120,
            _suggestedTracks.Where(t => !_hiddenVideoIds.Contains(t.VideoId)).ToList(),
            9);
        if (speedDial.Count > 0)
        {
            _mainContent.Children.Add(MakeSectionHeader("SPEED DIAL"));
            var sdGrid = new Grid { ColumnSpacing = 12, RowSpacing = 6 };
            for (int c = 0; c < 3; c++) sdGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int rows = (int)Math.Ceiling(speedDial.Count / 3.0);
            for (int r = 0; r < rows; r++) sdGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            for (int i = 0; i < speedDial.Count; i++)
            {
                var item = speedDial[i];
                var rowCard = CreateCompactTrackRow(i + 1, item.VideoId, item.Title, item.Artist, item.ArtworkUrl, item.Duration, compact: true);
                Grid.SetColumn(rowCard, i % 3);
                Grid.SetRow(rowCard, i / 3);
                sdGrid.Children.Add(rowCard);
            }
            _mainContent.Children.Add(sdGrid);
        }

        // 4. Suggested For You (square artwork cards)
        var visibleSuggested = _suggestedTracks.Where(t => !_hiddenVideoIds.Contains(t.VideoId)).ToList();
        if (visibleSuggested.Count > 0)
        {
            _mainContent.Children.Add(MakeSectionHeader("SUGGESTED FOR YOU"));
            _mainContent.Children.Add(MakeSquareShelf(visibleSuggested.Select(t => new SpeedDialItem(
                t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration,
                () => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, true))).ToList(), 144));
        }
        else if (_discoverLoading)
        {
            _mainContent.Children.Add(new TextBlock { Text = "Loading fresh music from InnerTube…", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
        }
    }

    private void RenderCachedOrFetchSearch(string query, YtmSearchFilter filter, bool isMood)
    {
        if (_trackCache.TryGetValue(query, out var cached))
        {
            RenderTrackResults(query, cached, isMood);
            return;
        }
        var status = new TextBlock { Text = isMood ? $"Discovering {DiscoverMoods[_activeMoodIndex].Label}…" : $"Searching \"{query}\"…", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
        var host = new StackPanel { Spacing = 10 };
        _mainContent.Children.Add(status);
        _mainContent.Children.Add(host);

        int gen = ++_searchGen;
        _ = Task.Run(async () =>
        {
            try
            {
                var hits = await YtmClient.Shared.SearchTracksAsync(query, filter, 18).ConfigureAwait(false);
                DispatcherQueue?.TryEnqueue(() =>
                {
                    _trackCache[query] = hits;
                    if (gen != _searchGen || _isYouTubeMode || _activeTab != HubTab.Home) return;
                    status.Visibility = Visibility.Collapsed;
                    RenderTrackResultsInto(host, query, hits, isMood);
                });
            }
            catch (Exception ex)
            {
                DispatcherQueue?.TryEnqueue(() => { if (gen == _searchGen) status.Text = $"Search failed: {ex.Message}"; });
            }
        });
    }

    private void RenderTrackResults(string query, List<YtmTrackRef> hits, bool isMood)
    {
        var host = new StackPanel { Spacing = 12 };
        RenderTrackResultsInto(host, query, hits, isMood);
        _mainContent.Children.Add(host);
    }

    private void RenderTrackResultsInto(StackPanel host, string query, List<YtmTrackRef> hits, bool isMood)
    {
        if (hits.Count == 0)
        {
            host.Children.Add(new TextBlock { Text = "No results found.", FontSize = 12.5, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }
        if (!isMood)
        {
            var top = hits[0];
            host.Children.Add(MakeSectionHeader("TOP RESULT"));
            host.Children.Add(MakeTopResultCard(top));
            host.Children.Add(MakeSectionHeader("TOP SONGS"));
            var twoCol = new Grid { ColumnSpacing = 12, RowSpacing = 6 };
            twoCol.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            twoCol.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var rest = hits.Skip(1).Take(12).ToList();
            for (int r = 0; r < (rest.Count + 1) / 2; r++) twoCol.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (int i = 0; i < rest.Count; i++)
            {
                var t = rest[i];
                var card = CreateCompactTrackRow(i + 1, t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration, compact: true);
                Grid.SetColumn(card, i % 2);
                Grid.SetRow(card, i / 2);
                twoCol.Children.Add(card);
            }
            host.Children.Add(twoCol);
        }
        else
        {
            host.Children.Add(MakeSectionHeader(DiscoverMoods[_activeMoodIndex].Label.ToUpperInvariant()));
            host.Children.Add(MakeSquareShelf(hits.Select(t => new SpeedDialItem(
                t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration,
                () => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, true))).ToList(), 144));
        }
    }

    private Border MakeTopResultCard(YtmTrackRef t)
    {
        var card = MakeCard(new Thickness(16));
        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(82) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var art = CreateArtworkTile(82, 82, 10, t.ArtworkUrl, fallbackVideoId: t.VideoId);
        var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 3 };
        info.Children.Add(new TextBlock { Text = t.Title, FontSize = 18, FontWeight = Microsoft.UI.Text.FontWeights.Bold, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        info.Children.Add(new TextBlock { Text = $"Song · {t.Artist}", FontSize = 12.5, Foreground = new SolidColorBrush(_tokens.TextSecondary) });

        var playBtn = new Button { Content = "Play", Padding = new Thickness(18, 8, 18, 8), CornerRadius = new CornerRadius(18), Background = new SolidColorBrush(_tokens.Accent), Foreground = new SolidColorBrush(_tokens.OnAccent), FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
        playBtn.Click += (_, _) => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, true);
        Action playTop = () => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, true);
        var moreBtn = MakeHubMoreButton(() => BuildOnlineTrackMenu(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration, playTop));
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        actions.Children.Add(playBtn);
        actions.Children.Add(moreBtn);

        Grid.SetColumn(art, 0); Grid.SetColumn(info, 1); Grid.SetColumn(actions, 2);
        grid.Children.Add(art); grid.Children.Add(info); grid.Children.Add(actions);
        card.Child = grid;
        card.Tapped += (_, _) => playTop();
        UiCursorHelper.SetHandCursor(card);
        AttachOnlineTrackMenu(card, t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration, playTop);
        return card;
    }

    private FrameworkElement MakeSquareShelf(List<SpeedDialItem> items, double tileWidth)
    {
        var scroller = new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        foreach (var item in items)
        {
            var card = new Border { Width = tileWidth + 12, CornerRadius = new CornerRadius(12), Padding = new Thickness(6), Background = new SolidColorBrush(_tokens.CardBg), BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(_tokens.Divider) };
            var stack = new StackPanel { Spacing = 6 };
            stack.Children.Add(CreateArtworkTile(tileWidth, tileWidth, 9, item.ArtworkUrl, fallbackVideoId: item.VideoId));
            stack.Children.Add(new TextBlock { Text = item.Title, FontSize = 12.2, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            stack.Children.Add(new TextBlock { Text = item.Artist, FontSize = 10.5, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            card.Child = stack;
            var play = item.Play;
            card.Tapped += (_, _) => play();
            UiCursorHelper.SetHandCursor(card);
            AttachOnlineTrackMenu(card, item.VideoId, item.Title, item.Artist, item.ArtworkUrl, item.Duration, play);
            row.Children.Add(card);
        }
        scroller.Content = row;
        return WrapHorizontalShelf(scroller, showArrows: true);
    }

    private FrameworkElement MakeVideoShelf(List<YtmTrackRef> videos)
    {
        var scroller = new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        foreach (var v in videos)
        {
            var card = new Border { Width = 224, CornerRadius = new CornerRadius(12), Padding = new Thickness(6), Background = new SolidColorBrush(_tokens.CardBg), BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(_tokens.Divider) };
            var stack = new StackPanel { Spacing = 6 };
            stack.Children.Add(CreateArtworkTile(212, 119, 9, v.ArtworkUrl, fallbackVideoId: v.VideoId));
            stack.Children.Add(new TextBlock { Text = v.Title, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            stack.Children.Add(new TextBlock { Text = v.Artist, FontSize = 10.5, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            card.Child = stack;
            string vid = v.VideoId, vTitle = v.Title, vArtist = v.Artist, vArt = v.ArtworkUrl, vDur = v.Duration;
            // Exact macOS behavior: Music Video cards play natively in zero-WebView FullscreenVideoWindow (InnerTube MP4).
            Action playVideo = () => FullscreenVideoWindow.ShowInstance(vid, vTitle, vArtist, vArt);
            card.Tapped += (_, _) => playVideo();
            UiCursorHelper.SetHandCursor(card);
            AttachOnlineTrackMenu(card, vid, vTitle, vArtist, vArt, vDur, playVideo, isVideo: true);
            row.Children.Add(card);
        }
        scroller.Content = row;
        return WrapHorizontalShelf(scroller, showArrows: true);
    }

    /// <summary>
    /// macOS-style horizontal shelf wrapper:
    /// - Forwards normal vertical mouse wheel to _mainScroll so shelves never trap vertical scrolling
    /// - Supports Shift+Wheel and horizontal tilt wheel for smooth horizontal scrolling
    /// - Shows fading left/right arrow pills on hover when more items exist off-screen
    /// </summary>
    private Grid WrapHorizontalShelf(ScrollViewer scroller, bool showArrows)
    {
        var host = new Grid();
        host.Children.Add(scroller);

        scroller.AddHandler(UIElement.PointerWheelChangedEvent, new PointerEventHandler((_, e) =>
        {
            var pt = e.GetCurrentPoint(scroller);
            var props = pt.Properties;
            double delta = props.MouseWheelDelta;
            bool shiftDown = (e.KeyModifiers & global::Windows.System.VirtualKeyModifiers.Shift) != 0;

            if (props.IsHorizontalMouseWheel)
            {
                double nextX = Math.Clamp(scroller.HorizontalOffset + delta * 1.4, 0, Math.Max(0, scroller.ScrollableWidth));
                scroller.ChangeView(nextX, null, null, disableAnimation: false);
                e.Handled = true;
            }
            else if (shiftDown)
            {
                double nextX = Math.Clamp(scroller.HorizontalOffset - delta * 1.6, 0, Math.Max(0, scroller.ScrollableWidth));
                scroller.ChangeView(nextX, null, null, disableAnimation: false);
                e.Handled = true;
            }
            else
            {
                double nextY = Math.Clamp(_mainScroll.VerticalOffset - delta * 1.2, 0, Math.Max(0, _mainScroll.ScrollableHeight));
                _mainScroll.ChangeView(null, nextY, null, disableAnimation: true);
                e.Handled = true;
            }
        }), handledEventsToo: true);

        // Hold left mouse button & drag sideways to scroll shelves smoothly (exact macOS trackpad/mouse feel).
        bool dragging = false;
        double dragStartX = 0;
        double dragStartOffset = 0;
        scroller.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, e) =>
        {
            var pt = e.GetCurrentPoint(scroller);
            if (!pt.Properties.IsLeftButtonPressed) return;
            dragging = true;
            dragStartX = pt.Position.X;
            dragStartOffset = scroller.HorizontalOffset;
            scroller.CapturePointer(e.Pointer);
        }), handledEventsToo: true);
        scroller.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler((_, e) =>
        {
            if (!dragging) return;
            double dx = e.GetCurrentPoint(scroller).Position.X - dragStartX;
            if (Math.Abs(dx) > 5)
            {
                double nextX = Math.Clamp(dragStartOffset - dx, 0, Math.Max(0, scroller.ScrollableWidth));
                scroller.ChangeView(nextX, null, null, disableAnimation: true);
            }
        }), handledEventsToo: true);
        scroller.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, e) =>
        {
            if (!dragging) return;
            dragging = false;
            scroller.ReleasePointerCapture(e.Pointer);
        }), handledEventsToo: true);
        scroller.AddHandler(UIElement.PointerCaptureLostEvent, new PointerEventHandler((_, _) => dragging = false), handledEventsToo: true);

        if (!showArrows)
            return host;

        bool hovering = false;

        Button MakeArrow(string glyph, HorizontalAlignment align)
        {
            var btn = new Button
            {
                Width = 30,
                Height = 30,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(15),
                HorizontalAlignment = align,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = align == HorizontalAlignment.Left ? new Thickness(6, 0, 0, 0) : new Thickness(0, 0, 6, 0),
                Opacity = 0,
                IsHitTestVisible = false,
                BorderThickness = new Thickness(1),
                Background = new SolidColorBrush(_tokens.IsLight ? Color.FromArgb(230, 245, 247, 246) : Color.FromArgb(220, 20, 20, 26)),
                BorderBrush = new SolidColorBrush(_tokens.Divider),
                Content = new FontIcon { Glyph = glyph, FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextPrimary) }
            };
            btn.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(160) };
            return btn;
        }

        var leftBtn = MakeArrow("\uE76B", HorizontalAlignment.Left);
        var rightBtn = MakeArrow("\uE76C", HorizontalAlignment.Right);

        void UpdateArrows()
        {
            bool canLeft = hovering && scroller.HorizontalOffset > 2;
            bool canRight = hovering && scroller.ScrollableWidth > 2 && scroller.HorizontalOffset < scroller.ScrollableWidth - 2;
            leftBtn.Opacity = canLeft ? 1 : 0;
            leftBtn.IsHitTestVisible = canLeft;
            rightBtn.Opacity = canRight ? 1 : 0;
            rightBtn.IsHitTestVisible = canRight;
        }

        leftBtn.Click += (_, _) =>
        {
            double step = Math.Max(260, scroller.ViewportWidth * 0.78);
            scroller.ChangeView(Math.Max(0, scroller.HorizontalOffset - step), null, null, disableAnimation: false);
        };
        rightBtn.Click += (_, _) =>
        {
            double step = Math.Max(260, scroller.ViewportWidth * 0.78);
            scroller.ChangeView(Math.Min(scroller.ScrollableWidth, scroller.HorizontalOffset + step), null, null, disableAnimation: false);
        };

        host.PointerEntered += (_, _) => { hovering = true; UpdateArrows(); };
        host.PointerExited += (_, _) => { hovering = false; UpdateArrows(); };
        scroller.ViewChanged += (_, _) => UpdateArrows();
        scroller.SizeChanged += (_, _) => UpdateArrows();

        host.Children.Add(leftBtn);
        host.Children.Add(rightBtn);
        return host;
    }

    private Border CreateCompactTrackRow(int index, string videoId, string title, string artist, string artworkUrl, string duration, bool compact = false, string? removeFromPlaylistItemId = null, string? removeFromPlaylistId = null)
    {
        var card = MakeCard(compact ? new Thickness(8, 6, 8, 6) : new Thickness(10, 8, 8, 8));
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(compact ? 18 : 22) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(compact ? 38 : 44) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        double sz = compact ? 38 : 44;
        var num = new TextBlock { Text = index.ToString(), FontSize = 11, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
        var art = CreateArtworkTile(sz, sz, 7, artworkUrl, fallbackVideoId: videoId);
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = title, FontSize = compact ? 12.2 : 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        text.Children.Add(new TextBlock { Text = artist, FontSize = compact ? 10.5 : 11, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var durTb = new TextBlock { Text = duration, FontSize = 10.5, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
        Action playNow = () => { if (!string.IsNullOrEmpty(videoId)) _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(videoId, title, artist, artworkUrl, true); };
        var moreBtn = MakeHubMoreButton(() => BuildOnlineTrackMenu(
            videoId, title, artist, artworkUrl, duration, playNow,
            removeFromPlaylistItemId: removeFromPlaylistItemId,
            removeFromPlaylistId: removeFromPlaylistId));

        Grid.SetColumn(num, 0); Grid.SetColumn(art, 1); Grid.SetColumn(text, 2); Grid.SetColumn(durTb, 3); Grid.SetColumn(moreBtn, 4);
        grid.Children.Add(num); grid.Children.Add(art); grid.Children.Add(text); grid.Children.Add(durTb); grid.Children.Add(moreBtn);
        card.Child = grid;
        card.Tapped += (_, _) => playNow();
        UiCursorHelper.SetHandCursor(card);
        AttachOnlineTrackMenu(card, videoId, title, artist, artworkUrl, duration, playNow,
            removeFromPlaylistItemId: removeFromPlaylistItemId,
            removeFromPlaylistId: removeFromPlaylistId);
        return card;
    }

    private Button MakeHubMoreButton(Func<MenuFlyout> buildMenu)
    {
        var btn = new Button
        {
            Width = 30,
            Height = 30,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(15),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent),
            VerticalAlignment = VerticalAlignment.Center,
            Content = new FontIcon
            {
                Glyph = "\uE712",
                FontSize = 13,
                Foreground = new SolidColorBrush(_tokens.TextSecondary)
            }
        };
        ToolTipService.SetToolTip(btn, "More options · Add to Playlist");
        UiCursorHelper.SetHandCursor(btn);
        btn.Tapped += (_, e) => e.Handled = true;
        btn.Click += (_, _) => buildMenu().ShowAt(btn);
        return btn;
    }

    // ─── Right-Click Context Menus (Exact macOS LiquidGlassDockWindowController) ───
    private void AttachOnlineTrackMenu(
        FrameworkElement target,
        string videoId,
        string title,
        string artist,
        string artworkUrl,
        string durationText,
        Action onPlayNow,
        bool isVideo = false,
        string? removeFromPlaylistItemId = null,
        string? removeFromPlaylistId = null)
    {
        target.RightTapped += (_, e) =>
        {
            e.Handled = true;
            BuildOnlineTrackMenu(videoId, title, artist, artworkUrl, durationText, onPlayNow, isVideo, removeFromPlaylistItemId, removeFromPlaylistId)
                .ShowAt(target, e.GetPosition(target));
        };
    }

    private MenuFlyout BuildOnlineTrackMenu(
        string videoId,
        string title,
        string artist,
        string artworkUrl,
        string durationText,
        Action onPlayNow,
        bool isVideo = false,
        string? removeFromPlaylistItemId = null,
        string? removeFromPlaylistId = null)
    {
        string cleanVid = (videoId ?? "").Trim();
        var menu = new MenuFlyout();

        menu.Items.Add(new MenuFlyoutItem { Text = string.IsNullOrWhiteSpace(artist) ? title : $"{title} — {artist}", IsEnabled = false });
        menu.Items.Add(new MenuFlyoutSeparator());

        var playItem = new MenuFlyoutItem { Text = "Play Now", Icon = new FontIcon { Glyph = "\uE768" } };
        playItem.Click += (_, _) => onPlayNow();
        menu.Items.Add(playItem);

        if (!string.IsNullOrEmpty(cleanVid))
        {
            if (isVideo)
            {
                var ytItem = new MenuFlyoutItem { Text = "Open in YouTube", Icon = new FontIcon { Glyph = "\uE714" } };
                ytItem.Click += (_, _) => EnterYouTubeMode($"https://www.youtube.com/watch?v={cleanVid}");
                menu.Items.Add(ytItem);
            }

            var playNext = new MenuFlyoutItem { Text = "Play Next", Icon = new FontIcon { Glyph = "\uE893" } };
            playNext.Click += (_, _) =>
            {
                BridgePlayerEngine.Shared.EnqueueUserNext(cleanVid, title, artist, artworkUrl);
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"⏭ Play Next: {title}");
            };
            menu.Items.Add(playNext);

            var addQueue = new MenuFlyoutItem { Text = "Add to Queue", Icon = new FontIcon { Glyph = "\uE710" } };
            addQueue.Click += (_, _) =>
            {
                BridgePlayerEngine.Shared.AppendToQueue(cleanVid, title, artist, artworkUrl);
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"➕ Added to Queue: {title}");
            };
            menu.Items.Add(addQueue);

            menu.Items.Add(new MenuFlyoutSeparator());
        }

        var addSub = new MenuFlyoutSubItem { Text = "Add to Playlist", Icon = new FontIcon { Glyph = "\uE8FD" } };
        var pls = PlaylistManager.Shared.FetchPlaylists().Where(p => !p.IsSmart).ToList();
        if (pls.Count == 0)
        {
            addSub.Items.Add(new MenuFlyoutItem { Text = "No playlists yet", IsEnabled = false });
        }
        else
        {
            foreach (var pl in pls)
            {
                var plCopy = pl;
                var pi = new MenuFlyoutItem { Text = pl.Name };
                pi.Click += (_, _) =>
                {
                    PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                        Id: Guid.NewGuid().ToString(), PlaylistId: plCopy.Id, SortOrder: plCopy.ItemCount,
                        RefType: "yt", RefId: cleanVid, YtVideoId: string.IsNullOrEmpty(cleanVid) ? null : cleanVid, YtSetVideoId: null,
                        Title: title, Artist: artist, ArtworkUrl: artworkUrl, Duration: durationText,
                        DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                    _playlistCollageCache.Remove(plCopy.Id);
                    if (_cachedDetailPlaylistId == plCopy.Id) _cachedDetailItems = [];
                    FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"✓ Added to {plCopy.Name}");
                };
                addSub.Items.Add(pi);
            }
        }
        addSub.Items.Add(new MenuFlyoutSeparator());
        var newPlItem = new MenuFlyoutItem { Text = "New Playlist…", Icon = new FontIcon { Glyph = "\uE710" } };
        newPlItem.Click += async (_, _) => await PromptCreatePlaylistAsync(plId => new PlaylistItemRecord(
            Id: Guid.NewGuid().ToString(), PlaylistId: plId, SortOrder: 0,
            RefType: "yt", RefId: cleanVid, YtVideoId: string.IsNullOrEmpty(cleanVid) ? null : cleanVid, YtSetVideoId: null,
            Title: title, Artist: artist, ArtworkUrl: artworkUrl, Duration: durationText,
            DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
        addSub.Items.Add(newPlItem);
        menu.Items.Add(addSub);

        if (!string.IsNullOrEmpty(cleanVid))
        {
            var dlItem = new MenuFlyoutItem { Text = "Download Track", Icon = new FontIcon { Glyph = "\uE896" } };
            dlItem.Click += (_, _) =>
            {
                DownloadManager.Shared.DownloadTrack(cleanVid, title, artist, artworkUrl);
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"⬇ Downloading: {title}");
            };
            menu.Items.Add(dlItem);

            menu.Items.Add(new MenuFlyoutSeparator());
            bool liked = LikedSongsManager.Shared.IsLiked(cleanVid);
            var likeItem = new MenuFlyoutItem { Text = liked ? "Remove from Liked Songs" : "Like", Icon = new FontIcon { Glyph = liked ? "\uEB52" : "\uEB51" } };
            likeItem.Click += (_, _) => LikedSongsManager.Shared.RecordOnlineLikeToggle(!liked, cleanVid, title, artist, "", artworkUrl, 0);
            menu.Items.Add(likeItem);
        }

        if (!string.IsNullOrEmpty(removeFromPlaylistItemId) && !string.IsNullOrEmpty(removeFromPlaylistId))
        {
            var remPl = new MenuFlyoutItem { Text = "Remove from Playlist", Icon = new FontIcon { Glyph = "\uE74D" } };
            remPl.Click += (_, _) =>
            {
                LocalDatabaseManager.Shared.RemovePlaylistItem(removeFromPlaylistItemId, removeFromPlaylistId);
                _cachedDetailItems = [];
                _playlistCollageCache.Remove(removeFromPlaylistId);
                RenderActiveView(animate: false);
            };
            menu.Items.Add(remPl);
        }

        var histMatches = HistoryManager.Shared.FetchHistory(200)
            .Where(h => (!string.IsNullOrEmpty(cleanVid) && h.YtVideoId == cleanVid)
                     || (string.Equals(h.Title, title, StringComparison.OrdinalIgnoreCase) && string.Equals(h.Artist, artist, StringComparison.OrdinalIgnoreCase)))
            .ToList();
        if (histMatches.Count > 0)
        {
            var remHist = new MenuFlyoutItem { Text = "Remove from History", Icon = new FontIcon { Glyph = "\uE81C" } };
            remHist.Click += (_, _) =>
            {
                foreach (var h in histMatches) HistoryManager.Shared.DeleteHistoryItem(h.Id);
                if (_showingHistory) ShowHistoryView();
                else RenderActiveView(animate: false);
            };
            menu.Items.Add(remHist);
        }

        if (!string.IsNullOrEmpty(cleanVid))
        {
            var hideItem = new MenuFlyoutItem { Text = "Not Interested", Icon = new FontIcon { Glyph = "\uE8E0" } };
            hideItem.Click += (_, _) =>
            {
                _hiddenVideoIds.Add(cleanVid);
                if (!_showingHistory && !_showingEqualizer) RenderActiveView(animate: false);
            };
            menu.Items.Add(hideItem);
        }

        return menu;
    }

    private void AttachLocalTrackMenu(FrameworkElement target, LocalTrack track, List<LocalTrack> queue)
    {
        target.RightTapped += (_, e) =>
        {
            e.Handled = true;
            BuildLocalTrackMenu(track, queue).ShowAt(target, e.GetPosition(target));
        };
    }

    private MenuFlyout BuildLocalTrackMenu(LocalTrack track, List<LocalTrack> queue)
    {
        var menu = new MenuFlyout();
        menu.Items.Add(new MenuFlyoutItem { Text = string.IsNullOrWhiteSpace(track.Artist) ? track.Title : $"{track.Title} — {track.Artist}", IsEnabled = false });
        menu.Items.Add(new MenuFlyoutSeparator());

        var playItem = new MenuFlyoutItem { Text = "Play Now", Icon = new FontIcon { Glyph = "\uE768" } };
        playItem.Click += (_, _) => NowPlayingManager.Shared.PlayOfflineTrackDirect(track, queue);
        menu.Items.Add(playItem);

        var nextItem = new MenuFlyoutItem { Text = "Play Next", Icon = new FontIcon { Glyph = "\uE893" } };
        nextItem.Click += (_, _) => { NativeAudioPlayer.Shared.PlayNext(track); FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"⏭ Play Next: {track.Title}"); };
        menu.Items.Add(nextItem);

        var queueItem = new MenuFlyoutItem { Text = "Add to Queue", Icon = new FontIcon { Glyph = "\uE710" } };
        queueItem.Click += (_, _) => { NativeAudioPlayer.Shared.AppendToQueue(track); FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"➕ Added to Queue: {track.Title}"); };
        menu.Items.Add(queueItem);

        menu.Items.Add(new MenuFlyoutSeparator());
        var addSub = new MenuFlyoutSubItem { Text = "Add to Playlist", Icon = new FontIcon { Glyph = "\uE8FD" } };
        var pls = PlaylistManager.Shared.FetchPlaylists().Where(p => !p.IsSmart).ToList();
        string durStr = track.Duration > 0 ? FormatTime(track.Duration) : "";
        if (pls.Count == 0) addSub.Items.Add(new MenuFlyoutItem { Text = "No playlists yet", IsEnabled = false });
        else
        {
            foreach (var pl in pls)
            {
                var plCopy = pl;
                var pi = new MenuFlyoutItem { Text = pl.Name };
                pi.Click += (_, _) =>
                {
                    PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                        Id: Guid.NewGuid().ToString(), PlaylistId: plCopy.Id, SortOrder: plCopy.ItemCount,
                        RefType: "local", RefId: track.FilePath, YtVideoId: track.YtVideoId, YtSetVideoId: null,
                        Title: track.Title, Artist: track.Artist, ArtworkUrl: "", Duration: durStr,
                        DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                    FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"✓ Added to {plCopy.Name}");
                };
                addSub.Items.Add(pi);
            }
        }
        addSub.Items.Add(new MenuFlyoutSeparator());
        var newPlItem = new MenuFlyoutItem { Text = "New Playlist…", Icon = new FontIcon { Glyph = "\uE710" } };
        newPlItem.Click += async (_, _) => await PromptCreatePlaylistAsync(plId => new PlaylistItemRecord(
            Id: Guid.NewGuid().ToString(), PlaylistId: plId, SortOrder: 0,
            RefType: "local", RefId: track.FilePath, YtVideoId: track.YtVideoId, YtSetVideoId: null,
            Title: track.Title, Artist: track.Artist, ArtworkUrl: "", Duration: durStr,
            DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
        addSub.Items.Add(newPlItem);
        menu.Items.Add(addSub);

        menu.Items.Add(new MenuFlyoutSeparator());
        var delItem = new MenuFlyoutItem { Text = "Delete Track…", Icon = new FontIcon { Glyph = "\uE74D" } };
        delItem.Click += async (_, _) =>
        {
            var dlg = new ContentDialog
            {
                Title = $"Delete \"{track.Title}\"?",
                Content = "This removes the audio file from disk and your Mooziac library.",
                PrimaryButtonText = "Delete",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
                XamlRoot = _root.XamlRoot
            };
            if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;
            try { if (File.Exists(track.FilePath)) File.Delete(track.FilePath); } catch { }
            LocalDatabaseManager.Shared.DeleteTracks([track.FilePath]);
            RenderActiveView(animate: false);
        };
        menu.Items.Add(delItem);

        return menu;
    }

    private Border CreateArtworkTile(double width, double height, double radius, string? urlOrPath, string? localFile = null, string? fallbackVideoId = null)
    {
        var border = new Border
        {
            Width = width,
            Height = height,
            CornerRadius = new CornerRadius(radius),
            Background = new SolidColorBrush(Color.FromArgb(24, 255, 255, 255))
        };
        string cacheKey = !string.IsNullOrWhiteSpace(urlOrPath) ? urlOrPath : (fallbackVideoId ?? "");
        if (!string.IsNullOrWhiteSpace(cacheKey) && _hubArtCache.TryGetValue(cacheKey, out var cached))
        {
            border.Background = new ImageBrush { ImageSource = cached, Stretch = Stretch.UniformToFill };
            return border;
        }
        _ = ApplyArtworkBrushAsync(border, urlOrPath, localFile, fallbackVideoId);
        return border;
    }

    private async Task ApplyArtworkBrushAsync(Border target, string? urlOrPath, string? localFile = null, string? fallbackVideoId = null, UIElement? hideChild = null)
    {
        try
        {
            string cacheKey = !string.IsNullOrWhiteSpace(urlOrPath) ? urlOrPath : (fallbackVideoId ?? "");
            if (!string.IsNullOrWhiteSpace(cacheKey) && _hubArtCache.TryGetValue(cacheKey, out var cached))
            {
                DispatcherQueue?.TryEnqueue(() =>
                {
                    target.Background = new ImageBrush { ImageSource = cached, Stretch = Stretch.UniformToFill };
                    if (hideChild is not null) hideChild.Visibility = Visibility.Collapsed;
                });
                return;
            }
            var res = await AppArtworkHelper.Shared.LoadArtworkAsync(urlOrPath, localFile, fallbackVideoId: fallbackVideoId);
            if (!res.IsDefaultPlaceholder && res.ImageSource is not null)
            {
                if (!string.IsNullOrWhiteSpace(cacheKey) && _hubArtCache.Count < 300)
                    _hubArtCache[cacheKey] = res.ImageSource;
                DispatcherQueue?.TryEnqueue(() =>
                {
                    target.Background = new ImageBrush { ImageSource = res.ImageSource, Stretch = Stretch.UniformToFill };
                    if (hideChild is not null) hideChild.Visibility = Visibility.Collapsed;
                });
            }
        }
        catch { }
    }

    private static List<SpeedDialItem> ComputeSpeedDial(List<HistoryRecord> history, List<YtmTrackRef> discover, int limit)
    {
        var scored = new Dictionary<string, (SpeedDialItem Item, string ArtistKey, double Score)>(StringComparer.OrdinalIgnoreCase);
        for (int i = 0; i < history.Count; i++)
        {
            var h = history[i];
            if (string.IsNullOrWhiteSpace(h.YtVideoId)) continue;
            double recency = Math.Pow(0.93, i);
            string key = h.YtVideoId;
            if (scored.TryGetValue(key, out var existing))
            {
                scored[key] = (existing.Item, existing.ArtistKey, existing.Score + recency + 0.35);
            }
            else
            {
                var item = new SpeedDialItem(
                    h.YtVideoId, h.Title, h.Artist, h.ArtworkUrl, h.Duration > 0 ? FormatTime(h.Duration) : "",
                    () => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(h.YtVideoId, h.Title, h.Artist, h.ArtworkUrl, true));
                scored[key] = (item, h.Artist.Trim().ToLowerInvariant(), recency);
            }
        }

        var result = new List<SpeedDialItem>();
        var perArtist = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var entry in scored.Values.OrderByDescending(v => v.Score))
        {
            if (result.Count >= limit) break;
            if (!string.IsNullOrEmpty(entry.ArtistKey) && perArtist.GetValueOrDefault(entry.ArtistKey) >= 2) continue;
            result.Add(entry.Item);
            if (!string.IsNullOrEmpty(entry.ArtistKey)) perArtist[entry.ArtistKey] = perArtist.GetValueOrDefault(entry.ArtistKey) + 1;
        }

        foreach (var t in discover)
        {
            if (result.Count >= limit) break;
            if (result.Any(r => r.VideoId == t.VideoId)) continue;
            result.Add(new SpeedDialItem(
                t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration,
                () => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, true)));
        }
        return result;
    }

    private static string TimeOfDayGreeting() => DateTime.Now.Hour switch
    {
        >= 5 and <= 11 => "Good morning",
        >= 12 and <= 16 => "Good afternoon",
        >= 17 and <= 21 => "Good evening",
        _ => "Good night"
    };

    private static string FormatTime(double sec)
    {
        if (double.IsNaN(sec) || sec <= 0) return "";
        int total = (int)Math.Round(sec);
        return $"{total / 60}:{total % 60:00}";
    }

    private async Task PromptCreatePlaylistAsync(Func<string, PlaylistItemRecord>? buildInitialItem = null)
    {
        var box = new TextBox { PlaceholderText = "Playlist name..." };
        var dlg = new ContentDialog
        {
            Title = "New Playlist",
            Content = box,
            PrimaryButtonText = "Create",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = _root.XamlRoot,
            RequestedTheme = _tokens.IsLight ? ElementTheme.Light : ElementTheme.Dark
        };
        if (await dlg.ShowAsync() == ContentDialogResult.Primary && !string.IsNullOrWhiteSpace(box.Text))
        {
            string name = box.Text.Trim();
            string? newPlId = PlaylistManager.Shared.CreatePlaylist(name);
            if (!string.IsNullOrEmpty(newPlId) && buildInitialItem != null)
            {
                PlaylistManager.Shared.AppendTrack(buildInitialItem(newPlId));
                _playlistCollageCache.Remove(newPlId);
                if (_cachedDetailPlaylistId == newPlId) _cachedDetailItems = [];
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"✓ Added to {name}");
            }
            RenderActiveView(animate: false);
        }
    }

    // ─── TAB 2: PLAYLISTS (Exact macOS 2x2 Collage Grid + Auto Picks + Badges) ─
    private void BuildPlaylistsTab()
    {
        if (_selectedPlaylist is { } activePl)
        {
            BuildPlaylistDetailView(activePl);
            return;
        }

        string filter = _searchQuery.Trim();
        var smartPls = PlaylistManager.Shared.FetchSmartPlaylists()
            .Where(pl => string.IsNullOrEmpty(filter) || pl.Name.Contains(filter, StringComparison.OrdinalIgnoreCase))
            .ToList();
        var userPls = PlaylistManager.Shared.FetchPlaylists()
            .Where(pl => !pl.IsSmart && (string.IsNullOrEmpty(filter) || pl.Name.Contains(filter, StringComparison.OrdinalIgnoreCase)))
            .ToList();

        // 1. AUTO PICKS (exact macOS 4-card grid: Liked Songs, Recently Added, Recently Played, Offline Library)
        var autoCards = new List<FrameworkElement>();
        var likedSongs = LikedSongsManager.Shared.FetchLikedSongs();
        if (string.IsNullOrEmpty(filter) || "Liked Songs".Contains(filter, StringComparison.OrdinalIgnoreCase))
        {
            var likedArts = likedSongs.Select(l => l.ArtworkUrl).Where(u => !string.IsNullOrWhiteSpace(u)).Take(4).ToList();
            string likedCount = likedSongs.Count == 1 ? "1 liked song" : $"{likedSongs.Count} liked songs";
            autoCards.Add(MakePlaylistGridCard("Liked Songs", likedCount, "LIKED", "\uEB52", likedArts, "", () =>
            {
                _headerTitle.Text = "Liked Songs";
                _headerSubtitle.Text = likedCount;
                _mainContent.Children.Clear();
                var back = new Button { Content = "← All Playlists", Padding = new Thickness(10, 4, 10, 4) };
                back.Click += (_, _) => RenderActiveView(animate: false);
                _mainContent.Children.Add(back);
                if (likedSongs.Count == 0)
                {
                    _mainContent.Children.Add(new TextBlock { Text = "No liked songs yet — tap ♥ on any song.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
                    return;
                }
                for (int i = 0; i < likedSongs.Count; i++)
                {
                    var ls = likedSongs[i];
                    _mainContent.Children.Add(CreateCompactTrackRow(i + 1, ls.VideoId, ls.Title, ls.Artist, ls.ArtworkUrl, ls.Duration > 0 ? FormatTime(ls.Duration) : ""));
                }
            }));
        }

        foreach (var sp in smartPls)
        {
            var plCopy = sp;
            string badge = sp.Id == "smart_recently_added" ? "NEW" : (sp.Id == "smart_offline_ready" ? "OFFLINE" : "");
            string glyph = sp.Id == "smart_offline_ready" ? "\uE896" : (sp.Id == "smart_recently_played" ? "\uE81C" : "\uE8D6");
            string sub = sp.Id == "smart_offline_ready"
                ? $"{sp.ItemCount} {(sp.ItemCount == 1 ? "song" : "songs")} · Local"
                : $"{sp.ItemCount} {(sp.ItemCount == 1 ? "song" : "songs")} · Auto";
            autoCards.Add(MakePlaylistGridCard(sp.Name, sub, badge, glyph, [], sp.ArtworkPath, () =>
            {
                _selectedPlaylist = plCopy;
                _playlistDetailVisibleCount = PlaylistPageSize;
                RenderActiveView(animate: false);
            }, asyncPlaylistIdForCollage: sp.Id));
        }

        if (autoCards.Count > 0)
        {
            _mainContent.Children.Add(MakeSectionHeader("AUTO PICKS"));
            _mainContent.Children.Add(BuildResponsiveCardGrid(autoCards, 5));
        }

        // 2. YOUR PLAYLISTS header + compact Import File / Import Link pills (clean macOS layout!)
        var plHdr = new Grid { ColumnSpacing = 8, Margin = new Thickness(0, 4, 0, 0) };
        plHdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        plHdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        plHdr.Children.Add(MakeSectionHeader("YOUR PLAYLISTS"));
        var actionPills = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var impFileBtn = new Button { Content = "Import File", FontSize = 11, Padding = new Thickness(10, 4, 10, 4), CornerRadius = new CornerRadius(14) };
        impFileBtn.Click += async (_, _) => await ImportPlaylistFileAsync();
        var impLinkBtn = new Button { Content = "Import Link", FontSize = 11, Padding = new Thickness(10, 4, 10, 4), CornerRadius = new CornerRadius(14) };
        var spToggleBar = new StackPanel { Spacing = 6, Visibility = Visibility.Collapsed };
        var spRow = new Grid { ColumnSpacing = 8 };
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var spBox = new TextBox { PlaceholderText = "Paste Spotify playlist URL (open.spotify.com/playlist/... or spotify.link/...)" };
        var spBtn = new Button { Content = "Import", Padding = new Thickness(12, 5, 12, 5) };
        var spStatus = new TextBlock { FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        impLinkBtn.Click += (_, _) => spToggleBar.Visibility = spToggleBar.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        spBtn.Click += async (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(spBox.Text)) return;
            spBtn.IsEnabled = false;
            spStatus.Visibility = Visibility.Visible;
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
                                Id: Guid.NewGuid().ToString(), PlaylistId: newPlId, SortOrder: matched,
                                RefType: "online", RefId: hit.VideoId, YtVideoId: hit.VideoId, YtSetVideoId: null,
                                Title: hit.Title, Artist: hit.Artist, ArtworkUrl: hit.ArtworkUrl, Duration: hit.Duration,
                                DateAdded: DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                            matched++;
                        }
                    }
                }
                spStatus.Text = $"Saved \"{data.Name}\" — matched {matched}/{data.Tracks.Count} tracks.";
                RenderActiveView(animate: false);
            }
            catch (Exception ex) { spStatus.Text = $"Import failed: {ex.Message}"; }
            finally { spBtn.IsEnabled = true; }
        };
        Grid.SetColumn(spBox, 0); Grid.SetColumn(spBtn, 1);
        spRow.Children.Add(spBox); spRow.Children.Add(spBtn);
        spToggleBar.Children.Add(spRow); spToggleBar.Children.Add(spStatus);
        actionPills.Children.Add(impFileBtn);
        actionPills.Children.Add(impLinkBtn);
        Grid.SetColumn(actionPills, 1);
        plHdr.Children.Add(actionPills);
        _mainContent.Children.Add(plHdr);
        _mainContent.Children.Add(spToggleBar);

        if (userPls.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No playlists yet. Click \"+ New Playlist\" above.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }
        var userCards = new List<FrameworkElement>();
        foreach (var pl in userPls)
        {
            var plCopy = pl;
            string countLbl = pl.ItemCount == 1 ? "1 song" : $"{pl.ItemCount} songs";
            var card = MakePlaylistGridCard(pl.Name, countLbl, pl.Synced ? "SYNCED" : "", "\uE8D6", [], pl.ArtworkPath, () =>
            {
                _selectedPlaylist = plCopy;
                _playlistDetailVisibleCount = PlaylistPageSize;
                RenderActiveView(animate: false);
            }, asyncPlaylistIdForCollage: pl.Id);
            card.RightTapped += (_, e) =>
            {
                e.Handled = true;
                var m = new MenuFlyout();
                var del = new MenuFlyoutItem { Text = "Delete Playlist", Icon = new FontIcon { Glyph = "\uE74D" } };
                del.Click += (_, _) => { PlaylistManager.Shared.DeletePlaylist(plCopy.Id); _playlistCollageCache.Remove(plCopy.Id); RenderActiveView(animate: false); };
                m.Items.Add(del);
                m.ShowAt(card, e.GetPosition(card));
            };
            userCards.Add(card);
        }
        _mainContent.Children.Add(BuildResponsiveCardGrid(userCards, 5));
    }

    private FrameworkElement MakePlaylistGridCard(string title, string subtitle, string badge, string emptyGlyph, List<string> collageUrls, string singlePath, Action onTap, string? asyncPlaylistIdForCollage = null)
    {
        var stack = new StackPanel { Spacing = 6 };
        var artHost = new Grid { Height = 152, CornerRadius = new CornerRadius(12), Background = new SolidColorBrush(_tokens.CardBg) };
        var artContent = new Grid();
        artHost.Children.Add(artContent);

        void RenderArt(List<string> urls)
        {
            artContent.Children.Clear();
            if (urls.Count >= 4)
            {
                var g = new Grid();
                g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
                g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                for (int i = 0; i < 4; i++)
                {
                    var cell = new Border { Background = new SolidColorBrush(_tokens.PillBg) };
                    _ = ApplyArtworkBrushAsync(cell, urls[i]);
                    Grid.SetRow(cell, i / 2);
                    Grid.SetColumn(cell, i % 2);
                    g.Children.Add(cell);
                }
                artContent.Children.Add(g);
            }
            else if (!string.IsNullOrWhiteSpace(singlePath) || urls.Count > 0)
            {
                string url = !string.IsNullOrWhiteSpace(singlePath) ? singlePath : urls[0];
                var single = new Border { CornerRadius = new CornerRadius(12), Background = new SolidColorBrush(_tokens.PillBg) };
                _ = ApplyArtworkBrushAsync(single, url);
                artContent.Children.Add(single);
            }
            else
            {
                artContent.Children.Add(new FontIcon { Glyph = emptyGlyph, FontSize = 28, Foreground = new SolidColorBrush(_tokens.TextTertiary), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
            }
        }

        if (collageUrls.Count > 0 || !string.IsNullOrWhiteSpace(singlePath))
        {
            RenderArt(collageUrls);
        }
        else if (!string.IsNullOrEmpty(asyncPlaylistIdForCollage) && _playlistCollageCache.TryGetValue(asyncPlaylistIdForCollage, out var cachedUrls))
        {
            RenderArt(cachedUrls);
        }
        else
        {
            RenderArt([]);
            if (!string.IsNullOrEmpty(asyncPlaylistIdForCollage))
            {
                string plId = asyncPlaylistIdForCollage;
                _ = Task.Run(() =>
                {
                    var urls = PlaylistManager.Shared.FetchPlaylistItems(plId)
                        .Select(x => x.ArtworkUrl)
                        .Where(u => !string.IsNullOrWhiteSpace(u))
                        .Distinct(StringComparer.Ordinal)
                        .Take(4)
                        .ToList();
                    DispatcherQueue?.TryEnqueue(() =>
                    {
                        _playlistCollageCache[plId] = urls;
                        if (urls.Count > 0) RenderArt(urls);
                    });
                });
            }
        }

        if (!string.IsNullOrEmpty(badge))
        {
            var pill = new Border
            {
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 2, 6, 2),
                Background = new SolidColorBrush(Color.FromArgb(190, 0, 0, 0)),
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new Thickness(8),
                Child = new TextBlock { Text = badge, FontSize = 9, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = 40, Foreground = new SolidColorBrush(Colors.White) }
            };
            artHost.Children.Add(pill);
        }

        stack.Children.Add(artHost);
        stack.Children.Add(new TextBlock { Text = title, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        stack.Children.Add(new TextBlock { Text = subtitle, FontSize = 10.5, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary), Margin = new Thickness(0, -4, 0, 0) });

        var card = new Border { CornerRadius = new CornerRadius(12), Child = stack, Background = new SolidColorBrush(Colors.Transparent) };
        card.Tapped += (_, _) => onTap();
        UiCursorHelper.SetHandCursor(card);
        return card;
    }

    private static Grid BuildResponsiveCardGrid(List<FrameworkElement> cards, int cols)
    {
        var g = new Grid { ColumnSpacing = 14, RowSpacing = 18 };
        for (int c = 0; c < cols; c++) g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        int rows = (int)Math.Ceiling(cards.Count / (double)cols);
        for (int r = 0; r < rows; r++) g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        for (int i = 0; i < cards.Count; i++)
        {
            Grid.SetColumn(cards[i], i % cols);
            Grid.SetRow(cards[i], i / cols);
            g.Children.Add(cards[i]);
        }
        return g;
    }

    private void BuildPlaylistDetailView(PlaylistRecord pl)
    {
        if (_cachedDetailPlaylistId != pl.Id)
        {
            _cachedDetailPlaylistId = pl.Id;
            _cachedDetailItems = [];
            _playlistDetailVisibleCount = PlaylistPageSize;
        }

        var topRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var backBtn = new Button { Content = "← All Playlists", Padding = new Thickness(10, 4, 10, 4) };
        backBtn.Click += (_, _) => { _selectedPlaylist = null; _cachedDetailPlaylistId = null; _cachedDetailItems = []; RenderActiveView(animate: false); };
        topRow.Children.Add(backBtn);

        var actionsHost = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        topRow.Children.Add(actionsHost);
        _mainContent.Children.Add(topRow);

        var headerTb = MakeSectionHeader($"{pl.Name.ToUpperInvariant()} · LOADING…");
        _mainContent.Children.Add(headerTb);

        var listHost = new StackPanel { Spacing = 6 };
        _mainContent.Children.Add(listHost);

        void PopulateDetail(List<PlaylistItemRecord> items)
        {
            headerTb.Text = $"{pl.Name.ToUpperInvariant()} · {items.Count} TRACKS";
            actionsHost.Children.Clear();
            if (items.Count > 0)
            {
                var playAll = new Button { Content = "Play All", Background = new SolidColorBrush(_tokens.Accent), Foreground = new SolidColorBrush(_tokens.OnAccent), Padding = new Thickness(14, 4, 14, 4) };
                playAll.Click += (_, _) =>
                {
                    var first = items[0];
                    if (!string.IsNullOrEmpty(first.YtVideoId))
                    {
                        _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(first.YtVideoId, first.Title, first.Artist, first.ArtworkUrl, true);
                        for (int i = Math.Min(items.Count - 1, 100); i >= 1; i--)
                            if (!string.IsNullOrEmpty(items[i].YtVideoId))
                                BridgePlayerEngine.Shared.EnqueueUserNext(items[i].YtVideoId!, items[i].Title, items[i].Artist, items[i].ArtworkUrl);
                    }
                };
                actionsHost.Children.Add(playAll);

                var shufBtn = new Button { Content = "Shuffle", Padding = new Thickness(12, 4, 12, 4) };
                shufBtn.Click += (_, _) =>
                {
                    var shuf = items.Where(x => !string.IsNullOrEmpty(x.YtVideoId)).OrderBy(_ => Random.Shared.Next()).Take(100).ToList();
                    if (shuf.Count == 0) return;
                    _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(shuf[0].YtVideoId!, shuf[0].Title, shuf[0].Artist, shuf[0].ArtworkUrl, true);
                    for (int i = shuf.Count - 1; i >= 1; i--)
                        BridgePlayerEngine.Shared.EnqueueUserNext(shuf[i].YtVideoId!, shuf[i].Title, shuf[i].Artist, shuf[i].ArtworkUrl);
                };
                actionsHost.Children.Add(shufBtn);
            }
            if (!pl.IsSmart)
            {
                var delBtn = new Button { Content = "Delete Playlist", Padding = new Thickness(12, 4, 12, 4) };
                delBtn.Click += (_, _) => { PlaylistManager.Shared.DeletePlaylist(pl.Id); _playlistCollageCache.Remove(pl.Id); _selectedPlaylist = null; _cachedDetailPlaylistId = null; _cachedDetailItems = []; RenderActiveView(animate: false); };
                actionsHost.Children.Add(delBtn);
            }

            listHost.Children.Clear();
            if (items.Count == 0)
            {
                listHost.Children.Add(new TextBlock { Text = "This playlist is empty. Click ⋯ or right-click any song → Add to Playlist.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
                return;
            }

            Button? loadMoreBtn = null;
            void AppendSlice(int start, int count)
            {
                int end = Math.Min(items.Count, start + count);
                for (int i = start; i < end; i++)
                {
                    var it = items[i];
                    var row = CreateCompactTrackRow(
                        i + 1, it.YtVideoId ?? "", it.Title, it.Artist, it.ArtworkUrl, it.Duration,
                        removeFromPlaylistItemId: pl.IsSmart ? null : it.Id,
                        removeFromPlaylistId: pl.IsSmart ? null : pl.Id);
                    listHost.Children.Add(row);
                }
                _playlistDetailVisibleCount = end;
                if (loadMoreBtn is not null) listHost.Children.Remove(loadMoreBtn);
                int remaining = items.Count - end;
                if (remaining > 0)
                {
                    loadMoreBtn = new Button
                    {
                        Content = $"Load more ({remaining} remaining)",
                        HorizontalAlignment = HorizontalAlignment.Center,
                        Margin = new Thickness(0, 8, 0, 8),
                        Padding = new Thickness(18, 7, 18, 7),
                        CornerRadius = new CornerRadius(16),
                        Background = new SolidColorBrush(_tokens.PillBg),
                        Foreground = new SolidColorBrush(_tokens.TextPrimary),
                        BorderThickness = new Thickness(0)
                    };
                    loadMoreBtn.Click += (_, _) => AppendSlice(_playlistDetailVisibleCount, PlaylistPageSize);
                    listHost.Children.Add(loadMoreBtn);
                }
            }

            AppendSlice(0, Math.Max(PlaylistPageSize, _playlistDetailVisibleCount));
        }

        if (_cachedDetailItems.Count > 0)
        {
            PopulateDetail(_cachedDetailItems);
            return;
        }

        string plId = pl.Id;
        _ = Task.Run(() =>
        {
            var items = PlaylistManager.Shared.FetchPlaylistItems(plId);
            DispatcherQueue?.TryEnqueue(() =>
            {
                if (_selectedPlaylist?.Id != plId || _activeTab != HubTab.Playlists || _isYouTubeMode) return;
                _cachedDetailItems = items;
                PopulateDetail(items);
            });
        });
    }

    // ─── TAB 3: DOWNLOADS & CACHE ──────────────────────────────────────────────
    private void BuildDownloadsTab()
    {
        var cacheCard = MakeCard(new Thickness(14, 10, 14, 10));
        var cr = new Grid { ColumnSpacing = 8 };
        cr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        cr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        cr.Children.Add(new TextBlock { Text = $"Stream Disk Cache: {StreamAudioCache.Shared.FormattedSummary}", FontSize = 12, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var btnRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var importFilesBtn = new Button { Content = "Import Audio", FontSize = 11.5 };
        importFilesBtn.Click += async (_, _) => await ImportAudioFilesAsync();
        var importFolderBtn = new Button { Content = "Import Folder", FontSize = 11.5 };
        importFolderBtn.Click += async (_, _) => await ImportFolderAsPlaylistAsync();
        var importPlBtn = new Button { Content = "Import Playlist", FontSize = 11.5 };
        importPlBtn.Click += async (_, _) => await ImportPlaylistFileAsync();
        var clearBtn = new Button { Content = "Clear Cache", FontSize = 11.5 };
        clearBtn.Click += (_, _) => { StreamAudioCache.Shared.Clear(); RenderActiveView(animate: false); };
        btnRow.Children.Add(importFilesBtn);
        btnRow.Children.Add(importFolderBtn);
        btnRow.Children.Add(importPlBtn);
        btnRow.Children.Add(clearBtn);
        Grid.SetColumn(btnRow, 1); cr.Children.Add(btnRow);
        cacheCard.Child = cr;
        _mainContent.Children.Add(cacheCard);

        string filter = _searchQuery.Trim();
        var tracks = LocalLibraryManager.Shared.AllTracks
            .Where(t => string.IsNullOrEmpty(filter) || t.Title.Contains(filter, StringComparison.OrdinalIgnoreCase) || t.Artist.Contains(filter, StringComparison.OrdinalIgnoreCase))
            .Take(120).ToList();
        if (tracks.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No offline tracks yet.", FontSize = 12, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
            return;
        }
        foreach (var t in tracks)
        {
            var card = MakeCard(new Thickness(10, 8, 8, 8));
            var grid = new Grid { ColumnSpacing = 12 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var art = CreateArtworkTile(44, 44, 8, t.ArtworkPath, t.FilePath, t.YtVideoId);
            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
            info.Children.Add(new TextBlock { Text = t.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            info.Children.Add(new TextBlock { Text = t.Artist, FontSize = 11, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            var moreBtn = MakeHubMoreButton(() => BuildLocalTrackMenu(t, tracks));
            Grid.SetColumn(art, 0); Grid.SetColumn(info, 1); Grid.SetColumn(moreBtn, 2);
            grid.Children.Add(art); grid.Children.Add(info); grid.Children.Add(moreBtn);
            card.Child = grid;
            card.Tapped += (_, _) => NowPlayingManager.Shared.PlayOfflineTrackDirect(t, tracks);
            UiCursorHelper.SetHandCursor(card);
            AttachLocalTrackMenu(card, t, tracks);
            _mainContent.Children.Add(card);
        }
    }

    // ─── TAB 4: SETTINGS (10 Colored Squircle Categories + Debounced Search) ───
    private void BuildSettingsTab()
    {
        var entries = BuildAllSettingEntries();
        string q = _searchQuery.Trim();
        if (!string.IsNullOrEmpty(q))
        {
            var matches = entries.Where(e => e.Title.Contains(q, StringComparison.OrdinalIgnoreCase) || e.Subtitle.Contains(q, StringComparison.OrdinalIgnoreCase) || e.Keywords.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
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
            // Surface Audio Pipeline, Stream Sources, JioSaavn (OFF by default + alert) & Addons right on top level.
            _mainContent.Children.Add(MakeSectionHeader("AUDIO & PIPELINE"));
            _mainContent.Children.Add(MakeAudioPipelineCard());
            _mainContent.Children.Add(MakeSectionHeader("AUDIO SOURCE & ADDONS"));
            _mainContent.Children.Add(MakeStreamSourceCard());
            _mainContent.Children.Add(MakeSectionHeader("ALL SETTINGS"));
            foreach (SettingsCategory cat in Enum.GetValues<SettingsCategory>())
                _mainContent.Children.Add(MakeCategoryRow(cat));
            return;
        }
        var backBtn = new Button { Content = "← All Settings", Padding = new Thickness(10, 4, 10, 4), Margin = new Thickness(0, 0, 0, 4) };
        backBtn.Click += (_, _) => { _selectedCategory = null; RenderActiveView(animate: false); };
        _mainContent.Children.Add(backBtn);
        foreach (var grp in entries.Where(e => e.Category == _selectedCategory.Value).GroupBy(e => e.SectionTitle))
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
        var squircle = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(9), Background = new SolidColorBrush(CategoryTint(cat)), Child = new FontIcon { Glyph = CategoryGlyph(cat), FontSize = 15, Foreground = new SolidColorBrush(Colors.White) } };
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = CategoryTitle(cat), FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        text.Children.Add(new TextBlock { Text = CategorySubtitle(cat), FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var chevron = new FontIcon { Glyph = "\uE76C", FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextTertiary), VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(squircle, 0); Grid.SetColumn(text, 1); Grid.SetColumn(chevron, 2);
        grid.Children.Add(squircle); grid.Children.Add(text); grid.Children.Add(chevron);
        card.Child = grid;
        card.Tapped += (_, _) => { _selectedCategory = cat; RenderActiveView(animate: false); };
        UiCursorHelper.SetHandCursor(card);
        return card;
    }

    private List<SettingEntry> BuildAllSettingEntries()
    {
        var list = new List<SettingEntry>();
        bool signedIn = WebViewTokenBridge.Shared.HasValidAuth;

        list.Add(new(SettingsCategory.Account, "GOOGLE ACCOUNT (LOGIN ONLY)", signedIn ? "Google Account Signed In" : "Sign In with Google", "One-shot WebView2 cookie capture, disposed right after", "google login signin signout account cookies", () =>
            MakeActionRow("Google Account", signedIn ? "Cookies encrypted with DPAPI (0 MB WebView2)" : "Capture once for InnerTube auth", signedIn ? "Re-login" : "Sign In", async () => { await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync(clearExistingCookies: signedIn); RefreshLoginStatus(); RenderActiveView(animate: false); })));
        if (signedIn)
        {
            list.Add(new(SettingsCategory.Account, "GOOGLE ACCOUNT (LOGIN ONLY)", "Sign Out", "Clear saved DPAPI cookies & pause account sync", "google logout signout disconnect", () =>
                MakeActionRow("Sign Out", "Removes encrypted session cookies (local Liked Songs stay saved)", "Sign Out", () => { WebViewTokenBridge.Shared.ClearSnapshot(); AccountSessionManager.Shared.ClearSharedSession(); RefreshLoginStatus(); RenderActiveView(animate: false); return Task.CompletedTask; })));
        }
        list.Add(new(SettingsCategory.Account, "YOUTUBE MUSIC SYNC", "Sync Playlists & Likes", "Pull latest library from YouTube Music", "sync playlists likes refresh", () =>
            MakeActionRow("Sync Library", "Update synced playlists and liked songs", "Sync Now", () => { PlaylistSyncManager.Shared.Schedule(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Account, "YOUTUBE MUSIC SYNC", "Auto-Sync Playlists & Likes", "Keep playlists synced automatically in background", "auto sync playlists likes background", () =>
            MakeToggleRow("Auto-Sync Library", "Sync automatically when signed in", SettingsService.Shared.Read(d => d.AutoLibrarySync), on => { SettingsService.Shared.Update(d => d.AutoLibrarySync = on); PlaylistSyncManager.Shared.Schedule(); })));
        foreach (var prov in Enum.GetValues<ScrobbleProvider>())
        {
            bool conn = ScrobbleManager.Shared.IsConnected(prov);
            string pName = prov == ScrobbleProvider.LastFm ? "Last.fm" : "ListenBrainz";
            list.Add(new(SettingsCategory.Account, "SCROBBLING", $"{pName} Scrobbling", conn ? "Connected" : "Tap to connect", $"scrobble {pName.ToLowerInvariant()}", () =>
                MakeToggleRow($"Scrobble to {pName}", conn ? "Active" : "Connect below first", ScrobbleManager.Shared.IsEnabled(prov), on => { if (on && !ScrobbleManager.Shared.IsConnected(prov)) { ScrobbleConnectWindow.ShowConnect(prov); return; } ScrobbleManager.Shared.SetEnabled(prov, on); })));
            list.Add(new(SettingsCategory.Account, "SCROBBLING", conn ? $"Disconnect {pName}" : $"Connect {pName}", conn ? "Unlink account" : "Open sign-in dialog", $"connect disconnect {pName.ToLowerInvariant()}", () =>
                MakeActionRow(pName, conn ? "Linked account" : "Not connected", conn ? "Disconnect" : "Connect", () => { if (conn) ScrobbleManager.Shared.Disconnect(prov); else ScrobbleConnectWindow.ShowConnect(prov); RenderActiveView(animate: false); return Task.CompletedTask; })));
        }

        list.Add(new(SettingsCategory.Audio, "AUDIO & PIPELINE", "Live Audio Pipeline", "Active source, codec, bitrate, sample rate, decoder, resampler, DSP & WASAPI output", "pipeline source codec bitrate sample rate decoder resampler dsp wasapi flac", MakeAudioPipelineCard));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "Stream Source & Addons", "Auto, InnerTube First, JioSaavn First (OFF by default)", "stream source routing jiosaavn innertube bridge addon", MakeStreamSourceCard));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "AutoMix (5s Equal-Power Crossfade)", "Cosine/sine blend between tracks", "automix crossfade transition blend", () =>
            MakeToggleRow("AutoMix (5s Crossfade)", "Smooth equal-power transitions", AutoMixEngine.Shared.IsEnabled, on => AutoMixEngine.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "STREAM BRIDGE", "Auto-Suggest Next (Smart Radio)", "Keep playing matching tracks via WatchNext", "smart radio autosuggest queue next", () =>
            MakeToggleRow("Smart Radio", "Auto-suggests matching next songs", SmartRadioService.Shared.IsEnabled, on => SmartRadioService.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "EQUALIZER", "10-Band Equalizer", $"Preset: {EqualizerEngine.Shared.ActivePresetName}", "equalizer eq bass treble autoeq presets", MakeEqualizerInlinePanel));
        list.Add(new(SettingsCategory.Audio, "STREAM AUDIO CACHE", "Audio Cache Storage", StreamAudioCache.Shared.FormattedSummary, "cache disk storage limit clear", () =>
            MakeActionRow("Stream Audio Cache", StreamAudioCache.Shared.FormattedSummary, "Clear Cache", () => { StreamAudioCache.Shared.Clear(); RenderActiveView(animate: false); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Audio, "STREAMING ADDONS", "Custom Audio Addons (Muzo Data)", "Add HTTPS addon URLs & DPAPI keys", "addons muzo lossless flac kouzu", MakeAddonsInlinePanel));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Focus Audio (App-Only Volume)", "Control Mooziac independently of Windows volume", "volume focus app only", () =>
            MakeToggleRow("Focus Audio", "Independent app volume", AppVolumeManager.Shared.IsAppVolumeOnly, on => AppVolumeManager.Shared.IsAppVolumeOnly = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Auto-Pause on Output Disconnect", "Pause when headphones disconnect", "auto pause headphones disconnect", () =>
            MakeToggleRow("Auto-Pause on Disconnect", "Protects speakers when unplugging", AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled, on => AudioRouteMonitor.Shared.IsAutoPauseOnDisconnectEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Loudness Leveling", "Consistent volume across tracks (-14 LUFS)", "loudness leveling normalization volume", () =>
            MakeToggleRow("Loudness Leveling", "Consistent perceived loudness", AppVolumeManager.Shared.IsLoudnessNormalizationEnabled, on => AppVolumeManager.Shared.IsLoudnessNormalizationEnabled = on)));
        list.Add(new(SettingsCategory.Audio, "PLAYBACK BEHAVIOR", "Prevent Wake Auto-Play", "Block automatic resume after sleep/unlock", "wake sleep autoplay prevent", () =>
            MakeToggleRow("Prevent Wake Auto-Play", "Suppresses spurious media keys", NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled, on => NowPlayingManager.Shared.IsPreventAutoplayOnWakeEnabled = on)));

        list.Add(new(SettingsCategory.Video, "FULLSCREEN VIDEO STAGE", "Open Zero-WebView Video Stage", "MP4 muted video synced to NativeAudioPlayer (Z = crop)", "fullscreen video hero stage mp4 crop", () =>
            MakeActionRow("Fullscreen Video Stage", "Fill / Crop 1.2× / Crop 1.4× / Fit (press Z)", "Launch Stage", () => { FullscreenVideoWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Video, "FULLSCREEN VIDEO STAGE", "Hero Video Quality Cap", $"{SettingsService.Shared.Read(d => d.HeroVideoMaxHeight)}p", "hero video quality cap 480 720 1080", MakeHeroVideoCapRow));
        list.Add(new(SettingsCategory.Video, "YOUTUBE VIDEO MODE", "Open Embedded YouTube Mode", "Watch YouTube inside this Mooziac Hub window", "youtube video mode embedded", () =>
            MakeActionRow("YouTube Video Mode", "Embedded inside Hub with full sidebar tools", "Open YouTube", () => { EnterYouTubeMode(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Video, "YOUTUBE VIDEO MODE", "YouTube Preferred Quality", SettingsService.Shared.Read(d => d.YouTube.PreferredQuality), "quality 4k 1080 720 resolution", MakeYtQualityRow));

        list.Add(new(SettingsCategory.Lyrics, "LIVE LYRICS", "Fullscreen Lyrics Stage", "Apple Music-style blurred poster + word-synced lyrics", "fullscreen lyrics stage word ttml", () =>
            MakeActionRow("Fullscreen Lyrics Stage", "BetterLyrics TTML word sync + click-to-seek", "Launch Lyrics", () => { FullscreenLyricsStageWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Lyrics, "LIVE LYRICS", "Live Lyric Flow (Floating Bar)", "Always-on-top synced lyrics HUD", "lyrics floating bar hud", () =>
            MakeToggleRow("Live Lyric Flow", "Synced lyric strip on desktop", FloatingLyricsBarWindow.Shared.IsEnabled, on => FloatingLyricsBarWindow.Shared.IsEnabled = on)));

        list.Add(new(SettingsCategory.Appearance, "THEME", "Player Design", ArtworkThemeManager.Shared.CurrentDesign.ToStorageString(), "theme oled dark glass liquid adaptive", MakeThemeRow));
        list.Add(new(SettingsCategory.Appearance, "WINDOW", "Launch at Login", "Start Mooziac automatically in tray", "startup login launch boot", () =>
            MakeToggleRow("Launch at Login", "Auto-start with Windows", LaunchAtLoginManager.IsEnabled, on => _ = LaunchAtLoginManager.SetEnabled(on))));

        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "Ad Blocker", "Block YouTube video ads in Video Mode", "adblock ads privacy", () =>
            MakeToggleRow("Ad Blocker", "Enabled for YouTube Video Mode", SettingsService.Shared.Read(d => d.YouTube.AdBlockEnabled), on => SettingsService.Shared.Update(d => d.YouTube.AdBlockEnabled = on))));
        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "SponsorBlock Auto-Skip", "Skip sponsored video segments automatically", "sponsorblock skip sponsor", () =>
            MakeToggleRow("SponsorBlock", "Community segment skipping", SettingsService.Shared.Read(d => d.YouTube.SponsorBlockEnabled), on => SettingsService.Shared.Update(d => d.YouTube.SponsorBlockEnabled = on))));
        list.Add(new(SettingsCategory.Privacy, "YOUTUBE PROTECTION", "Hide YouTube Shorts", "Clean video feed without Shorts shelves", "shorts hide privacy", () =>
            MakeToggleRow("Hide Shorts", "Hide Shorts in YouTube Video Mode", SettingsService.Shared.Read(d => d.YouTube.HideShorts), on => SettingsService.Shared.Update(d => d.YouTube.HideShorts = on))));

        list.Add(new(SettingsCategory.Shortcuts, "GLOBAL HOTKEYS", "Global Media Hotkeys", "Ctrl+Alt & Win+Shift media shortcuts", "hotkeys shortcuts keyboard", () =>
            MakeToggleRow("Global Hotkeys", "Works inside games & fullscreen apps", GlobalHotKeyManager.Shared.IsEnabled, on => GlobalHotKeyManager.Shared.IsEnabled = on)));
        list.Add(new(SettingsCategory.Shortcuts, "GLOBAL HOTKEYS", "Keyboard Shortcuts Guide", "View all active hotkeys", "shortcuts keys list", () =>
            MakeActionRow("Keyboard Shortcuts", "Open full shortcut reference", "Open", () => { KeyboardShortcutsWindow.ShowInstance(); return Task.CompletedTask; })));
        list.Add(new(SettingsCategory.Shortcuts, "MOOZIAC CONNECT (ANDROID HANDOFF)", "Zero-PIN LAN Auto-Connect", $"IP: {MooziacConnectServer.Shared.GetLocalIp()} · PIN: {MooziacConnectServer.Shared.Pin}", "android connect remote handoff lan pin", () =>
            MakeToggleRow("Zero-PIN LAN Auto-Connect", $"IP {MooziacConnectServer.Shared.GetLocalIp()} · PIN {MooziacConnectServer.Shared.Pin}", SettingsService.Shared.Read(d => d.ConnectZeroPinLan), on => SettingsService.Shared.Update(d => d.ConnectZeroPinLan = on, "connectZeroPinLan"))));
        list.Add(new(SettingsCategory.Shortcuts, "DEVICES & CAST", "Cast to Device", "Stream playback to Chromecast on Wi-Fi", "cast chromecast tv speaker", () =>
            MakeActionRow("Cast to Device", "Enter Chromecast IP on LAN", "Open Cast", () => { new MooziacCastWindow().Activate(); return Task.CompletedTask; })));

        list.Add(new(SettingsCategory.Gestures, "CONTROLS", "Edge Scroll Volume", "Scroll tray icon / edge for volume", "gesture scroll volume edge", () =>
            MakeToggleRow("Edge Scroll Volume", "Smooth wheel volume adjustment", EdgeWheelController.Shared.IsRightEdgeEnabled, on => EdgeWheelController.Shared.IsRightEdgeEnabled = on)));
        list.Add(new(SettingsCategory.Gestures, "CONTROLS", "Gesture Guide", "Visual guide to drag, drop & swipe actions", "gesture guide tutorial", () =>
            MakeActionRow("Gesture Guide", "Open visual guide", "Open", () => { GestureTutorialWindow.ShowInstance(); return Task.CompletedTask; })));

        list.Add(new(SettingsCategory.Library, "IMPORT", "Import Audio Files", "Copy local MP3, M4A, AAC, FLAC, WAV, AIFF, OGG or OPUS files", "import audio files mp3 m4a aac flac wav ogg opus local", () =>
            MakeActionRow("Import Audio Files…", "MP3, M4A, AAC, FLAC, WAV, AIFF, OGG, OPUS (+ .lrc)", "Import…", ImportAudioFilesAsync)));
        list.Add(new(SettingsCategory.Library, "IMPORT", "Add Local Folder as Playlist", "Turn a local music folder straight into a playlist", "add local folder playlist import", () =>
            MakeActionRow("Add Local Folder as Playlist…", "Scans subfolders and imports supported tracks", "Choose Folder…", ImportFolderAsPlaylistAsync)));
        list.Add(new(SettingsCategory.Library, "IMPORT", "Import Playlist File (.m3u8, .m3u, .json)", "Load an exported playlist file from disk", "import playlist file m3u8 m3u json", () =>
            MakeActionRow("Import Playlist File…", "Supports .m3u8, .m3u and Mooziac .json playlists", "Import…", ImportPlaylistFileAsync)));
        list.Add(new(SettingsCategory.Audio, "AUTOEQ HEADPHONES", "AutoEQ Headphone Preset", "Cycle curated curves (Reference, AirPods Pro 2, Sony XM4/XM5, Vocal Clarity)", "autoeq headphone preset harman airpods sony vocal eq", () =>
            MakeActionRow("AutoEQ Headphone Preset", "Cycles built-in 10-band correction curves", "Next Preset", () =>
            {
                var presets = Mooziac.Core.Services.Audio.AutoEqPreset.BuiltIn;
                string currentId = SettingsService.Shared.Read(d => d.EqualizerActivePreset) ?? "flat";
                int idx = 0;
                for (int i = 0; i < presets.Count; i++)
                {
                    if (string.Equals(presets[i].Name, currentId, StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(presets[i].Id, currentId, StringComparison.OrdinalIgnoreCase))
                    {
                        idx = (i + 1) % presets.Count;
                        break;
                    }
                }
                var chosen = presets[idx];
                for (int b = 0; b < chosen.GainsDb10Band.Length; b++)
                {
                    EqualizerEngine.Shared.SetBandGain(b, chosen.GainsDb10Band[b]);
                }
                SettingsService.Shared.Update(d =>
                {
                    d.EqualizerEnabled = chosen.Id != "flat";
                    d.EqualizerActivePreset = chosen.Name;
                });
                RenderActiveView(animate: false);
                return Task.CompletedTask;
            })));
        list.Add(new(SettingsCategory.Lyrics, "LIVE LYRICS", "Romanize Non-Latin Lyrics", "Transliterate non-Latin lyrics offline (zero WebView)", "romanize transliterate lyrics offline cyrillic hindi", () =>
            MakeToggleRow("Romanize Non-Latin Lyrics", "Offline transliteration helper", _romanizeLyricsEnabled, on => _romanizeLyricsEnabled = on)));
        list.Add(new(SettingsCategory.Library, "BACKUP & RESTORE", "Export Settings Backup (JSON)", "Saves non-secret preferences & excluded songs to Desktop", "backup export json settings excluded", () =>
            MakeActionRow("Export Settings Backup", "Writes mooziac-settings-backup.json to Desktop (no tokens)", "Export JSON", async () =>
            {
                string json = Mooziac.Core.Settings.SettingsBackupService.ExportJson(
                    new Dictionary<string, System.Text.Json.JsonElement>(), [], []);
                string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "mooziac-settings-backup.json");
                await File.WriteAllTextAsync(path, json);
            })));
        list.Add(new(SettingsCategory.Library, "HISTORY", "Clear Listening History", "Remove recently played items", "history clear reset", () =>
            MakeActionRow("Listening History", $"{HistoryManager.Shared.FetchHistoryCount()} items saved", "Clear", () => { HistoryManager.Shared.ClearHistory(); RenderActiveView(animate: false); return Task.CompletedTask; })));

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
        list.Add(new(SettingsCategory.Updates, "APP", "Quit Mooziac", "Close Mooziac completely", "quit exit close", () =>
            MakeActionRow("Quit Mooziac", "Stop playback and exit", "Quit", () => { Application.Current.Exit(); return Task.CompletedTask; })));

        return list;
    }

    // ─── Inline Setting Row Builders ───────────────────────────────────────────
    private TextBlock MakeSectionHeader(string text) => new()
    {
        Text = text, FontSize = 10, FontWeight = Microsoft.UI.Text.FontWeights.Bold,
        CharacterSpacing = 70, Margin = new Thickness(4, 6, 0, 0),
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
        Grid.SetColumn(t, 0); Grid.SetColumn(sw, 1);
        grid.Children.Add(t); grid.Children.Add(sw);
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
        Grid.SetColumn(t, 0); Grid.SetColumn(btn, 1);
        grid.Children.Add(t); grid.Children.Add(btn);
        card.Child = grid;
        return card;
    }

    private FrameworkElement MakeStreamSourceCard()
    {
        var card = MakeCard(new Thickness(14, 12, 14, 12));
        var st = new StackPanel { Spacing = 10 };

        // Row 1: Routing pills matching macOS makeStreamSourceRow
        var modeRow = new Grid { ColumnSpacing = 10 };
        modeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        modeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var titleCol = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        titleCol.Children.Add(new TextBlock { Text = "Stream Source", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        titleCol.Children.Add(new TextBlock { Text = "Choose InnerTube, JioSaavn 320k, or Auto", FontSize = 11, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var pills = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        var cur = StreamRoutingModeExtensions.Parse(SettingsService.Shared.Read(d => d.BridgeRoutingMode));
        foreach (var mode in new[] { StreamRoutingMode.Auto, StreamRoutingMode.InnerTubeFirst, StreamRoutingMode.JioSaavnFirst })
        {
            bool sel = mode == cur;
            var btn = new Button
            {
                Content = mode.DisplayName(),
                FontSize = 11,
                FontWeight = sel ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium,
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(11, 4, 11, 4),
                BorderThickness = new Thickness(sel ? 0 : 1),
                BorderBrush = new SolidColorBrush(_tokens.Divider),
                Background = new SolidColorBrush(sel ? _tokens.Accent : _tokens.PillBg),
                Foreground = new SolidColorBrush(sel ? _tokens.OnAccent : _tokens.TextPrimary)
            };
            var m = mode;
            btn.Click += (_, _) =>
            {
                SettingsService.Shared.Update(d =>
                {
                    d.BridgeRoutingMode = m.ToStorageString();
                    if (m == StreamRoutingMode.JioSaavnFirst) d.BridgeJioSaavnEnabled = true;
                }, "bridgeRoutingMode");
                StreamBridgeResolver.Shared.RoutingMode = m;
                if (m == StreamRoutingMode.JioSaavnFirst) StreamBridgeResolver.Shared.IsJioSaavnEnabled = true;
                StreamBridgeResolver.Shared.ClearCaches();
                RenderActiveView(animate: false);
            };
            pills.Children.Add(btn);
        }
        Grid.SetColumn(titleCol, 0); Grid.SetColumn(pills, 1);
        modeRow.Children.Add(titleCol); modeRow.Children.Add(pills);
        st.Children.Add(modeRow);

        // Row 2: JioSaavn toggle (OFF by default) + small amber warning
        var saavnRow = new Grid();
        saavnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        saavnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var saavnText = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        saavnText.Children.Add(new TextBlock { Text = "Enable JioSaavn (320k Audio)", FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        var warnRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        warnRow.Children.Add(new TextBlock { Text = "⚠", FontSize = 10.5, Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 179, 64)) });
        warnRow.Children.Add(new TextBlock { Text = "May change song version (OFF by default)", FontSize = 10.5, Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 193, 94)) });
        saavnText.Children.Add(warnRow);
        var saavnSw = new ToggleSwitch { IsOn = SettingsService.Shared.Read(d => d.BridgeJioSaavnEnabled), OnContent = "", OffContent = "", MinWidth = 44 };
        saavnSw.Toggled += (_, _) =>
        {
            SettingsService.Shared.Update(d => d.BridgeJioSaavnEnabled = saavnSw.IsOn, "bridgeJioSaavnEnabled");
            StreamBridgeResolver.Shared.IsJioSaavnEnabled = saavnSw.IsOn;
            if (!saavnSw.IsOn && StreamBridgeResolver.Shared.RoutingMode == StreamRoutingMode.JioSaavnFirst)
            {
                SettingsService.Shared.Update(d => d.BridgeRoutingMode = StreamRoutingMode.InnerTubeFirst.ToStorageString(), "bridgeRoutingMode");
                StreamBridgeResolver.Shared.RoutingMode = StreamRoutingMode.InnerTubeFirst;
            }
            StreamBridgeResolver.Shared.ClearCaches();
        };
        Grid.SetColumn(saavnText, 0); Grid.SetColumn(saavnSw, 1);
        saavnRow.Children.Add(saavnText); saavnRow.Children.Add(saavnSw);
        st.Children.Add(saavnRow);

        // Row 3: Custom Addons quick enable/disable + manage button
        var addonRow = new Grid { ColumnSpacing = 8 };
        addonRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        addonRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        addonRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var addonText = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        addonText.Children.Add(new TextBlock { Text = "Custom Audio Addons (Lossless / FLAC)", FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
        addonText.Children.Add(new TextBlock { Text = $"{AddonStreamProvider.Shared.Addons.Count} configured", FontSize = 10.5, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
        var manageAddonsBtn = new Button { Content = "Manage", FontSize = 11, Padding = new Thickness(10, 4, 10, 4) };
        manageAddonsBtn.Click += (_, _) => { _selectedCategory = SettingsCategory.Audio; RenderActiveView(animate: false); };
        var addonSw = new ToggleSwitch { IsOn = AddonStreamProvider.Shared.IsEnabled, OnContent = "", OffContent = "", MinWidth = 44 };
        addonSw.Toggled += (_, _) =>
        {
            AddonStreamProvider.Shared.IsEnabled = addonSw.IsOn;
            WebViewTokenBridge.Shared.PersistAddons();
            StreamBridgeResolver.Shared.ClearCaches();
        };
        Grid.SetColumn(addonText, 0); Grid.SetColumn(manageAddonsBtn, 1); Grid.SetColumn(addonSw, 2);
        addonRow.Children.Add(addonText); addonRow.Children.Add(manageAddonsBtn); addonRow.Children.Add(addonSw);
        st.Children.Add(addonRow);

        card.Child = st;
        return card;
    }

    private async Task ImportAudioFilesAsync()
    {
        try
        {
            var picker = new FileOpenPicker { ViewMode = PickerViewMode.List, SuggestedStartLocation = PickerLocationId.MusicLibrary };
            foreach (string ext in LocalLibraryManager.SupportedExtensions)
                picker.FileTypeFilter.Add(ext);
            picker.FileTypeFilter.Add(".lrc");
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
            var files = await picker.PickMultipleFilesAsync();
            if (files is null || files.Count == 0) return;
            await LocalLibraryManager.Shared.ImportLocalItemsAsync(files.Select(f => f.Path).ToList());
            RenderActiveView(animate: false);
        }
        catch { }
    }

    private async Task ImportFolderAsPlaylistAsync()
    {
        try
        {
            var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.MusicLibrary };
            picker.FileTypeFilter.Add("*");
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
            var folder = await picker.PickSingleFolderAsync();
            if (folder is null) return;
            await LocalLibraryManager.Shared.ImportLocalItemsAsync([folder.Path]);
            RenderActiveView(animate: false);
        }
        catch { }
    }

    private async Task ImportPlaylistFileAsync()
    {
        try
        {
            var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.MusicLibrary };
            picker.FileTypeFilter.Add(".m3u8");
            picker.FileTypeFilter.Add(".m3u");
            picker.FileTypeFilter.Add(".json");
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
            var file = await picker.PickSingleFileAsync();
            if (file is null) return;
            byte[] data = await File.ReadAllBytesAsync(file.Path);
            var decoded = PlaylistFileCodec.Decode(data, file.Path);
            if (decoded.Document.Tracks.Count > 0)
            {
                PlaylistManager.Shared.ImportPlaylistFile(decoded.Document);
                RenderActiveView(animate: false);
            }
        }
        catch { }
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
        combo.SelectedIndex = Math.Max(0, Array.IndexOf(caps, SettingsService.Shared.Read(d => d.HeroVideoMaxHeight)));
        combo.SelectionChanged += (_, _) => { if (combo.SelectedIndex >= 0 && combo.SelectedIndex < caps.Length) SettingsService.Shared.Update(d => d.HeroVideoMaxHeight = caps[combo.SelectedIndex], "heroVideoMaxHeight"); };
        card.Child = combo;
        return card;
    }

    private FrameworkElement MakeYtQualityRow()
    {
        var card = MakeCard(new Thickness(14, 10, 14, 10));
        var combo = new ComboBox { Header = "Preferred Video Quality", Width = 200 };
        foreach (string q in new[] { "hd2160", "hd1440", "hd1080", "hd720", "auto" }) combo.Items.Add(q);
        combo.SelectedItem = SettingsService.Shared.Read(d => d.YouTube.PreferredQuality);
        combo.SelectionChanged += (_, _) => { if (combo.SelectedItem is string s) SettingsService.Shared.Update(d => d.YouTube.PreferredQuality = s); };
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
        reset.Click += (_, _) => { EqualizerEngine.Shared.Reset(); if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
        top.Children.Add(en); top.Children.Add(ah); top.Children.Add(reset);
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
            col.Children.Add(valTb); col.Children.Add(sl); col.Children.Add(new TextBlock { Text = EqualizerEngine.Labels[i], FontSize = 9.5, HorizontalAlignment = HorizontalAlignment.Center });
            Grid.SetColumn(col, i); bands.Children.Add(col);
        }
        stack.Children.Add(bands);

        var presets = new ComboBox { Header = "EQ Preset", Width = 200 };
        foreach (var pr in EqualizerEngine.Presets) presets.Items.Add(pr.Name);
        presets.SelectedItem = EqualizerEngine.Shared.ActivePresetName;
        presets.SelectionChanged += (_, _) => { if (presets.SelectedItem is string s) { EqualizerEngine.Shared.ApplyPreset(s); if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); } };
        stack.Children.Add(presets);

        // Audio Effects (Speed, Pitch Shift, Reverb, Bass Boost, Muffle/LPF, 8D Orbit)
        stack.Children.Add(new Border { Height = 1, Margin = new Thickness(0, 4, 0, 2), Background = new SolidColorBrush(_tokens.Divider) });
        stack.Children.Add(new TextBlock { Text = "AUDIO EFFECTS", FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
        var fxPills = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        foreach (string fxName in EqualizerEngine.EffectPresetNames)
        {
            string nameCopy = fxName;
            var b = new Button { Content = fxName, FontSize = 10.8, CornerRadius = new CornerRadius(12), Padding = new Thickness(10, 4, 10, 4) };
            b.Click += (_, _) => { EqualizerEngine.Shared.ApplyEffectPreset(nameCopy); if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
            fxPills.Children.Add(b);
        }
        stack.Children.Add(new ScrollViewer { Content = fxPills, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });

        void AddFxSlider(string label, double min, double max, double step, double val, Func<double, string> fmt, Action<double> set)
        {
            var g = new Grid { ColumnSpacing = 10 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(160) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(68) });
            var lTb = new TextBlock { Text = label, FontSize = 12, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.TextPrimary) };
            var vTb = new TextBlock { Text = fmt(val), FontSize = 11.5, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(_tokens.Accent) };
            var s = new Slider { Minimum = min, Maximum = max, StepFrequency = step, Value = val };
            s.ValueChanged += (_, e) => { vTb.Text = fmt(e.NewValue); set(e.NewValue); };
            Grid.SetColumn(lTb, 0); Grid.SetColumn(s, 1); Grid.SetColumn(vTb, 2);
            g.Children.Add(lTb); g.Children.Add(s); g.Children.Add(vTb);
            stack.Children.Add(g);
        }

        AddFxSlider("Playback Speed", 0.5, 2.0, 0.05, EqualizerEngine.Shared.PlaybackSpeed, v => $"{v:0.00}x", v => EqualizerEngine.Shared.PlaybackSpeed = (float)v);
        var linkPitch = new ToggleSwitch { Header = "Link Pitch to Speed (Slowed / Nightcore)", IsOn = EqualizerEngine.Shared.LinkPitchToSpeed };
        linkPitch.Toggled += (_, _) => { EqualizerEngine.Shared.LinkPitchToSpeed = linkPitch.IsOn; if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
        stack.Children.Add(linkPitch);
        if (!EqualizerEngine.Shared.LinkPitchToSpeed)
            AddFxSlider("Pitch Shift", -12, 12, 0.5, EqualizerEngine.Shared.PitchShiftSemitones, v => $"{v:+0.0;-0.0;0} st", v => EqualizerEngine.Shared.PitchShiftSemitones = (float)v);
        AddFxSlider("Reverb", 0, 1, 0.02, EqualizerEngine.Shared.ReverbMix, v => $"{(int)Math.Round(v * 100)}%", v => EqualizerEngine.Shared.ReverbMix = (float)v);
        AddFxSlider("Bass Boost (60 Hz)", 0, 12, 0.5, EqualizerEngine.Shared.BassBoostDb, v => $"+{v:0.0} dB", v => EqualizerEngine.Shared.BassBoostDb = (float)v);
        AddFxSlider("Muffle (Low-Pass)", 0, 1, 0.02, EqualizerEngine.Shared.MuffleAmount, v => $"{(int)Math.Round(v * 100)}%", v => EqualizerEngine.Shared.MuffleAmount = (float)v);
        var eightDSw = new ToggleSwitch { Header = "8D Orbit Audio", IsOn = EqualizerEngine.Shared.EightDEnabled };
        eightDSw.Toggled += (_, _) => { EqualizerEngine.Shared.EightDEnabled = eightDSw.IsOn; if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
        stack.Children.Add(eightDSw);
        if (EqualizerEngine.Shared.EightDEnabled)
            AddFxSlider("8D Orbit Speed", 0.05, 0.5, 0.01, EqualizerEngine.Shared.EightDSpeed, v => $"{v:0.00} Hz", v => EqualizerEngine.Shared.EightDSpeed = (float)v);

        // Save / Apply / Delete Custom Audio Presets
        stack.Children.Add(new Border { Height = 1, Margin = new Thickness(0, 6, 0, 2), Background = new SolidColorBrush(_tokens.Divider) });
        stack.Children.Add(new TextBlock { Text = "SAVED PRESETS", FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(_tokens.TextTertiary) });
        var saveRow = new Grid { ColumnSpacing = 8 };
        saveRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        saveRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var nameBox = new TextBox { PlaceholderText = "Preset name (e.g. Late Night Bass)" };
        var saveBtn = new Button { Content = "Save Preset", Padding = new Thickness(12, 5, 12, 5) };
        saveBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(nameBox.Text)) return;
            EqualizerEngine.Shared.SaveCurrentPreset(nameBox.Text);
            if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false);
        };
        Grid.SetColumn(nameBox, 0); Grid.SetColumn(saveBtn, 1);
        saveRow.Children.Add(nameBox); saveRow.Children.Add(saveBtn);
        stack.Children.Add(saveRow);

        foreach (var saved in EqualizerEngine.Shared.SavedPresets)
        {
            var pr = saved;
            var r = new Grid { ColumnSpacing = 8 };
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            info.Children.Add(new TextBlock { Text = pr.Name, FontSize = 12.2, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            info.Children.Add(new TextBlock { Text = $"Speed {pr.PlaybackSpeed:0.00}x · Rev {(int)Math.Round(pr.ReverbMix * 100)}% · Muffle {(int)Math.Round(pr.MuffleAmount * 100)}%{(pr.EightDEnabled ? " · 8D" : "")}", FontSize = 10.5, Foreground = new SolidColorBrush(_tokens.TextSecondary) });
            var apBtn = new Button { Content = "Apply", FontSize = 10.8, Padding = new Thickness(10, 4, 10, 4) };
            apBtn.Click += (_, _) => { EqualizerEngine.Shared.ApplySavedPreset(pr); if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
            var delBtn = new Button { Content = "Delete", FontSize = 10.8, Padding = new Thickness(10, 4, 10, 4) };
            delBtn.Click += (_, _) => { EqualizerEngine.Shared.DeleteSavedPreset(pr.Id); if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false); };
            Grid.SetColumn(info, 0); Grid.SetColumn(apBtn, 1); Grid.SetColumn(delBtn, 2);
            r.Children.Add(info); r.Children.Add(apBtn); r.Children.Add(delBtn);
            stack.Children.Add(r);
        }

        card.Child = stack;
        return card;
    }

    private FrameworkElement MakeAudioPipelineCard()
    {
        var card = MakeCard(new Thickness(16, 14, 16, 14));
        var st = new StackPanel { Spacing = 8 };
        var stream = BridgePlayerEngine.Shared.ActiveStream;
        var q = BridgePlayerEngine.Shared.ActiveQuerySnapshot;
        string trackTitle = !string.IsNullOrWhiteSpace(stream?.MatchedTitle) ? stream!.MatchedTitle : (q?.Title ?? "No Track Playing");
        string sourceName = stream?.ActiveSourceDisplayName ?? (NativeAudioPlayer.Shared.CurrentTrack is not null ? "Local File" : "Idle");
        string qualityText = stream is not null ? $"{stream.QualityTier} · {stream.QualitySummary}" : "Play a track to inspect live pipeline";

        st.Children.Add(new TextBlock { Text = trackTitle, FontSize = 14.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(_tokens.TextPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
        st.Children.Add(new TextBlock { Text = $"{sourceName}  ·  {qualityText}", FontSize = 11.8, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = new SolidColorBrush(_tokens.Accent), TextTrimming = TextTrimming.CharacterEllipsis });

        string fbNote = !string.IsNullOrWhiteSpace(stream?.FallbackReason) ? stream!.FallbackReason : BridgePlayerEngine.Shared.ActiveFallbackReason;
        if (!string.IsNullOrWhiteSpace(fbNote))
            st.Children.Add(new TextBlock { Text = $"⚠ Fallback: {fbNote}", FontSize = 11, TextWrapping = TextWrapping.Wrap, Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 193, 94)) });

        // Instant multi-addon & source switcher pills
        var pillRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var prefAddonId = AddonStreamProvider.Shared.PreferredAddonId;
        var mode = StreamBridgeResolver.Shared.RoutingMode;
        var pills = new List<(string Key, string Label, bool Active)>
        {
            ("auto", "Auto", string.IsNullOrEmpty(prefAddonId) && mode == StreamRoutingMode.Auto)
        };
        foreach (var a in AddonStreamProvider.Shared.Addons.Where(x => x.Enabled))
        {
            string lbl = a.Name.Length > 18 ? a.Name[..18] : a.Name;
            bool act = prefAddonId == a.Id || (stream?.AddonId == a.Id && string.IsNullOrEmpty(prefAddonId) && mode == StreamRoutingMode.Auto);
            pills.Add(($"addon:{a.Id}", lbl, act));
        }
        if (StreamBridgeResolver.Shared.IsJioSaavnEnabled)
            pills.Add(("saavn", "JioSaavn", string.IsNullOrEmpty(prefAddonId) && mode == StreamRoutingMode.JioSaavnFirst));
        pills.Add(("ytm", "YouTube", string.IsNullOrEmpty(prefAddonId) && mode == StreamRoutingMode.InnerTubeFirst));

        foreach (var (key, label, active) in pills)
        {
            string kCopy = key;
            var btn = new Button
            {
                Content = label,
                FontSize = 11,
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(11, 4, 11, 4),
                BorderThickness = new Thickness(active ? 0 : 1),
                BorderBrush = new SolidColorBrush(_tokens.Divider),
                Background = new SolidColorBrush(active ? _tokens.Accent : _tokens.PillBg),
                Foreground = new SolidColorBrush(active ? _tokens.OnAccent : _tokens.TextPrimary)
            };
            btn.Click += async (_, _) =>
            {
                btn.IsEnabled = false;
                await BridgePlayerEngine.Shared.SwitchStreamSourceAsync(kCopy);
                if (_showingEqualizer) ShowEqualizerView(); else RenderActiveView(animate: false);
            };
            pillRow.Children.Add(btn);
        }
        st.Children.Add(new ScrollViewer { Content = pillRow, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });

        // 6-stage pipeline readout
        bool usingMpv = NativeAudioPlayer.Shared.IsUsingMpv;
        int mpvSr = usingMpv ? MpvAudioEngine.Shared.AudioSampleRateHz : 0;
        int outSr = AudioRouteMonitor.Shared.CurrentOutputSampleRateHz;
        int inSr = mpvSr > 0 ? mpvSr : (stream?.SampleRateHz ?? 0);
        string host = stream?.Url.Host ?? "—";
        string lat = (stream?.ResolveLatencyMs ?? 0) > 0 ? $" · {stream!.ResolveLatencyMs} ms" : "";
        string decoder = usingMpv
            ? $"libmpv / FFmpeg ({(string.IsNullOrEmpty(MpvAudioEngine.Shared.AudioCodecName) ? (stream?.DisplayCodec ?? "Audio") : MpvAudioEngine.Shared.AudioCodecName)})"
            : "NAudio / MediaFoundation";
        string resampler = (inSr > 0 && outSr > 0)
            ? (inSr == outSr ? $"Direct / Bypass ({inSr} Hz)" : $"{inSr} Hz → {outSr} Hz")
            : (outSr > 0 ? $"Output {outSr} Hz" : "WASAPI Automatic");
        string dsp = usingMpv
            ? $"lavfi · {EqualizerEngine.Shared.ActiveDspSummary()}"
            : $"Float64 Biquad · {EqualizerEngine.Shared.ActiveDspSummary()}";
        string outDev = $"{AudioRouteMonitor.Shared.CurrentOutputDeviceName} · {(usingMpv ? "WASAPI/WinMM" : "WaveOut")}{(outSr > 0 ? $" · {outSr} Hz" : "")}";

        foreach (var (stage, val) in new[]
        {
            ("1 · Source", $"{sourceName} ({host}){lat}"),
            ("2 · Quality", stream is not null ? $"{stream.QualityTier} · {stream.QualitySummary}" : "Waiting for stream"),
            ("3 · Decoder", decoder),
            ("4 · Resampler", resampler),
            ("5 · DSP", dsp),
            ("6 · Output", outDev),
        })
        {
            var r = new Grid { ColumnSpacing = 10 };
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(96) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var kTb = new TextBlock { Text = stage, FontSize = 10.8, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextTertiary) };
            var vTb = new TextBlock { Text = val, FontSize = 11.4, Foreground = new SolidColorBrush(_tokens.TextPrimary), TextTrimming = TextTrimming.CharacterEllipsis };
            Grid.SetColumn(kTb, 0); Grid.SetColumn(vTb, 1);
            r.Children.Add(kTb); r.Children.Add(vTb);
            st.Children.Add(r);
        }
        card.Child = st;
        return card;
    }

    private FrameworkElement MakeAddonsInlinePanel()
    {
        var card = MakeCard(new Thickness(14, 12, 14, 12));
        var st = new StackPanel { Spacing = 8 };
        var en = new ToggleSwitch { Header = "Enable Addons", IsOn = AddonStreamProvider.Shared.IsEnabled };
        en.Toggled += (_, _) => { AddonStreamProvider.Shared.IsEnabled = en.IsOn; WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); };
        var strict = new ToggleSwitch { Header = "Strict Addon Priority (skip JioSaavn fallback)", IsOn = AddonStreamProvider.Shared.StrictAddonOnly };
        strict.Toggled += (_, _) => { AddonStreamProvider.Shared.StrictAddonOnly = strict.IsOn; WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); };
        var urlBox = new TextBox { PlaceholderText = "https://host/manifest.json, /a/<token>/, or https://data.kouzu.in" };
        var keyBox = new PasswordBox { PlaceholderText = "Optional API key (DPAPI encrypted)" };
        var addBtn = new Button { Content = "Inspect & Add Addon" };
        addBtn.Click += async (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(urlBox.Text)) return;
            addBtn.IsEnabled = false;
            try
            {
                var addon = await AddonStreamProvider.Shared.InspectAsync(urlBox.Text.Trim(), keyBox.Password);
                AddonStreamProvider.Shared.Add(addon, keyBox.Password);
                WebViewTokenBridge.Shared.PersistAddons();
                StreamBridgeResolver.Shared.ClearCaches();
                RenderActiveView(animate: false);
            }
            catch { addBtn.IsEnabled = true; }
        };
        st.Children.Add(en); st.Children.Add(strict); st.Children.Add(urlBox); st.Children.Add(keyBox); st.Children.Add(addBtn);

        var addons = AddonStreamProvider.Shared.Addons;
        for (int i = 0; i < addons.Count; i++)
        {
            var a = addons[i];
            var rt = AddonStreamProvider.Shared.GetRuntimeStatus(a);
            string id = a.Id;
            var r = new Grid { ColumnSpacing = 6, Margin = new Thickness(0, 4, 0, 0) };
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(28) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var idxTb = new TextBlock { Text = $"#{i + 1}", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Bold, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(rt.IsPreferred ? _tokens.Accent : _tokens.TextTertiary) };
            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            info.Children.Add(new TextBlock { Text = $"{a.Name}{(rt.IsPreferred ? " · Selected" : "")}", FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(_tokens.TextPrimary) });
            var meta = new List<string> { rt.Host, a.Enabled ? "On" : "Off" };
            if (rt.LatencyMs > 0) meta.Add($"{rt.LatencyMs} ms");
            if (rt.CooldownRemainingSec > 0) meta.Add($"cooldown {rt.CooldownRemainingSec}s");
            if (!string.IsNullOrEmpty(rt.LastError)) meta.Add($"Err: {rt.LastError}");
            else if (!string.IsNullOrEmpty(rt.LastStatus)) meta.Add(rt.LastStatus);
            info.Children.Add(new TextBlock { Text = string.Join(" · ", meta), FontSize = 10.5, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(!string.IsNullOrEmpty(rt.LastError) ? Color.FromArgb(255, 255, 193, 94) : _tokens.TextSecondary) });

            var up = new Button { Content = "↑", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2), IsEnabled = i > 0 };
            up.Click += (_, _) => { AddonStreamProvider.Shared.MoveUp(id); WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); RenderActiveView(animate: false); };
            var dn = new Button { Content = "↓", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2), IsEnabled = i + 1 < addons.Count };
            dn.Click += (_, _) => { AddonStreamProvider.Shared.MoveDown(id); WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); RenderActiveView(animate: false); };
            var useBtn = new Button { Content = rt.IsPreferred ? "Active" : "Use", FontSize = 10.5, Padding = new Thickness(8, 3, 8, 3) };
            useBtn.Click += async (_, _) => { await BridgePlayerEngine.Shared.SwitchStreamSourceAsync($"addon:{id}"); RenderActiveView(animate: false); };
            var testBtn = new Button { Content = "Test", FontSize = 10.5, Padding = new Thickness(8, 3, 8, 3) };
            testBtn.Click += async (_, _) =>
            {
                try { await AddonStreamProvider.Shared.TestAddonAsync(a); } catch { }
                RenderActiveView(animate: false);
            };
            var swAndRem = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
            var sw = new ToggleSwitch { IsOn = a.Enabled, OnContent = "", OffContent = "", MinWidth = 42 };
            sw.Toggled += (_, _) => { AddonStreamProvider.Shared.SetEnabled(id, sw.IsOn); WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); };
            var rem = new Button { Content = "✕", FontSize = 10.5, Padding = new Thickness(6, 2, 6, 2) };
            rem.Click += (_, _) => { AddonStreamProvider.Shared.Remove(id); WebViewTokenBridge.Shared.PersistAddons(); StreamBridgeResolver.Shared.ClearCaches(); RenderActiveView(animate: false); };
            swAndRem.Children.Add(sw); swAndRem.Children.Add(rem);

            Grid.SetColumn(idxTb, 0); Grid.SetColumn(info, 1); Grid.SetColumn(up, 2); Grid.SetColumn(dn, 3); Grid.SetColumn(useBtn, 4); Grid.SetColumn(testBtn, 5); Grid.SetColumn(swAndRem, 6);
            r.Children.Add(idxTb); r.Children.Add(info); r.Children.Add(up); r.Children.Add(dn); r.Children.Add(useBtn); r.Children.Add(testBtn); r.Children.Add(swAndRem);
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

    private StackPanel BuildTrafficLightButtons()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(4, 2, 0, 2) };
        Button MakeDot(Color fill, string tooltip, Action onClick)
        {
            var btn = new Button
            {
                Width = 12,
                Height = 12,
                MinWidth = 12,
                MinHeight = 12,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(6),
                BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(fill)
            };
            ToolTipService.SetToolTip(btn, tooltip);
            btn.Click += (_, _) => onClick();
            return btn;
        }
        row.Children.Add(MakeDot(Color.FromArgb(255, 0xFF, 0x5F, 0x57), "Close Hub", Close));
        row.Children.Add(MakeDot(Color.FromArgb(255, 0xFE, 0xBC, 0x2E), "Minimize", () =>
        {
            if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter op) op.Minimize();
        }));
        row.Children.Add(MakeDot(Color.FromArgb(255, 0x28, 0xC8, 0x40), "Maximize / Restore", () =>
        {
            if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter op)
            {
                if (op.State == Microsoft.UI.Windowing.OverlappedPresenterState.Maximized) op.Restore();
                else op.Maximize();
            }
        }));
        return row;
    }

    private Button MakeHeaderVectorIconBtn(string pathData, string tooltip, Color? fixedTint, Action onClick)
    {
        var brush = new SolidColorBrush(fixedTint ?? _tokens.TextSecondary);
        var btn = new Button
        {
            Width = 30,
            Height = 30,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(15),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent),
            Content = AppIcons.CreateIconPath(pathData, 13.5, brush)
        };
        ToolTipService.SetToolTip(btn, tooltip);
        btn.Click += (_, _) => onClick();
        _headerIconButtons.Add((btn, fixedTint));
        return btn;
    }

    private Button MakeHeaderIconBtn(string glyph, string tooltip, Action onClick)
    {
        var btn = new Button
        {
            Width = 30,
            Height = 30,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(15),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent),
            Content = new FontIcon { Glyph = glyph, FontSize = 13 }
        };
        ToolTipService.SetToolTip(btn, tooltip);
        btn.Click += (_, _) => onClick();
        _headerIconButtons.Add((btn, null));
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
        SettingsCategory.Video => "Embedded YouTube Video Mode & Hero stage",
        SettingsCategory.Lyrics => "Live Lyric Flow & Fullscreen TTML Stage",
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

    private void PrepareDarkFrameNoFlash()
    {
        try
        {
            IntPtr hwnd = WindowNative.GetWindowHandle(this);
            if (hwnd == IntPtr.Zero) return;
            // Apply dark DWM attributes + cloak until the first XAML frame paints so Windows never flashes white.
            int dark = _tokens.IsLight ? 0 : 1;
            DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, ref dark, sizeof(int));
            int cloakOn = 1;
            DwmSetWindowAttribute(hwnd, 13 /* DWMWA_CLOAK */, ref cloakOn, sizeof(int));
            if (AppFonts.IsWindows11OrGreater)
            {
                int cap = _tokens.CanvasBg.B << 16 | _tokens.CanvasBg.G << 8 | _tokens.CanvasBg.R;
                DwmSetWindowAttribute(hwnd, 35 /* DWMWA_CAPTION_COLOR */, ref cap, sizeof(int));
            }
            _root.Loaded += (_, _) => DispatcherQueue?.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                int cloakOff = 0;
                DwmSetWindowAttribute(hwnd, 13 /* DWMWA_CLOAK */, ref cloakOff, sizeof(int));
            });
        }
        catch { }
    }

    [global::System.Runtime.InteropServices.DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
