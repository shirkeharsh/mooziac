import JavaScriptCore
import XCTest
@testable import Mooziac

final class JSStringLiteralTests: XCTestCase {

    /// Values that close or corrupt a naively quoted JS literal. Video ids reach generated
    /// scripts from Listen Along rooms and imported playlist files, so any of these can arrive.
    private let hostileValues = [
        "dQw4w9WgXcQ",
        "\\';globalThis.injected=1;//",
        "\";globalThis.injected=1;//",
        "'+(globalThis.injected=1)+'",
        "`${globalThis.injected=1}`",
        "line\nbreak\r\u{2028}\u{2029}",
        "</script><script>globalThis.injected=1</script>",
        "",
    ]

    /// Evaluates `var x = <literal>; x` in JavaScriptCore and returns the string,
    /// along with a flag that is set if any injected code ran.
    private func roundTrip(_ value: String) -> (result: String?, injected: Bool, exception: Bool) {
        let ctx = JSContext()!
        var threw = false
        ctx.exceptionHandler = { _, _ in threw = true }
        ctx.evaluateScript("var __pwned = false;")
        let out = ctx.evaluateScript("var x = \(value.jsStringLiteral); x")
        let injected = ctx.objectForKeyedSubscript("__pwned")?.toBool() ?? false
        return (out?.toString(), injected, threw)
    }

    func testLiteralEvaluatesBackToTheSameStringWithoutRunningIt() throws {
        for value in hostileValues {
            let context = try XCTUnwrap(JSContext())
            var exception: String?
            context.exceptionHandler = { _, error in exception = error?.toString() }

            // Same shape as the app's generated scripts: the value sits on its own line in a function.
            let result = context.evaluateScript("""
            (function() {
                var videoId = \(value.jsStringLiteral);
                return videoId;
            })()
            """)

            XCTAssertNil(exception, "script failed to parse for \(value.debugDescription)")
            XCTAssertEqual(result?.toString(), value)
            XCTAssertEqual(context.evaluateScript("typeof globalThis.injected")?.toString(), "undefined",
                           "\(value.debugDescription) ran as code")
        }
    }

    func testPlainIDRoundTrips() {
        let r = roundTrip("dQw4w9WgXcQ")
        XCTAssertEqual(r.result, "dQw4w9WgXcQ")
        XCTAssertFalse(r.injected)
        XCTAssertFalse(r.exception)
    }

    func testQuotePayloadsAreInert() {
        for payload in ["';__pwned=true;//", "\";__pwned=true;//", "a'b\"c"] {
            let r = roundTrip(payload)
            XCTAssertEqual(r.result, payload)
            XCTAssertFalse(r.injected, payload)
            XCTAssertFalse(r.exception, payload)
        }
    }

    func testBackslashPayloadsAreInert() {
        // Defeats quote-only escaping: the backslash eats the escape added for the quote.
        for payload in ["\\';__pwned=true;//", "\\\\';__pwned=true;//", "abc\\"] {
            let r = roundTrip(payload)
            XCTAssertEqual(r.result, payload)
            XCTAssertFalse(r.injected, payload)
            XCTAssertFalse(r.exception, payload)
        }
    }

    func testLineBreakPayloadsAreInert() {
        for payload in ["a\nb;__pwned=true;//", "a\rb", "a\u{2028}b;__pwned=true;//", "a\u{2029}b"] {
            let r = roundTrip(payload)
            XCTAssertEqual(r.result, payload)
            XCTAssertFalse(r.injected)
            XCTAssertFalse(r.exception)
        }
    }

    func testEmptyStringIsValidLiteral() {
        XCTAssertEqual("".jsStringLiteral, "\"\"")
    }

    // MARK: - Video ID validation

    func testVideoIDValidation() {
        XCTAssertTrue("dQw4w9WgXcQ".isValidYouTubeVideoID)
        XCTAssertTrue("a-b_c-d_e-f".isValidYouTubeVideoID)
        XCTAssertFalse("".isValidYouTubeVideoID)
        XCTAssertFalse("short".isValidYouTubeVideoID)
        XCTAssertFalse("dQw4w9WgXcQx".isValidYouTubeVideoID)
        XCTAssertFalse("dQw4w9WgXc'".isValidYouTubeVideoID)
        XCTAssertFalse("dQw4w9WgXc\\".isValidYouTubeVideoID)
        XCTAssertFalse("dQw4w9WgXc\n".isValidYouTubeVideoID)
    }

    func testRoomStateDropsInvalidVideoIDs() {
        let good = JamTrackInfo(videoId: "dQw4w9WgXcQ", title: "A", artist: "B")
        let bad = JamTrackInfo(videoId: "x';alert(1);//", title: "C", artist: "D")
        let state = JamRoomState(
            code: "ABC123", version: 1, isPlaying: true,
            anchorPositionSec: 0, anchorServerMs: 0,
            currentTrack: bad, queue: [good, bad]
        )
        let clean = state.sanitizingVideoIDs()
        XCTAssertNil(clean.currentTrack)
        XCTAssertEqual(clean.queue, [good])
    }
}
