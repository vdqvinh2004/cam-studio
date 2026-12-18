import Foundation
import Testing
@testable import StudioProviders

/// Temporary env-gated live probe. Not part of default tests; requires CAMSTUDIO_LIVE_PROVIDER and CAMSTUDIO_LIVE_EVIDENCE.
@Test func liveQualificationProbe() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let name = env["CAMSTUDIO_LIVE_PROVIDER"], let output = env["CAMSTUDIO_LIVE_EVIDENCE"] else { return }
    let vendor: ProviderVendor = switch name {
    case "claude": .claude
    case "codex": .codex
    case "opencode": .opencode
    default: throw CancellationError()
    }
    let route = ProviderRoute(provider: vendor, capability: .text)!
    let auth = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    let root = FileManager.default.temporaryDirectory.appending(path: "camstudio-live-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let service = ProviderQualificationService(storage: root)
    let prepared = await service.prepare(route, authorization: auth)
    var report: [String: Any] = ["provider": name, "route": "\(route.provider.rawValue)/\(route.capability.rawValue)"]
    switch prepared {
    case .failure(let failure):
        report["stage"] = "prepare"
        report["failure"] = "\(failure)"
    case .success(let request):
        report["version"] = request.version
        let consent = ProviderConsent(approving: request.operation)
        let box = Box()
        let result = await service.qualify(request, authorization: auth, consent: consent, observe: { observation in
            box.set(observation)
        })
        switch result {
        case .failure(let failure):
            report["stage"] = "qualify"
            report["failure"] = "\(failure)"
        case .success(let qualified):
            report["stage"] = "success"
            report["qualifiedVersion"] = qualified.version
        }
        if let observation = box.get() {
            report["argv"] = observation.argv
            report["eventTypes"] = observation.eventTypes
            report["durationMs"] = Int(observation.duration.components.seconds * 1000
                + observation.duration.components.attoseconds / 1_000_000_000_000_000)
            report["stdoutBytes"] = observation.stdoutBytes
            report["exitStatus"] = observation.exitStatus.map { Int($0) } ?? NSNull()
        } else {
            report["observation"] = "none"
        }
    }
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: URL(filePath: output))
}

/// Independent still attempt; cannot install a qualification or authorize export.
@Test func liveCodexStillProbe() async throws {
    guard let output = ProcessInfo.processInfo.environment["CAMSTUDIO_LIVE_CODEX_STILL_EVIDENCE"] else { return }
    let text = ProviderRoute(provider: .codex, capability: .text)!
    let installed = try RuntimeInstallation.resolve(text, explicitChoice: nil).get()
    let digest = RuntimeQualificationStore.digest(installed.executable)
    try #require(installed.version == "0.178.0" && digest == "0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532")
    let root = FileManager.default.temporaryDirectory.appending(path: "camstudio-still-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let operation = CodexStills.operation(id: UUID(), baseRevisionID: UUID(),
                                         prompt: "One small square PNG of a blue circle on white. No text or lettering.", references: [])
    let authorization = ProviderAuthorization(route: operation.route, termsRead: true, enabled: true, paidFallbackDisabled: true)
    try #require(authorization.failure(for: operation.route) == nil)
    let consent = ProviderConsent(approving: operation)
    var argv = TextCLICommand.codexRestrictedArgs + ["--enable", "image_generation"]
    for feature in ["plugins", "remote_plugin", "browser_use", "computer_use", "goals", "model_catalog_lookup",
                    "tool_suggest", "skill_mcp_dependency_install", "system_proxy_fallback"] {
        argv += ["--disable", feature]
    }
    argv += ["-"]
    let command = ProcessCommand(executable: installed.executable, arguments: argv, native: .codex)
    let started = ContinuousClock.now
    let result = await ProviderProcess(storage: root).run(operation, consent: consent, command: command, timeout: .seconds(110),
        progress: { _ in }, prepare: { scratch in
            do {
                for name in [".codex", "output"] {
                    try FileManager.default.createDirectory(at: scratch.appending(path: name), withIntermediateDirectories: false,
                                                            attributes: [.posixPermissions: 0o700])
                }
                let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
                try FileManager.default.createSymbolicLink(at: scratch.appending(path: ".codex/auth.json"),
                                                           withDestinationURL: home.appending(path: ".codex/auth.json"))
                return nil
            } catch { return .providerUnavailable }
        }, finish: { transcript, scratch in
            .success(StillProbeTrace(transcript, scratch: scratch))
        })
    let elapsed = (ContinuousClock.now - started).components
    var report: [String: Any] = ["route": "codex/still", "version": installed.version, "binarySHA256": digest,
                                 "argv": argv, "durationMs": Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000),
                                 "apiKeyEnvInherited": false, "liveCalls": 1, "qualificationRecorded": false]
    switch result {
    case .failure(let failure): report["failure"] = "\(failure)"
    case .success(let trace):
        report["eventTypes"] = trace.events
        report["exitStatus"] = trace.exitStatus
        report["stdoutBytes"] = trace.stdoutBytes
        report["imageOnlyTerminal"] = trace.imageOnlyTerminal
        report["handoffDimensions"] = trace.handoffDimensions as Any? ?? NSNull()
        report["nativePNGDimensions"] = trace.nativePNGDimensions as Any? ?? NSNull()
    }
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(filePath: output))
}

