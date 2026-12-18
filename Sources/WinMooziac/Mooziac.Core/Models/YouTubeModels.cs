using Mooziac.Core.Support;

namespace Mooziac.Core.Models;

public enum PlayerTheme
{
    LiquidFluid
}

public static class PlayerThemeExtensions
{
    public static string ToStorageString(this PlayerTheme _) => "Liquid Transparent Vibrancy";
}

public enum VideoQuality
{
    Auto,
    Uhd2160,
    Qhd1440,
    Fhd1080,
    Hd720,
    Large,
    Medium,
    Small,
    Tiny
}

public static class VideoQualityExtensions
{
    public static string ToStorageString(this VideoQuality q) => q switch
    {
        VideoQuality.Auto => "auto",
        VideoQuality.Uhd2160 => "hd2160",
        VideoQuality.Qhd1440 => "hd1440",
        VideoQuality.Fhd1080 => "hd1080",
        VideoQuality.Hd720 => "hd720",
        VideoQuality.Large => "large",
        VideoQuality.Medium => "medium",
        VideoQuality.Small => "small",
        VideoQuality.Tiny => "tiny",
        _ => "auto"
    };

    public static VideoQuality Parse(string? raw) => raw switch
    {
        "hd2160" => VideoQuality.Uhd2160,
        "hd1440" => VideoQuality.Qhd1440,
        "hd1080" => VideoQuality.Fhd1080,
        "hd720" => VideoQuality.Hd720,
        "large" => VideoQuality.Large,
        "medium" => VideoQuality.Medium,
        "small" => VideoQuality.Small,
        "tiny" => VideoQuality.Tiny,
        _ => VideoQuality.Auto
    };

    public static string GetDisplayName(this VideoQuality q) => q switch
    {
        VideoQuality.Auto => "Auto",
        VideoQuality.Uhd2160 => "4K (2160p)",
        VideoQuality.Qhd1440 => "1440p (2K)",
        VideoQuality.Fhd1080 => "1080p (Full HD)",
        VideoQuality.Hd720 => "720p (HD)",
        VideoQuality.Large => "480p",
        VideoQuality.Medium => "360p",
        VideoQuality.Small => "240p",
        VideoQuality.Tiny => "144p",
        _ => "Auto"
    };

    public static string GetShortLabel(this VideoQuality q) => q switch
    {
        VideoQuality.Uhd2160 => "4K",
        VideoQuality.Qhd1440 => "2K",
        VideoQuality.Fhd1080 => "FHD",
        VideoQuality.Hd720 => "HD",
        VideoQuality.Large or VideoQuality.Medium or VideoQuality.Small or VideoQuality.Tiny => "SD",
        _ => "AUTO"
    };

    public static bool Is4K(this VideoQuality q) => q == VideoQuality.Uhd2160;
}

public sealed class VideoPlaybackState
{
    public string Title { get; set; } = string.Empty;
    public string Channel { get; set; } = string.Empty;
    public string VideoId { get; set; } = string.Empty;
    public double CurrentTime { get; set; }
    public double Duration { get; set; }
    public bool IsPlaying { get; set; }
    public bool IsMuted { get; set; }
    public float Volume { get; set; } = 1.0f;
    public double PlaybackRate { get; set; } = 1.0;
    public VideoQuality CurrentQuality { get; set; } = VideoQuality.Auto;
    public List<VideoQuality> AvailableQualities { get; set; } = [];
    public bool Is4KAvailable { get; set; }
    public bool Is4KActive { get; set; }
    public bool IsAdShowing { get; set; }
    public bool IsPictureInPicture { get; set; }
    public bool IsFullscreen { get; set; }
    public bool IsTheaterMode { get; set; }
    public bool IsCaptionsActive { get; set; }
    public bool IsCaptionsAvailable { get; set; }
    public string LiveCaptionText { get; set; } = string.Empty;

    public double Progress => Duration > 0 ? Math.Clamp(CurrentTime / Duration, 0.0, 1.0) : 0.0;
    public string FormattedCurrentTime => StringHelpers.FormatTime(CurrentTime);
    public string FormattedDuration => StringHelpers.FormatTime(Duration);
    public string FormattedPlaybackSpeed => Math.Abs(PlaybackRate - 1.0) < 0.001 ? "1.0×" : $"{PlaybackRate:F2}×";
}

public sealed record ManagedExtension(
    string Id,
    string Name,
    string Version,
    bool IsEnabled,
    string RelativePath,
    string? OptionsPath = null,
    string? PopupPath = null);

public enum NativeVideoKind
{
    Video,
    Playlist
}

public sealed record NativeVideo(
    string Id,
    NativeVideoKind Kind,
    string Title,
    string Channel,
    string Meta,
    string Duration,
    string? ThumbnailUrl,
    bool IsLive,
    double Progress,
    string? FirstVideoId = null,
    string? LocalFilePath = null,
    string? ChannelBrowseId = null,
    string? ChannelUrl = null)
{
    public string? WatchUrl
    {
        get
        {
            if (!string.IsNullOrEmpty(LocalFilePath)) return LocalFilePath;
            if (Kind == NativeVideoKind.Video) return $"https://www.youtube.com/watch?v={Id}";
            if (!string.IsNullOrEmpty(FirstVideoId)) return $"https://www.youtube.com/watch?v={FirstVideoId}&list={Id}";
            if (Id.StartsWith("RD", StringComparison.Ordinal)) return $"https://www.youtube.com/watch?list={Id}";
            return $"https://www.youtube.com/playlist?list={Id}";
        }
    }
}

public sealed record NativeChip(string Title, string? Token, bool IsSelected);

public sealed record NativeChannelTab(string Title, string BrowseId, string? Params, bool IsSelected);

public sealed class NativeChannelHeader
{
    public string ChannelId { get; set; } = string.Empty;
    public string Title { get; set; } = string.Empty;
    public string Handle { get; set; } = string.Empty;
    public string SubscriberText { get; set; } = string.Empty;
    public string VideoCountText { get; set; } = string.Empty;
    public string Description { get; set; } = string.Empty;
    public string? AvatarUrl { get; set; }
    public string? BannerUrl { get; set; }
    public bool IsVerified { get; set; }
    public bool IsSubscribed { get; set; }
    public bool CanSubscribe { get; set; }
    public string? SubscribeParams { get; set; }
    public string? UnsubscribeParams { get; set; }
}

public sealed class NativeFeedPage
{
    public List<NativeVideo> Videos { get; set; } = [];
    public List<NativeChip> Chips { get; set; } = [];
    public string? Continuation { get; set; }
    public NativeChannelHeader? ChannelHeader { get; set; }
    public List<NativeChannelTab> ChannelTabs { get; set; } = [];
}

public enum NativeDestination
{
    Home,
    Shorts,
    Subscriptions,
    You,
    Library,
    Downloads,
    WatchHistory
}

public static class NativeDestinationExtensions
{
    public static string GetTitle(this NativeDestination dest) => dest switch
    {
        NativeDestination.Home => "Home",
        NativeDestination.Shorts => "Shorts",
        NativeDestination.Subscriptions => "Subscriptions",
        NativeDestination.You => "You",
        NativeDestination.Library => "Library",
        NativeDestination.Downloads => "Downloads",
        NativeDestination.WatchHistory => "Watch History",
        _ => "Home"
    };

    public static string? GetBrowseId(this NativeDestination dest) => dest switch
    {
        NativeDestination.Home => "FEwhat_to_watch",
        NativeDestination.Subscriptions => "FEsubscriptions",
        NativeDestination.You => "FEhistory",
        NativeDestination.Library => "FElibrary",
        _ => null
    };
}
