import Foundation
import StudioCore
import StudioProviders
import StudioMedia
import Testing
@testable import StudioProviders
@testable import StudioMedia
@testable import CamStudio

struct SceneTrialAttempt: Codable, Equatable, Sendable {
    let purpose: String
    let durationMs: Int
    let valid: Bool
    let refusalReasons: [String]
}

struct SceneTrialPromptResult: Codable, Equatable, Sendable {
    let index: Int
    let prompt: String
    let attempted: Bool
    let firstTryValid: Bool
    let withinCapValid: Bool
    let callsUsed: Int
    let durationsMs: [Int]
    let refusalReasons: [String]
    let attempts: [SceneTrialAttempt]
    let stopped: String?
}

struct SceneTrialEvidence: Codable, Equatable, Sendable {
    let style: String
    let route: String
    let promptSetDigest: String
    let prompts: Int
    let firstTryValid: Int
    let withinCapValid: Int
    let totalCalls: Int
    let stopped: String?
    let perPrompt: [SceneTrialPromptResult]

    static func make(style: String, route: String, promptSetDigest: String, prompts: [String],
                     completed: [Int: SceneTrialPromptResult], stopped: String?) -> SceneTrialEvidence {
        let results = prompts.indices.map { index in
            completed[index] ?? SceneTrialPromptResult(index: index + 1, prompt: prompts[index], attempted: false,
                                                       firstTryValid: false, withinCapValid: false, callsUsed: 0,
                                                       durationsMs: [], refusalReasons: [], attempts: [],
                                                       stopped: stopped)
        }
        return SceneTrialEvidence(style: style, route: route, promptSetDigest: promptSetDigest,
                                  prompts: prompts.count,
                                  firstTryValid: results.filter(\.firstTryValid).count,
                                  withinCapValid: results.filter(\.withinCapValid).count,
                                  totalCalls: results.reduce(0) { $0 + $1.callsUsed }, stopped: stopped,
                                  perPrompt: results)
    }

    static func notRun(style: String, route: String, promptSetDigest: String, prompts: [String],
                       stopped: String) -> SceneTrialEvidence {
        make(style: style, route: route, promptSetDigest: promptSetDigest, prompts: prompts,
             completed: [:], stopped: stopped)
    }

    func write(to url: URL) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct SceneTrialPromptFile: Equatable, Sendable {
    let lines: [String]
    let digest: String

    static func load(_ url: URL) throws -> SceneTrialPromptFile {
        let data = try Data(contentsOf: url)
        let lines = String(decoding: data, as: UTF8.self)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return SceneTrialPromptFile(lines: lines, digest: Asset.sha256(of: data))
    }
}

/// Runs one committed prompt set sequentially through `SceneAuthoring` and a fresh `ProviderBatchConsent`
/// per prompt (one draft plus up to two repair/revise follow-ups, cap 3). Every attempt is recorded.
enum SceneTrialRefusal: Error, Equatable, CustomStringConvertible, Sendable {
    case rangeOutsidePromptSet(ClosedRange<Int>, promptCount: Int)
    case mismatchedEvidence(String)

    var description: String {
        switch self {
        case let .rangeOutsidePromptSet(range, promptCount):
            return "batch range \(range.lowerBound)-\(range.upperBound) is outside 1-\(promptCount)"
        case let .mismatchedEvidence(path):
            return "existing evidence style, route or prompt-set digest does not match: \(path)"
        }
    }
}

struct SceneTrialRunner: Sendable {
    let style: StyleRelease.Style
    let route: ProviderRoute
    let identity: ProviderCLIIdentity
    let authorization: ProviderAuthorization
    let authoring: SceneAuthoring
    let prompts: [String]
    let promptSetDigest: String
    let output: URL
    let range: ClosedRange<Int>?
    let rerun: Bool
    let clock: ProcessClock

    init(style: StyleRelease.Style, route: ProviderRoute, identity: ProviderCLIIdentity,
         authorization: ProviderAuthorization, authoring: SceneAuthoring, prompts: [String],
         promptSetDigest: String, output: URL, range: ClosedRange<Int>? = nil, rerun: Bool = false,
         clock: ProcessClock = .live) {
        self.style = style
        self.route = route
        self.identity = identity
        self.authorization = authorization
        self.authoring = authoring
        self.prompts = prompts
        self.promptSetDigest = promptSetDigest
        self.output = output
        self.range = range
        self.rerun = rerun
        self.clock = clock
    }

    private static func inputs(for prompt: String) -> ScenePromptInputs {
        ScenePromptInputs(shotBrief: prompt, approvedFacts: [], characterNames: ["mika"],
                          permittedPoseExpressionIDs: ["idle", "sit", "walk", "carry", "point", "think",
                                                       "focused", "happy", "smile"])
    }

    private static func validationContext(for style: StyleRelease.Style) -> SceneValidationContext {
        let sceneStyle = SceneStyle(rawValue: style.rawValue) ?? .review
        let lineTexts = ["l1": LocalizedText(en: "Line one", vi: "Dòng một"),
                         "l2": LocalizedText(en: "Line two", vi: "Dòng hai"),
                         "l3": LocalizedText(en: "Line three", vi: "Dòng ba"),
                         "l4": LocalizedText(en: "Line four", vi: "Dòng bốn")]
        let factTexts = ["f1": LocalizedText(en: "Fact one", vi: "Ý một"),
                         "f2": LocalizedText(en: "Fact two", vi: "Ý hai"),
                         "f3": LocalizedText(en: "Fact three", vi: "Ý ba"),
                         "f4": LocalizedText(en: "Fact four", vi: "Ý bốn"),
                         "f5": LocalizedText(en: "Fact five", vi: "Ý năm"),
                         "f6": LocalizedText(en: "Fact six", vi: "Ý sáu"),
                         "f7": LocalizedText(en: "Fact seven", vi: "Ý bảy"),
                         "f8": LocalizedText(en: "Fact eight", vi: "Ý tám")]
        let character = SceneValidationContext.CharacterChoices(
            poses: ["idle", "sit", "walk", "carry", "point", "think"],
            expressions: ["focused", "happy", "smile"])
        return SceneValidationContext(lines: Array(lineTexts.keys.sorted()), facts: Array(factTexts.keys.sorted()),
                                      characters: ["mika": character], assets: [:],
                                      releasedStyles: [sceneStyle], productName: nil,
                                      lineTexts: lineTexts, factTexts: factTexts)
    }

