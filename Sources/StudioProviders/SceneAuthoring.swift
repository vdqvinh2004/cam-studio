import Foundation
import StudioCore
import os

struct SceneCallOutcome: Sendable {
    let result: Result<SceneV1, ProviderFailure>
    let reply: Data?
    let answerLevel: Bool
}

/// Scene text operations over the qualified text runner (T030, T043).
public struct SceneAuthoring: Sendable {
    private let process: ProviderProcess
    private let qualification: ProviderQualificationService
    private let timeout: Duration?

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        qualification = ProviderQualificationService(storage: storage)
        timeout = nil
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, version: String, timeout: Duration? = nil) {
        self.process = process
        qualification = ProviderQualificationService(process: process, testExecutable: testExecutable, version: version)
        self.timeout = timeout
    }

    public func sceneDraft(_ operation: ProviderOperation, consent: ProviderConsent,
                           authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                           progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        guard operation.purpose == .sceneDraft else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    public func sceneRepair(_ operation: ProviderOperation, consent: ProviderConsent,
                            authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                            progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        guard operation.purpose == .sceneRepair else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    public func sceneRevise(_ operation: ProviderOperation, consent: ProviderConsent,
                            authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                            progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        guard operation.purpose == .sceneRevise else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    public func sceneDraft(_ operation: ProviderOperation, batch: ProviderBatchConsent,
                           authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                           progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        await runInBatch(operation, expected: .sceneDraft, batch: batch, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    public func sceneRepair(_ operation: ProviderOperation, batch: ProviderBatchConsent,
                            authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                            progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        await runInBatch(operation, expected: .sceneRepair, batch: batch, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    public func sceneRevise(_ operation: ProviderOperation, batch: ProviderBatchConsent,
                            authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                            progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<SceneV1, ProviderFailure> {
        await runInBatch(operation, expected: .sceneRevise, batch: batch, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress)
    }

    private func runInBatch(_ operation: ProviderOperation, expected: ProviderPurpose,
                            batch: ProviderBatchConsent, authorization: ProviderAuthorization,
                            explicitChoice: URL?, progress: @escaping @Sendable (ProviderProgress) -> Void)
        async -> Result<SceneV1, ProviderFailure> {
        let consent: ProviderConsent
        switch batch.admit(operation, purpose: expected, authorization: authorization) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let admitted):
            consent = admitted
        }
        let outcome = await runOutcome(operation, consent: consent, authorization: authorization,
                                       explicitChoice: explicitChoice, progress: progress)
        batch.settle(operation.id, result: outcome.result, reply: outcome.reply, answerLevel: outcome.answerLevel)
        return outcome.result
    }

    private func run(_ operation: ProviderOperation, consent: ProviderConsent,
                     authorization: ProviderAuthorization, explicitChoice: URL?,
                     progress: @escaping @Sendable (ProviderProgress) -> Void)
        async -> Result<SceneV1, ProviderFailure> {
        await runOutcome(operation, consent: consent, authorization: authorization,
                         explicitChoice: explicitChoice, progress: progress).result
    }

    private func runOutcome(_ operation: ProviderOperation, consent: ProviderConsent,
                            authorization: ProviderAuthorization, explicitChoice: URL?,
                            progress: @escaping @Sendable (ProviderProgress) -> Void)
        async -> SceneCallOutcome {
        guard operation.route.capability == .scene, operation.attachmentDigests.isEmpty else {
            return SceneCallOutcome(result: .failure(.denied), reply: nil, answerLevel: false)
        }
        let promptBytes = operation.prompt.utf8.count
        guard promptBytes > 0, promptBytes <= 65_536 else {
            return SceneCallOutcome(result: .failure(.invalidOutput(at: "stdin", rule: "scene prompt must be 1 to 64 KiB")),
                                    reply: nil, answerLevel: false)
        }
        switch await qualification.authorizedInstallation(operation.route, authorization: authorization,
                                                          explicitChoice: explicitChoice) {
        case .failure(let failure):
            return SceneCallOutcome(result: .failure(failure), reply: nil, answerLevel: false)
        case .success(let installed):
            let provider = operation.route.provider
            let outcome = await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                                   schema: SceneSchema.jsonSchema, timeout: timeout, progress: progress) { transcript in
                .success(Self.parseSceneOutcome(transcript, provider: provider))
            }
            switch outcome {
            case .success(let parsed): return parsed
            case .failure(let failure): return SceneCallOutcome(result: .failure(failure), reply: nil, answerLevel: false)
            }
        }
    }

    /// Strictly classifies malformed/truncated/over-limit replies and decodes only through Core.
    static func parseScene(_ transcript: ProviderTranscript, provider: ProviderVendor)
        -> Result<SceneV1, ProviderFailure> {
        Result { () throws(ProviderFailure) -> SceneV1 in
            let data: Data
            let object: [String: Any]
            switch provider {
            case .claude:
                let payload = try terminalValue(Result { () throws(ProviderFailure) -> [String: Any] in
                    try ProviderTerminal.claude(transcript)
                })
                object = payload
                data = try claudeStructuredOutputBytes(transcript)
            case .codex:
                let terminal = try terminalValue(Result { () throws(ProviderFailure) -> ProviderTerminal.Codex in
                    try ProviderTerminal.codex(transcript, still: false)
                })
                guard let text = terminal.finalText else {
                    throw .invalidOutput(at: "stdout", rule: "missing final reply text")
                }
                data = Data(text.utf8)
                try requireSingleJSONObject(data)
                guard let parsed = try? JSONSerialization.jsonObject(with: data),
                      let dictionary = parsed as? [String: Any] else {
                    throw .invalidOutput(at: "$", rule: "malformed JSON object")
                }
                object = dictionary
            case .opencode:
                throw .unsupported
            }
            guard data.count <= SceneSchema.maxReplyBytes else {
                throw .invalidOutput(at: "$", rule: "reply exceeds the \(SceneSchema.maxReplyBytes / 1024) KiB input limit")
            }
            let scene: SceneV1
            do {
                // Prefer the decoder's exact path and closed reason over a generic schema mismatch.
                scene = try SceneV1.decode(data)
            } catch let error as SceneDecodeError {
                let path = error.path.isEmpty ? "$" : "$.\(error.path)"
                throw .invalidOutput(at: path, rule: error.reason.rawValue)
            } catch {
                throw .invalidOutput(at: "$", rule: "strict scene decode failed")
            }
            if let diagnostic = schemaDiagnostic(object, schema: SceneSchema.jsonSchema, path: "$") {
                throw .invalidOutput(reason: diagnostic)
            }
            return scene
        }
    }

    /// Companion to the strict parser: keeps the exact bounded terminal reply object so an answer-level
    /// refusal can be repaired, while transcript/limit failures yield nil and stay closed.
    static func parseSceneOutcome(_ transcript: ProviderTranscript, provider: ProviderVendor) -> SceneCallOutcome {
        let result = parseScene(transcript, provider: provider)
        let reply = sceneReplyData(transcript, provider: provider)
        return SceneCallOutcome(result: result, reply: reply, answerLevel: reply != nil)
    }

    private static func sceneReplyData(_ transcript: ProviderTranscript, provider: ProviderVendor) -> Data? {
        let extracted: Result<Data, ProviderFailure> = Result {
            () throws(ProviderFailure) -> Data in
            switch provider {
            case .claude:
                _ = try terminalValue(Result { () throws(ProviderFailure) -> [String: Any] in
                    try ProviderTerminal.claude(transcript)
                })
                return try claudeStructuredOutputBytes(transcript)
            case .codex:
                let terminal = try terminalValue(Result { () throws(ProviderFailure) -> ProviderTerminal.Codex in
                    try ProviderTerminal.codex(transcript, still: false)
                })
                guard let text = terminal.finalText else {
                    throw .invalidOutput(at: "stdout", rule: "missing final reply text")
                }
                let data = Data(text.utf8)
                try requireSingleJSONObject(data)
                guard (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] != nil else {
                    throw .invalidOutput(at: "$", rule: "malformed JSON object")
                }
                return data
            case .opencode:
                throw .unsupported
            }
        }
        guard case .success(let data) = extracted, data.count <= SceneSchema.maxReplyBytes else { return nil }
        return data
    }

    private static func claudeStructuredOutputBytes(_ transcript: ProviderTranscript) throws(ProviderFailure) -> Data {
        let lines = transcript.stdout.split(separator: 10, omittingEmptySubsequences: false).dropLast()
        for line in lines {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(line)),
                  let record = parsed as? [String: Any], record["type"] as? String == "result" else { continue }
            return try rawTopLevelValue(named: "structured_output", in: Array(line))
        }
        throw .invalidOutput(at: "stdout", rule: "missing structured output")
    }

    private static func rawTopLevelValue(named name: String, in bytes: [UInt8]) throws(ProviderFailure) -> Data {
        var index = 0
        func skipWhitespace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }
        skipWhitespace()
        guard index < bytes.count, bytes[index] == 0x7B else {
            throw .invalidOutput(at: "stdout", rule: "malformed structured output")
        }
        index += 1
        while true {
            skipWhitespace()
            guard index < bytes.count else { throw .invalidOutput(at: "stdout", rule: "malformed structured output") }
            if bytes[index] == 0x7D { break }
            guard let keyEnd = rawStringEnd(bytes, from: index) else {
                throw .invalidOutput(at: "stdout", rule: "malformed structured output")
            }
            let keyData = Data(bytes[index..<keyEnd])
            guard let decoded = try? JSONSerialization.jsonObject(with: keyData, options: [.fragmentsAllowed]),
                  let key = decoded as? String else {
                throw .invalidOutput(at: "stdout", rule: "malformed structured output")
            }
            index = keyEnd
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else {
                throw .invalidOutput(at: "stdout", rule: "malformed structured output")
            }
            index += 1
            skipWhitespace()
            guard let valueEnd = rawValueEnd(bytes, from: index) else {
                throw .invalidOutput(at: "stdout", rule: "malformed structured output")
            }
            let range = index..<valueEnd
            if key == name { return Data(bytes[range]) }
            index = valueEnd
            skipWhitespace()
            guard index < bytes.count else { throw .invalidOutput(at: "stdout", rule: "malformed structured output") }
            if bytes[index] == 0x2C { index += 1; continue }
            if bytes[index] == 0x7D { break }
            throw .invalidOutput(at: "stdout", rule: "malformed structured output")
        }
        throw .invalidOutput(at: "stdout", rule: "missing structured output")
    }

    private static func rawStringEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count, bytes[start] == 0x22 else { return nil }
        var index = start + 1
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == 0x5C {
                guard index < bytes.count else { return nil }
                index += 1
            } else if byte == 0x22 {
                return index
            } else if byte < 0x20 {
                return nil
            }
        }
        return nil
    }

    private static func rawValueEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        let first = bytes[start]
        if first == 0x7B || first == 0x5B { return valueEnd(bytes, from: start) }
        if first == 0x22 { return rawStringEnd(bytes, from: start) }
        var index = start
        while index < bytes.count, ![0x20, 0x09, 0x0A, 0x0D, 0x2C, 0x7D, 0x5D].contains(bytes[index]) { index += 1 }
        return index > start ? index : nil
    }

    private static func terminalValue<Value>(_ result: Result<Value, ProviderFailure>) throws(ProviderFailure) -> Value {
        switch result {
        case .success(let value):
            return value
        case .failure(.invalidOutput(reason: nil)):
            throw .invalidOutput(at: "stdout", rule: "malformed provider transcript")
        case .failure(let failure):
            throw failure
        }
    }

    private static func requireSingleJSONObject(_ data: Data) throws(ProviderFailure) -> Void {
        let bytes = [UInt8](data)
        var index = 0
        func skipWhitespace(_ cursor: inout Int) {
            while cursor < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[cursor]) { cursor += 1 }
        }
        skipWhitespace(&index)
        guard index < bytes.count else { throw .invalidOutput(at: "$", rule: "reply is empty") }
        if bytes.count - index >= 3, bytes[index] == 0x60, bytes[index + 1] == 0x60, bytes[index + 2] == 0x60 {
            throw .invalidOutput(at: "$", rule: "code fence around JSON object not allowed")
        }
        let first = bytes[index]
        if first == 0x5B {
            guard let end = valueEnd(bytes, from: index) else {
                throw .invalidOutput(at: "$", rule: "truncated JSON value")
            }
            var cursor = end
            skipWhitespace(&cursor)
            if cursor < bytes.count {
                let next = bytes[cursor]
                if next == 0x7B || next == 0x5B {
                    throw .invalidOutput(at: "$", rule: "multiple JSON values not allowed")
                }
                throw .invalidOutput(at: "$", rule: "prose around JSON object not allowed")
            }
            throw .invalidOutput(at: "$", rule: "expected top-level JSON object")
        }
        guard first == 0x7B else {
            if bytes[index...].contains(0x7B) {
                throw .invalidOutput(at: "$", rule: "prose around JSON object not allowed")
            }
            throw .invalidOutput(at: "$", rule: "expected top-level JSON object")
        }
        guard let end = valueEnd(bytes, from: index) else {
            throw .invalidOutput(at: "$", rule: "truncated JSON object")
        }
        var cursor = end
        skipWhitespace(&cursor)
        guard cursor == bytes.count else {
            let next = bytes[cursor]
            if next == 0x7B || next == 0x5B {
                throw .invalidOutput(at: "$", rule: "multiple JSON values not allowed")
            }
            throw .invalidOutput(at: "$", rule: "prose around JSON object not allowed")
        }
    }

    private static func valueEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0, inString = false, escaped = false
        for index in start..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { inString = false }
                continue
            }
            if byte == 0x22 { inString = true }
            else if byte == 0x7B || byte == 0x5B { depth += 1 }
            else if byte == 0x7D || byte == 0x5D {
                depth -= 1
                if depth == 0 { return index + 1 }
                if depth < 0 { return nil }
            }
        }
        return nil
    }

    private static func schemaDiagnostic(_ value: Any, schema: [String: Any], path: String) -> ProviderOutputDiagnostic? {
        if let alternatives = schema["anyOf"] as? [[String: Any]] {
            if alternatives.contains(where: { schemaDiagnostic(value, schema: $0, path: path) == nil }) { return nil }
            if let object = value as? [String: Any] {
                let tagged = alternatives.filter { alternative in
                    guard let properties = alternative["properties"] as? [String: [String: Any]] else { return false }
                    for field in ["kind", "slot"] {
                        guard let tag = object[field] as? String,
                              let fieldSchema = properties[field], let values = fieldSchema["enum"] as? [String] else { continue }
                        if values.contains(tag) { return true }
                    }
                    return false
                }
                if tagged.count == 1, let diagnostic = schemaDiagnostic(value, schema: tagged[0], path: path) {
                    return diagnostic
                }
            }
            return ProviderOutputDiagnostic(path: path, rule: "no schema alternative matched")
        }
        if let values = schema["enum"] as? [Any], !enumMatches(value, values) {
            return ProviderOutputDiagnostic(path: path, rule: "expected enum value")
        }
        guard let type = schema["type"] as? String else { return nil }
        switch type {
        case "object":
            guard let object = value as? [String: Any] else {
                return ProviderOutputDiagnostic(path: path, rule: "expected object")
            }
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            if let required = schema["required"] as? [String] {
                for key in required where object[key] == nil {
                    return ProviderOutputDiagnostic(path: "\(path).\(key)", rule: "required property missing")
                }
            }
            let closed = ProviderJSON.bool(schema["additionalProperties"]) == false
            let additional = schema["additionalProperties"] as? [String: Any]
            for key in object.keys.sorted() {
                let child = "\(path).\(key)"
                if let propertySchema = properties[key] {
                    if let diagnostic = schemaDiagnostic(object[key] as Any, schema: propertySchema, path: child) {
                        return diagnostic
                    }
                } else if closed {
                    return ProviderOutputDiagnostic(path: path, rule: "additional property not allowed")
                } else if let additional,
                          let diagnostic = schemaDiagnostic(object[key] as Any, schema: additional, path: child) {
                    return diagnostic
                }
            }
            return nil
        case "array":
            guard let array = value as? [Any] else {
                return ProviderOutputDiagnostic(path: path, rule: "expected array")
            }
            guard let items = schema["items"] as? [String: Any] else { return nil }
            for (index, item) in array.enumerated() {
                if let diagnostic = schemaDiagnostic(item, schema: items, path: "\(path)[\(index)]") { return diagnostic }
            }
            return nil
        case "string":
            return value is String ? nil : ProviderOutputDiagnostic(path: path, rule: "expected string")
        case "boolean":
            return ProviderJSON.bool(value) != nil ? nil : ProviderOutputDiagnostic(path: path, rule: "expected boolean")
        case "integer":
            return ProviderJSON.integer(value) != nil ? nil : ProviderOutputDiagnostic(path: path, rule: "expected integer")
        case "number":
            return (value as? NSNumber)?.doubleValue.isFinite == true && ProviderJSON.bool(value) == nil
                ? nil : ProviderOutputDiagnostic(path: path, rule: "expected number")
        case "null":
            return value is NSNull ? nil : ProviderOutputDiagnostic(path: path, rule: "expected null")
        default:
            return nil
        }
    }

    private static func enumMatches(_ value: Any, _ allowed: [Any]) -> Bool {
        if let string = value as? String {
            return allowed.contains { ($0 as? String) == string }
        }
        if let number = value as? NSNumber, ProviderJSON.bool(value) == nil {
            return allowed.contains { candidate in
                guard let candidate = candidate as? NSNumber, ProviderJSON.bool(candidate) == nil else { return false }
                return candidate.doubleValue == number.doubleValue
            }
        }
        return false
    }
}

