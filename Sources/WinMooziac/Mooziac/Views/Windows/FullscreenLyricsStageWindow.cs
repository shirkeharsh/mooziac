using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Lyrics;
using Mooziac.Services.Lyrics;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Views.Components;
using Windows.System;
using Windows.UI;
using WinUIEx;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Mooziac.Views.Windows;

/// <summary>
/// Apple Music-inspired Full-Page Liquid Glass / OLED Lyrics Stage mirroring
/// macOS FullscreenLyricsStageView.swift:
/// - Oversized album backdrop + drifting soft scrim (zero black bars)
/// - Left column: large rounded album poster + title / artist + live source quality pill
/// - Right column: auto-centering scrollable synced lyrics with live word-by-word highlight & click-to-seek
/// - Bottom glass HUD: scrubber, transport controls, Video Mode switch, Esc to close
/// </summary>
public sealed class FullscreenLyricsStageWindow : WindowEx
{
    private static FullscreenLyricsStageWindow? _instance;

    public static void ShowInstance()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new FullscreenLyricsStageWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private readonly Grid _root = new();
    private readonly Image _backdropImg = new() { Stretch = Stretch.UniformToFill, Opacity = 0.28 };
    private readonly Image _posterImg = new() { Stretch = Stretch.UniformToFill };
    private readonly TextBlock _titleTb = new() { FontSize = 24, FontWeight = Microsoft.UI.Text.FontWeights.Bold, TextWrapping = TextWrapping.Wrap };
    private readonly TextBlock _artistTb = new() { FontSize = 15, Opacity = 0.78, TextWrapping = TextWrapping.Wrap };
    private readonly ScrollViewer _lyricsScroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
    private readonly StackPanel _lyricsStack = new() { Spacing = 18, Padding = new Thickness(8, 120, 24, 160) };
    private readonly TextBlock _emptyTb = new() { Text = "♪  No synced lyrics for this track", FontSize = 20, Opacity = 0.55 };
    private readonly Slider _scrubber = new() { Minimum = 0, Maximum = 100 };
    private readonly TextBlock _timeTb = new() { FontSize = 11.5, Opacity = 0.75, VerticalAlignment = VerticalAlignment.Center };
    private readonly Button _playBtn = new() { Content = "Pause", Padding = new Thickness(16, 6, 16, 6) };

    private IReadOnlyList<LrcLine> _lines = [];
    private readonly List<TextBlock> _lineBlocks = [];
    private int _activeIndex = -999;
    private int _activeWordIndex = -999;
    private string _lastArtKey = "";
    private bool _isScrubbing;
    private DispatcherQueueTimer? _syncTimer;

    private FullscreenLyricsStageWindow()
    {
        Title = "Mooziac — Lyrics Stage";
        IsResizable = true;
        IsMaximizable = true;
        this.Maximize();

        BuildUi();
        HookEvents();
        SyncState(NowPlayingManager.Shared.CurrentState);
        SetLines(LyricsManager.Shared.CurrentLrcLines);
    }

