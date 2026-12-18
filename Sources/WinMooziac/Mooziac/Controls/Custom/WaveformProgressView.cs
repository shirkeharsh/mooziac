using System.Numerics;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Services.UI;
using Windows.Foundation;
using Windows.UI;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Win2D 60+ FPS interactive waveform scrubber supporting all 4 ProgressStyles
/// (32-bar Waveform, NeonGlow capsule, 24-dot CyberDots matrix, MinimalLine) + hover thumb.
/// Mirrors WaveformProgressView.swift.
/// </summary>
public sealed class WaveformProgressView : Grid
{
    private static readonly double[] BaseHeights =
    [
        0.35, 0.55, 0.85, 0.45, 0.70, 0.95, 0.60, 0.40,
        0.75, 0.90, 0.50, 0.30, 0.65, 0.85, 1.00, 0.70,
        0.45, 0.80, 0.60, 0.40, 0.75, 0.95, 0.55, 0.35,
        0.65, 0.85, 0.50, 0.75, 0.90, 0.45, 0.60, 0.40
    ];

    private CanvasControl? _canvas;
    private readonly Border _fallbackTrack = new();
    private readonly Border _fallbackFill = new();
    private readonly Border _thumb = new();
    private readonly DispatcherTimer _waveTimer = new();

    private double _progress;
    private double _hoverRatio;
    private double _wavePhase;
    private bool _isPlaying;
    private bool _isHovering;
    private bool _isScrubbing;

    public event Action<double>? SeekRequested;

    public double Duration { get; set; }

    public double Progress
    {
        get => _progress;
        set
        {
            _progress = Math.Clamp(value, 0.0, 1.0);
            if (!_isScrubbing)
            {
                UpdateThumbPosition();
                InvalidateVisuals();
            }
        }
    }

    public bool IsPlaying
    {
        get => _isPlaying;
        set
        {
            if (_isPlaying == value) return;
            _isPlaying = value;
            UpdateTimerState();
        }
    }

    public Color? CustomAccentColor { get; set; }
    public Color? CustomUnplayedColor { get; set; }

    public WaveformProgressView()
    {
        Height = 14;
        Background = new SolidColorBrush(Colors.Transparent);

        try
        {
            var canvas = new CanvasControl
            {
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch
            };
            canvas.Draw += OnCanvasDraw;
            _canvas = canvas;
            Children.Add(canvas);
        }
        catch (Exception ex)
        {
            Program.LogStartup($"WaveformProgressView Win2D fallback: {ex.Message}");
            _fallbackTrack.Height = 4;
            _fallbackTrack.CornerRadius = new CornerRadius(2);
            _fallbackTrack.VerticalAlignment = VerticalAlignment.Center;
            _fallbackTrack.Background = new SolidColorBrush(Color.FromArgb(70, 255, 255, 255));
            _fallbackTrack.IsHitTestVisible = false;

            _fallbackFill.Height = 4;
            _fallbackFill.Width = 0;
            _fallbackFill.HorizontalAlignment = HorizontalAlignment.Left;
            _fallbackFill.CornerRadius = new CornerRadius(2);
            _fallbackFill.Background = new SolidColorBrush(Color.FromArgb(255, 102, 184, 255));
            _fallbackTrack.Child = _fallbackFill;
            Children.Add(_fallbackTrack);
        }

        _thumb.Width = 9;
        _thumb.Height = 9;
        _thumb.CornerRadius = new CornerRadius(4.5);
        _thumb.Background = new SolidColorBrush(Colors.White);
        _thumb.HorizontalAlignment = HorizontalAlignment.Left;
        _thumb.VerticalAlignment = VerticalAlignment.Center;
        _thumb.Opacity = 0.0;
        _thumb.IsHitTestVisible = false;
        Children.Add(_thumb);

        _waveTimer.Interval = TimeSpan.FromMilliseconds(200);
        _waveTimer.Tick += (_, _) =>
        {
            if (!_isPlaying || Visibility != Visibility.Visible)
            {
                _waveTimer.Stop();
                return;
            }
            _wavePhase += 0.3;
            InvalidateVisuals();
        };

        PointerEntered += OnPointerEntered;
        PointerExited += OnPointerExited;
        PointerMoved += OnPointerMoved;
        PointerPressed += OnPointerPressed;
        PointerReleased += OnPointerReleased;
        PointerCaptureLost += (_, _) => EndScrub(commit: false);
        SizeChanged += (_, _) => UpdateThumbPosition();
        Loaded += (_, _) => UpdateTimerState();
        Unloaded += (_, _) => _waveTimer.Stop();

        UiActivity.Changed += UpdateTimerState;
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(InvalidateVisuals);
        ArtworkThemeManager.Shared.ProgressStyleChanged += _ => DispatcherQueue?.TryEnqueue(() =>
        {
            UpdateThumbVisibility();
            InvalidateVisuals();
        });
    }

