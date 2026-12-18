using Mooziac.Core.Settings;

namespace Mooziac.Services.UI;

/// <summary>
/// Game Mode: while the player is hidden, decorative UI timers pause. Audio is never touched.
/// Call only from the UI thread.
/// </summary>
public static class UiActivity
{
    private static bool _playerHidden;

    public static bool IsSuspended { get; private set; }

    public static event Action? Changed;

    static UiActivity()
    {
        SettingsService.Shared.SettingChanged += key =>
        {
            if (key == "gamerLowCpuMode") Refresh();
        };
    }

    public static void SetPlayerHidden(bool hidden)
    {
        _playerHidden = hidden;
        Refresh();
    }

    private static void Refresh()
    {
        bool next = _playerHidden && SettingsService.Shared.Read(d => d.GamerLowCpuMode);
        if (next == IsSuspended) return;
        IsSuspended = next;
        Changed?.Invoke();
    }
}
