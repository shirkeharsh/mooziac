using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Settings;
using Mooziac.Services.Lyrics;
using Mooziac.Services.Playback;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.System;
using Windows.UI;
using WinUIEx;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Mooziac.Views.Windows;

/// <summary>
/// Native zero-WebView fullscreen video overlay mirroring macOS HeroVideoOverlayView.swift:
/// - Plays direct InnerTube MP4 video via Windows MediaPlayerElement (muted so NativeAudioPlayer + EQ stay synced)
/// - Supports launching directly for any videoId (Music Video cards, Hub artwork click, Miniplayer menu)
/// - Smart black-bar crop cycle (Fill -> Crop 1.2x -> Crop 1.4x -> Fit) via button or Z key
/// - Interactive seekbar, Prev / Play-Pause / Next, Quality cycle (480p/720p/1080p), Lyrics pill (L), Full Lyrics switch
/// - Auto-hiding glass HUD (mouse move reveals, hides after 3.5s idle)
/// </summary>
public sealed class FullscreenVideoWindow : WindowEx
{
    public enum AspectMode { Fill, Crop12, Crop14, Fit }

    private static FullscreenVideoWindow? _instance;

    public static void ShowInstance(string? videoId = null, string? title = null, string? artist = null, string? artworkUrl = null)
    {
        // Hide the floating miniplayer while Fullscreen Video Stage is open, restore when closed.
        (Application.Current as App)?.TrayIconManager?.HideFlyout();

        if (!string.IsNullOrWhiteSpace(videoId) && NowPlayingManager.Shared.CurrentState.VideoId != videoId)
        {
            _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(videoId, title ?? "", artist ?? "", artworkUrl ?? "", autoplay: true);
        }

        if (_instance is not null)
        {
            _instance.Activate();
            if (!string.IsNullOrWhiteSpace(videoId))
                _ = _instance.LoadVideoAsync(videoId);
            return;
        }
        _instance = new FullscreenVideoWindow(videoId, title);
        _instance.Closed += (_, _) =>
        {
            _instance = null;
            if (!MooziacHubWindow.IsOpen)
                (Application.Current as App)?.TrayIconManager?.ShowFlyout(useCursorAnchor: false);
        };
        _instance.Activate();
    }

