using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.UI;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Bento-grid 360x380 Support & Rating modal matching RatingPromptWindowController.swift.
/// </summary>
public sealed class RatingPromptWindow : WindowEx
{
    public event Action? Dismissed;

    public RatingPromptWindow()
    {
        Title = "Mooziac";
        IsResizable = false;
        IsMaximizable = false;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
            p.IsAlwaysOnTop = true;

        AppWindow.Resize(new SizeInt32(360, 380));
        this.CenterOnScreen();

        Content = BuildUi();
    }

    private UIElement BuildUi()
    {
        var root = new StackPanel
        {
            Padding = new Thickness(20),
            Spacing = 12,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center
        };

        root.Children.Add(new Image
        {
            Width = 56,
            Height = 56,
            Source = AppArtworkHelper.GetDefaultAssetImageSource(),
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new TextBlock
        {
            Text = "Enjoying Mooziac?",
            FontSize = 17,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new TextBlock
        {
            Text = "Mooziac is free & open-source. If you're loving the tunes, here are ways to support the journey!",
            FontSize = 11.5,
            Opacity = 0.78,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        var bento = new Grid { ColumnSpacing = 10, RowSpacing = 10 };
        bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bento.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        bento.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var starCard = MakeBentoCard("★ Star on GitHub", "Give the repo a star", Color.FromArgb(40, 31, 153, 255), () =>
            OpenUrl("https://github.com/shirkeharsh/mooziac-windows-port"));
        Grid.SetColumn(starCard, 0);
        Grid.SetRow(starCard, 0);
        bento.Children.Add(starCard);

        var reportCard = MakeBentoCard("💬 Feedback", "Open a GitHub issue", Color.FromArgb(40, 140, 100, 255), () =>
            OpenUrl("https://github.com/shirkeharsh/mooziac-windows-port/issues"));
        Grid.SetColumn(reportCard, 1);
        Grid.SetRow(reportCard, 0);
        bento.Children.Add(reportCard);

        root.Children.Add(bento);

        var dismiss = new Button
        {
            Content = "Maybe Later",
            HorizontalAlignment = HorizontalAlignment.Stretch,
            CornerRadius = new CornerRadius(10)
        };
        dismiss.Click += (_, _) =>
        {
            Dismissed?.Invoke();
            Close();
        };
        root.Children.Add(dismiss);

        return root;
    }

    private static Button MakeBentoCard(string title, string sub, Color tint, Action onClick)
    {
        var btn = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Height = 84,
            CornerRadius = new CornerRadius(14),
            Background = new SolidColorBrush(tint),
            Content = new StackPanel
            {
                Spacing = 4,
                Children =
                {
                    new TextBlock { Text = title, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold },
                    new TextBlock { Text = sub, FontSize = 10.5, Opacity = 0.78, TextWrapping = TextWrapping.Wrap }
                }
            }
        };
        btn.Click += (_, _) => onClick();
        return btn;
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
