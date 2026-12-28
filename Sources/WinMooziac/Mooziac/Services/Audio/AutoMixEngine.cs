using Mooziac.Core.Settings;

namespace Mooziac.Services.Audio;

/// <summary>
/// 5-second equal-power cosine/sine crossfade controller mirroring macOS BridgePlayerEngine AutoMix.
/// Outgoing gain = cos(t * pi/2), Incoming gain = sin(t * pi/2) so perceived loudness stays flat.
/// </summary>
public sealed class AutoMixEngine
{
    public static AutoMixEngine Shared { get; } = new();

    public const double CrossfadeSeconds = 5.0;

    private AutoMixEngine() { }

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.AutoMixEnabled);
        set => SettingsService.Shared.Update(d => d.AutoMixEnabled = value, "autoMixEnabled");
    }

    public static (float OutgoingGain, float IncomingGain) ComputeEqualPowerGains(double normalizedProgress)
    {
        double t = Math.Clamp(normalizedProgress, 0.0, 1.0);
        double angle = t * (Math.PI / 2.0);
        return ((float)Math.Cos(angle), (float)Math.Sin(angle));
    }

    public bool ShouldTriggerCrossfade(double currentTimeSec, double durationSec)
    {
        if (!IsEnabled || durationSec < 15.0) return false;
        double remaining = durationSec - currentTimeSec;
        return remaining > 0.25 && remaining <= CrossfadeSeconds;
    }
}
