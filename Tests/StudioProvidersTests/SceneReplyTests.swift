import Foundation
import StudioCore
import Testing
@testable import StudioProviders

// T039 (002-scene-dsl). Strict scene reply handling with distinct terminal reasons arrives with
// T043, after T030 adds `SceneAuthoring.sceneDraft` and `ProviderCapability.scene`. Until then these
// red tests are compiled out with `SCENE_REPLY` and carry the disabled trait with the same reason;
// T043 enables them by removing the flag and the disabled traits. The Codex final-text path is the
// real bare-JSON gate (Claude returns an already-structured object), so the malformed text shapes
// are exercised there.

#if SCENE_REPLY
private enum SceneReplyFixture {
    static let base = UUID(uuidString: "84c1cc9d-49bd-4b04-9ff4-7d1775846c09")!
    static let version = "0.179.0"
    static let scenes = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)

    static func sceneJSON() throws -> String {
        let data = try Data(contentsOf: scenes.appending(path: "reference/review.json"))
        return String(decoding: data, as: UTF8.self)
    }

    static func record(_ fields: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func codexEnvelope(finalText: String) throws -> String {
        try record(["type": "thread.started", "thread_id": "fixture-thread"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": finalText]])
            + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    }

    static func scenePrompt(_ name: String) -> String {
        SceneSchema.specText + "\n\nStyle: review\nShot brief: Review the Cam Flask.\nApproved facts: It holds 500 mL.\nApproved characters: mika (poses: idle; expressions: happy)\nLabels: price, pros, cons, rating\nReply-shape case: \(name)"
    }

    static func operation(_ route: ProviderRoute, prompt: String) -> ProviderOperation {
        ProviderOperation(id: UUID(), baseRevisionID: base, route: route, purpose: .sceneDraft, prompt: prompt)
    }

    static func qualified(_ files: FakeProcessDirectory, executable: ExecutableIdentity)
        async throws -> (route: ProviderRoute, authorization: ProviderAuthorization) {
        let process = ProviderProcess(storage: files.root)
        let service = ProviderQualificationService(process: process, testExecutable: executable, version: version)
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let request = try await service.prepare(route, authorization: base).get()
        _ = try await service.qualify(request, authorization: base,
                                      consent: ProviderConsent(approving: request.operation)).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        return (route, authorization)
    }
}

@Suite("Scene reply shapes (T039)")
struct SceneReplyTests {
    @Test("code fence, prose, truncated, over 2 MiB, multiple objects and wrong top-level type get distinct refusal reasons",
          .disabled("T043 pending: strict scene reply reasons and distinct terminal diagnostics are not implemented yet"))
    func malformedReplyShapesGetDistinctReasons() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        try Data(try SceneReplyFixture.codexEnvelope(finalText: "{\"ok\":true}").utf8).write(to: probe)
        let executable = try files.script("""
            prompt=$(/bin/cat)
            case "$prompt" in
              You\\ write\\ ONE\\ SceneV1*) /bin/cat '\(reply.path)' ;;
              *) /bin/cat '\(probe.path)' ;;
            esac
            """)
        let process = ProviderProcess(storage: files.root)
        let qualified = try await SceneReplyFixture.qualified(files, executable: executable)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneReplyFixture.version)
        let scene = try SceneReplyFixture.sceneJSON()

        func draft(_ name: String, _ response: Data) async -> Result<SceneV1, ProviderFailure> {
            try? response.write(to: reply)
            let operation = SceneReplyFixture.operation(qualified.route, prompt: SceneReplyFixture.scenePrompt(name))
            return await authoring.sceneDraft(operation, consent: ProviderConsent(approving: operation),
                                              authorization: qualified.authorization)
        }

        // Control: the same fixture returns a valid stored scene when the reply is one bare object.
        let control = await draft("valid", Data(try SceneReplyFixture.codexEnvelope(finalText: scene).utf8))
        #expect(try control.get() == (try SceneV1.decode(Data(scene.utf8))))

        let hugeLine = String(repeating: "a", count: 110_000) + "\n"
        let overLimit = Data(String(repeating: hugeLine, count: 20).utf8)
        #expect(overLimit.count > 2_097_152)
        let cases: [(String, Data)] = [
            ("code fence", Data(try SceneReplyFixture.codexEnvelope(finalText: "```json\n\(scene)\n```").utf8)),
            ("prose around object", Data(try SceneReplyFixture.codexEnvelope(
                finalText: "Here is the scene:\n\(scene)\nLet me know if you want changes.").utf8)),
            ("truncated", Data(try SceneReplyFixture.codexEnvelope(finalText: String(scene.dropLast(6))).utf8)),
            ("over 2 MiB", overLimit),
            ("multiple objects", Data(try SceneReplyFixture.codexEnvelope(finalText: scene + "\n" + scene).utf8)),
            ("wrong top-level type", Data(try SceneReplyFixture.codexEnvelope(finalText: "[\(scene)]").utf8)),
        ]

        var diagnostics: [String: ProviderOutputDiagnostic] = [:]
        for (name, response) in cases {
            switch await draft(name, response) {
            case .success:
                Issue.record("\(name) was accepted instead of refused")
            case .failure(.invalidOutput(reason: let reason)):
                if let reason {
                    diagnostics[name] = reason
                } else {
                    Issue.record("\(name) was refused without a diagnostic reason")
                }
            case .failure(let failure):
                Issue.record("\(name) was refused with \(failure) instead of invalidOutput(reason:)")
            }
        }
        #expect(diagnostics.count == cases.count)
        #expect(diagnostics.values.allSatisfy { !$0.path.isEmpty && !$0.rule.isEmpty })
        #expect(Set(diagnostics.values).count == cases.count)
        #expect(Set(diagnostics.values.map(\.rule)).count == cases.count)
    }
}
#endif
