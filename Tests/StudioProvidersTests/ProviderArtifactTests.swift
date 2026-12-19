import CoreGraphics
import Foundation
import ImageIO
import StudioCore
import Testing
import UniformTypeIdentifiers
@testable import StudioProviders

private let base = UUID(uuidString: "84c1cc9d-49bd-4b04-9ff4-7d1775846c09")!
private let episodeID = UUID(uuidString: "6153a4d4-8dee-4e19-acb2-ddb972b5562b")!
private let canon = UUID(uuidString: "33f05bdd-3ef5-47f3-bc72-89ec5289116c")!
private let brief = ProductBrief(text: "Review this lamp", productName: "Đèn Lúa")

private let productLineID = UUID()

private func plannedEpisode() -> Episode {
    Episode(id: episodeID, brief: brief, canonRevisionID: canon, shots: (0..<3).map { index in
        Shot(id: UUID(), range: FrameRange(start: index * 300, end: (index + 1) * 300),
             visual: ShotVisual(template: .productCard, palette: .warm, layers: [.productName]))
    }, editions: [.en, .vi].map { language in
        CutEdition(language: language, script: [ScriptLine(id: productLineID, text: brief.productName)])
    })
}

private func planPayload() throws -> [String: Any] {
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(plannedEpisode())) as? [String: Any])
    json.removeValue(forKey: "brief")
    json["version"] = 1
    json["baseRevisionID"] = base.uuidString
    var editions = try #require(json["editions"] as? [[String: Any]])
    for index in editions.indices {
        var script = try #require(editions[index]["script"] as? [[String: Any]])
        script[0]["factID"] = NSNull()
        editions[index]["script"] = script
    }
    json["editions"] = editions
    return json
}

private func record(_ fields: [String: Any]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self) + "\n"
}

private func envelope(_ vendor: ProviderVendor, payload: [String: Any]) throws -> String {
    let answer = String(try record(payload).dropLast())
    switch vendor {
    case .claude:
        return try record(["type": "system", "subtype": "ui_invalidate"])
            + record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                      "apiKeySource": "none", "permissionMode": "dontAsk"])
            + record(["type": "system", "subtype": "status", "status": "requesting"])
            + record(["type": "stream_event", "event": ["type": "content_block_start", "content_block": ["type": "tool_use", "name": "StructuredOutput"]]])
            + record(["type": "assistant", "message": ["content": [["type": "tool_use", "name": "StructuredOutput", "input": payload]]]])
            + record(["type": "user", "message": ["content": [["type": "tool_result"]]]])
            + record(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "tool_use", "structured_output": payload])
    case .codex:
        return try record(["type": "thread.started", "thread_id": "fixture-thread"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": answer]])
            + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    case .opencode:
        return try record(["type": "step_start", "sessionID": "fixture-session", "part": ["type": "step-start"]])
            + record(["type": "text", "sessionID": "fixture-session", "part": ["type": "text", "text": answer]])
            + record(["type": "step_finish", "sessionID": "fixture-session", "part": ["type": "step-finish", "reason": "stop"]])
    case .pi: throw CocoaError(.fileReadUnsupportedScheme)
    }
}

private func fixtureTranscript(_ stream: String, exit: Int32 = 0) -> ProviderTranscript {
    .init(exitStatus: exit, stdout: Data(stream.utf8), stderrSummary: nil)
}

private func planOperation(_ vendor: ProviderVendor) -> ProviderOperation {
    ProviderOperation(id: UUID(), baseRevisionID: base, route: ProviderRoute(provider: vendor, capability: .text)!,
                      purpose: .plan, prompt: brief.text)
}

private let planContext = ProviderPlanContext(episodeID: episodeID, canonRevisionID: canon, brief: brief)

@Test(arguments: ProviderVendor.allCases.filter { ProviderRoute(provider: $0, capability: .text) != nil })
func fixtureTextCandidatesRequireTheVendorsOwnTerminal(vendor: ProviderVendor) throws {
    let stream = try envelope(vendor, payload: planPayload())
    let operation = planOperation(vendor)
    let plan = try TextPlanning.decodePlan(fixtureTranscript(stream), operation: operation, context: planContext).get()
    #expect(plan.id == episodeID)
    #expect(plan.edition(.vi)?.script.first?.text == "Đèn Lúa")
    let withoutTerminal = stream.split(separator: "\n").dropLast().joined(separator: "\n") + "\n"
    #expect(TextPlanning.decodePlan(fixtureTranscript(withoutTerminal), operation: operation,
                                    context: planContext).failure == .unknownCompletion)
    #expect(TextPlanning.decodePlan(fixtureTranscript(stream, exit: 1), operation: operation,
                                    context: planContext).failure == .providerUnavailable)
    let repeated = TextPlanning.decodePlan(fixtureTranscript(stream + stream), operation: operation, context: planContext).failure
    #expect(repeated == (vendor == .claude ? .invalidOutput(at: "stdout[7]", rule: "record after terminal result") : .invalidOutput))
    #expect(TextPlanning.decodePlan(fixtureTranscript(String(stream.dropLast())), operation: operation,
                                    context: planContext).failure == .invalidOutput(at: "stdout", rule: "unterminated JSONL record"))
}