    public void InvalidateVisuals()
    {
        if (_canvas is not null)
        {
            _canvas.Invalidate();
        }
        else
        {
            UpdateThumbPosition();
        }
    }

    private void UpdateTimerState()
    {
        if (_isPlaying && _canvas is not null && !UiActivity.IsSuspended) _waveTimer.Start();
        else _waveTimer.Stop();
        InvalidateVisuals();
    }

    private void UpdateThumbVisibility()
    {
        var style = ArtworkThemeManager.Shared.CurrentProgressStyle;
        bool hideThumb = style is ProgressStyle.NeonGlow or ProgressStyle.CyberDots;
        _thumb.Visibility = hideThumb ? Visibility.Collapsed : Visibility.Visible;
    }

    private void UpdateThumbPosition()
    {
        double w = ActualWidth;
        if (w <= 0) return;
        double ratio = _isScrubbing ? _hoverRatio : _progress;
        if (_canvas is null)
        {
            var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
            _fallbackFill.Background = new SolidColorBrush(CustomAccentColor ?? palette.AccentColor);
            _fallbackFill.Width = Math.Max(0.0, ratio * w);
        }
        double x = Math.Clamp(ratio * w - 4.5, 0.0, Math.Max(0.0, w - 9.0));
        _thumb.Margin = new Thickness(x, 0, 0, 0);
    }

