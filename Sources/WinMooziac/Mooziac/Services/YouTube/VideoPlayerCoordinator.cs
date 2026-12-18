using System.Globalization;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Models;
using Mooziac.Core.Services.YouTube;
using Mooziac.Services.System;
using Mooziac.Views.Windows;

namespace Mooziac.Services.YouTube;

public sealed record SponsorSegmentInfo(double Start, double End, string Category);

/// <summary>
/// Central coordinator for YouTube 4K video playback, SponsorBlock segments, quality control,
/// and WebView2 JS control. Mirrors VideoPlayerCoordinator.swift.
/// </summary>
public sealed class VideoPlayerCoordinator
{
    private static readonly Lazy<VideoPlayerCoordinator> LazyInstance = new(() => new VideoPlayerCoordinator());
    public static VideoPlayerCoordinator Shared => LazyInstance.Value;

    public VideoPlaybackState CurrentState { get; private set; } = new();
    public YouTubeQualityStateLogic Quality { get; } = new();
    public List<SponsorSegmentInfo> CurrentSegments { get; private set; } = [];
    public bool IsTypingInTextField { get; private set; }
    public bool IsWindowVisible { get; set; }

    public Func<string, Task>? EvaluateJsAsync { get; set; }
    public event Action<VideoPlaybackState>? StateUpdated;
    public event Action<IReadOnlyList<SponsorSegmentInfo>>? SponsorSegmentsUpdated;

    private VideoPlayerCoordinator() { }

    public void HandleBridgeMessage(JsonElement payload)
    {
        if (payload.TryGetProperty("event", out var evtEl))
        {
            string evt = evtEl.GetString() ?? "";
            if (evt == "focusChanged")
            {
                IsTypingInTextField = payload.TryGetProperty("isEditable", out var ed) && ed.GetBoolean();
                return;
            }
            if (evt == "sponsorSkipped")
            {
                string cat = payload.TryGetProperty("category", out var cEl) ? (cEl.GetString() ?? "Sponsor") : "Sponsor";
                FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay($"⏭ Skipped {cat}");
                return;
            }
            if (evt == "sponsorSegmentsLoaded" && payload.TryGetProperty("segments", out var segArr))
            {
                var segs = new List<SponsorSegmentInfo>();
                foreach (var s in segArr.EnumerateArray())
                {
                    segs.Add(new SponsorSegmentInfo(
                        s.GetProperty("start").GetDouble(),
                        s.GetProperty("end").GetDouble(),
                        s.GetProperty("category").GetString() ?? "sponsor"));
                }
                CurrentSegments = segs;
                SponsorSegmentsUpdated?.Invoke(segs);
                return;
            }
            if (evt == "state")
            {
                var st = new VideoPlaybackState
                {
                    VideoId = payload.TryGetProperty("videoId", out var v) ? (v.GetString() ?? "") : "",
                    Title = payload.TryGetProperty("title", out var t) ? (t.GetString() ?? "") : "",
                    Channel = payload.TryGetProperty("channel", out var c) ? (c.GetString() ?? "") : "",
                    IsPlaying = payload.TryGetProperty("isPlaying", out var p) && p.GetBoolean(),
                    CurrentTime = payload.TryGetProperty("currentTime", out var ct) ? ct.GetDouble() : 0,
                    Duration = payload.TryGetProperty("duration", out var dur) ? dur.GetDouble() : 0,
                    IsAdShowing = payload.TryGetProperty("isAd", out var ad) && ad.GetBoolean(),
                    IsMuted = payload.TryGetProperty("isMuted", out var mu) && mu.GetBoolean(),
                    Volume = payload.TryGetProperty("volume", out var vol) ? (float)vol.GetDouble() : 1.0f
                };
                CurrentState = st;
                BackgroundMediaController.Shared.UpdateVideoPlaying(st.IsPlaying);

                if (payload.TryGetProperty("quality", out var qEl) && payload.TryGetProperty("availableQualities", out var avEl))
                {
                    var av = avEl.EnumerateArray().Select(x => x.GetString() ?? "").Where(x => !string.IsNullOrEmpty(x)).ToList();
                    Quality.UpdateFromWeb(qEl.GetString() ?? "auto", av);
                }

                StateUpdated?.Invoke(st);
            }
        }
    }

    public Task PlayAsync() => RunJs("var v=document.querySelector('video'); if(v) v.play();");
    public Task PauseAsync() => RunJs("var v=document.querySelector('video'); if(v) v.pause();");
    public Task TogglePlayPauseAsync() => RunJs("var v=document.querySelector('video'); if(v){ if(v.paused) v.play(); else v.pause(); }");
    public Task SeekByAsync(double sec) => RunJs($"var v=document.querySelector('video'); if(v) v.currentTime = Math.max(0, (v.currentTime||0) + {sec.ToString(CultureInfo.InvariantCulture)});");
    public Task NextVideoAsync() => RunJs("var b=document.querySelector('.ytp-next-button'); if(b) b.click();");
    public Task PreviousVideoAsync() => RunJs("history.back();");
    public Task ToggleMuteAsync() => RunJs("var v=document.querySelector('video'); if(v) v.muted = !v.muted;");
    public Task AdjustVolumeAsync(double delta) => RunJs($"var v=document.querySelector('video'); if(v) v.volume = Math.max(0, Math.min(1, v.volume + {delta.ToString(CultureInfo.InvariantCulture)}));");
    public Task ToggleSubtitlesAsync() => RunJs("var b=document.querySelector('.ytp-subtitles-button'); if(b) b.click();");
    public Task ToggleTheaterModeAsync() => RunJs("var b=document.querySelector('.ytp-size-button'); if(b) b.click();");

    public Task SetQualityAsync(VideoQuality quality)
    {
        Quality.PreferredQuality = quality;
        return RunJs($"window.__mooziacSetQuality && window.__mooziacSetQuality('{quality.ToStorageString()}');");
    }

    private Task RunJs(string code) => EvaluateJsAsync is not null ? EvaluateJsAsync(code) : Task.CompletedTask;
}
