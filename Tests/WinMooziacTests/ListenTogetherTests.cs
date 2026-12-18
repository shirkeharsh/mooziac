using System.Text.Json;
using Mooziac.Core.Models;
using Mooziac.Core.Services.ListenTogether;
using Xunit;

namespace Mooziac.Tests;

public sealed class ListenTogetherTests
{
    [Fact]
    public void JamRoomState_JsonRoundTrip_PreservesAllFields()
    {
        var track = new JamTrackInfo("dQw4w9WgXcQ", "Never Gonna Give You Up", "Rick Astley", "https://example.com/art.jpg", 213.0, "Harsh");
        var queued = new JamTrackInfo("9bZkp7q19f0", "Gangnam Style", "PSY", "https://example.com/psy.jpg", 252.0, "Alex");
        var original = new JamRoomState(
            Code: "7K4M9P",
            Version: 14,
            IsPlaying: true,
            AnchorPositionSec: 42.5,
            AnchorServerMs: 1_765_000_000_000,
            PlaybackRate: 1.0,
            CurrentTrack: track,
            Queue: [queued],
            Participants: [new JamParticipant("c1", "Harsh", true), new JamParticipant("c2", "Alex", false)]);

        string json = JsonSerializer.Serialize(original);
        var decoded = JsonSerializer.Deserialize<JamRoomState>(json);
        Assert.NotNull(decoded);
        Assert.Equal(original.Code, decoded.Code);
        Assert.Equal(original.Version, decoded.Version);
        Assert.Equal(original.CurrentTrack, decoded.CurrentTrack);
        Assert.Equal(2, decoded.Participants!.Count);
        Assert.Single(decoded.Queue!);
    }

    [Fact]
    public void ExpectedPlaybackPosition_AcrossStatesAndRates()
    {
        var paused = new JamRoomState("7K4M9P", 1, false, 31.25, 1_000_000, 1.0);
        Assert.Equal(31.25, ListenTogetherLogic.ExpectedPlaybackPosition(paused, 1_045_000), 4);

        var playing = new JamRoomState("7K4M9P", 2, true, 10.0, 1_000_000, 1.0);
        Assert.Equal(18.5, ListenTogetherLogic.ExpectedPlaybackPosition(playing, 1_008_500), 4);

        var spedUp = new JamRoomState("7K4M9P", 3, true, 5.0, 1_000_000, 1.5);
        Assert.Equal(11.0, ListenTogetherLogic.ExpectedPlaybackPosition(spedUp, 1_004_000), 4);

        Assert.Equal(10.0, ListenTogetherLogic.ExpectedPlaybackPosition(playing, 999_000), 4);
    }

    [Fact]
    public void MonotonicVersionOrdering_RejectsStaleAndAcceptsParticipantDelta()
    {
        var p1 = new JamParticipant("a", "A", true);
        var p2 = new JamParticipant("b", "B", false);
        var v5 = new JamRoomState("7K4M9P", 5, true, 20, 1_000_000, Participants: [p1]);
        var staleV4 = new JamRoomState("7K4M9P", 4, false, 0, 999_000, Participants: [p1]);
        var equalV5NewParticipant = new JamRoomState("7K4M9P", 5, true, 20, 1_000_000, Participants: [p1, p2]);
        var newerV6 = new JamRoomState("7K4M9P", 6, false, 24, 1_004_000);

        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(v5, null));
        Assert.False(ListenTogetherLogic.ShouldAcceptSnapshot(staleV4, v5));
        Assert.False(ListenTogetherLogic.ShouldAcceptSnapshot(v5, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(equalV5NewParticipant, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(newerV6, v5));

        var equalV5PendingReq = v5 with { PendingRequests = [p2] };
        var equalV5Locked = v5 with { IsLocked = true };
        var equalV5QueueOnly = v5 with { QueueOnly = true };
        var equalV5VoteSkip = v5 with { SkipVotes = ["a"] };
        var differentRoomLowerV = v5 with { Code = "NEW999", Version = 1 };

        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(equalV5PendingReq, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(equalV5Locked, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(equalV5QueueOnly, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(equalV5VoteSkip, v5));
        Assert.True(ListenTogetherLogic.ShouldAcceptSnapshot(differentRoomLowerV, v5));
    }

    [Fact]
    public void DeepLinkAndRoomCodeParser_ParsesCodesAndSharers()
    {
        Assert.Equal("7K4M9P", ListenTogetherLogic.ExtractRoomCode("mooziac://jam/7K4M9P"));
        Assert.Equal("7K4M9P", ListenTogetherLogic.ExtractRoomCode("mooziac://jam/7k4m9p/"));
        Assert.Equal("7K4M9P", ListenTogetherLogic.ExtractRoomCode("https://mooziac.pages.dev/jam/7K4M9P"));
        Assert.Equal("ABC123", ListenTogetherLogic.ExtractRoomCode("https://mooziac.pages.dev/jam/abc123?utm=test#join"));
        Assert.Equal("7K4M9P", ListenTogetherLogic.ExtractRoomCode("  7k4m9p  "));
        Assert.Null(ListenTogetherLogic.ExtractRoomCode("ab"));
        Assert.Null(ListenTogetherLogic.ExtractRoomCode("   "));

        var withSharer = ListenTogetherLogic.ExtractInviteLinkInfo("mooziac://jam/7K4M9P?by=Harsh");
        Assert.Equal("7K4M9P", withSharer?.Code);
        Assert.Equal("Harsh", withSharer?.SharedBy);

        var webWithSharer = ListenTogetherLogic.ExtractInviteLinkInfo("https://mooziac.pages.dev/7k4m9p?by=Alex%20M");
        Assert.Equal("7K4M9P", webWithSharer?.Code);
        Assert.Equal("Alex M", webWithSharer?.SharedBy);

        var withoutSharer = ListenTogetherLogic.ExtractInviteLinkInfo("mooziac://jam/7K4M9P");
        Assert.Equal("7K4M9P", withoutSharer?.Code);
        Assert.Null(withoutSharer?.SharedBy);

        Assert.Equal("mooziac://jam/7K4M9P?by=Harsh", ListenTogetherLogic.InviteDeepLink("7K4M9P", "Harsh"));
        Assert.Equal("https://mooziac.pages.dev/7K4M9P?by=Alex%20M", ListenTogetherLogic.InviteWebUrl("7K4M9P", "Alex M"));
    }
}
