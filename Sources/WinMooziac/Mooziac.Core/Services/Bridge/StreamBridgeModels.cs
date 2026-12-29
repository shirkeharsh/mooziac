namespace Mooziac.Core.Services.Bridge;

public enum StreamProviderKind
{
    JioSaavn,
    InnerTube,
    WebView,
    Addon
}

public static class StreamProviderKindExtensions
{
    public static string Badge(this StreamProviderKind kind) => kind switch
    {
        StreamProviderKind.JioSaavn => "SAAVN",
        StreamProviderKind.InnerTube => "INNERTUBE",
        StreamProviderKind.WebView => "WEBVIEW",
        StreamProviderKind.Addon => "ADDON",
        _ => "LOCAL"
    };

    public static string ToDisplayName(this StreamProviderKind kind) => kind switch
    {
        StreamProviderKind.JioSaavn => "JioSaavn",
        StreamProviderKind.InnerTube => "InnerTube",
        StreamProviderKind.WebView => "WebView",
        StreamProviderKind.Addon => "Addon",
        _ => "Unknown"
    };
}

public enum StreamRoutingMode
{
    Auto,
    JioSaavnFirst,
    InnerTubeFirst
}

public static class StreamRoutingModeExtensions
{
    public static string ToStorageString(this StreamRoutingMode mode) => mode switch
    {
        StreamRoutingMode.Auto => "auto",
        StreamRoutingMode.JioSaavnFirst => "jiosaavn_first",
        StreamRoutingMode.InnerTubeFirst => "innertube_first",
        _ => "auto"
    };

    public static StreamRoutingMode Parse(string? raw) => raw switch
    {
        "jiosaavn_first" => StreamRoutingMode.JioSaavnFirst,
        "innertube_first" => StreamRoutingMode.InnerTubeFirst,
        _ => StreamRoutingMode.Auto
    };

    public static string DisplayName(this StreamRoutingMode mode) => mode switch
    {
        StreamRoutingMode.Auto => "Auto (Auth-Aware)",
        StreamRoutingMode.JioSaavnFirst => "JioSaavn First",
        StreamRoutingMode.InnerTubeFirst => "InnerTube First",
        _ => "Auto (Auth-Aware)"
    };
}

public sealed record StreamQuery
{
    public string VideoId { get; init; } = "";
    public string Title { get; init; } = "";
    public string Artist { get; init; } = "";
    public double DurationSec { get; init; }
    public bool PreferHighQuality { get; init; } = true;
    public bool AllowWebViewFallback { get; init; } = true;

    public string DisplayLabel
    {
        get
        {
            if (!string.IsNullOrWhiteSpace(Title) && !string.IsNullOrWhiteSpace(Artist))
                return $"{Title.Trim()} — {Artist.Trim()}";
            if (!string.IsNullOrWhiteSpace(Title))
                return Title.Trim();
            return VideoId.Trim();
        }
    }
}

public sealed class ResolvedStream
{
    public required Uri Url { get; init; }
    public Dictionary<string, string> Headers { get; init; } = new(StringComparer.OrdinalIgnoreCase);
    public StreamProviderKind Provider { get; init; }
    public string Detail { get; init; } = "";
    public string MatchedId { get; init; } = "";
    public string MatchedTitle { get; init; } = "";
    public string MatchedArtist { get; init; } = "";
    public double MatchedDurationSec { get; init; }
    public double MatchScore { get; init; } = 1.0;
    public string MimeType { get; init; } = "audio/mp4";
    public int BitrateKbps { get; init; } = 128;
    public double? LoudnessDb { get; init; }
    public DateTimeOffset ResolvedAt { get; init; } = DateTimeOffset.UtcNow;
    public DateTimeOffset ExpiresAt { get; init; } = DateTimeOffset.UtcNow.AddHours(1);
    public int ProbeStatus { get; set; }
    public string ArtworkUrl { get; init; } = "";
    public long TotalBytes { get; set; }
    public double ActualKbps { get; set; }
    public int SampleRateHz { get; init; }
    public int BitDepth { get; init; }
    public string AddonId { get; init; } = "";
    public string FallbackReason { get; set; } = "";
    public int ResolveLatencyMs { get; set; }

    public bool IsLossless
    {
        get
        {
            string m = MimeType.ToLowerInvariant();
            return m.Contains("flac") || m.Contains("alac") || m.Contains("wav") || m.Contains("aiff") || m.Contains("pcm");
        }
    }

