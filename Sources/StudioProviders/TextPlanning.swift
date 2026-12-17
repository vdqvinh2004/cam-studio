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

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        qualification = ProviderQualificationService(storage: storage)
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, version: String) {
        self.process = process
        qualification = ProviderQualificationService(process: process, testExecutable: testExecutable, version: version)
    }

    public func plan(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderPlanContext,
                     authorization: ProviderAuthorization? = nil, explicitChoice: URL? = nil,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<Episode, ProviderFailure> {
        guard operation.purpose == .plan else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization, explicitChoice: explicitChoice,
                         shape: Self.planShape, progress: progress) { payload in
            Self.plan(payload, operation: operation, context: context)
        }
    }

    public func edit(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderEditContext,
                     authorization: ProviderAuthorization? = nil, explicitChoice: URL? = nil,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<EditIntent, ProviderFailure> {
        guard operation.purpose == .edit else { return .failure(.denied) }
        return await run(operation, consent: consent, authorization: authorization, explicitChoice: explicitChoice,
                         shape: Self.editShape, progress: progress) { payload in
            Self.edit(payload, operation: operation, context: context)
        }
    }

    private func run<Candidate: Sendable>(_ operation: ProviderOperation, consent: ProviderConsent,
                                          authorization: ProviderAuthorization?, explicitChoice: URL?, shape: ProviderShape,
                                          progress: @escaping @Sendable (ProviderProgress) -> Void,
                                          decode: @escaping @Sendable ([String: Any]) -> Result<Candidate, ProviderFailure>) async
        -> Result<Candidate, ProviderFailure> {
        guard operation.route.capability == .text, operation.attachmentDigests.isEmpty else { return .failure(.denied) }
        switch await qualification.authorizedInstallation(operation.route, authorization: authorization, explicitChoice: explicitChoice) {
        case .failure(let failure): return .failure(failure)
        case .success(let installed):
            return await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                            shape: shape, progress: progress, decode: decode)
        }
    }

    static func decodePlan(_ transcript: ProviderTranscript, operation: ProviderOperation,
                           context: ProviderPlanContext) -> Result<Episode, ProviderFailure> {
        guard operation.route.capability == .text, operation.purpose == .plan else { return .failure(.denied) }
        return Result { () throws(ProviderFailure) -> [String: Any] in
            try TextCLICommand.payload(from: transcript, provider: operation.route.provider, shape: planShape)
        }.flatMap { plan($0, operation: operation, context: context) }
    }

    private static func plan(_ payload: [String: Any], operation: ProviderOperation,
                             context: ProviderPlanContext) -> Result<Episode, ProviderFailure> {
        Result { () throws(ProviderFailure) -> Episode in
            let output: PlanOutput = try decode(payload)
            guard output.version == 1, output.baseRevisionID == operation.baseRevisionID else { throw .invalidOutput }
            let episode = Episode(id: output.id, brief: context.brief, canonRevisionID: output.canonRevisionID,
                                  shots: output.shots, editions: output.editions)
            do {
                try episode.validateCandidate(expectedEpisodeID: context.episodeID, expectedCanonRevisionID: context.canonRevisionID,
                                              expectedBrief: context.brief, approvedFacts: context.approvedFacts, assets: context.selectedAssets)
            } catch { throw .invalidOutput }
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
        guard let bytes = try? JSONSerialization.data(withJSONObject: object),
              let output = try? JSONDecoder().decode(Output.self, from: bytes) else { throw .invalidOutput }
        return output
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

    private static let planShape: ProviderShape = {
        let layer: ProviderShape = .anyOf([
            .object(["photo": .object(["_0": .object(["assetDigest": .string, "illustrative": .boolean])])]),
            .object(["productName": .object([:])]), .object(["accent": .object([:])]),
        ])
        let visual: ProviderShape = .object([
            "template": .anyOf([.literal("photoMotion"), .literal("productCard")]),
            "palette": .anyOf([.literal("neutral"), .literal("warm"), .literal("cool")]), "grade": grade,
            "layers": .array(layer), "keyframes": .array(.object(["frame": .integer, "scale": .number, "x": .number, "y": .number])),
        ])
        let shot: ProviderShape = .object(["id": .string, "range": .object(["start": .integer, "end": .integer]), "visual": visual])
        let line: ProviderShape = .object(["id": .string, "text": .string, "factID": .anyOf([.string, .null])])
        let edition: ProviderShape = .object(["language": language, "script": .array(line), "captions": .array(.null)])
        return .object(["version": .integer, "baseRevisionID": .string, "id": .string, "canonRevisionID": .string,
                        "shots": .array(shot), "editions": .array(edition)])
    }()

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
