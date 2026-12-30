using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Support;
using Mooziac.Services.Audio;
using Mooziac.Services.Downloads;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Views.Player;
using Windows.Storage.Pickers;
using Windows.UI;
using WinRT.Interop;

namespace Mooziac.Views.Libraries;

/// <summary>
/// 380x420 unified Library window: Playlists (+ Detail view, Import/Export),
/// Liked Songs, combined History &amp; Downloads, and Listen Together Lounge. Mirrors PlaylistLibraryView.swift.
/// </summary>
public sealed class PlaylistLibraryView : Grid
{
    public enum Tab { Playlists = 0, LikedSongs = 1, History = 2, Lounge = 3 }
    public enum HistorySubTab { History = 0, Downloads = 1 }

    private readonly Border _container = new();
    private readonly LiquidSegmentedControl _tabs = new(
    [
        new LiquidSegmentedControl.SegmentSpec(null, "Playlists"),
        new LiquidSegmentedControl.SegmentSpec(null, "Liked"),
        new LiquidSegmentedControl.SegmentSpec(null, "History"),
        new LiquidSegmentedControl.SegmentSpec(null, "Lounge")
    ]);
    private readonly TextBlock _headerTitle = new();
    private readonly GlassSearchField _searchField = new();
    private readonly Border _historySwitcherBar = new();
    private readonly StackPanel _rowsStack = new() { Spacing = 4 };
    private readonly UpNextAndLoungePanel _loungePanel = new() { ActiveSection = UpNextSectionKind.Lounge };
    private readonly ScrollViewer _rowsScroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly InlinePlaylistCreateBar _createBar = new();
    private readonly StackPanel _bottomBar = new() { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center };

    public bool IsTextEditing => _searchField.HasFocus || _createBar.HasFocus;

    private Tab _currentTab = Tab.Playlists;
    private HistorySubTab _historySubTab = HistorySubTab.History;
    private PlaylistRecord? _detailPlaylist;
    private string _query = string.Empty;

    public Func<IntPtr>? GetOwnerWindowHandle { get; set; }
    public event Action? CloseRequested;

    public PlaylistLibraryView()
    {
        _container.CornerRadius = new CornerRadius(22);
        _container.BorderThickness = new Thickness(0);
        _container.Padding = new Thickness(12);
        UiClipHelper.ApplyRoundedClip(_container, 22f, 22f);

        var root = new Grid { RowSpacing = 8 };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Top Bar
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Tabs
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Search
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // Rows
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Bottom Bar

        // Top Bar
        var topBar = new Grid();
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var backBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE72B", IconFontSize = 14 };
        backBtn.Click += (_, _) =>
        {
            if (_detailPlaylist is not null)
            {
                _detailPlaylist = null;
                Reload();
            }
            else
            {
                CloseRequested?.Invoke();
            }
        };
        Grid.SetColumn(backBtn, 0);
        topBar.Children.Add(backBtn);

        _headerTitle.Text = "LIBRARY";
        _headerTitle.FontSize = 12.5;
        _headerTitle.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _headerTitle.VerticalAlignment = VerticalAlignment.Center;
        _headerTitle.Margin = new Thickness(6, 0, 0, 0);
        Grid.SetColumn(_headerTitle, 1);
        topBar.Children.Add(_headerTitle);

        var detailActions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        var playAllBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE768", IconFontSize = 13 };
        ToolTipService.SetToolTip(playAllBtn, "Play All");
        playAllBtn.Click += (_, _) => PlayCurrentCollection(shuffle: false);

        var shuffleBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE8B1", IconFontSize = 13 };
        ToolTipService.SetToolTip(shuffleBtn, "Shuffle All");
        shuffleBtn.Click += (_, _) => PlayCurrentCollection(shuffle: true);

        detailActions.Children.Add(playAllBtn);
        detailActions.Children.Add(shuffleBtn);
        Grid.SetColumn(detailActions, 2);
        topBar.Children.Add(detailActions);

        Grid.SetRow(topBar, 0);
        root.Children.Add(topBar);

        _tabs.SelectionChanged += idx =>
        {
            _createBar.Close();
            _detailPlaylist = null;
            _currentTab = (Tab)idx;
            Reload();
        };
        Grid.SetRow(_tabs, 1);
        root.Children.Add(_tabs);

        _searchField.PlaceholderText = "Filter items...";
        _searchField.TextChanged += txt =>
        {
            _query = txt;
            Reload();
        };
        Grid.SetRow(_searchField, 2);
        root.Children.Add(_searchField);

        var contentStack = new Grid { RowSpacing = 6 };
        contentStack.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        contentStack.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        _historySwitcherBar.CornerRadius = new CornerRadius(10);
        _historySwitcherBar.Padding = new Thickness(3);
        _historySwitcherBar.Visibility = Visibility.Collapsed;
        Grid.SetRow(_historySwitcherBar, 0);
        contentStack.Children.Add(_historySwitcherBar);

        _rowsScroll.ViewChanging += (_, _) => SwipeActionCoordinator.Shared.CloseAll();
        _rowsScroll.Content = _rowsStack;
        Grid.SetRow(_rowsScroll, 1);
        contentStack.Children.Add(_rowsScroll);

        _loungePanel.Visibility = Visibility.Collapsed;
        Grid.SetRow(_loungePanel, 1);
        contentStack.Children.Add(_loungePanel);

        Grid.SetRow(contentStack, 3);
        root.Children.Add(contentStack);

        _createBar.CreateConfirmed += name =>
        {
            string? newId = PlaylistManager.Shared.CreatePlaylist(name);
            var created = !string.IsNullOrEmpty(newId)
                ? PlaylistManager.Shared.FetchPlaylists().FirstOrDefault(x => x.Id == newId)
                : null;
            if (created is not null)
                _detailPlaylist = created;
            Reload();
        };

        var footerStack = new StackPanel { Spacing = 6 };
        footerStack.Children.Add(_createBar);
        footerStack.Children.Add(new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Auto,
            VerticalScrollMode = ScrollMode.Disabled,
            Content = _bottomBar
        });
        Grid.SetRow(footerStack, 4);
        root.Children.Add(footerStack);

