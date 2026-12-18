using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.Network;
using Windows.UI;

namespace Mooziac.Views.Libraries;

/// <summary>
/// Full-surface offline banner when network is disconnected. Mirrors OfflineOverlayView.swift.
/// </summary>
public sealed class OfflineOverlayView : Grid
{
    private readonly TextBlock _statusLabel = new();
    private readonly Button _retryButton = new();
    private readonly ProgressRing _spinner = new();

    public event Action? RetryRequested;

    public OfflineOverlayView()
    {
        Background = new SolidColorBrush(Color.FromArgb(245, 18, 18, 23));

        var stack = new StackPanel
        {
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Spacing = 10,
            MaxWidth = 320
        };

        stack.Children.Add(new FontIcon
        {
            FontFamily = Mooziac.Services.UI.AppFonts.IconFont,
            Glyph = "\uE8CD",
            FontSize = 40,
            Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 90, 102)),
            HorizontalAlignment = HorizontalAlignment.Center
        });

        stack.Children.Add(new TextBlock
        {
            Text = "No Internet Connection",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(Colors.White),
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        stack.Children.Add(new TextBlock
        {
            Text = "Mooziac is offline. Check your network connection to stream music.",
            FontSize = 12,
            Foreground = new SolidColorBrush(Color.FromArgb(255, 178, 178, 185)),
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        _statusLabel.Text = "⚡ Waiting for network connection...";
        _statusLabel.FontSize = 11;
        _statusLabel.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        _statusLabel.Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 191, 77));
        _statusLabel.TextAlignment = TextAlignment.Center;
        _statusLabel.HorizontalAlignment = HorizontalAlignment.Center;
        stack.Children.Add(_statusLabel);

        _retryButton.Content = "Retry Connection";
        _retryButton.HorizontalAlignment = HorizontalAlignment.Center;
        _retryButton.CornerRadius = new CornerRadius(8);
        _retryButton.Click += async (_, _) =>
        {
            _spinner.IsActive = true;
            _spinner.Visibility = Visibility.Visible;
            _retryButton.IsEnabled = false;
            _statusLabel.Text = "Checking connection...";
            RetryRequested?.Invoke();

            await Task.Delay(1500);
            _spinner.IsActive = false;
            _spinner.Visibility = Visibility.Collapsed;
            _retryButton.IsEnabled = true;

            if (NetworkMonitor.Shared.IsReachable)
            {
                _statusLabel.Text = "🟢 Reconnected!";
                _statusLabel.Foreground = new SolidColorBrush(Color.FromArgb(255, 76, 217, 102));
            }
            else
            {
                _statusLabel.Text = "⚡ Still offline. Check Wi-Fi / Ethernet.";
                _statusLabel.Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 102, 102));
            }
        };
        stack.Children.Add(_retryButton);

        _spinner.Width = 20;
        _spinner.Height = 20;
        _spinner.Visibility = Visibility.Collapsed;
        stack.Children.Add(_spinner);

        Children.Add(stack);
    }
}
