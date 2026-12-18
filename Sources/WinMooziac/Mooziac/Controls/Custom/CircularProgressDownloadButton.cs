using System.Numerics;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Services.UI;
using Windows.Foundation;
using Windows.UI;
using PathShape = Microsoft.UI.Xaml.Shapes.Path;

namespace Mooziac.Controls.Custom;

public enum CircularDownloadVisualState
{
    IdleDownload,
    Queued,
    Downloading,
    Completed,
    Unavailable
}

/// <summary>
/// Circular progress download button using Win2D CanvasControl for radial ring + stop square.
/// Mirrors CircularProgressDownloadButton.swift.
/// </summary>
public sealed class CircularProgressDownloadButton : Grid
{
    private readonly PathShape _iconPath = new();
    private Geometry? _downloadGeom;
    private Geometry? _checkGeom;
    private CanvasControl? _canvas;
    private readonly DispatcherTimer _spinTimer = new();
    private float _spinAngleRad;
    private CircularDownloadVisualState _state = CircularDownloadVisualState.IdleDownload;
    private double _progress;

    public event Action? Clicked;

    public CircularDownloadVisualState DownloadState
    {
        get => _state;
        set
        {
            var prev = _state;
            _state = value;
            UpdateVisuals();
            if (prev != CircularDownloadVisualState.Completed && value == CircularDownloadVisualState.Completed)
                AnimatePop();
        }
    }

    public double Progress
    {
        get => _progress;
        set
        {
            _progress = Math.Clamp(value, 0.0, 1.0);
            if (_state == CircularDownloadVisualState.Downloading)
                _canvas?.Invalidate();
        }
    }

    public CircularProgressDownloadButton()
    {
        Width = 18;
        Height = 18;
        Background = new SolidColorBrush(Colors.Transparent);

        _downloadGeom = AppIcons.ParseGeometry(AppIcons.DownloadCircle);
        _checkGeom = AppIcons.ParseGeometry(AppIcons.CheckmarkCircle);
        _iconPath.Width = 13.5;
        _iconPath.Height = 13.5;
        _iconPath.Stretch = Stretch.Uniform;
        _iconPath.Data = _downloadGeom;
        _iconPath.HorizontalAlignment = HorizontalAlignment.Center;
        _iconPath.VerticalAlignment = VerticalAlignment.Center;
        Children.Add(_iconPath);

        try
        {
            var canvas = new CanvasControl
            {
                Width = 18,
                Height = 18,
                Visibility = Visibility.Collapsed
            };
            canvas.Draw += OnCanvasDraw;
            _canvas = canvas;
            Children.Add(canvas);
        }
        catch (Exception ex)
        {
            Program.LogStartup($"CircularProgressDownloadButton Win2D fallback: {ex.Message}");
        }

        _spinTimer.Interval = TimeSpan.FromMilliseconds(33);
        _spinTimer.Tick += (_, _) =>
        {
            _spinAngleRad += 0.16f;
            if (_spinAngleRad > MathF.PI * 2f) _spinAngleRad -= MathF.PI * 2f;
            _canvas?.Invalidate();
        };

        PointerEntered += (_, _) =>
        {
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
            AnimateScale(1.16f, 150);
        };
        PointerExited += (_, _) =>
        {
            ProtectedCursor = null;
            AnimateScale(1.0f, 150);
        };
        PointerPressed += (_, _) => AnimateScale(0.85f, 80);
        PointerReleased += (_, _) => AnimateScale(1.12f, 120);
        Tapped += (_, e) =>
        {
            e.Handled = true;
            Clicked?.Invoke();
        };

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(UpdateVisuals);
        UpdateVisuals();
    }

