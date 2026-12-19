import CryptoKit
import Darwin
import StudioCore
import Foundation
import Security

/// The local executable and version a qualification is for, not a grant of launch authority.
public struct ProviderCLIIdentity: Equatable, Sendable {
    public let executableURL: URL
    public let version: String
    public let sha256: String
    public let runtimeSHA256: String?

    init(executable: ExecutableIdentity, version: String) {
        executableURL = executable.url
        self.version = version
        sha256 = RuntimeQualificationStore.digest(executable)
        runtimeSHA256 = executable.runtimeSHA256
    }
}

public struct ProviderQualificationRequest: Identifiable, Sendable {
    public let operation: ProviderOperation
    fileprivate let installed: RuntimeInstallation
    public var id: UUID { operation.id }
    public var version: String { installed.version }
    public var identity: ProviderCLIIdentity { ProviderCLIIdentity(executable: installed.executable, version: version) }
}

public struct ProviderQualificationResult: Sendable {
    public let route: ProviderRoute
    public let version: String
}

/// Redacted observation of a qualification probe. Never contains prompt text, model output or stderr.
struct ProviderProbeObservation: Sendable {
    let argv: [String]
    let eventTypes: [String]
    let duration: Duration
    let stdoutBytes: Int
    let exitStatus: Int32?
}

