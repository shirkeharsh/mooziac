using Mooziac.Core.Models;

namespace Mooziac.Core.Services;

public sealed record YtmTrackRef(
    string VideoId,
    string Title,
    string Artist = "",
    string Album = "",
    string ArtworkUrl = "",
    string Duration = "",
    string? SetVideoId = null,
    bool IsVideo = false);

public sealed record PlaylistMoveAction(
    string Action,
    string SetVideoId,
    string MovedSetVideoIdSuccessor);

/// <summary>
/// Resolves remote YouTube Music playlist items to local items and computes
/// ACTION_MOVE_VIDEO_BEFORE reorder operations.
/// Exact parity with PlaylistOrderPlanner in PlaylistSyncManager.swift.
/// </summary>
public static class PlaylistOrderPlanner
{
    public static List<(PlaylistItemRecord Item, string SetVideoId)>? Matches(
        IReadOnlyList<PlaylistItemRecord> localItems,
        IReadOnlyList<YtmTrackRef> remoteTracks,
        bool requireComplete = true)
    {
        if (remoteTracks.Any(t => string.IsNullOrEmpty(t.SetVideoId)))
            return null;

        bool[] unusedRemote = Enumerable.Repeat(true, remoteTracks.Count).ToArray();
        var result = new List<(PlaylistItemRecord, string)>();

        foreach (var item in localItems.OrderBy(i => i.SortOrder))
        {
            if (string.IsNullOrEmpty(item.YtVideoId)) continue;
            string videoId = item.YtVideoId;

            int matchIndex = -1;
            if (!string.IsNullOrEmpty(item.YtSetVideoId))
            {
                for (int i = 0; i < remoteTracks.Count; i++)
                {
                    if (unusedRemote[i] &&
                        remoteTracks[i].SetVideoId == item.YtSetVideoId &&
                        remoteTracks[i].VideoId == videoId)
                    {
                        matchIndex = i;
                        break;
                    }
                }
            }

            if (matchIndex < 0)
            {
                for (int i = 0; i < remoteTracks.Count; i++)
                {
                    if (unusedRemote[i] && remoteTracks[i].VideoId == videoId)
                    {
                        matchIndex = i;
                        break;
                    }
                }
            }

            if (matchIndex < 0) return null;
            string? setVideoId = remoteTracks[matchIndex].SetVideoId;
            if (string.IsNullOrEmpty(setVideoId)) return null;

            unusedRemote[matchIndex] = false;
            result.Add((item, setVideoId));
        }

        if (requireComplete && unusedRemote.Any(u => u))
            return null;

        return result;
    }

    public static List<PlaylistMoveAction>? MoveActions(
        IReadOnlyList<PlaylistItemRecord> localItems,
        IReadOnlyList<YtmTrackRef> remoteTracks)
    {
        var matches = Matches(localItems, remoteTracks);
        if (matches is null) return null;

        var desired = matches.Select(m => m.SetVideoId).ToList();
        var current = remoteTracks
            .Where(t => !string.IsNullOrEmpty(t.SetVideoId))
            .Select(t => t.SetVideoId!)
            .ToList();

        if (desired.Count < 2 || desired.Count != current.Count || desired.SequenceEqual(current))
            return [];

        var actions = new List<PlaylistMoveAction>();
        for (int i = desired.Count - 2; i >= 0; i--)
        {
            actions.Add(new PlaylistMoveAction(
                Action: "ACTION_MOVE_VIDEO_BEFORE",
                SetVideoId: desired[i],
                MovedSetVideoIdSuccessor: desired[i + 1]));
        }
        return actions;
    }
}
