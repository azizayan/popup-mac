import Foundation

/// Parsed event from a single JSON line of `claude --output-format stream-json`.
enum ParsedStreamEvent: Equatable {
    case sessionInit(String)
    case textDelta(String)
    case result(sessionId: String?, isError: Bool, text: String?)
}

enum StreamParser {
    /// Pure function that maps one JSON line from Claude CLI `stream-json` output
    /// to an optional parsed event. Returns `nil` for blank lines, invalid JSON,
    /// or events that should be ignored.
    static func parse(line: String) -> ParsedStreamEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }

        let type = object["type"] as? String

        // System init line: {"type":"system","subtype":"init","session_id":...}
        if type == "system",
           object["subtype"] as? String == "init",
           let sessionId = object["session_id"] as? String,
           !sessionId.isEmpty
        {
            return .sessionInit(sessionId)
        }

        // Stream text delta:
        // {"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":...}}}
        if type == "stream_event",
           let event = object["event"] as? [String: Any],
           event["type"] as? String == "content_block_delta",
           let delta = event["delta"] as? [String: Any],
           delta["type"] as? String == "text_delta",
           let text = delta["text"] as? String,
           !text.isEmpty
        {
            return .textDelta(text)
        }

        // Final result line: has "session_id", "is_error", "result" (no "type" guaranteed).
        if let isError = strictBool(object["is_error"]) {
            let sessionId = object["session_id"] as? String
            let hasResultKey = object.keys.contains("result")
            if (hasResultKey && sessionId != nil) || type == "result" {
                let text: String?
                if let resultString = object["result"] as? String {
                    text = resultString
                } else if let errors = object["errors"] as? [String], !errors.isEmpty {
                    text = errors.joined(separator: "\n")
                } else {
                    text = nil
                }
                return .result(sessionId: sessionId, isError: isError, text: text)
            }
        }

        return nil
    }

    private static func strictBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID()
        else {
            return nil
        }
        return number.boolValue
    }
}