    private static func lintInput() -> SceneLint.Input {
        let lineTexts = ["l1": LocalizedText(en: "Line one", vi: "Dòng một"),
                         "l2": LocalizedText(en: "Line two", vi: "Dòng hai"),
                         "l3": LocalizedText(en: "Line three", vi: "Dòng ba"),
                         "l4": LocalizedText(en: "Line four", vi: "Dòng bốn")]
        let factTexts = ["f1": LocalizedText(en: "Fact one", vi: "Ý một"),
                         "f2": LocalizedText(en: "Fact two", vi: "Ý hai"),
                         "f3": LocalizedText(en: "Fact three", vi: "Ý ba"),
                         "f4": LocalizedText(en: "Fact four", vi: "Ý bốn"),
                         "f5": LocalizedText(en: "Fact five", vi: "Ý năm"),
                         "f6": LocalizedText(en: "Fact six", vi: "Ý sáu"),
                         "f7": LocalizedText(en: "Fact seven", vi: "Ý bảy"),
                         "f8": LocalizedText(en: "Fact eight", vi: "Ý tám")]
        return SceneLint.Input(productName: LocalizedText(en: "Product", vi: "Sản phẩm"),
                               lines: lineTexts, facts: factTexts)
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let components = duration.components
        return Int((Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15).rounded())
    }

    static func failureDescription(_ failure: ProviderFailure) -> String {
        switch failure {
        case let .invalidOutput(reason):
            return reason.map { "invalidOutput:\($0.path):\($0.rule)" } ?? "invalidOutput"
        case let .invalidShotRanges(diagnostic), let .wrongScriptLineCount(diagnostic):
            return "\(diagnostic.path):\(diagnostic.rule)"
        default:
            return String(describing: failure)
        }
    }

    /// Cancel and quota failures (plus auth, uncertain and busy failures) end the whole trial.
    /// A timeout ends only its prompt request: the authoring contract forbids retrying it automatically,
    /// not continuing with a later independent prompt under the same approved call cap.
    static func stopReason(for failure: ProviderFailure) -> String? {
        switch failure {
        case .cancelled: "cancelled"
        case .quotaBlocked: "quotaBlocked"
        case .timeout: nil
        case .unknownCompletion: "unknownCompletion"
        case .ownershipUncertain: "ownershipUncertain"
        case .busy: "busy"
        case .denied: "denied"
        case .notCleared: "notCleared"
        case .providerUnavailable: "providerUnavailable"
        case .missing: "missing"
        case .unsupported: "unsupported"
        case .signInNeeded: "signInNeeded"
        case .refused, .invalidOutput, .invalidShotRanges, .wrongScriptLineCount: nil
        }
    }

    private enum NextCall {
        case draft
        case repair(report: ValidationReport)
        case revise(findings: [SceneFollowUpFinding])
    }

    private func runPrompt(index: Int, prompt text: String, context: SceneValidationContext,
                           lintInput: SceneLint.Input) async -> (SceneTrialPromptResult, String?) {
        let baseID = UUID()
        let promptContext = ScenePromptContext(style: SceneStyle(rawValue: style.rawValue) ?? .review,
                                               inputs: Self.inputs(for: text))
        guard let descriptor = SceneBatchDescriptor(baseRevisionID: baseID, route: route,
                                                    promptContext: promptContext, identity: identity,
                                                    callCap: 3, validFor: .seconds(900)) else {
            let result = SceneTrialPromptResult(index: index, prompt: text, attempted: false, firstTryValid: false,
                                                withinCapValid: false, callsUsed: 0, durationsMs: [],
                                                refusalReasons: ["batch descriptor refused"], attempts: [],
                                                stopped: nil)
            return (result, nil)
        }
        let batch = ProviderBatchConsent(approving: descriptor)
        let draftOperation = descriptor.draftOperation
        var attempts: [SceneTrialAttempt] = []
        var durations: [Int] = []
        var refusalReasons: [String] = []
        var firstTryValid = false
        var withinCapValid = false
        var next: NextCall = .draft
        var stopReason: String?

        func result(stopped: String?) -> SceneTrialPromptResult {
            SceneTrialPromptResult(index: index, prompt: text, attempted: !attempts.isEmpty,
                                   firstTryValid: firstTryValid, withinCapValid: withinCapValid,
                                   callsUsed: batch.callsUsed, durationsMs: durations,
                                   refusalReasons: refusalReasons, attempts: attempts, stopped: stopped)
        }

        for callIndex in 0..<3 {
            let purpose: ProviderPurpose
            let operation: ProviderOperation
            switch next {
            case .draft:
                purpose = .sceneDraft
                operation = draftOperation
            case let .repair(report):
                guard let repair = batch.repairOperation(report: report) else {
                    return (result(stopped: nil), nil)
                }
                purpose = .sceneRepair
                operation = repair
            case let .revise(findings):
                guard let revise = batch.reviseOperation(findings: findings) else {
                    return (result(stopped: nil), nil)
                }
                purpose = .sceneRevise
                operation = revise
            }

            let started = clock.now()
            let outcome: Result<SceneV1, ProviderFailure>
            switch purpose {
            case .sceneDraft:
                outcome = await authoring.sceneDraft(operation, batch: batch, authorization: authorization)
            case .sceneRepair:
                outcome = await authoring.sceneRepair(operation, batch: batch, authorization: authorization)
            case .sceneRevise:
                outcome = await authoring.sceneRevise(operation, batch: batch, authorization: authorization)
            default:
                outcome = .failure(.denied)
            }
            let elapsed = started.duration(to: clock.now())
            let duration = Self.milliseconds(elapsed)
            durations.append(duration)

            switch outcome {
            case let .success(scene):
                var report = SceneValidator.validate(scene, context: context)
                if report.isPass && !SceneCost.estimate(scene).withinBudget {
                    report = ValidationReport(issues: report.issues + [
                        ValidationReport.Issue(reason: .costOverBudget, path: "$")
                    ])
                }
                if report.isPass {
                    if callIndex == 0 { firstTryValid = true }
                    withinCapValid = true
                    attempts.append(SceneTrialAttempt(purpose: purposeName(purpose), durationMs: duration,
                                                      valid: true, refusalReasons: []))
                    let findings = SceneLint.findings(in: scene, input: lintInput).map {
                        SceneFollowUpFinding(kind: $0.kind, nodeID: $0.nodeID)
                    }
                    if findings.isEmpty || batch.callsRemaining == 0 {
                        return (result(stopped: nil), nil)
                    }
                    next = .revise(findings: findings)
                } else {
                    let reasons = report.issues.map(\.reason.rawValue)
                    refusalReasons.append(contentsOf: reasons)
                    attempts.append(SceneTrialAttempt(purpose: purposeName(purpose), durationMs: duration,
                                                      valid: false, refusalReasons: reasons))
                    if batch.callsRemaining == 0 { return (result(stopped: nil), nil) }
                    next = .repair(report: report)
                }
            case let .failure(failure):
                let reason = Self.failureDescription(failure)
                refusalReasons.append(reason)
                attempts.append(SceneTrialAttempt(purpose: purposeName(purpose), durationMs: duration,
                                                  valid: false, refusalReasons: [reason]))
                if let stop = Self.stopReason(for: failure) {
                    stopReason = stop
                    return (result(stopped: stop), stop)
                }
                if case .timeout = failure {
                    return (result(stopped: "timeout"), nil)
                }
                if batch.callsRemaining == 0 || callIndex >= 2 { return (result(stopped: nil), nil) }
                if case let .invalidOutput(diagnostic) = failure {
                    let mapped = diagnostic.flatMap { SceneRefusalReason(rawValue: $0.rule) }
                    let report = ValidationReport(issues: [
                        .init(reason: mapped ?? .unknownKey,
                              path: diagnostic?.path ?? "$", limit: nil)
                    ])
                    next = .repair(report: report)
                } else {
                    return (result(stopped: nil), nil)
                }
            }
        }
        return (result(stopped: stopReason), stopReason)
    }