/// The one shown, capped scene batch approval. Freezes its approved prompt context, draft operation, route,
/// base revision and CLI identity, and derives one-use `ProviderConsent` tokens only through its own admission.
public struct SceneBatchDescriptor: Sendable {
    public let batchID: UUID
    public let baseRevisionID: UUID
    public let route: ProviderRoute
    public let identity: ProviderCLIIdentity
    public let promptContext: ScenePromptContext
    public let draftOperation: ProviderOperation
    public let callCap: Int
    public let validFor: Duration

    public init?(batchID: UUID = UUID(), baseRevisionID: UUID, route: ProviderRoute,
                 promptContext: ScenePromptContext, identity: ProviderCLIIdentity,
                 callCap: Int = 3, validFor: Duration = .seconds(900)) {
        guard (1...3).contains(callCap), validFor > .zero,
              route.capability == .scene,
              let prompt = ScenePromptBuilder.draftPrompt(context: promptContext) else { return nil }
        self.batchID = batchID
        self.baseRevisionID = baseRevisionID
        self.route = route
        self.identity = identity
        self.promptContext = promptContext
        draftOperation = ProviderOperation(id: UUID(), baseRevisionID: baseRevisionID, route: route,
                                           purpose: .sceneDraft, prompt: prompt)
        self.callCap = callCap
        self.validFor = min(validFor, .seconds(900))
    }
}

