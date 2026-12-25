using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// One-time post-update Merry Christmas prompt wishing listeners well and offering an optional Send a Gift link.
/// </summary>
public sealed class ChristmasGiftWindow : WindowEx
{
    private static readonly string MarkerPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Mooziac",
        "christmas_gift_1_0_3.shown");

    public static void ShowIfNeeded()
    {
        try
        {
            if (File.Exists(MarkerPath)) return;
            var dir = Path.GetDirectoryName(MarkerPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(MarkerPath, DateTimeOffset.UtcNow.ToString("O"));
            new ChristmasGiftWindow().Activate();
        }
        catch { }
    }

    private ChristmasGiftWindow()
    {
        Title = "Merry Christmas from Mooziac";
        IsResizable = false;
        IsMaximizable = false;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
            p.IsAlwaysOnTop = true;

        AppWindow.Resize(new SizeInt32(360, 290));
        this.CenterOnScreen();

        var root = new StackPanel
        {
            Padding = new Thickness(24),
            Spacing = 12,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };

        root.Children.Add(new Image
        {
            Width = 44,
            Height = 44,
            Source = new BitmapImage(new Uri("ms-appx:///Assets/MOOZIAC_transparent.png")),
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new TextBlock
        {
            Text = "Merry Christmas!",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        root.Children.Add(new TextBlock
        {
            Text = "Thanks for updating to Mooziac 1.0.3! Wishing you a cozy holiday full of great music. If you enjoy Mooziac, feel free to send a holiday gift.",
            FontSize = 12.5,
            Opacity = 0.85,
            TextAlignment = TextAlignment.Center,
            TextWrapping = TextWrapping.Wrap
        });

        var giftBtn = new Button
        {
            Content = "Send a Gift",
            HorizontalAlignment = HorizontalAlignment.Stretch,
            CornerRadius = new CornerRadius(10),
            Background = new SolidColorBrush(Color.FromArgb(255, 229, 56, 69)),
            Foreground = new SolidColorBrush(Colors.White)
        };
        giftBtn.Click += (_, _) =>
        {
            try { Process.Start(new ProcessStartInfo("https://buymeacoffee.com/shirkeharsh") { UseShellExecute = true }); } catch { }
            Close();
        };
        root.Children.Add(giftBtn);

        var laterBtn = new Button
        {
            Content = "Maybe Later",
            HorizontalAlignment = HorizontalAlignment.Center,
            Background = new SolidColorBrush(Colors.Transparent),
            BorderThickness = new Thickness(0)
        };
        laterBtn.Click += (_, _) => Close();
        root.Children.Add(laterBtn);

        Content = root;
    }
}
