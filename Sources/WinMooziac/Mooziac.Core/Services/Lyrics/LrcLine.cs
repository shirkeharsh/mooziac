namespace Mooziac.Core.Services.Lyrics;

public sealed record LrcLine(
    double Timestamp,
    string Text,
    double? NextTimestamp = null,
    IReadOnlyList<LrcWord>? Words = null)
{
    public double EffectiveEndTime(double? fallbackNext = null) =>
        NextTimestamp ?? fallbackNext ?? (Timestamp + 5.0);
}

public sealed record LrcWord(
    string Text,
    double StartTime,
    double EndTime);
