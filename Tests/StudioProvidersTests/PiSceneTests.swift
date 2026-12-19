import Foundation
import StudioCore
import Testing
@testable import StudioProviders

@Suite struct PiSceneTests {
    @Test func fakeChildChecksInvocationAndQualificationRecordBeforeDraft() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let reply = files.root.appending(path: "reply.jsonl")
        let requests = files.root.appending(path: "requests.log")
        try Self.stream().write(to: reply)
        let child = try files.script("""
            [ "$#" -eq 21 ] || exit 10
            [ "$*" = '--print --mode json --no-session --provider opencode-go --model opencode-go/deepseek-v4.1-flash --offline --no-approve --no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-prompt-templates --no-themes --agent-dir state --system-prompt Return exactly one JSON object and no other text.' ] || exit 11
            [ "$HOME" -ef . ] && [ "$TMPDIR" -ef . ] && [ "$PATH" = /usr/bin:/bin ] || exit 12
            [ -z "${OPENCODE_API_KEY+x}${OPENAI_API_KEY+x}${NODE_OPTIONS+x}${PI_CODING_AGENT_DIR+x}${SSH_AUTH_SOCK+x}" ] || exit 13
            [ "$(/bin/ls -A)" = state ] && [ "$(/bin/ls -A state)" = settings.json ] || exit 14
            [ "$(/bin/cat state/settings.json)" = '{"retry":{"enabled":false,"provider":{"maxRetries":0}},"compaction":{"enabled":false}}' ] || exit 15
            /bin/cat >> '\(requests.path)'
            printf '\\n' >> '\(requests.path)'
            /bin/cat '\(reply.path)'
            """)
        let route = try #require(ProviderRoute(provider: .pi, capability: .scene))
        #expect(ProviderRoute(provider: .pi, capability: .text) == nil)
        #expect(ProviderRoute(provider: .pi, capability: .still) == nil)
        let process = ProviderProcess(storage: files.root)
        let qualification = ProviderQualificationService(process: process, testExecutable: child, version: "1.10.0")
        let request = try await qualification.prepare(route).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        let operation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .sceneDraft,
                                          prompt: "Private scene request in tiếng Việt")
        let authoring = SceneAuthoring(process: process, testExecutable: child, version: "1.10.0")
        let denied = await authoring.sceneDraft(operation, consent: Self.consent(operation, request),
                                                authorization: authorization)
        #expect(denied == .failure(.notCleared))
        #expect(!FileManager.default.fileExists(atPath: requests.path))

        let result = await qualification.qualify(request, authorization: authorization,
                                                  consent: ProviderConsent(approving: request.operation))
        #expect(try result.get().route == route)
        let recordURL = files.root.appending(path: "ProviderQualification/pi-scene-1.10.0.json")
        let record = try JSONDecoder().decode(RuntimeQualificationStore.Record.self, from: Data(contentsOf: recordURL))
        #expect(record.model == "opencode-go/deepseek-v4.1-flash")
        #expect(record.binarySHA256 == request.identity.sha256)
        #expect(record.schemaSHA256 == ProviderQualificationService.piSceneDigest)
        let draft = try await authoring.sceneDraft(operation, consent: Self.consent(operation, request),
                                                    authorization: authorization).get()
        #expect(draft == ProviderQualificationService.probeScene)
        #expect(try String(contentsOf: requests, encoding: .utf8) == request.operation.prompt + "\n" + operation.prompt + "\n")
    }

    @Test func wrongModelCannotQualifyAndWrongVendorCannotProduceDraft() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let reply = files.root.appending(path: "reply.jsonl")
        let child = try files.script("/bin/cat >/dev/null\n/bin/cat '\(reply.path)'")
        let route = try #require(ProviderRoute(provider: .pi, capability: .scene))
        let process = ProviderProcess(storage: files.root)
        let service = ProviderQualificationService(process: process, testExecutable: child, version: "1.10.0")
        let request = try await service.prepare(route).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        try Self.stream(model: "deepseek-v4-flash").write(to: reply)
        do {
            _ = try await service.qualify(request, authorization: authorization, consent: ProviderConsent(approving: request.operation)).get()
            Issue.record("A different model qualified the Pi route")
        } catch { #expect(error == .refused) }
        #expect(!FileManager.default.fileExists(atPath: files.root.appending(path: "ProviderQualification").path))
        try Self.stream().write(to: reply)
        _ = try await service.qualify(request, authorization: authorization, consent: ProviderConsent(approving: request.operation)).get()
        try Self.stream(provider: "opencode").write(to: reply)
        let authoring = SceneAuthoring(process: process, testExecutable: child, version: "1.10.0")
        let operation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .sceneDraft, prompt: "Draft")
        #expect(await authoring.sceneDraft(operation, consent: Self.consent(operation, request),
                                           authorization: authorization) == .failure(.refused))
    }

    @Test func refusesToolEventsAndUnsettledOrFailedReplies() throws {
        let valid = try Self.stream()
        let tool = Data(#"{"type":"message_update","assistantMessageEvent":{"type":"toolcall_start","toolName":"bash"}}"#.utf8)
        #expect(Self.parse(tool + Data([10]) + valid) == .failure(.refused))
        #expect(Self.parse(try Self.stream(settled: false)) == .failure(.unknownCompletion))
        #expect(Self.parse(try Self.stream(stop: "error")) == .failure(.unknownCompletion))
        #expect(Self.parse(valid, exit: 1) == .failure(.unknownCompletion))
        let fenced = Self.parse(try Self.stream(text: "```json\n" + ProviderQualificationService.probeSceneJSON + "\n```"))
        if case .success = fenced { Issue.record("Pi accepted fenced JSON") }
    }

    private static func consent(_ operation: ProviderOperation, _ request: ProviderQualificationRequest) -> ProviderConsent {
        ProviderConsent(approvingScene: operation, identity: request.identity) { true }
    }

    private static func parse(_ stdout: Data, exit: Int32 = 0) -> Result<SceneV1, ProviderFailure> {
        SceneAuthoring.parseScene(.init(exitStatus: exit, stdout: stdout, stderrSummary: nil), provider: .pi)
    }

    private static func stream(text: String = ProviderQualificationService.probeSceneJSON, provider: String = "opencode-go",
                               model: String = "deepseek-v4.1-flash", stop: String = "stop", settled: Bool = true) throws -> Data {
        let message: [String: Any] = ["role": "assistant", "provider": provider, "model": model, "stopReason": stop,
                                      "content": [["type": "text", "text": text]]]
        var records: [[String: Any]] = [
            ["type": "session"], ["type": "agent_start"], ["type": "turn_start"],
            ["type": "message_end", "message": message],
            ["type": "turn_end", "message": message, "toolResults": []],
            ["type": "agent_end", "messages": [message], "willRetry": false]
        ]
        if settled { records.append(["type": "agent_settled", "aborted": false]) }
        var stdout = Data()
        for record in records {
            stdout.append(try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]))
            stdout.append(10)
        }
        return stdout
    }
}