/// A user-approved fixed probe can qualify an exact installed text runtime, not an account or a still route.
public struct ProviderQualificationService: Sendable {
    private let process: ProviderProcess
    private let testInstallation: RuntimeInstallation?
    private let store: RuntimeQualificationStore

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        testInstallation = nil
        store = RuntimeQualificationStore(storage: storage)
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, version: String) {
        self.process = process
        testInstallation = RuntimeInstallation(executable: testExecutable, version: version, native: nil)
        store = RuntimeQualificationStore(storage: process.storage)
    }

    public func prepare(_ route: ProviderRoute, authorization: ProviderAuthorization,
                        explicitChoice: URL? = nil) async -> Result<ProviderQualificationRequest, ProviderFailure> {
        if let failure = authorization.failure(for: route) { return .failure(failure) }
        return await prepare(route, explicitChoice: explicitChoice)
    }

    /// Passively resolves the local binary to show before consent. Launch still requires `qualify`.
    public func prepare(_ route: ProviderRoute, explicitChoice: URL? = nil) async -> Result<ProviderQualificationRequest, ProviderFailure> {
        guard route.capability == .text || route.capability == .scene else { return .failure(.unsupported) }
        let result = await installation(route, explicitChoice: explicitChoice)
        guard case .success(let installed) = result else {
            if case .failure(.signInNeeded) = result { return .failure(.signInNeeded) }
            return .failure(.notCleared)
        }
        let operation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: Self.purpose(for: route),
                                      prompt: Self.prompt(for: route.capability))
        return .success(ProviderQualificationRequest(operation: operation, installed: installed))
    }

    public func qualify(_ request: ProviderQualificationRequest, authorization: ProviderAuthorization, consent: ProviderConsent,
                        progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async
        -> Result<ProviderQualificationResult, ProviderFailure> {
        await qualify(request, authorization: authorization, consent: consent, progress: progress, observe: nil)
    }

    func qualify(_ request: ProviderQualificationRequest, authorization: ProviderAuthorization, consent: ProviderConsent,
                 progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in },
                 observe: (@Sendable (ProviderProbeObservation) -> Void)?) async -> Result<ProviderQualificationResult, ProviderFailure> {
        let operation = request.operation
        if let failure = authorization.failure(for: operation.route) { return .failure(failure) }
        guard operation.purpose == Self.purpose(for: operation.route),
              operation.route.capability == .text || operation.route.capability == .scene,
              operation.prompt == Self.prompt(for: operation.route.capability) else {
            return .failure(.denied)
        }
        let explicit = request.installed.executable.url
        let current = await installation(operation.route, explicitChoice: explicit)
        guard case .success(let installed) = current, installed == request.installed else { return .failure(.notCleared) }
        if store.contains(installed, for: operation.route) { return .failure(.denied) }
        let started = ContinuousClock.now
        let observed = Observation()
        let probe: Result<Bool, ProviderFailure>
        if operation.route.capability == .scene {
            // The real scene command: Core's schema as the structured-output argument and the strict reply parser.
            let scene = await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                                 schema: SceneSchema.jsonSchema, timeout: .seconds(90), progress: progress,
                                                 observe: { transcript in observed.record(transcript) },
                                                 parse: { SceneAuthoring.parseScene($0, provider: operation.route.provider) })
            probe = scene.flatMap { $0 == Self.probeScene ? .success(true) : .failure(.invalidOutput) }
        } else {
            probe = await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                             shape: Self.schema, timeout: .seconds(45), progress: progress,
                                             observe: { transcript in
                observed.record(transcript)
            }, decode: { payload in
                ProviderJSON.bool(payload["ok"]) == true ? .success(true) : .failure(.invalidOutput)
            })
        }
        let elapsed = ContinuousClock.now - started
        if let observe {
            observe(ProviderProbeObservation(argv: Self.argv(for: installed, route: operation.route),
                                             eventTypes: observed.eventTypes, duration: elapsed,
                                             stdoutBytes: observed.stdoutBytes, exitStatus: observed.exitStatus))
        }
        if case .failure(let failure) = probe { return .failure(failure) }
        guard !Task.isCancelled else { return .failure(.cancelled) }
        guard store.record(installed, for: operation.route) else { return .failure(.providerUnavailable) }
        return .success(ProviderQualificationResult(route: operation.route, version: request.version))
    }

    public func hasEvidence(for route: ProviderRoute, authorization: ProviderAuthorization, explicitChoice: URL? = nil) async -> Bool {
        if case .success = await authorizedInstallation(route, authorization: authorization, explicitChoice: explicitChoice) { return true }
        return false
    }

    func authorizedInstallation(_ route: ProviderRoute, authorization: ProviderAuthorization, explicitChoice: URL?) async
        -> Result<RuntimeInstallation, ProviderFailure> {
        if let failure = authorization.failure(for: route) { return .failure(failure) }
        guard authorization.cliIdentity != nil || testInstallation != nil else { return .failure(.notCleared) }
        let result = await installation(route, explicitChoice: explicitChoice ?? authorization.cliIdentity?.executableURL)
        guard case .success(let installed) = result else { return result }
        if let expected = authorization.cliIdentity,
           expected != ProviderCLIIdentity(executable: installed.executable, version: installed.version) {
            return .failure(.notCleared)
        }
        guard store.contains(installed, for: route) else { return .failure(.notCleared) }
        return result
    }

    private func installation(_ route: ProviderRoute, explicitChoice: URL?) async -> Result<RuntimeInstallation, ProviderFailure> {
        if let testInstallation { return .success(testInstallation) }
        return await Task.detached(priority: .utility) { RuntimeInstallation.resolve(route, explicitChoice: explicitChoice) }.value
    }

    private static func argv(for installed: RuntimeInstallation, route: ProviderRoute) -> [String] {
        let shape: [String: Any] = route.capability == .scene ? SceneSchema.jsonSchema : schema.schema
        guard let schema = try? JSONSerialization.data(withJSONObject: shape, options: [.sortedKeys]) else { return [] }
        return TextCLICommand.arguments(for: route.provider, schema: schema)
    }

    static func purpose(for route: ProviderRoute) -> ProviderPurpose { route.capability == .scene ? .sceneQualification : .qualification }

    static func prompt(for purpose: ProviderPurpose) -> String? {
        switch purpose {
        case .qualification: textPrompt
        case .sceneQualification: scenePrompt
        default: nil
        }
    }

    private static func prompt(for capability: ProviderCapability) -> String { capability == .scene ? scenePrompt : textPrompt }

    private static let textPrompt = "Return exactly the JSON object {\"ok\":true}. Do not use tools, shell, web, or attachments."
    static let probeSceneJSON = ##"{"version":1,"style":"flat","palette":["#FFFFFF"],"background":{"top":"#FFFFFF","bottom":"#FFFFFF"},"nodes":[{"id":"n000","kind":"rect","x":0,"y":0,"w":1,"h":1,"fill":"p0"}],"effects":[]}"##
    private static let scenePrompt = "Return exactly this JSON object and nothing else: \(probeSceneJSON) Do not use tools, shell, web, or attachments."
    static let probeScene: SceneV1? = try? SceneV1.decode(Data(probeSceneJSON.utf8))

    /// Actual argv builder outputs for the existing Claude and Codex qualification records.
    static let sceneArgumentVectors: [(provider: ProviderVendor, arguments: [String])] = {
        let schema = (try? JSONSerialization.data(withJSONObject: SceneSchema.jsonSchema, options: [.sortedKeys])) ?? Data()
        return [.claude, .codex].map { ($0, TextCLICommand.arguments(for: $0, schema: schema)) }
    }()

    /// Hashes the parser's canonical outputs on a fixed corpus, so behavior changes force requalification.
    static func parserFingerprint(using parse: (ProviderTranscript, ProviderVendor) -> Result<SceneV1, ProviderFailure>) -> String {
        parserFingerprint(entries: SceneParserCorpus.entries, using: parse)
    }

    private static func parserFingerprint(entries: [SceneParserCorpus.Entry],
                                          using parse: (ProviderTranscript, ProviderVendor) -> Result<SceneV1, ProviderFailure>) -> String {
        var hash = SHA256()
        for entry in entries {
            hash.update(data: Data("\(entry.name)\0\(entry.provider.rawValue)\0".utf8))
            switch parse(entry.transcript, entry.provider) {
            case .success(let scene):
                hash.update(data: Data("success\0".utf8))
                hash.update(data: scene.canonicalBytes)
            case .failure(let failure):
                hash.update(data: Data("failure\0\(failure)\0".utf8))
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static let sceneParserFingerprint: String = parserFingerprint(using: SceneAuthoring.parseScene)

    /// Binds a scene record to the schema, model-facing spec, fixed probe, real argv vectors and parser outputs.
    static func sceneDigest(schema: Data, specText: String, scenePrompt: String,
                            argumentVectors: [(provider: ProviderVendor, arguments: [String])],
                            parserFingerprint: String) -> String {
        var hash = SHA256()
        hash.update(data: schema)
        hash.update(data: Data(specText.utf8))
        hash.update(data: Data(scenePrompt.utf8))
        for vector in argumentVectors {
            hash.update(data: Data("argv\0\(vector.provider.rawValue)\0".utf8))
            for argument in vector.arguments {
                hash.update(data: Data("\(argument.utf8.count):".utf8))
                hash.update(data: Data(argument.utf8))
            }
        }
        hash.update(data: Data(parserFingerprint.utf8))
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static let sceneDigest: String = {
        let schema = (try? JSONSerialization.data(withJSONObject: SceneSchema.jsonSchema, options: [.sortedKeys])) ?? Data()
        return sceneDigest(schema: schema, specText: SceneSchema.specText, scenePrompt: scenePrompt,
                           argumentVectors: sceneArgumentVectors, parserFingerprint: sceneParserFingerprint)
    }()

    static let piSceneDigest: String = {
        let schema = (try? JSONSerialization.data(withJSONObject: SceneSchema.jsonSchema, options: [.sortedKeys])) ?? Data()
        return sceneDigest(schema: schema, specText: SceneSchema.specText, scenePrompt: scenePrompt,
                           argumentVectors: [(.pi, PiProfile.arguments + [String(decoding: PiProfile.settings, as: UTF8.self)])],
                           parserFingerprint: parserFingerprint(entries: SceneParserCorpus.piEntries, using: SceneAuthoring.parseScene))
    }()
    private static let schema: ProviderShape = .object(["ok": .boolean])
}

private final class Observation: @unchecked Sendable {
    private let lock = NSLock()
    private var types: [String] = []
    private var bytes = 0
    private var exit: Int32?

    var eventTypes: [String] { lock.withLock { types } }
    var stdoutBytes: Int { lock.withLock { bytes } }
    var exitStatus: Int32? { lock.withLock { exit } }

    func record(_ transcript: ProviderTranscript) {
        let events = Self.eventTypes(transcript)
        lock.withLock {
            types = events
            bytes = transcript.stdout.count
            exit = transcript.exitStatus
        }
    }

    private static func eventTypes(_ transcript: ProviderTranscript) -> [String] {
        guard let records = try? ProviderTerminal.records(transcript) else { return [] }
        return records.map { record in
            let type = record["type"] as? String ?? "?"
            if let item = record["item"] as? [String: Any], let kind = item["type"] as? String { return "\(type):\(kind)" }
            if let part = record["part"] as? [String: Any], let kind = part["type"] as? String { return "\(type):\(kind)" }
            if let event = record["event"] as? [String: Any], let kind = event["type"] as? String { return "\(type):\(kind)" }
            if let subtype = record["subtype"] as? String { return "\(type):\(subtype)" }
            return type
        }
    }
}

struct RuntimeInstallation: Equatable, Sendable {
    let executable: ExecutableIdentity
    let version: String
    let native: NativeCLIProfile?

    static func resolve(_ route: ProviderRoute, explicitChoice: URL?) -> Result<Self, ProviderFailure> {
        let vendor = route.provider
        // V2 sign-in lives in the session database, and its standalone server leaves our process group.
        // Do not open the user's database or run a server until both boundaries are qualified.
        guard vendor != .opencode else { return .failure(.signInNeeded) }
        let detection = ProviderDetection()
        switch detection.locate(vendor, explicit: explicitChoice) {
        case .missing: return .failure(.missing)
        case .untrusted: return .failure(.notCleared)
        case .pi(let profile):
            return .success(Self(executable: profile.executable, version: PiProfile.version, native: .pi(profile)))
        case let .found(executable, label):
            guard executable.architecture == .arm64, executable.isSigned(by: vendor) else { return .failure(.notCleared) }
            guard let label, label.compare(vendor.reviewedVersion, options: .numeric) != .orderedAscending else { return .failure(.unsupported) }
            // Still qualification is built-in only; use the same OS boundary, not the text command.
            guard let profile = route.capability == .still ? .codex : NativeCLIProfile.forRoute(route) else { return .failure(.notCleared) }
            return .success(Self(executable: executable, version: label, native: profile))
        }
    }
}

extension ExecutableIdentity {
    fileprivate func isSigned(by vendor: ProviderVendor) -> Bool {
        let (team, identifier) = switch vendor {
        case .claude: ("Q6L2SF6YDW", "com.anthropic.claude-code")
        case .codex: ("2DC432GLL2", "codex")
        case .opencode: ("5NZ4Q7NXJ4", "opencode")
        case .pi: ("", "")
        }
        guard vendor != .pi else { return false }
        return isSigned(team: team, identifier: identifier)
    }

    func isSigned(team: String, identifier: String) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        let expression = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(identifier)\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(expression as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        // CSCommon.h defines kSecCSNoNetworkAccess outside the Swift-imported flag group.
        let flags = SecCSFlags(rawValue: (1 << 29) | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

struct RuntimeQualificationStore: Sendable {
    let storage: URL
    private let builtIns: [Record]
    // Rotate when a qualified route's commands, containment or terminal/schema checks change.
    static let policyRevision = 1

    struct Record: Codable, Equatable, Sendable {
        let vendor: String
        let capability: String
        let version: String
        let binarySHA256: String
        let policyRevision: Int
        var model: String? = nil
        var schemaSHA256: String? = nil
        var runtimeSHA256: String? = nil
    }

    /// Only insert records from verified live runs on this Mac's signed vendor binaries, never from
    /// fake process fixtures, a version label alone, or a different binary build.
    static let builtIn: [Record] = [
        Record(vendor: "claude", capability: "text", version: "2.1.351",
               binarySHA256: "d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4",
               policyRevision: 1),
        Record(vendor: "codex", capability: "text", version: "0.178.0",
               binarySHA256: "0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532",
               policyRevision: 1),
        Record(vendor: "codex", capability: "still", version: "0.178.0",
               binarySHA256: "0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532",
               policyRevision: 1, model: "gpt-6.2-sol"),
    ]

    init(storage: URL, builtIns: [Record]? = nil) {
        self.storage = storage
        self.builtIns = builtIns ?? Self.builtIn
    }

    static func digest(_ executable: ExecutableIdentity) -> String {
        executable.digest.map { String(format: "%02x", $0) }.joined()
    }

    static func record(for route: ProviderRoute, version: String, executable: ExecutableIdentity) -> Record? {
        guard ProviderVendor.validVersion(version) else { return nil }
        return Record(vendor: route.provider.rawValue, capability: route.capability.rawValue, version: version,
                      binarySHA256: digest(executable), policyRevision: policyRevision,
                      model: route.provider == .pi ? PiProfile.model : route.capability == .still ? CodexStills.model : nil,
                      schemaSHA256: route.capability == .scene
                          ? (route.provider == .pi ? ProviderQualificationService.piSceneDigest : ProviderQualificationService.sceneDigest)
                          : nil,
                      runtimeSHA256: executable.runtimeSHA256)
    }

    private func filename(_ record: Record) -> String { "\(record.vendor)-\(record.capability)-\(record.version).json" }

    private func openDirectory(create: Bool) -> Int32? {
        let root = open(storage.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { return nil }
        defer { close(root) }
        var info = stat()
        guard fstat(root, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { return nil }
        if create, mkdirat(root, "ProviderQualification", 0o700) != 0, errno != EEXIST { return nil }
        let fd = openat(root, "ProviderQualification", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else { close(fd); return nil }
        return fd
    }

    private func stored(_ exact: Record) -> Bool {
        guard let dir = openDirectory(create: false) else { return false }
        defer { close(dir) }
        let file = openat(dir, filename(exact), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard file >= 0 else { return false }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o777 == 0o600, (1...1024).contains(info.st_size) else { return false }
        var bytes = [UInt8](repeating: 0, count: 1025)
        let count = read(file, &bytes, bytes.count)
        guard count == info.st_size, let data = try? ProviderJSON.object(Data(bytes.prefix(count))),
              Set(data.keys) == Set(["vendor", "capability", "version", "binarySHA256", "policyRevision"])
                  .union(exact.schemaSHA256 == nil ? [] : ["schemaSHA256"])
                  .union(exact.model == nil ? [] : ["model"])
                  .union(exact.runtimeSHA256 == nil ? [] : ["runtimeSHA256"]) else { return false }
        return (try? JSONDecoder().decode(Record.self, from: Data(bytes.prefix(count)))) == exact
    }

    func contains(route: ProviderRoute, version: String, executable: ExecutableIdentity) -> Bool {
        guard let exact = Self.record(for: route, version: version, executable: executable) else { return false }
        return builtIns.contains(exact) || ((route.capability == .text || route.capability == .scene) && stored(exact))
    }

    func contains(_ runtime: RuntimeInstallation, for route: ProviderRoute) -> Bool {
        contains(route: route, version: runtime.version, executable: runtime.executable)
    }

    func record(_ runtime: RuntimeInstallation, for route: ProviderRoute) -> Bool {
        guard route.capability == .text || route.capability == .scene,
              let exact = Self.record(for: route, version: runtime.version, executable: runtime.executable),
              let data = try? JSONEncoder().encode(exact), let dir = openDirectory(create: true) else { return false }
        defer { close(dir) }
        let temporary = ".\(UUID().uuidString)"
        let fd = openat(dir, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd); _ = unlinkat(dir, temporary, 0) }
        return data.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) == $0.count }
            && fsync(fd) == 0 && renameat(dir, temporary, dir, filename(exact)) == 0 && fsync(dir) == 0
    }
}

/// Fixed transcripts covering the scene parser's acceptance and refusal paths.
private enum SceneParserCorpus {
    typealias Entry = (name: String, provider: ProviderVendor, transcript: ProviderTranscript)

    static let entries: [Entry] = {
        let valid = ProviderQualificationService.probeSceneJSON
        let number = valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":1.0000000000000001")
        let version = valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        let duplicate = valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":1")
        return [
            ("codex-valid", .codex, codexTranscript(valid)),
            ("codex-code-fence", .codex, codexTranscript("```json\n\(valid)\n```")),
            ("codex-prose", .codex, codexTranscript("Here is the scene:\n\(valid)\nDone.")),
            ("codex-truncated", .codex, codexTranscript(String(valid.dropLast()))),
            ("codex-multiple", .codex, codexTranscript(valid + "\n" + valid)),
            ("codex-array", .codex, codexTranscript("[\(valid)]")),
            ("codex-empty", .codex, codexTranscript("")),
            ("codex-version", .codex, codexTranscript(version)),
            ("codex-invalid-json", .codex, codexTranscript("{not json")),
            ("codex-unknown-completion", .codex, transcript("")),
            ("claude-valid", .claude, claudeTranscript(valid)),
            ("claude-original-number", .claude, claudeTranscript(number)),
            ("claude-missing-structured", .claude, claudeTranscript(nil)),
            ("claude-invalid-json", .claude, claudeTranscript("{not json")),
            ("claude-unknown-completion", .claude, transcript("")),
            ("claude-prose", .claude, claudeTranscript(valid + " trailing")),
            ("claude-duplicate-property", .claude, claudeTranscript(duplicate)),
        ]
    }()

    static let piEntries: [Entry] = {
        let valid = ProviderQualificationService.probeSceneJSON
        return [
            ("pi-valid", .pi, piTranscript(valid)),
            ("pi-wrong-model", .pi, piTranscript(valid, model: "deepseek-v4-flash")),
            ("pi-fenced", .pi, piTranscript("```json\n\(valid)\n```")),
            ("pi-truncated", .pi, piTranscript(String(valid.dropLast()))),
            ("pi-unsettled", .pi, transcript(""))
        ]
    }()

    private static func transcript(_ stdout: String) -> ProviderTranscript {
        ProviderTranscript(exitStatus: 0, stdout: Data(stdout.utf8), stderrSummary: nil)
    }

    private static func record(_ fields: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private static func codexTranscript(_ text: String) -> ProviderTranscript {
        transcript(
            record(["type": "thread.started", "thread_id": "fingerprint"])
                + record(["type": "turn.started"])
                + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": text]])
                + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
        )
    }

    private static func piTranscript(_ text: String, model: String = PiProfile.modelID) -> ProviderTranscript {
        let message: [String: Any] = ["role": "assistant", "provider": "opencode-go", "model": model, "stopReason": "stop",
                                      "content": [["type": "text", "text": text]]]
        return transcript(record(["type": "agent_start"]) + record(["type": "turn_start"])
            + record(["type": "message_end", "message": message])
            + record(["type": "turn_end", "message": message, "toolResults": []])
            + record(["type": "agent_end", "messages": [message], "willRetry": false])
            + record(["type": "agent_settled", "aborted": false]))
    }

    private static func claudeTranscript(_ structured: String?) -> ProviderTranscript {
        let head = record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                           "apiKeySource": "none", "permissionMode": "dontAsk"])
        guard let structured else {
            let result = "{\"is_error\":false,\"stop_reason\":\"tool_use\",\"subtype\":\"success\",\"type\":\"result\"}\n"
            return transcript(head + result)
        }
        let assistant = "{\"message\":{\"content\":[{\"input\":\(structured),\"name\":\"StructuredOutput\",\"type\":\"tool_use\"}]},\"type\":\"assistant\"}\n"
        let result = "{\"is_error\":false,\"stop_reason\":\"tool_use\",\"structured_output\":\(structured),\"subtype\":\"success\",\"type\":\"result\"}\n"
        return transcript(head + assistant + result)
    }
}
