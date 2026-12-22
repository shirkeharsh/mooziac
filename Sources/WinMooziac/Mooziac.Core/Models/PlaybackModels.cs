using System.Diagnostics;
using Mooziac.Core.Support;

namespace Mooziac.Core.Models;

public enum PlaybackEngineMode
{
    Online,
    Offline
}

public enum RepeatMode
{
    Off = 0,
    One = 1
}

public static class RepeatModeExtensions
{
    public static string GetDisplayName(this RepeatMode mode) => mode switch
    {
        RepeatMode.Off => "Repeat: Off",
        RepeatMode.One => "Repeat: Song",
        _ => "Repeat: Off"
    };
}

public enum PlayerDesign
{
    Adaptive,
    DarkMode,
    GlassMode,
    LiquidFluid
}

public static class PlayerDesignExtensions
{
    public static string ToStorageString(this PlayerDesign design) => design switch
    {
        PlayerDesign.Adaptive => "Adaptive (Ambient Dark)",
        PlayerDesign.DarkMode => "OLED Dark Mode",
        PlayerDesign.GlassMode => "Pure Crystal Glass Mode",
        PlayerDesign.LiquidFluid => "Watery Pure Transparent",
        _ => "Adaptive (Ambient Dark)"
    };

    public static PlayerDesign Parse(string? saved)
    {
        if (string.IsNullOrWhiteSpace(saved)) return PlayerDesign.Adaptive;
        return saved switch
        {
            "Adaptive (Glass & Ambient)" or "Adaptive (Ambient Dark)" or "adaptive" => PlayerDesign.Adaptive,
            "OLED Dark Mode" or "darkMode" => PlayerDesign.DarkMode,
            "Pure Crystal Glass Mode" or "glassMode" => PlayerDesign.GlassMode,
            "macOS Native Vibrancy" or "Liquid Fluid Glow" or "Watery Pure Transparent" or "liquidFluid" => PlayerDesign.LiquidFluid,
            _ => PlayerDesign.Adaptive
        };
    }

    public static bool IsGlass(this PlayerDesign d) => d == PlayerDesign.GlassMode;
    public static bool IsLiquidFluid(this PlayerDesign d) => d == PlayerDesign.LiquidFluid;
}

public enum ProgressStyle
{
    Waveform,
    NeonGlow,
    CyberDots,
    MinimalLine
}

public static class ProgressStyleExtensions
{
    public static string ToStorageString(this ProgressStyle style) => style switch
    {
        ProgressStyle.Waveform => "waveform",
        ProgressStyle.NeonGlow => "neonGlow",
        ProgressStyle.CyberDots => "cyberDots",
        ProgressStyle.MinimalLine => "minimalLine",
        _ => "waveform"
    };

    public static ProgressStyle Parse(string? raw) => raw switch
    {
        "waveform" => ProgressStyle.Waveform,
        "neonGlow" => ProgressStyle.NeonGlow,
        "cyberDots" => ProgressStyle.CyberDots,
        "minimalLine" => ProgressStyle.MinimalLine,
        _ => ProgressStyle.Waveform
    };

    public static string GetDisplayName(this ProgressStyle style) => style switch
    {
        ProgressStyle.Waveform => "Dynamic 32-bar reactive waves",
        ProgressStyle.NeonGlow => "Glowing neon capsule progress",
        ProgressStyle.CyberDots => "Pulsing LED dot-matrix counter",
        ProgressStyle.MinimalLine => "Ultra-clean precision audio line",
        _ => "Dynamic 32-bar reactive waves"
    };
}

public sealed class PlaybackState
{
    public string Title { get; set; } = string.Empty;
    public string Artist { get; set; } = string.Empty;
    public string Album { get; set; } = string.Empty;
    public string ArtworkUrl { get; set; } = string.Empty;
    public bool IsPlaying { get; set; }
    public double CurrentTime { get; set; }
    public double Duration { get; set; }
    public string PageUrl { get; set; } = string.Empty;
    public string VideoId { get; set; } = string.Empty;
    public string TrackId { get; set; } = string.Empty;
    public double HostTimestampSec { get; set; }
    public double PlaybackRate { get; set; } = 1.0;
    public bool IsLiked { get; set; }
    public bool IsShuffleOn { get; set; }
    public bool IsRepeatOn { get; set; }
    public RepeatMode RepeatMode { get; set; } = RepeatMode.Off;
    public PlaybackEngineMode EngineMode { get; set; } = PlaybackEngineMode.Online;
    public string CurrentAudioQuality { get; set; } = "Standard Quality";
    public bool IsHighQualityStream { get; set; }
    public string AudioItag { get; set; } = string.Empty;
    public bool IsAd { get; set; }
    public bool HasVideo { get; set; }

