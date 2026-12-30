using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.Cast;
using Mooziac.Services.Playback;
using Windows.Graphics;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Standalone dark Chromecast picker window opened from Tray right-click menu -> Cast to Device…
/// </summary>
public sealed class MooziacCastWindow : WindowEx
{
    private readonly TextBox _ipBox = new() { PlaceholderText = "Chromecast IP (e.g. 192.168.0.120)" };
    private readonly TextBlock _statusText = new() { Text = "Enter your Chromecast TV/speaker IP on local Wi-Fi.", TextWrapping = TextWrapping.Wrap, Opacity = 0.8 };
    private readonly Button _castBtn = new() { Content = "Cast Current Song" };
    private readonly Button _toggleBtn = new() { Content = "Play / Pause", Visibility = Visibility.Collapsed };
    private readonly Button _stopBtn = new() { Content = "Disconnect", Visibility = Visibility.Collapsed };

    public MooziacCastWindow()
    {
        Title = "Cast to Device";
        IsResizable = false;
        IsMaximizable = false;
        SystemBackdrop = new DesktopAcrylicBackdrop();
        AppWindow.Resize(new SizeInt32(380, 260));
        this.CenterOnScreen();

        var root = new StackPanel { Padding = new Thickness(22), Spacing = 12 };
        root.Children.Add(new TextBlock { Text = "Cast to Device", FontSize = 18, FontWeight = Microsoft.UI.Text.FontWeights.Bold });
        root.Children.Add(_statusText);
        root.Children.Add(_ipBox);

        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        _castBtn.Click += async (_, _) =>
        {
            string host = _ipBox.Text.Trim();
            if (string.IsNullOrEmpty(host)) return;
            var st = NowPlayingManager.Shared.CurrentState;
            await MooziacCastClient.Shared.CastAsync(
                new CastDeviceInfo(host, host, 8009),
                st.ArtworkUrl,
                "audio/mp4",
                st.Title,
                st.Artist,
                st.ArtworkUrl);
        };
        _toggleBtn.Click += async (_, _) => await MooziacCastClient.Shared.TogglePlayPauseAsync();
        _stopBtn.Click += (_, _) => MooziacCastClient.Shared.Disconnect();

        row.Children.Add(_castBtn);
        row.Children.Add(_toggleBtn);
        row.Children.Add(_stopBtn);
        root.Children.Add(row);

        Content = root;
        Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(root);

        MooziacCastClient.Shared.StateChanged += Refresh;
        Closed += (_, _) => MooziacCastClient.Shared.StateChanged -= Refresh;
        Refresh();
    }

    private void Refresh()
    {
        DispatcherQueue?.TryEnqueue(() =>
        {
            var c = MooziacCastClient.Shared;
            _statusText.Text = c.IsConnected
                ? $"Connected to {c.ConnectedDevice?.Name} · {c.StatusText}"
                : (c.StatusText == "Idle" ? "Enter your Chromecast TV/speaker IP on local Wi-Fi." : c.StatusText);
            _toggleBtn.Visibility = c.IsConnected ? Visibility.Visible : Visibility.Collapsed;
            _stopBtn.Visibility = c.IsConnected ? Visibility.Visible : Visibility.Collapsed;
        });
    }
}
