import Foundation

/// Offline native lyrics romanizer powered by CoreFoundation `CFStringTransform`.
/// Zero WebView, zero network calls — works for Devanagari, Japanese, Korean, Cyrillic, Greek, Arabic, and more.
public enum LyricsRomanizer {
    public static func needsRomanization(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // Skip ASCII, Latin-1 Supplement, Latin Extended, and common punctuation/symbols.
            if v > 0x024F && !(0x2000...0x206F).contains(v) && !(0xFE00...0xFE0F).contains(v) {
                return true
            }
        }
        return false
    }

    public static func romanize(_ text: String) -> String {
        guard !text.isEmpty, needsRomanization(text) else { return text }
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let result = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? text : result
    }
}
