using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Support;
using Mooziac.Services.Audio;
using Mooziac.Services.Downloads;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.UI;
using WinRT.Interop;

namespace Mooziac.Views.Libraries;

/// <summary>
/// 380x420 offline downloads browser: search, audio import, Explorer open, drag-and-drop,
/// download progress bar, and swipe-to-delete. Mirrors OfflineLibraryView.swift.
/// </summary>
public sealed class OfflineLibraryView : Grid
{
    private readonly Border _container = new();
    private readonly TextBlock _headerTitle = new();
    private readonly GlassSearchField _searchField = new();
    private readonly StackPanel _rowsStack = new() { Spacing = 4 };
    private readonly Border _downloadBar = new();
    private readonly TextBlock _downloadStatusLabel = new();
    private readonly Border _emptyView = new();

    private IReadOnlyList<LocalTrack> _displayedTracks = [];
    private IReadOnlyList<LocalFolderNode> _displayedFolders = [];
    private bool _isFolderView;
    private string _currentFolderPath = string.Empty;
    private string _query = string.Empty;

    public Func<IntPtr>? GetOwnerWindowHandle { get; set; }
    public event Action? CloseRequested;

    public OfflineLibraryView()
    {
        AllowDrop = true;
        DragOver += OnDragOver;
        Drop += OnDrop;

        _container.CornerRadius = new CornerRadius(22);
        _container.BorderThickness = new Thickness(0);
        _container.Padding = new Thickness(12);
        UiClipHelper.ApplyRoundedClip(_container, 22f, 22f);

        var root = new Grid { RowSpacing = 8 };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Top Bar
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Search
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // List
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Download status

        // Top Bar
        var topBar = new Grid();
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        topBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var backBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE72B", IconFontSize = 14 };
        ToolTipService.SetToolTip(backBtn, "Back");
        backBtn.Click += (_, _) =>
        {
            if (_isFolderView && !string.IsNullOrEmpty(_currentFolderPath))
            {
                int slash = _currentFolderPath.LastIndexOf('/');
                _currentFolderPath = slash >= 0 ? _currentFolderPath[..slash] : string.Empty;
                RefreshLibrary();
                return;
            }
            CloseRequested?.Invoke();
        };
        Grid.SetColumn(backBtn, 0);
        topBar.Children.Add(backBtn);

        _headerTitle.Text = "DOWNLOADS";
        _headerTitle.FontSize = 12.5;
        _headerTitle.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _headerTitle.VerticalAlignment = VerticalAlignment.Center;
        _headerTitle.Margin = new Thickness(6, 0, 0, 0);
        Grid.SetColumn(_headerTitle, 1);
        topBar.Children.Add(_headerTitle);

        var rightBtns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var treeBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE8F4", IconFontSize = 14 };
        ToolTipService.SetToolTip(treeBtn, "Toggle Folder Tree View");
        treeBtn.Click += (_, _) =>
        {
            _isFolderView = !_isFolderView;
            if (!_isFolderView) _currentFolderPath = string.Empty;
            RefreshLibrary();
        };
        var folderBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE8B7", IconFontSize = 14 };
        ToolTipService.SetToolTip(folderBtn, "Open Downloads Folder in Explorer");
        folderBtn.Click += (_, _) =>
        {
            string dir = LocalLibraryManager.Shared.MusicFolderPath;
            Directory.CreateDirectory(dir);
            try { Process.Start(new ProcessStartInfo(dir) { UseShellExecute = true }); } catch { }
        };
        var importBtn = new ReactiveIconButton { Width = 26, Height = 26, Glyph = "\uE710", IconFontSize = 14 };
        ToolTipService.SetToolTip(importBtn, "Import Audio Files");
        importBtn.Click += async (_, _) => await ImportFilesAsync();

        rightBtns.Children.Add(treeBtn);
        rightBtns.Children.Add(folderBtn);
        rightBtns.Children.Add(importBtn);
        Grid.SetColumn(rightBtns, 2);
        topBar.Children.Add(rightBtns);

        Grid.SetRow(topBar, 0);
        root.Children.Add(topBar);

        // Search
        _searchField.PlaceholderText = "Filter offline tracks...";
        _searchField.TextChanged += txt =>
        {
            _query = txt;
            RefreshLibrary();
        };
        Grid.SetRow(_searchField, 1);
        root.Children.Add(_searchField);

        // List + empty state
        var listHost = new Grid();
        var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        scroll.ViewChanging += (_, _) => SwipeActionCoordinator.Shared.CloseAll();
        scroll.Content = _rowsStack;
        listHost.Children.Add(scroll);

        _emptyView.Child = new StackPanel
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Spacing = 6,
            Children =
            {
                new FontIcon { FontFamily = Mooziac.Services.UI.AppFonts.IconFont, Glyph = "\uE896", FontSize = 28 },
                new TextBlock { Text = "No downloaded tracks", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center },
                new TextBlock { Text = "Download songs or drop audio files here", FontSize = 11, Opacity = 0.7, HorizontalAlignment = HorizontalAlignment.Center }
            }
        };
        listHost.Children.Add(_emptyView);
        Grid.SetRow(listHost, 2);
        root.Children.Add(listHost);

