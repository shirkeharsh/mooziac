using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Xunit;

namespace Mooziac.Tests;

public class PlaylistOrderPlannerTests
{
    [Fact]
    public void PlannerUsesFreshSnapshotAfterNewTrackIsAdded()
    {
        var local = new[] { Item("b", "video-b", null, 0), Item("a", "video-a", null, 1) };
        var beforeAdd = new[] { Track("video-a", "set-a") };
        var afterAdd = new[] { Track("video-a", "set-a"), Track("video-b", "set-b") };

        Assert.Null(PlaylistOrderPlanner.MoveActions(local, beforeAdd));
        var actions = PlaylistOrderPlanner.MoveActions(local, afterAdd);
        Assert.NotNull(actions);
        Assert.Single(actions!);
        Assert.Equal("set-b", actions![0].SetVideoId);
        Assert.Equal("set-a", actions[0].MovedSetVideoIdSuccessor);
    }

    [Fact]
    public void PlannerKeepsDuplicateVideoRowsDistinctBySetVideoId()
    {
        var local = new[]
        {
            Item("second", "same-video", "set-second", 0),
            Item("first", "same-video", "set-first", 1)
        };
        var remote = new[] { Track("same-video", "set-first"), Track("same-video", "set-second") };

        var actions = PlaylistOrderPlanner.MoveActions(local, remote);
        Assert.NotNull(actions);
        Assert.Single(actions!);
        Assert.Equal("set-second", actions![0].SetVideoId);
        Assert.Equal("set-first", actions[0].MovedSetVideoIdSuccessor);
    }

    [Fact]
    public void PlannerDoesNotReorderWhenRemoteOnlyTrackExists()
    {
        var local = new[] { Item("a", "video-a", "set-a", 0) };
        var remote = new[] { Track("video-a", "set-a"), Track("remote-only", "set-remote") };

        Assert.Null(PlaylistOrderPlanner.MoveActions(local, remote));
    }

    private static PlaylistItemRecord Item(string id, string video, string? set, int order) =>
        new(id, "playlist", order, "yt", video, video, set, id);

    private static YtmTrackRef Track(string video, string set) =>
        new(video, video, "artist", "", "", "1:00", set);
}
