namespace Mooziac.Core.Services.Audio;

/// <summary>
/// -14 LUFS loudness attenuation and local audio file validation helpers.
/// Mirrors AppVolumeManager.swift and AudioDropValidator.swift.
/// </summary>
public static class LoudnessMath
{
    public static float ComputeAttenuation(double? loudnessDb, bool normalizationEnabled, float fallbackWhenUnknown)
    {
        if (!normalizationEnabled) return 1.0f;
        if (!loudnessDb.HasValue) return fallbackWhenUnknown;

        double lDb = loudnessDb.Value;
        if (lDb < -0.2)
        {
            double clampedDb = Math.Clamp(lDb, -14.0, 0.0);
            return (float)Math.Pow(10.0, clampedDb / 20.0);
        }
        return 1.0f;
    }
}

public static class AudioDropValidatorCore
{
    public static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        "mp3", "m4a", "wav", "flac", "aac", "alac", "aiff", "aif", "m4r", "ogg", "opus"
    };

    public static bool IsSupportedAudioFile(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return false;
        string ext = Path.GetExtension(path).TrimStart('.');
        return !string.IsNullOrEmpty(ext) && SupportedExtensions.Contains(ext);
    }
}
