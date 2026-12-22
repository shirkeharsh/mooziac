import Foundation

public struct CueTrack: Equatable {
    public let number: Int
    public let title: String
    public let performer: String
    public let fileName: String
    public let startTime: Double
    public let endTime: Double

    public init(number: Int, title: String, performer: String, fileName: String, startTime: Double, endTime: Double = -1.0) {
        self.number = number
        self.title = title
        self.performer = performer
        self.fileName = fileName
        self.startTime = startTime
        self.endTime = endTime
    }
}

public struct CueSheet: Equatable {
    public let albumTitle: String
    public let albumPerformer: String
    public let tracks: [CueTrack]
    public let detectedEncoding: String
}

public struct LocalFolderNode {
    public let name: String
    public let path: String
    public let subfolders: [LocalFolderNode]
    public let tracks: [LocalTrack]

    public var totalTracks: Int {
        tracks.count + subfolders.reduce(0) { $0 + $1.totalTracks }
    }

    public func allTracksRecursive() -> [LocalTrack] {
        tracks + subfolders.flatMap { $0.allTracksRecursive() }
    }
}

public enum CueSheetParser {
    private static let candidateEncodings: [(name: String, encoding: String.Encoding)] = [
        ("windows-1251", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsCyrillic.rawValue)))),
        ("GBK", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))),
        ("Shift_JIS", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS.rawValue)))),
        ("EUC-KR", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))),
        ("windows-1252", .windowsCP1252),
    ]

    /// Decodes raw CUE bytes using BOM -> strict UTF-8 -> scored legacy charset fallback (cp1251/GBK/Shift-JIS).
    public static func decodeWithEncodingFallback(_ data: Data) -> (text: String, encoding: String) {
        if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF,
           let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return (s, "UTF-8")
        }
        if data.count >= 2, data[0] == 0xFF, data[1] == 0xFE,
           let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return (s, "UTF-16LE")
        }
        if data.count >= 2, data[0] == 0xFE, data[1] == 0xFF,
           let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return (s, "UTF-16BE")
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return (utf8, "UTF-8")
        }

        var bestText: String?
        var bestName = "windows-1252"
        var bestScore = Int.min

        for candidate in candidateEncodings {
            guard let decoded = String(data: data, encoding: candidate.encoding) else { continue }
            let score = scoreDecodedText(decoded, charsetName: candidate.name)
            if score > bestScore {
                bestScore = score
                bestText = decoded
                bestName = candidate.name
            }
        }

        return (bestText ?? String(decoding: data, as: UTF8.self), bestName)
    }

    private static func scoreDecodedText(_ text: String, charsetName: String) -> Int {
        var score = 0
        var cjk = 0
        var kana = 0
        var hangul = 0
        var cyrillic = 0
        var cyrillicLower = 0
        var cyrillicUpper = 0
        var highLatin = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v == 0xFFFD {
                score -= 50
            } else if v < 0x20 && v != 0x0A && v != 0x0D && v != 0x09 {
                score -= 30
            } else if (0x0400...0x04FF).contains(v) {
                cyrillic += 1
                if (0x0430...0x044F).contains(v) || v == 0x0451 { cyrillicLower += 1 }
                else if (0x0410...0x042F).contains(v) || v == 0x0401 { cyrillicUpper += 1 }
                score += 3
            } else if (0x3040...0x30FF).contains(v) {
                kana += 1
                score += 11
            } else if (0xAC00...0xD7AF).contains(v) {
                hangul += 1
                score += 9
            } else if (0x4E00...0x9FFF).contains(v) {
                cjk += 1
                score += 8
            } else if (0x00C0...0x00FF).contains(v) {
                highLatin += 1
                score += 1
            } else if (0xFF61...0xFF9F).contains(v) || (0x0080...0x00BF).contains(v) {
                score -= 2
            }
        }

        switch charsetName {
        case "windows-1251":
            if cyrillic > 0 { score += (cyrillicLower >= cyrillicUpper ? 25 : -25) }
        case "Shift_JIS": if kana > 0 && hangul == 0 { score += 45 }
        case "GBK": if cjk > 0 && kana == 0 && hangul == 0 { score += 30 }
        case "EUC-KR": if hangul > 0 && hangul >= cjk * 2 { score += 35 }
        case "windows-1252": if highLatin > 0 && cjk == 0 && cyrillic == 0 && kana == 0 { score += 5 }
        default: break
        }

        return score
    }

    public static func parseFile(at url: URL, audioDuration: Double = -1.0) throws -> CueSheet {
        let data = try Data(contentsOf: url)
        return parse(data: data, audioDuration: audioDuration)
    }

    public static func parse(data: Data, audioDuration: Double = -1.0) -> CueSheet {
        let (text, encoding) = decodeWithEncodingFallback(data)
        return parse(content: text, audioDuration: audioDuration, encoding: encoding)
    }

    public static func parse(content: String, audioDuration: Double = -1.0, encoding: String = "UTF-8") -> CueSheet {
        var albumTitle = ""
        var albumPerformer = ""
        var currentFile = ""
        var inTrack = false
        var trackNum = 0
        var trackTitle = ""
        var trackPerformer = ""
        var trackStart = -1.0
        var rawTracks: [CueTrack] = []

        func flushTrack() {
            if inTrack && trackStart >= 0.0 {
                let title = trackTitle.isEmpty ? String(format: "Track %02d", trackNum) : trackTitle
                let performer = trackPerformer.isEmpty ? albumPerformer : trackPerformer
                rawTracks.append(CueTrack(number: trackNum, title: title, performer: performer, fileName: currentFile, startTime: trackStart))
            }
            trackTitle = ""
            trackPerformer = ""
            trackStart = -1.0
        }

        let lines = content.components(separatedBy: CharacterSet.newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let upper = line.uppercased()

            if upper.hasPrefix("FILE ") {
                flushTrack()
                inTrack = false
                currentFile = extractQuoted(line) ?? String(line.dropFirst(5)).components(separatedBy: " ").first ?? ""
            } else if upper.hasPrefix("TRACK "), upper.hasSuffix(" AUDIO") {
                flushTrack()
                inTrack = true
                let parts = line.split(separator: " ")
                trackNum = parts.count >= 2 ? (Int(parts[1]) ?? (rawTracks.count + 1)) : (rawTracks.count + 1)
            } else if upper.hasPrefix("TITLE ") {
                let val = extractValue(line)
                if inTrack { trackTitle = val } else { albumTitle = val }
            } else if upper.hasPrefix("PERFORMER ") {
                let val = extractValue(line)
                if inTrack { trackPerformer = val } else { albumPerformer = val }
            } else if inTrack, upper.hasPrefix("INDEX ") {
                let parts = line.split(separator: " ").map(String.init)
                if parts.count >= 3, let idx = Int(parts[1]), (idx == 1 || (idx == 0 && trackStart < 0)) {
                    if let sec = parseTimestamp(parts[2]) {
                        trackStart = sec
                    }
                }
            }
        }
        flushTrack()

        let resolved: [CueTrack] = rawTracks.enumerated().map { (i, t) in
            let nextSame = (i + 1 < rawTracks.count && rawTracks[i + 1].fileName.caseInsensitiveCompare(t.fileName) == .orderedSame)
                ? rawTracks[i + 1]
                : nil
            let endTime: Double
            if let next = nextSame {
                endTime = next.startTime
            } else if audioDuration > t.startTime {
                endTime = audioDuration
            } else {
                endTime = -1.0
            }
            return CueTrack(number: t.number, title: t.title, performer: t.performer, fileName: t.fileName, startTime: t.startTime, endTime: endTime)
        }

        return CueSheet(albumTitle: albumTitle, albumPerformer: albumPerformer, tracks: resolved, detectedEncoding: encoding)
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 60.0 + parts[1] + parts[2] / 75.0
    }

    private static func extractQuoted(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\""),
              let second = line[line.index(after: first)...].firstIndex(of: "\"") else {
            return nil
        }
        return String(line[line.index(after: first)..<second])
    }

    private static func extractValue(_ line: String) -> String {
        if let q = extractQuoted(line) { return q.trimmingCharacters(in: .whitespaces) }
        guard let space = line.firstIndex(of: " ") else { return "" }
        return String(line[line.index(after: space)...]).trimmingCharacters(in: .whitespaces)
    }

    /// Builds a recursive folder tree preserving the exact directory hierarchy of local tracks.
    public static func buildFolderTree(tracks: [LocalTrack]) -> LocalFolderNode {
        final class MutableNode {
            let name: String
            let path: String
            var dirs: [String: MutableNode] = [:]
            var songs: [LocalTrack] = []
            init(name: String, path: String) {
                self.name = name
                self.path = path
            }
            func freeze() -> LocalFolderNode {
                let sortedDirs = dirs.values
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    .map { $0.freeze() }
                let sortedSongs = songs.sorted {
                    if $0.cueStartTime != $1.cueStartTime { return $0.cueStartTime < $1.cueStartTime }
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return LocalFolderNode(name: name, path: path, subfolders: sortedDirs, tracks: sortedSongs)
            }
        }

        let root = MutableNode(name: "Folders", path: "")
        for track in tracks {
            let parts = track.folderPath
                .replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var cursor = root
            var built = ""
            for part in parts {
                built = built.isEmpty ? part : "\(built)/\(part)"
                let key = part.lowercased()
                if let existing = cursor.dirs[key] {
                    cursor = existing
                } else {
                    let next = MutableNode(name: part, path: built)
                    cursor.dirs[key] = next
                    cursor = next
                }
            }
            cursor.songs.append(track)
        }
        return root.freeze()
    }
}
