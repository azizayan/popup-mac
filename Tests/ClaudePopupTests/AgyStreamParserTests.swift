import XCTest
@testable import ClaudePopup

final class AgyStreamParserTests: XCTestCase {
    func testInitGivesConversationId() {
        let line = #"{"event":"init","conversation_id":"e7ad22ff-38a4","init":{"cwd":"/tmp","tools":["view_file"]}}"#
        XCTAssertEqual(AgyStreamParser.parse(line: line), .sessionInit("e7ad22ff-38a4"))
    }

    func testAgentResponseDeltaIsText() {
        let line = #"{"event":"step_update","step_update":{"conversation_id":"c","step_index":1,"state":"ACTIVE","step_type":"agent_response","text_delta":"Hi there, fr"}}"#
        XCTAssertEqual(AgyStreamParser.parse(line: line), .textDelta("Hi there, fr"))
    }

    func testNonResponseStepsAreIgnored() {
        let user = #"{"event":"step_update","step_update":{"step_index":0,"state":"DONE","step_type":"user_input"}}"#
        let tool = #"{"event":"step_update","step_update":{"step_type":"tool","state":"ERROR","text_delta":"x"}}"#
        XCTAssertNil(AgyStreamParser.parse(line: user))
        XCTAssertNil(AgyStreamParser.parse(line: tool))
    }

    func testSuccessResult() {
        let line = #"{"event":"result","result":{"conversation_id":"c1","status":"SUCCESS","response":"Hi there, friend!\n","num_turns":1}}"#
        XCTAssertEqual(AgyStreamParser.parse(line: line), .result(sessionId: "c1", isError: false, text: "Hi there, friend!\n"))
    }

    func testFailedResultIsError() {
        let line = #"{"event":"result","result":{"conversation_id":"c1","status":"ERROR","error":"Authentication required"}}"#
        XCTAssertEqual(AgyStreamParser.parse(line: line), .result(sessionId: "c1", isError: true, text: "Authentication required"))
    }

    func testGarbageIsIgnored() {
        XCTAssertNil(AgyStreamParser.parse(line: ""))
        XCTAssertNil(AgyStreamParser.parse(line: "not json"))
        XCTAssertNil(AgyStreamParser.parse(line: #"{"type":"system"}"#))
    }

    func testAgyArgumentsAreReadOnlyAndResume() {
        let first = ClaudeCLIClient.buildAgyArguments(message: "hi", conversationId: nil)
        XCTAssertEqual(Array(first.prefix(2)), ["-p", "hi"])
        XCTAssertTrue(first.contains("stream-json"))
        let mode = first.firstIndex(of: "--mode")
        XCTAssertNotNil(mode)
        XCTAssertEqual(first[mode! + 1], "plan")
        XCTAssertTrue(first.contains("--sandbox"))
        XCTAssertFalse(first.contains("--dangerously-skip-permissions"))
        XCTAssertFalse(first.contains("--conversation"))

        let followUp = ClaudeCLIClient.buildAgyArguments(message: "more", conversationId: "c1")
        let idx = followUp.firstIndex(of: "--conversation")
        XCTAssertNotNil(idx)
        XCTAssertEqual(followUp[idx! + 1], "c1")
    }

    func testFriendlyAgyAuthError() {
        let error = ClaudeCLIError.processFailed(exitCode: 1, stderr: "agy: Authentication required")
        XCTAssertTrue(error.localizedDescription.contains("Antigravity is not signed in"))
    }
}