    private readonly Grid _root = new();
    private readonly MediaPlayerElement _playerEl = new() { AreTransportControlsEnabled = false, Stretch = Stretch.UniformToFill };
    private readonly MediaPlayer _mediaPlayer = new() { IsMuted = true, AutoPlay = true };
    private readonly Border _hud = new();
    private readonly TextBlock _titleTb = new() { FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Colors.White), TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly TextBlock _metaTb = new() { FontSize = 11, Opacity = 0.72, Foreground = new SolidColorBrush(Colors.White) };
    private readonly TextBlock _timeTb = new() { FontSize = 11, Opacity = 0.8, Foreground = new SolidColorBrush(Colors.White), VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _lyricOverlayTb = new() { FontSize = 24, FontWeight = Microsoft.UI.Text.FontWeights.Bold, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Foreground = new SolidColorBrush(Colors.White) };
    private readonly Border _lyricPill = new();
    private readonly Button _cropBtn = new() { Content = "Fill (Z)", Padding = new Thickness(10, 4, 10, 4) };
    private readonly Button _qualityBtn = new() { Padding = new Thickness(10, 4, 10, 4) };
    private readonly Button _lyricToggleBtn = new() { Content = "Lyrics: Off", Padding = new Thickness(10, 4, 10, 4) };
    private readonly Button _playBtn = new() { Padding = new Thickness(12, 4, 12, 4) };

    // Custom 14px seekbar (zero WinUI Slider MinHeight=32 clipping)
    private readonly Grid _seekHost = new() { Height = 14, Background = new SolidColorBrush(Colors.Transparent), Margin = new Thickness(0, 0, 0, 8) };
    private readonly Border _seekTrack = new() { Height = 3, CornerRadius = new CornerRadius(1.5), Background = new SolidColorBrush(Color.FromArgb(65, 255, 255, 255)), VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _seekFill = new() { Height = 3, CornerRadius = new CornerRadius(1.5), Background = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Width = 0 };
    private readonly Border _seekThumb = new() { Width = 10, Height = 10, CornerRadius = new CornerRadius(5), Background = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
    private bool _isSeeking;
    private double _seekFrac;

    private AspectMode _aspectMode = AspectMode.Fill;
    private bool _showLyrics;
    private bool _isClosing;
    private string _loadedVideoId = "";
    private DispatcherQueueTimer? _syncTimer;
    private DispatcherQueueTimer? _hudHideTimer;

    private FullscreenVideoWindow(string? initialVideoId, string? initialTitle)
    {
        Title = "Mooziac — Video Stage";
        IsResizable = true;
        IsMaximizable = true;

        BuildUi();
        HookEvents();

        var st = NowPlayingManager.Shared.CurrentState;
        _titleTb.Text = !string.IsNullOrWhiteSpace(initialTitle)
            ? initialTitle
            : (string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title);
        UpdateQualityLabel();
        _playBtn.Content = st.IsPlaying ? "Pause" : "Play";

        string? targetVid = !string.IsNullOrWhiteSpace(initialVideoId) ? initialVideoId : st.VideoId;
        _root.Loaded += (_, _) =>
        {
            if (_isClosing) return;
            try { AppWindow.SetPresenter(Microsoft.UI.Windowing.AppWindowPresenterKind.FullScreen); }
            catch { try { this.Maximize(); } catch { } }

            try { _playerEl.SetMediaPlayer(_mediaPlayer); } catch { }
            if (!string.IsNullOrWhiteSpace(targetVid))
                _ = LoadVideoAsync(targetVid);
        };
    }

    private void BuildUi()
    {
        _root.Background = new SolidColorBrush(Color.FromArgb(255, 0, 0, 0));
        _root.RequestedTheme = ElementTheme.Dark;
        _root.PointerMoved += (_, _) => RevealHud();
        _root.KeyDown += OnKeyDown;

        _playerEl.DoubleTapped += (_, e) => { e.Handled = true; SafeClose(); };
        _root.Children.Add(_playerEl);

        _lyricPill.CornerRadius = new CornerRadius(14);
        _lyricPill.Background = new SolidColorBrush(Color.FromArgb(145, 0, 0, 0));
        _lyricPill.Padding = new Thickness(20, 8, 20, 8);
        _lyricPill.HorizontalAlignment = HorizontalAlignment.Center;
        _lyricPill.VerticalAlignment = VerticalAlignment.Bottom;
        _lyricPill.Margin = new Thickness(40, 0, 40, 128);
        _lyricPill.Visibility = Visibility.Collapsed;
        _lyricPill.Child = _lyricOverlayTb;
        _root.Children.Add(_lyricPill);

        _hud.CornerRadius = new CornerRadius(16);
        _hud.Background = new SolidColorBrush(Color.FromArgb(195, 14, 14, 18));
        _hud.BorderThickness = new Thickness(1);
        _hud.BorderBrush = new SolidColorBrush(Color.FromArgb(42, 255, 255, 255));
        _hud.Padding = new Thickness(18, 10, 18, 12);
        _hud.Margin = new Thickness(32, 0, 32, 24);
        _hud.VerticalAlignment = VerticalAlignment.Bottom;

        var hudStack = new StackPanel();

        // Seekbar
        _seekHost.Children.Add(_seekTrack);
        _seekHost.Children.Add(_seekFill);
        _seekHost.Children.Add(_seekThumb);
        _seekHost.SizeChanged += (_, _) => RenderSeekVisuals();
        _seekHost.PointerPressed += (_, e) =>
        {
            _isSeeking = true;
            _seekHost.CapturePointer(e.Pointer);
            UpdateSeekFromPointer(e.GetCurrentPoint(_seekHost).Position.X);
            RevealHud();
        };
        _seekHost.PointerMoved += (_, e) =>
        {
            if (!_isSeeking) return;
            UpdateSeekFromPointer(e.GetCurrentPoint(_seekHost).Position.X);
        };
        _seekHost.PointerReleased += (_, e) =>
        {
            if (!_isSeeking) return;
            _isSeeking = false;
            _seekHost.ReleasePointerCapture(e.Pointer);
            UpdateSeekFromPointer(e.GetCurrentPoint(_seekHost).Position.X);
            double dur = NowPlayingManager.Shared.CurrentState.Duration;
            if (dur > 0) NowPlayingManager.Shared.Seek(_seekFrac * dur);
        };
        _seekHost.PointerCaptureLost += (_, _) => _isSeeking = false;
        hudStack.Children.Add(_seekHost);

        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(_titleTb);
        left.Children.Add(_metaTb);
        Grid.SetColumn(left, 0);

        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        var prevBtn = new Button { Content = Mooziac.Services.UI.AppIcons.CreateIconPath(Mooziac.Services.UI.AppIcons.Previous, 12, new SolidColorBrush(Colors.White)), Padding = new Thickness(8, 5, 8, 5) };
        prevBtn.Click += (_, _) => { NowPlayingManager.Shared.PreviousTrack(); RevealHud(); };
        _playBtn.Click += (_, _) => { NowPlayingManager.Shared.TogglePlayPause(); RevealHud(); };
        var nextBtn = new Button { Content = Mooziac.Services.UI.AppIcons.CreateIconPath(Mooziac.Services.UI.AppIcons.Next, 12, new SolidColorBrush(Colors.White)), Padding = new Thickness(8, 5, 8, 5) };
        nextBtn.Click += (_, _) => { NowPlayingManager.Shared.NextTrack(); RevealHud(); };

        _cropBtn.Click += (_, _) => CycleAspectMode();
        _qualityBtn.Click += (_, _) => CycleQuality();
        _lyricToggleBtn.Click += (_, _) => ToggleLyricsOverlay();
        var stageBtn = new Button { Content = "Full Lyrics", Padding = new Thickness(10, 4, 10, 4) };
        stageBtn.Click += (_, _) => { FullscreenLyricsStageWindow.ShowInstance(); SafeClose(); };
        var closeBtn = new Button { Content = "Close", Padding = new Thickness(10, 4, 10, 4) };
        closeBtn.Click += (_, _) => SafeClose();

        right.Children.Add(_timeTb);
        right.Children.Add(prevBtn);
        right.Children.Add(_playBtn);
        right.Children.Add(nextBtn);
        right.Children.Add(_qualityBtn);
        right.Children.Add(_cropBtn);
        right.Children.Add(_lyricToggleBtn);
        right.Children.Add(stageBtn);
        right.Children.Add(closeBtn);
        Grid.SetColumn(right, 1);

        grid.Children.Add(left);
        grid.Children.Add(right);
        hudStack.Children.Add(grid);
        _hud.Child = hudStack;
        _root.Children.Add(_hud);

        Content = _root;
        Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(_root);
    }

    private void OnPlaybackStateChanged(PlaybackState st)
    {
        if (_isClosing) return;
        DispatcherQueue?.TryEnqueue(() =>
        {
            if (_isClosing) return;
            _titleTb.Text = string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title;
            _playBtn.Content = st.IsPlaying ? "Pause" : "Play";
            _timeTb.Text = $"{FormatTime(st.GetAccurateTime())} / {FormatTime(st.Duration)}";
            if (!string.IsNullOrWhiteSpace(st.VideoId) && st.VideoId != _loadedVideoId)
                _ = LoadVideoAsync(st.VideoId);
        });
    }

    private void SafeClose()
    {
        if (_isClosing) return;
        _isClosing = true;
        CleanupMedia();
        try { AppWindow.SetPresenter(Microsoft.UI.Windowing.AppWindowPresenterKind.Default); } catch { }
        DispatcherQueue?.TryEnqueue(() =>
        {
            try { Close(); } catch { }
        });
    }

    private void CleanupMedia()
    {
        NowPlayingManager.Shared.StateChanged -= OnPlaybackStateChanged;
        _syncTimer?.Stop();
        _hudHideTimer?.Stop();
        try { _playerEl.SetMediaPlayer(null); } catch { }
        try { _mediaPlayer.Pause(); } catch { }
        try { _mediaPlayer.Dispose(); } catch { }
    }

    private void HookEvents()
    {
        _mediaPlayer.MediaFailed += (_, args) =>
        {
            BridgeIssueLogger.Shared.Error("HERO_VIDEO", $"MediaFailed: {args.Error} ({args.ErrorMessage})");
            DispatcherQueue?.TryEnqueue(() =>
            {
                if (!_isClosing) _metaTb.Text = "Video playback unavailable for this track";
            });
        };

        NowPlayingManager.Shared.StateChanged += OnPlaybackStateChanged;

        _syncTimer = DispatcherQueue.CreateTimer();
        _syncTimer.Interval = TimeSpan.FromMilliseconds(350);
        _syncTimer.Tick += (_, _) => SyncVideoAndLyrics();
        _syncTimer.Start();

        _hudHideTimer = DispatcherQueue.CreateTimer();
        _hudHideTimer.Interval = TimeSpan.FromSeconds(3.5);
        _hudHideTimer.IsRepeating = false;
        _hudHideTimer.Tick += (_, _) => { if (!_isClosing) _hud.Visibility = Visibility.Collapsed; };
        _hudHideTimer.Start();

        Closed += (_, _) =>
        {
            _isClosing = true;
            CleanupMedia();
        };
    }

    private async Task LoadVideoAsync(string videoId)
    {
        _loadedVideoId = videoId;
        int cap = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        DispatcherQueue?.TryEnqueue(() => _metaTb.Text = $"Resolving {cap}p video stream...");

        var curSt = NowPlayingManager.Shared.CurrentState;
        var trackVideo = await InnerTubeStreamProvider.Shared.ResolveVideoStreamForTrackAsync(
            videoId, curSt.Title, curSt.Artist, curSt.Duration, cap);
        if (trackVideo is null || _loadedVideoId != videoId)
        {
            DispatcherQueue?.TryEnqueue(() => _metaTb.Text = "Video stream unavailable for this track");
            return;
        }
        var resolved = trackVideo.Stream;

        DispatcherQueue?.TryEnqueue(() =>
        {
            _metaTb.Text = trackVideo.UpgradedFromAtv
                ? $"Official MV · {resolved.QualityLabel}"
                : $"Zero-WebView MP4 · {resolved.QualityLabel}";
            try
            {
                _mediaPlayer.Source = MediaSource.CreateFromUri(resolved.Url);
                _mediaPlayer.Play();
            }
            catch { }
        });
    }

    private void SyncVideoAndLyrics()
    {
        if (_isClosing) return;
        var st = NowPlayingManager.Shared.CurrentState;
        double cur = st.GetAccurateTime();
        _timeTb.Text = $"{FormatTime(cur)} / {FormatTime(st.Duration)}";
        if (!_isSeeking)
        {
            _seekFrac = st.Duration > 0 ? Math.Clamp(cur / st.Duration, 0.0, 1.0) : 0.0;
            RenderSeekVisuals();
        }

        try
        {
            if (st.IsPlaying && _mediaPlayer.PlaybackSession.PlaybackState != MediaPlaybackState.Playing)
                _mediaPlayer.Play();
            else if (!st.IsPlaying && _mediaPlayer.PlaybackSession.PlaybackState == MediaPlaybackState.Playing)
                _mediaPlayer.Pause();

            double drift = Math.Abs(_mediaPlayer.PlaybackSession.Position.TotalSeconds - cur);
            if (drift > 0.75 && cur >= 0)
                _mediaPlayer.PlaybackSession.Position = TimeSpan.FromSeconds(cur);
        }
        catch { }

        if (_showLyrics)
        {
            var lines = LyricsManager.Shared.CurrentLrcLines;
            string current = "";
            for (int i = 0; i < lines.Count; i++)
            {
                if (lines[i].Timestamp <= cur + 0.15) current = lines[i].Text;
                else break;
            }
            _lyricOverlayTb.Text = current;
            _lyricPill.Visibility = string.IsNullOrWhiteSpace(current) ? Visibility.Collapsed : Visibility.Visible;
        }
    }

    private void UpdateSeekFromPointer(double x)
    {
        double w = Math.Max(1.0, _seekHost.ActualWidth);
        _seekFrac = Math.Clamp(x / w, 0.0, 1.0);
        RenderSeekVisuals();
    }

    private void RenderSeekVisuals()
    {
        double w = Math.Max(0.0, _seekHost.ActualWidth);
        double fillW = w * Math.Clamp(_seekFrac, 0.0, 1.0);
        _seekFill.Width = fillW;
        double thumbX = Math.Clamp(fillW - 5.0, 0.0, Math.Max(0.0, w - 10.0));
        _seekThumb.Margin = new Thickness(thumbX, 0, 0, 0);
    }

    private void CycleQuality()
    {
        int[] caps = [480, 720, 1080];
        int cur = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        int idx = Array.IndexOf(caps, cur);
        int next = caps[(idx + 1) % caps.Length];
        SettingsService.Shared.Update(d => d.HeroVideoMaxHeight = next, "heroVideoMaxHeight");
        UpdateQualityLabel();
        if (!string.IsNullOrWhiteSpace(_loadedVideoId))
            _ = LoadVideoAsync(_loadedVideoId);
        RevealHud();
    }

    private void UpdateQualityLabel()
    {
        int cap = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        _qualityBtn.Content = $"{cap}p";
    }

    private void CycleAspectMode()
    {
        _aspectMode = _aspectMode switch
        {
            AspectMode.Fill => AspectMode.Crop12,
            AspectMode.Crop12 => AspectMode.Crop14,
            AspectMode.Crop14 => AspectMode.Fit,
            _ => AspectMode.Fill
        };

        switch (_aspectMode)
        {
            case AspectMode.Fill:
                _playerEl.Stretch = Stretch.UniformToFill;
                _playerEl.RenderTransform = null;
                _cropBtn.Content = "Fill (Z)";
                break;
            case AspectMode.Crop12:
                _playerEl.Stretch = Stretch.UniformToFill;
                _playerEl.RenderTransformOrigin = new global::Windows.Foundation.Point(0.5, 0.5);
                _playerEl.RenderTransform = new ScaleTransform { ScaleX = 1.22, ScaleY = 1.22 };
                _cropBtn.Content = "Crop 1.2× (Z)";
                break;
            case AspectMode.Crop14:
                _playerEl.Stretch = Stretch.UniformToFill;
                _playerEl.RenderTransformOrigin = new global::Windows.Foundation.Point(0.5, 0.5);
                _playerEl.RenderTransform = new ScaleTransform { ScaleX = 1.38, ScaleY = 1.38 };
                _cropBtn.Content = "Crop 1.4× (Z)";
                break;
            case AspectMode.Fit:
                _playerEl.Stretch = Stretch.Uniform;
                _playerEl.RenderTransform = null;
                _cropBtn.Content = "Fit (Z)";
                break;
        }
        RevealHud();
    }

    private void ToggleLyricsOverlay()
    {
        _showLyrics = !_showLyrics;
        _lyricToggleBtn.Content = _showLyrics ? "Lyrics: On" : "Lyrics: Off";
        if (!_showLyrics) _lyricPill.Visibility = Visibility.Collapsed;
        RevealHud();
    }

    private void RevealHud()
    {
        _hud.Visibility = Visibility.Visible;
        _hudHideTimer?.Stop();
        _hudHideTimer?.Start();
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Escape) { SafeClose(); e.Handled = true; }
        else if (e.Key == VirtualKey.Z) { CycleAspectMode(); e.Handled = true; }
        else if (e.Key == VirtualKey.L) { ToggleLyricsOverlay(); e.Handled = true; }
        else if (e.Key == VirtualKey.Space) { NowPlayingManager.Shared.TogglePlayPause(); e.Handled = true; }
        else if (e.Key == VirtualKey.Left) { NowPlayingManager.Shared.Seek(Math.Max(0, NowPlayingManager.Shared.CurrentState.GetAccurateTime() - 5)); RevealHud(); e.Handled = true; }
        else if (e.Key == VirtualKey.Right) { NowPlayingManager.Shared.Seek(NowPlayingManager.Shared.CurrentState.GetAccurateTime() + 5); RevealHud(); e.Handled = true; }
    }

    private static string FormatTime(double sec)
    {
        if (sec < 0 || double.IsNaN(sec) || double.IsInfinity(sec)) sec = 0;
        var ts = TimeSpan.FromSeconds(sec);
        return $"{(int)ts.TotalMinutes}:{ts.Seconds:D2}";
    }
}
