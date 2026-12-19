import Foundation
import StudioCore

package struct SceneApprovalRequestMessage: Equatable, Sendable {
    package static let protocolVersion = "camstudio.accept.v1"
    package static let operation = "sceneAccept"

    package var protocolVersion = Self.protocolVersion
    package var requestID: UUID
    package var operation = Self.operation
    package var packagePath: String
    package var projectID: UUID
    package var episodeID: UUID
    package var shotID: UUID
    package var baseRevisionID: UUID
    package var saveToken: UUID
    package var sceneDigest: String
    package var sceneBase64: String

    package init(requestID: UUID, packagePath: String, projectID: UUID, episodeID: UUID, shotID: UUID,
                 baseRevisionID: UUID, saveToken: UUID, sceneDigest: String, sceneBase64: String) {
        self.requestID = requestID
        self.packagePath = packagePath
        self.projectID = projectID
        self.episodeID = episodeID
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        self.saveToken = saveToken
        self.sceneDigest = sceneDigest
        self.sceneBase64 = sceneBase64
    }
}

package struct SceneApprovalRedeemMessage: Equatable, Sendable {
    package var protocolVersion: String
    package var requestID: UUID
    package var token: String

    package init(protocolVersion: String = SceneApprovalRequestMessage.protocolVersion, requestID: UUID, token: String) {
        self.protocolVersion = protocolVersion
        self.requestID = requestID
        self.token = token
    }
}

package enum SceneApprovalClientMessage: Equatable, Sendable {
    case request(SceneApprovalRequestMessage)
    case redeem(SceneApprovalRedeemMessage)
}

package typealias SceneApprovalGrantMessage = SceneApprovalRedeemMessage

package enum SceneApprovalBrokerResult: Equatable, Sendable {
    case success(SceneApprovalAcceptanceOutcome)
    case failure(CommandCode)
}

package struct SceneApprovalAcceptanceOutcome: Codable, Equatable, Sendable {
    package let outcome: String
    package let revisionID: UUID
    package let renderAssetDigest: String?
    package let validation: ValidationReport

    package init(outcome: String, revisionID: UUID, renderAssetDigest: String?,
                 validation: ValidationReport = .init()) {
        self.outcome = outcome
        self.revisionID = revisionID
        self.renderAssetDigest = renderAssetDigest
        self.validation = validation
    }

    private enum CodingKeys: String, CodingKey { case outcome, revisionID, renderAssetDigest, validation }

    package func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(outcome, forKey: .outcome)
        try fields.encode(revisionID, forKey: .revisionID)
        try fields.encode(renderAssetDigest, forKey: .renderAssetDigest)
        try fields.encode(validation, forKey: .validation)
    }
}

package struct SceneApprovalResultMessage: Equatable, Sendable {
    package var protocolVersion = SceneApprovalRequestMessage.protocolVersion
    package let requestID: UUID
    package let result: SceneApprovalBrokerResult
    package let diagnostics: CommandError?

    package init(requestID: UUID, result: SceneApprovalBrokerResult, diagnostics: CommandError? = nil) {
        self.requestID = requestID
        self.result = result
        self.diagnostics = diagnostics
    }

    package var envelope: Envelope {
        switch result {
        case let .success(value): .success(value)
        case let .failure(code): diagnostics.map(Envelope.failure) ?? .failure(code)
        }
    }
}

package enum SceneApprovalServerMessage: Equatable, Sendable {
    case grant(SceneApprovalGrantMessage)
    case result(SceneApprovalResultMessage)
}

