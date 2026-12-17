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
    #expect(text.map(\.availability) == [.notCleared, .missing, .unsupported])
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

@Test func qualificationKeepsCapabilityAccountBillingAndQuotaSeparate() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    let binary = try files.install(.codex, version: "0.178.0")
    let identity = try #require(ExecutableIdentity.inspect(binary.resolvingSymlinksInPath()))
    let text = try #require(ProviderRoute(provider: .codex, capability: .text))
    var proof = ProviderQualification(route: text, identity: identity, version: "0.178.0")
    func status(_ evidence: ProviderQualification) async throws -> ProviderRouteStatus {
        let results = await ProviderDetection(home: files.home, installerPrefixes: [files.prefix], qualifications: [evidence]).discover()
        return try #require(results.first { $0.route == text })
    }
    #expect(try await status(proof).reason == .termsUnverified)
    proof.termsCleared = true
    #expect(try await status(proof).reason == .capabilityUnverified)
    proof.capabilityVerified = true
    #expect(try await status(proof).reason == .stdinUnavailable)
    proof.stdinSupported = true
    #expect(try await status(proof).reason == .isolationUnverified)
    proof.isolated = true
    #expect(try await status(proof).reason == .accountUnverified)
    proof.account = .signedOut
    #expect(try await status(proof).availability == .signInNeeded)
    proof.account = .signedIn
    #expect(try await status(proof).reason == .billingUnverified)
    proof.billing = .paidExtrasPossible
    #expect(try await status(proof).reason == .paidExtrasPossible)
    proof.billing = .subscriptionOnly
    #expect(try await status(proof).reason == .quotaUnverified)
    proof.quota = .exhausted
    #expect(try await status(proof).availability == .quotaBlocked)
    proof.quota = .available
    #expect(try await status(proof).availability == .ready)
    let still = await ProviderDetection(home: files.home, installerPrefixes: [files.prefix], qualifications: [proof]).discover()
    #expect(still.first { $0.route.capability == .still }?.reason == .qualificationMissing)
    let expired = proof.validUntil
    proof.validUntil = .distantPast
    #expect(try await status(proof).reason == .qualificationMissing)
    proof.validUntil = expired
    // Same trusted path and version label, but a different file identity.
    var changed = try Data(contentsOf: binary)
    changed.append(0)
    try changed.write(to: binary)
    #expect(try await status(proof).reason == .qualificationMissing)
}

@Test func matchingOpenCodeVersionIsDetectedButCannotUseArgvForThePrompt() async throws {
    let files = try FakeInstallations()
    defer { files.folder.clean() }
    _ = try files.install(.opencode, version: "2.5.1")
    let route = await files.detection.discover().first { $0.route.provider == .opencode }
    #expect(route?.version == "2.5.1")
    #expect(route?.availability == .unsupported)
    #expect(route?.reason == .stdinUnavailable)
}
