import CoreFoundation
import Foundation

/// Foundation consumes the values; this pass rejects ambiguous keys and bounds nesting before decoding.
struct ProviderJSON {
    static func object(_ data: Data) throws(ProviderFailure) -> [String: Any] {
        guard !data.isEmpty, data.count <= 131_072, String(data: data, encoding: .utf8) != nil else { throw .invalidOutput }
        var scanner = Self(bytes: Array(data))
        guard scanner.value(depth: 0), scanner.next == nil,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .invalidOutput }
        return object
    }

    private let bytes: [UInt8]
    private var offset = 0

    private var next: UInt8? {
        mutating get {
            while offset < bytes.count, [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 }
            return offset < bytes.count ? bytes[offset] : nil
        }
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        guard next == byte else { return false }
        offset += 1
        return true
    }

    private mutating func string() -> Range<Int>? {
        guard take(34) else { return nil }
        let start = offset - 1
        while offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            if byte == 34 { return start..<offset }
            if byte < 32 { return nil }
            if byte == 92 { offset += 1 }
        }
        return nil
    }

    private mutating func value(depth: Int) -> Bool {
        guard depth <= 32, let first = next else { return false }
        switch first {
        case 123, 91:
            let object = first == 123
            let end: UInt8 = object ? 125 : 93
            offset += 1
            if take(end) { return true }
            var keys = Set<String>()
            repeat {
                if object {
                    guard let keyRange = string(), let key = try? JSONDecoder().decode(String.self, from: Data(bytes[keyRange])),
                          keys.insert(key).inserted, take(58) else { return false }
                }
                guard value(depth: depth + 1) else { return false }
            } while take(44)
            return take(end)
        case 34: return string() != nil
        default:
            let start = offset
            while offset < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[offset]) { offset += 1 }
            return offset > start
        }
    }

    static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }
}

/// One closed schema for both the CLI request and local validation of the returned candidate.
indirect enum ProviderShape: Sendable {
    case object([String: Self]), array(Self), anyOf([Self]), literal(String)
    /// Vendor-side hints only: `schema` carries them, `accepts` ignores them so local validation can name the exact failure.
    case described(String, Self), sized(Self, min: Int, max: Int)
    case string, integer, number, boolean, null

    private var type: String {
        switch self {
        case .object: "object"
        case .array: "array"
        case .string, .literal: "string"
        case .integer: "integer"
        case .number: "number"
        case .boolean: "boolean"
        case .null: "null"
        case .described(_, let shape), .sized(let shape, _, _): shape.type
        case .anyOf: preconditionFailure("Union has no single JSON type")
        }
    }

    var schema: [String: Any] {
        switch self {
        case .object(let fields): ["type": type, "properties": fields.mapValues(\.schema),
                                   "required": fields.keys.sorted(), "additionalProperties": false]
        case .array(let item): ["type": type, "items": item.schema]
        case .literal(let value): ["type": type, "enum": [value]]
        case .anyOf(let shapes): ["anyOf": shapes.map(\.schema)]
        case .described(let text, let shape): shape.schema.merging(["description": text]) { $1 }
        case .sized(let shape, let min, let max): shape.schema.merging(["minItems": min, "maxItems": max]) { $1 }
        default: ["type": type]
        }
    }

    func accepts(_ value: Any) -> Bool {
        switch self {
        case .object(let fields):
            guard let object = value as? [String: Any], fields.count == object.count else { return false }
            return fields.allSatisfy { key, shape in object[key].map(shape.accepts) == true }
        case .array(let shape): return (value as? [Any])?.allSatisfy(shape.accepts) == true
        case .described(_, let shape), .sized(let shape, _, _): return shape.accepts(value)
        case .anyOf(let shapes): return shapes.contains { $0.accepts(value) }
        case .literal(let literal): return (value as? String) == literal
        case .string: return value is String
        case .integer: return ProviderJSON.integer(value) != nil
        case .number: return (value as? NSNumber)?.doubleValue.isFinite == true && ProviderJSON.bool(value) == nil
        case .boolean: return ProviderJSON.bool(value) != nil
        case .null: return value is NSNull
        }
    }
}

struct ProviderTerminal {
    struct Codex {
        let finalText: String?
        let imageCalls: Int
    }

