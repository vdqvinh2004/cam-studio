import Foundation
import StudioCore
import Testing
@testable import StudioProviders

// T023/T030 (002-scene-dsl): sceneDraft uses stdin only (<= 64 KiB), Core's schema as the schema
// argument, decodes the stored reply strictly through Core, uses the 240 s scene deadline, sends no
// tools, and allows one live scene attempt at a time app-wide.

private enum SceneAuthoringFixture {
    static let base = UUID(uuidString: "84c1cc9d-49bd-4b04-9ff4-7d1775846c09")!
    static let version = "0.179.0"
    static let scenes = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)

    static func storedSceneData() throws -> Data {
        try Data(contentsOf: scenes.appending(path: "reference/review.json"))
    }

    /// The fixed reply the scene qualification probe expects from the fake CLI.
    static func probeObject() -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(ProviderQualificationService.probeSceneJSON.utf8))) as? [String: Any] ?? [:]
    }

    static func storedSceneObject() throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: storedSceneData()) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    static func scenePrompt(extra: String = "") -> String {
        SceneSchema.specText + "\n\nStyle: review\nShot brief: Review the Cam Flask.\nApproved facts: It holds 500 mL.\nApproved characters: mika (poses: idle; expressions: happy)\nLabels: price, pros, cons, rating" + (extra.isEmpty ? "" : "\n" + extra)
    }

    static func record(_ fields: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func compactJSON(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    static func envelope(_ vendor: ProviderVendor, payload: [String: Any]) throws -> String {
        switch vendor {
        case .claude:
            return try record(["type": "system", "subtype": "ui_invalidate"])
                + record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                          "apiKeySource": "none", "permissionMode": "dontAsk"])
                + record(["type": "system", "subtype": "status", "status": "requesting"])
                + record(["type": "stream_event", "event": ["type": "content_block_start",
                                                            "content_block": ["type": "tool_use", "name": "StructuredOutput"]]])
                + record(["type": "assistant", "message": ["content": [["type": "tool_use", "name": "StructuredOutput", "input": payload]]]])
                + record(["type": "user", "message": ["content": [["type": "tool_result"]]]])
                + record(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "tool_use",
                          "structured_output": payload])
        case .codex:
            let answer = try compactJSON(payload)
            return try record(["type": "thread.started", "thread_id": "fixture-thread"])
                + record(["type": "turn.started"])
                + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": answer]])
                + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
        case .opencode, .pi:
            throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    static func operation(_ route: ProviderRoute, prompt: String) -> ProviderOperation {
        ProviderOperation(id: UUID(), baseRevisionID: base, route: route, purpose: .sceneDraft, prompt: prompt)
    }

    static func qualified(_ vendor: ProviderVendor, files: FakeProcessDirectory, executable: ExecutableIdentity)
        async throws -> (route: ProviderRoute, authorization: ProviderAuthorization) {
        let process = ProviderProcess(storage: files.root)
        let service = ProviderQualificationService(process: process, testExecutable: executable, version: version)
        let route = try #require(ProviderRoute(provider: vendor, capability: .scene))
        let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let request = try await service.prepare(route, authorization: base).get()
        _ = try await service.qualify(request, authorization: base,
                                      consent: ProviderConsent(approving: request.operation)).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        return (route, authorization)
    }

    static func consent(for operation: ProviderOperation, authorization: ProviderAuthorization) -> ProviderConsent {
        ProviderConsent(approvingScene: operation, identity: authorization.cliIdentity!) { true }
    }

    static func arguments(from file: URL) throws -> [String] {
        var lines = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    static func canonical(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

private func installSceneScript(files: FakeProcessDirectory, probe: URL, reply: URL,
                                observation: URL? = nil, started: URL? = nil, release: URL? = nil,
                                counter: URL? = nil) throws -> ExecutableIdentity {
    let count = counter.map { "printf 'scene\\n' >> '\($0.path)'" } ?? ""
    let mark = started.map { ": > '\($0.path)'" } ?? ""
    let observe = observation.map { directory in
        """
        printf '%s\\n' "$@" > '\(directory.appending(path: "args.txt").path)'
        printf '%s' "$prompt" > '\(directory.appending(path: "stdin.txt").path)'
        if [ -f schema.json ]; then /bin/cp schema.json '\(directory.appending(path: "schema.json").path)'; fi
        """
    } ?? ""
    let wait = release.map {
        "i=0; while [ ! -f '\($0.path)' ] && [ \"$i\" -lt 1000 ]; do /bin/sleep 0.01; i=$((i+1)); done"
    } ?? ""
    let body = """
    prompt=$(/bin/cat)
    case "$prompt" in
      You\\ write\\ ONE\\ SceneV1*)
        \(count)
        \(mark)
        \(observe)
        \(wait)
        /bin/cat '\(reply.path)'
        ;;
      *)
        /bin/cat '\(probe.path)'
        ;;
    esac
    """
    return try files.script(body)
}

@Suite("Scene authoring draft (T023)")
struct SceneAuthoringTests {
    @Test("scene capability keeps the 240 s deadline while text stays 120 s")
    func sceneCapabilityUses240SecondDeadline() throws {
        #expect(ProviderCapability.scene.timeout == .seconds(240))
        #expect(ProviderCapability.text.timeout == .seconds(120))
        #expect(ProviderRoute(provider: .claude, capability: .scene) != nil)
        #expect(ProviderRoute(provider: .codex, capability: .scene) != nil)
    }

    @Test(arguments: [ProviderVendor.claude, ProviderVendor.codex])
    func sceneDraftSendsStdinOnlyWithCoreSchemaAndDecodesStoredReply(vendor: ProviderVendor) async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        try Data(try SceneAuthoringFixture.envelope(vendor, payload: SceneAuthoringFixture.probeObject()).utf8).write(to: probe)
        try Data(try SceneAuthoringFixture.envelope(vendor, payload: try SceneAuthoringFixture.storedSceneObject()).utf8)
            .write(to: reply)
        let observation = files.root.appending(path: "observation", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: observation, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let executable = try installSceneScript(files: files, probe: probe, reply: reply, observation: observation)
        let process = ProviderProcess(storage: files.root)
        let qualified = try await SceneAuthoringFixture.qualified(vendor, files: files, executable: executable)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneAuthoringFixture.version)
        let prompt = SceneAuthoringFixture.scenePrompt()
        let operation = SceneAuthoringFixture.operation(qualified.route, prompt: prompt)
        let result = await authoring.sceneDraft(operation, consent: SceneAuthoringFixture.consent(for: operation, authorization: qualified.authorization),
                                                authorization: qualified.authorization)
        let scene = try result.get()
        #expect(scene == (try SceneV1.decode(SceneAuthoringFixture.storedSceneData())))

        let args = try SceneAuthoringFixture.arguments(from: observation.appending(path: "args.txt"))
        let stdin = try Data(contentsOf: observation.appending(path: "stdin.txt"))
        #expect(stdin == Data(prompt.utf8))
        #expect(stdin.count <= 65_536)
        #expect(!args.contains { $0.contains("Review the Cam Flask.") || $0.contains("You write ONE SceneV1") })
        #expect(!args.joined(separator: " ").contains("Review the Cam Flask."))

        let schemaBytes: Data
        switch vendor {
        case .claude:
            let index = try #require(args.firstIndex(of: "--json-schema"))
            #expect(index + 1 < args.count)
            schemaBytes = Data(args[index + 1].utf8)
            let tools = try #require(args.firstIndex(of: "--tools"))
            #expect(args[tools + 1] == "")
            #expect(args.contains("--strict-mcp-config"))
            let permission = try #require(args.firstIndex(of: "--permission-mode"))
            #expect(args[permission + 1] == "dontAsk")
            #expect(args.contains("--safe-mode") && args.contains("--restricted"))
            #expect(!args.contains("--dangerously-skip-permissions") && !args.contains("--allowedTools"))
        case .codex:
            schemaBytes = try Data(contentsOf: observation.appending(path: "schema.json"))
            let output = try #require(args.firstIndex(of: "--output-schema"))
            #expect(args[output + 1] == "schema.json")
            #expect(args.contains("web_search=\"disabled\""))
            let sandbox = try #require(args.firstIndex(of: "--sandbox"))
            #expect(args[sandbox + 1] == "read-only")
            #expect(args.contains("--disable"))
            #expect(args.contains("shell_tool") && args.contains("view_image"))
            #expect(args.contains("image_generation"))
        case .opencode, .pi:
            Issue.record("T023 covers the Claude and Codex scene routes")
            return
        }
        let schema = try #require(JSONSerialization.jsonObject(with: schemaBytes) as? [String: Any])
        #expect(try SceneAuthoringFixture.canonical(schema) == SceneAuthoringFixture.canonical(SceneSchema.jsonSchema))
    }

    @Test("a scene prompt over 64 KiB is refused before the child spawns")
    func oversizedPromptNeverSpawns() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let started = files.root.appending(path: "scene-started")
        try Data(try SceneAuthoringFixture.envelope(.codex, payload: SceneAuthoringFixture.probeObject()).utf8).write(to: probe)
        try Data(try SceneAuthoringFixture.envelope(.codex, payload: try SceneAuthoringFixture.storedSceneObject()).utf8)
            .write(to: reply)
        let executable = try installSceneScript(files: files, probe: probe, reply: reply, started: started)
        let process = ProviderProcess(storage: files.root)
        let qualified = try await SceneAuthoringFixture.qualified(.codex, files: files, executable: executable)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneAuthoringFixture.version)
        let prompt = SceneAuthoringFixture.scenePrompt(extra: String(repeating: "x", count: 70_000))
        #expect(prompt.utf8.count > 65_536)
        let operation = SceneAuthoringFixture.operation(qualified.route, prompt: prompt)
        let result = await authoring.sceneDraft(operation, consent: SceneAuthoringFixture.consent(for: operation, authorization: qualified.authorization),
                                                authorization: qualified.authorization)
        if case .failure(.invalidOutput) = result {} else {
            Issue.record("oversized scene prompt was not refused as invalidOutput: \(String(describing: result.failure))")
        }
        #expect(!FileManager.default.fileExists(atPath: started.path))
    }

    @Test("one live cloud attempt runs at a time app-wide")
    func oneLiveSceneAttemptAtATime() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let started = files.root.appending(path: "scene-started")
        let release = files.root.appending(path: "scene-release")
        let counter = files.root.appending(path: "scene-count")
        try Data(try SceneAuthoringFixture.envelope(.codex, payload: SceneAuthoringFixture.probeObject()).utf8).write(to: probe)
        try Data(try SceneAuthoringFixture.envelope(.codex, payload: try SceneAuthoringFixture.storedSceneObject()).utf8)
            .write(to: reply)
        let executable = try installSceneScript(files: files, probe: probe, reply: reply,
                                                started: started, release: release, counter: counter)
        let process = ProviderProcess(storage: files.root)
        let qualified = try await SceneAuthoringFixture.qualified(.codex, files: files, executable: executable)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneAuthoringFixture.version)
        let first = SceneAuthoringFixture.operation(qualified.route, prompt: SceneAuthoringFixture.scenePrompt())
        let firstTask = Task {
            await authoring.sceneDraft(first, consent: SceneAuthoringFixture.consent(for: first, authorization: qualified.authorization),
                                       authorization: qualified.authorization)
        }
        let clock = ContinuousClock()
        let limit = clock.now.advanced(by: .seconds(5))
        while clock.now < limit && !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard FileManager.default.fileExists(atPath: started.path) else {
            try? Data().write(to: release)
            _ = await firstTask.value
            Issue.record("the first fake child did not start")
            return
        }
        let second = SceneAuthoringFixture.operation(qualified.route, prompt: SceneAuthoringFixture.scenePrompt() + "\nsecond")
        let refused = await authoring.sceneDraft(second, consent: SceneAuthoringFixture.consent(for: second, authorization: qualified.authorization),
                                                 authorization: qualified.authorization)
        #expect(refused.failure == .busy)
        try Data().write(to: release)
        let firstResult = await firstTask.value
        #expect(try firstResult.get() == (try SceneV1.decode(SceneAuthoringFixture.storedSceneData())))
        let launches = try String(contentsOf: counter, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(launches.count == 1)
    }
    @Test("scene process failures keep their distinct reason and are not reported as the 2 MiB limit")
    func processFailureReasonIsNotRelabeled() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        try Data(try SceneAuthoringFixture.envelope(.codex, payload: SceneAuthoringFixture.probeObject()).utf8).write(to: probe)
        try Data([0xFF, 0xFE, 0x00]).write(to: reply)
        let executable = try installSceneScript(files: files, probe: probe, reply: reply)
        let process = ProviderProcess(storage: files.root)
        let qualified = try await SceneAuthoringFixture.qualified(.codex, files: files, executable: executable)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneAuthoringFixture.version)
        let operation = SceneAuthoringFixture.operation(qualified.route, prompt: SceneAuthoringFixture.scenePrompt())
        let result = await authoring.sceneDraft(operation, consent: SceneAuthoringFixture.consent(for: operation, authorization: qualified.authorization),
                                                authorization: qualified.authorization)
        #expect(result.failure == .invalidOutput(at: "stdout", rule: "expected UTF-8"))
        #expect(!String(describing: result.failure).contains("2 MiB"))
    }

}
