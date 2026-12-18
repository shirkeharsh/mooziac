using System.Diagnostics;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.UpdatesAndRatings;
using Windows.Graphics;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Scrollable update changelog prompt matching UpdateManager.swift on macOS.
/// </summary>
public sealed class UpdateAvailableWindow : WindowEx
{
    private bool _decided;
    public event Action<bool>? DecisionMade;

    public UpdateAvailableWindow(string currentVersion, string newVersion, string releaseNotes)
    {
        Title = "Mooziac Update";
        IsResizable = false;
        IsMaximizable = false;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
            p.IsAlwaysOnTop = true;

        AppWindow.Resize(new SizeInt32(560, 420));
        this.CenterOnScreen();

        Closed += (_, _) =>
        {
            if (!_decided)
            {
                _decided = true;
                DecisionMade?.Invoke(false);
            }
        };

        Content = BuildUi(currentVersion, newVersion, releaseNotes);
    }

    private UIElement BuildUi(string currentVersion, string newVersion, string releaseNotes)
    {
        var root = new Grid
        {
            Padding = new Thickness(24),
            RowSpacing = 12
        };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = new TextBlock
        {
            Text = $"New Update Available ({newVersion})",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            TextWrapping = TextWrapping.Wrap
        };
        Grid.SetRow(header, 0);
        root.Children.Add(header);

        var sub = new TextBlock
        {
            Text = $"You are currently running Mooziac {currentVersion}.\n\nHighlights:",
            FontSize = 13,
            Opacity = 0.85,
            TextWrapping = TextWrapping.Wrap
        };
        Grid.SetRow(sub, 1);
        root.Children.Add(sub);

        var notesText = new TextBlock
        {
            Text = UpdateReleaseLogic.FormatCompactReleaseNotes(releaseNotes),
            FontSize = 13,
            LineHeight = 20,
            TextWrapping = TextWrapping.Wrap,
            IsTextSelectionEnabled = true
        };
        var scroller = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = notesText,
            Padding = new Thickness(0, 0, 8, 0)
        };
        Grid.SetRow(scroller, 2);
        root.Children.Add(scroller);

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

        var laterBtn = new Button { Content = "Later" };
        laterBtn.Click += (_, _) => Complete(false);
        Grid.SetColumn(laterBtn, 3);

        var updateBtn = new Button
        {
            Content = "Update Now",
            Style = Application.Current.Resources.TryGetValue("AccentButtonStyle", out var styleObj) && styleObj is Style s ? s : null
        };
        updateBtn.Click += (_, _) => Complete(true);
        Grid.SetColumn(updateBtn, 4);

        actions.Children.Add(starBtn);
        actions.Children.Add(coffeeBtn);
        actions.Children.Add(laterBtn);
        actions.Children.Add(updateBtn);

        Grid.SetRow(actions, 3);
        root.Children.Add(actions);

        return root;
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
