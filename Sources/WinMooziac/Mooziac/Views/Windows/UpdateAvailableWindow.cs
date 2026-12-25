using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Mooziac.Core.Services.UpdatesAndRatings;
using Mooziac.Services.System;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Scrollable update changelog prompt that transitions into a live download/verify/install
/// progress bar when the user clicks "Update Now" so the app never appears frozen.
/// Includes festive snowfall and a Santa cap perched on the Mooziac icon.
/// </summary>
public sealed class UpdateAvailableWindow : WindowEx
{
    private bool _decided;
    private bool _updating;
    private readonly string _newVersion;
    private TextBlock? _headerText;
    private TextBlock? _subText;
    private ScrollViewer? _notesScroller;
    private StackPanel? _progressPanel;
    private ProgressRing? _progressRing;
    private ProgressBar? _progressBar;
    private TextBlock? _progressLabel;
    private TextBlock? _progressPct;
    private Button? _laterBtn;
    private Button? _updateBtn;
    private Action<UpdateStage, string, double>? _statusHandler;
    private DispatcherTimer? _snowTimer;

    public event Action<bool>? DecisionMade;

    public UpdateAvailableWindow(string currentVersion, string newVersion, string releaseNotes)
    {
        _newVersion = newVersion;
        Title = "Mooziac Update";
        IsResizable = false;
        IsMaximizable = false;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
            p.IsAlwaysOnTop = true;

        AppWindow.Resize(new SizeInt32(560, 440));
        this.CenterOnScreen();

        Closed += (_, _) =>
        {
            _snowTimer?.Stop();
            _snowTimer = null;
            if (_statusHandler is not null)
                UpdateManager.Shared.StatusChanged -= _statusHandler;

            if (!_decided)
            {
                _decided = true;
                DecisionMade?.Invoke(false);
            }
        };

        Content = BuildUi(currentVersion, newVersion, releaseNotes);

        _statusHandler = (stage, text, progress) =>
        {
            DispatcherQueue?.TryEnqueue(() => ApplyStatus(stage, text, progress));
        };
        UpdateManager.Shared.StatusChanged += _statusHandler;
    }

    private UIElement BuildUi(string currentVersion, string newVersion, string releaseNotes)
    {
        var outer = new Grid();

        // Subtle, click-through snowfall canvas drifting gently behind content
        var snowCanvas = new Canvas { IsHitTestVisible = false, Opacity = 0.72 };
        outer.Children.Add(snowCanvas);
        StartSnowfall(snowCanvas);

        var root = new Grid
        {
            Padding = new Thickness(24),
            RowSpacing = 12
        };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        // Header row with Santa-capped Mooziac icon + Merry Christmas greeting
        var headerRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 12,
            VerticalAlignment = VerticalAlignment.Center
        };
        headerRow.Children.Add(BuildFestiveIcon());

        _headerText = new TextBlock
        {
            Text = $"Merry Christmas! New Update ({newVersion})",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center
        };
        headerRow.Children.Add(_headerText);
        Grid.SetRow(headerRow, 0);
        root.Children.Add(headerRow);

        _subText = new TextBlock
        {
            Text = $"You are currently running Mooziac {currentVersion}.\n\nHighlights:",
            FontSize = 13,
            Opacity = 0.85,
            TextWrapping = TextWrapping.Wrap
        };
        Grid.SetRow(_subText, 1);
        root.Children.Add(_subText);

