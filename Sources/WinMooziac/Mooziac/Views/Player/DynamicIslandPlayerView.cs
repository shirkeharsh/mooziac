using System.Collections.ObjectModel;
using System.Numerics;
using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Services.Downloads;
using Mooziac.Core.Settings;
using Mooziac.Core.Support;
using Mooziac.Services.Audio;
using Mooziac.Services.Downloads;
using Mooziac.Services.Integrations;
using Mooziac.Services.Library;
using Mooziac.Services.Lyrics;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Views.Components;
using Mooziac.Views.Windows;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.UI;
using PathShape = Microsoft.UI.Xaml.Shapes.Path;

namespace Mooziac.Views.Player;

public enum IslandDrawerMode
{
    None,
    Preferences,
    UpNext,
    Search
}

/// <summary>
/// Full Dynamic Island Mini-Player UI matching macOS DynamicIslandPlayerView:
/// - Clean borderless 360x122 curved pill with properly fitted progress bar + bottom margin
/// - Automatic Hero Mode (176px live WebView2 Video or auto-synced 3D Lyrics + ambient Artwork + Smart Trimmer overlay)
/// - Unified 5-card Drawer: Playlists (+ detail), Liked, History (+ Downloads switcher), Up Next, Lounge (Listen Together)
/// - Top-right Headphones button opening Listen Together Lounge directly + floating reactions &amp; toast feedback.
/// </summary>
public sealed class DynamicIslandPlayerView : Grid
{
    public const double CompactHeight = 122.0;
    public const double HeroVisualHeight = 176.0;
    public const double HeroControlsExtraHeight = 100.0;
    public const double DrawerExtraHeight = 290.0;
    public const double PreferencesExtraHeight = 282.0;

    private readonly Border _pill = new();
    private readonly SystemBackdropElement _liquidBackdrop = new();
    private readonly Border _liquidSheen = new();
    private readonly StackPanel _mainStack = new();

    // Hero Visual Stage (Video / Auto 3D Lyrics / Ambient Artwork / Smart Trimmer)
    private readonly Grid _heroStage = new();
    private readonly Image _heroAmbientImg = new();
    private readonly Grid _heroWebHost = new();
    private readonly HeroLyricsView _heroLyrics = new();
    private readonly Grid _heroTapOverlay = new();
    private readonly StackPanel _heroTopActionsRow = new();
    private readonly Button _heroFullscreenBtn = new();
    private readonly Button _heroStageToggleChip = new();
    private readonly HeroArtworkTrimmerOverlay _heroTrimmerOverlay = new();
    private readonly DispatcherTimer _heroIdleTimer = new();
    private readonly DispatcherTimer _idleWakeTimer = new();
    private readonly DispatcherTimer _heroVideoSyncTimer = new();
    private MediaPlayerElement? _heroVideoEl;
    private MediaPlayer? _heroMediaPlayer;
    private string _heroLoadedVideoId = string.Empty;
    private bool _heroVideoReady;
    private readonly Dictionary<string, (Uri Url, string QualityLabel, DateTimeOffset Expires)> _heroVideoUrlCache = new(StringComparer.Ordinal);
    private POINT _lastIdleCursorPx;
    private bool _isHeroExpanded;
    private bool _showHeroLyrics;
    private bool _isVisualVideoActive;
    private bool _isTrimmerOpen;
    private bool _userForcedArtInHero;
    private bool _userWantsLyrics;
    private bool _heroControlsHidden;

    // Row 0 (Compact Header): Art + Text + Top-Right Actions
    private readonly Grid _compactHeaderRow = new();
    private readonly Border _artCard = new();
    private readonly Image _compactArtImg = new();
    private readonly StackPanel _textStack = new();
    private readonly TextBlock _titleLabel = new();
    private readonly TextBlock _artistLabel = new();
    private readonly StackPanel _topRightStack = new();
    private readonly Border _hqBadge = new();
    private readonly TextBlock _hqLabel = new();
    private readonly NowPlayingSourceBadge _sourceBadge = new();
    private readonly CircularProgressDownloadButton _downloadBtn = new();
    private readonly ReactiveIconButton _hubWindowBtn = new();
    private Image? _hubLogoImage;
    private bool? _hubLogoIsLight;
    private readonly Grid _jamBtnHost = new();
    private readonly ReactiveIconButton _jamTopBtn = new();
    private readonly Border _jamActiveDot = new();
    private readonly ReactiveIconButton _settingsBtn = new();

    // Hero Header (used when Hero stage is expanded)
    private readonly Grid _heroHeaderRow = new();
    private readonly StackPanel _heroTextStack = new();
    private readonly TextBlock _heroTitleLabel = new();
    private readonly TextBlock _heroArtistLabel = new();

    // Row 1 (Centered Transport Bar - exact macOS order)
    private readonly StackPanel _controlsStack = new();
    private readonly ReactiveIconButton _addToPlaylistBtn = new();
    private readonly ReactiveIconButton _repeatBtn = new();
    private readonly ReactiveIconButton _prevBtn = new();
    private readonly ReactiveIconButton _playPauseBtn = new();
    private readonly ReactiveIconButton _nextBtn = new();
    private readonly ReactiveIconButton _likeBtn = new();
    private readonly ReactiveIconButton _searchBtn = new();

    // Row 2 (Bottom Scrubber + Time)
    private readonly Grid _progressRow = new();
    private readonly WaveformProgressView _waveform = new();
    private readonly TextBlock _timeLabel = new();