@Test func shapeDomainAndDuplicateKeysFailIndependently() throws {
    let operation = planOperation(.codex)
    let original = try planPayload()
    var unknown = original
    unknown["execute"] = "model-authored code"
    unknown["version"] = true
    var stale = original
    stale["baseRevisionID"] = UUID().uuidString
    var forged = original
    var shots = try #require(original["shots"] as? [[String: Any]])
    shots[0]["range"] = ["start": 0, "end": 299]
    forged["shots"] = shots
    var nested = original
    shots[0]["renderAssetDigest"] = NSNull()
    nested["shots"] = shots
    for (candidate, reason) in [
        (unknown, ProviderFailure.invalidOutput(at: "$.version", rule: "expected integer")),
        (stale, .invalidOutput(at: "$.baseRevisionID", rule: "must match the approved base revision")),
        (nested, .invalidOutput(at: "$.shots[0]", rule: "additional property not allowed")),
    ] {
        let result = TextPlanning.decodePlan(fixtureTranscript(try envelope(.codex, payload: candidate)),
                                             operation: operation, context: planContext)
        #expect(result.failure == reason)
    }
    let ranged = TextPlanning.decodePlan(fixtureTranscript(try envelope(.codex, payload: forged)),
                                         operation: operation, context: planContext)
    #expect(ranged.failure == .invalidShotRanges(.init(path: "$.shots[1].range.start", rule: "expected the previous end frame (or zero)")))
    let stream = try envelope(.claude, payload: original)
    let duplicate = stream.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"ver\\u0073ion\":1")
    #expect(duplicate != stream)
    #expect(TextPlanning.decodePlan(fixtureTranscript(duplicate), operation: planOperation(.claude),
                                    context: planContext).failure == .invalidOutput(at: "stdout[4]", rule: "duplicate JSON property"))
}

// Synthesized from the live reply shape; no retained response text or IDs.
@Test func claudePlanShortIDsFailAtTheirField() throws {
    let facts = [ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm.")),
                 ProductFact(id: UUID(), text: .init(en: "Paper shade.", vi: "Chụp đèn giấy."))]
    let context = ProviderPlanContext(episodeID: episodeID, canonRevisionID: canon,
                                      brief: ProductBrief(text: brief.text, productName: brief.productName, facts: facts))
    var original = try planPayload()
    var approvedEditions = try #require(original["editions"] as? [[String: Any]])
    let factLineIDs = facts.map { ($0, UUID()) }
    for (i, language) in [EditionLanguage.en, .vi].enumerated() {
        var script = try #require(approvedEditions[i]["script"] as? [[String: Any]])
        script += factLineIDs.map { entry in ["id": entry.1.uuidString, "text": entry.0.text[language], "factID": entry.0.id.uuidString] }
        approvedEditions[i]["script"] = script
    }
    original["editions"] = approvedEditions
    let operation = planOperation(.claude)
    func decode(_ payload: [String: Any]) throws -> Result<Episode, ProviderFailure> {
        let stream = try envelope(.claude, payload: payload)
        return TextPlanning.decodePlan(fixtureTranscript(stream), operation: operation, context: context)
    }
    var shotCandidate = original
    var shots = try #require(original["shots"] as? [[String: Any]])
    shots[0]["id"] = "shot-1"
    shotCandidate["shots"] = shots
    #expect(try decode(shotCandidate).failure == .invalidOutput(at: "$.shots[0].id", rule: "expected UUID"))

    var scriptCandidate = original
    var editions = try #require(original["editions"] as? [[String: Any]])
    var script = try #require(editions[0]["script"] as? [[String: Any]])
    script[0]["id"] = "en-item-1"
    editions[0]["script"] = script
    scriptCandidate["editions"] = editions
    #expect(try decode(scriptCandidate).failure == .invalidOutput(at: "$.editions[0].script[0].id", rule: "expected UUID"))
    let accepted = try decode(original).get()
    #expect(accepted.id == episodeID && accepted.shots.count == 3 && accepted.editions.map(\.script.count) == [3, 3])

    let schema = TextPlanning.planSchema(lines: context.scriptLineCount)
    let values = try #require(schema["properties"] as? [String: [String: Any]])
    let shotItem = try #require(values["shots"]?["items"] as? [String: Any])
    let shotFields = try #require(shotItem["properties"] as? [String: [String: Any]])
    #expect(shotFields["id"]?["format"] as? String == "uuid")
    let editionItem = try #require(values["editions"]?["items"] as? [String: Any])
    let editionFields = try #require(editionItem["properties"] as? [String: [String: Any]])
    let scriptItem = try #require(editionFields["script"]?["items"] as? [String: Any])
    let scriptFields = try #require(scriptItem["properties"] as? [String: [String: Any]])
    #expect(scriptFields["id"]?["format"] as? String == "uuid")
}