    public static double CurrentMonotonicSeconds() =>
        Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;

    public double GetAccurateTime()
    {
        if (!IsPlaying || HostTimestampSec <= 0.0) return CurrentTime;
        double delta = CurrentMonotonicSeconds() - HostTimestampSec;
        return Math.Max(0.0, CurrentTime + (delta * PlaybackRate));
    }
}

public sealed record LaunchAnimationTimeline(
    double FadeIn = 0.45,
    int PulseCount = 2,
    double FirstPulse = 0.35,
    double PulseInterval = 0.55,
    double PulseRise = 0.25,
    double PulseFall = 0.35,
    double Hold = 0.22,
    double FadeOut = 0.55)
{
    public double PulseTime(int index) => FirstPulse + index * PulseInterval;

    public IReadOnlyList<double> PulseTimes =>
        Enumerable.Range(0, Math.Max(PulseCount, 0)).Select(PulseTime).ToArray();

    public double FadeOutStart =>
        (PulseTimes.Count > 0 ? PulseTimes[^1] : FadeIn) + PulseRise + PulseFall + Hold;

    public double Total => FadeOutStart + FadeOut;
}

public sealed record LikedSongRecord(
    string VideoId,
    string Title,
    string Artist = "",
    string Album = "",
    string ArtworkUrl = "",
    double Duration = 0.0,
    double DateLiked = 0.0,
    bool Synced = false,
    string SourceType = "ytm");

public sealed class LocalTrack : IEquatable<LocalTrack>
{
    public string Id { get; }
    public string Title { get; set; }
    public string Artist { get; set; }
    public string Album { get; set; }
    public double Duration { get; set; }
    public string FilePath { get; }
    public string? ArtworkPath { get; set; }
    public string? LrcPath { get; set; }
    public DateTimeOffset DateAdded { get; set; }
    public string? YtVideoId { get; set; }
    public bool IsLiked { get; set; }
    public string FolderPath { get; set; }
    public double CueStartTime { get; set; }
    public double CueEndTime { get; set; }

    public LocalTrack(
        string id,
        string title,
        string artist,
        string filePath,
        string album = "",
        double duration = 0.0,
        string? artworkPath = null,
        string? lrcPath = null,
        bool isLiked = false,
        DateTimeOffset? dateAdded = null,
        string? ytVideoId = null,
        string folderPath = "",
        double cueStartTime = 0.0,
        double cueEndTime = -1.0)
    {
        Id = string.IsNullOrEmpty(id) ? Guid.NewGuid().ToString() : id;
        Title = string.IsNullOrEmpty(title) ? Path.GetFileNameWithoutExtension(filePath) : title;
        Artist = string.IsNullOrEmpty(artist) ? "Local Audio" : artist;
        Album = album;
        Duration = duration;
        FilePath = filePath;
        ArtworkPath = artworkPath;
        LrcPath = lrcPath;
        IsLiked = isLiked;
        DateAdded = dateAdded ?? DateTimeOffset.UtcNow;
        YtVideoId = ytVideoId;
        FolderPath = folderPath;
        CueStartTime = cueStartTime;
        CueEndTime = cueEndTime;
    }

    public string CleanTitle => StringHelpers.CleanSongInfo(Title);
    public string CleanArtist => StringHelpers.CleanSongInfo(Artist);

    public bool Equals(LocalTrack? other)
    {
        if (other is null) return false;
        return Id == other.Id || (
            string.Equals(FilePath, other.FilePath, StringComparison.OrdinalIgnoreCase) &&
            Math.Abs(CueStartTime - other.CueStartTime) < 0.001 &&
            Math.Abs(CueEndTime - other.CueEndTime) < 0.001);
    }

    public override bool Equals(object? obj) => Equals(obj as LocalTrack);
    public override int GetHashCode() => HashCode.Combine(Id, FilePath.ToLowerInvariant(), CueStartTime, CueEndTime);
}
