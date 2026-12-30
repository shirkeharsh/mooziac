using System.Text.Json;

namespace Mooziac.Core.Settings;

/// Versioned JSON backup/restore for non-secret settings and excluded songs/artists.
/// Wired into Mooziac Hub (`HubTab.Settings`), never the mini-player.
public static class SettingsBackupService
{
    public sealed record BackupPayload(
        int SchemaVersion,
        string ExportedAtIso,
        List<string> ExcludedSongIds,
        List<string> ExcludedArtists,
        Dictionary<string, JsonElement> Preferences);

    private static readonly string[] BlockedFragments = ["token", "cookie", "secret", "password", "auth", "sapisid"];

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };

    public static bool IsBlockedSecretKey(string key)
    {
        string lower = key.ToLowerInvariant();
        return BlockedFragments.Any(lower.Contains);
    }

    public static bool IsExcluded(string videoId, string artist, IReadOnlySet<string> excludedIds, IReadOnlySet<string> excludedArtists)
    {
        if (excludedIds.Contains(videoId)) return true;
        string lowerArtist = (artist ?? string.Empty).ToLowerInvariant();
        return excludedArtists.Any(a => a.Length > 0 && lowerArtist.Contains(a, StringComparison.OrdinalIgnoreCase));
    }

    public static string ExportJson(
        IReadOnlyDictionary<string, JsonElement> rawSettings,
        IEnumerable<string> excludedSongIds,
        IEnumerable<string> excludedArtists)
    {
        var safe = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var (key, val) in rawSettings)
        {
            if (IsBlockedSecretKey(key)) continue;
            safe[key] = val.Clone();
        }

        var payload = new BackupPayload(
            SchemaVersion: 1,
            ExportedAtIso: DateTimeOffset.UtcNow.ToString("O"),
            ExcludedSongIds: excludedSongIds.Where(s => !string.IsNullOrWhiteSpace(s)).Distinct(StringComparer.Ordinal).OrderBy(s => s, StringComparer.Ordinal).ToList(),
            ExcludedArtists: excludedArtists.Where(s => !string.IsNullOrWhiteSpace(s)).Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(s => s, StringComparer.OrdinalIgnoreCase).ToList(),
            Preferences: safe);

        return JsonSerializer.Serialize(payload, JsonOptions);
    }

    public static BackupPayload ImportJson(string json)
    {
        var parsed = JsonSerializer.Deserialize<BackupPayload>(json, JsonOptions)
                     ?? throw new InvalidDataException("Invalid backup file format.");
        var safePrefs = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        if (parsed.Preferences is not null)
        {
            foreach (var (key, val) in parsed.Preferences)
            {
                if (!IsBlockedSecretKey(key)) safePrefs[key] = val.Clone();
            }
        }
        return parsed with { Preferences = safePrefs };
    }
}
