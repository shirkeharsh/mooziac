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
}
