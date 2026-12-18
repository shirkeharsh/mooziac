using System.Globalization;
using System.Text.RegularExpressions;

namespace Mooziac.Core.Services.Trimmer;

public sealed record HeatmapMarker(double Time, double Intensity);

/// <summary>
/// Pure DSP waveform peak calculation, silence stripping, peak chorus windowing, zero-crossing snap,
/// and YouTube Most-Replayed heatmap marker extraction. Mirrors SmartTrimAnalyzer.swift.
/// </summary>
public static partial class SmartTrimAnalyzerLogic
{
    private static readonly Regex HeatMarkerRegex = new(
        @"""heatMarkerRenderer""\s*:\s*\{[^}]*""timeRangeStartMillis""\s*:\s*(\d+)[^}]*""intensityScoreNormalized""\s*:\s*([0-9]*\.?[0-9]+)",
        RegexOptions.Compiled);

    public static float[] ComputePeaks(IReadOnlyList<float> samples, int bucketCount)
    {
        if (bucketCount <= 0 || samples.Count == 0) return [];
        var peaks = new float[bucketCount];
        double perBucket = (double)samples.Count / bucketCount;
        float globalMax = 0.0001f;

        for (int b = 0; b < bucketCount; b++)
        {
            int start = (int)(b * perBucket);
            int end = Math.Min(samples.Count, (int)((b + 1) * perBucket));
            float maxAbs = 0f;
            for (int i = start; i < end; i++)
            {
                float a = MathF.Abs(samples[i]);
                if (a > maxAbs) maxAbs = a;
            }
            peaks[b] = maxAbs;
            if (maxAbs > globalMax) globalMax = maxAbs;
        }

        if (globalMax > 0)
        {
            for (int i = 0; i < peaks.Length; i++)
                peaks[i] /= globalMax;
        }
        return peaks;
    }

    public static (double Start, double End) DetectCleanBounds(IReadOnlyList<float> bucketEnergies, double duration)
    {
        if (bucketEnergies.Count == 0 || duration <= 0)
            return (0.0, Math.Max(0.0, duration));

        float maxEnergy = bucketEnergies.Max();
        float threshold = Math.Max(0.05f, maxEnergy * 0.12f);

        int firstActive = 0;
        for (int i = 0; i < bucketEnergies.Count; i++)
        {
            if (bucketEnergies[i] >= threshold)
            {
                firstActive = i;
                break;
            }
        }

        int lastActive = bucketEnergies.Count - 1;
        for (int i = bucketEnergies.Count - 1; i >= firstActive; i--)
        {
            if (bucketEnergies[i] >= threshold)
            {
                lastActive = i;
                break;
            }
        }

        double bucketDur = duration / bucketEnergies.Count;
        double start = Math.Max(0.0, firstActive * bucketDur - 0.5);
        double end = Math.Min(duration, (lastActive + 1) * bucketDur + 0.5);
        if (end <= start + 1.0) return (0.0, duration);
        return (start, end);
    }

    public static (double Start, double End) DetectPeakEnergyWindow(
        IReadOnlyList<float> bucketEnergies,
        double duration,
        double windowDuration = 20.0)
    {
        if (bucketEnergies.Count == 0 || duration <= windowDuration)
            return (0.0, Math.Max(0.0, duration));

        double bucketDur = duration / bucketEnergies.Count;
        int windowBuckets = Math.Max(1, (int)Math.Round(windowDuration / bucketDur));
        if (windowBuckets >= bucketEnergies.Count) return (0.0, duration);

        double currentSum = 0;
        for (int i = 0; i < windowBuckets; i++) currentSum += bucketEnergies[i];
        double bestSum = currentSum;
        int bestStart = 0;

        for (int i = 1; i <= bucketEnergies.Count - windowBuckets; i++)
        {
            currentSum += bucketEnergies[i + windowBuckets - 1] - bucketEnergies[i - 1];
            if (currentSum > bestSum)
            {
                bestSum = currentSum;
                bestStart = i;
            }
        }

        double start = bestStart * bucketDur;
        double end = Math.Min(duration, start + windowDuration);
        return (start, end);
    }

    public static int FindZeroCrossingOffset(IReadOnlyList<float> samples, int targetIndex, int searchRadius = 10)
    {
        if (samples.Count < 2) return Math.Clamp(targetIndex, 0, Math.Max(0, samples.Count - 1));
        int center = Math.Clamp(targetIndex, 1, samples.Count - 1);
        int minIdx = Math.Max(1, center - searchRadius);
        int maxIdx = Math.Min(samples.Count - 1, center + searchRadius);

        int bestIdx = center;
        int bestDist = int.MaxValue;

        for (int i = minIdx; i <= maxIdx; i++)
        {
            float prev = samples[i - 1];
            float curr = samples[i];
            if ((prev <= 0 && curr >= 0) || (prev >= 0 && curr <= 0))
            {
                int dist = Math.Abs(i - center);
                if (dist < bestDist)
                {
                    bestDist = dist;
                    bestIdx = i;
                }
            }
        }
        return bestIdx;
    }

    public static List<HeatmapMarker> ExtractHeatmapMarkersFromWatchHtml(string? html)
    {
        if (string.IsNullOrEmpty(html)) return [];
        var list = new List<HeatmapMarker>();
        foreach (Match m in HeatMarkerRegex.Matches(html))
        {
            if (double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out double ms) &&
                double.TryParse(m.Groups[2].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out double intensity))
            {
                list.Add(new HeatmapMarker(ms / 1000.0, intensity));
            }
        }
        return list;
    }
}
