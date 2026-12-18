using System.Text.Json;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Services.Web;
using Xunit;

namespace Mooziac.Tests;

public class UrlFilterAndYtmParserTests
{
    [Fact]
    public void UrlFilter_DetectsHttpHttpsAndMusicDomains()
    {
        Assert.True(UrlFilter.ContainsLink("https://music.youtube.com"));
        Assert.True(UrlFilter.ContainsLink("http://example.com/stream"));
        Assert.True(UrlFilter.ContainsLink("Check this out: https://spotify.com"));
        Assert.True(UrlFilter.ContainsLink("youtube.com/watch?v=123"));
        Assert.True(UrlFilter.ContainsLink("music.youtube.com/playlist?list=456"));
        Assert.True(UrlFilter.ContainsLink("youtu.be/abc123xyz"));
        Assert.True(UrlFilter.ContainsLink("https://www.youtube.com/shorts/dQw4w9WgXcQ"));
        Assert.True(UrlFilter.ContainsLink("youtube.com/shorts/abc123xyz"));
        Assert.True(UrlFilter.ContainsLink("https://www.youtube.com/embed/dQw4w9WgXcQ"));
    }

    [Fact]
    public void UrlFilter_AllowsPlainTextQueries()
    {
        Assert.False(UrlFilter.ContainsLink("Hello world!"));
        Assert.False(UrlFilter.ContainsLink("Just a simple search query"));
        Assert.False(UrlFilter.ContainsLink("The Weeknd - Blinding Lights"));
        Assert.False(UrlFilter.ContainsLink(""));
        Assert.False(UrlFilter.ContainsLink("   \n\t "));
    }

    [Fact]
    public void ParseTopTrack_HandlesTopCardShelfAndSkipsPodcast()
    {
        using var doc = JsonDocument.Parse("""
            {
              "contents": {
                "tabbedSearchResultsRenderer": {
                  "tabs": [
                    {
                      "tabRenderer": {
                        "content": {
                          "sectionListRenderer": {
                            "contents": [
                              {
                                "musicCardShelfRenderer": {
                                  "title": { "runs": [{ "text": "Some Talk Show" }] },
                                  "subtitle": { "runs": [{ "text": "Episode • 45 min" }] },
                                  "onTap": { "watchEndpoint": { "videoId": "podcast123" } }
                                }
                              },
                              {
                                "musicShelfRenderer": {
                                  "contents": [
                                    {
                                      "musicResponsiveListItemRenderer": {
                                        "playlistItemData": { "videoId": "song456" },
                                        "flexColumns": [
                                          { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Kesariya" }] } } },
                                          { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Arijit Singh • Brahmastra" }] } } }
                                        ]
                                      }
                                    }
                                  ]
                                }
                              }
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            }
            """);

        var track = YtmJsonParsers.ParseTopTrack(doc.RootElement);
        Assert.NotNull(track);
        Assert.Equal("song456", track!.VideoId);
        Assert.Equal("Kesariya", track.Title);
        Assert.Equal("Arijit Singh", track.Artist);
    }

    [Fact]
    public void ParseTopTrack_EmptyResponseReturnsNull()
    {
        using var doc = JsonDocument.Parse("{}");
        Assert.Null(YtmJsonParsers.ParseTopTrack(doc.RootElement));
    }

    [Theory]
    [InlineData("blinding lights", false, "blinding lights")]
    [InlineData("/blinding lights", true, "blinding lights")]
    [InlineData("/   blinding lights  ", true, "blinding lights")]
    [InlineData("/v blinding lights", true, "blinding lights")]
    [InlineData("/video blinding lights", true, "blinding lights")]
    [InlineData("/VIDEO  Shape of You ", true, "Shape of You")]
    [InlineData("/video", true, "")]
    [InlineData("/", true, "")]
    public void ParseSearchCommand_ParsesVideoPrefixAndQuery(string input, bool expectedVideo, string expectedQuery)
    {
        var (isVideo, query) = YtmJsonParsers.ParseSearchCommand(input);
        Assert.Equal(expectedVideo, isVideo);
        Assert.Equal(expectedQuery, query);
    }