    private void AnimateScale(float scale, int durationMs)
    {
        var visual = ElementCompositionPreview.GetElementVisual(this);
        visual.CenterPoint = new Vector3((float)(Width / 2.0), (float)(Height / 2.0), 0f);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f));
        var anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration = TimeSpan.FromMilliseconds(durationMs);
        anim.InsertKeyFrame(1.0f, new Vector3(scale, scale, 1.0f), ease);
        visual.StartAnimation("Scale", anim);
    }

    public void AnimatePop()
    {
        var visual = ElementCompositionPreview.GetElementVisual(this);
        visual.CenterPoint = new Vector3((float)(Width / 2.0), (float)(Height / 2.0), 0f);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f));
        var anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration = TimeSpan.FromMilliseconds(320);
        anim.InsertKeyFrame(0.0f, new Vector3(0.68f, 0.68f, 1.0f));
        anim.InsertKeyFrame(0.45f, new Vector3(1.16f, 1.16f, 1.0f), ease);
        anim.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);
        visual.StartAnimation("Scale", anim);
    }

    public void AnimateErrorShake()
    {
        ElementCompositionPreview.SetIsTranslationEnabled(this, true);
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var anim = visual.Compositor.CreateVector3KeyFrameAnimation();
        anim.Duration = TimeSpan.FromMilliseconds(320);
        anim.InsertKeyFrame(0.0f, Vector3.Zero);
        anim.InsertKeyFrame(0.15f, new Vector3(-3.5f, 0, 0));
        anim.InsertKeyFrame(0.35f, new Vector3(3.5f, 0, 0));
        anim.InsertKeyFrame(0.55f, new Vector3(-2.0f, 0, 0));
        anim.InsertKeyFrame(0.75f, new Vector3(2.0f, 0, 0));
        anim.InsertKeyFrame(1.0f, Vector3.Zero);
        visual.StartAnimation("Translation", anim);
    }

    public void UpdateVisuals()
    {
        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        switch (_state)
        {
            case CircularDownloadVisualState.IdleDownload:
                _spinTimer.Stop();
                if (_canvas is not null) _canvas.Visibility = Visibility.Collapsed;
                _iconPath.Visibility = Visibility.Visible;
                _iconPath.Data = _downloadGeom;
                _iconPath.Fill = new SolidColorBrush(palette.ButtonTintColor);
                Opacity = 0.88;
                break;

            case CircularDownloadVisualState.Queued:
                if (_canvas is not null)
                {
                    _iconPath.Visibility = Visibility.Collapsed;
                    _canvas.Visibility = Visibility.Visible;
                    _spinTimer.Start();
                    _canvas.Invalidate();
                }
                else
                {
                    _iconPath.Visibility = Visibility.Visible;
                    _iconPath.Data = _downloadGeom;
                    _iconPath.Fill = new SolidColorBrush(palette.AccentColor);
                }
                Opacity = 1.0;
                break;

            case CircularDownloadVisualState.Downloading:
                _spinTimer.Stop();
                if (_canvas is not null)
                {
                    _iconPath.Visibility = Visibility.Collapsed;
                    _canvas.Visibility = Visibility.Visible;
                    _canvas.Invalidate();
                }
                else
                {
                    _iconPath.Visibility = Visibility.Visible;
                    _iconPath.Data = _downloadGeom;
                    _iconPath.Fill = new SolidColorBrush(palette.AccentColor);
                }
                Opacity = 1.0;
                break;

            case CircularDownloadVisualState.Completed:
                _spinTimer.Stop();
                if (_canvas is not null) _canvas.Visibility = Visibility.Collapsed;
                _iconPath.Visibility = Visibility.Visible;
                _iconPath.Data = _checkGeom;
                _iconPath.Fill = new SolidColorBrush(Color.FromArgb(255, 50, 215, 75));
                Opacity = 1.0;
                break;

            case CircularDownloadVisualState.Unavailable:
                _spinTimer.Stop();
                if (_canvas is not null) _canvas.Visibility = Visibility.Collapsed;
                _iconPath.Visibility = Visibility.Visible;
                _iconPath.Data = _downloadGeom;
                _iconPath.Fill = new SolidColorBrush(palette.ButtonTintColor);
                Opacity = 0.35;
                break;
        }
    }

    private void OnCanvasDraw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        var ds = args.DrawingSession;
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        Color accent = p.Design == PlayerDesign.Adaptive ? p.AccentColor : p.PrimaryTextColor;

        float w = (float)sender.ActualWidth;
        float h = (float)sender.ActualHeight;
        var center = new Vector2(w / 2f, h / 2f);
        float radius = MathF.Max(4f, MathF.Min(w, h) / 2f - 3f);

        Color trackCol = Color.FromArgb(64, p.PrimaryTextColor.R, p.PrimaryTextColor.G, p.PrimaryTextColor.B);
        ds.DrawCircle(center, radius, trackCol, 1.8f);

        float startAngle;
        float sweepAngle;
        if (_state == CircularDownloadVisualState.Queued)
        {
            startAngle = _spinAngleRad;
            sweepAngle = MathF.PI * 0.7f;
        }
        else
        {
            startAngle = -MathF.PI / 2f;
            sweepAngle = (float)(Math.Clamp(_progress, 0.05, 1.0) * Math.PI * 2.0);
        }

        using (var pb = new CanvasPathBuilder(sender))
        {
            var startPt = new Vector2(
                center.X + radius * MathF.Cos(startAngle),
                center.Y + radius * MathF.Sin(startAngle));
            pb.BeginFigure(startPt);
            pb.AddArc(center, radius, radius, startAngle, sweepAngle);
            pb.EndFigure(CanvasFigureLoop.Open);
            using var geom = CanvasGeometry.CreatePath(pb);
            ds.DrawGeometry(geom, accent, 2.0f, new CanvasStrokeStyle
            {
                StartCap = CanvasCapStyle.Round,
                EndCap = CanvasCapStyle.Round
            });
        }

        if (_state == CircularDownloadVisualState.Downloading)
        {
            float sq = 4.6f;
            ds.FillRoundedRectangle(new Rect(center.X - sq / 2f, center.Y - sq / 2f, sq, sq), 1f, 1f, accent);
        }
    }
}
