import Foundation
import StudioCore
import Testing
@testable import StudioProviders

@Suite struct PiSceneTests {
    @Test func nativeBoundaryAllowsOnlyFixtureAuthAndScratchAccess() throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let package = files.root.appending(path: "package")
        let bundle = package.appending(path: "dist/bundle")
        let scratch = files.root.appending(path: "scratch")
        for directory in [bundle, scratch] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let auth = files.root.appending(path: "auth.json")
        let context = files.root.appending(path: "AGENTS.md")
        try Data("fixture auth\n".utf8).write(to: auth)
        try Data("external context\n".utf8).write(to: context)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: auth.path)
        let entry = bundle.appending(path: "cli.js")
        try Data("""
            IFS= read -r auth < state/auth.json && [ "$auth" = 'fixture auth' ] || exit 11
            if IFS= read -r leaked 2>/dev/null < '\(context.path)'; then exit 12; fi
            if : 2>/dev/null > state/auth.json; then exit 13; fi
            printf 'ok'
            """.utf8).write(to: entry)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: entry.path)
        let executable = try #require(ExecutableIdentity.inspect(entry))
        let shell = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/bash")))
        let profile = PiProfile(executable: executable, node: shell,
                                package: try #require(ExecutableIdentity.canonical(package)),
                                auth: try #require(ExecutableIdentity.canonical(auth)))
        try #require(PiProfile.prepareState(scratch, auth: profile.auth) == nil)
        let native = NativeCLIProfile.pi(profile)
        #expect(native.launch(executable: executable.url, arguments: ["--model", "other"], scratch: scratch) == nil)
        let launch = try #require(native.launch(executable: executable.url, arguments: PiProfile.arguments, scratch: scratch))
        #expect(launch.env.map { $0.split(separator: "=")[0] }.sorted() == ["HOME", "LANG", "NODE_DISABLE_COMPILE_CACHE", "PATH", "TMPDIR"])
        #expect(launch.args.contains { $0.contains("(deny process-fork)") && $0.contains("(deny process-exec)") })
        let child = Process()
        child.executableURL = URL(filePath: launch.path)
        child.arguments = launch.args
        child.currentDirectoryURL = try #require(ExecutableIdentity.canonical(scratch))
        child.environment = Dictionary(uniqueKeysWithValues: launch.env.map {
            let parts = $0.split(separator: "=", maxSplits: 1)
            return (String(parts[0]), String(parts[1]))
        })
        let stdout = Pipe()
        let stderr = Pipe()
        child.standardOutput = stdout
        child.standardError = stderr
        try child.run()
        child.waitUntilExit()
        let diagnostic = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(child.terminationStatus == 0, Comment(rawValue: diagnostic))
        #expect(stdout.fileHandleForReading.readDataToEndOfFile() == Data("ok".utf8))
        #expect(try Data(contentsOf: auth) == Data("fixture auth\n".utf8))
    }

    @Test func fakeChildChecksInvocationAndQualificationRecordBeforeDraft() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let reply = files.root.appending(path: "reply.jsonl")
        let requests = files.root.appending(path: "requests.log")
        try Self.stream().write(to: reply)
        let child = try files.script("""
            [ "$#" -eq 23 ] || exit 10
            [ "$*" = '--print --mode json --no-session --provider opencode-go --model opencode-go/deepseek-v4.1-flash --thinking low --offline --no-approve --no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-prompt-templates --no-themes --agent-dir state --system-prompt Return exactly one JSON object and no other text.' ] || exit 11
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
        #expect(Self.parse(try Self.stream(stop: "error")) == .failure(.providerUnavailable))
        #expect(Self.parse(try Self.stream(stop: "error", errorMessage: "Connection error.")) == .failure(.providerUnavailable))
        #expect(Self.parse(try Self.stream(stop: "error", errorMessage: "Connection error."), exit: 1) == .failure(.providerUnavailable))
        #expect(Self.parse(try Self.stream(stop: "error", errorMessage: "429 Too Many Requests"), exit: 1) == .failure(.quotaBlocked))
        #expect(Self.parse(try Self.stream(stop: "error", errorMessage: "401 Unauthorized: invalid API key"), exit: 1) == .failure(.signInNeeded))
        #expect(Self.parse(valid, exit: 1) == .failure(.unknownCompletion))
        let fenced = Self.parse(try Self.stream(text: "```json\n" + ProviderQualificationService.probeSceneJSON + "\n```"))
        if case .success = fenced { Issue.record("Pi accepted fenced JSON") }
    }

    @Test func streamedDeltasOverCapsAreCompactedBeforePiReply() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let reply = files.root.appending(path: "reply.jsonl")
        let raw = try Self.streamed()
        #expect(raw.count > 2_097_152)
        #expect(raw.split(separator: 10).count > 4096)
        try raw.write(to: reply)
        let child = try files.script("/bin/cat >/dev/null\n/bin/cat '\(reply.path)'")
        let route = try #require(ProviderRoute(provider: .pi, capability: .scene))
        let process = ProviderProcess(storage: files.root)
        let qualification = ProviderQualificationService(process: process, testExecutable: child, version: "1.10.0")
        let request = try await qualification.prepare(route).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: request.identity)
        _ = try await qualification.qualify(request, authorization: authorization,
                                            consent: ProviderConsent(approving: request.operation)).get()
        let authoring = SceneAuthoring(process: process, testExecutable: child, version: "1.10.0")
        let operation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .sceneDraft,
                                          prompt: "Draft")
        let draft = try await authoring.sceneDraft(operation, consent: Self.consent(operation, request),
                                                   authorization: authorization).get()
        #expect(draft == ProviderQualificationService.probeScene)
    }

    @Test func streamedPiEventStreamRefusesToolUpdatesAndKeepsRetainedCaps() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let route = try #require(ProviderRoute(provider: .pi, capability: .scene))
        let request = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .sceneDraft,
                                        prompt: "Draft")
        let runner = ProviderProcess(storage: files.root)
        func run(_ executable: ExecutableIdentity) async -> Result<ProviderTranscript, ProviderFailure> {
            let consent = ProviderConsent(approvingScene: request,
                                          identity: ProviderCLIIdentity(executable: executable, version: "1.10.0")) { true }
            return await runner.run(request, consent: consent,
                                    command: ProcessCommand(executable: executable, arguments: [], piEventStream: true))
        }

        let tool = try files.script("""
            printf '%s\\n' '{"type":"message_update","assistantMessageEvent":{"type":"toolcall_start","toolName":"bash"}}'
            """)
        let toolResult = await run(tool)
        #expect(toolResult.failure == .refused, Comment(rawValue: "\(String(describing: toolResult))"))

        let many = try files.script("""
            i=0
            while [ "$i" -lt 4097 ]; do
                printf '%s\\n' '{"type":"session"}'
                i=$((i+1))
            done
            """)
        let manyResult = await run(many)
        #expect(manyResult.failure == .invalidOutput(at: "stdout", rule: "too many JSONL records"),
                Comment(rawValue: "\(String(describing: manyResult))"))

        let oversized = files.root.appending(path: "oversized.jsonl")
        let line = "{\"type\":\"session\",\"pad\":\"\(String(repeating: "a", count: 250_000))\"}\n"
        try Data(String(repeating: line, count: 9).utf8).write(to: oversized)
        let big = try files.script("/bin/cat >/dev/null\n/bin/cat '\(oversized.path)'")
        let bigResult = await run(big)
        #expect(bigResult.failure == .invalidOutput(at: "stdout", rule: "transcript exceeds 2 MiB"),
                Comment(rawValue: "\(String(describing: bigResult))"))
    }

    private static func consent(_ operation: ProviderOperation, _ request: ProviderQualificationRequest) -> ProviderConsent {
        ProviderConsent(approvingScene: operation, identity: request.identity) { true }
    }

    private static func parse(_ stdout: Data, exit: Int32 = 0) -> Result<SceneV1, ProviderFailure> {
        SceneAuthoring.parseScene(.init(exitStatus: exit, stdout: stdout, stderrSummary: nil), provider: .pi)
    }

    private static func streamed(text: String = ProviderQualificationService.probeSceneJSON,
                                 updates: Int = 5000) throws -> Data {
        let usage: [String: Any] = ["input": 10, "output": 1, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 11,
                                    "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]
        let message: [String: Any] = [
            "role": "assistant", "api": "openai-completions", "provider": "opencode-go", "model": "deepseek-v4.1-flash",
            "stopReason": "stop", "usage": usage, "timestamp": 1733234401000,
            "content": [["type": "thinking", "thinking": "short reasoning", "thinkingSignature": "sig"],
                        ["type": "text", "text": text]]
        ]
        let user: [String: Any] = ["role": "user", "content": "Return exactly this JSON object.",
                                   "timestamp": 1733234400000]
        var records: [[String: Any]] = [
            ["type": "session", "version": 3, "id": "fixture", "timestamp": "2024-12-03T14:00:00.000Z", "cwd": "/tmp"],
            ["type": "agent_start"], ["type": "turn_start"],
            ["type": "message_start", "message": user], ["type": "message_end", "message": user],
            ["type": "message_start", "message": ["role": "assistant", "api": "openai-completions",
                                                   "provider": "opencode-go", "model": "deepseek-v4.1-flash",
                                                   "content": [], "stopReason": "pending", "usage": usage,
                                                   "timestamp": 1733234401000]],
            ["type": "message_update", "usage": usage,
             "assistantMessageEvent": ["type": "thinking_start", "contentIndex": 0]]
        ]
        let delta = String(repeating: "reasoning ", count: 24)
        for _ in 0..<updates {
            records.append(["type": "message_update", "usage": usage,
                            "assistantMessageEvent": ["type": "thinking_delta", "contentIndex": 0, "delta": delta]])
        }
        records.append(["type": "message_update", "usage": usage,
                        "assistantMessageEvent": ["type": "thinking_end", "contentIndex": 0, "content": "short reasoning"]])
        records.append(["type": "message_update", "usage": usage,
                        "assistantMessageEvent": ["type": "text_start", "contentIndex": 1]])
        records.append(["type": "message_update", "usage": usage,
                        "assistantMessageEvent": ["type": "text_delta", "contentIndex": 1, "delta": text]])
        records.append(["type": "message_update", "usage": usage,
                        "assistantMessageEvent": ["type": "text_end", "contentIndex": 1, "content": text]])
        records += [
            ["type": "message_end", "message": message],
            ["type": "turn_end", "message": message, "toolResults": []],
            ["type": "agent_end", "messages": [message], "willRetry": false],
            ["type": "agent_settled", "aborted": false]
        ]
        return try records.reduce(into: Data()) { data, record in
            data.append(try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]))
            data.append(10)
        }
    }

    private static func stream(text: String = ProviderQualificationService.probeSceneJSON, provider: String = "opencode-go",
                               model: String = "deepseek-v4.1-flash", stop: String = "stop", errorMessage: String? = nil,
                               settled: Bool = true) throws -> Data {
        var message: [String: Any] = ["role": "assistant", "provider": provider, "model": model, "stopReason": stop,
                                      "content": [["type": "text", "text": text]]]
        if let errorMessage { message["errorMessage"] = errorMessage }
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
