using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Mooziac.Core.Support;

namespace Mooziac.Core.Services.Scrobbling;

public enum ScrobbleProvider
{
    LastFm,
    ListenBrainz
}

public static class ScrobbleProviderExtensions
{
    public static string ToStorageKey(this ScrobbleProvider p) => p switch
    {
        ScrobbleProvider.LastFm => "lastfm",
        ScrobbleProvider.ListenBrainz => "listenbrainz",
        _ => "lastfm"
    };

    public static string GetDisplayName(this ScrobbleProvider p) => p switch
    {
        ScrobbleProvider.LastFm => "Last.fm",
        ScrobbleProvider.ListenBrainz => "ListenBrainz",
        _ => "Last.fm"
    };
}

public sealed record ScrobbleTrack(
    string Title,
    string Artist,
    string Album = "",
    int DurationSeconds = 0,
    long StartedAtUnix = 0);

public sealed record PendingScrobble(
    [property: JsonPropertyName("provider")] string Provider,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("artist")] string Artist,
    [property: JsonPropertyName("album")] string Album,
    [property: JsonPropertyName("duration")] int DurationSeconds,
    [property: JsonPropertyName("startedAt")] long StartedAtUnix);

/// <summary>
/// Pure scrobble rules, metadata sanitization (including "- Topic"), and Last.fm api_sig MD5 computation.
/// Mirrors ScrobbleSupport.swift & LastFMService.signature.
/// </summary>
public static partial class ScrobbleRules
{
    private static readonly Regex TopicSuffixRegex = new(@"\s*-\s*Topic$", RegexOptions.IgnoreCase | RegexOptions.Compiled);

    public static double? RequiredListenTime(double duration)
    {
        if (duration < 30.0) return null;
        return Math.Min(duration * 0.5, 240.0);
    }

    public static (string Title, string Artist)? CleanedMetadata(string? title, string? artist)
    {
        string cleanT = StringHelpers.CleanSongInfo(title ?? string.Empty);
        string cleanA = TopicSuffixRegex.Replace(StringHelpers.CleanSongInfo(artist ?? string.Empty), string.Empty).Trim();
        if (string.IsNullOrWhiteSpace(cleanT) || string.IsNullOrWhiteSpace(cleanA))
            return null;
        return (cleanT, cleanA);
    }

    public static string ComputeLastFmSignature(IDictionary<string, string> parameters, string secret)
    {
        var sb = new StringBuilder();
        foreach (var kv in parameters
                     .Where(k => k.Key != "format" && k.Key != "callback")
                     .OrderBy(k => k.Key, StringComparer.Ordinal))
        {
            sb.Append(kv.Key);
            sb.Append(kv.Value);
        }
        sb.Append(secret);

        byte[] hash = MD5.HashData(Encoding.UTF8.GetBytes(sb.ToString()));
        return Convert.ToHexString(hash).ToLowerInvariant();
    }
}
