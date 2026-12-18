using Microsoft.Win32;

namespace Mooziac.Services.System;

/// <summary>
/// Registers the mooziac:// custom URI scheme in HKCU\Software\Classes\mooziac for Listen Together invites.
/// </summary>
public static class ProtocolRegistrar
{
    private const string SchemeName = "mooziac";

    public static void EnsureRegistered()
    {
        try
        {
            var exePath = Environment.ProcessPath;
            if (string.IsNullOrWhiteSpace(exePath))
            {
                return;
            }

            using var rootKey = Registry.CurrentUser.CreateSubKey($@"Software\Classes\{SchemeName}", writable: true);
            if (rootKey is null) return;

            rootKey.SetValue(string.Empty, "URL:Mooziac Protocol", RegistryValueKind.String);
            rootKey.SetValue("URL Protocol", string.Empty, RegistryValueKind.String);

            using var iconKey = rootKey.CreateSubKey("DefaultIcon", writable: true);
            iconKey?.SetValue(string.Empty, $"\"{exePath}\",0", RegistryValueKind.String);

            using var commandKey = rootKey.CreateSubKey(@"shell\open\command", writable: true);
            commandKey?.SetValue(string.Empty, $"\"{exePath}\" \"%1\"", RegistryValueKind.String);
        }
        catch
        {
            // Non-fatal if registry is restricted.
        }
    }
}
