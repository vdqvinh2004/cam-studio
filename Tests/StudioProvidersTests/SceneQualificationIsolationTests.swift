import CryptoKit
import Foundation
import StudioCore
import Testing
@testable import StudioProviders

// Review 2 findings 12, 14, 15, 19: scene consent and qualification stay isolated from text records,
// public consents and fixed-prompt probes, and a scene qualification proves the real scene command.

private enum Iso {
    static let version = "0.179.0"
    static let base = UUID(uuidString: "84c1cc9d-49bd-4b04-9ff4-7d1775846c09")!
    static let scenes = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes/reference/review.json")

    static func record(_ fields: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func codex(_ text: String) -> String {
        record(["type": "thread.started", "thread_id": "t"]) + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": text]])
            + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    }

    static let sceneRoute = ProviderRoute(provider: .codex, capability: .scene)!
    static let textRoute = ProviderRoute(provider: .codex, capability: .text)!

    /// One fake CLI: `ok` for the text probe, `probe` for the scene probe, `reply` for scene drafts.
    static func cli(_ files: FakeProcessDirectory, probe: String = ProviderQualificationService.probeSceneJSON,
                    reply: String? = nil, release: URL? = nil, keepSchema: URL? = nil) throws -> ExecutableIdentity {
        let okFile = files.root.appending(path: "ok.jsonl"), probeFile = files.root.appending(path: "probe.jsonl")
        let replyFile = files.root.appending(path: "reply.jsonl")
        try Data(codex("{\"ok\":true}").utf8).write(to: okFile)
        try Data(codex(probe).utf8).write(to: probeFile)
        try Data(codex(reply ?? (try String(contentsOf: scenes, encoding: .utf8))).utf8).write(to: replyFile)
        let spawns = files.root.appending(path: "spawns").path
        let wait = release.map { "i=0; while [ ! -f '\($0.path)' ] && [ \"$i\" -lt 1000 ]; do /bin/sleep 0.01; i=$((i+1)); done" } ?? ":"
        let keep = keepSchema.map { "[ -f schema.json ] && /bin/cp schema.json '\($0.path)'" } ?? ""
        return try files.script("""
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(spawns)'
            \(keep)
            case "$prompt" in
              You\\ write\\ ONE\\ SceneV1*) \(wait); /bin/cat '\(replyFile.path)' ;;
              Return\\ exactly\\ this\\ JSON*) /bin/cat '\(probeFile.path)' ;;
              *) /bin/cat '\(okFile.path)' ;;
            esac
            """)
    }

    static func spawnCount(_ files: FakeProcessDirectory) -> Int {
        ((try? String(contentsOf: files.root.appending(path: "spawns"), encoding: .utf8)) ?? "")
            .split(separator: "\n").count
    }

    static func service(_ files: FakeProcessDirectory, _ executable: ExecutableIdentity) -> ProviderQualificationService {
        ProviderQualificationService(process: ProviderProcess(storage: files.root), testExecutable: executable, version: version)
    }

    static func auth(_ route: ProviderRoute, _ identity: ProviderCLIIdentity? = nil) -> ProviderAuthorization {
        ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true, cliIdentity: identity)
    }

    @discardableResult
    static func qualify(_ files: FakeProcessDirectory, _ executable: ExecutableIdentity, _ route: ProviderRoute) async
        -> (Result<ProviderQualificationResult, ProviderFailure>, ProviderQualificationRequest?) {
        let service = service(files, executable)
        guard let request = try? await service.prepare(route, authorization: auth(route)).get() else { return (.failure(.notCleared), nil) }
        let result = await service.qualify(request, authorization: auth(route), consent: ProviderConsent(approving: request.operation))
        return (result, request)
    }

    static func draft(_ route: ProviderRoute, _ text: String = "go") -> ProviderOperation {
        ProviderOperation(id: UUID(), baseRevisionID: base, route: route, purpose: .sceneDraft,
                          prompt: SceneSchema.specText + "\n\n" + text)
    }
}

