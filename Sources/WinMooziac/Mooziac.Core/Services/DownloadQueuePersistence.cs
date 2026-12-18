using System.Text.Json;
using System.Text.Json.Serialization;
using Mooziac.Core.Settings;

namespace Mooziac.Core.Services;

public sealed record PersistedDownloadJob(
    [property: JsonPropertyName("taskID")] string TaskId,
    [property: JsonPropertyName("ytVideoId")] string YtVideoId,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("artist")] string Artist,
    [property: JsonPropertyName("artworkUrl")] string ArtworkUrl,
    [property: JsonPropertyName("queuedAt")] DateTimeOffset QueuedAt);

/// <summary>
/// Persists pending download jobs to %LOCALAPPDATA%\Mooziac\pending_downloads.json.
/// Mirrors DownloadQueuePersistence.swift.
/// </summary>
public static class DownloadQueuePersistence
{
    public static string? CustomFilePath { get; set; }

    private static string FilePath =>
        !string.IsNullOrWhiteSpace(CustomFilePath)
            ? CustomFilePath
            : Path.Combine(SettingsService.DefaultDataDirectory, "pending_downloads.json");

    public static void Save(IReadOnlyList<PersistedDownloadJob> jobs)
    {
        try
        {
            string path = FilePath;
            string? dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            string json = JsonSerializer.Serialize(jobs);
            string tmp = path + ".tmp";
            File.WriteAllText(tmp, json);
            File.Move(tmp, path, overwrite: true);
        }
        catch
        {
            // Logged in higher layer when available
        }
    }

    public static List<PersistedDownloadJob> Load()
    {
        try
        {
            string path = FilePath;
            if (!File.Exists(path)) return [];
            string json = File.ReadAllText(path);
            return JsonSerializer.Deserialize<List<PersistedDownloadJob>>(json) ?? [];
        }
        catch
        {
            return [];
        }
    }

    public static void Clear()
    {
        try
        {
            string path = FilePath;
            if (File.Exists(path)) File.Delete(path);
        }
        catch
        {
            // Ignore
        }
    }
}
