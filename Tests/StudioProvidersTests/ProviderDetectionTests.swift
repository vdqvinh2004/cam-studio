import Foundation
import Testing
@testable import StudioProviders

private struct FakeInstallations {
    let folder: FakeProcessDirectory
    let home: URL
    let prefix: URL

    init() throws {
        folder = try FakeProcessDirectory()
        home = folder.root.appending(path: "home")
        prefix = folder.root.appending(path: "homebrew")
        for path in [home, prefix.appending(path: "bin"), home.appending(path: ".local/bin")] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
    }

    func install(_ vendor: ProviderVendor, version: String, arm64: Bool = true) throws -> URL {
        let binary = prefix.appending(path: "Cellar/\(vendor.rawValue)/\(version)/bin/\(vendor.rawValue)")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Metadata-only fixture with a thin Mach-O header. No launchable image or vendor code.
        let cpu: UInt8 = arm64 ? 12 : 7
        try Data([0xcf, 0xfa, 0xed, 0xfe, cpu, 0, 0, 1] + Array(repeating: 0, count: 24)).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        try FileManager.default.createSymbolicLink(at: prefix.appending(path: "bin/\(vendor.rawValue)"), withDestinationURL: binary)
        return binary
    }

    var detection: ProviderDetection { ProviderDetection(home: home, installerPrefixes: [prefix]) }
}

@Test func offlineDiscoveryReportsAllProvidersAndNeverExecutesAnExplicitChoice() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    _ = try files.install(.claude, version: "2.1.351")
    _ = try files.install(.opencode, version: "2.4.0")
    let marker = files.folder.root.appending(path: "launched")
    let script = try files.folder.script("/usr/bin/touch '\(marker.path)'\nprintf 'codex 0.178.0\\n'")
    let results = await files.detection.discover()
    let text = results.filter { $0.route.capability == .text }
    #expect(text.map(\.route.provider) == [.claude, .codex, .opencode])
    #expect(text.map(\.availability) == [.detected, .missing, .unsupported])
    #expect(text.map(\.reason) == [.qualificationMissing, .notInstalled, .unsupportedVersion])
    #expect(text.map(\.version) == ["2.1.351", nil, "2.4.0"])
    #expect(results.first { $0.route.capability == .still }?.route.provider == .codex)
    #expect(text.map { $0.termsURL.host() } == ["www.anthropic.com", "openai.com", "opencode.ai"])
    let explicit = await files.detection.discover(explicitChoices: [.codex: script.url])
    #expect(explicit.first { $0.route.provider == .codex }?.availability == .detected)
    #expect(explicit.first { $0.route.provider == .codex }?.reason == .architectureUnverified)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test func discoveryRejectsUntrustedAliasesAndIncompatibleArchitecture() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    _ = try files.install(.codex, version: "0.178.0", arm64: false)
    let script = try files.folder.script("exit 1")
    try FileManager.default.createSymbolicLink(at: files.home.appending(path: ".local/bin/claude"), withDestinationURL: script.url)
    let status = await files.detection.discover().filter { $0.route.capability == .text }
    #expect(status.first { $0.route.provider == .claude }?.reason == .untrustedInstallation)
    #expect(status.first { $0.route.provider == .codex }?.reason == .unsupportedArchitecture)
    let badChoice = files.folder.root.appending(path: "wrong")
    try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: script.url.path)
    try FileManager.default.createSymbolicLink(at: badChoice, withDestinationURL: script.url)
    #expect(await files.detection.discover(explicitChoices: [.codex: badChoice])
        .first { $0.route.provider == .codex }?.reason == .untrustedInstallation)
}

@Test func runtimeQualificationRecordMakesOnlyItsExactRouteVersionAndBinaryReady() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.codex, version: "0.178.0")
    let identity = try #require(ExecutableIdentity.inspect(binary.resolvingSymlinksInPath()))
    let text = try #require(ProviderRoute(provider: .codex, capability: .text))
    let still = try #require(ProviderRoute(provider: .codex, capability: .still))
    let root = files.folder.root.appending(path: "storage")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    let store = RuntimeQualificationStore(storage: root)
    let detection = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: store)
    func status(_ route: ProviderRoute) async throws -> ProviderRouteStatus {
        try #require(await detection.discover().first { $0.route == route })
    }
    #expect(try await status(text).availability == .detected)
    #expect(try await status(text).reason == .qualificationMissing)
    #expect(try await status(still).availability == .notCleared)
    #expect(try await status(still).reason == .qualificationMissing)
    let runtime = RuntimeInstallation(executable: identity, version: "0.178.0", native: .codex)
    #expect(store.record(runtime, for: text))
    #expect(try await status(text).availability == .ready)
    #expect(try await status(text).reason == .none)
    #expect(try await status(still).availability == .notCleared)
    // Same trusted path and version label, but a different file identity does not reuse the record.
    var changed = try Data(contentsOf: binary)
    changed.append(0)
    try changed.write(to: binary)
    #expect(try await status(text).availability == .detected)
    #expect(try await status(text).reason == .qualificationMissing)
    // A newer installed version is locally qualifiable, not permanently unavailable.
    try FileManager.default.removeItem(at: files.prefix.appending(path: "bin/codex"))
    let newer = try files.install(.codex, version: "0.179.0")
    #expect(try await status(text).version == "0.179.0")
    #expect(try await status(text).availability == .detected)
    #expect(try await status(text).reason == .versionUnverified)
    let newerIdentity = try #require(ExecutableIdentity.inspect(newer.resolvingSymlinksInPath()))
    #expect(store.record(RuntimeInstallation(executable: newerIdentity, version: "0.179.0", native: .codex), for: text))
    #expect(try await status(text).availability == .ready)
    #expect(try await status(text).reason == .none)
}