@Test func planDiagnosticsIdentifyTheUnsafeFieldWithoutEchoingProviderContent() throws {
    var payload = try planPayload()
    let marker = "Private marker that must not appear in a diagnostic"
    let operation = planOperation(.claude)
    func rejection() throws -> ProviderFailure {
        let stream = try envelope(.claude, payload: payload)
        let result = TextPlanning.decodePlan(fixtureTranscript(stream), operation: operation, context: planContext)
        let failure = try #require(result.failure)
        #expect(!String(describing: failure).contains(marker))
        return failure
    }
    payload[marker] = marker
    #expect(try rejection() == .invalidOutput(at: "$", rule: "additional property not allowed"))
    payload.removeValue(forKey: marker)

    var editions = try #require(payload["editions"] as? [[String: Any]])
    var script = try #require(editions[1]["script"] as? [[String: Any]])
    script[0]["text"] = marker
    editions[1]["script"] = script
    payload["editions"] = editions
    #expect(try rejection() == .invalidOutput(at: "$.editions[1].script[0].text", rule: "must equal the reviewed text byte-for-byte"))
}

@Test func providerRefusalQuotaAndToolActivityAreNotCandidates() throws {
    let result = try record(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "refusal"])
    #expect(TextPlanning.decodePlan(fixtureTranscript(result), operation: planOperation(.claude),
                                    context: planContext).failure == .refused)
    let initEvent = try record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"],
                                "mcp_servers": [], "apiKeySource": "none", "permissionMode": "dontAsk"])
    let missingOutput = try initEvent + record(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "tool_use"])
    #expect(TextPlanning.decodePlan(fixtureTranscript(missingOutput), operation: planOperation(.claude),
                                    context: planContext).failure == .invalidOutput(at: "stdout[1].structured_output", rule: "expected object"))
    let quota = try record(["type": "rate_limit_event", "rate_limit_info": ["status": "rejected"]])
    #expect(TextPlanning.decodePlan(fixtureTranscript(quota, exit: 1), operation: planOperation(.claude),
                                    context: planContext).failure == .quotaBlocked)
    let action = try record(["type": "thread.started", "thread_id": "fixture-thread"])
        + record(["type": "turn.started"])
        + record(["type": "item.completed", "item": ["type": "command_execution", "command": "not executed"]])
    #expect(TextPlanning.decodePlan(fixtureTranscript(action), operation: planOperation(.codex),
                                    context: planContext).failure == .invalidOutput)
}