/// Shared three-call budget for one approved scene batch: one draft and at most two follow-ups.
public final class ProviderBatchConsent: Sendable {
    private struct DueFollowUp: Sendable {
        let operationID: UUID
        let purpose: ProviderPurpose
        let prompt: String
    }

    private struct State: Sendable {
        let expires: ContinuousClock.Instant
        var callsUsed = 0
        var pending: UUID?
        var active: UUID?
        var launched: Set<UUID> = []
        var draftAdmitted = false
        var closed = false
        var settledReplies: [UUID: ProviderSceneReply] = [:]
        var lastOperationID: UUID?
        var lastReplyDigest: String?
        var lastReplyText: String?
        var lastAnswerFailed = false
        var dueFollowUp: DueFollowUp?
    }

    public let descriptor: SceneBatchDescriptor
    private let owner: OSAllocatedUnfairLock<State>

    public init(approving descriptor: SceneBatchDescriptor) {
        self.descriptor = descriptor
        owner = OSAllocatedUnfairLock(initialState: State(expires: ContinuousClock.now.advanced(by: descriptor.validFor)))
    }

    public var callCap: Int { descriptor.callCap }
    public var callsUsed: Int { owner.withLock { $0.callsUsed } }
    public var callsRemaining: Int {
        owner.withLock { state in
            guard !state.closed, ContinuousClock.now < state.expires else { return 0 }
            return max(0, descriptor.callCap - state.callsUsed)
        }
    }
    public var isClosed: Bool { owner.withLock { $0.closed || ContinuousClock.now >= $0.expires } }

