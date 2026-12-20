import Foundation

/// Maps one JSON line of `agy -p --output-format stream-json` to an event.
///
/// Lines look like:
///   {"event":"init","conversation_id":"…","init":{…}}
///   {"event":"step_update","step_update":{"step_type":"agent_response","text_delta":"Hi", …}}
///   {"event":"result","result":{"conversation_id":"…","status":"SUCCESS","response":"…"}}
enum AgyStreamParser {
    static func parse(line: String) -> ParsedStreamEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = object["event"] as? String
        else {
            return nil
        }

        switch event {
        case "init":
            if let id = object["conversation_id"] as? String, !id.isEmpty {
                return .sessionInit(id)
            }
            return nil

        case "step_update":
            guard let step = object["step_update"] as? [String: Any],
                  step["step_type"] as? String == "agent_response",
                  let delta = step["text_delta"] as? String,
                  !delta.isEmpty
            else {
                return nil
            }
            return .textDelta(delta)

        case "result":
            guard let result = object["result"] as? [String: Any] else { return nil }
            let id = result["conversation_id"] as? String
            let status = (result["status"] as? String) ?? ""
            let isError = status.uppercased() != "SUCCESS"
            let message = (result["error"] as? String)
                ?? (result["error_message"] as? String)
                ?? (result["response"] as? String)
            return .result(sessionId: id, isError: isError, text: isError ? (message ?? "Antigravity returned status \(status).") : message)

        default:
            return nil
        }
    }
}
