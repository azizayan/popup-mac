import XCTest
@testable import ClaudePopup

final class StreamParserTests: XCTestCase {
    func testParsesSystemInitWithSessionID() {
        let line = #"{"type":"system","subtype":"init","cwd":"/tmp","session_id":"sess-abc-123","tools":[],"mcp_servers":[],"model":"claude-sonnet-4-20250514"}"#

        let event = StreamParser.parse(line: line)

        XCTAssertEqual(event, .sessionInit("sess-abc-123"))
    }

    func testParsesStreamEventTextDelta() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}},"session_id":"sess-abc-123"}"#

        let event = StreamParser.parse(line: line)

        XCTAssertEqual(event, .textDelta("Hello"))
    }

    func testParsesFinalResultSuccess() {
        let line = #"{"type":"result","subtype":"success","is_error":false,"duration_ms":420,"num_turns":1,"result":"Hello world","session_id":"sess-abc-123"}"#

        let event = StreamParser.parse(line: line)

        XCTAssertEqual(
            event,
            .result(sessionId: "sess-abc-123", isError: false, text: "Hello world")
        )
    }

    func testParsesFinalResultErrorWithResultText() {
        let line = #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Authentication failed","session_id":"sess-abc-123"}"#

        let event = StreamParser.parse(line: line)

        XCTAssertEqual(
            event,
            .result(sessionId: "sess-abc-123", isError: true, text: "Authentication failed")
        )
    }

    func testParsesFinalResultErrorWithErrorsArray() {
        let line = #"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["Rate limit exceeded","Try again later"],"session_id":"sess-abc-123"}"#

        let event = StreamParser.parse(line: line)

        XCTAssertEqual(
            event,
            .result(
                sessionId: "sess-abc-123",
                isError: true,
                text: "Rate limit exceeded\nTry again later"
            )
        )
    }

    func testIgnoresUnrelatedStreamLines() {
        let rateLimitLine = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1770000000},"session_id":"sess-abc-123"}"#
        let messageStartLine = #"{"type":"stream_event","event":{"type":"message_start","message":{"id":"msg_01","type":"message","role":"assistant","content":[]}},"session_id":"sess-abc-123"}"#
        let assistantLine = #"{"type":"assistant","message":{"id":"msg_01","type":"message","role":"assistant","content":[{"type":"text","text":"Hello world"}]},"session_id":"sess-abc-123"}"#

        XCTAssertNil(StreamParser.parse(line: rateLimitLine))
        XCTAssertNil(StreamParser.parse(line: messageStartLine))
        XCTAssertNil(StreamParser.parse(line: assistantLine))
    }

    func testMalformedJSONAndBlankLinesReturnNil() {
        XCTAssertNil(StreamParser.parse(line: ""))
        XCTAssertNil(StreamParser.parse(line: "   \n\t  "))
        XCTAssertNil(StreamParser.parse(line: "not json at all"))
        XCTAssertNil(StreamParser.parse(line: #"{"type":"stream_event","event":{"#))
        XCTAssertNil(StreamParser.parse(line: "[1, 2, 3]"))
    }
}