    /// Exact bounded terminal reply recorded for one settled operation, including answer-level rejections.
    package func settledReply(for operationID: UUID) -> ProviderSceneReply? {
        owner.withLock { $0.settledReplies[operationID] }
    }

    /// Constructs the only repair operation admissible for this batch. Its prompt is derived from the frozen
    /// approved context, the exact settled prior reply, and the due validation report; no prompt text is caller-supplied.
    public func repairOperation(report: ValidationReport) -> ProviderOperation? {
        guard !report.isPass else { return nil }
        return owner.withLock { state in
            guard !state.closed, ContinuousClock.now < state.expires,
                  state.pending == nil, state.active == nil,
                  state.callsUsed < descriptor.callCap, state.draftAdmitted,
                  let priorID = state.lastOperationID, let digest = state.lastReplyDigest,
                  let previous = state.lastReplyText,
                  let prompt = ScenePromptBuilder.repairPrompt(context: descriptor.promptContext,
                                                                previousScene: previous, report: report) else {
                return nil
            }
            let binding = SceneFollowUpBinding(priorOperationID: priorID, priorReplyDigest: digest,
                                               draftOperationID: descriptor.draftOperation.id)
            let operation = ProviderOperation(id: UUID(), baseRevisionID: descriptor.baseRevisionID,
                                              route: descriptor.route, purpose: .sceneRepair, prompt: prompt,
                                              followUpBinding: binding)
            state.dueFollowUp = DueFollowUp(operationID: operation.id, purpose: .sceneRepair, prompt: prompt)
            return operation
        }
    }

