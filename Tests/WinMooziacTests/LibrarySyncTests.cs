using System.Text.Json;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services.ListenTogether;
using Mooziac.Core.Services.Network;
using Xunit;

namespace Mooziac.Tests;

public sealed class LibrarySyncTests
{
    [Fact]
    public void AppendsAfterGapsAndQueuesOnlyLinkedRemovals()
    {
        using var db = new LocalDatabaseManager(":memory:");
        var id = db.UpsertPlaylistFromYTM("PL1", "Music")!;
        var local = db.CreatePlaylist("Local")!;
        PlaylistItemRecord Song(string key) => new(key, id, 0, "yt", key, key, "set-" + key, key);
        foreach (var key in new[] { "a", "b", "c" }) db.AppendPlaylistItem(Song(key), fromAccount: true);
        Assert.False(db.FetchPlaylists().Single(x => x.Id == id).Dirty);
        db.RemovePlaylistItem("b", local);
        Assert.Equal(3, db.FetchPlaylistItems(id).Count);
        db.RemovePlaylistItem("b", id);
        db.RemovePlaylistItem("b", id);
        db.AppendPlaylistItem(Song("d"));
        db.AppendPlaylistItem(Song("local") with { PlaylistId = local });
        db.RemovePlaylistItem("local", local);
        Assert.Equal(new[] { 0, 2, 3 }, db.FetchPlaylistItems(id).Select(x => x.SortOrder));
        Assert.True(db.FetchPlaylists().Single(x => x.Id == id).Dirty);
        var pending = Assert.Single(db.FetchSyncTombstones());
        Assert.Equal("PL1", pending.YtPlaylistId);
        Assert.Equal("set-b", pending.YtSetVideoId);
    }

    [Fact]
    public void RelikingCancelsPendingUnlikeAndWaitsForAcknowledgement()
    {
        using var db = new LocalDatabaseManager(":memory:");
        var song = new LikedSongRecord("dQw4w9WgXcQ", "Song", "", "", "", 10, 1, false, "ytm");
        db.AddLikedSong(song);
        db.RemoveLikedSong(song.VideoId, queueUnlike: true);
        Assert.False(db.IsLikedSong(song.VideoId));
        Assert.Equal("unlike", Assert.Single(db.FetchSyncTombstones()).EntityType);
        db.AddLikedSong(song);
        Assert.Empty(db.FetchSyncTombstones());
        Assert.Single(db.FetchUnsyncedLikedSongs());
        db.SetLikedSongSynced(song.VideoId);
        Assert.Empty(db.FetchUnsyncedLikedSongs());
    }

    [Fact]
    public void NestedTrackIsNotLostToUntitledParent()
    {
        using var page = JsonDocument.Parse("""
            {"contents":[{"playlistItemData":{"videoId":"dQw4w9WgXcQ","playlistSetVideoId":"occurrence"},"title":{"simpleText":"Song"}}]}
            """);
        Assert.Equal("occurrence", Assert.Single(YtmJsonParsers.ParseTracks(page.RootElement)).SetVideoId);
    }

    [Fact]
    public void InviteShowsOnlyMatchingPreviewAndLabelsLinkText()
    {
        var info = new JamInviteLinkInfo("ABCD", "A\nB");
        var room = new JamRoomState("ABCD", 1, false, 0, 0, Participants: [new JamParticipant("1", "HostName", true)]);
        var text = ListenTogetherLogic.InviteDescription(info, room);
        Assert.Contains("HostName", text);
        Assert.Contains("(from link): AB", text);
        Assert.DoesNotContain("HostName", ListenTogetherLogic.InviteDescription(info, room with { Code = "ZZZZ" }));
    }
}
