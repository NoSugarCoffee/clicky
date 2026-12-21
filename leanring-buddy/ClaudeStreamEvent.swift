//
//  ClaudeStreamEvent.swift
//  leanring-buddy
//
//  Parses one line of the server-sent event stream that the Worker's /chat
//  route returns in the Anthropic Messages format. Pure logic, so it is unit
//  tested apart from the networking in ClaudeAPI.
//

import Foundation

nonisolated enum ClaudeStopReason: Equatable {
    /// The reply hit the request's `max_tokens` and was cut off mid-output.
    case maxTokens
    case other(String)

    init(rawValue: String) {
        self = rawValue == "max_tokens" ? .maxTokens : .other(rawValue)
    }
}

nonisolated enum ClaudeStreamEvent: Equatable {
    case textDelta(String)
    case messageStopped(ClaudeStopReason)
    case endOfStream
    /// The server gave up partway through the reply, for example when the
    /// model is overloaded. No more text follows.
    case serverError(message: String)
    /// A line the app has no use for: event names, pings, block boundaries,
    /// deltas that are not text, and anything that is not JSON.
    case ignored

    private struct Payload: Decodable {
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let stopReason: String?

            private enum CodingKeys: String, CodingKey {
                case type
                case text
                case stopReason = "stop_reason"
            }
        }

        struct ServerError: Decodable {
            let message: String
        }

        let type: String
        let delta: Delta?
        let error: ServerError?
    }

    init(serverSentEventLine: String) {
        let dataPrefix = "data: "
        guard serverSentEventLine.hasPrefix(dataPrefix) else {
            self = .ignored
            return
        }

        let payloadText = serverSentEventLine.dropFirst(dataPrefix.count)
        guard payloadText != "[DONE]" else {
            self = .endOfStream
            return
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(payloadText.utf8)) else {
            self = .ignored
            return
        }

        if payload.type == "error", let serverError = payload.error {
            self = .serverError(message: serverError.message)
            return
        }

        switch (payload.type, payload.delta) {
        case ("content_block_delta", let delta?) where delta.type == "text_delta":
            self = delta.text.map(ClaudeStreamEvent.textDelta) ?? .ignored
        case ("message_delta", let delta?):
            self = delta.stopReason.map { stopReason in .messageStopped(ClaudeStopReason(rawValue: stopReason)) }
                ?? .ignored
        default:
            self = .ignored
        }
    }
}