@Test func builtInRecordsApplyOnlyToTheExactLiveVerifiedBinaryAndPolicy() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.claude, version: "2.1.351")
    let identity = try #require(ExecutableIdentity.inspect(binary.resolvingSymlinksInPath()))
    let text = try #require(ProviderRoute(provider: .claude, capability: .text))
    #expect(RuntimeQualificationStore.builtIn.contains(RuntimeQualificationStore.Record(
        vendor: "claude", capability: "text", version: "2.1.351",
        binarySHA256: "d316f1795018b33bfe2eac19fc06fce658b99e8ac23a5615faae97c934c6d6a4",
        policyRevision: RuntimeQualificationStore.policyRevision)))
    #expect(RuntimeQualificationStore.builtIn.contains(RuntimeQualificationStore.Record(
        vendor: "codex", capability: "text", version: "0.178.0",
        binarySHA256: "0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532",
        policyRevision: RuntimeQualificationStore.policyRevision)))
    let root = files.folder.root.appending(path: "builtin-storage")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let defaultStore = RuntimeQualificationStore(storage: root)
    let defaultDetection = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: defaultStore)
    // The fixture binary has a different digest, so the Mac's built-in record must not match it.
    #expect(try await defaultDetection.discover().first { $0.route == text }?.availability == .detected)
    let exact = try #require(RuntimeQualificationStore.record(for: text, version: "2.1.351", executable: identity))
    let injectedStore = RuntimeQualificationStore(storage: root, builtIns: [exact])
    let injected = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: injectedStore)
    #expect(try await injected.discover().first { $0.route == text }?.availability == .ready)
    let still = try #require(ProviderRoute(provider: .codex, capability: .still))
    #expect(injectedStore.contains(route: text, version: "2.1.351", executable: identity))
    #expect(!injectedStore.contains(route: text, version: "2.1.352", executable: identity))
    #expect(!injectedStore.contains(route: still, version: "2.1.351", executable: identity))
}

@Test func stillQualificationIsBuiltInOnlyAndPinsTheModel() throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.codex, version: "0.178.0")
    let executable = try #require(ExecutableIdentity.inspect(binary))
    let route = try #require(ProviderRoute(provider: .codex, capability: .still))
    let exact = try #require(RuntimeQualificationStore.record(for: route, version: "0.178.0", executable: executable))
    #expect(exact.model == "gpt-6.2-sol")
    #expect(RuntimeQualificationStore.builtIn.contains(.init(vendor: "codex", capability: "still", version: "0.178.0",
        binarySHA256: "0c74a23811249746933bfb63fa345d14486cd88f199701b600ea503466e27532", policyRevision: 1, model: exact.model)))
    let store = RuntimeQualificationStore(storage: files.folder.root, builtIns: [])
    #expect(!store.record(RuntimeInstallation(executable: executable, version: "0.178.0", native: .codex), for: route))
    var wrong = exact
    wrong.model = "gpt-5.5"
    #expect(!RuntimeQualificationStore(storage: files.folder.root, builtIns: [wrong]).contains(route: route, version: "0.178.0", executable: executable))
    #expect(RuntimeQualificationStore(storage: files.folder.root, builtIns: [exact]).contains(route: route, version: "0.178.0", executable: executable))
}