@Suite("Scene consent and qualification isolation (review 2: 12, 14, 15, 19)")
struct SceneQualificationIsolationTests {
    @Test("a public consent cannot run a scene draft and nothing spawns")
    func publicConsentIsDeniedForSceneDraft() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let exe = try Iso.cli(files)
        let (result, request) = await Iso.qualify(files, exe, Iso.sceneRoute)
        _ = try result.get()
        let before = Iso.spawnCount(files)
        let authoring = SceneAuthoring(process: ProviderProcess(storage: files.root), testExecutable: exe, version: Iso.version)
        let op = Iso.draft(Iso.sceneRoute)
        let run = await authoring.sceneDraft(op, consent: ProviderConsent(approving: op),
                                             authorization: Iso.auth(Iso.sceneRoute, request?.identity))
        #expect(run.failure == .denied)
        #expect(Iso.spawnCount(files) == before)
    }

    @Test("one scene consent runs once; the second use is denied without a spawn")
    func sceneConsentIsOneUse() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let exe = try Iso.cli(files)
        let (result, request) = await Iso.qualify(files, exe, Iso.sceneRoute)
        _ = try result.get()
        let identity = try #require(request?.identity)
        let authoring = SceneAuthoring(process: ProviderProcess(storage: files.root), testExecutable: exe, version: Iso.version)
        let op = Iso.draft(Iso.sceneRoute)
        let consent = ProviderConsent(approvingScene: op, identity: identity) { true }
        let first = await authoring.sceneDraft(op, consent: consent, authorization: Iso.auth(Iso.sceneRoute, identity))
        _ = try first.get()
        let before = Iso.spawnCount(files)
        let second = await authoring.sceneDraft(op, consent: consent, authorization: Iso.auth(Iso.sceneRoute, identity))
        #expect(second.failure == .denied)
        #expect(Iso.spawnCount(files) == before)
    }

    @Test("a stored text qualification and a built-in text record never qualify a scene route")
    func textRecordsDoNotQualifyScene() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let exe = try Iso.cli(files)
        let (textResult, request) = await Iso.qualify(files, exe, Iso.textRoute)
        _ = try textResult.get()
        let identity = try #require(request?.identity)
        let service = Iso.service(files, exe)
        #expect(await service.hasEvidence(for: Iso.textRoute, authorization: Iso.auth(Iso.textRoute, identity)))
        let scene = await service.authorizedInstallation(Iso.sceneRoute, authorization: Iso.auth(Iso.sceneRoute, identity), explicitChoice: nil)
        #expect(scene.failure == .notCleared)

        let text = try #require(RuntimeQualificationStore.record(for: Iso.textRoute, version: Iso.version, executable: exe))
        let store = RuntimeQualificationStore(storage: files.root, builtIns: [text])
        #expect(store.contains(route: Iso.textRoute, version: Iso.version, executable: exe))
        #expect(!store.contains(route: Iso.sceneRoute, version: Iso.version, executable: exe))
    }

    @Test("qualification operations are refused at the process layer unless fixed, matching and unattached")
    func processRefusesNonFixedQualification() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let exe = try Iso.cli(files)
        let process = ProviderProcess(storage: files.root)
        let command = ProcessCommand(executable: exe, arguments: [])
        func run(_ op: ProviderOperation, _ consent: ProviderConsent? = nil) async -> ProviderFailure? {
            await process.run(op, consent: consent ?? ProviderConsent(approving: op), command: command).failure
        }
        let free = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: Iso.textRoute, purpose: .qualification, prompt: "anything")
        #expect(await run(free) == .denied)
        let sceneFree = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: Iso.sceneRoute, purpose: .sceneQualification, prompt: "anything")
        #expect(await run(sceneFree) == .denied)
        let still = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: ProviderRoute(provider: .codex, capability: .still)!,
                                      purpose: .qualification, prompt: "anything", attachmentDigests: ["d"])
        #expect(await run(still) == .denied)
        let fixedPrompt = try #require(ProviderQualificationService.prompt(for: .sceneQualification))
        let crossed = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: Iso.textRoute, purpose: .sceneQualification, prompt: fixedPrompt)
        #expect(await run(crossed) == .denied)
        let attached = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: Iso.sceneRoute, purpose: .sceneQualification,
                                         prompt: fixedPrompt, attachmentDigests: ["d"])
        #expect(await run(attached) == .denied)
        // A scene-call consent (identity plus budget callback) cannot be spent on a probe.
        let probe = ProviderOperation(id: UUID(), baseRevisionID: Iso.base, route: Iso.sceneRoute, purpose: .sceneQualification, prompt: fixedPrompt)
        let identity = ProviderCLIIdentity(executable: exe, version: Iso.version)
        #expect(await run(probe, ProviderConsent(approvingScene: probe, identity: identity) { true }) == .denied)
        #expect(Iso.spawnCount(files) == 0)
    }

    @Test("scene qualification runs the real schema and strict parser, and binds the record to the schema")
    func sceneProbeUsesRealSchemaAndBindsRecord() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let schemaCopy = files.root.appending(path: "seen-schema.json")
        let exe = try Iso.cli(files, keepSchema: schemaCopy)
        let (result, request) = await Iso.qualify(files, exe, Iso.sceneRoute)
        _ = try result.get()
        let seen = try JSONSerialization.jsonObject(with: Data(contentsOf: schemaCopy)) as? NSDictionary
        #expect(seen == (SceneSchema.jsonSchema as NSDictionary))
        let file = files.root.appending(path: "ProviderQualification/codex-scene-\(Iso.version).json")
        var text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains(ProviderQualificationService.sceneDigest))
        #expect(await Iso.service(files, exe).hasEvidence(for: Iso.sceneRoute, authorization: Iso.auth(Iso.sceneRoute, request?.identity)))
        // A record made before a schema change carries another digest and no longer qualifies.
        text = text.replacingOccurrences(of: ProviderQualificationService.sceneDigest, with: String(repeating: "0", count: 64))
        try Data(text.utf8).write(to: file)
        #expect(await Iso.service(files, exe).hasEvidence(for: Iso.sceneRoute, authorization: Iso.auth(Iso.sceneRoute, request?.identity)) == false)
    }

    @Test("the text probe reply or a different scene does not qualify the scene route")
    func wrongProbeRepliesDoNotQualify() async throws {
        for reply in ["{\"ok\":true}", try String(contentsOf: Iso.scenes, encoding: .utf8)] {
            let files = try FakeProcessDirectory(); defer { files.clean() }
            let exe = try Iso.cli(files, probe: reply)
            let (result, _) = await Iso.qualify(files, exe, Iso.sceneRoute)
            #expect(result.failure != nil)
            #expect(!FileManager.default.fileExists(atPath: files.root.appending(path: "ProviderQualification/codex-scene-\(Iso.version).json").path))
        }
    }

    @Test("a busy admission reports not-started and never spawned; a launch reports spawned")
    func callCountFollowsRealLaunches() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let release = files.root.appending(path: "release")
        let exe = try Iso.cli(files, release: release)
        let (result, request) = await Iso.qualify(files, exe, Iso.sceneRoute)
        _ = try result.get()
        let identity = try #require(request?.identity)
        let authoring = SceneAuthoring(process: ProviderProcess(storage: files.root), testExecutable: exe, version: Iso.version)
        let log = LaunchLog()
        func consent(_ op: ProviderOperation, _ name: String) -> ProviderConsent {
            ProviderConsent(approvingScene: op, identity: identity, start: { log.add("reserved-\(name)"); return true },
                            spawned: { log.add("spawned-\(name)") }, notStarted: { log.add("released-\(name)") })
        }
        let first = Iso.draft(Iso.sceneRoute, "first")
        let task = Task { await authoring.sceneDraft(first, consent: consent(first, "a"), authorization: Iso.auth(Iso.sceneRoute, identity)) }
        let clock = ContinuousClock(); let limit = clock.now.advanced(by: .seconds(5))
        while clock.now < limit && !log.has("spawned-a") { try await Task.sleep(for: .milliseconds(10)) }
        let second = Iso.draft(Iso.sceneRoute, "second")
        let busy = await authoring.sceneDraft(second, consent: consent(second, "b"), authorization: Iso.auth(Iso.sceneRoute, identity))
        #expect(busy.failure == .busy)
        try Data().write(to: release)
        _ = await task.value
        #expect(log.has("reserved-b") && log.has("released-b") && !log.has("spawned-b"))
        #expect(log.has("spawned-a") && !log.has("released-a"))
    }

    /// Review-3 finding 8 and review-4 finding 14: the digest derives from the real argv builders and
    /// parser outputs on a fixed corpus, and old revision-string records no longer qualify.
    @Test("scene qualification digest binds real argv and parser corpus and refuses legacy records")
    func sceneQualificationDigestBindsSpecAndParser() async throws {
        let files = try FakeProcessDirectory(); defer { files.clean() }
        let exe = try Iso.cli(files)
        let (result, request) = await Iso.qualify(files, exe, Iso.sceneRoute)
        _ = try result.get()
        let schema = try JSONSerialization.data(withJSONObject: SceneSchema.jsonSchema, options: [.sortedKeys])
        let prompt = try #require(ProviderQualificationService.prompt(for: .sceneQualification))
        let hash = { (data: Data) in SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let legacy = hash(schema + Data(prompt.utf8))
        let previous = hash(schema + Data(SceneSchema.specText.utf8) + Data(prompt.utf8) + Data("scene-parser-v1".utf8))
        let current = ProviderQualificationService.sceneDigest
        #expect(legacy != current)
        #expect(previous != current)

        let vectors = ProviderQualificationService.sceneArgumentVectors
        #expect(vectors.map { $0.provider } == [.claude, .codex])
        #expect(vectors.allSatisfy { $0.arguments == TextCLICommand.arguments(for: $0.provider, schema: schema) })
        #expect(ProviderQualificationService.sceneDigest(
            schema: schema, specText: SceneSchema.specText, scenePrompt: prompt,
            argumentVectors: vectors,
            parserFingerprint: ProviderQualificationService.sceneParserFingerprint) == current)
        #expect(ProviderQualificationService.sceneDigest(
            schema: schema, specText: SceneSchema.specText + " changed", scenePrompt: prompt,
            argumentVectors: vectors,
            parserFingerprint: ProviderQualificationService.sceneParserFingerprint) != current)

        // Finding 14 failing input: drop a fixed Claude option without changing any revision string.
        let mutated = vectors.map { vector -> (provider: ProviderVendor, arguments: [String]) in
            guard vector.provider == .claude else { return vector }
            #expect(vector.arguments.contains("--disable-slash-commands"))
            return (vector.provider, vector.arguments.filter { $0 != "--disable-slash-commands" })
        }
        #expect(mutated.map { $0.arguments } != vectors.map { $0.arguments })
        #expect(ProviderQualificationService.sceneDigest(
            schema: schema, specText: SceneSchema.specText, scenePrompt: prompt,
            argumentVectors: mutated,
            parserFingerprint: ProviderQualificationService.sceneParserFingerprint) != current)

        #expect(ProviderQualificationService.parserFingerprint(using: SceneAuthoring.parseScene)
                == ProviderQualificationService.sceneParserFingerprint)
        let alteredParser: (ProviderTranscript, ProviderVendor) -> Result<SceneV1, ProviderFailure> = { transcript, provider in
            let parsed = SceneAuthoring.parseScene(transcript, provider: provider)
            if case .failure = parsed, let scene = ProviderQualificationService.probeScene {
                return .success(scene)
            }
            return parsed
        }
        #expect(ProviderQualificationService.parserFingerprint(using: alteredParser)
                != ProviderQualificationService.sceneParserFingerprint)
        #expect(ProviderQualificationService.sceneDigest(
            schema: schema, specText: SceneSchema.specText, scenePrompt: prompt,
            argumentVectors: vectors,
            parserFingerprint: ProviderQualificationService.parserFingerprint(using: alteredParser)) != current)

        let file = files.root.appending(path: "ProviderQualification/codex-scene-\(Iso.version).json")
        let record = try String(contentsOf: file, encoding: .utf8)
        #expect(record.contains(current))
        try Data(record.replacingOccurrences(of: current, with: previous).utf8).write(to: file)
        #expect(await Iso.service(files, exe).hasEvidence(for: Iso.sceneRoute,
                                                         authorization: Iso.auth(Iso.sceneRoute, request?.identity)) == false)
    }
}

private final class LaunchLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []
    func add(_ event: String) { lock.withLock { events.append(event) } }
    func has(_ event: String) -> Bool { lock.withLock { events.contains(event) } }
}

private extension Result {
    var failure: Failure? { if case .failure(let error) = self { error } else { nil } }
}