    [Fact]
    public void ParseSearchTracks_DetectsVideoTypeFromMetadata()
    {
        using var doc = JsonDocument.Parse("""
            {
              "contents": {
                "tabbedSearchResultsRenderer": {
                  "tabs": [{
                    "tabRenderer": {
                      "content": {
                        "sectionListRenderer": {
                          "contents": [{
                            "musicShelfRenderer": {
                              "contents": [{
                                "musicResponsiveListItemRenderer": {
                                  "playlistItemData": { "videoId": "dQw4w9WgXcQ" },
                                  "navigationEndpoint": {
                                    "watchEndpoint": {
                                      "videoId": "dQw4w9WgXcQ",
                                      "watchEndpointMusicSupportedConfigs": {
                                        "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_OMV" }
                                      }
                                    }
                                  },
                                  "flexColumns": [
                                    { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Never Gonna Give You Up" }] } } },
                                    { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Rick Astley • 1.5B views • 3:33" }] } } }
                                  ]
                                }
                              }]
                            }
                          }]
                        }
                      }
                    }
                  }]
                }
              }
            }
            """);

        var list = YtmJsonParsers.ParseSearchTracks(doc.RootElement, 5);
        Assert.Single(list);
        Assert.Equal("dQw4w9WgXcQ", list[0].VideoId);
        Assert.True(list[0].IsVideo);
    }

    [Fact]
    public void ParseWatchNextQueue_ExtractsQueueItemsAndAutomix()
    {
        using var doc = System.Text.Json.JsonDocument.Parse("""
            {
              "contents": {
                "singleColumnMusicWatchNextResultsRenderer": {
                  "tabbedRenderer": {
                    "watchNextTabbedResultsRenderer": {
                      "tabs": [{
                        "tabRenderer": {
                          "content": {
                            "musicQueueRenderer": {
                              "content": {
                                "playlistPanelRenderer": {
                                  "contents": [
                                    {
                                      "playlistPanelVideoRenderer": {
                                        "videoId": "vidTrack001",
                                        "selected": true,
                                        "title": { "runs": [{ "text": "Current Song" }] },
                                        "shortBylineText": { "runs": [{ "text": "Artist A • Album X" }] },
                                        "lengthText": { "runs": [{ "text": "3:45" }] }
                                      }
                                    },
                                    {
                                      "playlistPanelVideoRenderer": {
                                        "videoId": "vidTrack002",
                                        "selected": false,
                                        "title": { "runs": [{ "text": "Next Up Song" }] },
                                        "longBylineText": { "runs": [{ "text": "Artist B" }] },
                                        "lengthText": { "runs": [{ "text": "4:12" }] }
                                      }
                                    },
                                    {
                                      "automixPreviewVideoRenderer": {
                                        "content": {
                                          "automixPlaylistVideoRenderer": {
                                            "videoId": "vidAuto0001",
                                            "title": { "runs": [{ "text": "Radio Suggestion" }] },
                                            "shortBylineText": { "runs": [{ "text": "Artist C" }] },
                                            "lengthText": { "runs": [{ "text": "2:58" }] }
                                          }
                                        }
                                      }
                                    }
                                  ]
                                }
                              }
                            }
                          }
                        }
                      }]
                    }
                  }
                }
              }
            }
            """);

        var snap = YtmJsonParsers.ParseWatchNextQueue(doc.RootElement);
        Assert.Equal(2, snap.Items.Count);
        Assert.True(snap.Items[0].IsSelected);
        Assert.Equal("Current Song", snap.Items[0].Title);
        Assert.Equal("Artist A", snap.Items[0].Artist);
        Assert.Equal("3:45", snap.Items[0].Duration);
        Assert.Equal("vidTrack002", snap.Items[1].VideoId);
        Assert.Equal("Artist B", snap.Items[1].Artist);

        Assert.Single(snap.AutomixItems);
        Assert.Equal("vidAuto0001", snap.AutomixItems[0].VideoId);
        Assert.Equal("Radio Suggestion", snap.AutomixItems[0].Title);
    }
}
