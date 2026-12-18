using Mooziac.Core.Models;

namespace Mooziac.Core.Services.ListenTogether;

public sealed record JamInviteLinkInfo(string Code, string? SharedBy);

/// <summary>
/// Pure testable Listen Together / Jam room invite parser and drift-free playback timestamp calculator.
/// Mirrors ListenTogetherManager pure helpers & ListenTogetherTests.swift.
/// </summary>
public static class ListenTogetherLogic
{
    public static string? ExtractRoomCode(string? input) => ExtractInviteLinkInfo(input)?.Code;

    public static JamInviteLinkInfo? ExtractInviteLinkInfo(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        string trimmed = input.Trim();
        string candidate = trimmed;
        string? sharedBy = null;

        if (Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) && !string.IsNullOrEmpty(uri.Scheme))
        {
            string scheme = uri.Scheme.ToLowerInvariant();
            string[] segments = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (scheme == "mooziac")
            {
                string host = uri.Host;
                if (host.Equals("jam", StringComparison.OrdinalIgnoreCase) && segments.Length > 0)
                    candidate = segments[0];
                else if (host.Length >= 4 && segments.Length == 0)
                    candidate = host;
                else if (segments.Length >= 2 && segments[0].Equals("jam", StringComparison.OrdinalIgnoreCase))
                    candidate = segments[1];
                else if (segments.Length > 0)
                    candidate = segments[^1];
            }
            else
            {
                int jamIdx = Array.FindIndex(segments, s => s.Equals("jam", StringComparison.OrdinalIgnoreCase));
                if (jamIdx >= 0 && jamIdx + 1 < segments.Length)
                    candidate = segments[jamIdx + 1];
                else if (segments.Length > 0)
                    candidate = segments[^1];
            }

            string query = uri.Query.TrimStart('?');
            foreach (string pair in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
            {
                int eq = pair.IndexOf('=');
                if (eq <= 0) continue;
                string k = pair[..eq].ToLowerInvariant();
                if (k is "by" or "sharedby" or "from")
                {
                    string v = Uri.UnescapeDataString(pair[(eq + 1)..].Replace('+', ' ')).Trim();
                    if (!string.IsNullOrEmpty(v))
                        sharedBy = v.Length > 24 ? v[..24] : v;
                    break;
                }
            }
        }
        else
        {
            int jamPos = trimmed.IndexOf("/jam/", StringComparison.OrdinalIgnoreCase);
            if (jamPos >= 0)
                candidate = trimmed[(jamPos + 5)..];
        }

        int qIdx = candidate.IndexOf('?');
        if (qIdx >= 0) candidate = candidate[..qIdx];
        int fIdx = candidate.IndexOf('#');
        if (fIdx >= 0) candidate = candidate[..fIdx];

        var chars = candidate.ToUpperInvariant().Where(char.IsLetterOrDigit).ToArray();
        if (chars.Length < 4 || chars.Length > 12) return null;
        return new JamInviteLinkInfo(new string(chars), sharedBy);
    }

    public static string InviteDescription(JamInviteLinkInfo invite, JamRoomState? preview)
    {
        static string Label(string? value) => new string((value ?? "").Where(c =>
            !char.IsControl(c) && char.GetUnicodeCategory(c) != global::System.Globalization.UnicodeCategory.Format &&
            c != '\u2028' && c != '\u2029').Take(64).ToArray()).Trim();

        var room = preview?.Code == invite.Code ? preview : null;
        var host = Label(room?.Participants?.FirstOrDefault(p => p.IsHost)?.DisplayName);
        var lines = new List<string> { $"Host: {(host.Length == 0 ? "Unavailable" : host)}" };
        if (Label(invite.SharedBy) is { Length: > 0 } sharer) lines.Add($"Shared by (from link): {sharer}");
        if (room?.CurrentTrack is { } track) lines.Add($"Playing: {Label(track.Title)} — {Label(track.Artist)}");
        lines.Add("\nJoining shares your display name and playback activity with this room.");
        return string.Join("\n", lines);
    }

    public static double ExpectedPlaybackPosition(JamRoomState state, double nowMs)
    {
        if (!state.IsPlaying)
            return Math.Max(0.0, state.AnchorPositionSec);

        double elapsedSec = Math.Max(0.0, (nowMs - state.AnchorServerMs) / 1000.0);
        return Math.Max(state.AnchorPositionSec, state.AnchorPositionSec + elapsedSec * state.PlaybackRate);
    }

    public static bool ShouldAcceptSnapshot(JamRoomState incoming, JamRoomState? current)
    {
        if (current is null) return true;
        if (!string.Equals(incoming.Code, current.Code, StringComparison.Ordinal)) return true;
        if (incoming.Version > current.Version) return true;
        if (incoming.Version < current.Version) return false;

        if ((current.IsLocked ?? false) != (incoming.IsLocked ?? false)) return true;
        if ((current.QueueOnly ?? false) != (incoming.QueueOnly ?? false)) return true;
        if (!ParticipantsEqual(current.Participants, incoming.Participants)) return true;
        if (!ParticipantsEqual(current.PendingRequests, incoming.PendingRequests)) return true;
        return !StringsEqual(current.SkipVotes, incoming.SkipVotes);
    }

    private static bool ParticipantsEqual(IReadOnlyList<JamParticipant>? a, IReadOnlyList<JamParticipant>? b)
    {
        int ac = a?.Count ?? 0;
        int bc = b?.Count ?? 0;
        if (ac != bc) return false;
        for (int i = 0; i < ac; i++)
        {
            if (a![i] != b![i]) return false;
        }
        return true;
    }

    private static bool StringsEqual(IReadOnlyList<string>? a, IReadOnlyList<string>? b)
    {
        int ac = a?.Count ?? 0;
        int bc = b?.Count ?? 0;
        if (ac != bc) return false;
        for (int i = 0; i < ac; i++)
        {
            if (!string.Equals(a![i], b![i], StringComparison.Ordinal)) return false;
        }
        return true;
    }

    public static string InviteDeepLink(string code, string? sharedBy = null)
    {
        string url = $"mooziac://jam/{code.Trim().ToUpperInvariant()}";
        if (!string.IsNullOrWhiteSpace(sharedBy))
            url += "?by=" + Uri.EscapeDataString(sharedBy.Trim());
        return url;
    }

    public static string InviteWebUrl(string code, string? sharedBy = null)
    {
        string url = $"https://mooziac.pages.dev/{code.Trim().ToUpperInvariant()}";
        if (!string.IsNullOrWhiteSpace(sharedBy))
            url += "?by=" + Uri.EscapeDataString(sharedBy.Trim());
        return url;
    }
}
