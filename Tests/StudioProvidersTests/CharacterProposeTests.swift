import Foundation
import StudioCore
import Testing
@testable import StudioProviders

private enum CharacterProposeFixture {
    static let host = CharacterBase.host
    static let palette = ["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]
    static let proportions = ["headScale": 1.0, "legLength": 1.0, "shoulderWidth": 1.0]
    static let outfit = ["top": "jacket", "bottom": "trousers"]

    static func definition(name: String = "mika", base: String = "host-v1",
                           proportions: [String: Double] = proportions,
                           palette: [String: String] = palette,
                           outfit: [String: String] = outfit,
                           poses: [String] = ["idle", "walk"],
                           expressions: [String] = ["happy", "neutral"]) -> CharacterDefinition {
        .init(name: name, base: base, proportions: proportions, palette: palette, outfit: outfit,
              poses: poses, expressions: expressions)
    }

    static func fact(id: UUID = UUID(), _ value: CharacterDefinition, status: CanonFact.Status = .draft,
                     source: String = "Text model bounded proposal") -> CanonFact {
        .init(id: id, version: 1, status: status, value: .character(value), source: source)
    }

    static func object(_ definition: CharacterDefinition) throws -> [String: Any] {
        let data = try JSONEncoder().encode(definition)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

private extension Result where Failure == ProviderFailure {
    var providerFailure: ProviderFailure? {
        guard case let .failure(failure) = self else { return nil }
        return failure
    }
}

private let characterVersion = "0.179.0"

private func characterRecord(_ fields: [String: Any]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self) + "\n"
}

private func characterCodexEnvelope(_ payload: Any) throws -> String {
    let answer = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                        as: UTF8.self)
    return try characterRecord(["type": "thread.started", "thread_id": "fixture-thread"])
        + characterRecord(["type": "turn.started"])
        + characterRecord(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": answer]])
        + characterRecord(["type": "turn.completed",
                           "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
}

private func characterClaudeEnvelope(_ payload: Any) throws -> String {
    try characterRecord(["type": "system", "subtype": "ui_invalidate"])
        + characterRecord(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                           "apiKeySource": "none", "permissionMode": "dontAsk"])
        + characterRecord(["type": "system", "subtype": "status", "status": "requesting"])
        + characterRecord(["type": "stream_event", "event": ["type": "content_block_start",
                                                             "content_block": ["type": "tool_use",
                                                                               "name": "StructuredOutput"]]])
        + characterRecord(["type": "assistant",
                           "message": ["content": [["type": "tool_use", "name": "StructuredOutput", "input": payload]]]])
        + characterRecord(["type": "user", "message": ["content": [["type": "tool_result"]]]])
        + characterRecord(["type": "result", "is_error": false, "stop_reason": "tool_use",
                           "structured_output": payload, "subtype": "success"])
}

private func installCharacterScript(files: FakeCharacterProposeDirectory, probe: URL, reply: URL, count: URL,
                                    capturedPrompt: URL? = nil, capturedSchema: URL? = nil,
                                    capturedArguments: URL? = nil) throws -> ExecutableIdentity {
    let capturePrompt = capturedPrompt.map { "printf '%s' \"$prompt\" > '\($0.path)'" } ?? ""
    let captureSchema = capturedSchema.map {
        "if [ -f schema.json ]; then /bin/cp schema.json '\($0.path)'; fi"
    } ?? ""
    let captureArguments = capturedArguments.map {
        "printf '%s\\n' \"$@\" > '\($0.path)'"
    } ?? ""
    return try files.script("""
        prompt=$(/bin/cat)
        case "$prompt" in
          *"CamStudio character definition"*)
            printf 'character\\n' >> '\(count.path)'
            \(capturePrompt)
            \(captureSchema)
            \(captureArguments)
            /bin/cat '\(reply.path)'
            ;;
          *)
            /bin/cat '\(probe.path)'
            ;;
        esac
        """)
}

private func enumValues(_ anyOf: Any?) -> Set<String> {
    guard let branches = anyOf as? [[String: Any]] else { return [] }
    return Set(branches.compactMap { $0["enum"] as? [String] }.flatMap { $0 })
}

private func qualifiedCharacterPropose(files: FakeCharacterProposeDirectory, executable: ExecutableIdentity,
                                       provider: ProviderVendor = .codex)
    async throws -> (service: CharacterPropose, authorization: ProviderAuthorization,
                     route: ProviderRoute, process: ProviderProcess) {
    let process = ProviderProcess(storage: files.root)
    let route = try #require(ProviderRoute(provider: provider, capability: .text))
    let qualification = ProviderQualificationService(process: process, testExecutable: executable,
                                                     version: characterVersion)
    let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    let request = try await qualification.prepare(route, authorization: base).get()
    _ = try await qualification.qualify(request, authorization: base,
                                        consent: ProviderConsent(approving: request.operation)).get()
    let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                              paidFallbackDisabled: true, cliIdentity: request.identity)
    let service = CharacterPropose(process: process, testExecutable: executable, version: characterVersion)
    return (service, authorization, route, process)
}

@Suite struct CharacterProposeTests {
    /// A proposal is valid only when every value comes from the shipped base's bounded choices.
    @Test func valuesComeOnlyFromBoundedChoices() throws {
        try CharacterProposeFixture.definition().validate()

        let outOfRange: [(CharacterDefinition, CanonError)] = [
            (CharacterProposeFixture.definition(proportions: ["headScale": 1.2, "legLength": 1, "shoulderWidth": 1]), .invalidFact),
            (CharacterProposeFixture.definition(proportions: ["headScale": 1, "legLength": 1]), .invalidFact),
            (CharacterProposeFixture.definition(base: "host-v9"), .invalidReference),
            (CharacterProposeFixture.definition(palette: CharacterProposeFixture.palette.merging(["top": "orange"]) { _, new in new }), .invalidFact),
            (CharacterProposeFixture.definition(palette: ["top": "#1E3A5F"]), .invalidFact),
            (CharacterProposeFixture.definition(outfit: ["top": "cape", "bottom": "trousers"]), .invalidFact),
            (CharacterProposeFixture.definition(poses: ["dance"]), .invalidFact),
            (CharacterProposeFixture.definition(poses: ["walk", "idle"]), .invalidFact),
            (CharacterProposeFixture.definition(expressions: []), .invalidFact),
            (CharacterProposeFixture.definition(name: "Mika"), .invalidFact),
        ]
        for (definition, expected) in outOfRange {
            #expect(throws: expected) { try definition.validate() }
        }
    }

    /// The model proposal stays a draft and changes canon only after a separate user approval.
    @Test func proposalStaysDraftUntilSeparateUserApproval() throws {
        let draft = CharacterProposeFixture.fact(CharacterProposeFixture.definition())
        #expect(throws: CanonError.unapprovedFact) {
            try CanonRevision(id: UUID(), facts: [draft]).approved(assets: [])
        }
        let before = CanonRevision(id: UUID(), facts: [])
        let proposal = CanonProposal(baseRevisionID: before.id, facts: [draft])
        #expect(try before.review(proposal, assets: []).isEmpty)
        #expect(try before.approved(assets: []).characters.isEmpty)
        let approved = try before.approving(proposal, assets: [])
        #expect(try approved.approved(assets: []).characters["mika"] == CharacterProposeFixture.definition())
        #expect(try before.approved(assets: []).characters.isEmpty)
    }

    /// Approval of another operation cannot authorize a character proposal call.
    @Test func separateConsentIsRequiredForACharacterProposalOperation() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let count = files.root.appending(path: "calls")
        let child = try files.script("""
            printf '%s\\n' "$1" >> "\(count.path)"
            printf ok
            """)
        let route = ProviderRoute(provider: .claude, capability: .text)!
        let sceneOperation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route,
                                               purpose: .plan, prompt: "scene draft")
        let characterOperation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route,
                                                   purpose: .characterPropose, prompt: "character proposal")
        let runner = ProviderProcess(storage: files.root)
        let result = await runner.run(characterOperation, consent: ProviderConsent(approving: sceneOperation),
                                      command: ProcessCommand(executable: child, arguments: ["character"]))
        #expect(result.providerFailure == .denied)
        #expect(!FileManager.default.fileExists(atPath: count.path))
    }

    @Test func characterProposeMakesOneFakeChildCallWithBoundedChoices() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let count = files.root.appending(path: "calls")
        let capturedPrompt = files.root.appending(path: "prompt.txt")
        let capturedSchema = files.root.appending(path: "schema.json")
        try Data(try characterCodexEnvelope(["ok": true]).utf8).write(to: probe)
        let definition = CharacterProposeFixture.definition()
        try Data(try characterCodexEnvelope(try CharacterProposeFixture.object(definition)).utf8).write(to: reply)
        let executable = try installCharacterScript(files: files, probe: probe, reply: reply, count: count,
                                                    capturedPrompt: capturedPrompt, capturedSchema: capturedSchema)
        let qualified = try await qualifiedCharacterPropose(files: files, executable: executable)
        let operation = try #require(CharacterPropose.operation(baseRevisionID: UUID(), route: qualified.route,
                                                                request: "Warm host"))
        let result = await qualified.service.characterPropose(operation, consent: ProviderConsent(approving: operation),
                                                              authorization: qualified.authorization)
        let proposed = try result.get()
        #expect(proposed == definition)
        let launches = try String(contentsOf: count, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(launches.count == 1)

        let prompt = try String(contentsOf: capturedPrompt, encoding: .utf8)
        #expect(prompt.contains("Base character: host-v1"))
        #expect(prompt.contains("headScale: 0.9...1.1"))
        #expect(prompt.contains("jacket") && prompt.contains("trousers"))
        #expect(prompt.contains("idle") && prompt.contains("happy"))
        #expect(prompt.contains("Warm host"))

        let schemaBytes = try Data(contentsOf: capturedSchema)
        let schema = try #require(JSONSerialization.jsonObject(with: schemaBytes) as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        let base = try #require(properties["base"] as? [String: Any])
        #expect(base["enum"] as? [String] == ["host-v1"])
        let outfit = try #require(properties["outfit"] as? [String: Any])
        let outfitProperties = try #require(outfit["properties"] as? [String: Any])
        let top = try #require(outfitProperties["top"] as? [String: Any])
        #expect(enumValues(top["anyOf"]) == Set(CharacterBase.host.outfit["top"] ?? []))
        let poses = try #require(properties["poses"] as? [String: Any])
        let poseItems = try #require(poses["items"] as? [String: Any])
        #expect(enumValues(poseItems["anyOf"]) == Set(CharacterBase.host.poses))
    }

    @Test func characterProposeClaudeStructuredOutputMakesOneFakeChildCallWithBoundedChoices() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let count = files.root.appending(path: "calls")
        let capturedPrompt = files.root.appending(path: "prompt.txt")
        let capturedArguments = files.root.appending(path: "arguments.txt")
        try Data(try characterClaudeEnvelope(["ok": true]).utf8).write(to: probe)
        let definition = CharacterProposeFixture.definition()
        try Data(try characterClaudeEnvelope(try CharacterProposeFixture.object(definition)).utf8).write(to: reply)
        let executable = try installCharacterScript(files: files, probe: probe, reply: reply, count: count,
                                                    capturedPrompt: capturedPrompt,
                                                    capturedArguments: capturedArguments)
        let qualified = try await qualifiedCharacterPropose(files: files, executable: executable, provider: .claude)
        #expect(qualified.route.provider == .claude)
        let operation = try #require(CharacterPropose.operation(baseRevisionID: UUID(), route: qualified.route,
                                                                request: "Warm host"))
        let result = await qualified.service.characterPropose(operation, consent: ProviderConsent(approving: operation),
                                                              authorization: qualified.authorization)
        #expect(try result.get() == definition)
        let launches = try String(contentsOf: count, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(launches.count == 1)
        let prompt = try String(contentsOf: capturedPrompt, encoding: .utf8)
        #expect(prompt.contains("Base character: host-v1"))
        #expect(prompt.contains("Warm host"))

        let arguments = try String(contentsOf: capturedArguments, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let schemaIndex = try #require(arguments.firstIndex(of: "--json-schema"))
        let schemaBytes = Data(try #require(arguments.indices.contains(schemaIndex + 1) ? arguments[schemaIndex + 1] : nil).utf8)
        let schema = try #require(JSONSerialization.jsonObject(with: schemaBytes) as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        let base = try #require(properties["base"] as? [String: Any])
        #expect(base["enum"] as? [String] == ["host-v1"])
        let outfit = try #require(properties["outfit"] as? [String: Any])
        let outfitProperties = try #require(outfit["properties"] as? [String: Any])
        let top = try #require(outfitProperties["top"] as? [String: Any])
        #expect(enumValues(top["anyOf"]) == Set(CharacterBase.host.outfit["top"] ?? []))
        let poses = try #require(properties["poses"] as? [String: Any])
        let poseItems = try #require(poses["items"] as? [String: Any])
        #expect(enumValues(poseItems["anyOf"]) == Set(CharacterBase.host.poses))
    }

    @Test func characterProposeRefusesOversizedRequestBeforeConsentIsConsumed() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let count = files.root.appending(path: "calls")
        try Data(try characterClaudeEnvelope(["ok": true]).utf8).write(to: probe)
        try Data(try characterClaudeEnvelope(try CharacterProposeFixture.object(CharacterProposeFixture.definition())).utf8)
            .write(to: reply)
        let executable = try installCharacterScript(files: files, probe: probe, reply: reply, count: count)
        let qualified = try await qualifiedCharacterPropose(files: files, executable: executable, provider: .claude)
        let oversized = String(repeating: "a", count: 65_536)
        let operation = try #require(CharacterPropose.operation(baseRevisionID: UUID(), route: qualified.route,
                                                                request: oversized))
        #expect(operation.prompt.utf8.count > 65_536)
        let consent = ProviderConsent(approving: operation)
        let expected = ProviderFailure.invalidOutput(at: "stdin", rule: "character prompt must be 1 to 64 KiB")
        let first = await qualified.service.characterPropose(operation, consent: consent,
                                                             authorization: qualified.authorization)
        #expect(first.providerFailure == expected)
        let second = await qualified.service.characterPropose(operation, consent: consent,
                                                              authorization: qualified.authorization)
        #expect(second.providerFailure == expected)
        #expect(!FileManager.default.fileExists(atPath: count.path))
    }

    @Test func characterProposeRefusesOutOfRangeValuesFromTheModel() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let count = files.root.appending(path: "calls")
        try Data(try characterCodexEnvelope(["ok": true]).utf8).write(to: probe)
        let executable = try installCharacterScript(files: files, probe: probe, reply: reply, count: count)
        let qualified = try await qualifiedCharacterPropose(files: files, executable: executable)

        var badProportions = try CharacterProposeFixture.object(CharacterProposeFixture.definition())
        badProportions["proportions"] = ["headScale": 1.2, "legLength": 1.0, "shoulderWidth": 1.0]
        var badPoses = try CharacterProposeFixture.object(CharacterProposeFixture.definition())
        badPoses["poses"] = ["walk", "idle"]
        var badBase = try CharacterProposeFixture.object(CharacterProposeFixture.definition())
        badBase["base"] = "host-v9"
        var badPalette = try CharacterProposeFixture.object(CharacterProposeFixture.definition())
        badPalette["palette"] = CharacterProposeFixture.palette.merging(["top": "orange"]) { _, new in new }
        var extraTrait = try CharacterProposeFixture.object(CharacterProposeFixture.definition())
        extraTrait["traits"] = ["free": "drawing"]
        let cases: [[String: Any]] = [badProportions, badPoses, badBase, badPalette, extraTrait]

        for payload in cases {
            try Data(try characterCodexEnvelope(payload).utf8).write(to: reply)
            let operation = try #require(CharacterPropose.operation(baseRevisionID: UUID(), route: qualified.route))
            let result = await qualified.service.characterPropose(operation,
                                                                  consent: ProviderConsent(approving: operation),
                                                                  authorization: qualified.authorization)
            guard case .failure(.invalidOutput(let diagnostic)) = result else {
                Issue.record("out-of-range character proposal was not refused as invalidOutput: \(String(describing: result.providerFailure))")
                continue
            }
            let description = diagnostic?.description ?? ""
            #expect(!description.contains("host-v9") && !description.contains("orange") && !description.contains("drawing"))
        }
        let launches = try String(contentsOf: count, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(launches.count == cases.count)
    }

    @Test func characterProposeRequiresSeparateConsentAndMakesNoCallWithoutIt() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let probe = files.root.appending(path: "probe.jsonl")
        let reply = files.root.appending(path: "reply.jsonl")
        let count = files.root.appending(path: "calls")
        try Data(try characterCodexEnvelope(["ok": true]).utf8).write(to: probe)
        try Data(try characterCodexEnvelope(try CharacterProposeFixture.object(CharacterProposeFixture.definition())).utf8)
            .write(to: reply)
        let executable = try installCharacterScript(files: files, probe: probe, reply: reply, count: count)
        let qualified = try await qualifiedCharacterPropose(files: files, executable: executable)
        let operation = try #require(CharacterPropose.operation(baseRevisionID: UUID(), route: qualified.route))
        let other = ProviderOperation(id: UUID(), baseRevisionID: operation.baseRevisionID, route: qualified.route,
                                      purpose: .plan, prompt: "another operation")
        let wrongConsent = await qualified.service.characterPropose(operation,
                                                                    consent: ProviderConsent(approving: other),
                                                                    authorization: qualified.authorization)
        #expect(wrongConsent.providerFailure == .denied)
        #expect(!FileManager.default.fileExists(atPath: count.path))

        let consent = ProviderConsent(approving: operation)
        let first = await qualified.service.characterPropose(operation, consent: consent,
                                                             authorization: qualified.authorization)
        #expect(try first.get() == CharacterProposeFixture.definition())
        let reused = await qualified.service.characterPropose(operation, consent: consent,
                                                              authorization: qualified.authorization)
        #expect(reused.providerFailure == .denied)
        let launches = try String(contentsOf: count, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        #expect(launches.count == 1)
    }
}

private struct FakeCharacterProposeDirectory {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func script(_ body: String) throws -> ExecutableIdentity {
        let path = root.appending(path: UUID().uuidString)
        try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        return try #require(ExecutableIdentity.inspect(path))
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
}