    private func purposeName(_ purpose: ProviderPurpose) -> String {
        switch purpose {
        case .sceneDraft: "sceneDraft"
        case .sceneRepair: "sceneRepair"
        case .sceneRevise: "sceneRevise"
        case .sceneQualification: "sceneQualification"
        default: "other"
        }
    }

    func run() async throws -> SceneTrialEvidence {
        let context = Self.validationContext(for: style)
        let lintInput = Self.lintInput()
        var completed: [Int: SceneTrialPromptResult] = [:]
        var stop: String?
        var indices = Array(prompts.indices.map { $0 + 1 })
        if let range {
            guard range.lowerBound >= 1, range.upperBound <= prompts.count else {
                throw SceneTrialRefusal.rangeOutsidePromptSet(range, promptCount: prompts.count)
            }
            indices = Array(range)
            if FileManager.default.fileExists(atPath: output.path) {
                let existing = try JSONDecoder().decode(SceneTrialEvidence.self,
                                                       from: try Data(contentsOf: output))
                guard existing.style == style.rawValue, existing.route == route.provider.rawValue,
                      existing.promptSetDigest == promptSetDigest, existing.prompts == prompts.count,
                      existing.perPrompt.count == prompts.count else {
                    throw SceneTrialRefusal.mismatchedEvidence(output.path)
                }
                for item in existing.perPrompt {
                    let slot = item.index - 1
                    guard slot >= 0, slot < prompts.count, item.prompt == prompts[slot] else {
                        throw SceneTrialRefusal.mismatchedEvidence(output.path)
                    }
                    if !range.contains(item.index) || (!rerun && item.attempted) {
                        completed[slot] = item
                    }
                }
                if !rerun {
                    let attempted = Set(existing.perPrompt.filter { range.contains($0.index) && $0.attempted }.map(\.index))
                    indices = indices.filter { !attempted.contains($0) }
                }
            }
        }
        try SceneTrialEvidence.make(style: style.rawValue, route: route.provider.rawValue,
                                    promptSetDigest: promptSetDigest, prompts: prompts,
                                    completed: completed, stopped: nil).write(to: output)
        for index in indices {
            let prompt = prompts[index - 1]
            let (result, stopReason) = await runPrompt(index: index, prompt: prompt, context: context,
                                                      lintInput: lintInput)
            completed[index - 1] = result
            let evidence = SceneTrialEvidence.make(style: style.rawValue, route: route.provider.rawValue,
                                                   promptSetDigest: promptSetDigest, prompts: prompts,
                                                   completed: completed, stopped: stopReason)
            try evidence.write(to: output)
            if let stopReason {
                stop = stopReason
                break
            }
        }
        let evidence = SceneTrialEvidence.make(style: style.rawValue, route: route.provider.rawValue,
                                               promptSetDigest: promptSetDigest, prompts: prompts,
                                               completed: completed, stopped: stop)
        try evidence.write(to: output)
        return evidence
    }
}

private final class TrialProcessClock: @unchecked Sendable {
    private let lock = NSLock()
    private let base = SuspendingClock.now
    private var offset: Duration = .zero

    var clock: ProcessClock {
        ProcessClock(now: { [self] in lock.withLock { base.advanced(by: offset) } })
    }

    func advance(by duration: Duration) { lock.withLock { offset += duration } }
}

private final class TrialSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var signaled = false

    var isSignaled: Bool { lock.withLock { signaled } }
    func signal() { lock.withLock { signaled = true } }
}

@Suite("Scene trials (T073)")
struct SceneTrialTests {
    private final class Sandbox {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "CamStudioSceneTrial-\(UUID())",
                                                                    directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func path(_ name: String) -> URL { root.appending(path: name) }

        func writeScript(_ name: String, _ body: String) throws -> URL {
            let url = path(name)
            try Data(body.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }

        func configure(route: ProviderRoute, child: URL, version: String = "0.179.0",
                       timeout: Duration? = nil, clock: ProcessClock = .live) throws
            -> (authoring: SceneAuthoring, identity: ProviderCLIIdentity, authorization: ProviderAuthorization) {
            let inspected = try #require(ExecutableIdentity.inspect(child))
            let process = ProviderProcess(storage: root, clock: clock)
            let store = RuntimeQualificationStore(storage: root)
            let installation = RuntimeInstallation(executable: inspected, version: version, native: nil)
            #expect(store.record(installation, for: route))
            let identity = ProviderCLIIdentity(executable: inspected, version: version)
            let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                      paidFallbackDisabled: true, cliIdentity: identity)
            let authoring = SceneAuthoring(process: process, testExecutable: inspected, version: version,
                                           timeout: timeout)
            return (authoring, identity, authorization)
        }
    }