    // Drawer Host (Preferences / Search / 5-card Library + UpNext + Lounge)
    private readonly Grid _drawerHost = new();
    private readonly GlassSearchField _searchField = new();
    private readonly SearchResultsPanel _searchPanel = new();
    private readonly SettingsPanel _settingsPanel = new();
    private readonly Grid _libraryHubHost = new();
    private readonly Grid _inlineHeaderBar = new();
    private readonly Border _inlineSearchBorder = new();
    private readonly FontIcon _inlineSearchIcon = new() { Glyph = "\uE721", FontSize = 11, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel _inlineActionIcons = new() { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBox _inlineFilterBox = new();
    private readonly TextBlock _inlineSectionLabel = new();
    private string _inlineFilterQuery = string.Empty;
    private readonly Border _historySwitcherBar = new();
    private readonly InlinePlaylistCreateBar _inlineCreatePlaylistBar = new();
    private readonly ScrollViewer _inlineScroll = new();
    private readonly StackPanel _inlineListStack = new() { Spacing = 4 };
    private readonly ItemsRepeater _inlinePlaylistTracks = new() { Layout = new StackLayout { Spacing = 4 } };
    private readonly UpNextAndLoungePanel _upNextPanel = new();
    private readonly List<Border> _navCardBorders = [];
    private readonly List<PathShape> _navCardIcons = [];
    private readonly List<TextBlock> _navCardLabels = [];
    private int _selectedNavIndex = 3; // 0=Playlists, 1=Liked, 2=History(+Downloads), 3=UpNext, 4=Lounge
    private int _historySubTabIndex;   // 0=History, 1=Downloads
    private PlaylistRecord? _inlineDetailPlaylist;
    private ResolvedThemePalette? _inlinePlaylistPalette;

    // Overlays: Floating Toast Banner + Floating Emoji Reactions
    private readonly Border _toastBanner = new();
    private readonly TextBlock _toastLabel = new();
    private readonly DispatcherTimer _toastTimer = new();
    private readonly Grid _reactionsLayer = new();

    private IslandDrawerMode _drawerMode = IslandDrawerMode.None;
    private PlaybackState _lastState = new();
    private string _lastArtKey = string.Empty;
    private bool _lastArtWasPlaceholder = true;
    private string _lastLyricsKey = string.Empty;
    private CancellationTokenSource? _artCts;

    public Func<IntPtr>? GetOwnerWindowHandle
    {
        get => _heroTrimmerOverlay.GetOwnerWindowHandle;
        set => _heroTrimmerOverlay.GetOwnerWindowHandle = value;
    }

    public bool IsTextEditing => _searchField.HasFocus || _upNextPanel.IsTextEditing || _inlineCreatePlaylistBar.HasFocus;
    public bool IsHeroVideoActive => _isHeroExpanded && _heroWebHost.Visibility == Visibility.Visible;
    public HeroLyricsView HeroLyrics => _heroLyrics;
    public SettingsPanel Settings => _settingsPanel;
    public UpNextAndLoungePanel UpNextPanel => _upNextPanel;

    public event Action<double, double>? DesiredSizeChanged;
    public event Action? BrowserModeRequested;
    public event Action? OfflineLibraryRequested;
    public event Action? PlaylistLibraryRequested;
    public event Action? TrackTitleOrArtistChanged;
    public event Action<bool, Grid?>? VisualStageActiveChanged;

    public DynamicIslandPlayerView()
    {
        Width = 360;
        AllowDrop = true;
        DragOver += OnDragOver;
        Drop += OnDrop;

        _toastTimer.Interval = TimeSpan.FromSeconds(2.6);
        _toastTimer.Tick += (_, _) =>
        {
            _toastTimer.Stop();
            _toastBanner.Visibility = Visibility.Collapsed;
        };

        _heroIdleTimer.Interval = TimeSpan.FromSeconds(10);
        _heroIdleTimer.Tick += (_, _) =>
        {
            _heroIdleTimer.Stop();
            if (_isHeroExpanded && !_isTrimmerOpen)
                SetHeroControlsHidden(true);
        };

        _idleWakeTimer.Interval = TimeSpan.FromMilliseconds(150);
        _idleWakeTimer.Tick += OnIdleWakeTimerTick;

        _heroVideoSyncTimer.Interval = TimeSpan.FromMilliseconds(350);
        _heroVideoSyncTimer.Tick += OnHeroVideoSyncTick;

        Unloaded += (_, _) => StopInlineHeroVideo();

        BuildLayout();
        WireEvents();
        ApplyTheme(ArtworkThemeManager.Shared.GetCurrentPalette());

        _pill.PointerEntered += (_, _) => { if (_isHeroExpanded) ResetHeroIdleTimer(); };
        _pill.PointerMoved += (_, _) => { if (_isHeroExpanded) ResetHeroIdleTimer(); };
        _pill.DoubleTapped += (_, e) =>
        {
            // Ignore double-clicks on interactive buttons/sliders/inputs (matches macOS Core.swift:2395).
            if (e.OriginalSource is DependencyObject d)
            {
                for (DependencyObject? cur = d; cur is not null && !ReferenceEquals(cur, _pill); cur = VisualTreeHelper.GetParent(cur))
                {
                    if (cur is Button or TextBox or Slider or ToggleSwitch or ComboBox or ReactiveIconButton or CircularProgressDownloadButton or WaveformProgressView)
                        return;
                }
            }
            e.Handled = true;
            SetDrawerMode(_drawerMode == IslandDrawerMode.Preferences ? IslandDrawerMode.None : IslandDrawerMode.Preferences);
        };
    }

    private void BuildLayout()
    {
        _pill.CornerRadius = new CornerRadius(22);
        _pill.BorderThickness = new Thickness(0);
        _pill.Padding = new Thickness(0);
        UiClipHelper.ApplyRoundedClip(_pill, 22f, 22f);

        _liquidBackdrop.CornerRadius = new CornerRadius(22);
        _liquidBackdrop.HorizontalAlignment = HorizontalAlignment.Stretch;
        _liquidBackdrop.VerticalAlignment = VerticalAlignment.Stretch;
        _liquidBackdrop.IsHitTestVisible = false;
        _liquidBackdrop.Visibility = Visibility.Collapsed;

        _liquidSheen.CornerRadius = new CornerRadius(22);
        _liquidSheen.IsHitTestVisible = false;
        _liquidSheen.Visibility = Visibility.Collapsed;
        UiClipHelper.ApplyRoundedClip(_liquidSheen, 22f, 22f);

        _mainStack.Orientation = Orientation.Vertical;
        _mainStack.Spacing = 0;
        _mainStack.Background = new SolidColorBrush(Colors.Transparent);

        // 0: Hero Visual Stage (full width, rounded top 22)
        _heroStage.Height = HeroVisualHeight;
        _heroStage.Visibility = Visibility.Collapsed;
        _heroStage.CornerRadius = new CornerRadius(22, 22, 10, 10);
        _heroStage.Background = new SolidColorBrush(Color.FromArgb(255, 14, 14, 20));
        UiClipHelper.ApplyRoundedClip(_heroStage, 22f, 10f);

        _heroAmbientImg.Stretch = Stretch.UniformToFill;
        _heroAmbientImg.HorizontalAlignment = HorizontalAlignment.Stretch;
        _heroAmbientImg.VerticalAlignment = VerticalAlignment.Stretch;
        _heroAmbientImg.Source = AppArtworkHelper.GetDefaultAssetImageSource();
        _heroStage.Children.Add(_heroAmbientImg);

        // Live WebView2 Video Host (reparented smoothly when state.HasVideo is active)
        _heroWebHost.HorizontalAlignment = HorizontalAlignment.Stretch;
        _heroWebHost.VerticalAlignment = VerticalAlignment.Stretch;
        _heroWebHost.IsHitTestVisible = false;
        _heroWebHost.Visibility = Visibility.Collapsed;
        _heroStage.Children.Add(_heroWebHost);

        _heroLyrics.Visibility = Visibility.Collapsed;
        _heroLyrics.IsHitTestVisible = false;
        _heroStage.Children.Add(_heroLyrics);

        // Click anywhere on visual stage to collapse Hero cleanly; right-click to open Smart Trimmer
        _heroTapOverlay.Background = new SolidColorBrush(Colors.Transparent);
        _heroTapOverlay.HorizontalAlignment = HorizontalAlignment.Stretch;
        _heroTapOverlay.VerticalAlignment = VerticalAlignment.Stretch;
        _heroTapOverlay.PointerEntered += (_, _) =>
        {
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
            ResetHeroIdleTimer();
        };
        _heroTapOverlay.PointerMoved += (_, _) => ResetHeroIdleTimer();
        _heroTapOverlay.PointerExited += (_, _) => ProtectedCursor = null;
        _heroTapOverlay.Tapped += (_, e) =>
        {
            e.Handled = true;
            if (!_isTrimmerOpen && !WindowDrag.Moved)
                ToggleHeroExpanded(false);
        };
        _heroTapOverlay.RightTapped += (_, e) =>
        {
            e.Handled = true;
            var menu = new MenuFlyout();
            var vidItem = new MenuFlyoutItem { Text = "Open Video Stage (Fullscreen)" };
            vidItem.Click += (_, _) => FullscreenVideoWindow.ShowInstance();
            var lyrItem = new MenuFlyoutItem { Text = "Open Fullscreen Lyrics" };
            lyrItem.Click += (_, _) => FullscreenLyricsStageWindow.ShowInstance();
            var trimItem = new MenuFlyoutItem { Text = _isTrimmerOpen ? "Close Best Part Trimmer" : "Open Best Part Trimmer" };
            trimItem.Click += (_, _) => ToggleHeroTrimmer(!_isTrimmerOpen);
            menu.Items.Add(vidItem);
            menu.Items.Add(lyrItem);
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(trimItem);
            menu.ShowAt(_heroTapOverlay, e.GetPosition(_heroTapOverlay));
        };
        _heroStage.Children.Add(_heroTapOverlay);

        // Subtle Hero Stage Chips (Right): Lyrics/Art toggle + Collapse (Right-Click artwork/stage opens Smart Trimmer)
        _heroTopActionsRow.Orientation = Orientation.Horizontal;
        _heroTopActionsRow.Spacing = 6;
        _heroTopActionsRow.HorizontalAlignment = HorizontalAlignment.Right;

        ConfigureHeroChip(_heroFullscreenBtn, "Fullscreen");
        ToolTipService.SetToolTip(_heroFullscreenBtn, "Open Fullscreen Video Stage");
        _heroFullscreenBtn.Click += (_, _) =>
        {
            StopInlineHeroVideo();
            FullscreenVideoWindow.ShowInstance(_lastState.VideoId, _lastState.Title, _lastState.Artist, _lastState.ArtworkUrl);
        };
        ConfigureHeroChip(_heroStageToggleChip, "Lyrics");
        var collapseChip = new Button { Tag = "interactive" };
        ConfigureHeroChip(collapseChip, "▾");
        ToolTipService.SetToolTip(collapseChip, "Collapse Player");
        collapseChip.Click += (_, _) => ToggleHeroExpanded(false);
        _heroTopActionsRow.Children.Add(_heroFullscreenBtn);
        _heroTopActionsRow.Children.Add(_heroStageToggleChip);
        _heroTopActionsRow.Children.Add(collapseChip);
        _heroTopActionsRow.Margin = new Thickness(8, 0, 0, 0);
        _heroTopActionsRow.VerticalAlignment = VerticalAlignment.Center;

        _heroTrimmerOverlay.Tag = "interactive"; // has its own drag handles
        _heroTrimmerOverlay.Visibility = Visibility.Collapsed;
        _heroTrimmerOverlay.CloseRequested += () => ToggleHeroTrimmer(false);
        _heroTrimmerOverlay.ToastRequested += ShowToast;
        _heroStage.Children.Add(_heroTrimmerOverlay);

        _mainStack.Children.Add(_heroStage);

        // Hero Text Block + persistent action chips directly under Hero stage (never obscured by WebView2 video HWND)
        _heroHeaderRow.Visibility = Visibility.Collapsed;
        _heroHeaderRow.Margin = new Thickness(16, 8, 16, 0);
        _heroHeaderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _heroHeaderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _heroTextStack.Spacing = 1;
        _heroTitleLabel.Text = "Not Playing";
        _heroTitleLabel.FontSize = 13.5;
        _heroTitleLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _heroTitleLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _heroTitleLabel.MaxLines = 1;
        _heroArtistLabel.Text = "YouTube Music";
        _heroArtistLabel.FontSize = 11;
        _heroArtistLabel.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        _heroArtistLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _heroArtistLabel.MaxLines = 1;
        _heroTextStack.Children.Add(_heroTitleLabel);
        _heroTextStack.Children.Add(_heroArtistLabel);
        Grid.SetColumn(_heroTextStack, 0);
        _heroHeaderRow.Children.Add(_heroTextStack);

        Grid.SetColumn(_heroTopActionsRow, 1);
        _heroHeaderRow.Children.Add(_heroTopActionsRow);

        _mainStack.Children.Add(_heroHeaderRow);

        // Compact Top Row: [Artwork 44x44] [Title/Artist] [HQ, Download, Headphones(Lounge), More]
        _compactHeaderRow.Margin = new Thickness(14, 10, 14, 0);
        _compactHeaderRow.Background = new SolidColorBrush(Colors.Transparent);
        _compactHeaderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _compactHeaderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _compactHeaderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _artCard.Width = 44;
        _artCard.Height = 44;
        _artCard.CornerRadius = new CornerRadius(10);
        UiClipHelper.ApplyRoundedClip(_artCard, 10f, 10f);
        _compactArtImg.Width = 44;
        _compactArtImg.Height = 44;
        _compactArtImg.Stretch = Stretch.UniformToFill;
        _compactArtImg.Source = AppArtworkHelper.GetDefaultAssetImageSource();
        _artCard.Child = _compactArtImg;
        _artCard.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        _artCard.PointerExited += (_, _) => ProtectedCursor = null;
        _artCard.Tapped += (_, e) =>
        {
            e.Handled = true;
            if (!WindowDrag.Moved)
                ToggleHeroExpanded(!_isHeroExpanded);
        };
        ToolTipService.SetToolTip(_artCard, "Expand Video, Artwork & 3D Lyrics");
        Grid.SetColumn(_artCard, 0);
        _compactHeaderRow.Children.Add(_artCard);

        _textStack.VerticalAlignment = VerticalAlignment.Top;
        _textStack.Margin = new Thickness(12, 2, 8, 0);
        _textStack.Spacing = 1;
        _textStack.Background = new SolidColorBrush(Colors.Transparent);
        _titleLabel.Text = "Not Playing";
        _titleLabel.FontSize = 13;
        _titleLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _titleLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _titleLabel.MaxLines = 1;
        _artistLabel.Text = "YouTube Music";
        _artistLabel.FontSize = 11;
        _artistLabel.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        _artistLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _artistLabel.MaxLines = 1;
        _textStack.Children.Add(_titleLabel);
        _textStack.Children.Add(_artistLabel);
        Grid.SetColumn(_textStack, 1);
        _compactHeaderRow.Children.Add(_textStack);

        _topRightStack.Orientation = Orientation.Horizontal;
        _topRightStack.Spacing = 6;
        _topRightStack.VerticalAlignment = VerticalAlignment.Top;
        _topRightStack.Margin = new Thickness(0, 2, 0, 0);

        _hqBadge.CornerRadius = new CornerRadius(4);
        _hqBadge.Padding = new Thickness(4, 1, 4, 1);
        _hqBadge.Visibility = Visibility.Collapsed;
        _hqBadge.VerticalAlignment = VerticalAlignment.Center;
        _hqLabel.Text = "HQ";
        _hqLabel.FontSize = 8.5;
        _hqLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _hqBadge.Child = _hqLabel;

        ToolTipService.SetToolTip(_downloadBtn, "Download Song");
        _downloadBtn.Visibility = Visibility.Collapsed;
        ConfigureBtn(_hubWindowBtn, "\uE8D6", 11.5, "Open Mooziac Hub (Liquid Glass)", 18, AppIcons.MusicNote);
        var logoPath = AppArtworkHelper.EnsureAssetFile("MenuBarIcon.png") ?? AppArtworkHelper.EnsureAssetFile("MOOZIAC_transparent.png");
        if (!string.IsNullOrEmpty(logoPath))
        {
            _hubLogoIsLight = true;
            _hubLogoImage = new Image
            {
                Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(logoPath)),
                Width = 12,
                Height = 12,
                Stretch = Stretch.Uniform,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                // Match adjacent Jam & '...' optical weight (slightly smaller than 15px)
                Margin = new Thickness(0, -0.5, 0, 0.5)
            };
            _hubWindowBtn.Content = _hubLogoImage;
        }
        _hubWindowBtn.Click += (_, _) =>
        {
            _hubWindowBtn.AnimatePop();
            MooziacHubWindow.ShowInstance();
        };
        ConfigureBtn(_jamTopBtn, "\uE7F6", 11.5, "Listen Together (Lounge)", 18, AppIcons.Headphones);
        _jamActiveDot.Width = 5;
        _jamActiveDot.Height = 5;
        _jamActiveDot.CornerRadius = new CornerRadius(2.5);
        _jamActiveDot.Background = new SolidColorBrush(Color.FromArgb(255, 50, 215, 75));
        _jamActiveDot.HorizontalAlignment = HorizontalAlignment.Right;
        _jamActiveDot.VerticalAlignment = VerticalAlignment.Top;
        _jamActiveDot.IsHitTestVisible = false;
        _jamActiveDot.Visibility = Visibility.Collapsed;
        _jamBtnHost.Width = 18;
        _jamBtnHost.Height = 18;
        _jamBtnHost.Children.Add(_jamTopBtn);
        _jamBtnHost.Children.Add(_jamActiveDot);

        ConfigureBtn(_settingsBtn, "\uE712", 11.5, "Player Preferences", 18, AppIcons.MoreDots);

        // Source badge intentionally hidden on miniplayer (lives inside Mooziac Hub only).
        _sourceBadge.Visibility = Visibility.Collapsed;
        _topRightStack.Children.Add(_hqBadge);
        _topRightStack.Children.Add(_hubWindowBtn);
        _topRightStack.Children.Add(_jamBtnHost);
        _topRightStack.Children.Add(_settingsBtn);
        Grid.SetColumn(_topRightStack, 2);
        _compactHeaderRow.Children.Add(_topRightStack);

        _mainStack.Children.Add(_compactHeaderRow);

        // Centered 7-icon Transport Bar (exact macOS Core.swift:677-683 sizes & spacing=7)
        _controlsStack.Orientation = Orientation.Horizontal;
        _controlsStack.HorizontalAlignment = HorizontalAlignment.Center;
        _controlsStack.VerticalAlignment = VerticalAlignment.Center;
        _controlsStack.Background = new SolidColorBrush(Colors.Transparent);
        _controlsStack.Spacing = 7;
        _controlsStack.Margin = new Thickness(14, 6, 14, 0);

        ConfigureBtn(_addToPlaylistBtn, "\uE8FD", 13.5, "Playlists, History & Downloads", 24, AppIcons.Playlists);
        ConfigureBtn(_repeatBtn, "\uE8EE", 14.0, "Repeat Track", 24, AppIcons.Repeat);
        ConfigureBtn(_prevBtn, "\uE892", 14.3, "Previous Track", 24, AppIcons.Previous);
        ConfigureBtn(_playPauseBtn, "\uE768", 15.0, "Play / Pause", 26, AppIcons.Play);
        ConfigureBtn(_nextBtn, "\uE893", 14.3, "Next Track", 24, AppIcons.Next);
        ConfigureBtn(_likeBtn, "\uEB51", 16.0, "Like Track", 24, AppIcons.HeartOutline);
        ConfigureBtn(_searchBtn, "\uE721", 15.5, "Search Songs or /video", 24, AppIcons.Search);

        _controlsStack.Children.Add(_addToPlaylistBtn);
        _controlsStack.Children.Add(_repeatBtn);
        _controlsStack.Children.Add(_prevBtn);
        _controlsStack.Children.Add(_playPauseBtn);
        _controlsStack.Children.Add(_nextBtn);
        _controlsStack.Children.Add(_likeBtn);
        _controlsStack.Children.Add(_searchBtn);

        // Bottom Scrubber + Timestamp Row (10 + 44 + 6 + 26 + 6 + 14 + 10 = 116 <= 122 -> ZERO clipping!)
        _progressRow.Background = new SolidColorBrush(Colors.Transparent);
        _progressRow.Margin = new Thickness(14, 6, 14, 10);
        _progressRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _progressRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        Grid.SetColumn(_waveform, 0);
        _progressRow.Children.Add(_waveform);

        _timeLabel.Text = "0:00 / 0:00";
        _timeLabel.FontSize = 10;
        _timeLabel.Margin = new Thickness(10, 0, 0, 0);
        _timeLabel.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_timeLabel, 1);
        _progressRow.Children.Add(_timeLabel);

        _mainStack.Children.Add(_controlsStack);
        _mainStack.Children.Add(_progressRow);

        // Expandable Drawer Host
        _drawerHost.Height = DrawerExtraHeight;
        _drawerHost.Visibility = Visibility.Collapsed;
        _drawerHost.Margin = new Thickness(12, 0, 12, 12);
        _drawerHost.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _drawerHost.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        _searchField.PlaceholderText = "Search songs or /video ...";
        _searchField.Visibility = Visibility.Collapsed;
        _searchField.Margin = new Thickness(0, 0, 0, 6);
        Grid.SetRow(_searchField, 0);
        _drawerHost.Children.Add(_searchField);

        var drawerContent = new Grid();
        _searchPanel.Visibility = Visibility.Collapsed;
        _settingsPanel.Visibility = Visibility.Collapsed;
        _libraryHubHost.Visibility = Visibility.Collapsed;
        BuildLibraryHubHost();

        drawerContent.Children.Add(_searchPanel);
        drawerContent.Children.Add(_settingsPanel);
        drawerContent.Children.Add(_libraryHubHost);
        Grid.SetRow(drawerContent, 1);
        _drawerHost.Children.Add(drawerContent);

        _mainStack.Children.Add(_drawerHost);

        // Reactions + Toast Banner overlays
        _reactionsLayer.IsHitTestVisible = false;

        _toastBanner.HorizontalAlignment = HorizontalAlignment.Center;
        _toastBanner.VerticalAlignment = VerticalAlignment.Top;
        _toastBanner.Margin = new Thickness(12, 8, 12, 0);
        _toastBanner.Padding = new Thickness(12, 5, 12, 5);
        _toastBanner.CornerRadius = new CornerRadius(12);
        _toastBanner.Background = new SolidColorBrush(Color.FromArgb(228, 18, 18, 28));
        _toastBanner.Visibility = Visibility.Collapsed;
        _toastBanner.IsHitTestVisible = true;
        UiCursorHelper.SetHandCursor(_toastBanner);
        _toastBanner.Tapped += (_, _) =>
        {
            if (Mooziac.Services.System.UpdateManager.Shared.Stage == Mooziac.Services.System.UpdateStage.ReadyToRestart)
            {
                _ = Mooziac.Services.System.UpdateManager.Shared.ApplyStagedUpdateAndRestartAsync();
            }
        };
        _toastLabel.FontSize = 11;
        _toastLabel.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        _toastLabel.Foreground = new SolidColorBrush(Colors.White);
        _toastLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _toastBanner.Child = _toastLabel;

        var layers = new Grid();
        layers.Children.Add(_liquidBackdrop);
        layers.Children.Add(_liquidSheen);
        layers.Children.Add(_mainStack);
        layers.Children.Add(_reactionsLayer);
        layers.Children.Add(_toastBanner);
        _pill.Child = layers;
        Children.Add(_pill);
    }

