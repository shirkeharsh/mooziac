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
    private Border? _progressPanel;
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
        IsMinimizable = false;
        ExtendsContentIntoTitleBar = true;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.IsAlwaysOnTop = true;
            p.IsMinimizable = false;
            p.IsMaximizable = false;
            p.IsResizable = false;
            p.SetBorderAndTitleBar(true, true);
        }

        if (AppWindowTitleBar.IsCustomizationSupported())
        {
            var titleBar = AppWindow.TitleBar;
            titleBar.ExtendsContentIntoTitleBar = true;
            titleBar.ButtonBackgroundColor = Colors.Transparent;
            titleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
        }

        try
        {
            string iconPath = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
            if (File.Exists(iconPath))
                AppWindow.SetIcon(iconPath);
        }
        catch { }

        this.SetWindowSize(600, 460);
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
        var snowCanvas = new Canvas { IsHitTestVisible = false, Opacity = 0.55 };
        outer.Children.Add(snowCanvas);
        StartSnowfall(snowCanvas);

        // Draggable transparent title-bar region across the top
        var titleDragBar = new Grid
        {
            Height = 32,
            VerticalAlignment = VerticalAlignment.Top,
            Background = new SolidColorBrush(Colors.Transparent)
        };
        titleDragBar.Children.Add(new TextBlock
        {
            Text = "Mooziac Update",
            FontSize = 12,
            Opacity = 0.72,
            Margin = new Thickness(16, 0, 0, 0),
            VerticalAlignment = VerticalAlignment.Center
        });
        outer.Children.Add(titleDragBar);
        SetTitleBar(titleDragBar);

        var root = new Grid
        {
            Padding = new Thickness(24, 40, 24, 20),
            RowSpacing = 12
        };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        // Header row with Santa-capped Mooziac icon + greeting/status
        var headerRow = new Grid { ColumnSpacing = 12, VerticalAlignment = VerticalAlignment.Center };
        headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        headerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var icon = BuildFestiveIcon();
        icon.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(icon, 0);
        headerRow.Children.Add(icon);

        _headerText = new TextBlock
        {
            Text = $"Merry Christmas! New Update ({newVersion})",
            FontSize = 19,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center
        };
        Grid.SetColumn(_headerText, 1);
        headerRow.Children.Add(_headerText);
        Grid.SetRow(headerRow, 0);
        root.Children.Add(headerRow);

        _subText = new TextBlock
        {
            Text = $"You are currently running Mooziac {currentVersion}.\n\nHighlights:",
            FontSize = 13,
            LineHeight = 19,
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

        var progressContent = new StackPanel { Spacing = 12 };
        var statusRow = new Grid { ColumnSpacing = 10 };
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _progressRing = new ProgressRing { IsActive = false, Width = 20, Height = 20, VerticalAlignment = VerticalAlignment.Center };
        _progressLabel = new TextBlock
        {
            Text = "Preparing download...",
            FontSize = 13.5,
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.Wrap
        };
        _progressPct = new TextBlock
        {
            Text = "0%",
            FontSize = 13,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            MinWidth = 42,
            TextAlignment = TextAlignment.Right,
            Opacity = 0.88,
            VerticalAlignment = VerticalAlignment.Center
        };
        Grid.SetColumn(_progressRing, 0);
        Grid.SetColumn(_progressLabel, 1);
        Grid.SetColumn(_progressPct, 2);
        statusRow.Children.Add(_progressRing);
        statusRow.Children.Add(_progressLabel);
        statusRow.Children.Add(_progressPct);

        _progressBar = new ProgressBar
        {
            Minimum = 0,
            Maximum = 100,
            Value = 0,
            Height = 8,
            CornerRadius = new CornerRadius(4),
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        progressContent.Children.Add(statusRow);
        progressContent.Children.Add(_progressBar);

        _progressPanel = new Border
        {
            Child = progressContent,
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(16, 14, 16, 14),
            Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(34, 255, 255, 255)),
            BorderThickness = new Thickness(1),
            VerticalAlignment = VerticalAlignment.Center,
            Visibility = Visibility.Collapsed
        };
        Grid.SetRow(_progressPanel, 2);
        root.Children.Add(_progressPanel);

        var actions = new Grid { ColumnSpacing = 8, Margin = new Thickness(0, 6, 0, 0) };
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 12 });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        actions.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var starBtn = new Button { Content = "Star on GitHub", Padding = new Thickness(12, 6, 12, 6), VerticalAlignment = VerticalAlignment.Center };
        starBtn.Click += (_, _) => OpenUrl("https://github.com/shirkeharsh/mooziac");
        Grid.SetColumn(starBtn, 0);

        _laterBtn = new Button { Content = "Later", MinWidth = 68, Padding = new Thickness(14, 6, 14, 6), VerticalAlignment = VerticalAlignment.Center };
        _laterBtn.Click += (_, _) =>
        {
            if (_updating)
                Close();
            else
                Complete(false);
        };
        Grid.SetColumn(_laterBtn, 2);

        _updateBtn = new Button
        {
            Content = "Update Now",
            MinWidth = 96,
            Padding = new Thickness(14, 6, 14, 6),
            VerticalAlignment = VerticalAlignment.Center,
            Style = Application.Current.Resources.TryGetValue("AccentButtonStyle", out var styleObj) && styleObj is Style s ? s : null
        };
        _updateBtn.Click += (_, _) => StartUpdate();
        Grid.SetColumn(_updateBtn, 3);

        actions.Children.Add(starBtn);
        actions.Children.Add(_laterBtn);
        actions.Children.Add(_updateBtn);

        Grid.SetRow(actions, 3);
        root.Children.Add(actions);

        outer.Children.Add(root);
        return outer;
    }

    private static FrameworkElement BuildFestiveIcon() => new Image
    {
        Width = 42,
        Height = 42,
        Stretch = Stretch.Uniform,
        Source = new BitmapImage(new Uri("ms-appx:///Assets/MOOZIAC_transparent.png"))
    };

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
            double x = rng.NextDouble() * 600;
            double y = rng.NextDouble() * 460;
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

        this.SetWindowSize(580, 310);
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
