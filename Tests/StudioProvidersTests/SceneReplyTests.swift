import Foundation
import StudioCore
import Testing
@testable import StudioProviders

// T039/T043 (002-scene-dsl): strict scene reply handling refuses each malformed, truncated or
// over-limit reply with a distinct terminal reason. The Codex final-text path is the real bare-JSON
// gate (Claude returns an already-structured object), so the malformed text shapes run there.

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

    static func compactSceneJSON() throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: scenes.appending(path: "reference/review.json")))
        return String(decoding: try JSONSerialization.data(withJSONObject: object,
                                                           options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    static func claudeEnvelope(structuredOutput: String) throws -> String {
        let assistant = "{\"message\":{\"content\":[{\"input\":\(structuredOutput),\"name\":\"StructuredOutput\",\"type\":\"tool_use\"}]},\"type\":\"assistant\"}\n"
        let result = "{\"is_error\":false,\"stop_reason\":\"tool_use\",\"structured_output\":\(structuredOutput),\"subtype\":\"success\",\"type\":\"result\"}\n"
        return try record(["type": "system", "subtype": "ui_invalidate"])
            + record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                      "apiKeySource": "none", "permissionMode": "dontAsk"])
            + record(["type": "system", "subtype": "status", "status": "requesting"])
            + record(["type": "stream_event", "event": ["type": "content_block_start",
                                                        "content_block": ["type": "tool_use", "name": "StructuredOutput"]]])
            + assistant
            + record(["type": "user", "message": ["content": [["type": "tool_result"]]]])
            + result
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

    static func consent(for operation: ProviderOperation, authorization: ProviderAuthorization) -> ProviderConsent {
        ProviderConsent(approvingScene: operation, identity: authorization.cliIdentity!) { true }
    }
}