    private static void ConfigureHeroChip(Button btn, string label)
    {
        ReactiveIconButton.ApplyBorderlessTemplate(btn);
        btn.Content = new Border
        {
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(9, 3, 9, 3),
            Background = new SolidColorBrush(Color.FromArgb(145, 16, 16, 24)),
            Child = new TextBlock
            {
                Text = label,
                FontSize = 10.5,
                Foreground = new SolidColorBrush(Colors.White)
            }
        };
        btn.Padding = new Thickness(0);
    }

    private void BuildLibraryHubHost()
    {
        _libraryHubHost.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // 5 nav cards
        _libraryHubHost.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // History/Downloads switcher or action header
        _libraryHubHost.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // History+Downloads toggle pill
        _libraryHubHost.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // Content

        var navGrid = new Grid { ColumnSpacing = 5, Margin = new Thickness(0, 0, 0, 6) };
        var specs = new (string IconPath, string Label, int TabIdx)[]
        {
            (AppIcons.Playlists, "Playlists", 0),
            (AppIcons.HeartOutline, "Liked Songs", 1),
            (AppIcons.HistoryClock, "History", 2),
            (AppIcons.UpNextQueue, "Up Next", 3),
            (AppIcons.Headphones, "Lounge", 4)
        };

        for (int i = 0; i < specs.Length; i++)
        {
            navGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int idx = specs[i].TabIdx;

            var card = new Border
            {
                Height = 46,
                CornerRadius = new CornerRadius(12),
                BorderThickness = new Thickness(0),
                Tag = "interactive",
                Padding = new Thickness(3, 5, 3, 4)
            };
            var stack = new StackPanel
            {
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Spacing = 2
            };
            var ic = AppIcons.CreateIconPath(specs[i].IconPath, 13.5);
            var lbl = new TextBlock
            {
                Text = specs[i].Label,
                FontSize = 9.5,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                HorizontalAlignment = HorizontalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis
            };
            stack.Children.Add(ic);
            stack.Children.Add(lbl);
            card.Child = stack;

            card.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
            card.PointerExited += (_, _) => ProtectedCursor = null;
            card.Tapped += (_, e) =>
            {
                e.Handled = true;
                HandleNavCardTapped(idx);
            };

            Grid.SetColumn(card, i);
            navGrid.Children.Add(card);
            _navCardBorders.Add(card);
            _navCardIcons.Add(ic);
            _navCardLabels.Add(lbl);
        }

        Grid.SetRow(navGrid, 0);
        _libraryHubHost.Children.Add(navGrid);

        _inlineFilterBox.PlaceholderText = "Search";
        _inlineFilterBox.BorderThickness = new Thickness(0);
        _inlineFilterBox.Background = new SolidColorBrush(Colors.Transparent);
        _inlineFilterBox.FontSize = 11;
        _inlineFilterBox.Padding = new Thickness(2, 3, 4, 3);
        _inlineFilterBox.VerticalAlignment = VerticalAlignment.Center;
        _inlineFilterBox.TextChanged += (_, _) =>
        {
            _inlineFilterQuery = (_inlineFilterBox.Text ?? "").Trim();
            RefreshLibraryHubContent();
        };

        _inlineHeaderBar.ColumnSpacing = 6;
        _inlineHeaderBar.Margin = new Thickness(0, 0, 0, 6);
        _inlineHeaderBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _inlineHeaderBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _inlineSearchBorder.CornerRadius = new CornerRadius(14);
        _inlineSearchBorder.Height = 28;
        _inlineSearchBorder.Padding = new Thickness(9, 0, 6, 0);
        _inlineSearchBorder.BorderThickness = new Thickness(1);
        var sGrid = new Grid { ColumnSpacing = 4 };
        sGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_inlineSearchIcon, 0);
        Grid.SetColumn(_inlineFilterBox, 1);
        sGrid.Children.Add(_inlineSearchIcon);
        sGrid.Children.Add(_inlineFilterBox);
        _inlineSearchBorder.Child = sGrid;
        Grid.SetColumn(_inlineSearchBorder, 0);
        Grid.SetColumn(_inlineActionIcons, 1);
        _inlineHeaderBar.Children.Add(_inlineSearchBorder);
        _inlineHeaderBar.Children.Add(_inlineActionIcons);

        Grid.SetRow(_inlineHeaderBar, 1);
        _libraryHubHost.Children.Add(_inlineHeaderBar);

        _inlineSectionLabel.FontSize = 9.5;
        _inlineSectionLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _inlineSectionLabel.CharacterSpacing = 60;
        _inlineSectionLabel.Margin = new Thickness(4, 0, 0, 4);

        _historySwitcherBar.CornerRadius = new CornerRadius(10);
        _historySwitcherBar.Padding = new Thickness(3);
        _historySwitcherBar.Margin = new Thickness(0, 0, 0, 6);
        _historySwitcherBar.Visibility = Visibility.Collapsed;
        Grid.SetRow(_historySwitcherBar, 2);
        _libraryHubHost.Children.Add(_historySwitcherBar);

        _inlineCreatePlaylistBar.Margin = new Thickness(0, 0, 0, 6);
        _inlineCreatePlaylistBar.CreateConfirmed += name =>
        {
            _ = PlaylistManager.Shared.CreatePlaylist(name);
            RefreshLibraryHubContent();
            ShowToast($"✓ Created \"{name}\"");
        };
        Grid.SetRow(_inlineCreatePlaylistBar, 2);
        _libraryHubHost.Children.Add(_inlineCreatePlaylistBar);

        _inlineScroll.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        _inlineScroll.ViewChanging += (_, _) => SwipeActionCoordinator.Shared.CloseAll();
        _inlineScroll.Content = _inlineListStack;
        _inlinePlaylistTracks.ItemTemplate = (DataTemplate)Application.Current.Resources["InlinePlaylistTrackTemplate"];
        _inlinePlaylistTracks.ElementPrepared += OnInlinePlaylistTrackPrepared;
        _inlinePlaylistTracks.ElementClearing += (_, e) => ((Border)e.Element).Child = null;
        Grid.SetRow(_inlineScroll, 3);
        _libraryHubHost.Children.Add(_inlineScroll);