    public double EffectiveKbps => ActualKbps > 1 ? ActualKbps : BitrateKbps;

    /// <summary>Clean codec label (never displays raw container names like MP4, M4A, or WEBM).</summary>
    public string DisplayCodec
    {
        get
        {
            string m = MimeType.ToLowerInvariant();
            if (m.Contains("flac")) return "FLAC";
            if (m.Contains("alac")) return "ALAC";
            if (m.Contains("wav") || m.Contains("pcm")) return "WAV";
            if (m.Contains("aiff")) return "AIFF";
            if (m.Contains("opus") || m.Contains("webm") || m.Contains("ogg")) return "Opus";
            if (m.Contains("mp3") || m.Contains("mpeg")) return "MP3";
            if (m.Contains("mp4") || m.Contains("m4a") || m.Contains("aac")) return "AAC";
            return IsLossless ? "FLAC" : "AAC";
        }
    }

    public string QualityTier
    {
        get
        {
            if (IsLossless && (BitDepth >= 24 || SampleRateHz > 48_000)) return "Hi-Res Lossless";
            if (IsLossless) return "Lossless";
            if (EffectiveKbps >= 250) return "High";
            return "Standard";
        }
    }

    public string ActiveSourceDisplayName => Provider switch
    {
        StreamProviderKind.Addon => string.IsNullOrWhiteSpace(Detail) ? "Addon" : Detail.Split(" · ")[0].Trim(),
        StreamProviderKind.JioSaavn => "JioSaavn",
        StreamProviderKind.InnerTube => "YouTube Music",
        StreamProviderKind.WebView => "WebView Fallback",
        _ => "Unknown"
    };

    public double QualityScore
    {
        get
        {
            string m = MimeType.ToLowerInvariant();
            if (IsLossless)
            {
                return 10_000.0
                    + BitDepth * 100.0
                    + SampleRateHz / 100.0
                    + EffectiveKbps
                    + ProviderTieBreaker;
            }

            double codecBase = (m.Contains("opus") || m.Contains("webm"))
                ? 1_010.0
                : (m.Contains("mp3") || m.Contains("mpeg"))
                    ? 900.0
                    : 1_000.0;

            return codecBase
                + EffectiveKbps
                + SampleRateHz / 1_000.0
                + ProviderTieBreaker;
        }
    }

    private double ProviderTieBreaker => Provider switch
    {
        StreamProviderKind.Addon => 0.5,
        StreamProviderKind.JioSaavn => 0.2,
        StreamProviderKind.InnerTube => 0.0,
        StreamProviderKind.WebView => -100.0,
        _ => 0.0
    };

    public string QualitySummary
    {
        get
        {
            var parts = new List<string> { DisplayCodec };
            if (BitDepth > 0) parts.Add($"{BitDepth}-bit");
            if (SampleRateHz > 0) parts.Add($"{SampleRateHz / 1000.0:G}kHz");
            int kbps = (int)Math.Round(EffectiveKbps);
            if (kbps > 0) parts.Add($"{kbps} kbps");
            return string.Join(" · ", parts);
        }
    }

    public bool IsExpired => DateTimeOffset.UtcNow.AddSeconds(60) >= ExpiresAt;
}

public sealed record BridgeAttemptLog(
    StreamProviderKind Provider,
    string Detail,
    bool Ok,
    string Reason,
    int LatencyMs,
    int? ProbeStatus = null,
    DateTimeOffset Timestamp = default)
{
    public DateTimeOffset EffectiveTimestamp => Timestamp == default ? DateTimeOffset.UtcNow : Timestamp;
}

public sealed class BridgeResolutionResult
{
    public required StreamQuery Query { get; init; }
    public ResolvedStream? Stream { get; init; }
    public string? WebViewFallbackVideoId { get; init; }
    public IReadOnlyList<BridgeAttemptLog> Attempts { get; init; } = [];
    public bool UsedAuthCookies { get; init; }
    public bool UsedTokenBridge { get; init; }
    public int TotalMs { get; init; }
    public StreamRoutingMode RoutingMode { get; init; } = StreamRoutingMode.Auto;
    public IReadOnlyList<ResolvedStream> FallbackStreams { get; init; } = [];
}

public sealed class StreamBridgeException : Exception
{
    public StreamBridgeException(string message, Exception? inner = null) : base(message, inner) { }
}
