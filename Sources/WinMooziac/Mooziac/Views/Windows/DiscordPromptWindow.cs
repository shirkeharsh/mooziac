using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.UpdatesAndRatings;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// One-time first-launch Discord community invitation modal.
/// </summary>
public sealed class DiscordPromptWindow : WindowEx
{
    public DiscordPromptWindow()
    {
        Title = "Join Mooziac Discord";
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

        this.SetWindowSize(380, 340);
        this.CenterOnScreen();

        Content = BuildUi();
        Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(Content as UIElement);
    }

    private UIElement BuildUi()
    {
        var outer = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(228, 18, 16, 26)),
            CornerRadius = new CornerRadius(12)
        };
        var root = new StackPanel
        {
            Padding = new Thickness(22, 28, 22, 20),
            Spacing = 12,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center
        };

        var badge = new Border
        {
            Width = 48,
            Height = 48,
            CornerRadius = new CornerRadius(14),
            Background = new SolidColorBrush(Color.FromArgb(56, 88, 101, 242)),
            HorizontalAlignment = HorizontalAlignment.Center,
            Child = new FontIcon
            {
                Glyph = "\uE8F2",
                FontSize = 22,
                Foreground = new SolidColorBrush(Color.FromArgb(255, 88, 101, 242)),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            }
        };
        root.Children.Add(badge);

        root.Children.Add(new TextBlock
        {
            Text = "Join the Mooziac Discord",
            FontSize = 16,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new TextBlock
        {
            Text = "Get release alerts, share feedback, and hang out with other Mooziac listeners.",
            FontSize = 12,
            Opacity = 0.72,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        var joinBtn = new Button
        {
            Content = "Join Discord Server",
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Height = 36,
            CornerRadius = new CornerRadius(8),
            Background = new SolidColorBrush(Color.FromArgb(255, 88, 101, 242)),
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold
        };
        joinBtn.Click += (_, _) =>
        {
            _ = DiscordInviteService.Shared.OpenInviteAsync();
            Close();
        };
        root.Children.Add(joinBtn);

        var laterBtn = new Button
        {
            Content = "Maybe Later",
            HorizontalAlignment = HorizontalAlignment.Center,
            Background = new SolidColorBrush(Colors.Transparent),
            BorderThickness = new Thickness(0),
            Opacity = 0.65,
            FontSize = 11.5
        };
        laterBtn.Click += (_, _) => Close();
        root.Children.Add(laterBtn);

        outer.Child = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = root
        };
        return outer;
    }
}
