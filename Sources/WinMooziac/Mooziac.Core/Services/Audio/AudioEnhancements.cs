namespace Mooziac.Core.Services.Audio;

/// Curated AutoEQ-style headphone correction presets, loudness leveling math,
/// equal-power crossfade curves, and Smart Shuffle (unplayed-priority) tracking.
public sealed record AutoEqPreset(string Id, string Name, float[] GainsDb10Band)
{
    public static readonly IReadOnlyList<AutoEqPreset> BuiltIn =
    [
        new("flat", "Reference Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        new("airpods_pro_2", "AirPods Pro 2 (Harman)", [1.5f, 1.0f, 0.0f, -1.0f, -0.5f, 0.5f, 1.5f, 1.0f, 0.0f, -0.5f]),
        new("sony_xm5", "Sony WH-1000XM5 (Balanced)", [-2.5f, -3.0f, -2.0f, 0.0f, 1.0f, 1.5f, 2.0f, 1.5f, 0.5f, 0.0f]),
        new("sony_xm4", "Sony WH-1000XM4 (Balanced)", [-3.0f, -3.5f, -2.5f, 0.0f, 1.2f, 1.8f, 2.2f, 1.8f, 0.8f, 0.0f]),
        new("vocal_clarity", "Vocal Clarity", [-1.5f, -1.0f, -0.5f, 0.5f, 1.5f, 2.5f, 3.0f, 2.0f, 1.0f, 0.5f]),
        new("late_night", "Late Night Warm", [2.0f, 1.5f, 0.8f, 0.2f, 0.0f, -0.5f, -1.2f, -1.8f, -2.0f, -2.2f]),
    ];
}

public static class AudioDspMath
{
    /// Converts InnerTube / ReplayGain loudnessDb into a safe linear gain factor clamped to [0.25, 1.75].
    public static float LinearGainFromLoudnessDb(double? db, double targetDb = -14.0)
    {
        if (db is null || !double.IsFinite(db.Value)) return 1.0f;
        double delta = Math.Clamp(targetDb - db.Value, -12.0, 5.0);
        return (float)Math.Clamp(Math.Pow(10.0, delta / 20.0), 0.25, 1.75);
    }

    /// Equal-power crossfade pair (outgoing, incoming) for normalized progress t in [0, 1].
    public static (float Outgoing, float Incoming) EqualPowerFade(double t)
    {
        double clamped = Math.Clamp(t, 0.0, 1.0);
        double angle = clamped * (Math.PI / 2.0);
        return ((float)Math.Cos(angle), (float)Math.Sin(angle));
    }
}

/// Ensures Shuffle plays every track in the queue once before repeating.
public sealed class SmartShuffleTracker
{
    private readonly HashSet<string> _played = new(StringComparer.Ordinal);
    private readonly object _gate = new();
    private readonly Random _rng = new();

    public void MarkPlayed(string trackId)
    {
        lock (_gate) _played.Add(trackId);
    }

    public void Reset()
    {
        lock (_gate) _played.Clear();
    }

    public int? PickNextIndex(IReadOnlyList<string> trackIds, int currentIndex)
    {
        if (trackIds.Count == 0) return null;
        if (trackIds.Count == 1) return 0;

        lock (_gate)
        {
            var unplayed = new List<int>();
            for (int i = 0; i < trackIds.Count; i++)
            {
                if (i != currentIndex && !_played.Contains(trackIds[i])) unplayed.Add(i);
            }
            if (unplayed.Count > 0)
            {
                int pick = unplayed[_rng.Next(unplayed.Count)];
                _played.Add(trackIds[pick]);
                return pick;
            }
            _played.Clear();
            if (currentIndex >= 0 && currentIndex < trackIds.Count) _played.Add(trackIds[currentIndex]);
            int next = _rng.Next(trackIds.Count - 1);
            if (next >= currentIndex && currentIndex >= 0) next++;
            _played.Add(trackIds[next]);
            return next;
        }
    }
}
