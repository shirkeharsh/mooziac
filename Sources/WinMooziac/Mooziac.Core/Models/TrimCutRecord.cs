using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace Mooziac.Core.Models;

public enum SmartTrimMediaKind
{
    LocalAudio,
    OnlineMusic,
    LocalVideo,
    OnlineYouTube
}

public static class SmartTrimMediaKindExtensions
{
    public static string ToStorageString(this SmartTrimMediaKind kind) => kind switch
    {
        SmartTrimMediaKind.LocalAudio => "localAudio",
        SmartTrimMediaKind.OnlineMusic => "onlineMusic",
        SmartTrimMediaKind.LocalVideo => "localVideo",
        SmartTrimMediaKind.OnlineYouTube => "onlineYouTube",
        _ => "localAudio"
    };

    public static SmartTrimMediaKind Parse(string? raw) => raw switch
    {
        "onlineMusic" => SmartTrimMediaKind.OnlineMusic,
        "localVideo" => SmartTrimMediaKind.LocalVideo,
        "onlineYouTube" => SmartTrimMediaKind.OnlineYouTube,
        _ => SmartTrimMediaKind.LocalAudio
    };
}

public enum SmartTrimPreset
{
    ChorusHook,
    Ringtone30s,
    CleanIntroOutro,
    BestMoment,
    Vertical9x16,
    Custom
}

public static class SmartTrimPresetExtensions
{
    public static string ToDisplayName(this SmartTrimPreset preset) => preset switch
    {
        SmartTrimPreset.ChorusHook => "Chorus Hook",
        SmartTrimPreset.Ringtone30s => "30s Ringtone",
        SmartTrimPreset.CleanIntroOutro => "Clean Intro/Outro",
        SmartTrimPreset.BestMoment => "Best Moment",
        SmartTrimPreset.Vertical9x16 => "9:16 Vertical",
        _ => "Custom"
    };
}

public sealed record NormalizedCropRect
{
    public double X { get; init; }
    public double Y { get; init; }
    public double Width { get; init; }
    public double Height { get; init; }

    public NormalizedCropRect(double x, double y, double width, double height)
    {
        X = Math.Clamp(x, 0.0, 1.0);
        Y = Math.Clamp(y, 0.0, 1.0);
        Width = Math.Clamp(width, 0.05, 1.0 - X);
        Height = Math.Clamp(height, 0.05, 1.0 - Y);
    }

    public static NormalizedCropRect CenteredVertical9x16(double sourceAspectRatio = 16.0 / 9.0)
    {
        const double targetAspect = 9.0 / 16.0;
        double safeSource = Math.Max(0.2, sourceAspectRatio);
        if (safeSource > targetAspect)
        {
            double normWidth = Math.Min(1.0, targetAspect / safeSource);
            return new NormalizedCropRect((1.0 - normWidth) * 0.5, 0.0, normWidth, 1.0);
        }

        double normHeight = Math.Min(1.0, safeSource / targetAspect);
        return new NormalizedCropRect(0.0, (1.0 - normHeight) * 0.5, 1.0, normHeight);
    }
}

public sealed record TrimCutRecord
{
    public string MediaKey { get; init; }
    public SmartTrimMediaKind MediaKind { get; init; }
    public string Title { get; init; }
    public double StartTime { get; init; }
    public double EndTime { get; init; }
    public double FadeInDuration { get; init; }
    public double FadeOutDuration { get; init; }
    public bool IsLoopEnabled { get; init; }
    public bool IsPlaybackActive { get; init; }
    public string PresetName { get; init; }
    public NormalizedCropRect? CropRect { get; init; }
    public double UpdatedAt { get; init; }

    public double Duration => Math.Max(0.0, EndTime - StartTime);

    public TrimCutRecord(
        string mediaKey,
        SmartTrimMediaKind mediaKind,
        string title = "",
        double startTime = 0.0,
        double endTime = 0.2,
        double fadeInDuration = 0.35,
        double fadeOutDuration = 0.50,
        bool isLoopEnabled = false,
        bool isPlaybackActive = true,
        string presetName = "Custom",
        NormalizedCropRect? cropRect = null,
        double? updatedAt = null)
    {
        double safeStart = Math.Max(0.0, startTime);
        double safeEnd = Math.Max(safeStart + 0.2, endTime);
        MediaKey = mediaKey;
        MediaKind = mediaKind;
        Title = title;
        StartTime = safeStart;
        EndTime = safeEnd;
        FadeInDuration = Math.Clamp(fadeInDuration, 0.0, 5.0);
        FadeOutDuration = Math.Clamp(fadeOutDuration, 0.0, 5.0);
        IsLoopEnabled = isLoopEnabled;
        IsPlaybackActive = isPlaybackActive;
        PresetName = presetName;
        CropRect = cropRect;
        UpdatedAt = updatedAt ?? DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    }

    public static string MakeMediaKey(
        string? videoId = null,
        string? trackId = null,
        string? filePath = null,
        string title = "",
        string artist = "")
    {
        if (!string.IsNullOrWhiteSpace(videoId)) return $"VID_{videoId.Trim()}";
        if (!string.IsNullOrWhiteSpace(trackId)) return $"LOCAL_{trackId.Trim()}";
        if (!string.IsNullOrWhiteSpace(filePath)) return $"PATH_{filePath}";
        return $"META_{title.Trim().ToLowerInvariant()}_{artist.Trim().ToLowerInvariant()}";
    }
}

