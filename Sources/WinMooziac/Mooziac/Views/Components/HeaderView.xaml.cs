using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Mooziac.Views.Components;

public sealed partial class HeaderView : UserControl
{
    internal FrameworkElement CaptionRegion => CaptionDragRegion;

    public event Action? BackRequested;
    public event Action? ForwardRequested;
    public event Action? ReloadRequested;
    public event Action? HomeRequested;
    public event Action? AccountRequested;
    public event Action? PlayerOnlyRequested;
    public event Action? QuitRequested;

    public HeaderView()
    {
        InitializeComponent();
        var whiteBrush = new SolidColorBrush(Colors.White);
        BackButton.IconForeground = whiteBrush;
        ForwardButton.IconForeground = whiteBrush;
        ReloadButton.IconForeground = whiteBrush;
        HomeButton.IconForeground = whiteBrush;
        AccountButton.IconForeground = new SolidColorBrush(Color.FromArgb(255, 160, 160, 170));
        PlayerOnlyButton.IconForeground = whiteBrush;
        QuitButton.IconForeground = new SolidColorBrush(Color.FromArgb(255, 255, 85, 85));
    }

    public void UpdateAccountTint(bool signedIn)
    {
        AccountButton.IconForeground = new SolidColorBrush(signedIn
            ? Color.FromArgb(255, 50, 215, 75)
            : Color.FromArgb(255, 160, 160, 170));
    }

    private void OnBackClick(object sender, RoutedEventArgs e) => BackRequested?.Invoke();
    private void OnForwardClick(object sender, RoutedEventArgs e) => ForwardRequested?.Invoke();
    private void OnReloadClick(object sender, RoutedEventArgs e) => ReloadRequested?.Invoke();
    private void OnHomeClick(object sender, RoutedEventArgs e) => HomeRequested?.Invoke();
    private void OnAccountClick(object sender, RoutedEventArgs e) => AccountRequested?.Invoke();
    private void OnPlayerOnlyClick(object sender, RoutedEventArgs e) => PlayerOnlyRequested?.Invoke();
    private void OnQuitClick(object sender, RoutedEventArgs e) => QuitRequested?.Invoke();
}