    static func records(_ transcript: ProviderTranscript) throws(ProviderFailure) -> [[String: Any]] {
        guard transcript.stdout.count <= 2_097_152, transcript.stdout.isEmpty || transcript.stdout.last == 10 else { throw .invalidOutput }
        let lines = transcript.stdout.split(separator: 10, maxSplits: 4097, omittingEmptySubsequences: false).dropLast()
        guard lines.count <= 4096 else { throw .invalidOutput }
        var records: [[String: Any]] = []
        for line in lines { records.append(try ProviderJSON.object(Data(line))) }
        return records
    }

    static func codex(_ transcript: ProviderTranscript, still: Bool) throws(ProviderFailure) -> Codex {
        var threadStarted = false, turnStarted = false, completed = false
        var finalText: String?, failure: ProviderFailure?
        var completedIDs = Set<String>(), openImages = Set<String>()
        var imageCalls = 0
        for record in try records(transcript) {
            guard !completed, let type = record["type"] as? String else { throw .invalidOutput }
            switch type {
            case "thread.started":
                guard !threadStarted, let id = record["thread_id"] as? String, !id.isEmpty else { throw .invalidOutput }
                threadStarted = true
            case "turn.started":
                guard threadStarted, !turnStarted, failure == nil else { throw .invalidOutput }
                turnStarted = true
            case "item.started", "item.updated", "item.completed":
                guard turnStarted, failure == nil, let item = record["item"] as? [String: Any],
                      let kind = item["type"] as? String, let id = item["id"] as? String, !id.isEmpty,
                      !completedIDs.contains(id) else { throw .invalidOutput }
                if type == "item.completed" { completedIDs.insert(id) }
                switch kind {
                case "reasoning":
                    guard item["text"] is String else { throw .invalidOutput }
                case "agent_message":
                    guard let text = item["text"] as? String else { throw .invalidOutput }
                    if type == "item.completed", item["phase"] as? String != "commentary" {
                        guard finalText == nil else { throw .invalidOutput }
                        finalText = text
                    }
                case "tool_call" where still && item["tool"] as? String == "image_generation":
                    if type == "item.started" {
                        guard openImages.insert(id).inserted, openImages.count == 1, imageCalls == 0 else { throw .invalidOutput }
                    } else if type == "item.completed" {
                        guard openImages.isEmpty || openImages.remove(id) != nil else { throw .invalidOutput }
                        imageCalls += 1
                        guard imageCalls == 1 else { throw .invalidOutput }
                    } else { throw .invalidOutput }
                default: throw .invalidOutput
                }
            case "turn.completed":
                guard turnStarted, failure == nil, openImages.isEmpty,
                      let usage = record["usage"] as? [String: Any],
                      ["input_tokens", "cached_input_tokens", "output_tokens"].allSatisfy({ (ProviderJSON.integer(usage[$0]) ?? -1) >= 0 })
                else { throw .invalidOutput }
                completed = true
            case "error", "turn.failed":
                let error = type == "error" ? record : record["error"] as? [String: Any] ?? [:]
                guard error["message"] is String, type != "turn.failed" || turnStarted else { throw .invalidOutput }
                failure = problem(error["code"] as? String) ?? failure ?? .providerUnavailable
                completed = type == "turn.failed"
            default: throw .invalidOutput
            }
        }
        if let failure { throw failure }
        guard completed else { throw .unknownCompletion }
        guard transcript.exitStatus == 0 else { throw .providerUnavailable }
        guard still ? imageCalls == 1 : finalText != nil else { throw .invalidOutput }
        return Codex(finalText: finalText, imageCalls: imageCalls)
    }

