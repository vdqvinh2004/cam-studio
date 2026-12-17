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
    private let executable: ExecutableIdentity?

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        executable = nil // Detection never supplies launch authority. No CLI has qualified isolation or billing evidence.
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity) {
        self.process = process
        executable = testExecutable
    }

    public func plan(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderPlanContext,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<Episode, ProviderFailure> {
        guard operation.purpose == .plan else { return .failure(.denied) }
        return await run(operation, consent: consent, shape: Self.planShape, progress: progress) {
            Self.decodePlan($0, operation: operation, context: context)
        }
    }

    public func edit(_ operation: ProviderOperation, consent: ProviderConsent, context: ProviderEditContext,
                     progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async -> Result<EditIntent, ProviderFailure> {
        guard operation.purpose == .edit else { return .failure(.denied) }
        return await run(operation, consent: consent, shape: Self.editShape, progress: progress) {
            Self.decodeEdit($0, operation: operation, context: context)
        }
    }

    private func run<Candidate: Sendable>(_ operation: ProviderOperation, consent: ProviderConsent, shape: ProviderShape,
                                          progress: @escaping @Sendable (ProviderProgress) -> Void,
                                          decode: @escaping @Sendable (ProviderTranscript) -> Result<Candidate, ProviderFailure>) async
        -> Result<Candidate, ProviderFailure> {
        guard operation.route.capability == .text, operation.attachmentDigests.isEmpty else { return .failure(.denied) }
        let provider = operation.route.provider
        // The documented OpenCode prompt is argv, not private stdin; parse fixtures but never launch it.
        guard provider != .opencode else { return .failure(.unsupported) }
        guard let executable else { return .failure(.notCleared) }
        guard let schema = try? JSONSerialization.data(withJSONObject: shape.schema, options: [.sortedKeys]) else {
            return .failure(.providerUnavailable)
        }
        let arguments: [String] = switch provider {
        case .claude:
            ["-p", "--input-format", "text", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
             "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config", "--mcp-config", "{\"mcpServers\":{}}",
             "--tools", "", "--disable-slash-commands", "--permission-mode", "dontAsk", "--json-schema", String(decoding: schema, as: UTF8.self)]
        case .codex:
            Self.codexBaseArgs + ["--sandbox", "read-only", "--disable", "shell_tool", "--disable", "image_generation",
                                  "--output-schema", "schema.json", "-"]
        case .opencode: []
        }
        return await process.run(operation, consent: consent, command: ProcessCommand(executable: executable, arguments: arguments),
                                 progress: progress, prepare: { scratch in
            guard provider == .codex else { return nil }
            do { try schema.write(to: scratch.appending(path: "schema.json"), options: .withoutOverwriting); return nil }
            catch { return .providerUnavailable }
        }, finish: { transcript, _ in decode(transcript) })
    }

    static let codexBaseArgs = ["--ask-for-approval", "never", "-c", "web_search=\"disabled\"", "exec", "--json", "--color", "never",
                                "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules"]

    static func decodePlan(_ transcript: ProviderTranscript, operation: ProviderOperation,
                           context: ProviderPlanContext) -> Result<Episode, ProviderFailure> {
        guard operation.route.capability == .text, operation.purpose == .plan else { return .failure(.denied) }
        return Result { () throws(ProviderFailure) -> Episode in
            let output: PlanOutput = try decode(transcript, provider: operation.route.provider, shape: planShape)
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
        return Result { () throws(ProviderFailure) -> EditIntent in
            let output: EditOutput = try decode(transcript, provider: operation.route.provider, shape: editShape)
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

    private static func decode<Output: Decodable>(_ transcript: ProviderTranscript, provider: ProviderVendor, shape: ProviderShape)
        throws(ProviderFailure) -> Output {
        let object: [String: Any]
        switch provider {
        case .claude: object = try ProviderTerminal.claude(transcript)
        case .codex:
            guard let text = try ProviderTerminal.codex(transcript, still: false).finalText else { throw .invalidOutput }
            object = try ProviderJSON.object(Data(text.utf8))
        case .opencode: object = try ProviderJSON.object(Data(ProviderTerminal.openCode(transcript).utf8))
        }
        guard shape.accepts(object), let bytes = try? JSONSerialization.data(withJSONObject: object),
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
