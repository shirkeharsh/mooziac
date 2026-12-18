using System.Text;
using Mooziac.Core.Services;
using Xunit;

namespace Mooziac.Tests;

public class PlaylistFileCodecTests
{
    [Fact]
    public void JsonRoundTripPreservesUnicodeAndEscapedPaths()
    {
        var document = new PlaylistFileCodec.Document(
            Name: "Café / 夜",
            Tracks:
            [
                new PlaylistFileCodec.Track("/Music/Québec/曲 \"live\".m4a", "夜の曲", "Björk"),
                new PlaylistFileCodec.Track("/Music/second track.mp3", "Second", "Artist")
            ]);

        byte[] data = PlaylistFileCodec.Encode(document, PlaylistFileCodec.Format.Json);
        var decoded = PlaylistFileCodec.Decode(data, "/tmp/playlist.json");

        Assert.Equal(document.Name, decoded.Document.Name);
        Assert.Equal(document.Version, decoded.Document.Version);
        Assert.Equal(document.Tracks, decoded.Document.Tracks);
        Assert.Equal(0, decoded.SkippedEntryCount);
    }

    [Fact]
    public void JsonResolvesRelativePathsAndSkipsNetworkEntries()
    {
        byte[] json = Encoding.UTF8.GetBytes("""
            {
              "version": 1,
              "name": "Road",
              "tracks": [
                { "path": "disc/song.mp3", "title": "Song", "artist": "Artist" },
                { "path": "https://example.com/stream", "title": "Stream", "artist": "Web" }
              ]
            }
            """);

        var decoded = PlaylistFileCodec.Decode(json, "/Users/me/Lists/road.json");

        Assert.Equal(
            [new PlaylistFileCodec.Track("/Users/me/Lists/disc/song.mp3", "Song", "Artist")],
            decoded.Document.Tracks);
        Assert.Equal(1, decoded.SkippedEntryCount);
    }

    [Fact]
    public void M3u8ReadsBomCrlfCommentsRelativePathsAndDuplicateEntries()
    {
        string contents = ("\uFEFF#EXTM3U\n"
            + "#PLAYLIST:Night Drive\n"
            + "# comment ignored\n"
            + "#EXTINF:231,First song\n"
            + "tracks/first song.flac\n"
            + "#EXTINF:-1,First song again\n"
            + "tracks/first song.flac\n"
            + "https://example.com/stream\n").Replace("\n", "\r\n");

        var decoded = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(contents), "/Users/me/Lists/night.m3u8");