        var notesText = new TextBlock
        {
            Text = UpdateReleaseLogic.FormatCompactReleaseNotes(releaseNotes),
            FontSize = 13,
            LineHeight = 20,
            TextWrapping = TextWrapping.Wrap,
            IsTextSelectionEnabled = true
        };
        _notesScroller = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = notesText,
            Padding = new Thickness(0, 0, 8, 0)
        };
        Grid.SetRow(_notesScroller, 2);
        root.Children.Add(_notesScroller);

        _progressPanel = new StackPanel
        {
            Spacing = 12,
            VerticalAlignment = VerticalAlignment.Center,
            Visibility = Visibility.Collapsed
        };
        var statusRow = new Grid { ColumnSpacing = 10 };
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _progressRing = new ProgressRing { IsActive = false, Width = 20, Height = 20 };
        _progressLabel = new TextBlock { Text = "Preparing download...", FontSize = 13.5, VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
        _progressPct = new TextBlock { Text = "0%", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Opacity = 0.8, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(_progressRing, 0);
        Grid.SetColumn(_progressLabel, 1);
        Grid.SetColumn(_progressPct, 2);
        statusRow.Children.Add(_progressRing);
        statusRow.Children.Add(_progressLabel);
        statusRow.Children.Add(_progressPct);

        _progressBar = new ProgressBar { Minimum = 0, Maximum = 100, Value = 0, Height = 8, CornerRadius = new CornerRadius(4) };
        _progressPanel.Children.Add(statusRow);
        _progressPanel.Children.Add(_progressBar);
        Grid.SetRow(_progressPanel, 2);
        root.Children.Add(_progressPanel);

        var actions = new Grid { ColumnSpacing = 8, Margin = new Thickness(0, 6, 0, 0) };
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var starBtn = new Button { Content = "Star on GitHub" };
        starBtn.Click += (_, _) => OpenUrl("https://github.com/shirkeharsh/mooziac");
        Grid.SetColumn(starBtn, 0);

        var coffeeBtn = new Button { Content = "Buy Me a Coffee" };
        coffeeBtn.Click += (_, _) => OpenUrl("https://buymeacoffee.com/shirkeharsh");
        Grid.SetColumn(coffeeBtn, 1);

        _laterBtn = new Button { Content = "Later" };
        _laterBtn.Click += (_, _) =>
        {
            if (_updating)
                Close();
            else
                Complete(false);
        };
        Grid.SetColumn(_laterBtn, 3);

        _updateBtn = new Button
        {
            Content = "Update Now",
            Style = Application.Current.Resources.TryGetValue("AccentButtonStyle", out var styleObj) && styleObj is Style s ? s : null
        };
        _updateBtn.Click += (_, _) => StartUpdate();
        Grid.SetColumn(_updateBtn, 4);

        actions.Children.Add(starBtn);
        actions.Children.Add(coffeeBtn);
        actions.Children.Add(_laterBtn);
        actions.Children.Add(_updateBtn);

        Grid.SetRow(actions, 3);
        root.Children.Add(actions);

        outer.Children.Add(root);
        return outer;
    }

    private static FrameworkElement BuildFestiveIcon()
    {
        var box = new Canvas { Width = 40, Height = 40 };
        var appImg = new Image
        {
            Width = 30,
            Height = 30,
            Source = new BitmapImage(new Uri("ms-appx:///Assets/MOOZIAC_transparent.png"))
        };
        Canvas.SetLeft(appImg, 2);
        Canvas.SetTop(appImg, 9);
        box.Children.Add(appImg);

        // Festive red Santa cap perched atop the Mooziac icon
        var hat = new Microsoft.UI.Xaml.Shapes.Path
        {
            Fill = new SolidColorBrush(Color.FromArgb(255, 229, 36, 51)),
            Data = new PathGeometry
            {
                Figures =
                {
                    new PathFigure
                    {
                        StartPoint = new Point(16, 12),
                        IsClosed = true,
                        Segments =
                        {
                            new QuadraticBezierSegment { Point1 = new Point(22, 1), Point2 = new Point(31, 4) },
                            new QuadraticBezierSegment { Point1 = new Point(36, 6), Point2 = new Point(35, 11) },
                            new LineSegment { Point = new Point(29, 13) }
                        }
                    }
                }
            }
        };
        box.Children.Add(hat);

        var brim = new Border
        {
            Width = 17,
            Height = 4.5,
            CornerRadius = new CornerRadius(2.5),
            Background = new SolidColorBrush(Colors.White)
        };
        Canvas.SetLeft(brim, 14);
        Canvas.SetTop(brim, 10.5);
        box.Children.Add(brim);

        var pom = new Ellipse
        {
            Width = 6,
            Height = 6,
            Fill = new SolidColorBrush(Colors.White)
        };
        Canvas.SetLeft(pom, 32);
        Canvas.SetTop(pom, 8.5);
        box.Children.Add(pom);

        return box;
    }

    private void StartSnowfall(Canvas canvas)
    {
        var rng = new Random();
        var flakes = new List<(Ellipse El, double X, double Y, double Vy, double Vx)>();
        for (int i = 0; i < 22; i++)
        {
            double size = 2.5 + rng.NextDouble() * 3.5;
            var el = new Ellipse
            {
                Width = size,
                Height = size,
                Fill = new SolidColorBrush(Color.FromArgb((byte)(70 + rng.Next(90)), 255, 255, 255))
            };
            double x = rng.NextDouble() * 560;
            double y = rng.NextDouble() * 440;
            Canvas.SetLeft(el, x);
            Canvas.SetTop(el, y);
            canvas.Children.Add(el);
            flakes.Add((el, x, y, 0.55 + rng.NextDouble() * 0.85, (rng.NextDouble() - 0.5) * 0.35));
        }

        _snowTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(33) };
        _snowTimer.Tick += (_, _) =>
        {
            double w = canvas.ActualWidth > 0 ? canvas.ActualWidth : 560;
            double h = canvas.ActualHeight > 0 ? canvas.ActualHeight : 440;
            for (int i = 0; i < flakes.Count; i++)
            {
                var f = flakes[i];
                double nx = f.X + f.Vx;
                double ny = f.Y + f.Vy;
                if (ny > h + 6) { ny = -6; nx = rng.NextDouble() * w; }
                if (nx < -6) nx = w + 6;
                if (nx > w + 6) nx = -6;
                Canvas.SetLeft(f.El, nx);
                Canvas.SetTop(f.El, ny);
                flakes[i] = (f.El, nx, ny, f.Vy, f.Vx);
            }
        };
        _snowTimer.Start();
    }

    private void StartUpdate()
    {
        if (_decided) return;
        _decided = true;
        _updating = true;

        if (_headerText is not null) _headerText.Text = $"Installing Mooziac {_newVersion}...";
        if (_subText is not null) _subText.Text = "Please keep this window open — Mooziac will restart automatically when finished.";
        if (_notesScroller is not null) _notesScroller.Visibility = Visibility.Collapsed;
        if (_progressPanel is not null) _progressPanel.Visibility = Visibility.Visible;
        if (_progressRing is not null) _progressRing.IsActive = true;
        if (_updateBtn is not null) { _updateBtn.IsEnabled = false; _updateBtn.Content = "Updating..."; }
        if (_laterBtn is not null) _laterBtn.Content = "Hide";

        AppWindow.Resize(new SizeInt32(520, 260));
        this.CenterOnScreen();

        DecisionMade?.Invoke(true);
    }

    private void ApplyStatus(UpdateStage stage, string text, double progress)
    {
        if (!_updating) return;
        int pct = Math.Clamp((int)Math.Round(progress * 100.0), 0, 100);
        if (_progressLabel is not null) _progressLabel.Text = text;
        if (_progressPct is not null) _progressPct.Text = $"{pct}%";
        if (_progressBar is not null)
        {
            _progressBar.IsIndeterminate = stage is UpdateStage.Checking or UpdateStage.Applying;
            _progressBar.Value = pct;
        }
        if (_progressRing is not null)
            _progressRing.IsActive = stage is UpdateStage.Checking or UpdateStage.Downloading or UpdateStage.Applying;

        if (stage == UpdateStage.Failed)
        {
            _updating = false;
            if (_headerText is not null) _headerText.Text = "Update Failed";
            if (_subText is not null) _subText.Text = "You can close this window and try again later.";
            if (_updateBtn is not null) { _updateBtn.IsEnabled = false; _updateBtn.Content = "Failed"; }
            if (_laterBtn is not null) _laterBtn.Content = "Close";
        }
    }

    private void Complete(bool updateNow)
    {
        if (_decided) return;
        _decided = true;
        DecisionMade?.Invoke(updateNow);
        Close();
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
