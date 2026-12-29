import Foundation

/// One card in the native feed: a video or a playlist.
struct NativeVideo: Hashable {
    enum Kind: Hashable { case video, playlist }

    let id: String
    let kind: Kind
    let title: String
    let channel: String
    let meta: String          // "1.2M views · 3 days ago"
    let duration: String      // "12:34" or "LIVE"
    let thumbnailURL: URL?
    let isLive: Bool
    let progress: Double      // 0...1, how much of it the user already watched
    let firstVideoId: String?
    let localFileURL: URL?
    let channelBrowseId: String?
    let channelURL: URL?
    var resumeSeconds = 0     // open the video at this position

    init(
        id: String,
        kind: Kind,
        title: String,
        channel: String,
        meta: String,
        duration: String,
        thumbnailURL: URL?,
        isLive: Bool,
        progress: Double,
        firstVideoId: String? = nil,
        localFileURL: URL? = nil,
        channelBrowseId: String? = nil,
        channelURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.channel = channel
        self.meta = meta
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.progress = progress
        self.firstVideoId = firstVideoId
        self.localFileURL = localFileURL
        self.channelBrowseId = channelBrowseId
        self.channelURL = channelURL
    }

    var watchURL: URL? {
        if let localFileURL { return localFileURL }
        switch kind {
        case .video:
            let start = resumeSeconds > 0 ? "&t=\(resumeSeconds)s" : ""
            return URL(string: "https://www.youtube.com/watch?v=\(id)\(start)")
        case .playlist:
            if let videoId = firstVideoId, !videoId.isEmpty {
                return URL(string: "https://www.youtube.com/watch?v=\(videoId)&list=\(id)")
            }
            if id.hasPrefix("RD") {
                return URL(string: "https://www.youtube.com/watch?list=\(id)")
            }
            return URL(string: "https://www.youtube.com/playlist?list=\(id)")
        }
    }
}

struct NativeChip: Hashable {
    let title: String
    let token: String?
    let isSelected: Bool
}

struct NativeChannelTab: Hashable {
    let title: String
    let browseId: String
    let params: String?
    let isSelected: Bool
}

struct NativeChannelHeader: Equatable {
    let channelId: String
    let title: String
    let handle: String
    let subscriberText: String
    let videoCountText: String
    let description: String
    let avatarURL: URL?
    let bannerURL: URL?
    let isVerified: Bool
    var isSubscribed: Bool
    var canSubscribe: Bool
    var subscribeParams: String?
    var unsubscribeParams: String?
}

struct NativeSearchFilter {
    let title: String
    let params: String?
    let isSelected: Bool
}

struct NativeSearchFilterGroup {
    let title: String
    let filters: [NativeSearchFilter]
}

struct NativeFeedPage {
    var searchFilters: [NativeSearchFilterGroup] = []
    var videos: [NativeVideo] = []
    var chips: [NativeChip] = []
    var continuation: String?
    var channelHeader: NativeChannelHeader?
    var channelTabs: [NativeChannelTab] = []
}

enum NativeDestination: Int, CaseIterable {
    case home, shorts, subscriptions, you, library, downloads, watchHistory

    var title: String {
        switch self {
        case .home: return "Home"
        case .shorts: return "Shorts"
        case .subscriptions: return "Subscriptions"
        case .you: return "You"
        case .library: return "Library"
        case .downloads: return "Downloads"
        case .watchHistory: return "Watch History"
        }
    }

    /// SF Symbol names, first one that exists on this macOS wins.
    var symbolCandidates: [String] {
        switch self {
        case .home: return ["house.fill", "house"]
        case .shorts: return ["bolt.fill", "bolt"]
        case .subscriptions: return ["rectangle.stack.fill", "square.stack.fill"]
        case .you: return ["person.crop.circle", "person.circle"]
        case .library: return ["books.vertical", "books.vertical.fill"]
        case .downloads: return ["arrow.down.circle.fill", "arrow.down.circle"]
        case .watchHistory: return ["clock.arrow.circlepath", "clock.fill", "clock"]
        }
    }

    /// Shorts opens the web player; Downloads and Watch History are local.
    var browseId: String? {
        switch self {
        case .home: return "FEwhat_to_watch"
        case .shorts: return nil
        case .subscriptions: return "FEsubscriptions"
        case .you: return "FEhistory"
        case .library: return "FElibrary"
        case .downloads, .watchHistory: return nil
        }
    }
}
