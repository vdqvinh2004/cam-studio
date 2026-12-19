import Foundation
import StudioCore

/// Closed machine keys for `CommandError.code`; each maps to the process exit in the v1 table.
package enum CommandCode: String, Codable, CaseIterable, Sendable {
    case ioFailure, internalFailure, acceptanceUnconfirmed
    case usage, invalidInput, unsafePath
    case invalidScene
    case staleBase
    case unsupportedPackage, invalidPackage, missingEpisode, missingShot, noAcceptedScene
    case unavailableEdition, styleUnavailable, destinationExists, appUnavailable
    case documentNotOpen, documentBlocked, confirmationDenied, confirmationExpired, confirmationInvalid
    case cancelled, deadlineExceeded

    package var exit: Int {
        switch self {
        case .ioFailure, .internalFailure, .acceptanceUnconfirmed: 1
        case .usage, .invalidInput, .unsafePath: 2
        case .invalidScene: 3
        case .staleBase: 4
        case .unsupportedPackage, .invalidPackage, .missingEpisode, .missingShot, .noAcceptedScene,
             .unavailableEdition, .styleUnavailable, .destinationExists, .appUnavailable,
             .documentNotOpen, .documentBlocked, .confirmationDenied, .confirmationExpired,
             .confirmationInvalid: 5
        case .cancelled, .deadlineExceeded: 6
        }
    }
}

/// One bounded machine diagnostic. `path` is schema-owned and `rule` is a closed SceneV1 reason.
package struct Issue: Codable, Equatable, Sendable {
    package let path: String
    package let rule: String
    package let limit: Int?

    package init(path: String, rule: String, limit: Int? = nil) {
        self.path = path
        self.rule = rule
        self.limit = limit
    }

    package init(_ issue: ValidationReport.Issue) {
        self.init(path: Self.sanitizedPath(issue.path), rule: issue.reason.rawValue, limit: issue.limit)
    }

    private enum CodingKeys: String, CodingKey { case path, rule, limit }

    package init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        path = try fields.decode(String.self, forKey: .path)
        rule = try fields.decode(String.self, forKey: .rule)
        limit = try fields.decodeIfPresent(Int.self, forKey: .limit)
    }

    package func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(path, forKey: .path)
        try fields.encode(rule, forKey: .rule)
        if let limit {
            try fields.encode(limit, forKey: .limit)
        } else {
            try fields.encodeNil(forKey: .limit)
        }
    }

    /// Drops any segment that is not a schema-owned SceneV1 key or array index, keeping the known parent.
    package static func sanitizedPath(_ raw: String) -> String {
        guard !raw.isEmpty else { return "$" }
        let scalars = Array(raw.unicodeScalars)
        var index = 0
        var path = "$"
        var context = PathContext.root
        while index < scalars.count {
            let start = index
            while index < scalars.count, scalars[index] != ".", scalars[index] != "[" { index += 1 }
            guard index > start else { return path }
            let member = String(String.UnicodeScalarView(scalars[start..<index]))
            guard let next = context.child(member: member) else { return path }
            path = path == "$" ? "$.\(member)" : "\(path).\(member)"
            context = next
            while index < scalars.count, scalars[index] == "[" {
                index += 1
                var value = 0
                var digits = 0
                while index < scalars.count, (48...57).contains(scalars[index].value) {
                    let digit = Int(scalars[index].value - 48)
                    guard value <= (Int.max - digit) / 10 else { return path }
                    value = value * 10 + digit
                    digits += 1
                    index += 1
                }
                guard digits > 0, index < scalars.count, scalars[index] == "]" else { return path }
                index += 1
                guard let next = context.child(index: value) else { return path }
                path += "[\(value)]"
                context = next
            }
            if index < scalars.count {
                guard scalars[index] == "." else { return path }
                index += 1
                guard index < scalars.count else { return path }
            }
        }
        return path
    }
}

private enum PathContext: Equatable {
    case root, scalar, scalarArray, background
    case nodeArray, node, animArray, animation, keyArray, keyPair
    case ptsArray, pointPair, pathCommandArray, pathCommand
    case slot, colors, cameraArray, camera, effectArray, effect