    private enum SceneFixture {
        static func clean(style: SceneStyle) -> SceneV1 {
            SceneV1(style: style,
                    palette: ["#101010", "#F5F5F5"],
                    background: .init(top: "#101010", bottom: "#202020"),
                    lowres: style == .pixel ? [108, 192] : nil,
                    nodes: [
                        SceneNode(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                        SceneNode(id: "card", kind: .rect, x: 0.2, y: 0.2, w: 0.6, h: 0.3, fill: "p1"),
                    ])
        }

        static func invalidNodeID(style: SceneStyle) -> SceneV1 {
            SceneV1(style: style,
                    palette: ["#101010", "#F5F5F5"],
                    background: .init(top: "#101010", bottom: "#202020"),
                    lowres: style == .pixel ? [108, 192] : nil,
                    nodes: [
                        SceneNode(id: "BAD", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                    ])
        }

        static func lintFinding(style: SceneStyle) -> SceneV1 {
            SceneV1(style: style,
                    palette: ["#FFFFFF", "#F0F0F0"],
                    background: .init(top: "#FFFFFF", bottom: "#FFFFFF"),
                    lowres: style == .pixel ? [108, 192] : nil,
                    nodes: [
                        SceneNode(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                        SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .productName, size: 0.06,
                                  color: "p1", align: .center, weight: .regular),
                    ])
        }
    }

    private static func codexEnvelope(_ text: String) throws -> String {
        func record(_ fields: [String: Any]) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: fields,
                                                  options: [.sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self) + "\n"
        }
        return try record(["type": "thread.started", "thread_id": "fixture"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": text]])
            + record(["type": "turn.completed",
                      "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    }

    private static func replyFile(_ url: URL, scene: SceneV1) throws {
        let text = String(decoding: scene.canonicalBytes, as: UTF8.self)
        try Data(try codexEnvelope(text).utf8).write(to: url)
    }

    private func makeFakeChild(_ sandbox: Sandbox, name: String, scene: SceneV1,
                               log: URL? = nil, count: URL? = nil) throws -> URL {
        let reply = sandbox.path("\(name)-reply.jsonl")
        try Self.replyFile(reply, scene: scene)
        let logCommand = log.map { "printf '%s\\n' \"$prompt\" >> '\($0.path)'" } ?? ":"
        let countCommand = count.map { "printf 'x\\n' >> '\($0.path)'" } ?? ":"
        return try sandbox.writeScript(name, """
            #!/bin/sh
            prompt=$(/bin/cat)
            \(countCommand)
            \(logCommand)
            /bin/cat '\(reply.path)'
            """)
    }

    @Test("runs prompts one at a time through the real draft path and records evidence")
    func runsPromptsAndRecordsEvidence() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let child = try makeFakeChild(sandbox, name: "fake-cli", scene: SceneFixture.clean(style: .pixel),
                                      count: count)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("pixel-codex.json")
        let runner = SceneTrialRunner(style: .pixel, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["prompt one", "prompt two"], promptSetDigest: "fixture-digest",
                                      output: output)
        let evidence = try await runner.run()
        #expect(evidence.prompts == 2 && evidence.perPrompt.count == 2)
        #expect(evidence.firstTryValid == 2 && evidence.withinCapValid == 2 && evidence.totalCalls == 2)
        #expect(evidence.stopped == nil)
        #expect(evidence.perPrompt.map(\.attempted) == [true, true])
        #expect(evidence.perPrompt.map(\.callsUsed) == [1, 1])
        #expect(evidence.perPrompt.allSatisfy { $0.attempts.first?.purpose == "sceneDraft" })
        #expect(evidence.perPrompt[0].prompt == "prompt one" && evidence.perPrompt[1].prompt == "prompt two")
        let countText = try String(contentsOf: count, encoding: .utf8)
        #expect(countText.split(separator: "\n").count == 2)
        let decoded = try JSONDecoder().decode(SceneTrialEvidence.self, from: Data(contentsOf: output))
        #expect(decoded == evidence)
    }

    @Test("a validation refusal triggers sceneRepair with the report and counts as within-cap valid")
    func validationRefusalUsesRepairPath() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let log = sandbox.path("prompts.log")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let invalidReply = sandbox.path("invalid.jsonl")
        try Self.replyFile(invalidReply, scene: SceneFixture.invalidNodeID(style: .review))
        let cleanReply = sandbox.path("clean.jsonl")
        try Self.replyFile(cleanReply, scene: SceneFixture.clean(style: .review))
        let child = try sandbox.writeScript("fake-cli", """
            #!/bin/sh
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(count.path)'
            printf '%s\\n' "$prompt" >> '\(log.path)'
            case "$prompt" in
              *"Repair the previous scene"*) /bin/cat '\(cleanReply.path)' ;;
              *) /bin/cat '\(invalidReply.path)' ;;
            esac
            """)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("evidence.json")
        let runner = SceneTrialRunner(style: .review, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["repair prompt"], promptSetDigest: "fixture-digest",
                                      output: output)
        let evidence = try await runner.run()
        let prompt = try #require(evidence.perPrompt.first)
        #expect(!prompt.firstTryValid && prompt.withinCapValid && prompt.callsUsed == 2)
        #expect(prompt.attempts.map(\.purpose) == ["sceneDraft", "sceneRepair"])
        #expect(prompt.attempts[0].valid == false && prompt.attempts[1].valid == true)
        #expect(prompt.refusalReasons.contains("outOfRange"))
        #expect(evidence.firstTryValid == 0 && evidence.withinCapValid == 1)
        let logText = try String(contentsOf: log, encoding: .utf8)
        #expect(logText.contains("Repair the previous scene"))
        #expect(logText.contains(#""reason":"outOfRange""#))
        #expect(logText.contains(#""paths":["$.nodes[0].id"]"#))
        #expect(logText.contains(#""allowed":"unique id, 1..32 ASCII characters: a-z, 0-9, _ or -""#))
        let countText = try String(contentsOf: count, encoding: .utf8)
        #expect(countText.split(separator: "\n").count == 2)
    }

    @Test("a valid scene with lint findings triggers sceneRevise while staying first-try valid")
    func lintFindingsUseRevisePath() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let log = sandbox.path("prompts.log")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let lintReply = sandbox.path("lint.jsonl")
        try Self.replyFile(lintReply, scene: SceneFixture.lintFinding(style: .review))
        let cleanReply = sandbox.path("clean.jsonl")
        try Self.replyFile(cleanReply, scene: SceneFixture.clean(style: .review))
        let child = try sandbox.writeScript("fake-cli", """
            #!/bin/sh
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(count.path)'
            printf '%s\\n' "$prompt" >> '\(log.path)'
            case "$prompt" in
              *"Revise the previous scene"*) /bin/cat '\(cleanReply.path)' ;;
              *) /bin/cat '\(lintReply.path)' ;;
            esac
            """)
        let configured = try sandbox.configure(route: route, child: child)
        let runner = SceneTrialRunner(style: .review, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["revise prompt"], promptSetDigest: "fixture-digest",
                                      output: sandbox.path("evidence.json"))
        let evidence = try await runner.run()
        let prompt = try #require(evidence.perPrompt.first)
        #expect(prompt.firstTryValid && prompt.withinCapValid && prompt.callsUsed == 2)
        #expect(prompt.attempts.map(\.purpose) == ["sceneDraft", "sceneRevise"])
        #expect(evidence.firstTryValid == 1 && evidence.withinCapValid == 1)
        #expect(try String(contentsOf: log, encoding: .utf8).contains("Revise the previous scene"))
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 2)
    }

    @Test("follow-ups share the three-call batch cap and never exceed it")
    func followUpsShareThreeCallCap() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let invalidReply = sandbox.path("invalid.jsonl")
        try Self.replyFile(invalidReply, scene: SceneFixture.invalidNodeID(style: .review))
        let child = try sandbox.writeScript("fake-cli", """
            #!/bin/sh
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(count.path)'
            /bin/cat '\(invalidReply.path)'
            """)
        let configured = try sandbox.configure(route: route, child: child)
        let runner = SceneTrialRunner(style: .review, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["always invalid"], promptSetDigest: "fixture-digest",
                                      output: sandbox.path("evidence.json"))
        let evidence = try await runner.run()
        let prompt = try #require(evidence.perPrompt.first)
        #expect(prompt.callsUsed == 3 && prompt.attempts.count == 3)
        #expect(prompt.attempts.map(\.purpose) == ["sceneDraft", "sceneRepair", "sceneRepair"])
        #expect(!prompt.firstTryValid && !prompt.withinCapValid)
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 3)
    }

