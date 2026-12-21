//
//  ClaudeStreamEventTests.swift
//  leanring-buddyTests
//

import Foundation
import Testing
@testable import Clicky

struct ClaudeStreamEventTests {

    @Test func textDeltaCarriesItsText() {
        let event = ClaudeStreamEvent(
            serverSentEventLine: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"say\":\"hi"}}"#
        )

        #expect(event == .textDelta(#"{"say":"hi"#))
    }

    @Test func messageDeltaCutOffByTheTokenLimitReportsMaxTokens() {
        let event = ClaudeStreamEvent(
            serverSentEventLine: #"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens","stop_sequence":null},"usage":{"output_tokens":2048}}"#
        )

        #expect(event == .messageStopped(.maxTokens))
    }

    @Test func messageDeltaThatEndedNormallyReportsItsStopReason() {
        let event = ClaudeStreamEvent(
            serverSentEventLine: #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":42}}"#
        )

        #expect(event == .messageStopped(.other("end_turn")))
    }

    @Test func errorEventCarriesTheServersMessage() {
        let event = ClaudeStreamEvent(
            serverSentEventLine: #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        )

        #expect(event == .serverError(message: "Overloaded"))
    }

    @Test func doneMarkerEndsTheStream() {
        #expect(ClaudeStreamEvent(serverSentEventLine: "data: [DONE]") == .endOfStream)
    }

    @Test(arguments: [
        "event: content_block_delta",
        ": keep-alive comment",
        #"data: {"type":"ping"}"#,
        #"data: {"type":"message_start","message":{"id":"msg_1","stop_reason":null}}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":null},"usage":{"output_tokens":3}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"a\""}}"#,
        #"data: {"type":"content_block_stop","index":0}"#,
        #"data: {"type":"message_stop"}"#,
        "data: {not json",
    ])
    func linesThatCarryNeitherTextNorAStopReasonAreIgnored(serverSentEventLine: String) {
        #expect(ClaudeStreamEvent(serverSentEventLine: serverSentEventLine) == .ignored)
    }
}
