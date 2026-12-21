using System.Text.Json;

namespace Mooziac.Core.Services.UpdatesAndRatings;

public sealed record GitHubExeReleaseAsset(
    string TagName,
    string DownloadUrl,
    string? Sha256Hex,
    long SizeBytes,
    DateTimeOffset UpdatedAtUtc,
    string ReleaseNotes = "");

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
            if (root.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in root.EnumerateArray())
                {
                    if (item.TryGetProperty("draft", out var dEl) && dEl.ValueKind == JsonValueKind.True) continue;
                    if (item.TryGetProperty("prerelease", out var pEl) && pEl.ValueKind == JsonValueKind.True) continue;
                    var match = ParseSingleRelease(item);
                    if (match is not null) return match;
                }
                return null;
            }
            return ParseSingleRelease(root);
        }
        catch
        {
            return null;
        }
    }

    private static GitHubExeReleaseAsset? ParseSingleRelease(JsonElement root)
    {
        string tag = root.TryGetProperty("tag_name", out var tEl) ? (tEl.GetString() ?? "") : "";
        if (tag.StartsWith("mac-", StringComparison.OrdinalIgnoreCase) ||
            tag.StartsWith("android-", StringComparison.OrdinalIgnoreCase))
            return null;
        string body = root.TryGetProperty("body", out var bEl) ? (bEl.GetString() ?? "") : "";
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

            return new GitHubExeReleaseAsset(tag, url, digest, size, updatedAt, body);
        }

        return null;
    }

    public static bool IsUpdateAvailable(
        string? currentExeSha256Hex,
        DateTimeOffset? currentExeWriteUtc,
        GitHubExeReleaseAsset remote,
        string? currentVersion = null)
    {
        if (remote.SizeBytes > 0 && remote.SizeBytes < MinimumValidExeBytes)
            return false;

        if (!string.IsNullOrWhiteSpace(currentVersion) &&
            TryParseRemoteVersion(remote, out var remoteVer) &&
            Version.TryParse(currentVersion.TrimStart('v', 'V'), out var localVer))
        {
            return remoteVer > localVer;
        }

        string? remoteSha = NormalizeSha256(remote.Sha256Hex);
        string? localSha = NormalizeSha256(currentExeSha256Hex);
        if (remoteSha is not null && localSha is not null)
            return !string.Equals(remoteSha, localSha, StringComparison.OrdinalIgnoreCase);

        if (remote.UpdatedAtUtc > DateTimeOffset.MinValue && currentExeWriteUtc.HasValue)
            return remote.UpdatedAtUtc > currentExeWriteUtc.Value.ToUniversalTime().AddMinutes(3);

        return false;
    }

    private static bool TryParseRemoteVersion(GitHubExeReleaseAsset remote, out Version version)
    {
        // Check release notes for "### Windows (vX.Y.Z)" first, then fall back to TagName (e.g. "v1.3.0")
        var winMatch = System.Text.RegularExpressions.Regex.Match(
            remote.ReleaseNotes ?? "",
            @"###\s*Windows\s*\(\s*v?(\d+\.\d+(?:\.\d+)?)\s*\)",
            System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (winMatch.Success && Version.TryParse(winMatch.Groups[1].Value, out version!))
            return true;

        string tag = (remote.TagName ?? "").Trim();
        if (tag.StartsWith("win-", StringComparison.OrdinalIgnoreCase))
            tag = tag[4..];
        tag = tag.TrimStart('v', 'V');
        if (Version.TryParse(tag, out version!))
            return true;

        version = new Version(0, 0, 0);
        return false;
    }

    private static string ExtractPlatformSection(string raw, string platform)
    {
        var lines = raw.Split(new[] { "\r\n", "\n" }, StringSplitOptions.None);
        bool hasPlatformHeadings = lines.Any(line =>
        {
            string t = line.Trim().ToLowerInvariant();
            return (t.StartsWith("## ") || t.StartsWith("### "))
                && (t.Contains("macos") || t.Contains("windows") || t.Contains("android"));
        });
        if (!hasPlatformHeadings) return raw;

        var picked = new List<string>();
        bool inTarget = false;
        foreach (string line in lines)
        {
            string t = line.Trim().ToLowerInvariant();
            if (t.StartsWith("## ") || t.StartsWith("### "))
            {
                if (t.Contains(platform, StringComparison.Ordinal))
                {
                    inTarget = true;
                    continue;
                }
                if (inTarget) break;
            }
            else if (inTarget)
            {
                picked.Add(line);
            }
        }
        return picked.Count > 0 ? string.Join("\n", picked) : raw;
    }

    public static string FormatCompactReleaseNotes(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
            return "• Performance improvements and bug fixes.";

        string scoped = ExtractPlatformSection(raw, "windows");
        var filtered = new List<string>();
        bool skippingCredits = false;

        foreach (string rawLine in scoped.Split(new[] { "\r\n", "\n" }, StringSplitOptions.None))
        {
            string line = rawLine.Trim();
            if (line.StartsWith('#'))
            {
                string lower = line.ToLowerInvariant();
                skippingCredits = lower.Contains("special thanks")
                    || lower.Contains("contributors")
                    || lower.Contains("full changelog");
                continue;
            }
            if (skippingCredits) continue;
            if (string.IsNullOrEmpty(line)
                || line.StartsWith("---")
                || line.StartsWith('|')
                || line.Contains("Minimum System Requirements", StringComparison.Ordinal)
                || line.Contains("buymeacoffee.com", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
                filtered.Add("• " + line[2..]);
            else if (line.StartsWith("•", StringComparison.Ordinal))
                filtered.Add(line);
            else
                filtered.Add("• " + line);
        }

        return filtered.Count > 0
            ? string.Join(Environment.NewLine, filtered)
            : "• Performance improvements and bug fixes.";
    }
}
