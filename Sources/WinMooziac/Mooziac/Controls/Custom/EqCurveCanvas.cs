using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Mooziac.Services.Audio;
using Mooziac.Services.UI;
using Windows.Foundation;
using Windows.UI;
using PathShape = Microsoft.UI.Xaml.Shapes.Path;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Interactive 10-band frequency-response curve canvas mirroring macOS EqPlot in
/// LiquidGlassDockWindowController.swift. Renders smooth curve across 31 Hz - 16 kHz,
/// ±12 dB reference lines, translucent gradient fill, and live band nodes.
/// Derives from Grid (WinUI Border is sealed).
/// </summary>
public sealed class EqCurveCanvas : Grid
{
    private readonly Canvas _canvas = new();
    private readonly PathShape _curveStroke = new();
    private readonly PathShape _curveFill = new();
    private readonly List<Ellipse> _dots = [];

    public EqCurveCanvas()
    {
        Height = 96;
        _canvas.Background = new SolidColorBrush(Colors.Transparent);
        Children.Add(_canvas);

        _curveFill.StrokeThickness = 0;
        _curveStroke.StrokeThickness = 2.0;
        _curveStroke.StrokeLineJoin = PenLineJoin.Round;

        SizeChanged += (_, _) => Redraw();
        EqualizerEngine.Shared.Changed += () => DispatcherQueue?.TryEnqueue(Redraw);
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(Redraw);
    }

    public void Redraw()
    {
        double w = ActualWidth;
        double h = ActualHeight;
        if (w < 40 || h < 24) return;

        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        float[] gains = EqualizerEngine.Shared.GetGains();

        _canvas.Children.Clear();
        _dots.Clear();

        // Subtle horizontal dB gridlines (+12 / 0 / -12)
        foreach (double frac in new[] { 0.15, 0.5, 0.85 })
        {
            var line = new Line
            {
                X1 = 0,
                X2 = w,
                Y1 = h * frac,
                Y2 = h * frac,
                Stroke = new SolidColorBrush(Color.FromArgb(frac == 0.5 ? (byte)55 : (byte)22, 255, 255, 255)),
                StrokeThickness = 1
            };
            _canvas.Children.Add(line);
        }

        double padX = 10;
        double usableW = w - padX * 2;
        var pts = new Point[EqualizerEngine.BandCount];
        for (int i = 0; i < EqualizerEngine.BandCount; i++)
        {
            double x = padX + usableW * i / (EqualizerEngine.BandCount - 1);
            double norm = 0.5 - (gains[i] / EqualizerEngine.MaxDb) * 0.35;
            pts[i] = new Point(x, Math.Clamp(h * norm, 6, h - 6));
        }

        // Smooth Catmull-Rom-inspired bezier curve through band points
        var strokeFig = new PathFigure { StartPoint = pts[0], IsClosed = false };
        var fillFig = new PathFigure { StartPoint = new Point(pts[0].X, h), IsClosed = true };
        fillFig.Segments.Add(new LineSegment { Point = pts[0] });

        for (int i = 0; i < pts.Length - 1; i++)
        {
            double midX = (pts[i].X + pts[i + 1].X) * 0.5;
            var seg = new BezierSegment
            {
                Point1 = new Point(midX, pts[i].Y),
                Point2 = new Point(midX, pts[i + 1].Y),
                Point3 = pts[i + 1]
            };
            strokeFig.Segments.Add(seg);
            fillFig.Segments.Add(new BezierSegment
            {
                Point1 = new Point(midX, pts[i].Y),
                Point2 = new Point(midX, pts[i + 1].Y),
                Point3 = pts[i + 1]
            });
        }
        fillFig.Segments.Add(new LineSegment { Point = new Point(pts[^1].X, h) });

        var grad = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        grad.GradientStops.Add(new GradientStop { Color = Color.FromArgb(95, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B), Offset = 0.0 });
        grad.GradientStops.Add(new GradientStop { Color = Color.FromArgb(8, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B), Offset = 1.0 });

        _curveFill.Data = new PathGeometry { Figures = { fillFig } };
        _curveFill.Fill = grad;
        _curveStroke.Data = new PathGeometry { Figures = { strokeFig } };
        _curveStroke.Stroke = new SolidColorBrush(p.AccentColor);

        _canvas.Children.Add(_curveFill);
        _canvas.Children.Add(_curveStroke);

        foreach (var pt in pts)
        {
            var dot = new Ellipse
            {
                Width = 7,
                Height = 7,
                Fill = new SolidColorBrush(p.AccentColor),
                Stroke = new SolidColorBrush(Color.FromArgb(220, 0, 0, 0)),
                StrokeThickness = 1.5
            };
            Canvas.SetLeft(dot, pt.X - 3.5);
            Canvas.SetTop(dot, pt.Y - 3.5);
            _dots.Add(dot);
            _canvas.Children.Add(dot);
        }
    }
}