        _container.Child = root;
        Children.Add(_container);

        PlaylistManager.Shared.PlaylistsUpdated += () => DispatcherQueue?.TryEnqueue(Reload);
        LikedSongsManager.Shared.LikedSongsUpdated += () => DispatcherQueue?.TryEnqueue(Reload);
        LocalLibraryManager.Shared.LibraryUpdated += _ => DispatcherQueue?.TryEnqueue(Reload);
        HistoryManager.Shared.HistoryUpdated += () => DispatcherQueue?.TryEnqueue(Reload);
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);

        Reload();
        ApplyTheme();
    }

    public void OpenPlaylist(string playlistId)
    {
        _currentTab = Tab.Playlists;
        _tabs.SelectedIndex = 0;
        _detailPlaylist = PlaylistManager.Shared.FetchPlaylists().FirstOrDefault(p => p.Id == playlistId);
        Reload();
    }

    public void OpenTab(Tab tab, HistorySubTab subTab = HistorySubTab.History)
    {
        _detailPlaylist = null;
        _currentTab = tab;
        _historySubTab = subTab;
        _tabs.SelectedIndex = (int)tab;
        Reload();
    }

    public void Reload()
    {
        _rowsStack.Children.Clear();
        _bottomBar.Children.Clear();
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();

        _searchField.Visibility = _currentTab == Tab.Lounge ? Visibility.Collapsed : Visibility.Visible;
        _historySwitcherBar.Visibility = _currentTab == Tab.History ? Visibility.Visible : Visibility.Collapsed;
        _rowsScroll.Visibility = _currentTab == Tab.Lounge ? Visibility.Collapsed : Visibility.Visible;
        _loungePanel.Visibility = _currentTab == Tab.Lounge ? Visibility.Visible : Visibility.Collapsed;

        if (_currentTab == Tab.Playlists && _detailPlaylist is { } pl)
        {
            _headerTitle.Text = pl.Name.ToUpperInvariant();
            RenderPlaylistDetail(pl, p);
            return;
        }

        _headerTitle.Text = _currentTab switch
        {
            Tab.Playlists => "PLAYLISTS",
            Tab.LikedSongs => "LIKED SONGS",
            Tab.History => _historySubTab == HistorySubTab.Downloads ? "DOWNLOADS" : "HISTORY",
            Tab.Lounge => "LISTEN TOGETHER",
            _ => "LIBRARY"
        };

        switch (_currentTab)
        {
            case Tab.Playlists:
                RenderPlaylistsList(p);
                break;
            case Tab.LikedSongs:
                RenderLikedSongs(p);
                break;
            case Tab.History:
                BuildHistorySwitcher(p);
                if (_historySubTab == HistorySubTab.Downloads) RenderDownloads(p);
                else RenderHistory(p);
                break;
            case Tab.Lounge:
                _ = _loungePanel.ReloadAsync();
                break;
        }
    }

    private void BuildHistorySwitcher(ResolvedThemePalette p)
    {
        _historySwitcherBar.Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255));
        var row = new Grid { ColumnSpacing = 4 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        Button MakeTabPill(string label, HistorySubTab sub)
        {
            bool sel = _historySubTab == sub;
            var b = new Button
            {
                Content = label,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                FontSize = 11,
                FontWeight = sel ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium,
                CornerRadius = new CornerRadius(8),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(6, 4, 6, 4),
                Background = new SolidColorBrush(sel ? p.AccentColor : Colors.Transparent),
                Foreground = new SolidColorBrush(sel ? p.AccentForegroundColor : p.SecondaryTextColor)
            };
            b.Click += (_, _) =>
            {
                _historySubTab = sub;
                Reload();
            };
            return b;
        }

        var hBtn = MakeTabPill("History", HistorySubTab.History);
        var dBtn = MakeTabPill("Downloads", HistorySubTab.Downloads);
        Grid.SetColumn(hBtn, 0);
        Grid.SetColumn(dBtn, 1);
        row.Children.Add(hBtn);
        row.Children.Add(dBtn);
        _historySwitcherBar.Child = row;
    }

    private void RenderPlaylistsList(ResolvedThemePalette p)
    {
        var playlists = PlaylistManager.Shared.FetchPlaylists();
        if (playlists.Count == 0 && LikedSongsManager.Shared.IsSignedIn && !PlaylistSyncManager.Shared.IsSyncInProgress)
            PlaylistSyncManager.Shared.Schedule();
        playlists.AddRange(PlaylistManager.Shared.FetchSmartPlaylists());
        if (!string.IsNullOrWhiteSpace(_query))
            playlists = playlists.Where(x => x.Name.Contains(_query, StringComparison.OrdinalIgnoreCase)).ToList();

        foreach (var pl in playlists)
        {
            var card = MakeSimpleRow(pl.Name, pl.IsSmart ? pl.DescriptionText : $"{pl.ItemCount} tracks", p);
            if (pl.IsSmart)
            {
                card.Tapped += (_, _) => { _detailPlaylist = pl; Reload(); };
                UiCursorHelper.SetHandCursor(card);
                _rowsStack.Children.Add(card);
                continue;
            }
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => { _detailPlaylist = pl; Reload(); };
            swipe.DeleteRequested += () => PlaylistManager.Shared.DeletePlaylist(pl.Id);
            _rowsStack.Children.Add(swipe);
        }

        _bottomBar.Children.Add(MakeFooterBtn("+ New Playlist", PromptCreatePlaylist));
        _bottomBar.Children.Add(MakeFooterBtn("SoundCloud Link", () => _ = PromptImportSoundCloudAsync()));
        _bottomBar.Children.Add(MakeFooterBtn("Import File", () => _ = ImportPlaylistFileAsync()));
        _bottomBar.Children.Add(MakeFooterBtn("Import Folder", () => _ = ImportFolderAsPlaylistAsync()));
        _bottomBar.Children.Add(MakeFooterBtn("Merge", () => _ = PromptMergePlaylistsAsync()));
    }

    private void RenderPlaylistDetail(PlaylistRecord pl, ResolvedThemePalette p)
    {
        var items = PlaylistManager.Shared.FetchPlaylistItems(pl.Id);
        if (!string.IsNullOrWhiteSpace(_query))
            items = items.Where(x => x.Title.Contains(_query, StringComparison.OrdinalIgnoreCase) || x.Artist.Contains(_query, StringComparison.OrdinalIgnoreCase)).ToList();

        for (int i = 0; i < items.Count; i++)
        {
            var item = items[i];
            var card = MakeSimpleRow(item.Title, $"{item.Artist} {item.Duration}".Trim(), p);

            if (pl.IsSmart)
            {
                card.Tapped += (_, _) => PlaylistPlaybackController.Shared.StartPlaylist(pl.Id, item.Id);
                UiCursorHelper.SetHandCursor(card);
                _rowsStack.Children.Add(card);
                continue;
            }
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartPlaylist(pl.Id, item.Id);
            swipe.DeleteRequested += () =>
            {
                PlaylistManager.Shared.RemoveTrack(item.Id, pl.Id);
                Reload();
            };
            _rowsStack.Children.Add(swipe);
        }

        if (!pl.IsSmart)
        {
            _bottomBar.Children.Add(MakeFooterBtn("Edit", () => _ = PromptEditPlaylistAsync(pl)));
            _bottomBar.Children.Add(MakeFooterBtn("Duplicate", () => PlaylistManager.Shared.DuplicatePlaylist(pl.Id)));
            var sort = MakeFooterBtn("Sort", () => { });
            var menu = new MenuFlyout();
            foreach (var mode in Enum.GetValues<PlaylistSortMode>())
            {
                var choice = new MenuFlyoutItem { Text = mode == PlaylistSortMode.DateAdded ? "Date added" : mode.ToString() };
                choice.Click += (_, _) => PlaylistManager.Shared.SetSortMode(mode, pl.Id);
                menu.Items.Add(choice);
            }
            sort.Flyout = menu;
            _bottomBar.Children.Add(sort);
        }
        if (items.Any(x => x.RefType == "yt")) _bottomBar.Children.Add(MakeFooterBtn("Download All", () =>
        {
            var batch = items.Where(x => x.RefType == "yt")
                .Select(x => (x.Id, x.YtVideoId ?? x.RefId, x.Title, x.Artist, x.ArtworkUrl))
                .ToList();
            DownloadManager.Shared.QueueTracks(batch);
        }));
        _bottomBar.Children.Add(MakeFooterBtn("Export M3U8", () => _ = ExportPlaylistAsync(pl)));
    }

    private void RenderLikedSongs(ResolvedThemePalette p)
    {
        var liked = LikedSongsManager.Shared.FetchLikedSongs();
        if (!string.IsNullOrWhiteSpace(_query))
            liked = liked.Where(x => x.Title.Contains(_query, StringComparison.OrdinalIgnoreCase) || x.Artist.Contains(_query, StringComparison.OrdinalIgnoreCase)).ToList();

        foreach (var song in liked)
        {
            var card = MakeSimpleRow(song.Title, song.Artist, p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartLikedSongsPlayback(liked, song.VideoId);
            swipe.DeleteRequested += () => LikedSongsManager.Shared.RemoveLikedSong(song.VideoId);
            _rowsStack.Children.Add(swipe);
        }
    }

    private void RenderDownloads(ResolvedThemePalette p)
    {
        var tracks = string.IsNullOrWhiteSpace(_query)
            ? LocalLibraryManager.Shared.AllTracks
            : LocalLibraryManager.Shared.Search(_query);

        foreach (var t in tracks)
        {
            var card = MakeSimpleRow(t.Title, $"{t.Artist} · {StringHelpers.FormatTime(t.Duration)}", p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () => PlaylistPlaybackController.Shared.StartDownloadsPlayback(tracks, t.Id);
            swipe.DeleteRequested += () =>
            {
                NativeAudioPlayer.Shared.HandleTrackDeleted(t.Id);
                try { if (File.Exists(t.FilePath)) File.Delete(t.FilePath); } catch { }
                LocalLibraryManager.Shared.ScanLibrary();
            };
            _rowsStack.Children.Add(swipe);
        }
    }

    private void RenderHistory(ResolvedThemePalette p)
    {
        var history = HistoryManager.Shared.FetchHistory(100, 0);
        if (!string.IsNullOrWhiteSpace(_query))
            history = history.Where(x => x.Title.Contains(_query, StringComparison.OrdinalIgnoreCase) || x.Artist.Contains(_query, StringComparison.OrdinalIgnoreCase)).ToList();

        foreach (var h in history)
        {
            var card = MakeSimpleRow(h.Title, $"{h.Artist} · {h.RelativePlayedTimeString}", p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () =>
            {
                if (!string.IsNullOrEmpty(h.YtVideoId))
                    _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(h.YtVideoId, h.Title, h.Artist, h.ArtworkUrl);
            };
            swipe.DeleteRequested += () => HistoryManager.Shared.DeleteHistoryItem(h.Id);
            _rowsStack.Children.Add(swipe);
        }
    }

    private void PlayCurrentCollection(bool shuffle)
    {
        if (_currentTab == Tab.Playlists && _detailPlaylist is { } pl)
            PlaylistPlaybackController.Shared.StartPlaylist(pl.Id, null, shuffle);
        else if (_currentTab == Tab.LikedSongs)
            PlaylistPlaybackController.Shared.StartLikedSongsPlayback(LikedSongsManager.Shared.FetchLikedSongs(), null, shuffle);
        else if (_currentTab == Tab.History && _historySubTab == HistorySubTab.Downloads)
            PlaylistPlaybackController.Shared.StartDownloadsPlayback(LocalLibraryManager.Shared.AllTracks, null, shuffle);
    }

    private void PromptCreatePlaylist()
    {
        if (_createBar.Visibility == Visibility.Visible)
            _createBar.Close();
        else
            _createBar.Open();
    }

    private async Task PromptImportSoundCloudAsync()
    {
        if (XamlRoot is null) return;
        var urlBox = new TextBox
        {
            Header = "Public SoundCloud playlist or track URL",
            PlaceholderText = "https://soundcloud.com/user/sets/..."
        };
        var statusText = new TextBlock
        {
            Text = "Tracks are matched onto YouTube Music.",
            FontSize = 11.5,
            Opacity = 0.72,
            TextWrapping = TextWrapping.Wrap
        };
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(urlBox);
        panel.Children.Add(statusText);

        var dialog = new ContentDialog
        {
            Title = "Import from SoundCloud",
            Content = panel,
            PrimaryButtonText = "Import",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot
        };

        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        string url = urlBox.Text?.Trim() ?? "";
        if (!SoundCloudPlaylistImporter.IsSoundCloudUrl(url)) return;

        try
        {
            var result = await PlaylistManager.Shared.ImportSoundCloudPlaylistAsync(url);
            if (result.PlaylistId is not null)
                Reload();
        }
        catch { }
    }

    private async Task ImportPlaylistFileAsync()
    {
        if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;
        var picker = new FileOpenPicker();
        foreach (string ext in new[] { ".m3u8", ".m3u", ".json", ".pls", ".xspf", ".csv", ".txt" })
            picker.FileTypeFilter.Add(ext);
        InitializeWithWindow.Initialize(picker, hwnd);
        var file = await picker.PickSingleFileAsync();
        if (file is null) return;

        byte[] rawBytes = await File.ReadAllBytesAsync(file.Path);
        try
        {
            var decoded = PlaylistFileCodec.Decode(rawBytes, file.Path);
            _ = PlaylistManager.Shared.ImportPlaylistFile(decoded.Document);
        }
        catch { }
    }

    private async Task ExportPlaylistAsync(PlaylistRecord pl)
    {
        if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;
        var picker = new FileSavePicker { SuggestedFileName = pl.Name };
        picker.FileTypeChoices.Add("Extended M3U8 Playlist", [".m3u8"]);
        picker.FileTypeChoices.Add("Mooziac JSON Playlist", [".json"]);
        InitializeWithWindow.Initialize(picker, hwnd);
        var file = await picker.PickSaveFileAsync();
        if (file is null) return;

        var doc = PlaylistManager.Shared.ExportDocument(pl);
        byte[] bytes = Path.GetExtension(file.Path).Equals(".json", StringComparison.OrdinalIgnoreCase)
            ? PlaylistFileCodec.Encode(doc, PlaylistFileCodec.Format.Json)
            : PlaylistFileCodec.Encode(doc, PlaylistFileCodec.Format.M3u8);
        await File.WriteAllBytesAsync(file.Path, bytes);
    }

    private async Task ImportFolderAsPlaylistAsync()
    {
        if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;
        var picker = new FolderPicker();
        picker.FileTypeFilter.Add("*");
        InitializeWithWindow.Initialize(picker, hwnd);
        var folder = await picker.PickSingleFolderAsync();
        if (folder is null) return;

        PlaylistManager.Shared.ImportFolderAsPlaylist(folder.Path, folder.Name);
    }

    private async Task PromptEditPlaylistAsync(PlaylistRecord pl)
    {
        if (XamlRoot is null) return;

        var nameBox = new TextBox { Header = "Playlist Name", Text = pl.Name };
        var descBox = new TextBox { Header = "Description", Text = pl.DescriptionText };
        var coverBox = new TextBox { Header = "Cover Artwork Path", Text = pl.ArtworkPath, PlaceholderText = "Optional image path..." };
        var browseCoverBtn = new Button { Content = "Browse Cover..." };
        browseCoverBtn.Click += async (_, _) =>
        {
            if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;
            var picker = new FileOpenPicker();
            foreach (string ext in new[] { ".png", ".jpg", ".jpeg", ".webp" })
                picker.FileTypeFilter.Add(ext);
            InitializeWithWindow.Initialize(picker, hwnd);
            var file = await picker.PickSingleFileAsync();
            if (file is not null) coverBox.Text = file.Path;
        };

        var privacyCombo = new ComboBox { Header = "Privacy", HorizontalAlignment = HorizontalAlignment.Stretch };
        privacyCombo.Items.Add("private");
        privacyCombo.Items.Add("unlisted");
        privacyCombo.Items.Add("public");
        privacyCombo.SelectedItem = string.IsNullOrWhiteSpace(pl.PrivacyStatus) ? "private" : pl.PrivacyStatus.ToLowerInvariant();

        var panel = new StackPanel { Spacing = 10 };
        panel.Children.Add(nameBox);
        panel.Children.Add(descBox);
        panel.Children.Add(coverBox);
        panel.Children.Add(browseCoverBtn);
        panel.Children.Add(privacyCombo);

        var dialog = new ContentDialog
        {
            Title = "Edit Playlist",
            Content = panel,
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot
        };

        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
        {
            string privacy = privacyCombo.SelectedItem as string ?? "private";
            PlaylistManager.Shared.UpdatePlaylistMetadata(pl.Id, nameBox.Text, descBox.Text, coverBox.Text, privacy);
        }
    }

    private async Task PromptMergePlaylistsAsync()
    {
        if (XamlRoot is null) return;
        var playlists = PlaylistManager.Shared.FetchPlaylists();
        if (playlists.Count < 2) return;

        var nameBox = new TextBox { Header = "Merged Playlist Name", PlaceholderText = "e.g. Combined Mix" };
        var checks = new List<(string Id, CheckBox Box)>();
        var listPanel = new StackPanel { Spacing = 6 };
        foreach (var pl in playlists)
        {
            var cb = new CheckBox { Content = $"{pl.Name} ({pl.ItemCount})" };
            checks.Add((pl.Id, cb));
            listPanel.Children.Add(cb);
        }

        var dedupBox = new CheckBox { Content = "Remove duplicate tracks", IsChecked = true };
        var root = new StackPanel { Spacing = 10 };
        root.Children.Add(nameBox);
        root.Children.Add(new ScrollViewer { MaxHeight = 220, Content = listPanel });
        root.Children.Add(dedupBox);

        var dialog = new ContentDialog
        {
            Title = "Merge Playlists",
            Content = root,
            PrimaryButtonText = "Merge",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot
        };

        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
        {
            var selectedIds = checks.Where(c => c.Box.IsChecked == true).Select(c => c.Id).ToList();
            if (selectedIds.Count >= 2 && !string.IsNullOrWhiteSpace(nameBox.Text))
            {
                PlaylistManager.Shared.MergePlaylists(selectedIds, nameBox.Text, dedupBox.IsChecked == true);
            }
        }
    }

    private static Border MakeSimpleRow(string title, string subtitle, ResolvedThemePalette p)
    {
        var stack = new StackPanel { Padding = new Thickness(10, 6, 36, 6) };
        stack.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        stack.Children.Add(new TextBlock
        {
            Text = subtitle,
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        return new Border
        {
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(16, 0, 0, 0) : Color.FromArgb(20, 255, 255, 255)),
            Child = stack
        };
    }

    private static Button MakeFooterBtn(string text, Action onClick)
    {
        var b = new Button { Content = text, FontSize = 11, CornerRadius = new CornerRadius(7), Padding = new Thickness(10, 4, 10, 4) };
        b.Click += (_, _) => onClick();
        return b;
    }

    private void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        const double corner = 22.0;
        _container.CornerRadius = new CornerRadius(corner);
        UiClipHelper.ApplyRoundedClip(_container, (float)corner, (float)corner);
        _container.BorderThickness = new Thickness(1);
        var opaqueBg = p.Design == PlayerDesign.DarkMode
            ? Color.FromArgb(255, 0, 0, 0)
            : Color.FromArgb(Math.Max((byte)238, p.BackgroundColor.A), p.BackgroundColor.R, p.BackgroundColor.G, p.BackgroundColor.B);
        _container.Background = new SolidColorBrush(opaqueBg);
        _container.BorderBrush = new SolidColorBrush(p.BorderColor);
        _headerTitle.Foreground = new SolidColorBrush(p.PrimaryTextColor);
        if (Visibility == Visibility.Visible)
            Reload();
    }
}