@Suite("Scene reply shapes (T039)")
struct SceneReplyTests {
    @Test("code fence, prose, truncated, over 2 MiB, multiple objects and wrong top-level type get distinct refusal reasons")
    func malformedReplyShapesGetDistinctReasons() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        try Data(try SceneReplyFixture.codexEnvelope(finalText: ProviderQualificationService.probeSceneJSON).utf8).write(to: probe)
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
            return await authoring.sceneDraft(operation, consent: SceneReplyFixture.consent(for: operation, authorization: qualified.authorization),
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
        #expect(Set(diagnostics.values.map(\.description)).count == cases.count)
        #expect(Set(diagnostics.values.map(\.rule)).count == cases.count)
    }
    @Test("a bad Claude particle preset retains the exact reason, path and repair choices")
    func badClaudePresetIsRepairable() throws {
        let raw = """
        {"version":1,"style":"pixel","palette":[],"background":{"top":"#000000","bottom":"#000000"},"lowres":[108,192],"effects":[],"nodes":[{"id":"dust","kind":"particles","preset":"glitter","seed":1,"count":5,"x":0,"y":0,"w":1,"h":1,"size":0.01,"color":"#ABCDEF"}]}
        """
        let stdout = Data(try SceneReplyFixture.claudeEnvelope(structuredOutput: raw).utf8)
        let transcript = ProviderTranscript(exitStatus: 0, stdout: stdout, stderrSummary: nil)
        let parsed = SceneAuthoring.parseSceneOutcome(transcript, provider: .claude)
        #expect(parsed.result.failure == .invalidOutput(at: "$.nodes[0].preset", rule: "unknownKind"))
        #expect(parsed.answerLevel && parsed.reply == Data(raw.utf8))
        let report = SceneValidator.validate(Data(raw.utf8))
        let prompt = try #require(ScenePromptBuilder.repairPrompt(context: .init(style: .pixel, inputs: .init(shotBrief: "Pixel test")),
                                                                  previousScene: raw, report: report))
        let rows = try repairRows(prompt)
        #expect(rows.count == 1)
        #expect(rows.first?["paths"] as? [String] == ["$.nodes[0].preset"])
        #expect(rows.first?["reason"] as? String == "unknownKind")
        #expect(rows.first?["allowed"] as? String == "omit preset or use scatter")
    }

    @Test("repair groups identical rules while retaining each exact path and field-specific bounds")
    func repairGroupsExactRefusals() throws {
        let nodes = (0..<20).map { SceneNode(id: "box-\($0)", kind: .rect, x: 4, y: 0, w: 1, h: 1, fill: "#ABCDEF") }
        let particles = SceneNode(id: "dust", kind: .particles,
                                  anim: [.init(prop: "size", keys: [.init(t: 0, value: .number(0.01)),
                                                                 .init(t: 1, value: .number(0.09))])],
                                  x: 0, y: 0, w: 1, h: 1, size: 0.09, color: "#ABCDEF", seed: 1, count: 3)
        let scene = SceneV1(style: .motion, nodes: nodes + [particles], camera: [.init(t: 0, scale: 4)])
        let report = ValidationReport(issues: SceneValidator.validate(scene).issues + [
            .init(reason: .outOfRange, path: "$.nodes[0].x"), // Already reported without the root prefix.
            .init(reason: .costOverBudget, path: "$")
        ])
        let prompt = try #require(ScenePromptBuilder.repairPrompt(context: .init(style: .motion, inputs: .init(shotBrief: "Motion test")),
                                                                  previousScene: String(decoding: scene.canonicalBytes, as: UTF8.self),
                                                                  report: report))
        let rows = try repairRows(prompt)
        #expect(rows.count == 4)
        for (expectedPaths, reason, allowed) in [
            ((0..<20).map { "$.nodes[\($0)].x" }, "outOfRange", "-2.0..3.0"),
            (["$.nodes[20].anim[0].keys[1][1]", "$.nodes[20].size"], "outOfRange", "0 < value <= 0.08"),
            (["$.camera[0].scale"], "badKeyframe", "0.5..3.0"),
            (["$"], "costOverBudget", "400.0 ms per frame")
        ] {
            let row = try #require(rows.first { $0["paths"] as? [String] == expectedPaths })
            #expect(row["reason"] as? String == reason)
            #expect((row["allowed"] as? String)?.contains(allowed) == true)
        }
        #expect(prompt.contains("one cheap effect"))
        #expect(prompt.contains("at most 100 tiny particles"))
    }

    private func repairRows(_ prompt: String) throws -> [[String: Any]] {
        let payload = try #require(prompt.split(separator: "\n").last)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        let followUp = try #require(object["followUp"] as? [String: Any])
        return try #require(followUp["report"] as? [[String: Any]])
    }

    @Test("Claude structured_output is decoded from its original bytes, not a re-encoding")
    func claudeStructuredOutputPreservesOriginalNumberForm() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        try Data(try SceneReplyFixture.claudeEnvelope(structuredOutput: ProviderQualificationService.probeSceneJSON).utf8)
            .write(to: probe)
        let executable = try files.script("""
            prompt=$(/bin/cat)
            case "$prompt" in
              You\\ write\\ ONE\\ SceneV1*) /bin/cat '\(reply.path)' ;;
              *) /bin/cat '\(probe.path)' ;;
            esac
            """)
        let process = ProviderProcess(storage: files.root)
        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let service = ProviderQualificationService(process: process, testExecutable: executable, version: SceneReplyFixture.version)
        let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let request = try await service.prepare(route, authorization: base).get()
        _ = try await service.qualify(request, authorization: base,
                                       consent: ProviderConsent(approving: request.operation)).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        let authoring = SceneAuthoring(process: process, testExecutable: executable, version: SceneReplyFixture.version)
        let scene = try SceneReplyFixture.compactSceneJSON()
        let operation = SceneReplyFixture.operation(route, prompt: SceneReplyFixture.scenePrompt("claude original bytes"))

        func draft(_ raw: String) async throws -> Result<SceneV1, ProviderFailure> {
            try Data(try SceneReplyFixture.claudeEnvelope(structuredOutput: raw).utf8).write(to: reply)
            let consent = ProviderConsent(approvingScene: operation, identity: authorization.cliIdentity!) { true }
            return await authoring.sceneDraft(operation, consent: consent, authorization: authorization)
        }

        let expected = try SceneV1.decode(Data(scene.utf8))
        #expect(try await draft(scene).get() == expected)

        let highPrecision = scene.replacingOccurrences(of: "\"version\":1", with: "\"version\":1.0000000000000001")
        #expect(highPrecision != scene)
        #expect(try await draft(highPrecision).failure == .invalidOutput(at: "$.version", rule: "unsupportedVersion"))

        let duplicate = scene.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"ver\\u0073ion\":1")
        #expect(duplicate != scene)
        #expect(try await draft(duplicate).failure == .invalidOutput(at: "stdout[4]", rule: "duplicate JSON property"))
    }

}
