using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Bridge;
using Mooziac.Services.Connect;
using Mooziac.Services.Downloads;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Views.Components;
using Mooziac.Views.YouTube;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Standalone wide OLED Black (#000000) / Liquid Glass Mooziac Hub window mirroring
/// macOS LiquidGlassDockWindowController.swift:
/// Explore (InnerTube), Playlists (local + Spotify import), Downloads (offline + cache),
/// 10-Band Equalizer, and ALL advanced Settings (Bridge, Addons, Login-only WebView2, LAN).
/// </summary>
public sealed class MooziacHubWindow : WindowEx
{
    private enum HubTab { Explore, Playlists, Downloads, Equalizer, Settings }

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
    private readonly ScrollViewer _mainScroll = new();
    private readonly StackPanel _mainContent = new() { Spacing = 14, Padding = new Thickness(24, 20, 24, 24) };
    private readonly Dictionary<HubTab, Button> _navButtons = [];
    private readonly TextBlock _loginStatusTb = new();
    private readonly Button _loginBtn = new();

    private HubTab _activeTab = HubTab.Explore;
    private string _lastExploreQuery = "Trending songs";

    private MooziacHubWindow()
    {
        Title = "Mooziac Hub";
        IsResizable = true;
        IsMaximizable = true;
        MinWidth = 760;
        MinHeight = 520;
        AppWindow.Resize(new SizeInt32(1060, 680));
        this.CenterOnScreen();

        BuildShell();
        ApplyTheme();
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(() =>
        {
            ApplyTheme();
            RenderTab(_activeTab);
        });
        RenderTab(HubTab.Explore);
    }

    private void BuildShell()
    {
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(240) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // Sidebar
        var sideGrid = new Grid { Padding = new Thickness(16, 18, 16, 16) };
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        sideGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var brandStack = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(4, 0, 0, 18) };
        brandStack.Children.Add(new TextBlock
        {
            Text = "MOOZIAC",
            FontSize = 15,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            CharacterSpacing = 120,
            VerticalAlignment = VerticalAlignment.Center
        });
        brandStack.Children.Add(new NowPlayingSourceBadge());
        Grid.SetRow(brandStack, 0);
        sideGrid.Children.Add(brandStack);

        var navStack = new StackPanel { Spacing = 4 };
        AddNavButton(navStack, HubTab.Explore, "Explore", "\uE721");
        AddNavButton(navStack, HubTab.Playlists, "Playlists", "\uE8FD");
        AddNavButton(navStack, HubTab.Downloads, "Downloads", "\uE896");
        AddNavButton(navStack, HubTab.Equalizer, "Equalizer", "\uE9E9");
        AddNavButton(navStack, HubTab.Settings, "Settings", "\uE713");
        Grid.SetRow(navStack, 1);
        sideGrid.Children.Add(navStack);

        // Login-only WebView2 card at bottom of sidebar
        var loginCard = new Border
        {
            CornerRadius = new CornerRadius(12),
            BorderThickness = new Thickness(1),
            Padding = new Thickness(12, 10, 12, 10),
            Background = new SolidColorBrush(Color.FromArgb(255, 18, 18, 18)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255))
        };
        var loginStack = new StackPanel { Spacing = 6 };
        _loginStatusTb.FontSize = 11;
        _loginStatusTb.TextWrapping = TextWrapping.Wrap;
        RefreshLoginStatus();
        _loginBtn.Content = "Sign In (Once)";
        _loginBtn.HorizontalAlignment = HorizontalAlignment.Stretch;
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
        loginStack.Children.Add(new TextBlock { Text = "YouTube Music Auth", FontSize = 11.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        loginStack.Children.Add(_loginStatusTb);
        loginStack.Children.Add(_loginBtn);
        loginCard.Child = loginStack;
        Grid.SetRow(loginCard, 2);
        sideGrid.Children.Add(loginCard);

        _sidebar.BorderThickness = new Thickness(0, 0, 1, 0);
        _sidebar.Child = sideGrid;
        Grid.SetColumn(_sidebar, 0);
        _root.Children.Add(_sidebar);

        // Main pane
        _mainScroll.Content = _mainContent;
        _mainPane.Child = _mainScroll;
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
        btn.Click += (_, _) =>
        {
            _activeTab = tab;
            UpdateNavHighlight();
            RenderTab(tab);
        };
        _navButtons[tab] = btn;
        parent.Children.Add(btn);
    }

    private void RefreshLoginStatus()
    {
        _loginStatusTb.Text = WebViewTokenBridge.Shared.HasValidAuth
            ? "Signed in (cookies encrypted). WebView2 closed."
            : "Not signed in. Uses WebView2 once, then disposes it.";
    }

    private void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;
        _root.RequestedTheme = p.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark;

        var baseBg = isOled ? Color.FromArgb(255, 0, 0, 0) : p.BackgroundColor;
        var sideBg = isOled ? Color.FromArgb(255, 8, 8, 8) : Color.FromArgb(240, p.BackgroundColor.R, p.BackgroundColor.G, p.BackgroundColor.B);
        var hairline = new SolidColorBrush(Color.FromArgb(isOled ? (byte)26 : (byte)38, 255, 255, 255));

        _root.Background = new SolidColorBrush(baseBg);
        _mainPane.Background = new SolidColorBrush(baseBg);
        _sidebar.Background = new SolidColorBrush(sideBg);
        _sidebar.BorderBrush = hairline;
        UpdateNavHighlight();
    }

    private void UpdateNavHighlight()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;
        foreach (var (tab, btn) in _navButtons)
        {
            bool active = tab == _activeTab;
            btn.Background = active
                ? new SolidColorBrush(isOled ? Color.FromArgb(255, 24, 24, 24) : Color.FromArgb(40, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B))
                : new SolidColorBrush(Colors.Transparent);
            btn.Foreground = new SolidColorBrush(active ? p.PrimaryTextColor : p.SecondaryTextColor);
        }
    }

    private void RenderTab(HubTab tab)
    {
        _mainContent.Children.Clear();
        switch (tab)
        {
            case HubTab.Explore: BuildExploreTab(); break;
            case HubTab.Playlists: BuildPlaylistsTab(); break;
            case HubTab.Downloads: BuildDownloadsTab(); break;
            case HubTab.Equalizer: BuildEqualizerTab(); break;
            case HubTab.Settings: BuildSettingsTab(); break;
        }
    }

    // ─── EXPLORE (InnerTube — ZERO WebView) ────────────────────────────────────
    private void BuildExploreTab()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        AddHeading("Explore", "Powered by InnerTube API · Playback via Stream Bridge (no WebView2)");

        var searchBar = new Grid { ColumnSpacing = 8 };
        searchBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        searchBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var queryBox = new TextBox
        {
            PlaceholderText = "Search songs, artists, albums...",
            Text = _lastExploreQuery
        };
        var goBtn = new Button { Content = "Search" };
        Grid.SetColumn(queryBox, 0);
        Grid.SetColumn(goBtn, 1);
        searchBar.Children.Add(queryBox);
        searchBar.Children.Add(goBtn);
        _mainContent.Children.Add(searchBar);

        var moodRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var resultsHost = new StackPanel { Spacing = 6 };
        var statusTb = new TextBlock { FontSize = 11.5, Foreground = new SolidColorBrush(p.TertiaryTextColor) };

        async Task RunSearchAsync(string q)
        {
            if (string.IsNullOrWhiteSpace(q)) return;
            _lastExploreQuery = q.Trim();
            statusTb.Text = $"Searching InnerTube for \"{_lastExploreQuery}\"...";
            resultsHost.Children.Clear();
            try
            {
                var tracks = await YtmClient.Shared.SearchTracksAsync(_lastExploreQuery, YtmSearchFilter.Songs, 15);
                statusTb.Text = $"{tracks.Count} results";
                foreach (var t in tracks)
                    resultsHost.Children.Add(CreateTrackRow(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, t.Duration));
            }
            catch (Exception ex)
            {
                statusTb.Text = $"Search failed: {ex.Message}";
            }
        }

        foreach (string mood in new[] { "Trending", "Chill", "Lo-Fi", "Workout", "Focus", "Bollywood" })
        {
            var chip = new Button { Content = mood, CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 4, 12, 4), FontSize = 11.5 };
            chip.Click += (_, _) => { queryBox.Text = mood + " songs"; _ = RunSearchAsync(queryBox.Text); };
            moodRow.Children.Add(chip);
        }

        goBtn.Click += (_, _) => _ = RunSearchAsync(queryBox.Text);
        queryBox.KeyDown += (_, e) =>
        {
            if (e.Key == global::Windows.System.VirtualKey.Enter)
                _ = RunSearchAsync(queryBox.Text);
        };

        _mainContent.Children.Add(moodRow);
        _mainContent.Children.Add(statusTb);
        _mainContent.Children.Add(resultsHost);
        _ = RunSearchAsync(_lastExploreQuery);
    }

    private Border CreateTrackRow(string videoId, string title, string artist, string artworkUrl, string duration)
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        var card = MakeCard();
        card.Padding = new Thickness(12, 8, 12, 8);
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(p.PrimaryTextColor) });
        text.Children.Add(new TextBlock { Text = artist, FontSize = 11, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = new SolidColorBrush(p.SecondaryTextColor) });
        Grid.SetColumn(text, 0);

        var durTb = new TextBlock { Text = duration, FontSize = 11, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(p.TertiaryTextColor) };
        Grid.SetColumn(durTb, 1);

        var playBtn = new Button { Content = "Play", Padding = new Thickness(12, 4, 12, 4) };
        playBtn.Click += (_, _) => _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(videoId, title, artist, artworkUrl, autoplay: true);
        Grid.SetColumn(playBtn, 2);

        var dlBtn = new Button { Content = "Save", Padding = new Thickness(10, 4, 10, 4) };
        dlBtn.Click += (_, _) => DownloadManager.Shared.DownloadTrack(videoId, title, artist, artworkUrl);
        Grid.SetColumn(dlBtn, 3);

        grid.Children.Add(text);
        grid.Children.Add(durTb);
        grid.Children.Add(playBtn);
        grid.Children.Add(dlBtn);
        card.Child = grid;
        return card;
    }

    // ─── PLAYLISTS (+ Spotify Importer) ────────────────────────────────────────
    private void BuildPlaylistsTab()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        AddHeading("Playlists", "Local & synced playlists · Import any public Spotify playlist (no API key)");

        // Spotify import bar
        var spCard = MakeCard();
        var spStack = new StackPanel { Spacing = 8 };
        spStack.Children.Add(new TextBlock { Text = "Import Spotify Playlist", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var spRow = new Grid { ColumnSpacing = 8 };
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        spRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var spInput = new TextBox { PlaceholderText = "https://open.spotify.com/playlist/... or spotify.link/..." };
        var spBtn = new Button { Content = "Import" };
        var spStatus = new TextBlock { FontSize = 11, Foreground = new SolidColorBrush(p.SecondaryTextColor), TextWrapping = TextWrapping.Wrap };
        spBtn.Click += async (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(spInput.Text)) return;
            spBtn.IsEnabled = false;
            spStatus.Text = "Reading Spotify playlist...";
            try
            {
                var data = await SpotifyPlaylistImporter.FetchPlaylistAsync(spInput.Text.Trim());
                spStatus.Text = $"Loaded \"{data.Name}\" — {data.Tracks.Count} tracks{(data.Truncated ? " (partial)" : "")}. First: {data.Tracks.FirstOrDefault()?.Title}";
            }
            catch (Exception ex)
            {
                spStatus.Text = $"Import failed: {ex.Message}";
            }
            finally { spBtn.IsEnabled = true; }
        };
        Grid.SetColumn(spInput, 0);
        Grid.SetColumn(spBtn, 1);
        spRow.Children.Add(spInput);
        spRow.Children.Add(spBtn);
        spStack.Children.Add(spRow);
        spStack.Children.Add(spStatus);
        spCard.Child = spStack;
        _mainContent.Children.Add(spCard);

        // Existing playlists
        var playlists = PlaylistManager.Shared.FetchPlaylists();
        if (playlists.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No playlists yet.", FontSize = 12, Foreground = new SolidColorBrush(p.TertiaryTextColor) });
            return;
        }
        foreach (var pl in playlists)
        {
            var card = MakeCard();
            card.Padding = new Thickness(14, 10, 14, 10);
            var row = new Grid();
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var info = new StackPanel { Spacing = 2 };
            info.Children.Add(new TextBlock { Text = pl.Name, FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            info.Children.Add(new TextBlock { Text = $"{pl.ItemCount} tracks{(pl.Synced ? " · Synced" : "")}", FontSize = 11, Foreground = new SolidColorBrush(p.SecondaryTextColor) });
            Grid.SetColumn(info, 0);
            row.Children.Add(info);
            card.Child = row;
            _mainContent.Children.Add(card);
        }
    }

    // ─── DOWNLOADS & DISK CACHE ────────────────────────────────────────────────
    private void BuildDownloadsTab()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        AddHeading("Downloads & Cache", $"Stream cache: {StreamAudioCache.Shared.FormattedSummary}");

        var cacheRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var clearBtn = new Button { Content = "Clear Stream Cache" };
        clearBtn.Click += (_, _) =>
        {
            StreamAudioCache.Shared.Clear();
            RenderTab(HubTab.Downloads);
        };
        cacheRow.Children.Add(clearBtn);
        _mainContent.Children.Add(cacheRow);

        var tracks = LocalLibraryManager.Shared.AllTracks;
        if (tracks.Count == 0)
        {
            _mainContent.Children.Add(new TextBlock { Text = "No offline tracks downloaded yet.", FontSize = 12, Foreground = new SolidColorBrush(p.TertiaryTextColor) });
            return;
        }
        foreach (var t in tracks.Take(100))
        {
            var card = MakeCard();
            card.Padding = new Thickness(12, 8, 12, 8);
            var grid = new Grid { ColumnSpacing = 10 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var stack = new StackPanel { Spacing = 1 };
            stack.Children.Add(new TextBlock { Text = t.Title, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
            stack.Children.Add(new TextBlock { Text = t.Artist, FontSize = 11, Foreground = new SolidColorBrush(p.SecondaryTextColor), TextTrimming = TextTrimming.CharacterEllipsis });
            var playBtn = new Button { Content = "Play" };
            playBtn.Click += (_, _) => NowPlayingManager.Shared.PlayOfflineTrackDirect(t, tracks);
            Grid.SetColumn(stack, 0);
            Grid.SetColumn(playBtn, 1);
            grid.Children.Add(stack);
            grid.Children.Add(playBtn);
            card.Child = grid;
            _mainContent.Children.Add(card);
        }
    }

    // ─── 10-BAND EQUALIZER ─────────────────────────────────────────────────────
    private void BuildEqualizerTab()
    {
        AddHeading("10-Band Equalizer", $"Active preset: {EqualizerEngine.Shared.ActivePresetName} · Double-precision biquad + soft-knee limiter");

        var topCard = MakeCard();
        var topRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 16 };
        var enSwitch = new ToggleSwitch { Header = "Enable EQ", IsOn = EqualizerEngine.Shared.IsEnabled };
        enSwitch.Toggled += (_, _) => EqualizerEngine.Shared.IsEnabled = enSwitch.IsOn;
        var ahSwitch = new ToggleSwitch { Header = "Auto Headroom", IsOn = EqualizerEngine.Shared.AutoHeadroom };
        ahSwitch.Toggled += (_, _) => EqualizerEngine.Shared.AutoHeadroom = ahSwitch.IsOn;
        var resetBtn = new Button { Content = "Reset Flat", VerticalAlignment = VerticalAlignment.Bottom };
        resetBtn.Click += (_, _) => { EqualizerEngine.Shared.Reset(); RenderTab(HubTab.Equalizer); };
        topRow.Children.Add(enSwitch);
        topRow.Children.Add(ahSwitch);
        topRow.Children.Add(resetBtn);
        topCard.Child = topRow;
        _mainContent.Children.Add(topCard);

        // Sliders
        var bandsCard = MakeCard();
        var bandsGrid = new Grid { ColumnSpacing = 6 };
        float[] gains = EqualizerEngine.Shared.GetGains();
        for (int i = 0; i < EqualizerEngine.BandCount; i++)
        {
            bandsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int idx = i;
            var col = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Spacing = 4 };
            var valTb = new TextBlock { Text = $"{gains[i]:+0;-0;0}", FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center };
            var slider = new Slider
            {
                Orientation = Orientation.Vertical,
                Height = 140,
                Minimum = -EqualizerEngine.MaxDb,
                Maximum = EqualizerEngine.MaxDb,
                StepFrequency = 0.5,
                Value = gains[i],
                HorizontalAlignment = HorizontalAlignment.Center
            };
            slider.ValueChanged += (_, e) =>
            {
                EqualizerEngine.Shared.SetBandGain(idx, (float)e.NewValue);
                valTb.Text = $"{e.NewValue:+0.0;-0.0;0}";
            };
            col.Children.Add(valTb);
            col.Children.Add(slider);
            col.Children.Add(new TextBlock { Text = EqualizerEngine.Labels[i], FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center });
            Grid.SetColumn(col, i);
            bandsGrid.Children.Add(col);
        }
        bandsCard.Child = bandsGrid;
        _mainContent.Children.Add(bandsCard);

        // Presets
        var presetCard = MakeCard();
        var presetWrap = new StackPanel { Spacing = 8 };
        presetWrap.Children.Add(new TextBlock { Text = "Presets", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var row1 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var row2 = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        for (int i = 0; i < EqualizerEngine.Presets.Count; i++)
        {
            var pr = EqualizerEngine.Presets[i];
            var btn = new Button { Content = pr.Name, FontSize = 11, Padding = new Thickness(10, 4, 10, 4) };
            btn.Click += (_, _) => { EqualizerEngine.Shared.ApplyPreset(pr.Name); RenderTab(HubTab.Equalizer); };
            (i < 6 ? row1 : row2).Children.Add(btn);
        }
        presetWrap.Children.Add(row1);
        presetWrap.Children.Add(row2);
        presetCard.Child = presetWrap;
        _mainContent.Children.Add(presetCard);

        // AutoEQ ParametricEQ.txt import
        var autoEqCard = MakeCard();
        var eqStack = new StackPanel { Spacing = 6 };
        eqStack.Children.Add(new TextBlock { Text = "Import AutoEQ / EqualizerAPO ParametricEQ.txt", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var box = new TextBox { AcceptsReturn = true, Height = 90, PlaceholderText = "Preamp: -4.2 dB\nFilter 1: ON PK Fc 105 Hz Gain 3.1 dB Q 0.7" };
        var importBtn = new Button { Content = "Apply AutoEQ" };
        var status = new TextBlock { FontSize = 11 };
        importBtn.Click += (_, _) =>
        {
            int count = EqualizerEngine.Shared.ImportParametricEqText(box.Text);
            status.Text = count > 0 ? $"Applied {count} parametric filters." : "No valid filters found.";
        };
        eqStack.Children.Add(box);
        eqStack.Children.Add(importBtn);
        eqStack.Children.Add(status);
        autoEqCard.Child = eqStack;
        _mainContent.Children.Add(autoEqCard);
    }

    // ─── ADVANCED SETTINGS (ALL Bridge / Addons / LAN / Utilities) ──────────────
    private void BuildSettingsTab()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        AddHeading("Settings", "Stream Bridge, Addons, Android Handoff & Utilities");

        // Stream Bridge Card
        var bridgeCard = MakeCard();
        var bs = new StackPanel { Spacing = 10 };
        bs.Children.Add(new TextBlock { Text = "Stream Bridge (No WebView2 Playback)", FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });

        var bridgeSw = new ToggleSwitch { Header = "Enable Stream Bridge", IsOn = SettingsService.Shared.Read(d => d.BridgeEnabled) };
        bridgeSw.Toggled += (_, _) =>
        {
            SettingsService.Shared.Update(d => d.BridgeEnabled = bridgeSw.IsOn, "bridgeEnabled");
            StreamBridgeResolver.Shared.IsHookEnabled = bridgeSw.IsOn;
        };
        var saavnSw = new ToggleSwitch { Header = "Enable JioSaavn 320kbps Fallback", IsOn = SettingsService.Shared.Read(d => d.BridgeJioSaavnEnabled) };
        saavnSw.Toggled += (_, _) =>
        {
            SettingsService.Shared.Update(d => d.BridgeJioSaavnEnabled = saavnSw.IsOn, "bridgeJioSaavnEnabled");
            StreamBridgeResolver.Shared.IsJioSaavnEnabled = saavnSw.IsOn;
            StreamBridgeResolver.Shared.ClearCaches();
        };

        var routingCombo = new ComboBox { Header = "Stream Routing Mode", Width = 240 };
        foreach (var mode in new[] { StreamRoutingMode.Auto, StreamRoutingMode.InnerTubeFirst, StreamRoutingMode.JioSaavnFirst })
            routingCombo.Items.Add(mode.DisplayName());
        var curRoute = StreamRoutingModeExtensions.Parse(SettingsService.Shared.Read(d => d.BridgeRoutingMode));
        routingCombo.SelectedIndex = curRoute switch { StreamRoutingMode.InnerTubeFirst => 1, StreamRoutingMode.JioSaavnFirst => 2, _ => 0 };
        routingCombo.SelectionChanged += (_, _) =>
        {
            var next = routingCombo.SelectedIndex switch { 1 => StreamRoutingMode.InnerTubeFirst, 2 => StreamRoutingMode.JioSaavnFirst, _ => StreamRoutingMode.Auto };
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = next.ToStorageString(), "bridgeRoutingMode");
            StreamBridgeResolver.Shared.RoutingMode = next;
        };

        bs.Children.Add(bridgeSw);
        bs.Children.Add(saavnSw);
        bs.Children.Add(routingCombo);
        bridgeCard.Child = bs;
        _mainContent.Children.Add(bridgeCard);

        // Custom Addons Card (incl. Muzo Data)
        var addonCard = MakeCard();
        var adStack = new StackPanel { Spacing = 8 };
        adStack.Children.Add(new TextBlock { Text = "Audio Addons (Lossless / Muzo Data)", FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var addonsSw = new ToggleSwitch { Header = "Enable Addons", IsOn = AddonStreamProvider.Shared.IsEnabled };
        addonsSw.Toggled += (_, _) =>
        {
            AddonStreamProvider.Shared.IsEnabled = addonsSw.IsOn;
            WebViewTokenBridge.Shared.PersistAddons();
        };
        var urlBox = new TextBox { PlaceholderText = "https://data.kouzu.in or https://your-addon.example" };
        var keyBox = new PasswordBox { PlaceholderText = "Optional API key / token (stored with DPAPI)" };
        var addBtn = new Button { Content = "Add Addon" };
        addBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(urlBox.Text)) return;
            AddonStreamProvider.Shared.Add(new AudioAddon { Name = urlBox.Text.Trim(), Url = urlBox.Text.Trim() }, keyBox.Password);
            WebViewTokenBridge.Shared.PersistAddons();
            RenderTab(HubTab.Settings);
        };
        adStack.Children.Add(addonsSw);
        adStack.Children.Add(urlBox);
        adStack.Children.Add(keyBox);
        adStack.Children.Add(addBtn);
        foreach (var a in AddonStreamProvider.Shared.Addons)
        {
            var r = new Grid { ColumnSpacing = 8 };
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            r.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            r.Children.Add(new TextBlock { Text = a.Url, FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Foreground = new SolidColorBrush(p.SecondaryTextColor) });
            var rem = new Button { Content = "Remove", FontSize = 11 };
            string aid = a.Id;
            rem.Click += (_, _) => { AddonStreamProvider.Shared.Remove(aid); WebViewTokenBridge.Shared.PersistAddons(); RenderTab(HubTab.Settings); };
            Grid.SetColumn(rem, 1);
            r.Children.Add(rem);
            adStack.Children.Add(r);
        }
        addonCard.Child = adStack;
        _mainContent.Children.Add(addonCard);

        // Android LAN Handoff Card
        var lanCard = MakeCard();
        var ls = new StackPanel { Spacing = 8 };
        ls.Children.Add(new TextBlock { Text = "Mooziac Connect (Android Remote & Handoff)", FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
        var pinSw = new ToggleSwitch { Header = "Zero-PIN LAN Auto-Connect (trusted home Wi-Fi)", IsOn = SettingsService.Shared.Read(d => d.ConnectZeroPinLan) };
        pinSw.Toggled += (_, _) => SettingsService.Shared.Update(d => d.ConnectZeroPinLan = pinSw.IsOn, "connectZeroPinLan");
        ls.Children.Add(pinSw);
        ls.Children.Add(new TextBlock
        {
            Text = $"IP: {MooziacConnectServer.Shared.GetLocalIp()}  ·  PIN: {MooziacConnectServer.Shared.Pin}  ·  Connected: {MooziacConnectServer.Shared.ConnectedCount}",
            FontSize = 12,
            Foreground = new SolidColorBrush(p.SecondaryTextColor)
        });
        var regen = new Button { Content = "Regenerate PIN" };
        regen.Click += (_, _) => { MooziacConnectServer.Shared.RegeneratePin(); RenderTab(HubTab.Settings); };
        ls.Children.Add(regen);
        lanCard.Child = ls;
        _mainContent.Children.Add(lanCard);

        // Utilities Card
        var utilCard = MakeCard();
        var us = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var scBtn = new Button { Content = "Keyboard Shortcuts" };
        scBtn.Click += (_, _) => KeyboardShortcutsWindow.ShowInstance();
        var gsBtn = new Button { Content = "Gesture Guide" };
        gsBtn.Click += (_, _) => GestureTutorialWindow.ShowInstance();
        var ytBtn = new Button { Content = "Open YouTube Video Window" };
        ytBtn.Click += (_, _) => YouTubeMainWindow.Shared.ShowAndInitialize();
        us.Children.Add(scBtn);
        us.Children.Add(gsBtn);
        us.Children.Add(ytBtn);
        utilCard.Child = us;
        _mainContent.Children.Add(utilCard);
    }

    private void AddHeading(string title, string subtitle)
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _mainContent.Children.Add(new StackPanel
        {
            Spacing = 2,
            Margin = new Thickness(0, 0, 0, 4),
            Children =
            {
                new TextBlock { Text = title, FontSize = 22, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(p.PrimaryTextColor) },
                new TextBlock { Text = subtitle, FontSize = 12, Foreground = new SolidColorBrush(p.SecondaryTextColor) }
            }
        });
    }

    private Border MakeCard()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;
        return new Border
        {
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(16, 14, 16, 14),
            BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(isOled ? Color.FromArgb(255, 18, 18, 18) : Color.FromArgb(24, 255, 255, 255)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255))
        };
    }
}