@Test func editCandidateDoesNotChooseABaseShotOrVoiceBeyondUserContext() throws {
    let accepted = plannedEpisode()
    let operation = ProviderOperation(id: UUID(), baseRevisionID: base, route: planOperation(.claude).route,
                                      purpose: .edit, prompt: "Darken scene 3")
    let context = ProviderEditContext(episode: accepted, eligibleVoices: [:])
    let target = try #require(accepted.shots.last?.id)
    let intent = EditIntent(baseRevisionID: base, episodeID: episodeID, operation: .gradeScene(shotID: target, grade: .darker))
    let invalid = [EditIntent(baseRevisionID: UUID(), episodeID: episodeID, operation: intent.operation),
                   EditIntent(baseRevisionID: base, episodeID: episodeID, operation: .gradeScene(shotID: UUID(), grade: .darker)),
                   EditIntent(baseRevisionID: base, episodeID: episodeID,
                              operation: .changeNarrator(language: .vi, voice: .recording(assetDigest: String(repeating: "a", count: 64))))]
    for candidate in [intent] + invalid {
        let data = try JSONEncoder().encode(candidate)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stream = try envelope(.claude, payload: ["version": 1, "intent": object])
        let result = TextPlanning.decodeEdit(fixtureTranscript(stream), operation: operation, context: context)
        if candidate == intent { #expect(try result.get() == intent) }
        else { #expect(result.failure == .invalidOutput) }
    }
}

@Test func productionTextRoutesCannotSpawnAndFixtureReceivesOnlyStdin() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let adapter = TextPlanning(storage: files.root)
    for vendor in ProviderVendor.allCases where ProviderRoute(provider: vendor, capability: .text) != nil {
        let operation = planOperation(vendor)
        let disabled = ProviderAuthorization(route: operation.route, termsRead: true, enabled: false, paidFallbackDisabled: true)
        let result = await adapter.plan(operation, consent: ProviderConsent(approving: operation), context: planContext,
                                        authorization: disabled)
        #expect(result.failure == .denied)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).isEmpty)
    let operation = planOperation(.codex)
    let stream = try envelope(.codex, payload: planPayload())
    let executable = try files.script("""
        prompt=$(/bin/cat)
        if [ "$prompt" = 'Review this lamp' ]; then
            printf '%s' '\(stream)'
        elif [ -n "$prompt" ]; then
            printf '%s\\n' '{"type":"thread.started","thread_id":"fixture"}' '{"type":"turn.started"}' \\
            '{"type":"item.completed","item":{"type":"agent_message","id":"1","text":"{\\\"ok\\\":true}"}}' \\
            '{"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":0,"output_tokens":1}}'
        else exit 10; fi
        """)
    let process = ProviderProcess(storage: files.root)
    let fixture = TextPlanning(process: process, testExecutable: executable, version: "0.179.0")
    let authorization = ProviderAuthorization(route: operation.route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    let approval = ProviderConsent(approving: operation)
    #expect(await fixture.plan(operation, consent: approval, context: planContext, authorization: authorization).failure == .notCleared)
    let service = ProviderQualificationService(process: process, testExecutable: executable, version: "0.179.0")
    let probe = try await service.prepare(operation.route, authorization: authorization).get()
    _ = try await service.qualify(probe, authorization: authorization, consent: ProviderConsent(approving: probe.operation)).get()
    let wrongVersion = ProviderCLIIdentity(executable: executable, version: "0.179.1")
    let stale = ProviderAuthorization(route: operation.route, termsRead: true, enabled: true,
                                      paidFallbackDisabled: true, cliIdentity: wrongVersion)
    #expect(await fixture.plan(operation, consent: approval, context: planContext, authorization: stale).failure == .notCleared)
    let attested = ProviderAuthorization(route: operation.route, termsRead: true, enabled: true,
                                        paidFallbackDisabled: true, cliIdentity: probe.identity)
    #expect(try await fixture.plan(operation, consent: approval, context: planContext, authorization: attested).get().shots.count == 3)
}

private func syntheticPNG() throws -> Data {
    let color = CGColorSpaceCreateDeviceRGB()
    let canvas = try #require(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 16,
                                       space: color, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
    let bytes = NSMutableData()
    let image = try #require(canvas.makeImage())
    let destination = try #require(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return bytes as Data
}

@Test func codexStillRequiresItsOwnConsentBuiltInTerminalAndExactPNG() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let png = try syntheticPNG()
    let input = files.root.appending(path: "sample.png")
    try png.write(to: input)
    let stream = try record(["type": "thread.started", "thread_id": "fake-still-thread"])
        + record(["type": "turn.started"])
        + record(["type": "item.completed", "item": ["type": "tool_call", "id": "image", "tool": "image_generation"]])
        + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    let operation = CodexStills.operation(id: UUID(), baseRevisionID: base, prompt: "Illustrative lamp", references: [])
    let authorization = ProviderAuthorization(route: operation.route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    #expect(await CodexStills(storage: files.root).generate(operation, consent: ProviderConsent(approving: operation),
                                                          references: [], authorization: authorization).failure == .notCleared)
    let generated = ".codex/generated_images"
    let thread = "\(generated)/fake-still-thread"
    let output = "\(thread)/image-call.png"
    let mkdir = "/bin/mkdir -p '\(thread)' && "
    let copy = mkdir + "/bin/cp '\(input.path)' '\(output)'"
    let turn = try record(["type": "turn.started"])
    func withExtra(_ item: [String: String]) throws -> String {
        stream.replacingOccurrences(of: turn, with: turn + (try record(["type": "item.completed", "item": item])))
    }
    let withExec = try withExtra(["type": "tool_call", "id": "other", "tool": "exec"])
    let withShell = try withExtra(["type": "command_execution", "id": "other"])
    let withWeb = try withExtra(["type": "web_search", "id": "other"])
    let withRepeat = try withExtra(["type": "tool_call", "id": "repeat", "tool": "image_generation"])
    #expect(withExec != stream)
    let rights = StillOutputRights(model: "fixture-image-model", record: "fixture rights; not live evidence")
    let variants: [(String, String, StillOutputRights?, ProviderFailure?)] = [
        (copy, stream, rights, nil), (copy, stream, nil, .notCleared),
        (copy, withExec, rights, .invalidOutput), (copy, withShell, rights, .invalidOutput),
        (copy, withWeb, rights, .invalidOutput), (copy, withRepeat, rights, .invalidOutput),
        (copy, try envelope(.codex, payload: planPayload()), rights, .invalidOutput),
        ("true", stream, rights, .invalidOutput),
        (mkdir + "/bin/ln -s '\(input.path)' '\(output)'", stream, rights, .invalidOutput),
        (mkdir + "/bin/ln '\(input.path)' '\(output)'", stream, rights, .invalidOutput),
        (copy + "; /bin/cp '\(output)' '\(thread)/extra.png'", stream, rights, .invalidOutput),
        (copy + "; printf trailing >> '\(output)'", stream, rights, .invalidOutput),
        (copy + "; /bin/mv '\(thread)' '\(generated)/other-thread'", stream, rights, .invalidOutput),
        (copy + "; /bin/mkdir '\(generated)/other-thread'", stream, rights, .invalidOutput),
        ("/bin/mkdir -p .codex; /bin/ln -s '\(files.root.path)' '\(generated)'", stream, rights, .invalidOutput),
        (mkdir + "printf 'not a png' > '\(output)'", stream, rights, .invalidOutput),
    ]
    for (command, events, allowed, failure) in variants {
        let executable = try files.script("\(command) || exit 1\nprintf '%s' '\(events)'")
        let adapter = CodexStills(process: ProviderProcess(storage: files.root), testExecutable: executable, rights: allowed)
        let result = await adapter.generate(operation, consent: ProviderConsent(approving: operation), references: [],
                                            authorization: authorization)
        #expect(result.failure == failure)
        if failure == nil {
            let still = try result.get()
            #expect(still.png == png)
            #expect(still.width == 4 && still.height == 3)
            #expect(still.asset.isExportable && still.asset.digest == Asset.sha256(of: png))
        }
    }
    let executable = try files.script("[ -f references/reference-1.png ] || exit 9\n\(copy)\nprintf '%s' '\(stream)'")
    let adapter = CodexStills(process: ProviderProcess(storage: files.root), testExecutable: executable, rights: rights)
    let reference = StillReference(png: png, approvedForUpload: true)
    let boundOperation = CodexStills.operation(id: UUID(), baseRevisionID: base, prompt: "Illustrative lamp", references: [reference])
    #expect(await adapter.generate(boundOperation, consent: ProviderConsent(approving: operation),
                                   references: [reference], authorization: authorization).failure == .denied)
    #expect(await adapter.generate(boundOperation, consent: ProviderConsent(approving: boundOperation),
                                   references: [StillReference(png: png, approvedForUpload: false)],
                                   authorization: authorization).failure == .denied)
    #expect(await adapter.generate(boundOperation, consent: ProviderConsent(approving: boundOperation),
                                   references: [reference], authorization: authorization).failure == nil)
}

