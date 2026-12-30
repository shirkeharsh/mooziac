using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.Connect;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Standalone dark window opened from Right-click tray icon -> Remote Control (Connect)...
/// Lets Android phones pair via 6-digit PIN over AES-256-GCM on the local Wi-Fi.
/// </summary>
public sealed class MooziacConnectWindow : WindowEx
{
    private static MooziacConnectWindow? _instance;
    private readonly ToggleSwitch _enableToggle = new();
    private readonly TextBlock _pinText = new();
    private readonly TextBlock _endpointText = new();
    private readonly TextBlock _clientsText = new();
    private bool _suppressToggle;

    public static void ShowSingleton()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new MooziacConnectWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private MooziacConnectWindow()
    {
        Title = "Mooziac Connect";
        IsResizable = false;
        IsMaximizable = false;
        ExtendsContentIntoTitleBar = true;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.IsAlwaysOnTop = true;
            p.IsResizable = false;
            p.IsMaximizable = false;
            p.SetBorderAndTitleBar(true, false);
        }

        this.SetWindowSize(380, 390);
        this.CenterOnScreen();

        MooziacConnectServer.Shared.StatusChanged += OnStatusChanged;
        Closed += (_, _) => MooziacConnectServer.Shared.StatusChanged -= OnStatusChanged;

        Content = BuildUi();
        Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(Content as UIElement);
        Refresh();
    }

    private UIElement BuildUi()
    {
        var outer = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(232, 18, 16, 26)),
            CornerRadius = new CornerRadius(12)
        };
        var root = new StackPanel { Padding = new Thickness(22, 30, 22, 20), Spacing = 14 };

        root.Children.Add(new TextBlock
        {
            Text = "Remote Control (Connect)",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(Colors.White)
        });
        root.Children.Add(new TextBlock
        {
            Text = "Control this PC from Mooziac on Android over your local Wi-Fi (AES-256-GCM encrypted).",
            FontSize = 12,
            Foreground = new SolidColorBrush(Color.FromArgb(185, 255, 255, 255)),
            TextWrapping = TextWrapping.Wrap
        });

        _enableToggle.Header = "Enable Remote Control";
        _enableToggle.IsOn = MooziacConnectServer.Shared.IsRunning;
        _enableToggle.Toggled += (_, _) =>
        {
            if (_suppressToggle) return;
            MooziacConnectServer.Shared.SetEnabled(_enableToggle.IsOn);
        };
        root.Children.Add(_enableToggle);

        var pinCard = new Border
        {
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(14),
            Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
            Child = new StackPanel
            {
                Spacing = 4,
                Children =
                {
                    new TextBlock
                    {
                        Text = "PAIRING PIN",
                        FontSize = 10,
                        FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                        Foreground = new SolidColorBrush(Color.FromArgb(165, 255, 255, 255))
                    },
                    _pinText,
                    _endpointText
                }
            }
        };
        _pinText.FontSize = 28;
        _pinText.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _pinText.CharacterSpacing = 120;
        _pinText.Foreground = new SolidColorBrush(Colors.White);

        _endpointText.FontSize = 11.5;
        _endpointText.Foreground = new SolidColorBrush(Color.FromArgb(185, 255, 255, 255));
        root.Children.Add(pinCard);

        _clientsText.FontSize = 12;
        _clientsText.Foreground = new SolidColorBrush(Color.FromArgb(200, 255, 255, 255));
        root.Children.Add(_clientsText);

        var btnRow = new Grid { ColumnSpacing = 10 };
        btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        btnRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var regenBtn = new Button { Content = "New PIN", HorizontalAlignment = HorizontalAlignment.Stretch, CornerRadius = new CornerRadius(9) };
        regenBtn.Click += (_, _) => MooziacConnectServer.Shared.RegeneratePin();
        Grid.SetColumn(regenBtn, 0);
        btnRow.Children.Add(regenBtn);

        var closeBtn = new Button { Content = "Close", HorizontalAlignment = HorizontalAlignment.Stretch, CornerRadius = new CornerRadius(9) };
        closeBtn.Click += (_, _) => Close();
        Grid.SetColumn(closeBtn, 1);
        btnRow.Children.Add(closeBtn);
        root.Children.Add(btnRow);

        outer.Child = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = root
        };
        return outer;
    }

    private void OnStatusChanged() => DispatcherQueue?.TryEnqueue(Refresh);

    private void Refresh()
    {
        var srv = MooziacConnectServer.Shared;
        _suppressToggle = true;
        try { _enableToggle.IsOn = srv.IsRunning; }
        finally { _suppressToggle = false; }
        _pinText.Text = srv.Pin;
        bool zeroPin = Core.Settings.SettingsService.Shared.Read(d => d.ConnectZeroPinLan);
        _endpointText.Text = srv.IsRunning
            ? $"{srv.GetLocalIp()}:{MooziacConnectServer.ControlPort} · {srv.DeviceName}{(zeroPin ? " · Auto-discover ON" : "")}"
            : "Server is stopped";
        _clientsText.Text = srv.ConnectedCount == 0
            ? "Listening on Wi-Fi — open Mooziac on Android to auto-connect"
            : $"{srv.ConnectedCount} phone(s) connected";
    }
}