    func child(member name: String) -> PathContext? {
        switch self {
        case .root:
            switch name {
            case "version", "style": return .scalar
            case "palette", "lowres": return .scalarArray
            case "background": return .background
            case "nodes": return .nodeArray
            case "camera": return .cameraArray
            case "effects": return .effectArray
            default: return nil
            }
        case .background:
            return ["top", "bottom"].contains(name) ? .scalar : nil
        case .node:
            switch name {
            case "id", "kind", "depth", "x", "y", "w", "h", "cx", "cy", "rx", "ry", "radius",
                 "strokeW", "size", "color", "align", "weight", "preset", "seed", "count", "fill",
                 "stroke", "top", "bottom", "assetDigest", "fit", "ref", "pose", "expression":
                return .scalar
            case "anim": return .animArray
            case "pts": return .ptsArray
            case "d": return .pathCommandArray
            case "slot": return .slot
            case "rows": return .scalarArray
            case "colors": return .colors
            default: return nil
            }
        case .animation:
            switch name {
            case "prop", "ease": return .scalar
            case "keys": return .keyArray
            default: return nil
            }
        case .slot:
            return ["slot", "id", "name"].contains(name) ? .scalar : nil
        case .camera:
            return ["t", "scale", "x", "y", "ease"].contains(name) ? .scalar : nil
        case .effect:
            return ["kind", "amount", "levels"].contains(name) ? .scalar : nil
        default:
            return nil
        }
    }

    func child(index: Int) -> PathContext? {
        switch self {
        case .scalarArray: return .scalar
        case .nodeArray: return .node
        case .animArray: return .animation
        case .keyArray: return .keyPair
        case .keyPair, .pointPair: return (0...1).contains(index) ? .scalar : nil
        case .ptsArray: return .pointPair
        case .pathCommandArray: return .pathCommand
        case .pathCommand: return .scalar
        case .cameraArray: return .camera
        case .effectArray: return .effect
        default: return nil
        }
    }
}

package struct CommandError: Codable, Equatable, Sendable {
    package static let maxIssues = 64

    package let code: CommandCode
    package let exit: Int
    package let issues: [Issue]
    package let issuesTruncated: Bool

    package init(code: CommandCode, issues: [ValidationReport.Issue] = []) {
        self.code = code
        exit = code.exit
        self.issues = issues.prefix(Self.maxIssues).map(Issue.init)
        issuesTruncated = issues.count > Self.maxIssues
    }
}

private struct AnyResult: Encodable {
    private let encodeValue: (any Encoder) throws -> Void

    init<T: Encodable>(_ value: T) {
        encodeValue = { try value.encode(to: $0) }
    }

    func encode(to encoder: any Encoder) throws {
        try encodeValue(encoder)
    }
}

package struct Envelope: Encodable {
    package static let schema = "camstudio.v1"
    package static let maxOutputBytes = 8 * 1024 * 1024

    package let ok: Bool
    package let error: CommandError?
    private let result: AnyResult?

    private enum CodingKeys: String, CodingKey { case schema, ok, result, error }

    private init(ok: Bool, result: AnyResult?, error: CommandError?) {
        self.ok = ok
        self.result = result
        self.error = error
    }

    package static func success<T: Encodable>(_ result: T) -> Self {
        Self(ok: true, result: AnyResult(result), error: nil)
    }

    package static func failure(_ code: CommandCode, issues: [ValidationReport.Issue] = []) -> Self {
        failure(CommandError(code: code, issues: issues))
    }

    package static func failure(_ error: CommandError) -> Self {
        Self(ok: false, result: nil, error: error)
    }

    package var exit: Int32 { error.map { Int32($0.exit) } ?? 0 }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schema, forKey: .schema)
        try container.encode(ok, forKey: .ok)
        try container.encodeIfPresent(result, forKey: .result)
        try container.encodeIfPresent(error, forKey: .error)
    }

    package struct Output: Equatable, Sendable {
        package let data: Data
        package let exit: Int32
        package let errorCode: CommandCode?
    }

    /// Resolves an oversized or unencodable success to a complete failure, never a partial success.
    package func output(oversizeCode: CommandCode = .internalFailure) -> Output {
        if let data = encodeObject() {
            if data.count + 1 <= Self.maxOutputBytes {
                return Output(data: data + Data([0x0A]), exit: exit, errorCode: error?.code)
            }
            if ok { return Envelope.failure(oversizeCode).failureOutput() }
        }
        return Envelope.failure(.internalFailure).failureOutput()
    }

    package func encoded(oversizeCode: CommandCode = .internalFailure) -> Data {
        output(oversizeCode: oversizeCode).data
    }

    private func failureOutput() -> Output {
        if let data = encodeObject() {
            return Output(data: data + Data([0x0A]), exit: exit, errorCode: error?.code)
        }
        let fallback = #"{"error":{"code":"internalFailure","exit":1,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n"
        return Output(data: Data(fallback.utf8), exit: 1, errorCode: .internalFailure)
    }

    private func encodeObject() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(self)
    }
}
