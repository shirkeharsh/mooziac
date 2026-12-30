using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.Web;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.YouTube;

/// <summary>
/// Vertical 9:16 portrait window (316x617) dedicated to YouTube Shorts.
/// Mirrors ShortsWindowController.swift.
/// </summary>
public sealed class ShortsWindow : WindowEx
{
    private static readonly Lazy<ShortsWindow> LazyInstance = new(() => new ShortsWindow());
    public static ShortsWindow Shared => LazyInstance.Value;

    private readonly WebView2 _webView = new();
    private bool _initialized;

    private ShortsWindow()
    {
        Title = "YouTube Shorts";
        IsTitleBarVisible = false;
        IsResizable = true;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
            presenter.IsResizable = true;
        AppWindow.Resize(new SizeInt32(316, 617));
        this.CenterOnScreen();

        var root = new Grid { Background = new SolidColorBrush(Color.FromArgb(255, 20, 13, 23)) };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(32) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var topBar = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            Padding = new Thickness(8, 2, 8, 2),
            VerticalAlignment = VerticalAlignment.Center
        };
        var closeBtn = new Button { Content = "✕ Close", FontSize = 11, Padding = new Thickness(6, 2, 6, 2) };
        closeBtn.Click += (_, _) => this.Hide();
        var nextBtn = new Button { Content = "Next ↓", FontSize = 11, Padding = new Thickness(6, 2, 6, 2) };
        nextBtn.Click += (_, _) => _ = _webView.CoreWebView2?.ExecuteScriptAsync("document.querySelector('#navigation-button-down button')?.click();");
        topBar.Children.Add(closeBtn);
        topBar.Children.Add(nextBtn);

        Grid.SetRow(topBar, 0);
        root.Children.Add(topBar);
        Grid.SetRow(_webView, 1);
        root.Children.Add(_webView);
        Content = root;
        Mooziac.Services.UI.UiCursorHelper.InstallAutoHandCursor(root);

        AppWindow.Closing += (_, args) =>
        {
            args.Cancel = true;
            this.Hide();
        };
    }

    public async void OpenShorts(string url)
    {
        this.Show();
        this.Activate();

        if (!_initialized)
        {
            _initialized = true;
            if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _)) return;
            var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
            await _webView.EnsureCoreWebView2Async(env);
            if (_webView.CoreWebView2 is { } core)
            {
                core.Settings.AreDefaultScriptDialogsEnabled = false;
                await core.AddScriptToExecuteOnDocumentCreatedAsync(YtmInjectedScripts.BeforeUnloadShieldScript);
                core.ScriptDialogOpening += (_, args) =>
                {
                    if (args.Kind == Microsoft.Web.WebView2.Core.CoreWebView2ScriptDialogKind.Beforeunload ||
                        args.Kind == Microsoft.Web.WebView2.Core.CoreWebView2ScriptDialogKind.Confirm)
                    {
                        args.Accept();
                    }
                };
            }
        }

        _webView.CoreWebView2?.Navigate(url);
    }
}