    static func claude(_ transcript: ProviderTranscript) throws(ProviderFailure) -> [String: Any] {
        var payload: [String: Any]?, initialized = false, completed = false, quotaBlocked = false
        var failure: ProviderFailure?
        for record in try records(transcript) {
            guard !completed, let type = record["type"] as? String else { throw .invalidOutput }
            switch type {
            case "result":
                guard let subtype = record["subtype"] as? String, let isError = ProviderJSON.bool(record["is_error"])
                else { throw .invalidOutput }
                completed = true
                if quotaBlocked { failure = .quotaBlocked }
                else if record["stop_reason"] as? String == "refusal" { failure = .refused }
                else if subtype != "success" || isError { failure = problem(record["error"] as? String) ?? .providerUnavailable }
                else {
                    guard initialized else { throw .invalidOutput }
                    if let reason = record["stop_reason"] as? String, !["end_turn", "tool_use"].contains(reason) { throw .invalidOutput }
                    payload = record["structured_output"] as? [String: Any]
                }
            case "system":
                guard let subtype = record["subtype"] as? String else { throw .invalidOutput }
                if subtype == "init" {
                    guard !initialized, let tools = record["tools"] as? [String], tools == ["StructuredOutput"],
                          (record["mcp_servers"] as? [Any] ?? []).isEmpty,
                          record["apiKeySource"] as? String == "none",
                          record["permissionMode"] as? String == "dontAsk" else { throw .invalidOutput }
                    initialized = true
                } else {
                    // Only observed non-tool lifecycle/status notices; hooks and external integrations stay off.
                    guard ["ui_invalidate", "status", "thinking_tokens"].contains(subtype) else { throw .invalidOutput }
                }
            case "rate_limit_event":
                guard let info = record["rate_limit_info"] as? [String: Any], let status = info["status"] as? String,
                      ["allowed", "allowed_warning", "rejected"].contains(status) else { throw .invalidOutput }
                if status == "rejected" { quotaBlocked = true }
            case "assistant", "user":
                guard initialized, let message = record["message"] as? [String: Any],
                      let blocks = message["content"] as? [[String: Any]], blocks.allSatisfy(validClaudeBlock) else { throw .invalidOutput }
                if let code = record["error"] as? String { failure = problem(code) ?? .providerUnavailable }
            case "stream_event":
                guard initialized, let event = record["event"] as? [String: Any], let eventType = event["type"] as? String
                else { throw .invalidOutput }
                if eventType == "content_block_start" {
                    guard let block = event["content_block"] as? [String: Any], validClaudeBlock(block) else { throw .invalidOutput }
                } else if !["message_start", "message_delta", "message_stop", "content_block_delta", "content_block_stop"].contains(eventType) {
                    throw .invalidOutput
                }
            default: throw .invalidOutput
            }
        }
        if quotaBlocked { throw .quotaBlocked }
        if let failure { throw failure }
        guard completed else { throw .unknownCompletion }
        guard transcript.exitStatus == 0 else { throw .providerUnavailable }
        guard let payload else { throw .invalidOutput }
        return payload
    }

    private static func validClaudeBlock(_ block: [String: Any]) -> Bool {
        switch block["type"] as? String {
        case "text", "thinking", "redacted_thinking", "tool_result": true
        case "tool_use": block["name"] as? String == "StructuredOutput"
        default: false
        }
    }

    static func openCode(_ transcript: ProviderTranscript) throws(ProviderFailure) -> String {
        var session: String?, completed = false, response: String?, failure: ProviderFailure?
        var messageID: String?, partID: String?
        for record in try records(transcript) {
            guard !completed, let type = record["type"] as? String, let id = record["sessionID"] as? String,
                  !id.isEmpty, session == nil || session == id else { throw .invalidOutput }
            if type == "error" {
                guard let error = record["error"] as? [String: Any] else { throw .invalidOutput }
                failure = problem((error["name"] ?? error["type"]) as? String) ?? .providerUnavailable
                completed = true
                continue
            }
            guard let part = record["part"] as? [String: Any] else { throw .invalidOutput }
            switch type {
            case "step_start":
                guard session == nil, part["type"] as? String == "step-start" else { throw .invalidOutput }
                session = id
                messageID = part["messageID"] as? String
            case "text":
                guard session != nil, part["type"] as? String == "text", let text = part["text"] as? String,
                      part["messageID"] as? String == messageID else { throw .invalidOutput }
                let id = part["id"] as? String
                if let previous = response {
                    guard let id, id == partID, previous.utf8.count + text.utf8.count <= 131_072 else { throw .invalidOutput }
                }
                partID = id
                response = (response ?? "") + text
            case "step_finish":
                guard session != nil, part["type"] as? String == "step-finish", let reason = part["reason"] as? String,
                      part["messageID"] as? String == messageID else { throw .invalidOutput }
                completed = true
                if reason != "stop" { failure = reason == "content-filter" ? .refused : .invalidOutput }
            default: throw .invalidOutput
            }
        }
        if let failure { throw failure }
        guard completed else { throw .unknownCompletion }
        guard transcript.exitStatus == 0 else { throw .providerUnavailable }
        guard let response else { throw .invalidOutput }
        return response
    }

    private static func problem(_ code: String?) -> ProviderFailure? {
        // Unknown vendor error strings are neither guessed at nor exposed.
        switch code {
        case "rate_limit", "rate_limit_error", "insufficient_quota", "usage_limit_reached": .quotaBlocked
        case "authentication_failed", "authentication_error", "ProviderAuthError": .signInNeeded
        case "refusal", "content_filter": .refused
        default: nil
        }
    }
}