    /// Constructs the only revision operation admissible for this batch. Only lint findings from a valid
    /// settled draft may schedule it, and the prompt is derived by the batch from frozen and settled state.
    public func reviseOperation(findings: [SceneFollowUpFinding]) -> ProviderOperation? {
        guard !findings.isEmpty, findings.count <= SceneLimits.maxNodes else { return nil }
        return owner.withLock { state in
            guard !state.closed, ContinuousClock.now < state.expires,
                  state.pending == nil, state.active == nil,
                  state.callsUsed < descriptor.callCap, state.draftAdmitted, !state.lastAnswerFailed,
                  let priorID = state.lastOperationID, let digest = state.lastReplyDigest,
                  let previous = state.lastReplyText,
                  let prompt = ScenePromptBuilder.revisePrompt(context: descriptor.promptContext,
                                                                previousScene: previous, findings: findings) else {
                return nil
            }
            let binding = SceneFollowUpBinding(priorOperationID: priorID, priorReplyDigest: digest,
                                               draftOperationID: descriptor.draftOperation.id)
            let operation = ProviderOperation(id: UUID(), baseRevisionID: descriptor.baseRevisionID,
                                              route: descriptor.route, purpose: .sceneRevise, prompt: prompt,
                                              followUpBinding: binding)
            state.dueFollowUp = DueFollowUp(operationID: operation.id, purpose: .sceneRevise, prompt: prompt)
            return operation
        }
    }