    @Test("a quota error stops the trial immediately and leaves later prompts unattempted")
    func quotaErrorStopsTrialAndRecordsAttempts() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let quota = try JSONSerialization.data(withJSONObject: ["type": "error", "message": "quota",
                                                                 "code": "insufficient_quota"],
                                               options: [.sortedKeys])
        let child = try sandbox.writeScript("fake-cli", """
            #!/bin/sh
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(count.path)'
            printf '%s\\n' '\(String(decoding: quota, as: UTF8.self))'
            """)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("evidence.json")
        let runner = SceneTrialRunner(style: .review, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["first", "second", "third"], promptSetDigest: "fixture-digest",
                                      output: output)
        let evidence = try await runner.run()
        #expect(evidence.stopped == "quotaBlocked")
        #expect(evidence.perPrompt.count == 3)
        #expect(evidence.perPrompt[0].attempted && evidence.perPrompt[0].callsUsed == 1)
        #expect(evidence.perPrompt[0].refusalReasons.contains("quotaBlocked"))
        #expect(!evidence.perPrompt[1].attempted && evidence.perPrompt[1].callsUsed == 0)
        #expect(!evidence.perPrompt[2].attempted && evidence.perPrompt[2].callsUsed == 0)
        #expect(evidence.firstTryValid == 0 && evidence.withinCapValid == 0 && evidence.totalCalls == 1)
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 1)
        #expect(try JSONDecoder().decode(SceneTrialEvidence.self, from: Data(contentsOf: output)) == evidence)
    }

    @Test("a timeout is recorded on its prompt and the next prompt still runs")
    func timeoutContinuesWithNextPrompt() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let slowStarted = sandbox.path("slow-started")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let reply = sandbox.path("clean.jsonl")
        try Self.replyFile(reply, scene: SceneFixture.clean(style: .pixel))
        let child = try sandbox.writeScript("fake-cli", """
            #!/bin/sh
            prompt=$(/bin/cat)
            printf 'x\\n' >> '\(count.path)'
            case "$prompt" in
              *slow*) : > '\(slowStarted.path)'; /bin/sleep 30 ;;
              *) /bin/cat '\(reply.path)' ;;
            esac
            """)
        let clock = TrialProcessClock()
        let configured = try sandbox.configure(route: route, child: child, timeout: .milliseconds(500),
                                               clock: clock.clock)
        let output = sandbox.path("evidence.json")
        let runner = SceneTrialRunner(style: .pixel, route: route, identity: configured.identity,
                                      authorization: configured.authorization, authoring: configured.authoring,
                                      prompts: ["slow prompt", "fast prompt"], promptSetDigest: "fixture-digest",
                                      output: output, clock: clock.clock)
        let finished = TrialSignal()
        let invocation = Task {
            defer { finished.signal() }
            return try await runner.run()
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !FileManager.default.fileExists(atPath: slowStarted.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(FileManager.default.fileExists(atPath: slowStarted.path))
        #expect(!finished.isSignaled)
        clock.advance(by: .milliseconds(500))
        let evidence = try await invocation.value
        #expect(evidence.stopped == nil)
        #expect(evidence.firstTryValid == 1 && evidence.withinCapValid == 1 && evidence.totalCalls == 2)
        let slow = try #require(evidence.perPrompt.first)
        #expect(slow.attempted && slow.callsUsed == 1 && slow.stopped == "timeout")
        #expect(slow.refusalReasons == ["timeout"])
        #expect(slow.attempts.map(\.purpose) == ["sceneDraft"])
        #expect(slow.durationsMs == [500])
        let fast = try #require(evidence.perPrompt.last)
        #expect(fast.attempted && fast.firstTryValid && fast.withinCapValid && fast.callsUsed == 1)
        #expect(fast.durationsMs == [0])
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 2)
        #expect(try JSONDecoder().decode(SceneTrialEvidence.self, from: Data(contentsOf: output)) == evidence)
    }

    @Test("cancel and quota failures are trial-stopping while prompt refusals are not")
    func stopReasonClassification() {
        #expect(SceneTrialRunner.stopReason(for: .cancelled) == "cancelled")
        #expect(SceneTrialRunner.stopReason(for: .quotaBlocked) == "quotaBlocked")
        #expect(SceneTrialRunner.stopReason(for: .timeout) == nil)
        #expect(SceneTrialRunner.stopReason(for: .refused) == nil)
        #expect(SceneTrialRunner.stopReason(for: .invalidOutput) == nil)
    }

    @Test("scene-trial.sh shows the total call count and declines without running anything")
    func scriptShowsTotalAndRequiresApproval() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let fake = try sandbox.writeScript("fake-cli", "#!/bin/sh\nprintf 'x\\n' >> '\(count.path)'\n")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [root.appending(path: "scripts/scene-trial.sh").path, "pixel", "codex"]
        var environment = ProcessInfo.processInfo.environment
        environment["CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD"] = fake.path
        environment["CAMSTUDIO_SCENE_TRIAL_OUTPUT"] = sandbox.path("trial.json").path
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        let error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data("no\n".utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            + String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus != 0)
        #expect(text.contains("Total call count: up to 60 calls"))
        #expect(text.contains("Not approved. No provider calls were made."))
        #expect(!FileManager.default.fileExists(atPath: count.path))
        #expect(!FileManager.default.fileExists(atPath: sandbox.path("trial.json").path))
    }

    @Test("scene-trial.sh --batch shows the batch prompt count and 15-call cap")
    func scriptBatchShowsCountAndRequiresApproval() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let fake = try sandbox.writeScript("fake-cli", "#!/bin/sh\nprintf 'x\\n' >> '\(count.path)'\n")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [root.appending(path: "scripts/scene-trial.sh").path,
                             "pixel", "codex", "--batch", "2"]
        var environment = ProcessInfo.processInfo.environment
        environment["CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD"] = fake.path
        environment["CAMSTUDIO_SCENE_TRIAL_OUTPUT"] = sandbox.path("trial.json").path
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        let error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data("no\n".utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            + String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus != 0)
        #expect(text.contains("Batch 2: prompts 6-10"))
        #expect(text.contains("Batch prompt count: 5"))
        #expect(text.contains("Total call count: up to 15 calls"))
        #expect(text.contains("Not approved. No provider calls were made."))
        #expect(!FileManager.default.fileExists(atPath: count.path))
        #expect(!FileManager.default.fileExists(atPath: sandbox.path("trial.json").path))
    }

    @Test("scene-trial.sh --batch counts only unattempted prompts and --rerun counts the whole range")
    func scriptBatchCountsUnattemptedPrompts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sandbox = try Sandbox()
        let evidence = sandbox.path("trial.json")
        let childCount = sandbox.path("calls")
        let fake = try sandbox.writeScript("fake-cli", "#!/bin/sh\nprintf 'x\\n' >> '\(childCount.path)'\n")
        let promptFile = try SceneTrialPromptFile.load(
            root.appending(path: "scripts/scene-trial/prompts/pixel.txt"))

        func writeEvidence(attempted: (Int) -> Bool) throws {
            let entries: [[String: Any]] = promptFile.lines.indices.map { offset in
                ["index": offset + 1, "prompt": promptFile.lines[offset], "attempted": attempted(offset + 1),
                 "firstTryValid": false, "withinCapValid": false, "callsUsed": 0, "durationsMs": [],
                 "refusalReasons": [], "attempts": []]
            }
            let payload: [String: Any] = ["style": "pixel", "route": "codex",
                                          "promptSetDigest": promptFile.digest,
                                          "prompts": promptFile.lines.count, "firstTryValid": 0,
                                          "withinCapValid": 0, "totalCalls": 0, "perPrompt": entries]
            try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: evidence)
        }

        func run(_ extra: [String], input: String? = "no\n") throws -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = [root.appending(path: "scripts/scene-trial.sh").path, "pixel", "codex",
                                 "--batch", "2"] + extra
            var environment = ProcessInfo.processInfo.environment
            environment["CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD"] = fake.path
            environment["CAMSTUDIO_SCENE_TRIAL_OUTPUT"] = evidence.path
            process.environment = environment
            let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            let text = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                + String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (process.terminationStatus, text)
        }

        try writeEvidence { $0 <= 6 || $0 >= 10 }
        let (declined, text) = try run([])
        #expect(declined != 0)
        #expect(text.contains("Batch 2: prompts 6-10"))
        #expect(text.contains("Batch prompt count: 3"))
        #expect(text.contains("Total call count: up to 9 calls"))
        #expect(text.contains("Not approved. No provider calls were made."))
        let (rerunDeclined, rerunText) = try run(["--rerun"])
        #expect(rerunDeclined != 0)
        #expect(rerunText.contains("Batch prompt count: 5"))
        #expect(rerunText.contains("Total call count: up to 15 calls"))
        #expect(!FileManager.default.fileExists(atPath: childCount.path))

        try writeEvidence { _ in true }
        let (nothing, nothingText) = try run([], input: nil)
        #expect(nothing == 0, "\(nothingText)")
        #expect(nothingText.contains("Batch prompt count: 0"))
        #expect(nothingText.contains("Total call count: up to 0 calls"))
        #expect(nothingText.contains("Nothing to run; no provider calls were made."))
        #expect(!FileManager.default.fileExists(atPath: childCount.path))
    }

    @Test("scene-trial.sh --batch refuses mismatched or malformed evidence even when all prompts are attempted")
    func scriptBatchRefusesInvalidExistingEvidence() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sandbox = try Sandbox()
        let evidence = sandbox.path("trial.json")
        let childCount = sandbox.path("calls")
        let fake = try sandbox.writeScript("fake-cli", "#!/bin/sh\nprintf 'x\\n' >> '\(childCount.path)'\n")
        let promptFile = try SceneTrialPromptFile.load(
            root.appending(path: "scripts/scene-trial/prompts/pixel.txt"))

        func basePayload() -> [String: Any] {
            let entries: [[String: Any]] = promptFile.lines.indices.map { offset in
                ["index": offset + 1, "prompt": promptFile.lines[offset], "attempted": true,
                 "firstTryValid": true, "withinCapValid": true, "callsUsed": 1, "durationsMs": [1],
                 "refusalReasons": [], "attempts": []]
            }
            return ["style": "pixel", "route": "codex", "promptSetDigest": promptFile.digest,
                    "prompts": promptFile.lines.count, "firstTryValid": promptFile.lines.count,
                    "withinCapValid": promptFile.lines.count, "totalCalls": promptFile.lines.count,
                    "perPrompt": entries]
        }

        func run(payload: [String: Any]? = nil, raw: Data? = nil) throws -> (Int32, String) {
            let data: Data
            if let raw {
                data = raw
            } else {
                data = try JSONSerialization.data(withJSONObject: payload!, options: [.sortedKeys])
            }
            try data.write(to: evidence)
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = [root.appending(path: "scripts/scene-trial.sh").path,
                                 "pixel", "codex", "--batch", "1"]
            var environment = ProcessInfo.processInfo.environment
            environment["CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD"] = fake.path
            environment["CAMSTUDIO_SCENE_TRIAL_OUTPUT"] = evidence.path
            process.environment = environment
            let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            try stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            let text = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                + String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (process.terminationStatus, text)
        }

        let (validStatus, validText) = try run(payload: basePayload())
        #expect(validStatus == 0, "\(validText)")
        #expect(validText.contains("Batch prompt count: 0"))
        #expect(validText.contains("Nothing to run; no provider calls were made."))

        var cases: [(label: String, payload: [String: Any], expected: String)] = []
        var styleMismatch = basePayload()
        styleMismatch["style"] = "flat"
        cases.append(("style mismatch", styleMismatch, "style"))
        var routeMismatch = basePayload()
        routeMismatch["route"] = "claude"
        cases.append(("route mismatch", routeMismatch, "route"))
        var digestMismatch = basePayload()
        digestMismatch["promptSetDigest"] = "stale-old-digest"
        cases.append(("digest mismatch", digestMismatch, "promptSetDigest"))
        var promptMismatch = basePayload()
        var entries = promptMismatch["perPrompt"] as! [[String: Any]]
        entries[0]["prompt"] = "wrong prompt"
        promptMismatch["perPrompt"] = entries
        cases.append(("prompt mismatch", promptMismatch, "prompt"))
        var duplicateIndex = basePayload()
        entries = duplicateIndex["perPrompt"] as! [[String: Any]]
        entries[19]["index"] = 1
        duplicateIndex["perPrompt"] = entries
        cases.append(("duplicate index", duplicateIndex, "duplicate"))
        var outOfRange = basePayload()
        entries = outOfRange["perPrompt"] as! [[String: Any]]
        entries[19]["index"] = promptFile.lines.count + 1
        outOfRange["perPrompt"] = entries
        cases.append(("out-of-range index", outOfRange, "out-of-range"))
        var missingIndex = basePayload()
        entries = missingIndex["perPrompt"] as! [[String: Any]]
        entries.removeLast()
        missingIndex["prompts"] = entries.count
        missingIndex["perPrompt"] = entries
        cases.append(("missing index", missingIndex, "prompt"))
        var malformedRecord = basePayload()
        entries = malformedRecord["perPrompt"] as! [[String: Any]]
        entries[0].removeValue(forKey: "callsUsed")
        malformedRecord["perPrompt"] = entries
        cases.append(("malformed record", malformedRecord, "callsUsed"))
        let counterexample: [String: Any] = [
            "style": "flat", "route": "claude", "promptSetDigest": "stale", "prompts": 20,
            "perPrompt": (1...5).map { ["index": $0, "prompt": "wrong", "attempted": true] as [String: Any] },
        ]
        cases.append(("review counterexample", counterexample, "existing evidence"))

        for item in cases {
            let (status, text) = try run(payload: item.payload)
            #expect(status != 0, "\(item.label): \(text)")
            #expect(text.contains(item.expected), "\(item.label): \(text)")
            #expect(!text.contains("Batch prompt count"), "\(item.label): \(text)")
            #expect(!text.contains("Nothing to run"), "\(item.label): \(text)")
            #expect(!FileManager.default.fileExists(atPath: childCount.path), "\(item.label)")
        }
        let (jsonStatus, jsonText) = try run(raw: Data("not json".utf8))
        #expect(jsonStatus != 0, "\(jsonText)")
        #expect(jsonText.contains("existing evidence"), "\(jsonText)")
        #expect(!FileManager.default.fileExists(atPath: childCount.path))
    }

    @Test("a batch skips attempted prompts and runs only the unattempted ones in its range")
    func batchRunsOnlyUnattemptedPrompts() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let child = try makeFakeChild(sandbox, name: "fake-cli", scene: SceneFixture.clean(style: .pixel), count: count)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("evidence.json")
        let prompts = (1...10).map { "prompt \($0)" }
        let attempted = SceneTrialPromptResult(index: 1, prompt: "prompt 1", attempted: true, firstTryValid: true,
                                               withinCapValid: true, callsUsed: 1, durationsMs: [1],
                                               refusalReasons: [], attempts: [], stopped: nil)
        let seed = SceneTrialEvidence.make(style: "pixel", route: "codex", promptSetDigest: "full-digest",
                                           prompts: prompts, completed: [0: attempted], stopped: nil)
        try seed.write(to: output)
        let evidence = try await SceneTrialRunner(style: .pixel, route: route, identity: configured.identity,
                                                  authorization: configured.authorization, authoring: configured.authoring,
                                                  prompts: prompts, promptSetDigest: "full-digest", output: output,
                                                  range: 1...5).run()
        #expect(evidence.perPrompt[0] == attempted)
        #expect(evidence.perPrompt.prefix(5).dropFirst().allSatisfy { $0.attempted && $0.firstTryValid })
        #expect(evidence.perPrompt.suffix(5).allSatisfy { !$0.attempted })
        #expect(evidence.totalCalls == 5 && evidence.firstTryValid == 5 && evidence.withinCapValid == 5)
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 4)
    }

    @Test("a batch runs only its range and merges into the existing evidence")
    func batchRangeMergesEvidence() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let child = try makeFakeChild(sandbox, name: "fake-cli", scene: SceneFixture.clean(style: .pixel),
                                      count: count)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("pixel-codex.json")
        let prompts = (1...10).map { "prompt \($0)" }
        let first = try await SceneTrialRunner(style: .pixel, route: route, identity: configured.identity,
                                               authorization: configured.authorization, authoring: configured.authoring,
                                               prompts: prompts, promptSetDigest: "full-digest", output: output,
                                               range: 1...5).run()
        #expect(first.prompts == 10 && first.promptSetDigest == "full-digest")
        #expect(first.perPrompt.map(\.attempted) == Array(repeating: true, count: 5)
            + Array(repeating: false, count: 5))
        #expect(first.firstTryValid == 5 && first.withinCapValid == 5 && first.totalCalls == 5)
        let firstBatch = Array(first.perPrompt.prefix(5))
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 5)

        let second = try await SceneTrialRunner(style: .pixel, route: route, identity: configured.identity,
                                                authorization: configured.authorization, authoring: configured.authoring,
                                                prompts: prompts, promptSetDigest: "full-digest", output: output,
                                                range: 6...10).run()
        #expect(Array(second.perPrompt.prefix(5)) == firstBatch)
        #expect(second.perPrompt.allSatisfy { $0.attempted })
        #expect(second.prompts == 10 && second.promptSetDigest == "full-digest")
        #expect(second.firstTryValid == 10 && second.withinCapValid == 10 && second.totalCalls == 10)
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 10)
        #expect(try JSONDecoder().decode(SceneTrialEvidence.self, from: Data(contentsOf: output)) == second)
    }

    @Test("batch merge keeps attempted prompts and refuses mismatched evidence")
    func batchMergeRefusals() async throws {
        let sandbox = try Sandbox()
        let count = sandbox.path("calls")
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let otherRoute = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let child = try makeFakeChild(sandbox, name: "fake-cli", scene: SceneFixture.clean(style: .pixel),
                                      count: count)
        let configured = try sandbox.configure(route: route, child: child)
        let output = sandbox.path("evidence.json")
        let prompts = (1...10).map { "prompt \($0)" }

        func runner(style: StyleRelease.Style = .pixel, route: ProviderRoute, digest: String = "full-digest",
                    range: ClosedRange<Int>, rerun: Bool = false) -> SceneTrialRunner {
            SceneTrialRunner(style: style, route: route, identity: configured.identity,
                             authorization: configured.authorization, authoring: configured.authoring,
                             prompts: prompts, promptSetDigest: digest, output: output, range: range, rerun: rerun)
        }

        _ = try await runner(route: route, range: 1...5).run()
        let callsAfterFirst = try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count
        #expect(callsAfterFirst == 5)

        let repeated = try await runner(route: route, range: 1...5).run()
        #expect(repeated.perPrompt.prefix(5).allSatisfy { $0.attempted })
        #expect(repeated.totalCalls == 5)
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 5)
        do {
            _ = try await runner(route: route, digest: "other-digest", range: 6...10).run()
            Issue.record("digest mismatch should be refused")
        } catch let refusal as SceneTrialRefusal {
            #expect(refusal == .mismatchedEvidence(output.path))
        }
        do {
            _ = try await runner(style: .flat, route: route, range: 6...10).run()
            Issue.record("style mismatch should be refused")
        } catch let refusal as SceneTrialRefusal {
            #expect(refusal == .mismatchedEvidence(output.path))
        }
        do {
            _ = try await runner(route: otherRoute, range: 6...10).run()
            Issue.record("route mismatch should be refused")
        } catch let refusal as SceneTrialRefusal {
            #expect(refusal == .mismatchedEvidence(output.path))
        }
        let callsBeforeRerun = try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count
        #expect(callsBeforeRerun == callsAfterFirst)

        let rerun = try await runner(route: route, range: 1...5, rerun: true).run()
        #expect(rerun.totalCalls == 5 && rerun.perPrompt.prefix(5).allSatisfy { $0.attempted })
        #expect(rerun.perPrompt.suffix(5).allSatisfy { !$0.attempted })
        #expect(try String(contentsOf: count, encoding: .utf8).split(separator: "\n").count == 10)
    }
}