        Assert.Equal("Night Drive", decoded.Document.Name);
        Assert.Equal(
            [
                new PlaylistFileCodec.Track("/Users/me/Lists/tracks/first song.flac", "First song"),
                new PlaylistFileCodec.Track("/Users/me/Lists/tracks/first song.flac", "First song again")
            ],
            decoded.Document.Tracks);
        Assert.Equal(1, decoded.SkippedEntryCount);
    }

    [Fact]
    public void M3u8ExportIsUtf8AndIncludesPlaylistMetadata()
    {
        var document = new PlaylistFileCodec.Document(
            Name: "夜 Drive",
            Tracks: [new PlaylistFileCodec.Track("/Music/夜 song.m4a", "Evening, live", "Artist")]);

        byte[] data = PlaylistFileCodec.Encode(document, PlaylistFileCodec.Format.M3u8);
        string contents = Encoding.UTF8.GetString(data);

        Assert.StartsWith("#EXTM3U\n#PLAYLIST:夜 Drive\n", contents);
        Assert.Contains("#EXTINF:-1,Artist - Evening, live\n/Music/夜 song.m4a\n", contents);
    }

    [Fact]
    public void JsonRejectsMalformedAndUnsupportedVersions()
    {
        var ex1 = Assert.Throws<PlaylistCodecException>(() =>
            PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes("{"), "/tmp/playlist.json"));
        Assert.Equal(PlaylistCodecErrorKind.InvalidPlaylist, ex1.Kind);

        byte[] unsupported = Encoding.UTF8.GetBytes("""{ "version": 2, "name": "Road", "tracks": [] }""");
        var ex2 = Assert.Throws<PlaylistCodecException>(() =>
            PlaylistFileCodec.Decode(unsupported, "/tmp/playlist.json"));
        Assert.Equal(PlaylistCodecErrorKind.UnsupportedVersion, ex2.Kind);
        Assert.Equal(2, ex2.UnsupportedVersionNumber);
    }

    [Fact]
    public void M3u8RejectsInvalidUtf8AndDoesNotExportMultilinePaths()
    {
        Assert.Throws<PlaylistCodecException>(() =>
            PlaylistFileCodec.Decode([0xFF, 0xFE], "/tmp/list.m3u8"));

        var document = new PlaylistFileCodec.Document(
            Name: "Playlist",
            Tracks: [new PlaylistFileCodec.Track("/Music/first\nsecond.mp3")]);
        Assert.Throws<PlaylistCodecException>(() =>
            PlaylistFileCodec.Encode(document, PlaylistFileCodec.Format.M3u8));
    }

    [Fact]
    public void M3u8FallsBackToFilenameWhenPlaylistTagMissing()
    {
        string contents = """
            #EXTM3U
            #EXTINF:120,Sample Track
            tracks/sample.mp3
            """;
        var decoded = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(contents), "/Users/me/Lists/RoadTrip.m3u8");

        Assert.Equal("RoadTrip", decoded.Document.Name);
        Assert.Single(decoded.Document.Tracks);
        Assert.Equal("/Users/me/Lists/tracks/sample.mp3", decoded.Document.Tracks[0].Path);
    }

    [Fact]
    public void UniversalImportSupportsPlsXspfCsvTxtAndGenericJson()
    {
        string pls = """
            [playlist]
            File1=https://www.youtube.com/watch?v=dQw4w9WgXcQ
            Title1=Never Gonna Give You Up
            NumberOfEntries=1
            """;
        var plsDoc = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(pls), "favs.pls");
        Assert.Single(plsDoc.Document.Tracks);
        Assert.Equal("dQw4w9WgXcQ", plsDoc.Document.Tracks[0].YtVideoId);

        string xspf = """
            <?xml version="1.0" encoding="UTF-8"?>
            <playlist version="1" xmlns="http://xspf.org/ns/0/">
              <title>XSPF Mix</title>
              <trackList>
                <track><title>Track A</title><creator>Artist A</creator><location>https://youtu.be/abcdefghijk</location></track>
              </trackList>
            </playlist>
            """;
        var xspfDoc = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(xspf), "mix.xspf");
        Assert.Equal("XSPF Mix", xspfDoc.Document.Name);
        Assert.Equal("abcdefghijk", xspfDoc.Document.Tracks[0].YtVideoId);

        string csv = """
            Track Name,Artist Name(s),URL
            "Midnight City","M83",""
            "Synthwave","Artist B","https://music.youtube.com/watch?v=12345678901"
            """;
        var csvDoc = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(csv), "spotify_export.csv");
        Assert.Equal(2, csvDoc.Document.Tracks.Count);
        Assert.Equal("Midnight City", csvDoc.Document.Tracks[0].Title);
        Assert.Equal("M83", csvDoc.Document.Tracks[0].Artist);
        Assert.Equal("12345678901", csvDoc.Document.Tracks[1].YtVideoId);

        string txt = """
            # my mix
            Daft Punk - Harder Better Faster Stronger
            https://youtu.be/dQw4w9WgXcQ
            """;
        var txtDoc = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(txt), "mix.txt");
        Assert.Equal(2, txtDoc.Document.Tracks.Count);
        Assert.Equal("dQw4w9WgXcQ", txtDoc.Document.Tracks[1].YtVideoId);

        string genericJson = """[{"title":"Song X","artist":"Artist X"}]""";
        var genDoc = PlaylistFileCodec.Decode(Encoding.UTF8.GetBytes(genericJson), "limusic.json");
        Assert.Single(genDoc.Document.Tracks);
        Assert.Equal("Song X", genDoc.Document.Tracks[0].Title);
    }
}
