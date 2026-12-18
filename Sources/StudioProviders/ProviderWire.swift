import CoreFoundation
import Foundation

/// Foundation consumes the values; this pass rejects ambiguous keys and bounds nesting before decoding.
struct ProviderJSON {
    static let maxLineBytes = 262_144

    static func object(_ data: Data, at path: String = "$") throws(ProviderFailure) -> [String: Any] {
        guard !data.isEmpty, data.count <= maxLineBytes else { throw .invalidOutput(at: path, rule: "invalid JSON byte count") }
        guard String(data: data, encoding: .utf8) != nil else { throw .invalidOutput(at: path, rule: "expected UTF-8") }
        var scanner = Self(bytes: Array(data))
        guard scanner.value(depth: 0), scanner.next == nil else {
            throw .invalidOutput(at: path, rule: scanner.violation)
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw .invalidOutput(at: path, rule: "expected JSON object")
        }
        return object
    }

    private let bytes: [UInt8]
    private var offset = 0
    private var violation = "malformed JSON"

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
        guard depth <= 32 else { violation = "JSON nesting limit exceeded"; return false }
        guard let first = next else { return false }
        switch first {
        case 123, 91:
            let object = first == 123
            let end: UInt8 = object ? 125 : 93
            offset += 1
            if take(end) { return true }
            var keys = Set<String>()
            repeat {
                if object {
                    guard let keyRange = string(), let key = try? JSONDecoder().decode(String.self, from: Data(bytes[keyRange]))
                    else { return false }
                    guard keys.insert(key).inserted else { violation = "duplicate JSON property"; return false }
                    guard take(58) else { return false }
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
    /// Descriptions guide the vendor; local validation uses the underlying shape.
    case described(String, Self)
    case string, uuid, integer, number, boolean, null

    private var type: String {
        switch self {
        case .object: "object"
        case .array: "array"
        case .string, .uuid, .literal: "string"
        case .integer: "integer"
        case .number: "number"
        case .boolean: "boolean"
        case .null: "null"
        case .described(_, let shape): shape.type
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
        case .uuid: ["type": type, "format": "uuid"]
        default: ["type": type]
        }
    }

    func violation(_ value: Any, at path: String = "$") -> ProviderFailure? {
        switch self {
        case .object(let fields):
            guard let object = value as? [String: Any] else { break }
            for key in fields.keys.sorted() {
                let child = "\(path).\(key)"
                guard let item = object[key] else { return .invalidOutput(at: child, rule: "required property missing") }
                if let failure = fields[key]?.violation(item, at: child) { return failure }
            }
            return object.count == fields.count ? nil : .invalidOutput(at: path, rule: "additional property not allowed")
        case .array(let shape):
            guard let array = value as? [Any] else { break }
            for (index, item) in array.enumerated() {
                if let failure = shape.violation(item, at: "\(path)[\(index)]") { return failure }
            }
            return nil
        case .described(_, let shape): return shape.violation(value, at: path)
        case .anyOf(let shapes):
            // For a tagged union, show the known branch's exact failing field rather than just the union path.
            if let object = value as? [String: Any] {
                let tagged = shapes.filter { shape in
                    guard case let .object(fields) = shape else { return false }
                    return fields.keys.contains { object[$0] != nil }
                }
                if tagged.count == 1 { return tagged[0].violation(value, at: path) }
            }
            return shapes.contains { $0.violation(value, at: path) == nil } ? nil :
                .invalidOutput(at: path, rule: "no schema alternative matched")
        case .literal(let literal):
            return (value as? String) == literal ? nil : .invalidOutput(at: path, rule: "expected enum value")
        case .string: if value is String { return nil }
        case .uuid:
            return (value as? String).flatMap(UUID.init(uuidString:)) != nil ? nil : .invalidOutput(at: path, rule: "expected UUID")
        case .integer: if ProviderJSON.integer(value) != nil { return nil }
        case .number: if (value as? NSNumber)?.doubleValue.isFinite == true && ProviderJSON.bool(value) == nil { return nil }
        case .boolean: if ProviderJSON.bool(value) != nil { return nil }
        case .null: if value is NSNull { return nil }
        }
        return .invalidOutput(at: path, rule: "expected \(type)")
    }
}

struct ProviderTerminal {
    struct Codex {
        let finalText: String?
        let imageCalls: Int
    }

    static func records(_ transcript: ProviderTranscript) throws(ProviderFailure) -> [[String: Any]] {
        guard transcript.stdout.count <= 2_097_152 else { throw .invalidOutput(at: "stdout", rule: "transcript too large") }
        guard transcript.stdout.isEmpty || transcript.stdout.last == 10 else {
            throw .invalidOutput(at: "stdout", rule: "unterminated JSONL record")
        }
        let lines = transcript.stdout.split(separator: 10, maxSplits: 4097, omittingEmptySubsequences: false).dropLast()
        guard lines.count <= 4096 else { throw .invalidOutput(at: "stdout", rule: "too many JSONL records") }
        var records: [[String: Any]] = []
        for (index, line) in lines.enumerated() { records.append(try ProviderJSON.object(Data(line), at: "stdout[\(index)]")) }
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
        var payload: [String: Any]?, resultPath: String?, initialized = false, quotaBlocked = false
        var failure: ProviderFailure?
        for (index, record) in try records(transcript).enumerated() {
            let path = "stdout[\(index)]"
            func invalid(_ field: String, _ rule: String) -> ProviderFailure { .invalidOutput(at: path + field, rule: rule) }
            guard resultPath == nil else { throw invalid("", "record after terminal result") }
            guard let type = record["type"] as? String else { throw invalid(".type", "expected event type") }
            switch type {
            case "result":
                guard let subtype = record["subtype"] as? String else { throw invalid(".subtype", "expected result subtype") }
                guard let isError = ProviderJSON.bool(record["is_error"]) else { throw invalid(".is_error", "expected boolean") }
                resultPath = path
                if quotaBlocked { failure = .quotaBlocked }
                else if record["stop_reason"] as? String == "refusal" { failure = .refused }
                else if subtype != "success" || isError { failure = problem(record["error"] as? String) ?? .providerUnavailable }
                else {
                    guard initialized else { throw invalid("", "successful result before init") }
                    if let reason = record["stop_reason"] as? String, !["end_turn", "tool_use"].contains(reason) {
                        throw invalid(".stop_reason", "unsupported successful stop reason")
                    }
                    payload = record["structured_output"] as? [String: Any]
                }
            case "system":
                guard let subtype = record["subtype"] as? String else { throw invalid(".subtype", "expected system subtype") }
                if subtype == "init" {
                    guard !initialized else { throw invalid(".subtype", "duplicate init") }
                    guard record["tools"] as? [String] == ["StructuredOutput"] else { throw invalid(".tools", "unexpected tool inventory") }
                    guard (record["mcp_servers"] as? [Any] ?? []).isEmpty else { throw invalid(".mcp_servers", "MCP not allowed") }
                    guard record["apiKeySource"] as? String == "none" else { throw invalid(".apiKeySource", "expected no API key") }
                    guard record["permissionMode"] as? String == "dontAsk" else { throw invalid(".permissionMode", "unexpected permission mode") }
                    initialized = true
                } else {
                    // Only observed non-tool lifecycle/status notices; hooks and external integrations stay off.
                    guard ["ui_invalidate", "status", "thinking_tokens"].contains(subtype) else {
                        throw invalid(".subtype", "unsupported system event")
                    }
                }
            case "rate_limit_event":
                guard let info = record["rate_limit_info"] as? [String: Any], let status = info["status"] as? String,
                      ["allowed", "allowed_warning", "rejected"].contains(status) else {
                    throw invalid(".rate_limit_info.status", "unsupported rate limit status")
                }
                if status == "rejected" { quotaBlocked = true }
            case "assistant", "user":
                guard initialized else { throw invalid("", "message before init") }
                guard let message = record["message"] as? [String: Any], let blocks = message["content"] as? [[String: Any]]
                else { throw invalid(".message.content", "expected content blocks") }
                if let index = blocks.firstIndex(where: { !validClaudeBlock($0) }) {
                    throw invalid(".message.content[\(index)]", "unsupported content block or tool")
                }
                if let code = record["error"] as? String { failure = problem(code) ?? .providerUnavailable }
            case "stream_event":
                guard initialized else { throw invalid("", "stream event before init") }
                guard let event = record["event"] as? [String: Any], let eventType = event["type"] as? String
                else { throw invalid(".event.type", "expected stream event type") }
                if eventType == "content_block_start" {
                    guard let block = event["content_block"] as? [String: Any], validClaudeBlock(block) else {
                        throw invalid(".event.content_block", "unsupported content block or tool")
                    }
                } else if !["message_start", "message_delta", "message_stop", "content_block_delta", "content_block_stop"].contains(eventType) {
                    throw invalid(".event.type", "unsupported stream event")
                }
            default: throw invalid(".type", "unsupported Claude event")
            }
        }
        if quotaBlocked { throw .quotaBlocked }
        if let failure { throw failure }
        guard let resultPath else { throw .unknownCompletion }
        guard transcript.exitStatus == 0 else { throw .providerUnavailable }
        guard let payload else { throw .invalidOutput(at: resultPath + ".structured_output", rule: "expected object") }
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
