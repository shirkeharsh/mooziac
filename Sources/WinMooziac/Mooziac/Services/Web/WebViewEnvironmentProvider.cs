using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Settings;

namespace Mooziac.Services.Web;

/// <summary>
/// Provides the single shared CoreWebView2Environment across YTMusic, YouTube, and InnerTube WebViews
/// so Google login cookies and extensions persist in %LOCALAPPDATA%\Mooziac\WebView2Data.
/// </summary>
public static class WebViewEnvironmentProvider
{
    private static readonly SemaphoreSlim InitLock = new(1, 1);
    private static CoreWebView2Environment? _sharedEnvironment;

    public static string UserDataFolder =>
        Path.Combine(SettingsService.DefaultDataDirectory, "WebView2Data");

    public static bool IsRuntimeAvailable(out string? version)
    {
        try
        {
            version = CoreWebView2Environment.GetAvailableBrowserVersionString();
            return !string.IsNullOrWhiteSpace(version);
        }
        catch
        {
            version = null;
            return false;
        }
    }

    public static async Task<CoreWebView2Environment> GetSharedEnvironmentAsync()
    {
        if (_sharedEnvironment is not null) return _sharedEnvironment;

        await InitLock.WaitAsync();
        try
        {
            if (_sharedEnvironment is not null) return _sharedEnvironment;

            Directory.CreateDirectory(UserDataFolder);
            var options = new CoreWebView2EnvironmentOptions
            {
                AreBrowserExtensionsEnabled = true,
                AdditionalBrowserArguments = "--autoplay-policy=no-user-gesture-required --enable-gpu-rasterization"
            };

            _sharedEnvironment = await CoreWebView2Environment.CreateWithOptionsAsync(string.Empty, UserDataFolder, options);
            return _sharedEnvironment;
        }
        finally
        {
            InitLock.Release();
        }
    }
}
