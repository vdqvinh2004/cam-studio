import Foundation
import StudioCore

public struct ProviderPlanContext: Sendable {
    public let episodeID: UUID
    public let canonRevisionID: UUID
    public let brief: ProductBrief
    public let approvedFacts: [ProductFact]
    public let selectedAssets: [Asset]

    public init(episodeID: UUID, canonRevisionID: UUID, brief: ProductBrief, approvedFacts: [ProductFact] = [],
                selectedAssets: [Asset] = []) {
        self.episodeID = episodeID
        self.canonRevisionID = canonRevisionID
        self.brief = brief
        self.approvedFacts = approvedFacts
        self.selectedAssets = selectedAssets
    }

    /// One exact product-name line plus one line per distinct reviewed fact in every edition.
    public var scriptLineCount: Int { 1 + Set((brief.facts + approvedFacts).map(\.id)).count }
}

public struct ProviderEditContext: Sendable {
    public let episode: Episode
    public let eligibleVoices: [EditionLanguage: [VoiceBinding]]
    public let selectedAssets: [Asset]

    public init(episode: Episode, eligibleVoices: [EditionLanguage: [VoiceBinding]] = [:], selectedAssets: [Asset] = []) {
        self.episode = episode
        self.eligibleVoices = eligibleVoices
        self.selectedAssets = selectedAssets
    }
}

public struct TextPlanning: Sendable {
    private let process: ProviderProcess
    private let qualification: ProviderQualificationService
    private let observe: (@Sendable (ProviderTranscript) -> Void)?

    public init(storage: URL) {
        self.init(storage: storage, observeStdout: nil)
    }

    package init(storage: URL, observeStdout: (@Sendable (Data) -> Void)?) {
        process = ProviderProcess(storage: storage)
        qualification = ProviderQualificationService(storage: storage)
        observe = observeStdout.map { observer in { @Sendable transcript in observer(transcript.stdout) } }
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, version: String) {
        self.process = process
        qualification = ProviderQualificationService(process: process, testExecutable: testExecutable, version: version)
        observe = nil
    }

    public func plan(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderPlanContext,
                     authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<Episode, ProviderFailure> {
        guard operation.purpose == .plan else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization, explicitChoice: explicitChoice,
                         shape: Self.planShape(lines: context.scriptLineCount), progress: progress) { payload in
            Self.plan(payload, operation: operation, context: context)
        }
    }

    public func edit(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderEditContext,
                     authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<EditIntent, ProviderFailure> {
        guard operation.purpose == .edit else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization, explicitChoice: explicitChoice,
                         shape: Self.editShape, progress: progress) { payload in
            Self.edit(payload, operation: operation, context: context)
        }
    }