        _upNextPanel.ToastRequested += ShowToast;
        Grid.SetRow(_upNextPanel, 3);
        _libraryHubHost.Children.Add(_upNextPanel);
    }

    private void HandleNavCardTapped(int idx)
    {
        if (idx != 0)
        {
            _inlineDetailPlaylist = null;
            _inlineCreatePlaylistBar.Close();
        }
        _inlineFilterQuery = string.Empty;
        _inlineFilterBox.Text = string.Empty;
        _selectedNavIndex = idx;
        ApplyNavCardStyles(ArtworkThemeManager.Shared.GetCurrentPalette());
        RefreshLibraryHubContent();
    }

    private void RefreshLibraryHubContent()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _inlineActionIcons.Children.Clear();
        _inlineListStack.Children.Clear();
        if (_selectedNavIndex != 0 || _inlineDetailPlaylist is null)
            ShowInlineListStack();

        bool isPanelTab = _selectedNavIndex is 3 or 4;
        _inlineScroll.Visibility = isPanelTab ? Visibility.Collapsed : Visibility.Visible;
        _historySwitcherBar.Visibility = _selectedNavIndex == 2 ? Visibility.Visible : Visibility.Collapsed;

        if (isPanelTab)
        {
            _upNextPanel.ActiveSection = _selectedNavIndex == 4 ? UpNextSectionKind.Lounge : UpNextSectionKind.UpNext;
            _upNextPanel.Visibility = Visibility.Visible;
            _upNextPanel.SetUpNextPollingEnabled(_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 3);
            BuildInlineHeaderActions(p);
            _ = _upNextPanel.ReloadAsync();
            _upNextPanel.InvalidateMeasure();
            _upNextPanel.UpdateLayout();
            return;
        }
        _upNextPanel.SetUpNextPollingEnabled(false);
        _upNextPanel.Visibility = Visibility.Collapsed;

        BuildInlineHeaderActions(p);

        switch (_selectedNavIndex)
        {
            case 0:
                if (_inlineDetailPlaylist is { } pl) RenderInlinePlaylistDetail(pl, p);
                else RenderInlinePlaylists(p);
                break;
            case 1:
                RenderInlineLiked(p);
                break;
            case 2:
                BuildInlineHistorySwitcher(p);
                if (_historySubTabIndex == 1) RenderInlineDownloads(p);
                else RenderInlineHistory(p);
                break;
        }
    }

    private void BuildInlineHeaderActions(ResolvedThemePalette p)
    {
        // Exact macOS layout: [Persistent rounded Search pill (keeps focus)] [icon-only Play / Shuffle / + / Back]
        _inlineSearchBorder.Background = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(18, 0, 0, 0) : Color.FromArgb(20, 255, 255, 255));
        _inlineSearchBorder.BorderBrush = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(26, 0, 0, 0) : Color.FromArgb(28, 255, 255, 255));
        _inlineSearchIcon.Foreground = new SolidColorBrush(p.SecondaryTextColor);
        _inlineFilterBox.Foreground = new SolidColorBrush(p.PrimaryTextColor);
        _inlineFilterBox.RequestedTheme = p.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark;

        var icons = _inlineActionIcons;
        Button MakeIconBtn(string glyph, string tooltip, Action onClick)
        {
            var b = new Button
            {
                Width = 26,
                Height = 26,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(13),
                BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Colors.Transparent),
                Content = new FontIcon { Glyph = glyph, FontSize = 11.5, Foreground = new SolidColorBrush(p.PrimaryTextColor) }
            };
            ToolTipService.SetToolTip(b, tooltip);
            b.PointerEntered += (_, _) => b.Opacity = 0.72;
            b.PointerExited += (_, _) => b.Opacity = 1.0;
            b.Click += (_, _) => onClick();
            return b;
        }

        if (_selectedNavIndex == 0 && _inlineDetailPlaylist is { } pl)
        {
            icons.Children.Add(MakeIconBtn("\uE72B", "Back to Playlists", () =>
            {
                _inlineDetailPlaylist = null;
                _inlineFilterQuery = string.Empty;
                _inlineFilterBox.Text = string.Empty;
                RefreshLibraryHubContent();
            }));
            icons.Children.Add(MakeIconBtn("\uE768", "Play All", () =>
                PlaylistPlaybackController.Shared.StartPlaylist(pl.Id, null, shuffle: false)));
            icons.Children.Add(MakeIconBtn("\uE8B1", "Shuffle", () =>
                PlaylistPlaybackController.Shared.StartPlaylist(pl.Id, null, shuffle: true)));
        }
        else if (_selectedNavIndex == 0)
        {
            icons.Children.Add(MakeIconBtn("\uE710", "New Playlist", PromptCreateInlinePlaylist));
            icons.Children.Add(MakeIconBtn("\uE8A7", "Open Full Playlists", () => PlaylistLibraryRequested?.Invoke()));
        }
        else if (_selectedNavIndex == 1)
        {
            icons.Children.Add(MakeIconBtn("\uE768", "Play All Liked Songs", () =>
                PlaylistPlaybackController.Shared.StartLikedSongsPlayback(LikedSongsManager.Shared.FetchLikedSongs(), null, shuffle: false)));
            icons.Children.Add(MakeIconBtn("\uE8B1", "Shuffle Liked Songs", () =>
                PlaylistPlaybackController.Shared.StartLikedSongsPlayback(LikedSongsManager.Shared.FetchLikedSongs(), null, shuffle: true)));
        }
        else if (_selectedNavIndex == 2)
        {
            if (_historySubTabIndex == 1)
            {
                icons.Children.Add(MakeIconBtn("\uE768", "Play Offline", () =>
                    PlaylistPlaybackController.Shared.StartDownloadsPlayback(LocalLibraryManager.Shared.AllTracks, null, shuffle: false)));
                icons.Children.Add(MakeIconBtn("\uE8B1", "Shuffle Offline", () =>
                    PlaylistPlaybackController.Shared.StartDownloadsPlayback(LocalLibraryManager.Shared.AllTracks, null, shuffle: true)));
            }
        }
        else if (_selectedNavIndex == 3)
        {
            icons.Children.Add(MakeIconBtn("\uE72C", "Refresh Queue", () => _ = _upNextPanel.ReloadAsync()));
            icons.Children.Add(MakeIconBtn("\uE8B1", "Radio Mix", () =>
                PlaylistPlaybackController.Shared.TriggerInfiniteFlow(ResolveCurrentVideoId(_lastState))));
        }
    }

    private void BuildInlineHistorySwitcher(ResolvedThemePalette p)
    {
        _historySwitcherBar.Background = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(18, 0, 0, 0)
            : Color.FromArgb(20, 255, 255, 255));
        var row = new Grid { ColumnSpacing = 4 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        Button MakePill(string text, int subIdx)
        {
            bool sel = _historySubTabIndex == subIdx;
            var b = new Button
            {
                Content = text,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                FontSize = 10.5,
                FontWeight = sel ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium,
                CornerRadius = new CornerRadius(8),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(6, 3, 6, 3),
                Background = new SolidColorBrush(sel ? p.AccentColor : Colors.Transparent),
                Foreground = new SolidColorBrush(sel ? p.AccentForegroundColor : p.SecondaryTextColor)
            };
            b.Click += (_, _) =>
            {
                _historySubTabIndex = subIdx;
                RefreshLibraryHubContent();
            };
            return b;
        }

        var h = MakePill("History", 0);
        var d = MakePill($"Downloads ({LocalLibraryManager.Shared.AllTracks.Count})", 1);
        Grid.SetColumn(h, 0);
        Grid.SetColumn(d, 1);
        row.Children.Add(h);
        row.Children.Add(d);
        _historySwitcherBar.Child = row;
    }

    private void RenderInlinePlaylists(ResolvedThemePalette p)
    {
        _inlineSectionLabel.Text = "PLAYLISTS";
        _inlineSectionLabel.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        _inlineListStack.Children.Add(_inlineSectionLabel);

        var playlists = PlaylistManager.Shared.FetchPlaylists()
            .Where(pl => string.IsNullOrEmpty(_inlineFilterQuery) || pl.Name.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase))
            .ToList();
        if (playlists.Count == 0)
        {
            _inlineListStack.Children.Add(MakeEmptyNote(string.IsNullOrEmpty(_inlineFilterQuery) ? "No playlists yet — tap + above" : "No matching playlists", p));
            return;
        }
        foreach (var pl in playlists)
        {
            string countLbl = pl.ItemCount == 1 ? "1 song" : $"{pl.ItemCount} songs";
            var card = MakeCompactRow(pl.Name, countLbl, p, glyph: "\uE8FD");
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () =>
            {
                _inlineDetailPlaylist = pl;
                _inlineFilterQuery = string.Empty;
                _inlineFilterBox.Text = string.Empty;
                RefreshLibraryHubContent();
            };
            swipe.DeleteRequested += () =>
            {
                PlaylistManager.Shared.DeletePlaylist(pl.Id);
                RefreshLibraryHubContent();
            };
            _inlineListStack.Children.Add(swipe);
        }
    }

    private void RenderInlinePlaylistDetail(PlaylistRecord pl, ResolvedThemePalette p)
    {
        var items = PlaylistManager.Shared.FetchPlaylistItems(pl.Id);
        if (items.Count == 0)
        {
            ShowInlineListStack();
            _inlineListStack.Children.Add(MakeEmptyNote("Playlist is empty", p));
            return;
        }

        if (_inlinePlaylistPalette == p && _inlinePlaylistTracks.ItemsSource is ObservableCollection<PlaylistItemRecord> current &&
            current.SequenceEqual(items))
            return;

        _inlinePlaylistPalette = p;
        _inlinePlaylistTracks.ItemsSource = new ObservableCollection<PlaylistItemRecord>(items);
        if (!ReferenceEquals(_inlineScroll.Content, _inlinePlaylistTracks))
        {
            _inlineScroll.ChangeView(null, 0, null, disableAnimation: true);
            _inlineScroll.Content = _inlinePlaylistTracks;
        }
    }

    private void ShowInlineListStack()
    {
        if (ReferenceEquals(_inlineScroll.Content, _inlineListStack)) return;

        _inlinePlaylistTracks.ItemsSource = null;
        _inlineScroll.Content = _inlineListStack;
    }

    private void OnInlinePlaylistTrackPrepared(ItemsRepeater sender, ItemsRepeaterElementPreparedEventArgs e)
    {
        var items = (ObservableCollection<PlaylistItemRecord>)sender.ItemsSource;
        var item = items[e.Index];
        var p = _inlinePlaylistPalette ?? ArtworkThemeManager.Shared.GetCurrentPalette();
        var card = MakeCompactRow(item.Title, string.IsNullOrWhiteSpace(item.Artist) ? "Unknown Artist" : item.Artist, p);
        var swipe = new SwipeToDeleteContainer { RowContent = card };
        swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartPlaylist(item.PlaylistId, item.Id);
        swipe.DeleteRequested += () =>
        {
            PlaylistManager.Shared.RemoveTrack(item.Id, item.PlaylistId);
            // A single-item notification keeps the current scroll position after deleting a track.
            if (_inlineDetailPlaylist is { IsSmart: false } && ReferenceEquals(sender.ItemsSource, items))
                items.Remove(item);
        };
        ((Border)e.Element).Child = swipe;
    }

    private void RenderInlineLiked(ResolvedThemePalette p)
    {
        _inlineSectionLabel.Text = "LIKED SONGS";
        _inlineSectionLabel.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        _inlineListStack.Children.Add(_inlineSectionLabel);

        var liked = LikedSongsManager.Shared.FetchLikedSongs()
            .Where(s => string.IsNullOrEmpty(_inlineFilterQuery)
                     || s.Title.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase)
                     || s.Artist.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase))
            .ToList();
        if (liked.Count == 0)
        {
            _inlineListStack.Children.Add(MakeEmptyNote(string.IsNullOrEmpty(_inlineFilterQuery) ? "No liked songs yet" : "No matching liked songs", p));
            return;
        }
        foreach (var song in liked)
        {
            string sub = string.IsNullOrWhiteSpace(song.Artist) ? "♥ Saved" : $"{song.Artist} · ♥ Saved";
            var card = MakeCompactRow(song.Title, sub, p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartLikedSongsPlayback(liked, song.VideoId);
            swipe.DeleteRequested += () =>
            {
                LikedSongsManager.Shared.RemoveLikedSong(song.VideoId);
                RefreshLibraryHubContent();
            };
            _inlineListStack.Children.Add(swipe);
        }
    }

    private void RenderInlineHistory(ResolvedThemePalette p)
    {
        _inlineSectionLabel.Text = "HISTORY";
        _inlineSectionLabel.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        _inlineListStack.Children.Add(_inlineSectionLabel);

        var history = HistoryManager.Shared.FetchHistory(80, 0)
            .Where(h => string.IsNullOrEmpty(_inlineFilterQuery)
                     || h.Title.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase)
                     || h.Artist.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase))
            .ToList();
        if (history.Count == 0)
        {
            _inlineListStack.Children.Add(MakeEmptyNote("No play history yet", p));
            return;
        }
        foreach (var h in history)
        {
            var card = MakeCompactRow(h.Title, $"{h.Artist} · {h.RelativePlayedTimeString}", p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () =>
            {
                if (!string.IsNullOrEmpty(h.YtVideoId))
                    _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(h.YtVideoId, h.Title, h.Artist, h.ArtworkUrl);
            };
            swipe.DeleteRequested += () =>
            {
                HistoryManager.Shared.DeleteHistoryItem(h.Id);
                RefreshLibraryHubContent();
            };
            _inlineListStack.Children.Add(swipe);
        }
    }

    private void RenderInlineDownloads(ResolvedThemePalette p)
    {
        _inlineSectionLabel.Text = "DOWNLOADS";
        _inlineSectionLabel.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        _inlineListStack.Children.Add(_inlineSectionLabel);

        var tracks = LocalLibraryManager.Shared.AllTracks
            .Where(t => string.IsNullOrEmpty(_inlineFilterQuery)
                     || t.Title.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase)
                     || t.Artist.Contains(_inlineFilterQuery, StringComparison.OrdinalIgnoreCase))
            .ToList();
        if (tracks.Count == 0)
        {
            _inlineListStack.Children.Add(MakeEmptyNote("No downloaded songs yet — tap ⬇ on any song", p));
            return;
        }
        foreach (var t in tracks)
        {
            var card = MakeCompactRow(t.Title, $"{t.Artist} · {StringHelpers.FormatTime(t.Duration)}", p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartDownloadsPlayback(tracks, t.Id);
            swipe.DeleteRequested += () =>
            {
                NativeAudioPlayer.Shared.HandleTrackDeleted(t.Id);
                try { if (File.Exists(t.FilePath)) File.Delete(t.FilePath); } catch { }
                LocalLibraryManager.Shared.ScanLibrary();
                RefreshLibraryHubContent();
            };
            _inlineListStack.Children.Add(swipe);
        }
    }

    private static Border MakeCompactRow(string title, string subtitle, ResolvedThemePalette p, string glyph = "\uE768")
    {
        // Exact macOS miniplayer row: crisp left play glyph + title + clean muted subtitle + delicate 1px border
        var row = new Grid { ColumnSpacing = 9, Padding = new Thickness(10, 7, 14, 7) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var icon = new FontIcon
        {
            Glyph = glyph,
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            VerticalAlignment = VerticalAlignment.Center
        };
        Grid.SetColumn(icon, 0);

        var st = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        st.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 11.5,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1
        });
        st.Children.Add(new TextBlock
        {
            Text = subtitle,
            FontSize = 9.5,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1
        });
        Grid.SetColumn(st, 1);

        row.Children.Add(icon);
        row.Children.Add(st);
        return new Border
        {
            CornerRadius = new CornerRadius(12),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(24, 0, 0, 0) : Color.FromArgb(28, 255, 255, 255)),
            Background = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(14, 0, 0, 0) : Color.FromArgb(16, 255, 255, 255)),
            Child = row
        };
    }

    private static TextBlock MakeEmptyNote(string text, ResolvedThemePalette p) => new()
    {
        Text = text,
        FontSize = 11,
        Foreground = new SolidColorBrush(p.SecondaryTextColor),
        HorizontalAlignment = HorizontalAlignment.Center,
        Margin = new Thickness(0, 16, 0, 0)
    };

    private void PromptCreateInlinePlaylist()
    {
        if (_inlineCreatePlaylistBar.Visibility == Visibility.Visible)
            _inlineCreatePlaylistBar.Close();
        else
            _inlineCreatePlaylistBar.Open();
    }

    private static void ConfigureBtn(ReactiveIconButton btn, string glyph, double size, string tooltip, double boxSize, string? vectorPath = null)
    {
        btn.Width = boxSize;
        btn.Height = boxSize;
        btn.Glyph = glyph;
        if (!string.IsNullOrEmpty(vectorPath))
            btn.VectorPathData = vectorPath;
        btn.IconFontSize = size;
        ToolTipService.SetToolTip(btn, tooltip);
    }

    private void WireEvents()
    {
        _playPauseBtn.Click += (_, _) =>
        {
            if (ListenTogetherManager.Shared.IsGuestControlLocked) { ShowToast("Host enabled Queue-Only mode"); return; }
            _playPauseBtn.AnimatePop();
            NowPlayingManager.Shared.TogglePlayPause();
        };
        _nextBtn.Click += (_, _) =>
        {
            if (ListenTogetherManager.Shared.IsGuestControlLocked) { ShowToast("Host enabled Queue-Only mode"); return; }
            _nextBtn.AnimateBounce(1);
            NowPlayingManager.Shared.NextTrack();
        };
        _prevBtn.Click += (_, _) =>
        {
            if (ListenTogetherManager.Shared.IsGuestControlLocked) { ShowToast("Host enabled Queue-Only mode"); return; }
            _prevBtn.AnimateBounce(-1);
            NowPlayingManager.Shared.PreviousTrack();
        };
        _repeatBtn.Click += (_, _) =>
        {
            _repeatBtn.AnimatePop();
            NowPlayingManager.Shared.ToggleRepeat();
        };
        _likeBtn.Click += (_, _) =>
        {
            _likeBtn.AnimateHeartPop();
            NowPlayingManager.Shared.ToggleLike();
        };

        _waveform.SeekRequested += ratio =>
        {
            if (ListenTogetherManager.Shared.IsGuestControlLocked) { ShowToast("Host enabled Queue-Only mode"); return; }
            if (_lastState.Duration > 0)
                NowPlayingManager.Shared.Seek(ratio * _lastState.Duration);
        };

        _downloadBtn.Clicked += HandleDownloadButtonClick;
        _heroStageToggleChip.Click += (_, _) =>
        {
            _userWantsLyrics = !_showHeroLyrics;
            _userForcedArtInHero = _showHeroLyrics;
            _showHeroLyrics = _userWantsLyrics;
            if (_userWantsLyrics) EnsureLyricsFetchedForTrack(_lastState);
            UpdateVisualStageContent();
        };

        _addToPlaylistBtn.Click += (_, _) =>
        {
            _addToPlaylistBtn.FlashGlow();
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex != 4)
            {
                SetDrawerMode(IslandDrawerMode.None);
            }
            else
            {
                if (_selectedNavIndex == 4) _selectedNavIndex = 0;
                SetDrawerMode(IslandDrawerMode.UpNext);
            }
        };
        _jamTopBtn.Click += (_, _) =>
        {
            _jamTopBtn.AnimatePop();
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 4)
            {
                SetDrawerMode(IslandDrawerMode.None);
            }
            else
            {
                _selectedNavIndex = 4;
                SetDrawerMode(IslandDrawerMode.UpNext);
            }
        };
        _settingsBtn.Click += (_, _) =>
        {
            _settingsBtn.AnimateSpinPop();
            SetDrawerMode(_drawerMode == IslandDrawerMode.Preferences ? IslandDrawerMode.None : IslandDrawerMode.Preferences);
        };
        _searchBtn.Click += (_, _) =>
        {
            _searchBtn.AnimatePop();
            SetDrawerMode(_drawerMode == IslandDrawerMode.Search ? IslandDrawerMode.None : IslandDrawerMode.Search);
        };

        _searchField.TextChanged += q => _searchPanel.TriggerLiveSearch(q);
        _searchField.Submitted += q => _ = HandleSearchSubmitAsync(q);
        _searchField.EscapePressed += () => SetDrawerMode(IslandDrawerMode.None);

        _searchPanel.TrackSelected += track =>
        {
            PlaylistPlaybackController.Shared.ClearActiveContext();
            _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(track.VideoId, track.Title, track.Artist, track.ArtworkUrl);
            SetDrawerMode(IslandDrawerMode.None);
        };

        DownloadManager.Shared.ProgressUpdated += info => DispatcherQueue?.TryEnqueue(() => UpdateDownloadButtonState(info));
        ArtworkThemeManager.Shared.ThemeChanged += p => DispatcherQueue?.TryEnqueue(() => ApplyTheme(p));
        PlaylistManager.Shared.PlaylistsUpdated += () => DispatcherQueue?.TryEnqueue(() =>
        {
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 0) RefreshLibraryHubContent();
        });
        LikedSongsManager.Shared.LikedSongsUpdated += () => DispatcherQueue?.TryEnqueue(() =>
        {
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 1) RefreshLibraryHubContent();
        });
        HistoryManager.Shared.HistoryUpdated += () => DispatcherQueue?.TryEnqueue(() =>
        {
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 2) RefreshLibraryHubContent();
        });
        LocalLibraryManager.Shared.LibraryUpdated += _ => DispatcherQueue?.TryEnqueue(() =>
        {
            UpdateDownloadButtonState(null);
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 2) RefreshLibraryHubContent();
        });

        LyricsManager.Shared.LyricsUpdated += lines => DispatcherQueue?.TryEnqueue(() =>
        {
            if (lines.Count > 0) _heroLyrics.SetLyrics(lines);
            else _heroLyrics.ShowPlaceholder("No lyrics found");
            if (_isHeroExpanded) UpdateVisualStageContent();
        });

        ListenTogetherManager.Shared.StateChanged += state => DispatcherQueue?.TryEnqueue(UpdateJamIndicator);
        ListenTogetherManager.Shared.ToastRequested += msg => DispatcherQueue?.TryEnqueue(() => ShowToast(msg));
        ListenTogetherManager.Shared.ReactionReceived += (emoji, _, fromName) =>
            DispatcherQueue?.TryEnqueue(() => SpawnFloatingReaction(emoji, fromName));

        Mooziac.Services.System.UpdateManager.Shared.StatusChanged += (stage, text, _) =>
            DispatcherQueue?.TryEnqueue(() =>
            {
                if (stage == Mooziac.Services.System.UpdateStage.ReadyToRestart)
                {
                    _toastLabel.Text = "⬆ Update ready — click here to restart & apply";
                    _toastBanner.IsHitTestVisible = true;
                    _toastBanner.Visibility = Visibility.Visible;
                    _toastTimer.Stop();
                }
                else if (stage == Mooziac.Services.System.UpdateStage.Applying)
                {
                    ShowToast(text);
                }
            });
    }

    private async Task HandleSearchSubmitAsync(string query)
    {
        if (string.IsNullOrWhiteSpace(query)) return;
        await _searchPanel.PlayTopResultAsync(query);
    }

    private void UpdateJamIndicator()
    {
        bool inRoom = ListenTogetherManager.Shared.IsInRoom;
        int pending = ListenTogetherManager.Shared.IsHost ? ListenTogetherManager.Shared.PendingRequestCount : 0;
        _jamActiveDot.Visibility = (inRoom || pending > 0) ? Visibility.Visible : Visibility.Collapsed;

        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        if (pending > 0)
        {
            var alertColor = Color.FromArgb(255, 255, 159, 10);
            _jamActiveDot.Background = new SolidColorBrush(alertColor);
            _jamTopBtn.IconForeground = new SolidColorBrush(alertColor);
            ToolTipService.SetToolTip(_jamTopBtn, $"{pending} join request waiting — open Lounge to approve/deny");
        }
        else if (inRoom)
        {
            var green = Color.FromArgb(255, 50, 215, 75);
            _jamActiveDot.Background = new SolidColorBrush(green);
            _jamTopBtn.IconForeground = new SolidColorBrush(green);
            ToolTipService.SetToolTip(_jamTopBtn, "Listen Together (Lounge Active)");
        }
        else
        {
            _jamTopBtn.IconForeground = new SolidColorBrush(p.ButtonTintColor);
            ToolTipService.SetToolTip(_jamTopBtn, "Listen Together (Lounge)");
        }
    }

    public void ShowToast(string message)
    {
        if (string.IsNullOrWhiteSpace(message)) return;
        _toastLabel.Text = message;
        _toastBanner.IsHitTestVisible = false;
        _toastBanner.Visibility = Visibility.Visible;
        _toastTimer.Stop();
        _toastTimer.Start();
    }

    private void SpawnFloatingReaction(string emoji, string fromName)
    {
        var pill = new Border
        {
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(8, 3, 8, 3),
            Background = new SolidColorBrush(Color.FromArgb(200, 20, 20, 32)),
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, Random.Shared.Next(18, 90), 28),
            IsHitTestVisible = false,
            Child = new TextBlock
            {
                Text = $"{emoji} {fromName}",
                FontSize = 11,
                Foreground = new SolidColorBrush(Colors.White)
            }
        };
        _reactionsLayer.Children.Add(pill);
        var trans = new TranslateTransform();
        pill.RenderTransform = trans;

        var animTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        int ticks = 0;
        animTimer.Tick += (_, _) =>
        {
            ticks++;
            trans.Y -= 1.4;
            pill.Opacity = Math.Max(0, 1.0 - (ticks / 70.0));
            if (ticks >= 70)
            {
                animTimer.Stop();
                _reactionsLayer.Children.Remove(pill);
            }
        };
        animTimer.Start();
    }

    public void UpdateState(PlaybackState state)
    {
        string prevArtworkUrl = _lastState.ArtworkUrl;
        bool trackChanged = state.TrackId != _lastState.TrackId ||
                            state.VideoId != _lastState.VideoId ||
                            state.Title != _lastState.Title;
        bool artworkChanged = !string.Equals(state.ArtworkUrl, prevArtworkUrl, StringComparison.Ordinal) ||
                              (_lastArtWasPlaceholder && (!string.IsNullOrEmpty(state.ArtworkUrl) || !string.IsNullOrEmpty(ResolveCurrentVideoId(state))));
        bool hasVideoChanged = state.HasVideo != _lastState.HasVideo || state.EngineMode != _lastState.EngineMode;
        _lastState = state;

        string title = string.IsNullOrEmpty(state.Title) ? "Not Playing" : state.Title;
        string artist = string.IsNullOrEmpty(state.Artist) ? (state.EngineMode == PlaybackEngineMode.Offline ? "Local Library" : "YouTube Music") : state.Artist;

        _titleLabel.Text = title;
        _artistLabel.Text = artist;
        _heroTitleLabel.Text = title;
        _heroArtistLabel.Text = artist;

        _hqBadge.Visibility = !string.IsNullOrEmpty(state.AudioItag) ? Visibility.Visible : Visibility.Collapsed;
        _hqLabel.Text = state.AudioItag == "251" ? "OPUS" : "HQ";

        _playPauseBtn.Glyph = state.IsPlaying ? "\uE769" : "\uE768";
        _playPauseBtn.VectorPathData = state.IsPlaying ? AppIcons.Pause : AppIcons.Play;
        _likeBtn.Glyph = state.IsLiked ? "\uEB52" : "\uEB51";
        _likeBtn.VectorPathData = state.IsLiked ? AppIcons.HeartFilled : AppIcons.HeartOutline;
        _repeatBtn.Glyph = state.RepeatMode == RepeatMode.One ? "\uE8ED" : "\uE8EE";
        _repeatBtn.VectorPathData = state.RepeatMode == RepeatMode.One ? AppIcons.RepeatOne : AppIcons.Repeat;

        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        _likeBtn.IconForeground = new SolidColorBrush(state.IsLiked ? Color.FromArgb(255, 255, 59, 89) : palette.ButtonTintColor);
        _repeatBtn.IconForeground = new SolidColorBrush(state.RepeatMode != RepeatMode.Off ? palette.AccentColor : palette.ButtonTintColor);

        double pos = state.GetAccurateTime();
        double dur = Math.Max(0.0, state.Duration);
        _waveform.Duration = dur;
        _waveform.IsPlaying = state.IsPlaying;
        _waveform.Progress = dur > 0 ? pos / dur : 0.0;
        _timeLabel.Text = $"{StringHelpers.FormatTime(pos)} / {StringHelpers.FormatTime(dur)}";

        if (trackChanged)
        {
            _userForcedArtInHero = false;
            _userWantsLyrics = false;
            LoadTrackArtwork(state);
            UpdateDownloadButtonState(null);
            TrackTitleOrArtistChanged?.Invoke();
            EnsureLyricsFetchedForTrack(state);
            if (_drawerMode == IslandDrawerMode.UpNext && _selectedNavIndex == 3)
                _ = _upNextPanel.ReloadAsync();
            if (_isTrimmerOpen)
                _ = _heroTrimmerOverlay.LoadForStateAsync(state);
        }
        else if (artworkChanged)
        {
            LoadTrackArtwork(state);
        }

        if (_isHeroExpanded && (trackChanged || hasVideoChanged))
        {
            UpdateVisualStageContent();
        }
    }

    private void EnsureLyricsFetchedForTrack(PlaybackState state)
    {
        if (string.IsNullOrEmpty(state.Title) || state.Title == "Not Playing")
        {
            if (!string.IsNullOrEmpty(_lastLyricsKey))
            {
                _lastLyricsKey = string.Empty;
                _heroLyrics.ShowPlaceholder("Play a song for lyrics");
            }
            return;
        }

        string cleanT = StringHelpers.CleanSongInfo(state.Title).ToLowerInvariant();
        string cleanA = StringHelpers.CleanSongInfo(state.Artist).ToLowerInvariant();
        string key = string.IsNullOrEmpty(state.TrackId) ? $"{cleanT}|{cleanA}" : $"VID:{state.TrackId}|{cleanT}";
        if (key == _lastLyricsKey) return;
        _lastLyricsKey = key;

        _heroLyrics.ShowPlaceholder("Searching lyrics...");
        string? localPath = state.EngineMode == PlaybackEngineMode.Offline && Uri.TryCreate(state.PageUrl, UriKind.Absolute, out var u)
            ? u.LocalPath : null;
        LyricsManager.Shared.FetchLyrics(state.Artist, state.Title, state.Duration, state.TrackId, state.VideoId, localPath);
    }

    public void CollapseAll()
    {
        ToggleHeroTrimmer(false);
        SetVisualVideoActive(false);
        ApplyHeroLayoutState(false);
        _drawerMode = IslandDrawerMode.None;
        _drawerHost.Visibility = Visibility.Collapsed;
        _searchBtn.Glyph = "\uE721";
        _searchBtn.VectorPathData = AppIcons.Search;
        EmitDesiredSize();
    }

    private void ToggleHeroExpanded(bool expanded)
    {
        if (expanded)
        {
            _drawerMode = IslandDrawerMode.None;
            _drawerHost.Visibility = Visibility.Collapsed;
            _searchBtn.Glyph = "\uE721";
            _searchBtn.VectorPathData = AppIcons.Search;
            _userForcedArtInHero = false;
            _userWantsLyrics = false;
            EnsureLyricsFetchedForTrack(_lastState);
        }
        else
        {
            ToggleHeroTrimmer(false);
            SetVisualVideoActive(false);
            _heroIdleTimer.Stop();
            SetHeroControlsHidden(false);
        }

        ApplyHeroLayoutState(expanded);
        UpdateVisualStageContent();
        if (expanded) ResetHeroIdleTimer();
        EmitDesiredSize();
    }

    private void ApplyHeroLayoutState(bool expanded)
    {
        _isHeroExpanded = expanded;
        _heroStage.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        _heroHeaderRow.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        _compactHeaderRow.Visibility = expanded ? Visibility.Collapsed : Visibility.Visible;

        if (!expanded)
        {
            _idleWakeTimer.Stop();
            _heroControlsHidden = false;
            _heroHeaderRow.Visibility = Visibility.Collapsed;
            _progressRow.Visibility = Visibility.Visible;
            _controlsStack.Visibility = Visibility.Visible;
            _heroLyrics.Visibility = Visibility.Collapsed;
            _heroAmbientImg.Opacity = 1.0;
            _addToPlaylistBtn.Visibility = Visibility.Visible;
            _searchBtn.Visibility = Visibility.Visible;
            _controlsStack.Spacing = 8;

            _mainStack.Children.Remove(_progressRow);
            _mainStack.Children.Remove(_controlsStack);
            int insertIdx = _mainStack.Children.IndexOf(_drawerHost);
            _mainStack.Children.Insert(insertIdx, _controlsStack);
            _mainStack.Children.Insert(insertIdx + 1, _progressRow);
            _controlsStack.Margin = new Thickness(14, 6, 14, 0);
            _progressRow.Margin = new Thickness(14, 6, 14, 10);
        }
        else
        {
            _heroControlsHidden = false;
            _heroHeaderRow.Margin = new Thickness(16, 5, 16, 0);
            _heroHeaderRow.Visibility = Visibility.Visible;
            _progressRow.Visibility = Visibility.Visible;
            _controlsStack.Visibility = Visibility.Visible;
            _addToPlaylistBtn.Visibility = Visibility.Collapsed;
            _searchBtn.Visibility = Visibility.Collapsed;
            _controlsStack.Spacing = 15;

            _mainStack.Children.Remove(_progressRow);
            _mainStack.Children.Remove(_controlsStack);
            int insertIdx = _mainStack.Children.IndexOf(_drawerHost);
            _mainStack.Children.Insert(insertIdx, _progressRow);
            _mainStack.Children.Insert(insertIdx + 1, _controlsStack);
            _progressRow.Margin = new Thickness(14, 4, 14, 0);
            _controlsStack.Margin = new Thickness(14, 4, 14, 8);
        }
    }

    private static void SetHeroChipLabel(Button btn, string label)
    {
        if (btn.Content is Border b && b.Child is TextBlock tb)
            tb.Text = label;
        else
            ConfigureHeroChip(btn, label);
    }

    private void UpdateVisualStageContent()
    {
        if (!_isHeroExpanded)
        {
            SetVisualVideoActive(false);
            return;
        }

        string vid = ResolveCurrentVideoId(_lastState);
        bool hasVideoId = !string.IsNullOrWhiteSpace(vid) && StringHelpers.IsValidYouTubeVideoId(vid);
        // Note: PlayOnlineVideoIdAsync sets EngineMode=Offline for Stream Bridge songs so NAudio/libmpv drives controls.
        // Only treat it as local-file-only when Bridge isn't active AND there is no valid YouTube videoId.
        bool isLocalFileOnly = _lastState.EngineMode == PlaybackEngineMode.Offline
            && !Mooziac.Services.Bridge.BridgePlayerEngine.Shared.IsActive
            && !hasVideoId;
        bool shouldShowVideo = !isLocalFileOnly && hasVideoId && !_userWantsLyrics && !_isTrimmerOpen;
        SetVisualVideoActive(shouldShowVideo);

        if (shouldShowVideo)
        {
            _showHeroLyrics = false;
            _heroLyrics.Visibility = Visibility.Collapsed;
            _heroAmbientImg.Opacity = _heroVideoReady ? 0.0 : 1.0;
            _heroFullscreenBtn.Visibility = Visibility.Visible;
            SetHeroChipLabel(_heroStageToggleChip, "Lyrics");
            return;
        }

        _heroFullscreenBtn.Visibility = hasVideoId && !isLocalFileOnly ? Visibility.Visible : Visibility.Collapsed;
        // Automatically start/display 3D lyrics whenever lyrics exist unless user explicitly picked Art!
        bool autoShowLyrics = _userWantsLyrics || (_heroLyrics.HasLyrics && !_userForcedArtInHero);
        _showHeroLyrics = autoShowLyrics;
        _heroLyrics.Visibility = _showHeroLyrics ? Visibility.Visible : Visibility.Collapsed;
        _heroAmbientImg.Opacity = _showHeroLyrics ? 0.25 : 1.0;
        SetHeroChipLabel(_heroStageToggleChip, _showHeroLyrics ? (hasVideoId && !isLocalFileOnly ? "Video" : "Art") : (hasVideoId && !isLocalFileOnly ? "Video" : "Lyrics"));
    }

    private void SetVisualVideoActive(bool active)
    {
        if (active)
        {
            string vid = ResolveCurrentVideoId(_lastState);
            if (!string.IsNullOrWhiteSpace(vid))
            {
                _isVisualVideoActive = true;
                _heroWebHost.Visibility = Visibility.Visible;
                if (vid != _heroLoadedVideoId)
                    _ = StartInlineHeroVideoAsync(vid);
                return;
            }
            active = false;
        }

        if (!_isVisualVideoActive && _heroMediaPlayer is null) return;
        _isVisualVideoActive = false;
        StopInlineHeroVideo();
        _heroWebHost.Visibility = Visibility.Collapsed;
        // Keep event unused with true so legacy YTMWebView is never reparented for songs/videos.
        VisualStageActiveChanged?.Invoke(false, null);
    }

    private async Task StartInlineHeroVideoAsync(string videoId)
    {
        _heroLoadedVideoId = videoId;
        _heroVideoReady = false;
        int cap = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        int targetCap = Math.Min(cap, 1080);
        string cacheKey = $"{videoId}|{targetCap}";
        (Uri Url, string QualityLabel)? resolved = null;
        if (_heroVideoUrlCache.TryGetValue(cacheKey, out var cached) && DateTimeOffset.UtcNow < cached.Expires)
        {
            resolved = (cached.Url, cached.QualityLabel);
        }
        else
        {
            // Exact macOS parity: automatically upgrade - Topic / ATV songs to their real official 16:9 music video!
            var trackVideo = await InnerTubeStreamProvider.Shared.ResolveVideoStreamForTrackAsync(
                videoId, _lastState.Title, _lastState.Artist, _lastState.Duration, targetCap);
            if (trackVideo is not null)
            {
                var strm = trackVideo.Stream;
                resolved = (strm.Url, strm.QualityLabel);
                var ttl = (targetCap >= 720 && strm.Height > 0 && strm.Height < 720)
                    ? TimeSpan.FromSeconds(90)
                    : TimeSpan.FromMinutes(30);
                _heroVideoUrlCache[cacheKey] = (strm.Url, strm.QualityLabel, DateTimeOffset.UtcNow + ttl);
            }
        }
        if (resolved is null)
        {
            BridgeIssueLogger.Shared.Warn("HERO_INLINE", $"No MP4 video stream resolved for vid={videoId}");
            DispatcherQueue?.TryEnqueue(() =>
            {
                if (_heroLoadedVideoId == videoId)
                {
                    _heroVideoReady = false;
                    _heroAmbientImg.Opacity = _showHeroLyrics ? 0.25 : 1.0;
                }
            });
            return;
        }
        if (!_isVisualVideoActive || _heroLoadedVideoId != videoId)
            return;
        BridgeIssueLogger.Shared.Info("HERO_INLINE", $"Playing inline {resolved.Value.QualityLabel} for vid={videoId}");

        DispatcherQueue?.TryEnqueue(() =>
        {
            if (!_isVisualVideoActive || _heroLoadedVideoId != videoId) return;
            try
            {
                if (_heroMediaPlayer is null)
                {
                    _heroMediaPlayer = new MediaPlayer { IsMuted = true, AutoPlay = true };
                    _heroMediaPlayer.MediaOpened += (mp, _) => DispatcherQueue?.TryEnqueue(() =>
                    {
                        if (!_isVisualVideoActive || !ReferenceEquals(mp, _heroMediaPlayer)) return;
                        double pos = _lastState.GetAccurateTime();
                        try
                        {
                            if (pos > 0.5) mp.PlaybackSession.Position = TimeSpan.FromSeconds(pos);
                            if (_lastState.IsPlaying) mp.Play();
                        }
                        catch { }
                        _heroVideoReady = true;
                        _heroAmbientImg.Opacity = 0.0;
                        BridgeIssueLogger.Shared.Info("HERO_INLINE", $"MediaOpened vid={_heroLoadedVideoId}");
                    });
                    _heroMediaPlayer.MediaFailed += (mp, args) =>
                    {
                        BridgeIssueLogger.Shared.Error("HERO_INLINE", $"MediaFailed vid={_heroLoadedVideoId}: {args.Error} ({args.ErrorMessage})");
                        DispatcherQueue?.TryEnqueue(() =>
                        {
                            if (!ReferenceEquals(mp, _heroMediaPlayer)) return;
                            _heroVideoReady = false;
                            _heroAmbientImg.Opacity = _showHeroLyrics ? 0.25 : 1.0;
                        });
                    };
                    _heroVideoEl = new MediaPlayerElement
                    {
                        AreTransportControlsEnabled = false,
                        Stretch = Stretch.UniformToFill,
                        HorizontalAlignment = HorizontalAlignment.Stretch,
                        VerticalAlignment = VerticalAlignment.Stretch
                    };
                    _heroWebHost.Children.Clear();
                    _heroWebHost.Children.Add(_heroVideoEl);
                    _heroVideoEl.SetMediaPlayer(_heroMediaPlayer);
                    _heroVideoSyncTimer.Start();
                }
                _heroVideoReady = false;
                _heroAmbientImg.Opacity = 1.0;
                _heroMediaPlayer.Source = MediaSource.CreateFromUri(resolved.Value.Url);
                if (_lastState.IsPlaying) _heroMediaPlayer.Play();
            }
            catch (Exception ex)
            {
                BridgeIssueLogger.Shared.Error("HERO_INLINE", ex.Message);
                StopInlineHeroVideo();
            }
        });
    }

    private void StopInlineHeroVideo()
    {
        _heroVideoSyncTimer.Stop();
        _heroLoadedVideoId = string.Empty;
        _heroVideoReady = false;
        try { _heroVideoEl?.SetMediaPlayer(null); } catch { }
        try { _heroMediaPlayer?.Pause(); } catch { }
        try { _heroMediaPlayer?.Dispose(); } catch { }
        _heroMediaPlayer = null;
        _heroVideoEl = null;
        try { _heroWebHost.Children.Clear(); } catch { }
    }

    private void OnHeroVideoSyncTick(object? sender, object e)
    {
        if (!_isVisualVideoActive || _heroMediaPlayer is null) return;
        try
        {
            if (_lastState.IsPlaying && _heroMediaPlayer.PlaybackSession.PlaybackState != MediaPlaybackState.Playing)
                _heroMediaPlayer.Play();
            else if (!_lastState.IsPlaying && _heroMediaPlayer.PlaybackSession.PlaybackState == MediaPlaybackState.Playing)
                _heroMediaPlayer.Pause();

            double cur = _lastState.GetAccurateTime();
            double drift = Math.Abs(_heroMediaPlayer.PlaybackSession.Position.TotalSeconds - cur);
            if (drift > 0.85 && cur >= 0)
                _heroMediaPlayer.PlaybackSession.Position = TimeSpan.FromSeconds(cur);
        }
        catch { }
    }

    private void ToggleHeroTrimmer(bool open)
    {
        _isTrimmerOpen = open;
        _heroTrimmerOverlay.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        _heroTopActionsRow.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        if (open)
        {
            _heroIdleTimer.Stop();
            SetHeroControlsHidden(false);
            UpdateVisualStageContent();
            _ = _heroTrimmerOverlay.LoadForStateAsync(_lastState);
        }
        else
        {
            _heroTrimmerOverlay.Stop();
            UpdateVisualStageContent();
            if (_isHeroExpanded) ResetHeroIdleTimer();
        }
    }

    private void ResetHeroIdleTimer()
    {
        SetHeroControlsHidden(false);
        if (_isHeroExpanded && !_isTrimmerOpen)
        {
            _heroIdleTimer.Stop();
            _heroIdleTimer.Start();
        }
    }

    private void SetHeroControlsHidden(bool hidden)
    {
        if (!_isHeroExpanded) hidden = false;
        if (_heroControlsHidden == hidden) return;
        _heroControlsHidden = hidden;

        _heroHeaderRow.Visibility = hidden ? Visibility.Collapsed : Visibility.Visible;
        _progressRow.Visibility = hidden ? Visibility.Collapsed : Visibility.Visible;
        _controlsStack.Visibility = hidden ? Visibility.Collapsed : Visibility.Visible;
        if (!hidden)
        {
            AnimateReveal(_heroHeaderRow, 0f, -6f, 200);
            AnimateReveal(_progressRow, 0f, -4f, 200);
            AnimateReveal(_controlsStack, 0f, -4f, 200);
        }

        if (hidden)
        {
            GetCursorPos(out _lastIdleCursorPx);
            _idleWakeTimer.Start();
        }
        else
        {
            _idleWakeTimer.Stop();
        }

        EmitDesiredSize();
    }

    private void OnIdleWakeTimerTick(object? sender, object e)
    {
        if (!_isHeroExpanded || !_heroControlsHidden)
        {
            _idleWakeTimer.Stop();
            return;
        }
        if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;
        if (!GetCursorPos(out var pt) || !GetWindowRect(hwnd, out var rect)) return;

        bool inside = pt.X >= rect.Left && pt.X <= rect.Right && pt.Y >= rect.Top && pt.Y <= rect.Bottom;
        bool moved = Math.Abs(pt.X - _lastIdleCursorPx.X) >= 3 || Math.Abs(pt.Y - _lastIdleCursorPx.Y) >= 3;
        if (inside && moved)
            ResetHeroIdleTimer();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    private void SetDrawerMode(IslandDrawerMode mode)
    {
        if (_isHeroExpanded && mode != IslandDrawerMode.None)
        {
            ToggleHeroTrimmer(false);
            SetVisualVideoActive(false);
            ApplyHeroLayoutState(false);
        }

        _drawerMode = mode;
        _drawerHost.Height = mode == IslandDrawerMode.Preferences ? double.NaN : DrawerExtraHeight;
        _drawerHost.Visibility = mode == IslandDrawerMode.None ? Visibility.Collapsed : Visibility.Visible;
        _searchField.Visibility = mode == IslandDrawerMode.Search ? Visibility.Visible : Visibility.Collapsed;
        _searchPanel.Visibility = mode == IslandDrawerMode.Search ? Visibility.Visible : Visibility.Collapsed;
        _settingsPanel.Visibility = mode == IslandDrawerMode.Preferences ? Visibility.Visible : Visibility.Collapsed;
        _libraryHubHost.Visibility = mode == IslandDrawerMode.UpNext ? Visibility.Visible : Visibility.Collapsed;
        if (mode != IslandDrawerMode.UpNext)
            _upNextPanel.SetUpNextPollingEnabled(false);

        _searchBtn.Glyph = mode == IslandDrawerMode.Search ? "\uE711" : "\uE721";
        _searchBtn.VectorPathData = mode == IslandDrawerMode.Search ? AppIcons.Close : AppIcons.Search;
        ApplyNavCardStyles(ArtworkThemeManager.Shared.GetCurrentPalette());

        if (mode != IslandDrawerMode.None)
            AnimateReveal(_drawerHost, 0f, -8f, 210);

        if (mode == IslandDrawerMode.Search)
        {
            AnimateReveal(_searchField, -12f, 0f, 240);
            _searchField.FocusInput();
        }
        else if (mode == IslandDrawerMode.Preferences)
        {
            _settingsPanel.RefreshToggleStates();
            AnimateReveal(_settingsPanel, 0f, -6f, 200);
        }
        else if (mode == IslandDrawerMode.UpNext)
        {
            RefreshLibraryHubContent();
            AnimateReveal(_libraryHubHost, 0f, -6f, 200);
        }

        EmitDesiredSize();
    }

    private void EmitDesiredSize()
    {
        double h = _isHeroExpanded
            ? (HeroVisualHeight + (_heroControlsHidden ? 0.0 : HeroControlsExtraHeight))
            : CompactHeight;
        if (_drawerMode == IslandDrawerMode.Preferences)
        {
            _drawerHost.Measure(new global::Windows.Foundation.Size(360, double.PositiveInfinity));
            double measured = Math.Ceiling(_drawerHost.DesiredSize.Height); // includes its margin
            h += measured > 100 ? measured : PreferencesExtraHeight;
        }
        else if (_drawerMode != IslandDrawerMode.None)
            h += DrawerExtraHeight;
        DesiredSizeChanged?.Invoke(360, h);
    }

    private static void AnimateReveal(UIElement element, float offsetX, float offsetY, int durationMs)
    {
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f));

        var op = c.CreateScalarKeyFrameAnimation();
        op.Duration = TimeSpan.FromMilliseconds(durationMs);
        op.InsertKeyFrame(0.0f, 0.0f);
        op.InsertKeyFrame(1.0f, 1.0f, ease);
        visual.StartAnimation("Opacity", op);

        if (offsetX != 0f || offsetY != 0f)
        {
            ElementCompositionPreview.SetIsTranslationEnabled(element, true);
            var pos = c.CreateVector3KeyFrameAnimation();
            pos.Duration = TimeSpan.FromMilliseconds(durationMs);
            pos.InsertKeyFrame(0.0f, new Vector3(offsetX, offsetY, 0f));
            pos.InsertKeyFrame(1.0f, Vector3.Zero, ease);
            visual.StartAnimation("Translation", pos);
        }
    }

    private async void LoadTrackArtwork(PlaybackState state)
    {
        string vid = ResolveCurrentVideoId(state);
        string? localPath = state.EngineMode == PlaybackEngineMode.Offline && Uri.TryCreate(state.PageUrl, UriKind.Absolute, out var u) && u.IsFile
            ? u.LocalPath : null;
        string artKey = !string.IsNullOrEmpty(state.ArtworkUrl)
            ? state.ArtworkUrl
            : (!string.IsNullOrEmpty(localPath) ? localPath : vid);
        if (artKey == _lastArtKey && !_lastArtWasPlaceholder) return;
        _lastArtKey = artKey;

        _artCts?.Cancel();
        var cts = new CancellationTokenSource();
        _artCts = cts;

        try
        {
            var res = await AppArtworkHelper.Shared.LoadArtworkAsync(
                state.ArtworkUrl, localPath, cts.Token, fallbackVideoId: vid);
            if (cts.Token.IsCancellationRequested) return;

            _lastArtWasPlaceholder = res.IsDefaultPlaceholder;
            _compactArtImg.Source = res.ImageSource;
            _heroAmbientImg.Source = res.ImageSource;
            AnimateReveal(_compactArtImg, 0f, 0f, 320);
            if (_isHeroExpanded && _heroAmbientImg.Opacity > 0.05)
                AnimateReveal(_heroAmbientImg, 0f, 0f, 320);
            if (!res.IsDefaultPlaceholder)
            {
                ArtworkThemeManager.Shared.UpdateAmbientColors(res.AmbientColors);
                var dom = res.AmbientColors.DominantAccent;
                _heroLyrics.SetAccentColor(Color.FromArgb(255, dom.R, dom.G, dom.B));
            }
        }
        catch { }
    }

    private static string ResolveCurrentVideoId(PlaybackState state)
    {
        if (!string.IsNullOrEmpty(state.VideoId)) return state.VideoId;
        return YouTubeUrlExtractor.ExtractVideoId(state.PageUrl) ?? string.Empty;
    }

    private void HandleDownloadButtonClick()
    {
        if (_lastState.EngineMode == PlaybackEngineMode.Offline) return;

        string vid = ResolveCurrentVideoId(_lastState);
        string taskKey = !string.IsNullOrEmpty(vid) ? vid : (!string.IsNullOrEmpty(_lastState.TrackId) ? _lastState.TrackId : _lastState.Title);
        string queryTarget = !string.IsNullOrEmpty(vid) ? vid : $"{_lastState.Artist} {_lastState.Title}".Trim();
        if (string.IsNullOrWhiteSpace(queryTarget) || _lastState.Title == "Not Playing")
        {
            ShowToast("Play a song first to download");
            return;
        }

        if (DownloadManager.Shared.StatusFor(taskKey, vid) is { } existing)
        {
            DownloadManager.Shared.CancelTask(existing.Id);
            UpdateDownloadButtonState(null);
            ShowToast("Download cancelled");
            return;
        }

        ShowToast($"Downloading {_lastState.Title}...");
        DownloadManager.Shared.QueueTrack(
            taskKey,
            queryTarget,
            _lastState.Title,
            _lastState.Artist,
            _lastState.ArtworkUrl,
            (ok, msg) => DispatcherQueue?.TryEnqueue(() => ShowToast(ok ? $"✓ Downloaded {_lastState.Title}" : msg)));
    }

    private void UpdateDownloadButtonState(DownloadProgressInfo? evt)
    {
        if (_lastState.EngineMode == PlaybackEngineMode.Offline)
        {
            _downloadBtn.DownloadState = CircularDownloadVisualState.Completed;
            return;
        }

        string vid = ResolveCurrentVideoId(_lastState);
        string taskKey = !string.IsNullOrEmpty(vid) ? vid : _lastState.TrackId;
        bool inLib = !string.IsNullOrEmpty(vid) && LocalLibraryManager.Shared.AllTracks.Any(t => t.YtVideoId == vid);
        if (inLib)
        {
            _downloadBtn.DownloadState = CircularDownloadVisualState.Completed;
            return;
        }

        var status = evt is not null && ((evt.Id == taskKey) || (!string.IsNullOrEmpty(vid) && evt.VideoId == vid))
            ? evt
            : DownloadManager.Shared.StatusFor(taskKey, vid);

        if (status is null)
        {
            bool canDownload = !string.IsNullOrEmpty(vid) || (!string.IsNullOrEmpty(_lastState.Title) && _lastState.Title != "Not Playing");
            _downloadBtn.DownloadState = canDownload
                ? CircularDownloadVisualState.IdleDownload
                : CircularDownloadVisualState.Unavailable;
            return;
        }

        _downloadBtn.DownloadState = status.State switch
        {
            DownloadStateKind.Queued => CircularDownloadVisualState.Queued,
            DownloadStateKind.Downloading => CircularDownloadVisualState.Downloading,
            DownloadStateKind.Completed => CircularDownloadVisualState.Completed,
            _ => CircularDownloadVisualState.IdleDownload
        };
        _downloadBtn.Progress = status.Progress;
    }

    private void ShowAddToPlaylistMenu()
    {
        var flyout = new MenuFlyout();
        var playlists = PlaylistManager.Shared.FetchPlaylists();
        foreach (var pl in playlists)
        {
            var item = new MenuFlyoutItem { Text = pl.Name };
            item.Click += (_, _) =>
            {
                string vid = ResolveCurrentVideoId(_lastState);
                if (!string.IsNullOrEmpty(vid) || !string.IsNullOrEmpty(_lastState.Title))
                {
                    bool isOff = _lastState.EngineMode == PlaybackEngineMode.Offline;
                    string refType = isOff ? "local" : "yt";
                    string refId = isOff && Uri.TryCreate(_lastState.PageUrl, UriKind.Absolute, out var u) ? u.LocalPath : vid;
                    PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                        Guid.NewGuid().ToString(), pl.Id, 0, refType, refId,
                        vid, null, _lastState.Title, _lastState.Artist,
                        _lastState.ArtworkUrl, StringHelpers.FormatTime(_lastState.Duration),
                        _lastState.IsLiked, DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                    ShowToast($"Added to {pl.Name}");
                }
            };
            flyout.Items.Add(item);
        }

        if (playlists.Count == 0)
            flyout.Items.Add(new MenuFlyoutItem { Text = "Create a playlist in Playlists tab", IsEnabled = false });

        flyout.ShowAt(_addToPlaylistBtn);
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        if (e.DataView.Contains(StandardDataFormats.StorageItems))
            e.AcceptedOperation = DataPackageOperation.Copy;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        var paths = await AudioDropValidator.ExtractAudioPathsAsync(e.DataView);
        if (paths.Count > 0)
            NowPlayingManager.Shared.PlayEphemeralDroppedFile(paths[0]);
    }

    private void ApplyNavCardStyles(ResolvedThemePalette p)
    {
        for (int i = 0; i < _navCardBorders.Count; i++)
        {
            bool selected = i == _selectedNavIndex;
            _navCardBorders[i].Background = new SolidColorBrush(selected
                ? Color.FromArgb(44, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)
                : (p.IsLightSurface ? Color.FromArgb(16, 0, 0, 0) : Color.FromArgb(16, 255, 255, 255)));
            _navCardBorders[i].BorderThickness = new Thickness(selected ? 1 : 0);
            _navCardBorders[i].BorderBrush = new SolidColorBrush(selected
                ? Color.FromArgb(120, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)
                : Colors.Transparent);
            _navCardIcons[i].Fill = new SolidColorBrush(selected ? p.AccentColor : p.PrimaryTextColor);
            _navCardLabels[i].Foreground = new SolidColorBrush(p.PrimaryTextColor);
        }
    }

    private void ApplyTheme(ResolvedThemePalette p)
    {
        const double corner = 22.0;

        _pill.CornerRadius = new CornerRadius(corner);
        _liquidBackdrop.CornerRadius = new CornerRadius(corner);
        _liquidSheen.CornerRadius = new CornerRadius(corner);
        _heroStage.CornerRadius = new CornerRadius(corner, corner, 10, 10);
        _heroTrimmerOverlay.CornerRadius = new CornerRadius(corner, corner, 10, 10);
        UiClipHelper.ApplyRoundedClip(_pill, (float)corner, (float)corner);
        UiClipHelper.ApplyRoundedClip(_liquidSheen, (float)corner, (float)corner);
        UiClipHelper.ApplyRoundedClip(_heroStage, (float)corner, 10f);
        UiClipHelper.ApplyRoundedClip(_heroTrimmerOverlay, (float)corner, 10f);

        _pill.RequestedTheme = p.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark;
        _pill.Background = new SolidColorBrush(p.BackgroundColor);
        if (p.Design == PlayerDesign.DarkMode)
        {
            _pill.BorderThickness = new Thickness(1);
            _pill.BorderBrush = new SolidColorBrush(p.BorderColor);
        }
        else
        {
            _pill.BorderThickness = new Thickness(0);
        }

        if (p.Design == PlayerDesign.LiquidFluid && ArtworkThemeManager.IsLiquidAcrylicSupported)
        {
            try
            {
                _liquidBackdrop.SystemBackdrop ??= new ActiveAcrylicBackdrop();
                _liquidBackdrop.Visibility = Visibility.Visible;
            }
            catch
            {
                _liquidBackdrop.Visibility = Visibility.Collapsed;
            }
        }
        else
        {
            // Only hide it. Destroying and recreating the native backdrop on every theme switch can crash.
            _liquidBackdrop.Visibility = Visibility.Collapsed;
        }

        if (p.Design == PlayerDesign.LiquidFluid)
        {
            var sheen = new LinearGradientBrush
            {
                StartPoint = new Point(0, 0),
                EndPoint = new Point(0, 1)
            };
            sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)34, 255, 255, 255), Offset = 0.0 });
            sheen.GradientStops.Add(new GradientStop { Color = Colors.Transparent, Offset = 0.28 });
            sheen.GradientStops.Add(new GradientStop { Color = Color.FromArgb((byte)14, 255, 255, 255), Offset = 1.0 });
            _liquidSheen.Background = sheen;
            _liquidSheen.BorderThickness = new Thickness(1);
            _liquidSheen.BorderBrush = new SolidColorBrush(p.BorderColor);
            _liquidSheen.Visibility = Visibility.Visible;
        }
        else
        {
            _liquidSheen.BorderThickness = new Thickness(0);
            _liquidSheen.Visibility = Visibility.Collapsed;
        }

        var primary = new SolidColorBrush(p.PrimaryTextColor);
        var secondary = new SolidColorBrush(p.SecondaryTextColor);
        _titleLabel.Foreground = primary;
        _artistLabel.Foreground = secondary;
        _heroTitleLabel.Foreground = primary;
        _heroArtistLabel.Foreground = secondary;
        _timeLabel.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        _hqBadge.Background = new SolidColorBrush(Color.FromArgb(45, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B));
        _hqLabel.Foreground = new SolidColorBrush(p.AccentColor);

        var tint = new SolidColorBrush(p.ButtonTintColor);
        _hubWindowBtn.IconForeground = tint;
        if (_hubLogoImage is not null)
        {
            double lum = 0.299 * p.ButtonTintColor.R + 0.587 * p.ButtonTintColor.G + 0.114 * p.ButtonTintColor.B;
            bool wantLight = lum >= 128;
            if (_hubLogoIsLight != wantLight)
            {
                string? asset = AppArtworkHelper.EnsureAssetFile(wantLight ? "MenuBarIcon.png" : "MenuBarIcon_dark.png");
                if (!string.IsNullOrEmpty(asset))
                {
                    _hubLogoImage.Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(asset));
                    _hubLogoIsLight = wantLight;
                }
            }
        }
        _settingsBtn.IconForeground = tint;
        _addToPlaylistBtn.IconForeground = tint;
        _prevBtn.IconForeground = tint;
        _playPauseBtn.IconForeground = primary;
        _nextBtn.IconForeground = tint;
        _searchBtn.IconForeground = tint;
        _likeBtn.IconForeground = new SolidColorBrush(_lastState.IsLiked ? Color.FromArgb(255, 255, 59, 89) : p.ButtonTintColor);
        _repeatBtn.IconForeground = new SolidColorBrush(_lastState.RepeatMode != RepeatMode.Off ? p.AccentColor : p.ButtonTintColor);
        UpdateJamIndicator();

        _downloadBtn.UpdateVisuals();
        _waveform.CustomAccentColor = p.AccentColor;
        _waveform.CustomUnplayedColor = p.UnplayedBarColor;
        _waveform.InvalidateVisuals();
        ApplyNavCardStyles(p);
    }
}