    private void OnPointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _isHovering = true;
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        var style = ArtworkThemeManager.Shared.CurrentProgressStyle;
        if (style is not (ProgressStyle.NeonGlow or ProgressStyle.CyberDots))
            _thumb.Opacity = 1.0;
    }

    private void OnPointerExited(object sender, PointerRoutedEventArgs e)
    {
        _isHovering = false;
        ProtectedCursor = null;
        if (!_isScrubbing)
            _thumb.Opacity = 0.0;
    }

    private void OnPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        double w = ActualWidth;
        if (w <= 0) return;
        var pos = e.GetCurrentPoint(this).Position;
        _hoverRatio = Math.Clamp(pos.X / w, 0.0, 1.0);
        if (_isScrubbing)
        {
            _progress = _hoverRatio;
            UpdateThumbPosition();
            InvalidateVisuals();
        }
    }

    private void OnPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        _isScrubbing = true;
        CapturePointer(e.Pointer);
        double w = Math.Max(1.0, ActualWidth);
        _hoverRatio = Math.Clamp(e.GetCurrentPoint(this).Position.X / w, 0.0, 1.0);
        _progress = _hoverRatio;
        UpdateThumbPosition();
        InvalidateVisuals();
    }

    private void OnPointerReleased(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        double w = Math.Max(1.0, ActualWidth);
        _hoverRatio = Math.Clamp(e.GetCurrentPoint(this).Position.X / w, 0.0, 1.0);
        EndScrub(commit: true);
        ReleasePointerCapture(e.Pointer);
    }

    private void EndScrub(bool commit)
    {
        if (!_isScrubbing) return;
        _isScrubbing = false;
        if (!_isHovering) _thumb.Opacity = 0.0;
        if (commit)
            SeekRequested?.Invoke(_hoverRatio);
    }

    private void OnCanvasDraw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        var ds = args.DrawingSession;
        float w = (float)sender.ActualWidth;
        float h = (float)sender.ActualHeight;
        if (w <= 0 || h <= 0) return;

        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        Color accent = CustomAccentColor ?? palette.AccentColor;
        Color unplayed = CustomUnplayedColor ?? palette.UnplayedBarColor;
        var style = ArtworkThemeManager.Shared.CurrentProgressStyle;
        double activeRatio = _isScrubbing ? _hoverRatio : _progress;

        switch (style)
        {
            case ProgressStyle.Waveform:
            {
                int count = BaseHeights.Length;
                float spacing = 2f;
                float availW = w - (count - 1) * spacing;
                float barW = MathF.Max(2f, availW / count);
                Color litColor = Color.FromArgb(
                    accent.A,
                    (byte)Math.Min(255, accent.R + 18),
                    (byte)Math.Min(255, accent.G + 18),
                    (byte)Math.Min(255, accent.B + 18));

                for (int i = 0; i < count; i++)
                {
                    double dyH = BaseHeights[i];
                    if (_isPlaying)
                        dyH = Math.Clamp(dyH + Math.Sin(_wavePhase + i * 0.4) * 0.12, 0.20, 1.0);

                    float barH = MathF.Max(3f, h * (float)dyH);
                    float x = i * (barW + spacing);
                    float y = (h - barH) / 2f;
                    bool isActive = ((x + barW) / w) <= activeRatio;
                    ds.FillRoundedRectangle(new Rect(x, y, barW, barH), barW / 2f, barW / 2f, isActive ? litColor : unplayed);
                }
                break;
            }

            case ProgressStyle.NeonGlow:
            {
                float trackH = 4.5f;
                float y = (h - trackH) / 2f;
                var bgCol = Color.FromArgb(90, unplayed.R, unplayed.G, unplayed.B);
                ds.FillRoundedRectangle(new Rect(0, y, w, trackH), trackH / 2f, trackH / 2f, bgCol);

                if (activeRatio > 0)
                {
                    float activeW = MathF.Max(trackH, w * (float)activeRatio);
                    var glowCol = Color.FromArgb(140, accent.R, accent.G, accent.B);
                    ds.FillRoundedRectangle(new Rect(0, y - 1.5f, activeW, trackH + 3f), trackH, trackH, glowCol);
                    ds.FillRoundedRectangle(new Rect(0, y, activeW, trackH), trackH / 2f, trackH / 2f, accent);
                    ds.FillRoundedRectangle(new Rect(1, (h - 2.5f) / 2f, MathF.Max(2.5f, activeW - 2f), 2.5f), 1.25f, 1.25f, Colors.White);

                    float headR = 4.5f;
                    float headX = Math.Clamp(activeW, headR, w - headR);
                    ds.FillCircle(new Vector2(headX, h / 2f), headR + 1.5f, glowCol);
                    ds.FillCircle(new Vector2(headX, h / 2f), headR, Colors.White);
                }
                break;
            }

            case ProgressStyle.CyberDots:
            {
                const int nodeCount = 24;
                float spacing = w / nodeCount;
                float cy = h / 2f;
                for (int i = 0; i < nodeCount; i++)
                {
                    float cx = (i + 0.5f) * spacing;
                    bool isActive = ((double)i / (nodeCount - 1)) <= activeRatio;
                    float r = 3.0f;
                    if (isActive && _isPlaying)
                        r = Math.Clamp(3.0f + (float)(Math.Sin(_wavePhase + i * 0.5) * 0.8), 2.5f, 4.5f);
                    ds.FillCircle(new Vector2(cx, cy), r, isActive ? accent : unplayed);
                }
                break;
            }

            case ProgressStyle.MinimalLine:
            {
                float trackH = 2.5f;
                float y = (h - trackH) / 2f;
                var bgCol = Color.FromArgb(90, unplayed.R, unplayed.G, unplayed.B);
                ds.FillRoundedRectangle(new Rect(0, y, w, trackH), 1.25f, 1.25f, bgCol);
                if (activeRatio > 0)
                {
                    float activeW = MathF.Max(2.5f, w * (float)activeRatio);
                    ds.FillRoundedRectangle(new Rect(0, y, activeW, trackH), 1.25f, 1.25f, accent);
                }
                break;
            }
        }
    }
}