/// Regression from the first live Claude run: inclusive ranges (0-299 ... 600-899) and one script line per edition.
@Test func inclusiveRangesAndShortScriptsGetSpecificFailures() throws {
    let fact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
    let context = ProviderPlanContext(episodeID: episodeID, canonRevisionID: canon,
                                      brief: ProductBrief(text: brief.text, productName: brief.productName, facts: [fact]))
    #expect(context.scriptLineCount == 2)
    let operation = planOperation(.claude)
    var payload = try planPayload()
    func decode() throws -> Result<Episode, ProviderFailure> {
        TextPlanning.decodePlan(fixtureTranscript(try envelope(.claude, payload: payload)), operation: operation, context: context)
    }
    // One line per edition although the brief has a fact.
    #expect(try decode().failure == .wrongScriptLineCount(.init(path: "$.editions[0].script", rule: "expected exactly 2 reviewed lines")))
    var editions = try #require(payload["editions"] as? [[String: Any]])
    let factLineID = UUID()
    for index in editions.indices {
        var script = try #require(editions[index]["script"] as? [[String: Any]])
        let language = editions[index]["language"] as? String == "vi" ? "vi" : "en"
        script.append(["id": factLineID.uuidString, "text": language == "vi" ? "Ánh đèn ấm." : "Warm light.",
                       "factID": fact.id.uuidString])
        editions[index]["script"] = script
    }
    payload["editions"] = editions
    _ = try decode().get()
    var shots = try #require(payload["shots"] as? [[String: Any]])
    for index in shots.indices { shots[index]["range"] = ["start": index * 300, "end": index * 300 + 299] }
    payload["shots"] = shots
    #expect(try decode().failure == .invalidShotRanges(.init(path: "$.shots[1].range.start", rule: "expected the previous end frame (or zero)")))
}