    private void BuildUi()
    {
        _root.Background = new SolidColorBrush(Color.FromArgb(255, 0, 0, 0));
        _root.KeyDown += OnKeyDown;

        // Oversized blurred-effect backdrop + dark scrim (zero black bars)
        _root.Children.Add(_backdropImg);
        _root.Children.Add(new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(175, 0, 0, 0))
        });

        var layout = new Grid { Padding = new Thickness(48, 36, 48, 28) };
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        // Content columns
        var columns = new Grid { ColumnSpacing = 56 };
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(360) });
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // Left column: Poster + track info + live source pill
        var leftStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 14 };
        var posterFrame = new Border
        {
            Width = 340,
            Height = 340,
            CornerRadius = new CornerRadius(18),
            Background = new SolidColorBrush(Color.FromArgb(28, 255, 255, 255)),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(30, 255, 255, 255)),
            Child = _posterImg
        };
        UiClipHelper.ApplyRoundedClip(posterFrame, 18f, 18f);
        leftStack.Children.Add(posterFrame);
        leftStack.Children.Add(_titleTb);
        leftStack.Children.Add(_artistTb);
        leftStack.Children.Add(new NowPlayingSourceBadge(showDetail: true));
        _titleTb.Foreground = new SolidColorBrush(Colors.White);
        _artistTb.Foreground = new SolidColorBrush(Colors.White);
        Grid.SetColumn(leftStack, 0);
        columns.Children.Add(leftStack);

        // Right column: Auto-centering synced lyrics with click-to-seek
        _lyricsStack.Children.Add(_emptyTb);
        _lyricsScroll.Content = _lyricsStack;
        Grid.SetColumn(_lyricsScroll, 1);
        columns.Children.Add(_lyricsScroll);

        Grid.SetRow(columns, 0);
        layout.Children.Add(columns);

        // Bottom glass HUD
        var hud = new Border
        {
            CornerRadius = new CornerRadius(16),
            Background = new SolidColorBrush(Color.FromArgb(160, 14, 14, 18)),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(32, 255, 255, 255)),
            Padding = new Thickness(18, 10, 18, 10),
            Margin = new Thickness(0, 16, 0, 0)
        };
        var hudGrid = new Grid { ColumnSpacing = 12 };
        hudGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hudGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        hudGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hudGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var transport = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var prevBtn = new Button { Content = "Prev", Padding = new Thickness(10, 5, 10, 5) };
        prevBtn.Click += (_, _) => NowPlayingManager.Shared.PreviousTrack();
        _playBtn.Click += (_, _) => NowPlayingManager.Shared.TogglePlayPause();
        var nextBtn = new Button { Content = "Next", Padding = new Thickness(10, 5, 10, 5) };
        nextBtn.Click += (_, _) => NowPlayingManager.Shared.NextTrack();
        transport.Children.Add(prevBtn);
        transport.Children.Add(_playBtn);
        transport.Children.Add(nextBtn);
        Grid.SetColumn(transport, 0);

        _scrubber.PointerPressed += (_, _) => _isScrubbing = true;
        _scrubber.PointerReleased += (_, _) =>
        {
            _isScrubbing = false;
            NowPlayingManager.Shared.Seek(_scrubber.Value);
        };
        _scrubber.ValueChanged += (_, e) =>
        {
            if (_isScrubbing) NowPlayingManager.Shared.Seek(e.NewValue);
        };
        Grid.SetColumn(_scrubber, 1);
        Grid.SetColumn(_timeTb, 2);

        var rightBtns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var videoBtn = new Button { Content = "Video Mode", Padding = new Thickness(10, 5, 10, 5) };
        videoBtn.Click += (_, _) =>
        {
            FullscreenVideoWindow.ShowInstance();
            Close();
        };
        var exitBtn = new Button { Content = "Close (Esc)", Padding = new Thickness(10, 5, 10, 5) };
        exitBtn.Click += (_, _) => Close();
        rightBtns.Children.Add(videoBtn);
        rightBtns.Children.Add(exitBtn);
        Grid.SetColumn(rightBtns, 3);

        hudGrid.Children.Add(transport);
        hudGrid.Children.Add(_scrubber);
        hudGrid.Children.Add(_timeTb);
        hudGrid.Children.Add(rightBtns);
        hud.Child = hudGrid;
        Grid.SetRow(hud, 1);
        layout.Children.Add(hud);

        _root.Children.Add(layout);
        _root.RequestedTheme = ElementTheme.Dark;
        Content = _root;
        UiCursorHelper.InstallAutoHandCursor(_root);
    }

    private void HookEvents()
    {
        NowPlayingManager.Shared.StateChanged += st => DispatcherQueue?.TryEnqueue(() => SyncState(st));
        LyricsManager.Shared.LyricsUpdated += lines => DispatcherQueue?.TryEnqueue(() => SetLines(lines));

        _syncTimer = DispatcherQueue.CreateTimer();
        _syncTimer.Interval = TimeSpan.FromMilliseconds(120);
        _syncTimer.Tick += (_, _) => UpdateHighlight();
        _syncTimer.Start();

        Closed += (_, _) =>
        {
            _syncTimer?.Stop();
            _syncTimer = null;
        };
    }

    private void SyncState(PlaybackState st)
    {
        _titleTb.Text = string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title;
        _artistTb.Text = st.Artist ?? "";
        _playBtn.Content = st.IsPlaying ? "Pause" : "Play";

        double dur = Math.Max(1.0, st.Duration);
        _scrubber.Maximum = dur;
        if (!_isScrubbing) _scrubber.Value = Math.Clamp(st.CurrentTime, 0, dur);
        _timeTb.Text = $"{FormatTime(st.CurrentTime)} / {FormatTime(st.Duration)}";

        string artKey = st.ArtworkUrl ?? st.VideoId ?? "";
        if (!string.IsNullOrWhiteSpace(artKey) && artKey != _lastArtKey)
        {
            _lastArtKey = artKey;
            _ = LoadPosterAsync(st.ArtworkUrl, st.VideoId);
        }
    }

    private async Task LoadPosterAsync(string? url, string? videoId)
    {
        var res = await AppArtworkHelper.Shared.LoadArtworkAsync(url, fallbackVideoId: videoId);
        if (!res.IsDefaultPlaceholder && res.ImageSource is not null)
        {
            DispatcherQueue?.TryEnqueue(() =>
            {
                _posterImg.Source = res.ImageSource;
                _backdropImg.Source = res.ImageSource;
            });
        }
    }

    private void SetLines(IReadOnlyList<LrcLine> lines)
    {
        _lines = lines;
        _activeIndex = -999;
        _lineBlocks.Clear();
        _lyricsStack.Children.Clear();

        if (lines.Count == 0)
        {
            _lyricsStack.Children.Add(_emptyTb);
            return;
        }

        foreach (var line in lines)
        {
            double ts = line.Timestamp;
            var tb = new TextBlock
            {
                Text = line.Text,
                FontSize = 28,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                TextWrapping = TextWrapping.Wrap,
                Foreground = new SolidColorBrush(Color.FromArgb(110, 255, 255, 255)),
                Opacity = 0.45
            };
            tb.Tapped += (_, _) => NowPlayingManager.Shared.Seek(Math.Max(0, ts));
            UiCursorHelper.SetHandCursor(tb);
            _lineBlocks.Add(tb);
            _lyricsStack.Children.Add(tb);
        }
        UpdateHighlight();
    }

    private void UpdateHighlight()
    {
        if (_lines.Count == 0 || _lineBlocks.Count != _lines.Count) return;
        double now = NowPlayingManager.Shared.CurrentState.CurrentTime;
        int idx = -1;
        for (int i = 0; i < _lines.Count; i++)
        {
            if (_lines[i].Timestamp <= now + 0.15) idx = i;
            else break;
        }

        if (idx >= 0 && idx < _lines.Count && _lines[idx].Words is { Count: > 0 } words)
        {
            int wIdx = -1;
            for (int w = 0; w < words.Count; w++)
            {
                if (words[w].StartTime <= now + 0.08) wIdx = w;
                else break;
            }
            if (idx != _activeIndex || wIdx != _activeWordIndex)
            {
                _activeWordIndex = wIdx;
                var activeTb = _lineBlocks[idx];
                activeTb.Inlines.Clear();
                for (int w = 0; w < words.Count; w++)
                {
                    bool lit = w <= wIdx;
                    var run = new Run
                    {
                        Text = w < words.Count - 1 ? words[w].Text + " " : words[w].Text,
                        Foreground = new SolidColorBrush(lit ? Colors.White : Color.FromArgb(135, 255, 255, 255))
                    };
                    activeTb.Inlines.Add(run);
                }
            }
        }

        if (idx == _activeIndex) return;
        _activeIndex = idx;
        _activeWordIndex = -999;

        for (int i = 0; i < _lineBlocks.Count; i++)
        {
            bool active = i == idx;
            _lineBlocks[i].FontSize = active ? 34 : 26;
            _lineBlocks[i].FontWeight = active ? Microsoft.UI.Text.FontWeights.Bold : Microsoft.UI.Text.FontWeights.SemiBold;
            _lineBlocks[i].Opacity = active ? 1.0 : (Math.Abs(i - idx) <= 1 ? 0.52 : 0.30);
            if (!active || _lines[i].Words is not { Count: > 0 })
                _lineBlocks[i].Foreground = new SolidColorBrush(active ? Colors.White : Color.FromArgb(200, 255, 255, 255));
        }

        if (idx >= 0 && idx < _lineBlocks.Count)
        {
            var el = _lineBlocks[idx];
            el.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = true, VerticalAlignmentRatio = 0.42 });
        }
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Escape) { Close(); e.Handled = true; }
        else if (e.Key == VirtualKey.Space) { NowPlayingManager.Shared.TogglePlayPause(); e.Handled = true; }
        else if (e.Key == VirtualKey.Right) { NowPlayingManager.Shared.NextTrack(); e.Handled = true; }
        else if (e.Key == VirtualKey.Left) { NowPlayingManager.Shared.PreviousTrack(); e.Handled = true; }
    }

    private static string FormatTime(double sec)
    {
        if (sec < 0 || double.IsNaN(sec) || double.IsInfinity(sec)) sec = 0;
        var ts = TimeSpan.FromSeconds(sec);
        return $"{(int)ts.TotalMinutes}:{ts.Seconds:D2}";
    }
}
