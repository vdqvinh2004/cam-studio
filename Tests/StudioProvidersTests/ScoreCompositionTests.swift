import Foundation
import StudioCore
import Testing
@testable import StudioProviders

// T018/T021 (004-audio-production): one-call scoreCompose over the existing text runner. No live calls:
// stored score replies + fake children cover schema/stdin bounds, route/consent/cap, no attachments/tools,
// decline/cancel, route/qualification loss, timeout/unknownCompletion and every malformed reply refusal.

private enum ScoreCompositionFixture {
    static let base = UUID(uuidString: "84c1cc9d-49bd-4b04-9ff4-7d1775846c09")!
    static let version = "0.179.0"
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let storedURL = root.appending(path: "Tests/StudioMediaTests/Fixtures/Audio/score/stored-score-reply.json")

    static let codexRoute = ProviderRoute(provider: .codex, capability: .text)!
    static let claudeRoute = ProviderRoute(provider: .claude, capability: .text)!

    static func storedData() throws -> Data { try Data(contentsOf: storedURL) }
    static func storedObject() throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: storedData()) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    static func episode() -> Episode {
        let shotRanges = [FrameRange(start: 0, end: 300), FrameRange(start: 300, end: 600),
                          FrameRange(start: 600, end: 900)]
        let facts = [UUID(), UUID()]
        let en = ["Đèn Lúa", "Warm light.", "Paper shade."]
        let vi = ["Đèn Lúa", "Ánh đèn ấm.", "Chụp đèn giấy."]
        let shots = shotRanges.map { range in
            Shot(id: UUID(), range: range, visual: ShotVisual(template: .productCard, palette: .neutral,
                                                               layers: [.productName]))
        }
        let editions = [CutEdition(language: .en, script: en.enumerated().map { index, text in
            ScriptLine(id: index == 0 ? UUID() : facts[index - 1], text: text)
        }), CutEdition(language: .vi, script: vi.enumerated().map { index, text in
            ScriptLine(id: index == 0 ? facts[0] : facts[index - 1], text: text)
        })]
        return Episode(id: UUID(), brief: ProductBrief(text: "Review this lamp with care.", productName: "Đèn Lúa"),
                       canonRevisionID: UUID(), shots: shots, editions: editions)
    }

    static func request(route: ProviderRoute = codexRoute) -> ScoreCompositionRequest? {
        ScoreCompositionRequest(baseRevisionID: base, episode: episode(), route: route)
    }

    static func record(_ fields: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func compactJSON(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
               as: UTF8.self)
    }

    static func codexEnvelope(finalText: String) throws -> String {
        try record(["type": "thread.started", "thread_id": "fixture-thread"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": finalText]])
            + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    }

    static func claudeEnvelope(payload: Any) throws -> String {
        let payloadJSON = try compactJSON(payload)
        return try record(["type": "system", "subtype": "ui_invalidate"])
            + record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                      "apiKeySource": "none", "permissionMode": "dontAsk"])
            + record(["type": "system", "subtype": "status", "status": "requesting"])
            + record(["type": "stream_event", "event": ["type": "content_block_start",
                                                        "content_block": ["type": "tool_use", "name": "StructuredOutput"]]])
            + "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"StructuredOutput\",\"input\":\(payloadJSON)}]}}\n"
            + record(["type": "user", "message": ["content": [["type": "tool_result"]]]])
            + "{\"type\":\"result\",\"is_error\":false,\"stop_reason\":\"tool_use\",\"structured_output\":\(payloadJSON),\"subtype\":\"success\"}\n"
    }

    static func opencodeEnvelope(text: String) throws -> String {
        try record(["type": "step_start", "sessionID": "fixture-session", "part": ["type": "step-start"]])
            + record(["type": "text", "sessionID": "fixture-session", "part": ["type": "text", "text": text]])
            + record(["type": "step_finish", "sessionID": "fixture-session", "part": ["type": "step-finish", "reason": "stop"]])
    }

    static func envelope(_ vendor: ProviderVendor, payload: Any) throws -> String {
        switch vendor {
        case .claude: return try claudeEnvelope(payload: payload)
        case .codex: return try codexEnvelope(finalText: try compactJSON(payload))
        case .opencode: return try opencodeEnvelope(text: try compactJSON(payload))
        case .pi: throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    static func arguments(from file: URL) throws -> [String] {
        var lines = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    static func canonical(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func readCounter(_ url: URL) -> Int {
        (try? String(contentsOf: url, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true).count ?? 0
    }
}

private struct ScoreScriptOptions {
    let probe: URL
    let reply: URL
    let count: URL
    var observation: URL? = nil
    var started: URL? = nil
    var delay: String? = nil
}

private func installScoreScript(files: FakeProcessDirectory, options: ScoreScriptOptions) throws -> ExecutableIdentity {
    let observe = options.observation.map { directory in
        """
        printf '%s\\n' "$@" > '\(directory.appending(path: "args.txt").path)'
        printf '%s' "$prompt" > '\(directory.appending(path: "stdin.txt").path)'
        if [ -f schema.json ]; then /bin/cp schema.json '\(directory.appending(path: "schema.json").path)'; fi
        if [ -f opencode.json ]; then /bin/cp opencode.json '\(directory.appending(path: "opencode.json").path)'; fi
        """
    } ?? ""
    let mark = options.started.map { ": > '\($0.path)'" } ?? ""
    let delay = options.delay ?? ""
    let body = """
    prompt=$(/bin/cat)
    case "$prompt" in
      You\\ compose\\ ONE\\ ScoreV1*)
        printf 'score\\n' >> '\(options.count.path)'
        \(observe)
        \(mark)
        \(delay)
        /bin/cat '\(options.reply.path)'
        ;;
      *)
        /bin/cat '\(options.probe.path)'
        ;;
    esac
    """
    return try files.script(body)
}

private func qualifiedScoreFixture(files: FakeProcessDirectory, vendor: ProviderVendor,
                                   script: ScoreScriptOptions) async throws
    -> (route: ProviderRoute, authorization: ProviderAuthorization, process: ProviderProcess,
        executable: ExecutableIdentity) {
    let executable = try installScoreScript(files: files, options: script)
    let probeObject: [String: Any] = ["ok": true]
    try Data(try ScoreCompositionFixture.envelope(vendor, payload: probeObject).utf8).write(to: script.probe)
    let process = ProviderProcess(storage: files.root)
    let route = try #require(ProviderRoute(provider: vendor, capability: .text))
    let qualification = ProviderQualificationService(process: process, testExecutable: executable,
                                                     version: ScoreCompositionFixture.version)
    let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    let request = try await qualification.prepare(route, authorization: base).get()
    _ = try await qualification.qualify(request, authorization: base,
                                        consent: ProviderConsent(approving: request.operation)).get()
    let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                              paidFallbackDisabled: true, cliIdentity: request.identity)
    return (route, authorization, process, executable)
}

private extension Result where Failure == ProviderFailure {
    var providerFailure: ProviderFailure? {
        guard case let .failure(failure) = self else { return nil }
        return failure
    }
}

@Suite("Score composition provider operation (T018/T021)")
struct ScoreCompositionTests {
    @Test("stored score reply succeeds for each qualified text route using stdin prompt and Core schema only")
    func storedReplyAndSchemaForEachTextVendor() async throws {
        let vendors = ProviderVendor.allCases.filter { ProviderRoute(provider: $0, capability: .text) != nil }
        #expect(Set(vendors) == [.claude, .codex, .opencode])
        for vendor in vendors {
            let files = try FakeProcessDirectory()
            defer { files.clean() }
            let observation = files.root.appending(path: "observation", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: observation, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                            reply: files.root.appending(path: "reply.jsonl"),
                                            count: files.root.appending(path: "calls"),
                                            observation: observation)
            let stored = try ScoreCompositionFixture.storedObject()
            try Data(try ScoreCompositionFixture.envelope(vendor, payload: stored).utf8).write(to: script.reply)
            let qualified = try await qualifiedScoreFixture(files: files, vendor: vendor, script: script)
            let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                               version: ScoreCompositionFixture.version)
            let request = try #require(ScoreCompositionFixture.request(route: qualified.route))
            let operation = ScoreComposition.operation(for: request)
            #expect(operation.purpose == .scoreCompose)
            #expect(operation.route == qualified.route)
            #expect(operation.baseRevisionID == ScoreCompositionFixture.base)
            #expect(operation.attachmentDigests.isEmpty)
            #expect(operation.prompt == ScoreComposition.prompt(for: request))
            let result = await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                                        authorization: qualified.authorization)
            #expect(try result.get() == ScoreCompositionFixture.decodeStoredScore())
            #expect(ScoreCompositionFixture.readCounter(script.count) == 1)

            let stdin = try Data(contentsOf: observation.appending(path: "stdin.txt"))
            #expect(stdin == Data(operation.prompt.utf8))
            #expect(stdin.count > 0 && stdin.count <= 65_536)
            let prompt = String(decoding: stdin, as: UTF8.self)
            #expect(prompt.hasPrefix(ScoreSchema.specText))
            let payload = try #require(prompt.split(separator: "\n").last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any])
            #expect(Set(payload.keys) == ["productName", "brief", "approvedScript", "shotDurations"])
            let scriptPayload = try #require(payload["approvedScript"] as? [String: Any])
            #expect(scriptPayload["en"] as? [String] == ["Đèn Lúa", "Warm light.", "Paper shade."])
            #expect(scriptPayload["vi"] as? [String] == ["Đèn Lúa", "Ánh đèn ấm.", "Chụp đèn giấy."])
            let durations = try #require(payload["shotDurations"] as? [[String: Int]])
            #expect(durations == [["start": 0, "end": 300], ["start": 300, "end": 600], ["start": 600, "end": 900]])

            let args = try ScoreCompositionFixture.arguments(from: observation.appending(path: "args.txt"))
            #expect(!args.contains { $0.contains("Đèn Lúa") || $0.contains("You compose ONE ScoreV1") })
            switch vendor {
            case .claude:
                let schemaIndex = try #require(args.firstIndex(of: "--json-schema"))
                #expect(schemaIndex + 1 < args.count)
                let schemaBytes = Data(args[schemaIndex + 1].utf8)
                let schema = try #require(JSONSerialization.jsonObject(with: schemaBytes) as? [String: Any])
                #expect(try ScoreCompositionFixture.canonical(schema) == ScoreCompositionFixture.canonical(ScoreSchema.jsonSchema))
                let tools = try #require(args.firstIndex(of: "--tools"))
                #expect(args[tools + 1] == "")
                #expect(args.contains("--strict-mcp-config") && args.contains("--safe-mode") && args.contains("--restricted"))
                #expect(!args.contains("--allowedTools") && !args.contains("--dangerously-skip-permissions"))
            case .codex:
                let schemaBytes = try Data(contentsOf: observation.appending(path: "schema.json"))
                let schema = try #require(JSONSerialization.jsonObject(with: schemaBytes) as? [String: Any])
                #expect(try ScoreCompositionFixture.canonical(schema) == ScoreCompositionFixture.canonical(ScoreSchema.jsonSchema))
                let output = try #require(args.firstIndex(of: "--output-schema"))
                #expect(args[output + 1] == "schema.json")
                let sandbox = try #require(args.firstIndex(of: "--sandbox"))
                #expect(args[sandbox + 1] == "read-only")
                #expect(args.contains("web_search=\"disabled\"") && args.contains("shell_tool") && args.contains("image_generation"))
            case .opencode:
                #expect(args == OpenCodeProfile.arguments)
                #expect(!args.contains("--json-schema") && !args.contains("--output-schema"))
                #expect(FileManager.default.fileExists(atPath: observation.appending(path: "opencode.json").path))
            case .pi:
                Issue.record("Pi has no text route")
            }
        }
    }

    @Test("request exposes exact consent route, cap, data categories, no attachments and quota/no-paid fields")
    func consentDisclosureIsExact() throws {
        #expect(ProviderPurpose.scoreCompose.capability == .text)
        #expect(ProviderCapability.text.timeout == .seconds(120))
        let route = ScoreCompositionFixture.claudeRoute
        let request = try #require(ScoreCompositionFixture.request(route: route))
        let disclosure = request.disclosure
        #expect(disclosure.route == route)
        #expect(disclosure.purpose == .scoreCompose)
        #expect(disclosure.callCap == 1 && ScoreCompositionRequest.callCap == 1)
        #expect(disclosure.dataCategories == [.productName, .brief, .approvedScriptEnglish,
                                               .approvedScriptVietnamese, .shotDurations])
        #expect(disclosure.dataCategories == ScoreCompositionDataCategory.allCases)
        #expect(disclosure.sendsAttachments == false)
        #expect(disclosure.mayUseIncludedQuota == true)
        #expect(disclosure.paidCreditsAuthorized == false)
        #expect(disclosure.timeout == .seconds(120))
        // A non-text route cannot carry a score-compose request or consent fields.
        let sceneRoute = try #require(ProviderRoute(provider: .codex, capability: .scene))
        #expect(ScoreCompositionFixture.request(route: sceneRoute) == nil)
        let stillRoute = try #require(ProviderRoute(provider: .codex, capability: .still))
        #expect(ScoreCompositionFixture.request(route: stillRoute) == nil)
    }

    @Test("request payload enforces name, brief, script, shot-range and total stdin bounds")
    func requestBoundsAreEnforced() throws {
        let route = ScoreCompositionFixture.codexRoute
        let episode = ScoreCompositionFixture.episode()
        let valid = try #require(ScoreCompositionRequest(baseRevisionID: ScoreCompositionFixture.base,
                                                         episode: episode, route: route))
        #expect(valid.episodeID == episode.id)
        #expect(valid.productName == "Đèn Lúa")
        #expect(valid.shotDurations == episode.shots.map(\.range))

        func candidate(productName: String? = nil, brief: String? = nil,
                       en: [String]? = nil, vi: [String]? = nil,
                       shots: [FrameRange]? = nil) -> ScoreCompositionRequest? {
            ScoreCompositionRequest(baseRevisionID: ScoreCompositionFixture.base, episodeID: episode.id,
                                    route: route,
                                    productName: productName ?? valid.productName,
                                    brief: brief ?? valid.brief,
                                    approvedScriptEnglish: en ?? valid.approvedScriptEnglish,
                                    approvedScriptVietnamese: vi ?? valid.approvedScriptVietnamese,
                                    shotDurations: shots ?? valid.shotDurations)
        }

        let longName = String(repeating: "é", count: 129) // 258 UTF-8 bytes, 129 characters
        #expect(longName.utf8.count > 256)
        #expect(candidate(productName: longName) == nil)
        #expect(candidate(productName: " padded ") == nil)
        #expect(candidate(brief: String(repeating: "b", count: 8193)) == nil)
        #expect(candidate(en: []) == nil)
        #expect(candidate(en: Array(repeating: "line", count: 65), vi: Array(repeating: "dòng", count: 65)) == nil)
        #expect(candidate(en: ["short"], vi: ["short", "extra"]) == nil)
        #expect(candidate(en: [String(repeating: "x", count: 1025)]) == nil)
        #expect(candidate(shots: Array(valid.shotDurations.prefix(2))) == nil)
        #expect(candidate(shots: Array(repeating: FrameRange(start: 0, end: 150), count: 6)) == nil)
        #expect(candidate(shots: [FrameRange(start: 0, end: 0), FrameRange(start: 0, end: 600),
                                  FrameRange(start: 600, end: 900)]) == nil)
        #expect(candidate(shots: [FrameRange(start: 0, end: 300), FrameRange(start: 301, end: 600),
                                  FrameRange(start: 600, end: 900)]) == nil)
        #expect(candidate(shots: [FrameRange(start: 0, end: 300), FrameRange(start: 300, end: 600),
                                  FrameRange(start: 600, end: 901)]) == nil)
        #expect(candidate(shots: [FrameRange(start: 0, end: 300), FrameRange(start: 300, end: 600)]) == nil)
        // Individual fields fit, but the complete stdin JSON prompt exceeds the 64 KiB text cap.
        let hugeLines = Array(repeating: String(repeating: "x", count: 1000), count: 40)
        #expect(candidate(en: hugeLines, vi: hugeLines) == nil)
    }

    @Test("oversized prompt is refused before any child spawns")
    func oversizedPromptNeverSpawns() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let route = ScoreCompositionFixture.codexRoute
        let count = files.root.appending(path: "calls")
        let executable = try files.script("printf started >> '\(count.path)'")
        let composition = ScoreComposition(process: ProviderProcess(storage: files.root),
                                           testExecutable: executable, version: ScoreCompositionFixture.version)
        let operation = ProviderOperation(id: UUID(), baseRevisionID: ScoreCompositionFixture.base,
                                          route: route, purpose: .scoreCompose,
                                          prompt: ScoreSchema.specText + "\n" + String(repeating: "x", count: 70_000))
        #expect(operation.prompt.utf8.count > 65_536)
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let result = await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                                     authorization: authorization)
        #expect(result.providerFailure == .invalidOutput(at: "stdin", rule: "score prompt must be 1 to 64 KiB"))
        #expect(ScoreCompositionFixture.readCounter(count) == 0)
    }

    @Test("one-use consent allows exactly one call and another purpose's consent never authorizes scoreCompose")
    func consentIsOneUseAndPurposeBound() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"))
        let stored = try ScoreCompositionFixture.storedObject()
        try Data(try ScoreCompositionFixture.envelope(.codex, payload: stored).utf8).write(to: script.reply)
        let executable = try installScoreScript(files: files, options: script)
        try Data(try ScoreCompositionFixture.envelope(.codex, payload: ["ok": true]).utf8).write(to: script.probe)
        let process = ProviderProcess(storage: files.root)
        let route = ScoreCompositionFixture.codexRoute
        let qualification = ProviderQualificationService(process: process, testExecutable: executable,
                                                         version: ScoreCompositionFixture.version)
        let baseAuth = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let qualificationRequest = try await qualification.prepare(route, authorization: baseAuth).get()
        _ = try await qualification.qualify(qualificationRequest, authorization: baseAuth,
                                            consent: ProviderConsent(approving: qualificationRequest.operation)).get()
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: qualificationRequest.identity)
        let composition = ScoreComposition(process: process, testExecutable: executable,
                                           version: ScoreCompositionFixture.version)
        let request = try #require(ScoreCompositionFixture.request(route: route))
        let operation = ScoreComposition.operation(for: request)
        let consent = ProviderConsent(approving: operation)
        #expect(try await composition.scoreCompose(operation, consent: consent, authorization: authorization).get()
                == ScoreCompositionFixture.decodeStoredScore())
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)
        // Reusing the same consent must refuse before spawn and make no second call.
        #expect(await composition.scoreCompose(operation, consent: consent, authorization: authorization).providerFailure == .denied)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)

        // Another purpose's consent (and a score consent on another purpose) must never authorize a call.
        let freshRequest = try #require(ScoreCompositionFixture.request(route: route))
        let freshOperation = ScoreComposition.operation(for: freshRequest)
        let planOperation = ProviderOperation(id: freshOperation.id, baseRevisionID: freshOperation.baseRevisionID,
                                              route: freshOperation.route, purpose: .plan, prompt: freshOperation.prompt)
        #expect(await composition.scoreCompose(freshOperation, consent: ProviderConsent(approving: planOperation),
                                               authorization: authorization).providerFailure == .denied)
        #expect(await composition.scoreCompose(planOperation, consent: ProviderConsent(approving: freshOperation),
                                               authorization: authorization).providerFailure == .denied)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)
    }

    @Test("declined request sends nothing and cancellation stops the one call without retry")
    func declineAndCancelSendNothing() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"),
                                        started: files.root.appending(path: "started"),
                                        delay: "/bin/sleep 5")
        let stored = try ScoreCompositionFixture.storedObject()
        try Data(try ScoreCompositionFixture.envelope(.codex, payload: stored).utf8).write(to: script.reply)
        let qualified = try await qualifiedScoreFixture(files: files, vendor: .codex, script: script)
        let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                           version: ScoreCompositionFixture.version)
        let request = try #require(ScoreCompositionFixture.request(route: qualified.route))
        let operation = ScoreComposition.operation(for: request)

        // Declining the route (disabled authorization) sends nothing and spawns no child.
        let declined = ProviderAuthorization(route: qualified.route, termsRead: true, enabled: false,
                                             paidFallbackDisabled: true, cliIdentity: qualified.authorization.cliIdentity)
        #expect(await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                               authorization: declined).providerFailure == .denied)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 0)

        // Cancellation stops the owned child, returns .cancelled and never starts a retry.
        let task = Task {
            await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                           authorization: qualified.authorization)
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while clock.now < deadline && !FileManager.default.fileExists(atPath: script.started!.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: script.started!.path))
        task.cancel()
        #expect(await task.value.providerFailure == .cancelled)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)
    }

    @Test("route loss and qualification loss refuse before spawn with no fallback")
    func routeAndQualificationLossRefuse() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"))
        let stored = try ScoreCompositionFixture.storedObject()
        try Data(try ScoreCompositionFixture.envelope(.codex, payload: stored).utf8).write(to: script.reply)
        let qualified = try await qualifiedScoreFixture(files: files, vendor: .codex, script: script)
        let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                           version: ScoreCompositionFixture.version)
        let request = try #require(ScoreCompositionFixture.request(route: qualified.route))
        let operation = ScoreComposition.operation(for: request)

        let disabled = ProviderAuthorization(route: qualified.route, termsRead: true, enabled: false,
                                             paidFallbackDisabled: true, cliIdentity: qualified.authorization.cliIdentity)
        #expect(await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                               authorization: disabled).providerFailure == .denied)
        let otherRoute = ProviderRoute(provider: .claude, capability: .text)!
        let wrongRoute = ProviderAuthorization(route: otherRoute, termsRead: true, enabled: true,
                                               paidFallbackDisabled: true, cliIdentity: qualified.authorization.cliIdentity)
        #expect(await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                               authorization: wrongRoute).providerFailure == .denied)
        let noAttestation = ProviderAuthorization(route: qualified.route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: false, cliIdentity: qualified.authorization.cliIdentity)
        #expect(await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                               authorization: noAttestation).providerFailure == .notCleared)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 0)

        // Removing the recorded qualification is qualification loss: no cached launch authority remains.
        let store = files.root.appending(path: "ProviderQualification", directoryHint: .isDirectory)
        try FileManager.default.removeItem(at: store)
        #expect(await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                               authorization: qualified.authorization).providerFailure == .notCleared)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 0)
    }

    @Test("timeout stops the child once with no automatic retry")
    func timeoutStopsWithoutRetry() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"),
                                        delay: "/bin/sleep 5")
        let stored = try ScoreCompositionFixture.storedObject()
        try Data(try ScoreCompositionFixture.envelope(.codex, payload: stored).utf8).write(to: script.reply)
        let qualified = try await qualifiedScoreFixture(files: files, vendor: .codex, script: script)
        let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                           version: ScoreCompositionFixture.version, timeout: .milliseconds(120))
        let request = try #require(ScoreCompositionFixture.request(route: qualified.route))
        let operation = ScoreComposition.operation(for: request)
        let result = await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                                    authorization: qualified.authorization)
        #expect(result.providerFailure == .timeout)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)
    }

    @Test("unknownCompletion ends the request with no retry")
    func unknownCompletionStopsWithoutRetry() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"))
        // A codex stream with no turn.completed is an uncertain completion, never a valid score.
        let incomplete = try ScoreCompositionFixture.record(["type": "thread.started", "thread_id": "fixture-thread"])
            + ScoreCompositionFixture.record(["type": "turn.started"])
        try Data(incomplete.utf8).write(to: script.reply)
        let qualified = try await qualifiedScoreFixture(files: files, vendor: .codex, script: script)
        let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                           version: ScoreCompositionFixture.version)
        let request = try #require(ScoreCompositionFixture.request(route: qualified.route))
        let operation = ScoreComposition.operation(for: request)
        let result = await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                                    authorization: qualified.authorization)
        #expect(result.providerFailure == .unknownCompletion)
        #expect(ScoreCompositionFixture.readCounter(script.count) == 1)
    }

    @Test("truncated, fence, prose, multiple, unknown-key and over-limit replies are refused with exact diagnostics")
    func malformedRepliesRefusedWithoutRetry() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let script = ScoreScriptOptions(probe: files.root.appending(path: "probe.jsonl"),
                                        reply: files.root.appending(path: "reply.jsonl"),
                                        count: files.root.appending(path: "calls"))
        let storedObject = try ScoreCompositionFixture.storedObject()
        let compactStored = try ScoreCompositionFixture.compactJSON(storedObject)
        var unknownObject = storedObject
        unknownObject["extra"] = true
        var overTick = storedObject
        var tracks = try #require(overTick["tracks"] as? [[String: Any]])
        var notes = try #require(tracks[0]["notes"] as? [[String: Any]])
        notes[0]["endTick"] = ScoreV1.maximumTick(tempo: 120) + 1
        tracks[0]["notes"] = notes
        overTick["tracks"] = tracks
        let cases: [(name: String, text: String, path: String, rule: String)] = [
            ("truncated", String(compactStored.dropLast(1)), "$", "truncated JSON object"),
            ("fence", "```json\n\(compactStored)\n```", "$", "code fence around JSON object not allowed"),
            ("prose", "Here is the score:\n\(compactStored)\nDone.", "$", "prose around JSON object not allowed"),
            ("multiple", compactStored + "\n" + compactStored, "$", "multiple JSON values not allowed"),
            ("wrong top-level type", "[\(compactStored)]", "$", "expected top-level JSON object"),
            ("unknown key", try ScoreCompositionFixture.compactJSON(unknownObject), "$.extra", "unknownKey"),
            ("over thirty seconds", try ScoreCompositionFixture.compactJSON(overTick),
             "$.tracks[0].notes[0].endTick", "overThirtySeconds"),
            ("over 64 KiB", compactStored + String(repeating: " ", count: 70_000), "$", "inputTooLarge"),
        ]
        let qualified = try await qualifiedScoreFixture(files: files, vendor: .codex, script: script)
        let composition = ScoreComposition(process: qualified.process, testExecutable: qualified.executable,
                                           version: ScoreCompositionFixture.version)
        let route = qualified.route
        for testCase in cases {
            try Data(try ScoreCompositionFixture.codexEnvelope(finalText: testCase.text).utf8).write(to: script.reply)
            let request = try #require(ScoreCompositionFixture.request(route: route))
            let operation = ScoreComposition.operation(for: request)
            let result = await composition.scoreCompose(operation, consent: ProviderConsent(approving: operation),
                                                        authorization: qualified.authorization)
            #expect(result.providerFailure == .invalidOutput(reason: .init(path: testCase.path, rule: testCase.rule)),
                    "\(testCase.name): got \(String(describing: result.failure))")
        }
        #expect(ScoreCompositionFixture.readCounter(script.count) == cases.count)
    }
}

private extension ScoreCompositionFixture {
    static func decodeStoredScore() throws -> ScoreV1 {
        try ScoreV1.decode(try storedData())
    }
}