    private func run<Candidate: Sendable>(_ operation: ProviderOperation, consent: ProviderConsent,
                                          authorization: ProviderAuthorization, explicitChoice: URL?, shape: ProviderShape,
                                          progress: @escaping @Sendable (ProviderProgress) -> Void,
                                          decode: @escaping @Sendable ([String: Any]) -> Result<Candidate, ProviderFailure>) async
        -> Result<Candidate, ProviderFailure> {
        guard operation.route.capability == .text, operation.attachmentDigests.isEmpty else { return .failure(.denied) }
        switch await qualification.authorizedInstallation(operation.route, authorization: authorization, explicitChoice: explicitChoice) {
        case .failure(let failure): return .failure(failure)
        case .success(let installed):
            return await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                            shape: shape, progress: progress, observe: observe, decode: decode)
        }
    }

    static func decodePlan(_ transcript: ProviderTranscript, operation: ProviderOperation,
                           context: ProviderPlanContext) -> Result<Episode, ProviderFailure> {
        guard operation.route.capability == .text, operation.purpose == .plan else { return .failure(.denied) }
        return Result { () throws(ProviderFailure) -> [String: Any] in
            try TextCLICommand.payload(from: transcript, provider: operation.route.provider, shape: planShape(lines: context.scriptLineCount))
        }.flatMap { plan($0, operation: operation, context: context) }
    }

    private static func plan(_ payload: [String: Any], operation: ProviderOperation,
                             context: ProviderPlanContext) -> Result<Episode, ProviderFailure> {
        Result { () throws(ProviderFailure) -> Episode in
            let output: PlanOutput = try decode(payload)
            guard output.version == 1 else { throw .invalidOutput(at: "$.version", rule: "expected plan version 1") }
            guard output.baseRevisionID == operation.baseRevisionID else {
                throw .invalidOutput(at: "$.baseRevisionID", rule: "must match the approved base revision")
            }
            let episode = Episode(id: output.id, brief: context.brief, canonRevisionID: output.canonRevisionID,
                                  shots: output.shots, editions: output.editions)
            do throws(CutPlanViolation) {
                try episode.validateProviderCandidate(expectedEpisodeID: context.episodeID, expectedCanonRevisionID: context.canonRevisionID,
                                                      expectedBrief: context.brief, approvedFacts: context.approvedFacts,
                                                      assets: context.selectedAssets)
            } catch {
                let reason = ProviderOutputDiagnostic(path: error.path, rule: error.rule)
                throw error.error == .invalidTimeline ? .invalidShotRanges(reason) : .invalidOutput(reason: reason)
            }
            if let i = output.editions.firstIndex(where: { $0.script.count != context.scriptLineCount }) {
                throw .wrongScriptLineCount(.init(path: "$.editions[\(i)].script", rule: "expected exactly \(context.scriptLineCount) reviewed lines"))
            }
            return episode
        }
    }

    static func decodeEdit(_ transcript: ProviderTranscript, operation: ProviderOperation,
                           context: ProviderEditContext) -> Result<EditIntent, ProviderFailure> {
        guard operation.route.capability == .text, operation.purpose == .edit else { return .failure(.denied) }
        return Result { () throws(ProviderFailure) -> [String: Any] in
            try TextCLICommand.payload(from: transcript, provider: operation.route.provider, shape: editShape)
        }.flatMap { edit($0, operation: operation, context: context) }
    }

    private static func edit(_ payload: [String: Any], operation: ProviderOperation,
                             context: ProviderEditContext) -> Result<EditIntent, ProviderFailure> {
        Result { () throws(ProviderFailure) -> EditIntent in
            let output: EditOutput = try decode(payload)
            guard output.version == 1 else { throw .invalidOutput }
            if case let .changeNarrator(language, voice) = output.intent.operation {
                guard context.eligibleVoices[language]?.contains(voice) == true else { throw .invalidOutput }
            }
            do {
                _ = try output.intent.scope(in: context.episode, acceptedHead: operation.baseRevisionID, assets: context.selectedAssets)
            } catch { throw .invalidOutput }
            return output.intent
        }
    }

    private static func decode<Output: Decodable>(_ object: [String: Any]) throws(ProviderFailure) -> Output {
        do {
            let bytes = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(Output.self, from: bytes)
        } catch let error as DecodingError {
            let context: DecodingError.Context
            let rule: String
            switch error {
            case .typeMismatch(_, let details): (context, rule) = (details, "decoded type mismatch")
            case .valueNotFound(_, let details): (context, rule) = (details, "required decoded value missing")
            case .keyNotFound(_, let details): (context, rule) = (details, "required decoded key missing")
            case .dataCorrupted(let details): (context, rule) = (details, "invalid decoded value")
            @unknown default: throw .invalidOutput(at: "$", rule: "typed decoding failed")
            }
            // These keys were first checked by the closed schema, not copied from an unknown provider key.
            let path = context.codingPath.reduce("$") { path, key in
                key.intValue.map { "\(path)[\($0)]" } ?? "\(path).\(key.stringValue)"
            }
            throw .invalidOutput(at: path, rule: rule)
        } catch { throw .invalidOutput(at: "$", rule: "typed decoding failed") }
    }

    private struct PlanOutput: Decodable {
        let version: Int
        let baseRevisionID: UUID
        let id: UUID
        let canonRevisionID: UUID
        let shots: [Shot]
        let editions: [CutEdition]
    }

    private struct EditOutput: Decodable {
        let version: Int
        let intent: EditIntent
    }

    private static let grade: ProviderShape = .anyOf([.literal("neutral"), .literal("darker"), .literal("brighter")])
    private static let language: ProviderShape = .anyOf([.literal("en"), .literal("vi")])

    static func planSchema(lines: Int) -> [String: Any] { planShape(lines: lines).schema }

    private static func planShape(lines: Int) -> ProviderShape {
        let layer: ProviderShape = .anyOf([
            .object(["photo": .object(["_0": .object(["assetDigest": .string, "illustrative": .boolean])])]),
            .object(["productName": .object([:])]), .object(["accent": .object([:])]),
        ])
        let visual: ProviderShape = .object([
            "template": .anyOf([.literal("photoMotion"), .literal("productCard")]),
            "palette": .anyOf([.literal("neutral"), .literal("warm"), .literal("cool")]), "grade": grade,
            "layers": .array(layer), "keyframes": .array(.object(["frame": .integer, "scale": .number, "x": .number, "y": .number])),
        ])
        let range: ProviderShape = .described(
            "Half-open frame range [start, end): end is exclusive and equals the next shot's start. The first start is 0 and the last end is \(Episode.frameCount). Example: {\"start\":0,\"end\":300} then {\"start\":300,\"end\":600}.",
            .object(["start": .integer, "end": .integer]))
        let shotID: ProviderShape = .described("A fresh UUID (8-4-4-4-12 hexadecimal digits), not a numbered label.", .uuid)
        let shot: ProviderShape = .object(["id": shotID, "range": range, "visual": visual])
        let lineID: ProviderShape = .described(
            "A UUID shared by the corresponding script line in both en and vi editions: each script line uses the same id in en and vi, not a numbered label.",
            .uuid)
        let line: ProviderShape = .object(["id": lineID, "text": .string, "factID": .anyOf([.uuid, .null])])
        let script: ProviderShape = .described(
            "Exactly \(lines) lines: the exact product name, then each reviewed fact once, in the same order, verbatim in this edition's language with its fact ID. Corresponding lines in the en and vi scripts must use the same id, matching one-to-one by position.",
            .array(line)) // Claude's schema does not support exact array lengths; validate locally.
        let edition: ProviderShape = .object(["language": language, "script": script, "captions": .array(.null)])
        return .object(["version": .integer, "baseRevisionID": .uuid, "id": .uuid, "canonRevisionID": .uuid,
                        "shots": .described("3 to 5 shots covering frames 0 to \(Episode.frameCount) with no gaps.",
                                            .array(shot)),
                        "editions": .array(edition)])
    }

    private static let editShape: ProviderShape = {
        let preset: ProviderShape = .object(["engine": .string, "modelRevision": .string, "preset": .string])
        let voice: ProviderShape = .anyOf([
            .object(["recording": .object(["assetDigest": .string])]),
            .object(["preset": .object(["_0": preset, "assetDigest": .string])]),
        ])
        let operation: ProviderShape = .anyOf([
            .object(["gradeScene": .object(["shotID": .string, "grade": grade])]),
            .object(["changeNarrator": .object(["language": language, "voice": voice])]),
        ])
        return .object(["version": .integer, "intent": .object(["baseRevisionID": .string, "episodeID": .string, "operation": operation])])
    }()
}
