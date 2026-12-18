using System.Text.Json;

namespace Mooziac.Core.Services.UpdatesAndRatings;

public sealed record GitHubExeReleaseAsset(
    string TagName,
    string DownloadUrl,
    string? Sha256Hex,
    long SizeBytes,
    DateTimeOffset UpdatedAtUtc);

/// <summary>
/// Pure GitHub Release JSON parser &amp; SHA-256 comparison logic for standalone Mooziac.exe self-updates.
/// </summary>
public static class UpdateReleaseLogic
{
    public const long MinimumValidExeBytes = 10_000_000;

    public static string? NormalizeSha256(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        string s = raw.Trim();
        if (s.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
            s = s[7..].Trim();
        if (s.Length != 64) return null;
        foreach (char c in s)
        {
            bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
            if (!hex) return null;
        }
        return s.ToLowerInvariant();
    }

    public static GitHubExeReleaseAsset? ParseReleaseAsset(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            string tag = root.TryGetProperty("tag_name", out var tEl) ? (tEl.GetString() ?? "") : "";
            if (!root.TryGetProperty("assets", out var assets) || assets.ValueKind != JsonValueKind.Array)
                return null;

            foreach (var asset in assets.EnumerateArray())
            {
                string name = asset.TryGetProperty("name", out var nEl) ? (nEl.GetString() ?? "") : "";
                if (!name.Equals("Mooziac.exe", StringComparison.OrdinalIgnoreCase)) continue;

                string url = asset.TryGetProperty("browser_download_url", out var uEl) ? (uEl.GetString() ?? "") : "";
                if (string.IsNullOrWhiteSpace(url)) continue;

                long size = asset.TryGetProperty("size", out var sEl) && sEl.TryGetInt64(out long sv) ? sv : 0;
                string? digest = asset.TryGetProperty("digest", out var dEl) ? NormalizeSha256(dEl.GetString()) : null;
                DateTimeOffset updatedAt = DateTimeOffset.MinValue;
                if (asset.TryGetProperty("updated_at", out var upEl) &&
                    DateTimeOffset.TryParse(upEl.GetString(), out var parsed))
                {
                    updatedAt = parsed.ToUniversalTime();
                }

                return new GitHubExeReleaseAsset(tag, url, digest, size, updatedAt);
            }

            return null;
        }
        catch
        {
            return null;
        }
    }

    public static bool IsUpdateAvailable(
        string? currentExeSha256Hex,
        DateTimeOffset? currentExeWriteUtc,
        GitHubExeReleaseAsset remote)
    {
        if (remote.SizeBytes > 0 && remote.SizeBytes < MinimumValidExeBytes)
            return false;

        string? remoteSha = NormalizeSha256(remote.Sha256Hex);
        string? localSha = NormalizeSha256(currentExeSha256Hex);
        if (remoteSha is not null && localSha is not null)
            return !string.Equals(remoteSha, localSha, StringComparison.OrdinalIgnoreCase);

        if (remote.UpdatedAtUtc > DateTimeOffset.MinValue && currentExeWriteUtc.HasValue)
            return remote.UpdatedAtUtc > currentExeWriteUtc.Value.ToUniversalTime().AddMinutes(3);

        return false;
    }
}
