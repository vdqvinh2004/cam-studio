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
