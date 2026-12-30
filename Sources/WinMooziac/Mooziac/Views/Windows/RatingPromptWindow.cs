using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.UpdatesAndRatings;
using Mooziac.Services.System;
using Mooziac.Services.UI;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Clean dark bento Support &amp; Rating modal with generous spacing and zero clipping at any DPI.
/// </summary>
public sealed class RatingPromptWindow : WindowEx
{
    public event Action? Dismissed;

    public RatingPromptWindow()
    {
        Title = "Mooziac";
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
            p.SetBorderAndTitleBar(true, false);
        }

        this.SetWindowSize(400, 490);
        this.CenterOnScreen();

        Content = BuildUi();
        UiCursorHelper.InstallAutoHandCursor(Content as UIElement);
    }

    private UIElement BuildUi()
    {
        var outer = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(228, 18, 16, 26)),
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(0)
        };

        var root = new StackPanel
        {
            Padding = new Thickness(22, 30, 22, 20),
            Spacing = 14,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center
        };

        root.Children.Add(new Image
        {
            Width = 54,
            Height = 54,
            Source = AppArtworkHelper.GetDefaultAssetImageSource(),
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new StackPanel
        {
            Spacing = 4,
            Children =
            {
                new TextBlock
                {
                    Text = "Enjoying Mooziac?",
                    FontSize = 18,
                    FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                    Foreground = new SolidColorBrush(Colors.White),
                    HorizontalAlignment = HorizontalAlignment.Center
                },
                new TextBlock
                {
                    Text = "Free & open-source music for Windows. Ways to support the project:",
                    FontSize = 12,
                    Foreground = new SolidColorBrush(Color.FromArgb(190, 255, 255, 255)),
                    TextWrapping = TextWrapping.Wrap,
                    TextAlignment = TextAlignment.Center,
                    HorizontalAlignment = HorizontalAlignment.Center
                }
            }
        });

        var bento = new Grid { ColumnSpacing = 10, RowSpacing = 10 };
        bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bento.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bento.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        bento.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var coffeeCard = MakeBentoCard(
            "☕", "Buy Me a Coffee", "Support development",
            Color.FromArgb(46, 255, 196, 61),
            Color.FromArgb(90, 255, 196, 61),
            () => { RatingPromptManager.Shared.Logic.MarkInteracted(); OpenUrl("https://buymeacoffee.com/shirkeharsh"); });
        Grid.SetColumn(coffeeCard, 0);
        Grid.SetRow(coffeeCard, 0);
        bento.Children.Add(coffeeCard);

        var starCard = MakeBentoCard(
            "★", "Star on GitHub", "Help others discover it",
            Color.FromArgb(44, 56, 160, 255),
            Color.FromArgb(90, 56, 160, 255),
            () => { RatingPromptManager.Shared.Logic.MarkInteracted(); OpenUrl("https://github.com/shirkeharsh/mooziac"); });
        Grid.SetColumn(starCard, 1);
        Grid.SetRow(starCard, 0);
        bento.Children.Add(starCard);

        var feedbackCard = MakeBentoCard(
            "💬", "Send Feedback", "Report a bug or idea",
            Color.FromArgb(44, 156, 108, 255),
            Color.FromArgb(90, 156, 108, 255),
            () => { RatingPromptManager.Shared.Logic.MarkInteracted(); OpenUrl("https://github.com/shirkeharsh/mooziac/issues"); });
        Grid.SetColumn(feedbackCard, 0);
        Grid.SetRow(feedbackCard, 1);
        bento.Children.Add(feedbackCard);

        var discordCard = MakeBentoCard(
            "🎧", "Join Discord", "Updates & community",
            Color.FromArgb(46, 88, 101, 242),
            Color.FromArgb(96, 88, 101, 242),
            () => { RatingPromptManager.Shared.Logic.MarkInteracted(); _ = DiscordInviteService.Shared.OpenInviteAsync(); });
        Grid.SetColumn(discordCard, 1);
        Grid.SetRow(discordCard, 1);
        bento.Children.Add(discordCard);

        root.Children.Add(bento);

        var dismiss = new Button
        {
            Content = "Maybe Later",
            Height = 36,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            CornerRadius = new CornerRadius(10),
            Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
            Foreground = new SolidColorBrush(Color.FromArgb(225, 255, 255, 255)),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(36, 255, 255, 255)),
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold
        };
        dismiss.Click += (_, _) =>
        {
            Dismissed?.Invoke();
            Close();
        };
        root.Children.Add(dismiss);

        outer.Child = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = root
        };
        return outer;
    }

    private static Button MakeBentoCard(string icon, string title, string sub, Color tint, Color border, Action onClick)
    {
        var btn = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            VerticalContentAlignment = VerticalAlignment.Center,
            Height = 90,
            Padding = new Thickness(12, 10, 12, 10),
            CornerRadius = new CornerRadius(14),
            Background = new SolidColorBrush(tint),
            BorderBrush = new SolidColorBrush(border),
            BorderThickness = new Thickness(1),
            Content = new StackPanel
            {
                Spacing = 4,
                Children =
                {
                    new TextBlock { Text = icon, FontSize = 18 },
                    new TextBlock
                    {
                        Text = title,
                        FontSize = 12.5,
                        FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                        Foreground = new SolidColorBrush(Colors.White),
                        TextTrimming = TextTrimming.CharacterEllipsis
                    },
                    new TextBlock
                    {
                        Text = sub,
                        FontSize = 10.5,
                        Foreground = new SolidColorBrush(Color.FromArgb(190, 255, 255, 255)),
                        TextWrapping = TextWrapping.Wrap
                    }
                }
            }
        };
        btn.Click += (_, _) => onClick();
        return btn;
    }

    private static void OpenUrl(string url)
    {
        try
        {
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
        catch { }
    }
}
