import XCTest
@testable import Mooziac

final class CueSheetParserTests: XCTestCase {
    func testParsesUtf8CueWithFrameTiming() {
        let cue = """
        PERFORMER "Artist"
        TITLE "Album"
        FILE "album.flac" WAVE
          TRACK 01 AUDIO
            TITLE "First"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Second"
            INDEX 01 03:20:38
        """
        let sheet = CueSheetParser.parse(content: cue, audioDuration: 300.0)
        XCTAssertEqual(sheet.detectedEncoding, "UTF-8")
        XCTAssertEqual(sheet.albumTitle, "Album")
        XCTAssertEqual(sheet.tracks.count, 2)
        XCTAssertEqual(sheet.tracks[0].startTime, 0.0, accuracy: 0.01)
        XCTAssertEqual(sheet.tracks[0].endTime, 200.506, accuracy: 0.02)
        XCTAssertEqual(sheet.tracks[1].endTime, 300.0, accuracy: 0.01)
    }

    func testDecodesCp1251CyrillicCue() {
        let text = "PERFORMER \"Кино\"\nTITLE \"Группа крови\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"Группа крови\"\nINDEX 01 00:00:00\n"
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsCyrillic.rawValue)))
        let data = text.data(using: enc)!
        let sheet = CueSheetParser.parse(data: data)
        XCTAssertEqual(sheet.detectedEncoding, "windows-1251")
        XCTAssertEqual(sheet.albumPerformer, "Кино")
        XCTAssertEqual(sheet.tracks[0].title, "Группа крови")
    }

    func testDecodesShiftJisJapaneseCue() {
        let text = "PERFORMER \"宇多田ヒカル\"\nTITLE \"First Love\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"ぼくはくま\"\nINDEX 01 00:00:00\n"
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS.rawValue)))
        let data = text.data(using: enc)!
        let sheet = CueSheetParser.parse(data: data)
        XCTAssertEqual(sheet.detectedEncoding, "Shift_JIS")
        XCTAssertEqual(sheet.albumPerformer, "宇多田ヒカル")
        XCTAssertEqual(sheet.tracks[0].title, "ぼくはくま")
    }

    func testDecodesGbkChineseCue() {
        let text = "PERFORMER \"周杰伦\"\nTITLE \"范特西\"\nFILE \"album.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"爱在西元前\"\nINDEX 01 00:00:00\n"
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let data = text.data(using: enc)!
        let sheet = CueSheetParser.parse(data: data)
        XCTAssertEqual(sheet.detectedEncoding, "GBK")
        XCTAssertEqual(sheet.albumPerformer, "周杰伦")
        XCTAssertEqual(sheet.tracks[0].title, "爱在西元前")
    }

    func testBuildsRecursiveFolderTree() {
        let url = URL(fileURLWithPath: "/tmp/album.flac")
        let tracks = [
            LocalTrack(id: "1", title: "01 - Opening", artist: "Band", fileURL: url, folderPath: "Rock/Band/(2020) Debut"),
            LocalTrack(id: "2", title: "02 - Closing", artist: "Band", fileURL: url, folderPath: "Rock/Band/(2020) Debut"),
            LocalTrack(id: "3", title: "01 - Intro", artist: "Other", fileURL: url, folderPath: "Jazz/Other/(2019) Live"),
        ]
        let root = CueSheetParser.buildFolderTree(tracks: tracks)
        XCTAssertEqual(root.subfolders.count, 2)
        let rock = root.subfolders.first { $0.name == "Rock" }
        XCTAssertEqual(rock?.totalTracks, 2)
        XCTAssertEqual(rock?.subfolders.first?.name, "Band")
        XCTAssertEqual(rock?.subfolders.first?.subfolders.first?.name, "(2020) Debut")
    }
}