@Test func staleOrCorruptStoredQualificationNeverEnablesRoute() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.codex, version: "0.178.0")
    let identity = try #require(ExecutableIdentity.inspect(binary.resolvingSymlinksInPath()))
    let text = try #require(ProviderRoute(provider: .codex, capability: .text))
    let root = files.folder.root.appending(path: "stale-storage")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let store = RuntimeQualificationStore(storage: root)
    let detection = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: store)
    let folder = root.appending(path: "ProviderQualification", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let recordPath = folder.appending(path: "codex-text-0.178.0.json")
    let exact = try #require(RuntimeQualificationStore.record(for: text, version: "0.178.0", executable: identity))
    let stale = RuntimeQualificationStore.Record(vendor: exact.vendor, capability: exact.capability, version: exact.version,
                                                  binarySHA256: exact.binarySHA256, policyRevision: exact.policyRevision - 1)
    try JSONEncoder().encode(stale).write(to: recordPath)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordPath.path)
    #expect(!store.contains(route: text, version: "0.178.0", executable: identity))
    #expect(try await detection.discover().first { $0.route == text }?.availability == .detected)
    try Data("{\"binarySHA256\":\"corrupt\"}".utf8).write(to: recordPath)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordPath.path)
    #expect(!store.contains(route: text, version: "0.178.0", executable: identity))
    #expect(try await detection.discover().first { $0.route == text }?.availability == .detected)
    try JSONEncoder().encode(exact).write(to: recordPath)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordPath.path)
    #expect(store.contains(route: text, version: "0.178.0", executable: identity))
    #expect(try await detection.discover().first { $0.route == text }?.availability == .ready)
}

@Test func accountStateFilesDoNotMakeRoutesReadyOrGetExecuted() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    _ = try files.install(.claude, version: "2.1.351")
    _ = try files.install(.codex, version: "0.178.0")
    let marker = files.folder.root.appending(path: "launched")
    for path in [".claude.json", ".codex/auth.json", ".codex/config.toml", ".local/share/opencode/auth.json",
                 ".local/share/opencode/opencode.db"] {
        let file = files.home.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("/usr/bin/touch '\(marker.path)'\n{\"sentinel\":\"account state must not be queried\"}".utf8).write(to: file)
    }
    let root = files.folder.root.appending(path: "account-storage")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let detection = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: RuntimeQualificationStore(storage: root))
    let statuses = await detection.discover().filter { $0.route.capability == .text }
    let claude = try #require(statuses.first { $0.route.provider == .claude })
    let codex = try #require(statuses.first { $0.route.provider == .codex })
    #expect(claude.availability == .detected && claude.reason == .qualificationMissing)
    #expect(codex.availability == .detected && codex.reason == .qualificationMissing)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test func openCodeStaysOffEvenWithOfflineProfileAndAnExactRecord() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.opencode, version: "2.5.1")
    let route = try #require(ProviderRoute(provider: .opencode, capability: .text))
    let executable = try #require(ExecutableIdentity.inspect(binary))
    let record = try #require(RuntimeQualificationStore.record(for: route, version: "2.5.1", executable: executable))
    let store = RuntimeQualificationStore(storage: files.folder.root, builtIns: [record])
    let detection = ProviderDetection(home: files.home, installerPrefixes: [files.prefix], store: store)
    let statuses = await detection.discover()
    let status = try #require(statuses.first { $0.route == route })
    #expect(status.version == "2.5.1")
    #expect(status.availability == .notCleared)
    #expect(status.reason == .vendorSignInRequired)

    let standard = files.home.appending(path: ".opencode/bin/opencode")
    try FileManager.default.createDirectory(at: standard.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: binary, to: standard)
    let localStatuses = await detection.discover()
    let local = try #require(localStatuses.first { $0.route == route })
    #expect(local.version == nil)
    #expect(local.availability == .notCleared)
    #expect(local.reason == .vendorSignInRequired)
}

@Test func discoveryIncludesSceneRowsOnlyForClaudeAndCodexWithoutChangingTextOrStill() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    _ = try files.install(.claude, version: "2.1.351")
    _ = try files.install(.codex, version: "0.178.0")
    _ = try files.install(.opencode, version: "2.5.1")
    let results = await files.detection.discover()
    let routes = results.map(\.route)
    #expect(routes.filter { $0.capability == .text } == [
        ProviderRoute(provider: .claude, capability: .text)!,
        ProviderRoute(provider: .codex, capability: .text)!,
        ProviderRoute(provider: .opencode, capability: .text)!,
    ])
    #expect(routes.filter { $0.capability == .still } == [ProviderRoute(provider: .codex, capability: .still)!])
    let scenes = results.filter { $0.route.capability == .scene }
    #expect(scenes.map(\.route.provider) == [.claude, .codex, .pi])
    #expect(scenes.map(\.availability) == [.detected, .detected, .missing])
    #expect(scenes.map(\.reason) == [.qualificationMissing, .qualificationMissing, .notInstalled])
    #expect(scenes.map(\.version) == ["2.1.351", "0.178.0", nil])
    #expect(scenes.filter { $0.route.provider != .pi }.allSatisfy { $0.cliIdentity != nil })
    #expect(!routes.contains { $0.provider == .opencode && $0.capability == .scene })
}