    public func cancel() {
        owner.withLock { $0.closed = true }
    }

    fileprivate func admit(_ operation: ProviderOperation, purpose: ProviderPurpose,
                           authorization: ProviderAuthorization) -> Result<ProviderConsent, ProviderFailure> {
        owner.withLock { state in
            let now = ContinuousClock.now
            guard !state.closed, now < state.expires else { return .failure(.denied) }
            guard state.pending == nil, state.active == nil else { return .failure(.denied) }
            guard state.callsUsed < descriptor.callCap else { return .failure(.denied) }
            guard operation.route == descriptor.route,
                  operation.baseRevisionID == descriptor.baseRevisionID,
                  operation.attachmentDigests.isEmpty,
                  (1...65_536).contains(operation.prompt.utf8.count) else {
                state.closed = true
                return .failure(.denied)
            }
            if let failure = authorization.failure(for: descriptor.route) {
                state.closed = true
                return .failure(failure)
            }
            guard authorization.cliIdentity == descriptor.identity else {
                state.closed = true
                return .failure(.denied)
            }
            switch purpose {
            case .sceneDraft:
                guard operation.purpose == .sceneDraft, state.callsUsed == 0,
                      operation == descriptor.draftOperation, !state.launched.contains(operation.id) else {
                    return .failure(.denied)
                }
            case .sceneRepair, .sceneRevise:
                guard let priorID = state.lastOperationID, let priorDigest = state.lastReplyDigest,
                      operation.followUpBinding == SceneFollowUpBinding(priorOperationID: priorID,
                                                                        priorReplyDigest: priorDigest,
                                                                        draftOperationID: descriptor.draftOperation.id),
                      operation.purpose == purpose, state.draftAdmitted,
                      !state.launched.contains(operation.id), operation.id != descriptor.draftOperation.id,
                      let due = state.dueFollowUp,
                      due.operationID == operation.id, due.purpose == purpose,
                      operation.prompt.utf8.elementsEqual(due.prompt.utf8) else {
                    state.closed = true
                    return .failure(.denied)
                }
                guard !state.lastAnswerFailed || purpose == .sceneRepair else {
                    state.closed = true
                    return .failure(.denied)
                }
                state.dueFollowUp = nil
            default:
                return .failure(.denied)
            }
            let id = operation.id
            let isDraft = purpose == .sceneDraft
            let cap = descriptor.callCap
            let identity = descriptor.identity
            state.pending = id
            let consent = ProviderConsent(
                approvingScene: operation, identity: identity,
                start: { [owner] in
                    owner.withLock { state in
                        guard !state.closed, ContinuousClock.now < state.expires,
                              state.pending == id, state.active == nil, state.callsUsed < cap else { return false }
                        state.pending = nil
                        state.active = id
                        return true
                    }
                },
                spawned: { [owner] in
                    owner.withLock { state in
                        guard state.active == id, state.launched.insert(id).inserted else { return }
                        state.callsUsed += 1
                        if isDraft { state.draftAdmitted = true }
                    }
                },
                notStarted: { [owner] in
                    owner.withLock { state in
                        guard state.active == id, !state.launched.contains(id) else { return }
                        state.active = nil
                    }
                })
            return .success(consent)
        }
    }

    fileprivate func settle(_ operationID: UUID, result: Result<SceneV1, ProviderFailure>,
                            reply: Data?, answerLevel: Bool) {
        owner.withLock { state in
            if state.pending == operationID { state.pending = nil }
            if state.active == operationID { state.active = nil }
            state.dueFollowUp = nil
            let payload: Data
            let failed: Bool
            switch result {
            case .success:
                guard answerLevel, let reply, reply.count <= SceneSchema.maxReplyBytes else { state.closed = true; return }
                payload = reply
                failed = false
            case .failure(let failure):
                guard case .invalidOutput = failure, answerLevel, let reply, reply.count <= SceneSchema.maxReplyBytes else {
                    state.closed = true
                    return
                }
                payload = reply
                failed = true
            }
            guard let text = String(data: payload, encoding: .utf8) else {
                state.closed = true
                return
            }
            state.settledReplies[operationID] = ProviderSceneReply(operationID: operationID, payload: payload)
            state.lastOperationID = operationID
            state.lastReplyDigest = Asset.sha256(of: payload)
            state.lastReplyText = text
            state.lastAnswerFailed = failed
        }
    }
}
