using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Mooziac.Core.Data;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;
using Mooziac.Services.System;
using Mooziac.Services.Windowing;
using Windows.ApplicationModel.Activation;

namespace Mooziac;

public partial class App : Application
{
    private readonly DispatcherQueue _dispatcherQueue;
    private TrayIconManager? _trayIconManager;

    public App()
    {
        Program.LogStartup("App ctor: calling InitializeComponent()");
        UnhandledException += (_, e) =>
        {
            Program.LogStartup($"Application.UnhandledException: {e.Message} | {e.Exception}");
            if (e.Exception?.InnerException is { } inner)
                Program.LogStartup($"InnerException: {inner}");
            Program.ShowFatalDialog(
                "Mooziac Error",
                $"Mooziac encountered a startup error:\n\n{e.Exception?.InnerException?.Message ?? e.Exception?.Message ?? e.Message}\n\nDetails logged to %LocalAppData%\\Mooziac\\Logs\\startup.log");
        };
        InitializeComponent();
        Program.LogStartup("App ctor: InitializeComponent() OK");
        _dispatcherQueue = DispatcherQueue.GetForCurrentThread();
        Mooziac.Services.System.UpdateManager.Shared.UiDispatcher = _dispatcherQueue;
    }

    public TrayIconManager? TrayIconManager => _trayIconManager;

    protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args)
    {
        Program.LogStartup("OnLaunched entered");
        ProtocolRegistrar.EnsureRegistered();

        _ = SettingsService.Shared;
        _ = LocalDatabaseManager.Shared;
        _ = YouTubeDatabaseManager.Shared;
        _ = LocalLibraryManager.Shared;
        _ = PlaylistManager.Shared;
        _ = HistoryManager.Shared;
        Mooziac.Services.Bridge.WebViewTokenBridge.Shared.InitializeBridgeHooks();
        NetworkMonitor.Shared.StartMonitoring();
        Mooziac.Services.Connect.MooziacConnectServer.Shared.Start();
        // Pre-warm libmpv off the UI thread so the very first play starts instantaneously with zero freeze.
        _ = Task.Run(() => Mooziac.Services.Audio.MpvAudioEngine.Shared.EnsureInitialized());
        Program.LogStartup("Core singletons initialized");

        var displayManager = new DisplayManager();
        _trayIconManager = new TrayIconManager(displayManager);
        Program.LogStartup("Calling TrayIconManager.Initialize()");
        _trayIconManager.Initialize();
        Program.LogStartup("TrayIconManager.Initialize() OK");

        var currentActivation = AppInstance.GetCurrent().GetActivatedEventArgs();
        if (currentActivation.Kind == ExtendedActivationKind.Protocol)
        {
            HandleExternalActivation(currentActivation);
        }
        else if (Environment.GetCommandLineArgs().Skip(1).FirstOrDefault(a =>
            a.StartsWith("mooziac://", StringComparison.OrdinalIgnoreCase)) is { } rawInvite &&
            Uri.TryCreate(rawInvite, UriKind.Absolute, out var inviteUri))
        {
            _trayIconManager.HandleProtocolUri(inviteUri);
        }
        else if (!Environment.GetCommandLineArgs().Any(a => a.Equals("--tray", StringComparison.OrdinalIgnoreCase)))
        {
            Program.LogStartup("Showing Dynamic Island flyout on interactive launch");
            _trayIconManager.ShowFlyout(useCursorAnchor: false);
        }
        if (Program.IsHeadless)
        {
            _ = ExerciseHeadlessSmokeThemesAsync();
        }
        Program.LogStartup("OnLaunched finished");
    }

    private async Task ExerciseHeadlessSmokeThemesAsync()
    {
        try
        {
            var prev = Services.UI.ArtworkThemeManager.Shared.CurrentDesign;
            foreach (var d in new[]
            {
                Core.Models.PlayerDesign.Adaptive,
                Core.Models.PlayerDesign.DarkMode,
                Core.Models.PlayerDesign.GlassMode,
                Core.Models.PlayerDesign.LiquidFluid,
                prev
            })
            {
                await Task.Delay(350);
                _dispatcherQueue.TryEnqueue(() => Services.UI.ArtworkThemeManager.Shared.CurrentDesign = d);
            }
            await Task.Delay(400);
            Program.LogStartup("Smoke theme cycle (including LiquidFluid) OK");
        }
        catch (Exception ex)
        {
            Program.LogStartup($"Smoke theme cycle error: {ex}");
        }
    }

    public void HandleExternalActivation(AppActivationArguments args)
    {
        _dispatcherQueue.TryEnqueue(() =>
        {
            if (args.Kind == ExtendedActivationKind.Protocol &&
                args.Data is IProtocolActivatedEventArgs protocolArgs)
            {
                _trayIconManager?.HandleProtocolUri(protocolArgs.Uri);
                return;
            }

            if (args.Data is ILaunchActivatedEventArgs launch &&
                Uri.TryCreate(launch.Arguments.Trim().Trim('"'), UriKind.Absolute, out var uri) && uri.Scheme == "mooziac")
            {
                _trayIconManager?.HandleProtocolUri(uri);
                return;
            }
            _trayIconManager?.ShowLastActiveSurface();
        });
    }
}