        // Download Status Bar
        _downloadBar.CornerRadius = new CornerRadius(8);
        _downloadBar.Padding = new Thickness(8, 5, 8, 5);
        _downloadBar.Visibility = Visibility.Collapsed;
        _downloadStatusLabel.FontSize = 11;
        _downloadBar.Child = _downloadStatusLabel;
        Grid.SetRow(_downloadBar, 3);
        root.Children.Add(_downloadBar);

        _container.Child = root;
        Children.Add(_container);

        LocalLibraryManager.Shared.LibraryUpdated += _ => DispatcherQueue?.TryEnqueue(RefreshLibrary);
        DownloadManager.Shared.DownloadStatusChanged += (downloading, msg) => DispatcherQueue?.TryEnqueue(() =>
        {
            _downloadBar.Visibility = downloading ? Visibility.Visible : Visibility.Collapsed;
            _downloadStatusLabel.Text = msg;
        });
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);

        RefreshLibrary();
        ApplyTheme();
    }

    public void RefreshLibrary()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _rowsStack.Children.Clear();

        if (_isFolderView && string.IsNullOrWhiteSpace(_query))
        {
            var root = CueSheetParser.BuildFolderTree(LocalLibraryManager.Shared.AllTracks);
            var node = root;
            if (!string.IsNullOrEmpty(_currentFolderPath))
            {
                foreach (string seg in _currentFolderPath.Split('/', StringSplitOptions.RemoveEmptyEntries))
                {
                    var next = node.Subfolders.FirstOrDefault(f => string.Equals(f.Name, seg, StringComparison.OrdinalIgnoreCase));
                    if (next is not null) node = next;
                    else { _currentFolderPath = string.Empty; node = root; break; }
                }
            }
            _displayedFolders = node.Subfolders;
            _displayedTracks = node.Tracks;
            _headerTitle.Text = string.IsNullOrEmpty(_currentFolderPath) ? $"FOLDERS ({root.TotalTracks})" : node.Name.ToUpperInvariant();
            _emptyView.Visibility = (_displayedFolders.Count == 0 && _displayedTracks.Count == 0) ? Visibility.Visible : Visibility.Collapsed;

            foreach (var folder in _displayedFolders)
                _rowsStack.Children.Add(BuildFolderRow(folder, p));
            foreach (var track in _displayedTracks)
                _rowsStack.Children.Add(BuildTrackRow(track, p));
            return;
        }

        _displayedFolders = [];
        _displayedTracks = string.IsNullOrWhiteSpace(_query)
            ? LocalLibraryManager.Shared.AllTracks
            : LocalLibraryManager.Shared.Search(_query);
        _headerTitle.Text = $"DOWNLOADS ({LocalLibraryManager.Shared.AllTracks.Count})";
        _emptyView.Visibility = _displayedTracks.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        foreach (var track in _displayedTracks)
            _rowsStack.Children.Add(BuildTrackRow(track, p));
    }

    private UIElement BuildFolderRow(LocalFolderNode folder, ResolvedThemePalette p)
    {
        var rowGrid = new Grid { Padding = new Thickness(8, 7, 10, 7), ColumnSpacing = 10 };
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = new FontIcon
        {
            FontFamily = AppFonts.IconFont,
            Glyph = "\uE8B7",
            FontSize = 18,
            Foreground = new SolidColorBrush(p.AccentColor),
            VerticalAlignment = VerticalAlignment.Center
        };
        Grid.SetColumn(icon, 0);
        rowGrid.Children.Add(icon);

        var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        info.Children.Add(new TextBlock
        {
            Text = folder.Name,
            FontSize = 13,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        int count = folder.TotalTracks;
        info.Children.Add(new TextBlock
        {
            Text = count == 1 ? "1 track" : $"{count} tracks",
            FontSize = 11,
            Foreground = new SolidColorBrush(p.SecondaryTextColor)
        });
        Grid.SetColumn(info, 1);
        rowGrid.Children.Add(info);

        var chevron = new FontIcon
        {
            FontFamily = AppFonts.IconFont,
            Glyph = "\uE76C",
            FontSize = 12,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            VerticalAlignment = VerticalAlignment.Center
        };
        Grid.SetColumn(chevron, 2);
        rowGrid.Children.Add(chevron);

        var btn = new Button
        {
            Content = rowGrid,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = new SolidColorBrush(Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(0)
        };
        btn.Click += (_, _) =>
        {
            _currentFolderPath = folder.Path;
            RefreshLibrary();
        };
        return btn;
    }

    private UIElement BuildTrackRow(LocalTrack track, ResolvedThemePalette p)
    {
        var rowGrid = new Grid { Padding = new Thickness(8, 5, 34, 5), ColumnSpacing = 8 };
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var artImg = new Image
        {
            Width = 34,
            Height = 34,
            Stretch = Stretch.UniformToFill,
            Source = AppArtworkHelper.GetDefaultAssetImageSource()
        };
        var artClip = new Border { CornerRadius = new CornerRadius(6), Child = artImg };
        UiClipHelper.ApplyRoundedClip(artClip, 6f, 6f);
        Grid.SetColumn(artClip, 0);
        rowGrid.Children.Add(artClip);

        _ = AppArtworkHelper.Shared.LoadArtworkForLocalTrackAsync(track).ContinueWith(t =>
        {
            if (t.IsCompletedSuccessfully)
                DispatcherQueue?.TryEnqueue(() => artImg.Source = t.Result.ImageSource);
        });

        var txtStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        txtStack.Children.Add(new TextBlock
        {
            Text = track.Title,
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        txtStack.Children.Add(new TextBlock
        {
            Text = $"{track.Artist} · {StringHelpers.FormatTime(track.Duration)}",
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        Grid.SetColumn(txtStack, 1);
        rowGrid.Children.Add(txtStack);

        var card = new Border
        {
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(p.IsLightSurface ? Color.FromArgb(16, 0, 0, 0) : Color.FromArgb(20, 255, 255, 255)),
            Child = rowGrid
        };

        var swipe = new SwipeToDeleteContainer { RowContent = card };
        swipe.RowClicked += () => NowPlayingManager.Shared.PlayOfflineTrack(track, _displayedTracks);
        swipe.DeleteRequested += () =>
        {
            NativeAudioPlayer.Shared.HandleTrackDeleted(track.Id);
            try { if (File.Exists(track.FilePath)) File.Delete(track.FilePath); } catch { }
            LocalLibraryManager.Shared.ScanLibrary();
        };
        return swipe;
    }

    private async Task ImportFilesAsync()
    {
        if (GetOwnerWindowHandle?.Invoke() is not { } hwnd || hwnd == IntPtr.Zero) return;

        var picker = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.MusicLibrary };
        foreach (string ext in LocalLibraryManager.SupportedExtensions)
            picker.FileTypeFilter.Add("." + ext);

        InitializeWithWindow.Initialize(picker, hwnd);
        var files = await picker.PickMultipleFilesAsync();
        if (files is null || files.Count == 0) return;

        CopyFilesIntoLibrary(files.Select(f => f.Path));
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        if (e.DataView.Contains(StandardDataFormats.StorageItems))
            e.AcceptedOperation = DataPackageOperation.Copy;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        var audioPaths = await AudioDropValidator.ExtractAudioPathsAsync(e.DataView);
        if (audioPaths.Count > 0)
            CopyFilesIntoLibrary(audioPaths);
    }

    private static void CopyFilesIntoLibrary(IEnumerable<string> paths)
    {
        string targetDir = LocalLibraryManager.Shared.MusicFolderPath;
        Directory.CreateDirectory(targetDir);
        foreach (string src in paths)
        {
            try
            {
                string dest = Path.Combine(targetDir, Path.GetFileName(src));
                if (!File.Exists(dest))
                    File.Copy(src, dest);
            }
            catch { }
        }
        LocalLibraryManager.Shared.ScanLibrary();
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
        _downloadBar.Background = new SolidColorBrush(Color.FromArgb(40, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B));
        _downloadStatusLabel.Foreground = new SolidColorBrush(p.PrimaryTextColor);
    }
}
