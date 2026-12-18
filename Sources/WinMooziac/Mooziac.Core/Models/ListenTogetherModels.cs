using System.Text.Json.Serialization;
using Mooziac.Core.Support;

namespace Mooziac.Core.Models;

public sealed record JamParticipant(
    [property: JsonPropertyName("clientId")] string ClientId,
    [property: JsonPropertyName("displayName")] string DisplayName,
    [property: JsonPropertyName("isHost")] bool IsHost);

public sealed record JamTrackInfo(
    [property: JsonPropertyName("videoId")] string VideoId,
    [property: JsonPropertyName("title")] string Title,
    [property: JsonPropertyName("artist")] string Artist,
    [property: JsonPropertyName("artworkUrl")] string ArtworkUrl = "",
    [property: JsonPropertyName("duration")] double Duration = 0.0,
    [property: JsonPropertyName("addedBy")] string AddedBy = "Listener");

public sealed record JamRoomState(
    [property: JsonPropertyName("code")] string Code,
    [property: JsonPropertyName("version")] int Version,
    [property: JsonPropertyName("isPlaying")] bool IsPlaying,
    [property: JsonPropertyName("anchorPositionSec")] double AnchorPositionSec,
    [property: JsonPropertyName("anchorServerMs")] double AnchorServerMs,
    [property: JsonPropertyName("playbackRate")] double PlaybackRate = 1.0,
    [property: JsonPropertyName("currentTrack")] JamTrackInfo? CurrentTrack = null,
    [property: JsonPropertyName("queue")] IReadOnlyList<JamTrackInfo>? Queue = null,
    [property: JsonPropertyName("participants")] IReadOnlyList<JamParticipant>? Participants = null,
    [property: JsonPropertyName("isLocked")] bool? IsLocked = null,
    [property: JsonPropertyName("pendingRequests")] IReadOnlyList<JamParticipant>? PendingRequests = null,
    [property: JsonPropertyName("queueOnly")] bool? QueueOnly = null,
    [property: JsonPropertyName("skipVotes")] IReadOnlyList<string>? SkipVotes = null,
    [property: JsonPropertyName("mediaMode")] string? MediaMode = null)
{
    public JamRoomState SanitizingVideoIds()
    {
        var safeCurrent = CurrentTrack is not null &&
            (string.IsNullOrEmpty(CurrentTrack.VideoId) || StringHelpers.IsValidYouTubeVideoId(CurrentTrack.VideoId))
            ? CurrentTrack
            : null;

        var safeQueue = (Queue ?? Array.Empty<JamTrackInfo>())
            .Where(t => StringHelpers.IsValidYouTubeVideoId(t.VideoId))
            .ToArray();

        return this with
        {
            CurrentTrack = safeCurrent,
            Queue = safeQueue
        };
    }
}

public enum JamConnectionKind
{
    Idle,
    Connecting,
    Connected,
    Reconnecting,
    Failed
}

public sealed record JamConnectionState(
    JamConnectionKind Kind,
    string? Code = null,
    string? ErrorMessage = null)
{
    public static JamConnectionState Idle => new(JamConnectionKind.Idle);
    public bool IsConnected => Kind == JamConnectionKind.Connected;
    public string? ActiveCode => Kind is JamConnectionKind.Connecting or JamConnectionKind.Connected or JamConnectionKind.Reconnecting
        ? Code
        : null;
}

public sealed record JamServerEnvelope(
    [property: JsonPropertyName("type")] string Type,
    [property: JsonPropertyName("state")] JamRoomState? State = null,
    [property: JsonPropertyName("t0")] double? T0 = null,
    [property: JsonPropertyName("serverNowMs")] double? ServerNowMs = null,
    [property: JsonPropertyName("command")] string? Command = null,
    [property: JsonPropertyName("fromClientId")] string? FromClientId = null,
    [property: JsonPropertyName("reason")] string? Reason = null,
    [property: JsonPropertyName("emoji")] string? Emoji = null,
    [property: JsonPropertyName("kind")] string? Kind = null,
    [property: JsonPropertyName("fromName")] string? FromName = null);

public sealed record JamCreateRoomResponse(
    [property: JsonPropertyName("code")] string Code,
    [property: JsonPropertyName("wsUrl")] string? WsUrl = null,
    [property: JsonPropertyName("inviteUrl")] string? InviteUrl = null,
    [property: JsonPropertyName("deepLink")] string? DeepLink = null,
    [property: JsonPropertyName("state")] JamRoomState? State = null);
