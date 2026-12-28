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
/// - Smart black-bar crop cycle (Fill -> Crop 1.2x -> Crop 1.4x -> Fit) via button or Z key
/// - Auto-hiding glass HUD (mouse move reveals, hides after 3.5s idle)
/// - Optional single-line synced lyrics overlay (OFF by default, toggleable)
/// - Switch seamlessly to FullscreenLyricsStageWindow or Esc to exit
/// </summary>
public sealed class FullscreenVideoWindow : WindowEx
{
    public enum AspectMode { Fill, Crop12, Crop14, Fit }

    private static FullscreenVideoWindow? _instance;

    public static void ShowInstance()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new FullscreenVideoWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private readonly Grid _root = new();
    private readonly MediaPlayerElement _playerEl = new() { AreTransportControlsEnabled = false, Stretch = Stretch.UniformToFill };
    private readonly MediaPlayer _mediaPlayer = new() { IsMuted = true, AutoPlay = true };
    private readonly Border _hud = new();
    private readonly TextBlock _titleTb = new() { FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Colors.White) };
    private readonly TextBlock _metaTb = new() { FontSize = 11, Opacity = 0.72, Foreground = new SolidColorBrush(Colors.White) };
    private readonly TextBlock _timeTb = new() { FontSize = 11, Opacity = 0.8, Foreground = new SolidColorBrush(Colors.White), VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _lyricOverlayTb = new() { FontSize = 24, FontWeight = Microsoft.UI.Text.FontWeights.Bold, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Foreground = new SolidColorBrush(Colors.White) };
    private readonly Border _lyricPill = new();
    private readonly Button _cropBtn = new() { Content = "Fill (Z)", Padding = new Thickness(10, 4, 10, 4) };
    private readonly Button _lyricToggleBtn = new() { Content = "Lyrics: Off", Padding = new Thickness(10, 4, 10, 4) };
    private readonly Button _playBtn = new() { Content = "Pause", Padding = new Thickness(12, 4, 12, 4) };

    private AspectMode _aspectMode = AspectMode.Fill;
    private bool _showLyrics;
    private string _loadedVideoId = "";
    private DispatcherQueueTimer? _syncTimer;
    private DispatcherQueueTimer? _hudHideTimer;

    private FullscreenVideoWindow()
    {
        Title = "Mooziac — Video Stage";
        IsResizable = true;
        IsMaximizable = true;
        this.Maximize();

        _playerEl.SetMediaPlayer(_mediaPlayer);
        BuildUi();
        HookEvents();

        var st = NowPlayingManager.Shared.CurrentState;
        _titleTb.Text = string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title;
        if (!string.IsNullOrWhiteSpace(st.VideoId))
            _ = LoadVideoAsync(st.VideoId);
    }

    private void BuildUi()
    {
        _root.Background = new SolidColorBrush(Color.FromArgb(255, 0, 0, 0));
        _root.RequestedTheme = ElementTheme.Dark;
        _root.PointerMoved += (_, _) => RevealHud();
        _root.KeyDown += OnKeyDown;

        _root.Children.Add(_playerEl);

        // Optional single-line Apple Music-style lyric pill (OFF by default)
        _lyricPill.CornerRadius = new CornerRadius(14);
        _lyricPill.Background = new SolidColorBrush(Color.FromArgb(145, 0, 0, 0));
        _lyricPill.Padding = new Thickness(20, 8, 20, 8);
        _lyricPill.HorizontalAlignment = HorizontalAlignment.Center;
        _lyricPill.VerticalAlignment = VerticalAlignment.Bottom;
        _lyricPill.Margin = new Thickness(40, 0, 40, 104);
        _lyricPill.Visibility = Visibility.Collapsed;
        _lyricPill.Child = _lyricOverlayTb;
        _root.Children.Add(_lyricPill);

        // Auto-hiding bottom glass HUD
        _hud.CornerRadius = new CornerRadius(16);
        _hud.Background = new SolidColorBrush(Color.FromArgb(185, 14, 14, 18));
        _hud.BorderThickness = new Thickness(1);
        _hud.BorderBrush = new SolidColorBrush(Color.FromArgb(38, 255, 255, 255));
        _hud.Padding = new Thickness(18, 10, 18, 10);
        _hud.Margin = new Thickness(32, 0, 32, 24);
        _hud.VerticalAlignment = VerticalAlignment.Bottom;

        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(_titleTb);
        left.Children.Add(_metaTb);
        Grid.SetColumn(left, 0);

        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        _playBtn.Click += (_, _) => NowPlayingManager.Shared.TogglePlayPause();
        _cropBtn.Click += (_, _) => CycleAspectMode();
        _lyricToggleBtn.Click += (_, _) => ToggleLyricsOverlay();
        var stageBtn = new Button { Content = "Full Lyrics", Padding = new Thickness(10, 4, 10, 4) };
        stageBtn.Click += (_, _) => { FullscreenLyricsStageWindow.ShowInstance(); Close(); };
        var closeBtn = new Button { Content = "Close (Esc)", Padding = new Thickness(10, 4, 10, 4) };
        closeBtn.Click += (_, _) => Close();

        right.Children.Add(_timeTb);
        right.Children.Add(_playBtn);
        right.Children.Add(_cropBtn);
        right.Children.Add(_lyricToggleBtn);
        right.Children.Add(stageBtn);
        right.Children.Add(closeBtn);
        Grid.SetColumn(right, 1);

        grid.Children.Add(left);
        grid.Children.Add(right);
        _hud.Child = grid;
        _root.Children.Add(_hud);

        Content = _root;
    }

    private void HookEvents()
    {
        NowPlayingManager.Shared.StateChanged += st => DispatcherQueue?.TryEnqueue(() =>
        {
            _titleTb.Text = string.IsNullOrWhiteSpace(st.Title) ? "Not Playing" : st.Title;
            _playBtn.Content = st.IsPlaying ? "Pause" : "Play";
            _timeTb.Text = $"{FormatTime(st.CurrentTime)} / {FormatTime(st.Duration)}";
            if (!string.IsNullOrWhiteSpace(st.VideoId) && st.VideoId != _loadedVideoId)
                _ = LoadVideoAsync(st.VideoId);
        });

        _syncTimer = DispatcherQueue.CreateTimer();
        _syncTimer.Interval = TimeSpan.FromMilliseconds(350);
        _syncTimer.Tick += (_, _) => SyncVideoAndLyrics();
        _syncTimer.Start();

        _hudHideTimer = DispatcherQueue.CreateTimer();
        _hudHideTimer.Interval = TimeSpan.FromSeconds(3.5);
        _hudHideTimer.IsRepeating = false;
        _hudHideTimer.Tick += (_, _) => _hud.Visibility = Visibility.Collapsed;
        _hudHideTimer.Start();

        Closed += (_, _) =>
        {
            _syncTimer?.Stop();
            _hudHideTimer?.Stop();
            try { _mediaPlayer.Pause(); _mediaPlayer.Dispose(); } catch { }
        };
    }

    private async Task LoadVideoAsync(string videoId)
    {
        _loadedVideoId = videoId;
        int cap = SettingsService.Shared.Read(d => d.HeroVideoMaxHeight);
        DispatcherQueue?.TryEnqueue(() => _metaTb.Text = $"Resolving {cap}p video stream...");

        var resolved = await InnerTubeStreamProvider.Shared.ResolveVideoStreamAsync(videoId, cap);
        if (resolved is null || _loadedVideoId != videoId)
        {
            DispatcherQueue?.TryEnqueue(() => _metaTb.Text = "Video stream unavailable for this track");
            return;
        }

        DispatcherQueue?.TryEnqueue(() =>
        {
            _metaTb.Text = $"Zero-WebView MP4 · {resolved.Value.QualityLabel}";
            try
            {
                _mediaPlayer.Source = MediaSource.CreateFromUri(resolved.Value.Url);
                _mediaPlayer.Play();
            }
            catch { }
        });
    }

    private void SyncVideoAndLyrics()
    {
        var st = NowPlayingManager.Shared.CurrentState;
        try
        {
            if (st.IsPlaying && _mediaPlayer.PlaybackSession.PlaybackState != MediaPlaybackState.Playing)
                _mediaPlayer.Play();
            else if (!st.IsPlaying && _mediaPlayer.PlaybackSession.PlaybackState == MediaPlaybackState.Playing)
                _mediaPlayer.Pause();

            double drift = Math.Abs(_mediaPlayer.PlaybackSession.Position.TotalSeconds - st.CurrentTime);
            if (drift > 0.75 && st.CurrentTime >= 0)
                _mediaPlayer.PlaybackSession.Position = TimeSpan.FromSeconds(st.CurrentTime);
        }
        catch { }

        if (_showLyrics)
        {
            var lines = LyricsManager.Shared.CurrentLrcLines;
            string current = "";
            for (int i = 0; i < lines.Count; i++)
            {
                if (lines[i].Timestamp <= st.CurrentTime + 0.15) current = lines[i].Text;
                else break;
            }
            _lyricOverlayTb.Text = current;
            _lyricPill.Visibility = string.IsNullOrWhiteSpace(current) ? Visibility.Collapsed : Visibility.Visible;
        }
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
        if (e.Key == VirtualKey.Escape) { Close(); e.Handled = true; }
        else if (e.Key == VirtualKey.Z) { CycleAspectMode(); e.Handled = true; }
        else if (e.Key == VirtualKey.L) { ToggleLyricsOverlay(); e.Handled = true; }
        else if (e.Key == VirtualKey.Space) { NowPlayingManager.Shared.TogglePlayPause(); e.Handled = true; }
    }

    private static string FormatTime(double sec)
    {
        if (sec < 0 || double.IsNaN(sec) || double.IsInfinity(sec)) sec = 0;
        var ts = TimeSpan.FromSeconds(sec);
        return $"{(int)ts.TotalMinutes}:{ts.Seconds:D2}";
    }
}