private struct StillProbeTrace: Sendable {
    let events: [String]
    let exitStatus: Int32
    let stdoutBytes: Int
    let imageOnlyTerminal: Bool
    let handoffDimensions: [Int]?
    let nativePNGDimensions: [Int]?

    init(_ transcript: ProviderTranscript, scratch: URL) {
        exitStatus = transcript.exitStatus
        stdoutBytes = transcript.stdout.count
        imageOnlyTerminal = (try? ProviderTerminal.codex(transcript, still: true))?.imageCalls == 1
        events = ((try? ProviderTerminal.records(transcript)) ?? []).map { record in
            let type = record["type"] as? String ?? "?"
            guard let item = record["item"] as? [String: Any], let kind = item["type"] as? String else { return type }
            return kind == "tool_call" ? "\(type):\(kind):\(item["tool"] as? String ?? "?")" : "\(type):\(kind)"
        }
        handoffDimensions = StillPNG.readOutput(in: scratch).flatMap { StillPNG.dimensions($0) }.map { [$0, $1] }
        // Diagnostic only. Never use the vendor directory as the production handoff or expose its paths.
        let files = FileManager.default.enumerator(at: scratch.appending(path: ".codex/generated_images"),
                                                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles])
        var native: [[Int]] = []
        for _ in 0..<16 {
            guard let file = files?.nextObject() as? URL else { break }
            guard file.pathExtension == "png", let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let size = info.fileSize, (1...StillPNG.byteLimit).contains(size),
                  let bytes = try? Data(contentsOf: file), let (width, height) = StillPNG.dimensions(bytes) else { continue }
            native.append([width, height])
        }
        nativePNGDimensions = native.count == 1 ? native.first : nil
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: ProviderProbeObservation?
    func set(_ observation: ProviderProbeObservation) { lock.withLock { value = observation } }
    func get() -> ProviderProbeObservation? { lock.withLock { value } }
}

@Test func dumpNativeLaunch() throws {
    let env = ProcessInfo.processInfo.environment
    guard let output = env["CAMSTUDIO_DUMP_LAUNCH"], let name = env["CAMSTUDIO_LIVE_PROVIDER"] else { return }
    let vendor: ProviderVendor = name == "claude" ? .claude : (name == "codex" ? .codex : .opencode)
    let route = ProviderRoute(provider: vendor, capability: .text)!
    let binary = URL(filePath: "/Users/vinhvu/.local/bin/\(name)").resolvingSymlinksInPath()
    let identity = try #require(ExecutableIdentity.inspect(binary))
    let scratch = "/private/var/folders/4v/4r7l0m8n41ldrm30ft30ggdw0000gn/T/camstudio-dump-scratch"
    let schema = try JSONSerialization.data(withJSONObject: ProviderShape.object(["ok": .boolean]).schema, options: [.sortedKeys])
    let profile = try #require(NativeCLIProfile.forRoute(route))
    let launch = try #require(profile.launch(executable: identity.url, arguments: TextCLICommand.arguments(for: vendor, schema: schema),
                                             scratch: URL(filePath: scratch)))
    let report: [String: Any] = ["path": launch.path, "args": launch.args, "env": launch.env]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]).write(to: URL(filePath: output))
}

@Test func rawNativeRun() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let name = env["CAMSTUDIO_LIVE_PROVIDER"], env["CAMSTUDIO_RAW_RUN"] != nil else { return }
    let vendor: ProviderVendor = name == "claude" ? .claude : (name == "codex" ? .codex : .opencode)
    let route = ProviderRoute(provider: vendor, capability: .text)!
    let root = FileManager.default.temporaryDirectory.appending(path: "camstudio-raw-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let binary = URL(filePath: "/Users/vinhvu/.local/bin/\(name)").resolvingSymlinksInPath()
    let identity = try #require(ExecutableIdentity.inspect(binary))
    let schema = try JSONSerialization.data(withJSONObject: ProviderShape.object(["ok": .boolean]).schema, options: [.sortedKeys])
    let operation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .qualification,
                                      prompt: "Return exactly the JSON object {\"ok\":true}. Do not use tools, shell, web, or attachments.")
    let consent = ProviderConsent(approving: operation)
    let process = ProviderProcess(storage: root)
    let command = ProcessCommand(executable: identity, arguments: TextCLICommand.arguments(for: vendor, schema: schema), native: .forRoute(route))
    let result = await process.run(operation, consent: consent, command: command, timeout: .seconds(30), progress: { _ in }, prepare: { scratch in
        guard vendor == .codex else { return nil }
        do {
            try schema.write(to: scratch.appending(path: "schema.json"), options: .withoutOverwriting)
            let state = scratch.appending(path: ".codex", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try FileManager.default.createSymbolicLink(at: state.appending(path: "auth.json"),
                                                       withDestinationURL: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/auth.json"))
            return nil
        } catch { return .providerUnavailable }
    }, finish: { transcript, _ in .success(transcript) })
    switch result {
    case .failure(let f): print("RAWRUN failure=\(f)")
    case .success(let t):
        print("RAWRUN exit=\(t.exitStatus) outBytes=\(t.stdout.count) stderr=\(t.stderrSummary ?? "nil")")
        let out = String(decoding: t.stdout.prefix(3000), as: UTF8.self)
        print("RAWRUN stdout=\(out.replacingOccurrences(of: "\n", with: " | "))")
    }
}