@Test func planSchemaStatesHalfOpenRangesAndExactLineCount() throws {
    let schema = String(decoding: try JSONSerialization.data(withJSONObject: TextPlanning.planSchema(lines: 3)), as: UTF8.self)
    #expect(schema.contains("Exactly 3 lines"))
    #expect(schema.contains("Half-open frame range") && schema.contains("last end is 900"))
    #expect(schema.contains("same id in en and vi"))
}

@Test func planWithPerEditionScriptLineIDsIsRefusedWithClearReason() throws {
    var payload = try planPayload()
    var editions = try #require(payload["editions"] as? [[String: Any]])
    var script = try #require(editions[1]["script"] as? [[String: Any]])
    script[0]["id"] = UUID().uuidString
    editions[1]["script"] = script
    payload["editions"] = editions
    let stream = try envelope(.claude, payload: payload)
    let result = TextPlanning.decodePlan(fixtureTranscript(stream), operation: planOperation(.claude), context: planContext)
    #expect(result.failure == .invalidOutput(at: "$.editions[1].script[0].id", rule: "must match the EN edition's script line ID"))
}

@Test func planWithMatchingLineIDsForDifferentFactIDsIsRefusedAtTheFactField() throws {
    let price = ProductFact(id: UUID(), text: .init(en: "Price is low.", vi: "Giá thấp."))
    let weight = ProductFact(id: UUID(), text: .init(en: "Weight is light.", vi: "Trọng lượng nhẹ."))
    let context = ProviderPlanContext(episodeID: episodeID, canonRevisionID: canon,
                                      brief: ProductBrief(text: brief.text, productName: brief.productName,
                                                          facts: [price, weight]))
    let productLineID = UUID(), a = UUID(), b = UUID()
    func line(_ id: UUID, _ text: String, _ factID: UUID?) -> [String: Any] {
        ["id": id.uuidString, "text": text, "factID": factID.map { $0.uuidString as Any } ?? NSNull()]
    }
    var payload = try planPayload()
    var editions = try #require(payload["editions"] as? [[String: Any]])
    editions[0]["script"] = [line(productLineID, brief.productName, nil),
                             line(a, price.text.en, price.id), line(b, weight.text.en, weight.id)]
    editions[1]["script"] = [line(productLineID, brief.productName, nil),
                             line(a, weight.text.vi, weight.id), line(b, price.text.vi, price.id)]
    payload["editions"] = editions
    func decode(_ candidate: [String: Any]) throws -> Result<Episode, ProviderFailure> {
        TextPlanning.decodePlan(fixtureTranscript(try envelope(.claude, payload: candidate)),
                                operation: planOperation(.claude), context: context)
    }
    #expect(try decode(payload).failure == .invalidOutput(at: "$.editions[1].script[1].factID",
                                                          rule: "must match the EN edition's script line factID"))

    // The product-name line carries a nil fact ID in both editions; setting it only in VI is refused.
    var productMismatch = payload
    var mismatchEditions = try #require(productMismatch["editions"] as? [[String: Any]])
    var viScript = try #require(mismatchEditions[1]["script"] as? [[String: Any]])
    viScript[0]["factID"] = price.id.uuidString
    mismatchEditions[1]["script"] = viScript
    productMismatch["editions"] = mismatchEditions
    #expect(try decode(productMismatch).failure == .invalidOutput(at: "$.editions[1].script[0].factID",
                                                                  rule: "must match the EN edition's script line factID"))
}