@Suite struct SceneTrialHarnessTests {
    private static func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "CamStudioSceneTrialHarness-\(UUID())",
                                                                   directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_SCENE_TRIAL_HARNESS"] == "1",
                   "Run via scripts/scene-trial.sh"))
    func runTrialFromEnvironment() async throws {
        let env = ProcessInfo.processInfo.environment
        let styleName = try #require(env["CAMSTUDIO_SCENE_TRIAL_STYLE"])
        let style = try #require(StyleRelease.Style(rawValue: styleName))
        let routeName = try #require(env["CAMSTUDIO_SCENE_TRIAL_ROUTE"])
        let vendor = try #require(ProviderVendor(rawValue: routeName))
        let route = try #require(ProviderRoute(provider: vendor, capability: .scene))
        let promptsURL = URL(fileURLWithPath: try #require(env["CAMSTUDIO_SCENE_TRIAL_PROMPTS"]))
        let outputURL = URL(fileURLWithPath: try #require(env["CAMSTUDIO_SCENE_TRIAL_OUTPUT"]))
        let promptFile = try SceneTrialPromptFile.load(promptsURL)
        let range: ClosedRange<Int>?
        if let rawRange = env["CAMSTUDIO_SCENE_TRIAL_RANGE"], !rawRange.isEmpty {
            let parts = rawRange.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let lower = Int(parts[0]), let upper = Int(parts[1]),
                  lower >= 1, lower <= upper else {
                throw SceneTrialHarnessFailure.invalidRange(rawRange)
            }
            range = lower...upper
        } else {
            range = nil
        }
        let rerun = env["CAMSTUDIO_SCENE_TRIAL_RERUN"] == "1"

        if let childPath = env["CAMSTUDIO_SCENE_TRIAL_FAKE_CHILD"], !childPath.isEmpty {
            let root = try Self.tempDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            guard let child = ExecutableIdentity.inspect(URL(filePath: childPath)) else {
                throw SceneTrialHarnessFailure.invalidFakeChild
            }
            let version = env["CAMSTUDIO_SCENE_TRIAL_FAKE_VERSION"] ?? vendor.reviewedVersion
            let process = ProviderProcess(storage: root)
            let store = RuntimeQualificationStore(storage: root)
            guard store.record(RuntimeInstallation(executable: child, version: version, native: nil), for: route) else {
                throw SceneTrialHarnessFailure.qualificationSetup
            }
            let identity = ProviderCLIIdentity(executable: child, version: version)
            let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                      paidFallbackDisabled: true, cliIdentity: identity)
            let authoring = SceneAuthoring(process: process, testExecutable: child, version: version)
            let runner = SceneTrialRunner(style: style, route: route, identity: identity,
                                          authorization: authorization, authoring: authoring,
                                          prompts: promptFile.lines, promptSetDigest: promptFile.digest,
                                          output: outputURL, range: range, rerun: rerun)
            let evidence = try await runner.run()
            print("SCENE_TRIAL_RESULT prompts=\(evidence.prompts) firstTryValid=\(evidence.firstTryValid) withinCapValid=\(evidence.withinCapValid) calls=\(evidence.totalCalls) stopped=\(evidence.stopped ?? "none")")
            return
        }

        let support = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory)
        let resolved = await Task.detached(priority: .utility) {
            RuntimeInstallation.resolve(route, explicitChoice: nil)
        }.value
        guard case let .success(installed) = resolved else {
            let failure: ProviderFailure
            if case let .failure(value) = resolved { failure = value } else { failure = .notCleared }
            let evidence = SceneTrialEvidence.notRun(style: style.rawValue, route: vendor.rawValue,
                                                     promptSetDigest: promptFile.digest, prompts: promptFile.lines,
                                                     stopped: "routeNotQualified:\(SceneTrialRunner.failureDescription(failure))")
            if range == nil || !FileManager.default.fileExists(atPath: outputURL.path) {
                try evidence.write(to: outputURL)
            }
            print("SCENE_TRIAL_STOPPED routeNotQualified")
            return
        }
        let store = RuntimeQualificationStore(storage: support)
        guard store.contains(installed, for: route) else {
            let evidence = SceneTrialEvidence.notRun(style: style.rawValue, route: vendor.rawValue,
                                                     promptSetDigest: promptFile.digest, prompts: promptFile.lines,
                                                     stopped: "routeNotQualified:qualificationMissing")
            if range == nil || !FileManager.default.fileExists(atPath: outputURL.path) {
                try evidence.write(to: outputURL)
            }
            print("SCENE_TRIAL_STOPPED routeNotQualified")
            return
        }
        let identity = ProviderCLIIdentity(executable: installed.executable, version: installed.version)
        let authorization: ProviderAuthorization
        if vendor == .pi {
            guard let approved = await Self.piAuthorization(route, storage: support), approved.cliIdentity == identity else {
                let evidence = SceneTrialEvidence.notRun(style: style.rawValue, route: vendor.rawValue,
                                                         promptSetDigest: promptFile.digest, prompts: promptFile.lines,
                                                         stopped: "routeNotAuthorized")
                if range == nil || !FileManager.default.fileExists(atPath: outputURL.path) {
                    try evidence.write(to: outputURL)
                }
                print("SCENE_TRIAL_STOPPED routeNotAuthorized")
                return
            }
            authorization = approved
        } else {
            authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        }
        let authoring = SceneAuthoring(storage: support)
        let runner = SceneTrialRunner(style: style, route: route, identity: identity,
                                      authorization: authorization, authoring: authoring,
                                      prompts: promptFile.lines, promptSetDigest: promptFile.digest,
                                      output: outputURL, range: range, rerun: rerun)
        let evidence = try await runner.run()
        print("SCENE_TRIAL_RESULT prompts=\(evidence.prompts) firstTryValid=\(evidence.firstTryValid) withinCapValid=\(evidence.withinCapValid) calls=\(evidence.totalCalls) stopped=\(evidence.stopped ?? "none")")
    }

    @MainActor private static func piAuthorization(_ route: ProviderRoute, storage: URL) async -> ProviderAuthorization? {
        guard let defaults = UserDefaults(suiteName: "com.camstudio.CamStudio") else { return nil }
        let settings = StudioSettings(defaults: defaults, providerStorage: storage)
        await settings.providers.refresh()
        return settings.providerAuthorization(for: route)
    }
}

private enum SceneTrialHarnessFailure: Error {
    case invalidFakeChild, qualificationSetup, invalidRange(String)
}
