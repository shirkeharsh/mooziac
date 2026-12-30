using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.Scrobbling;
using Mooziac.Services.Integrations;
using Mooziac.Services.UI;
using Windows.Graphics;
using Windows.System;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Frosted Acrylic auth & token connection window matching macOS ScrobbleConnectUI.swift
/// for ListenBrainz (user token validation) and Last.fm (browser authorization).
/// </summary>
public sealed class ScrobbleConnectWindow : WindowEx
{
    private readonly Action<string>? _onToast;

    private ScrobbleConnectWindow(Action<string>? onToast)
    {
        _onToast = onToast;
        IsResizable = false;
        IsMaximizable = false;
        IsMinimizable = false;
        try { SystemBackdrop = new DesktopAcrylicBackdrop(); } catch { }
        if (AppWindow.Presenter is OverlappedPresenter p)
            p.IsAlwaysOnTop = true;
    }

    public static void ShowConnect(ScrobbleProvider provider, Action<string>? onToast = null)
    {
        var win = new ScrobbleConnectWindow(onToast);
        if (provider == ScrobbleProvider.ListenBrainz)
            win.ShowListenBrainz();
        else
            _ = win.StartLastFmAsync();
    }

    private void ShowListenBrainz()
    {
        Title = "Connect ListenBrainz";
        AppWindow.Resize(new SizeInt32(380, 250));
        this.CenterOnScreen();

        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        var root = new StackPanel
        {
            Padding = new Thickness(20),
            Spacing = 10,
            RequestedTheme = palette.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark
        };

        root.Children.Add(new TextBlock
        {
            Text = "Connect ListenBrainz",
            FontSize = 16,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold
        });
        root.Children.Add(new TextBlock
        {
            Text = "1. Click \"Get User Token\" to open your ListenBrainz profile.\n2. Copy your user token.\n3. Paste it below and click Connect.",
            FontSize = 11.5,
            Opacity = 0.85,
            TextWrapping = TextWrapping.Wrap
        });

        var tokenBox = new PasswordBox
        {
            PlaceholderText = "Paste your user token",
            CornerRadius = new CornerRadius(10)
        };
        root.Children.Add(tokenBox);

        var statusTb = new TextBlock
        {
            FontSize = 11,
            Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 100, 100)),
            TextWrapping = TextWrapping.Wrap,
            Visibility = Visibility.Collapsed
        };
        root.Children.Add(statusTb);

        var btns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 4, 0, 0) };
        var cancelBtn = new Button { Content = "Cancel", CornerRadius = new CornerRadius(9) };
        cancelBtn.Click += (_, _) => Close();

        var getTokenBtn = new Button { Content = "Get User Token", CornerRadius = new CornerRadius(9) };
        getTokenBtn.Click += (_, _) => OpenUrl("https://listenbrainz.org/profile/");

        var connectBtn = new Button
        {
            Content = "Connect",
            CornerRadius = new CornerRadius(9),
            Background = new SolidColorBrush(Color.FromArgb(255, 0, 122, 255)),
            Foreground = new SolidColorBrush(Colors.White)
        };

        async Task TryConnect()
        {
            string token = tokenBox.Password.Trim();
            if (string.IsNullOrEmpty(token))
            {
                statusTb.Text = "Please paste your ListenBrainz user token.";
                statusTb.Visibility = Visibility.Visible;
                return;
            }
            connectBtn.IsEnabled = false;
            statusTb.Visibility = Visibility.Collapsed;
            try
            {
                string user = await ScrobbleManager.Shared.ConnectListenBrainzAsync(token);
                _onToast?.Invoke($"✓ ListenBrainz connected (@{user})");
                Close();
            }
            catch (Exception ex)
            {
                statusTb.Text = ex.Message;
                statusTb.Visibility = Visibility.Visible;
                connectBtn.IsEnabled = true;
            }
        }

        connectBtn.Click += async (_, _) => await TryConnect();
        tokenBox.KeyDown += async (_, e) =>
        {
            if (e.Key == VirtualKey.Enter) { e.Handled = true; await TryConnect(); }
            else if (e.Key == VirtualKey.Escape) { e.Handled = true; Close(); }
        };

        btns.Children.Add(getTokenBtn);
        btns.Children.Add(cancelBtn);
        btns.Children.Add(connectBtn);
        root.Children.Add(btns);

        Content = root;
        UiCursorHelper.InstallAutoHandCursor(root);
        Activate();
    }

    private async Task StartLastFmAsync()
    {
        Title = "Connect Last.fm";
        AppWindow.Resize(new SizeInt32(380, 210));
        this.CenterOnScreen();

        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        var root = new StackPanel
        {
            Padding = new Thickness(20),
            Spacing = 12,
            RequestedTheme = palette.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark
        };

        var titleTb = new TextBlock { Text = "Starting Last.fm sign-in...", FontSize = 16, FontWeight = Microsoft.UI.Text.FontWeights.Bold };
        var bodyTb = new TextBlock
        {
            Text = "Opening Last.fm authorization in your browser...",
            FontSize = 11.5,
            Opacity = 0.85,
            TextWrapping = TextWrapping.Wrap
        };
        var errTb = new TextBlock
        {
            FontSize = 11,
            Foreground = new SolidColorBrush(Color.FromArgb(255, 255, 100, 100)),
            TextWrapping = TextWrapping.Wrap,
            Visibility = Visibility.Collapsed
        };

        var btns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        var reopenBtn = new Button { Content = "Reopen Page", CornerRadius = new CornerRadius(9), IsEnabled = false };
        var cancelBtn = new Button { Content = "Cancel", CornerRadius = new CornerRadius(9) };
        cancelBtn.Click += (_, _) => Close();
        var completeBtn = new Button
        {
            Content = "Complete",
            CornerRadius = new CornerRadius(9),
            Background = new SolidColorBrush(Color.FromArgb(255, 213, 16, 7)),
            Foreground = new SolidColorBrush(Colors.White),
            IsEnabled = false
        };

        btns.Children.Add(reopenBtn);
        btns.Children.Add(cancelBtn);
        btns.Children.Add(completeBtn);

        root.Children.Add(titleTb);
        root.Children.Add(bodyTb);
        root.Children.Add(errTb);
        root.Children.Add(btns);
        Content = root;
        UiCursorHelper.InstallAutoHandCursor(root);
        Activate();

        try
        {
            var (token, authUrl) = await ScrobbleManager.Shared.BeginLastFmAuthAsync();
            OpenUrl(authUrl);

            titleTb.Text = "Finish connecting Last.fm";
            bodyTb.Text = "Click \"Yes, Allow Access\" on the Last.fm page that just opened, then come back here and click Complete.";
            reopenBtn.IsEnabled = true;
            completeBtn.IsEnabled = true;

            reopenBtn.Click += (_, _) => OpenUrl(authUrl);
            completeBtn.Click += async (_, _) =>
            {
                completeBtn.IsEnabled = false;
                errTb.Visibility = Visibility.Collapsed;
                try
                {
                    string user = await ScrobbleManager.Shared.CompleteLastFmAuthAsync(token);
                    _onToast?.Invoke($"✓ Last.fm connected (@{user})");
                    Close();
                }
                catch (Exception ex) when (ex.Message == "NotAuthorizedYet")
                {
                    errTb.Text = "Not approved yet — click \"Yes, Allow Access\" on Last.fm in your browser first.";
                    errTb.Visibility = Visibility.Visible;
                    completeBtn.IsEnabled = true;
                }
                catch (Exception ex)
                {
                    errTb.Text = ex.Message;
                    errTb.Visibility = Visibility.Visible;
                    completeBtn.IsEnabled = true;
                }
            };
        }
        catch (Exception ex)
        {
            titleTb.Text = "Couldn't start Last.fm sign-in";
            errTb.Text = ex.Message;
            errTb.Visibility = Visibility.Visible;
        }
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