/// Closed, length-prefixed camstudio.accept.v1 messages. Read the prefix before allocating a payload.
package enum SceneApprovalProtocol {
    package static let maxFrameBytes = 192 * 1024
    package enum Refusal: Error, Equatable { case frame, message, version }

    private static let common: Set<String> = ["protocol", "type", "requestID"]
    private static let requestKeys: Set<String> = [
        "operation", "packagePath", "projectID", "episodeID", "shotID", "baseRevisionID",
        "saveToken", "sceneDigest", "sceneBase64",
    ]

    package static func payloadLength(_ prefix: Data) throws -> Int {
        guard prefix.count == 4 else { throw Refusal.frame }
        let length = prefix.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...maxFrameBytes).contains(length) else { throw Refusal.frame }
        return length
    }

    package static func encode(_ message: SceneApprovalClientMessage) throws -> Data {
        switch message {
        case let .request(value):
            try checkRequest(value)
            var object = header("request", value.protocolVersion, value.requestID)
            object["operation"] = value.operation
            object["packagePath"] = value.packagePath
            object["projectID"] = value.projectID.uuidString
            object["episodeID"] = value.episodeID.uuidString
            object["shotID"] = value.shotID.uuidString
            object["baseRevisionID"] = value.baseRevisionID.uuidString
            object["saveToken"] = value.saveToken.uuidString
            object["sceneDigest"] = value.sceneDigest
            object["sceneBase64"] = value.sceneBase64
            return try frame(object)
        case let .redeem(value):
            return try encodeToken(value, type: "redeem")
        }
    }

    package static func encode(_ message: SceneApprovalServerMessage) throws -> Data {
        switch message {
        case let .grant(value):
            return try encodeToken(value, type: "grant")
        case let .result(value):
            try checkVersion(value.protocolVersion)
            if let diagnostics = value.diagnostics, value.result != .failure(diagnostics.code) {
                throw Refusal.message
            }
            let data = value.envelope.encoded()
            let envelope = try dictionary(JSONSerialization.jsonObject(with: data))
            _ = try decodeEnvelope(envelope, requestID: value.requestID)
            var object = header("result", value.protocolVersion, value.requestID)
            object["envelope"] = envelope
            return try frame(object)
        }
    }

    package static func decodeClient(_ frame: Data) throws -> SceneApprovalClientMessage {
        let (object, type, id) = try decode(frame)
        switch type {
        case "request":
            try keys(object, common.union(requestKeys))
            var request = SceneApprovalRequestMessage(
                requestID: id, packagePath: try string(object, "packagePath"),
                projectID: try uuid(object, "projectID"), episodeID: try uuid(object, "episodeID"),
                shotID: try uuid(object, "shotID"), baseRevisionID: try uuid(object, "baseRevisionID"),
                saveToken: try uuid(object, "saveToken"), sceneDigest: try string(object, "sceneDigest"),
                sceneBase64: try string(object, "sceneBase64"))
            request.operation = try string(object, "operation")
            try checkRequest(request)
            return .request(request)
        case "redeem": return .redeem(try decodeToken(object, id))
        default: throw Refusal.message
        }
    }

    package static func decodeServer(_ frame: Data) throws -> SceneApprovalServerMessage {
        let (object, type, id) = try decode(frame)
        switch type {
        case "grant": return .grant(try decodeToken(object, id))
        case "result":
            try keys(object, common.union(["envelope"]))
            return .result(try decodeEnvelope(dictionary(object["envelope"]), requestID: id))
        default: throw Refusal.message
        }
    }

    private static func checkRequest(_ request: SceneApprovalRequestMessage) throws {
        try checkVersion(request.protocolVersion)
        guard request.operation == SceneApprovalRequestMessage.operation,
              request.packagePath.hasPrefix("/"), !request.packagePath.utf8.contains(0),
              request.packagePath.utf8.count < 1024, isDigest(request.sceneDigest),
              request.sceneBase64.utf8.count <= ((SceneLimits.maxCanonicalBytes + 2) / 3) * 4,
              let scene = Data(base64Encoded: request.sceneBase64), !scene.isEmpty,
              scene.count <= SceneLimits.maxCanonicalBytes,
              scene.base64EncodedString() == request.sceneBase64 else { throw Refusal.message }
    }

    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func checkToken(_ token: String) throws {
        guard token.utf8.count == 43,
              token.utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
              }),
              let bytes = Data(base64Encoded: token.replacingOccurrences(of: "-", with: "+")
                  .replacingOccurrences(of: "_", with: "/") + "="), bytes.count == 32,
              token == encodeTokenBytes(bytes) else { throw Refusal.message }
    }

    package static func encodeTokenBytes(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func encodeToken(_ value: SceneApprovalRedeemMessage, type: String) throws -> Data {
        try checkVersion(value.protocolVersion)
        try checkToken(value.token)
        var object = header(type, value.protocolVersion, value.requestID)
        object["token"] = value.token
        return try frame(object)
    }

    private static func decodeToken(_ object: [String: Any], _ id: UUID) throws -> SceneApprovalRedeemMessage {
        try keys(object, common.union(["token"]))
        let token = try string(object, "token")
        try checkToken(token)
        return SceneApprovalRedeemMessage(requestID: id, token: token)
    }

    private struct WireEnvelope: Decodable {
        let schema: String
        let ok: Bool
        let result: SceneApprovalAcceptanceOutcome?
        let error: CommandError?
    }

    private static func decodeEnvelope(_ object: [String: Any], requestID: UUID) throws -> SceneApprovalResultMessage {
        let wire: WireEnvelope
        do {
            wire = try JSONDecoder().decode(WireEnvelope.self, from: JSONSerialization.data(withJSONObject: object))
        } catch {
            throw Refusal.message
        }
        guard wire.schema == Envelope.schema else { throw Refusal.message }
        if wire.ok, let result = wire.result {
            try keys(object, ["schema", "ok", "result"])
            let fields = try dictionary(object["result"])
            try keys(fields, ["outcome", "revisionID", "renderAssetDigest", "validation"])
            try keys(dictionary(fields["validation"]), ["issues"])
            guard result.validation.isPass else { throw Refusal.message }
            switch result.outcome {
            case "applied":
                guard let digest = result.renderAssetDigest, isDigest(digest) else { throw Refusal.message }
            case "noChange":
                guard result.renderAssetDigest.map(isDigest) ?? true else { throw Refusal.message }
            default: throw Refusal.message
            }
            return .init(requestID: requestID, result: .success(result))
        }
        guard !wire.ok, let error = wire.error else { throw Refusal.message }
        try keys(object, ["schema", "ok", "error"])
        let fields = try dictionary(object["error"])
        try keys(fields, ["code", "exit", "issues", "issuesTruncated"])
        guard error.exit == error.code.exit, error.issues.count <= CommandError.maxIssues,
              !error.issuesTruncated || error.issues.count == CommandError.maxIssues,
              let issues = fields["issues"] as? [[String: Any]] else { throw Refusal.message }
        for (field, issue) in zip(issues, error.issues) {
            try keys(field, ["path", "rule", "limit"])
            let path = issue.path == "$" ? "$" : Issue.sanitizedPath(String(issue.path.dropFirst(2)))
            guard path == issue.path, SceneRefusalReason(rawValue: issue.rule) != nil else { throw Refusal.message }
        }
        let diagnostics = error.issues.isEmpty ? nil : error
        return .init(requestID: requestID, result: .failure(error.code), diagnostics: diagnostics)
    }

    private static func decode(_ frame: Data) throws -> ([String: Any], String, UUID) {
        guard frame.count >= 4 else { throw Refusal.frame }
        let count = try payloadLength(Data(frame.prefix(4)))
        guard frame.count == count + 4 else { throw Refusal.frame }
        do {
            let payload = Data(frame.dropFirst(4))
            try SceneV1.preflightJSON(payload, maxBytes: maxFrameBytes)
            let object = try dictionary(JSONSerialization.jsonObject(with: payload))
            try checkVersion(string(object, "protocol"))
            return (object, try string(object, "type"), try uuid(object, "requestID"))
        } catch let refusal as Refusal {
            throw refusal
        } catch {
            throw Refusal.message
        }
    }

    private static func frame(_ object: [String: Any]) throws -> Data {
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        guard (1...maxFrameBytes).contains(payload.count) else { throw Refusal.frame }
        var length = UInt32(payload.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + payload
    }

    private static func header(_ type: String, _ version: String, _ id: UUID) -> [String: Any] {
        ["protocol": version, "type": type, "requestID": id.uuidString]
    }

    private static func checkVersion(_ value: String) throws {
        guard value == SceneApprovalRequestMessage.protocolVersion else { throw Refusal.version }
    }

    private static func keys(_ object: [String: Any], _ allowed: Set<String>) throws {
        guard Set(object.keys) == allowed else { throw Refusal.message }
    }

    private static func dictionary(_ value: Any?) throws -> [String: Any] {
        guard let value = value as? [String: Any] else { throw Refusal.message }
        return value
    }

    private static func string(_ object: [String: Any], _ key: String) throws -> String {
        guard let value = object[key] as? String else { throw Refusal.message }
        return value
    }

    private static func uuid(_ object: [String: Any], _ key: String) throws -> UUID {
        guard let id = UUID(uuidString: try string(object, key)) else { throw Refusal.message }
        return id
    }
}
