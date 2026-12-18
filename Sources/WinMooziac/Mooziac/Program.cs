using System.Runtime.InteropServices;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace Mooziac;

public static class Program
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

    private static readonly string LogDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Mooziac",
        "Logs");

    internal static bool IsHeadless { get; private set; }

    internal static bool ConfirmInvite(string title, string body)
    {
        // A system dialog stays usable even when the tray player is only 120 pixels tall.
        const uint yesNoDefaultNo = 0x00000004 | 0x00000100 | 0x00010000;
        return !IsHeadless && MessageBoxW(IntPtr.Zero, body, title, yesNoDefaultNo) == 6;
    }

    internal static void ShowFatalDialog(string title, string message)
    {
        if (IsHeadless) return;
        try { MessageBoxW(IntPtr.Zero, message, title, 0x10); } catch { }
    }

    internal static void LogStartup(string message)
    {
        try
        {
            Directory.CreateDirectory(LogDir);
            File.AppendAllText(
                Path.Combine(LogDir, "startup.log"),
                $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}] {message}{Environment.NewLine}",
                Encoding.UTF8);
        }
        catch
        {
            // Best-effort diagnostics
        }
    }

    [STAThread]
    public static int Main(string[] args)
    {
        bool headless = args.Any(a => a.Equals("--smoke-test", StringComparison.OrdinalIgnoreCase));
        IsHeadless = headless;
        LogStartup($"Main started (PID={Environment.ProcessId}, BaseDir={AppContext.BaseDirectory}, Exe={Environment.ProcessPath})");

        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            LogStartup($"AppDomain UnhandledException (terminating={e.IsTerminating}): {e.ExceptionObject}");
            if (!headless)
            {
                try { MessageBoxW(IntPtr.Zero, $"Mooziac failed to start:\n\n{e.ExceptionObject}", "Mooziac Startup Error", 0x10); } catch { }
            }
        };

        try
        {
            WinRT.ComWrappersSupport.InitializeComWrappers();
            LogStartup("InitializeComWrappers OK");

            var mainInstance = AppInstance.FindOrRegisterForKey("MooziacMain");
            LogStartup($"FindOrRegisterForKey OK (IsCurrent={mainInstance.IsCurrent})");

            if (!mainInstance.IsCurrent)
            {
                var activatedArgs = AppInstance.GetCurrent().GetActivatedEventArgs();
                mainInstance.RedirectActivationToAsync(activatedArgs).AsTask().GetAwaiter().GetResult();
                LogStartup("Redirected to existing instance; exiting");
                return 0;
            }

            if (Services.System.UpdateManager.TryApplyStagedUpdateOnStartup(headless))
            {
                LogStartup("Applying staged update and restarting...");
                return 0;
            }

            mainInstance.Activated += OnAppInstanceActivated;

            Application.Start(_ =>
            {
                LogStartup("Application.Start callback entered");
                var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                SynchronizationContext.SetSynchronizationContext(context);
                new App();
                LogStartup("new App() completed");
            });

            LogStartup("Application.Start exited cleanly");
            return 0;
        }
        catch (Exception ex)
        {
            LogStartup($"Fatal Main exception: {ex}");
            if (!headless)
            {
                try { MessageBoxW(IntPtr.Zero, $"Mooziac failed to launch:\n\n{ex.Message}\n\nDetails logged to:\n{LogDir}", "Mooziac Startup Error", 0x10); } catch { }
            }
            return -1;
        }
    }

    private static void OnAppInstanceActivated(object? sender, AppActivationArguments args)
    {
        if (Application.Current is App app)
        {
            app.HandleExternalActivation(args);
        }
    }
}