public static class TrimCutSqliteStore
{
    public static string CreateTableSql(string tableName) => $"""
        CREATE TABLE IF NOT EXISTS {tableName} (
            media_key TEXT PRIMARY KEY,
            media_kind TEXT NOT NULL,
            title TEXT NOT NULL DEFAULT '',
            start_time REAL NOT NULL,
            end_time REAL NOT NULL,
            fade_in REAL NOT NULL DEFAULT 0.35,
            fade_out REAL NOT NULL DEFAULT 0.50,
            is_loop_enabled INTEGER NOT NULL DEFAULT 0,
            is_playback_active INTEGER NOT NULL DEFAULT 1,
            preset_name TEXT NOT NULL DEFAULT 'Custom',
            crop_json TEXT,
            updated_at REAL NOT NULL
        );
        """;

    public static bool Upsert(SqliteConnection conn, string tableName, TrimCutRecord record)
    {
        if (string.IsNullOrEmpty(record.MediaKey)) return false;

        using var cmd = conn.CreateCommand();
        cmd.CommandText = $"""
            INSERT OR REPLACE INTO {tableName}
            (media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at)
            VALUES ($key, $kind, $title, $start, $end, $fadeIn, $fadeOut, $loop, $active, $preset, $crop, $updated);
            """;
        cmd.Parameters.AddWithValue("$key", record.MediaKey);
        cmd.Parameters.AddWithValue("$kind", record.MediaKind.ToStorageString());
        cmd.Parameters.AddWithValue("$title", record.Title);
        cmd.Parameters.AddWithValue("$start", record.StartTime);
        cmd.Parameters.AddWithValue("$end", record.EndTime);
        cmd.Parameters.AddWithValue("$fadeIn", record.FadeInDuration);
        cmd.Parameters.AddWithValue("$fadeOut", record.FadeOutDuration);
        cmd.Parameters.AddWithValue("$loop", record.IsLoopEnabled ? 1 : 0);
        cmd.Parameters.AddWithValue("$active", record.IsPlaybackActive ? 1 : 0);
        cmd.Parameters.AddWithValue("$preset", record.PresetName);
        cmd.Parameters.AddWithValue("$crop", record.CropRect is null ? DBNull.Value : JsonSerializer.Serialize(record.CropRect));
        cmd.Parameters.AddWithValue("$updated", record.UpdatedAt);
        return cmd.ExecuteNonQuery() > 0;
    }

    public static TrimCutRecord? Fetch(SqliteConnection conn, string tableName, string mediaKey)
    {
        if (string.IsNullOrEmpty(mediaKey)) return null;
        using var cmd = conn.CreateCommand();
        cmd.CommandText = $"""
            SELECT media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at
            FROM {tableName} WHERE media_key = $key LIMIT 1;
            """;
        cmd.Parameters.AddWithValue("$key", mediaKey);
        using var reader = cmd.ExecuteReader();
        return reader.Read() ? ReadRow(reader) : null;
    }

    public static List<TrimCutRecord> FetchAll(SqliteConnection conn, string tableName)
    {
        var results = new List<TrimCutRecord>();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = $"""
            SELECT media_key, media_kind, title, start_time, end_time, fade_in, fade_out, is_loop_enabled, is_playback_active, preset_name, crop_json, updated_at
            FROM {tableName} ORDER BY updated_at DESC;
            """;
        using var reader = cmd.ExecuteReader();
        while (reader.Read())
        {
            results.Add(ReadRow(reader));
        }
        return results;
    }

    public static bool Delete(SqliteConnection conn, string tableName, string mediaKey)
    {
        if (string.IsNullOrEmpty(mediaKey)) return false;
        using var cmd = conn.CreateCommand();
        cmd.CommandText = $"DELETE FROM {tableName} WHERE media_key = $key;";
        cmd.Parameters.AddWithValue("$key", mediaKey);
        return cmd.ExecuteNonQuery() > 0;
    }

    private static TrimCutRecord ReadRow(SqliteDataReader reader)
    {
        NormalizedCropRect? crop = null;
        if (!reader.IsDBNull(10))
        {
            try
            {
                crop = JsonSerializer.Deserialize<NormalizedCropRect>(reader.GetString(10));
            }
            catch
            {
                crop = null;
            }
        }

        return new TrimCutRecord(
            mediaKey: reader.GetString(0),
            mediaKind: SmartTrimMediaKindExtensions.Parse(reader.GetString(1)),
            title: reader.GetString(2),
            startTime: reader.GetDouble(3),
            endTime: reader.GetDouble(4),
            fadeInDuration: reader.GetDouble(5),
            fadeOutDuration: reader.GetDouble(6),
            isLoopEnabled: reader.GetInt32(7) != 0,
            isPlaybackActive: reader.GetInt32(8) != 0,
            presetName: reader.GetString(9),
            cropRect: crop,
            updatedAt: reader.GetDouble(11));
    }
}
