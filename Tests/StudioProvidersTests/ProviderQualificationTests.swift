import Foundation
import Testing
@testable import StudioProviders

private let textRoute = ProviderRoute(provider: .codex, capability: .text)!
private let editRoute = ProviderRoute(provider: .claude, capability: .text)!

private func approval(_ route: ProviderRoute = textRoute, terms: Bool = true, enabled: Bool = true,
                      noExtras: Bool = true) -> ProviderAuthorization {
    ProviderAuthorization(route: route, termsRead: terms, enabled: enabled, paidFallbackDisabled: noExtras)
}

private func codexProbe(_ payload: String = #"{"ok":true}"#, extraEvent: String = "") -> String {
    """
    {"type":"thread.started","thread_id":"fixture"}
    {"type":"turn.started"}
    \(extraEvent){"type":"item.completed","item":{"type":"agent_message","id":"1","text":\(String(decoding: try! JSONEncoder().encode(payload), as: UTF8.self))}}
    {"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":0,"output_tokens":1}}
    """ + "\n"
}

@Test func providerQualificationRequiresTermsRouteEnableAndPaymentGuardBeforeAProbe() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let child = try files.script("printf '%s' '\(codexProbe())'")
    let service = ProviderQualificationService(process: ProviderProcess(storage: files.root), testExecutable: child, version: "0.179.0")
    #expect(await service.prepare(textRoute, authorization: approval(terms: false)).failure == .denied)
    #expect(await service.prepare(textRoute, authorization: approval(enabled: false)).failure == .denied)
    #expect(await service.prepare(textRoute, authorization: approval(editRoute)).failure == .denied)
    #expect(await service.prepare(textRoute, authorization: approval(noExtras: false)).failure == .notCleared)
    let request = try await service.prepare(textRoute, authorization: approval()).get()
    let wrong = ProviderOperation(id: UUID(), baseRevisionID: request.operation.baseRevisionID, route: textRoute,
                                  purpose: .qualification, prompt: request.operation.prompt)
    #expect(await service.qualify(request, authorization: approval(), consent: ProviderConsent(approving: wrong)).failure == .denied)
    #expect(await service.qualify(request, authorization: approval(enabled: false),
                                  consent: ProviderConsent(approving: request.operation)).failure == .denied)
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).count == 1)
}

@Test func probeStoresOnlyExactVersionAndExecutableEvidenceAfterANativeNoToolTerminal() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let child = try files.script("[ -n \"$(/bin/cat)\" ] || exit 10\nprintf '%s' '\(codexProbe())'")
    let process = ProviderProcess(storage: files.root)
    let service = ProviderQualificationService(process: process, testExecutable: child, version: "0.179.0")
    let request = try await service.prepare(textRoute, authorization: approval()).get()
    let proof = try await service.qualify(request, authorization: approval(), consent: ProviderConsent(approving: request.operation)).get()
    #expect(proof.version == "0.179.0")
    #expect(proof.route == textRoute)
    let relaunched = ProviderQualificationService(process: process, testExecutable: child, version: "0.179.0")
    #expect(await relaunched.hasEvidence(for: textRoute, authorization: approval()))
    #expect(!(await relaunched.hasEvidence(for: textRoute, authorization: approval(enabled: false))))
    let otherVersion = ProviderQualificationService(process: process, testExecutable: child, version: "0.180.0")
    #expect(!(await otherVersion.hasEvidence(for: textRoute, authorization: approval())))
    let otherBinary = try files.script("printf '%s' '\(codexProbe())'")
    let replaced = ProviderQualificationService(process: process, testExecutable: otherBinary, version: "0.179.0")
    #expect(!(await replaced.hasEvidence(for: textRoute, authorization: approval())))
    let records = try FileManager.default.contentsOfDirectory(at: files.root.appending(path: "ProviderQualification"),
                                                               includingPropertiesForKeys: nil)
    let bytes = try Data(contentsOf: #require(records.first))
    let saved = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(Set(saved.keys) == ["vendor", "capability", "version", "binarySHA256", "policyRevision"])
    #expect(!String(decoding: bytes, as: UTF8.self).contains(request.operation.prompt))
    try Data("{\"binarySHA256\":\"corrupt\"}".utf8).write(to: try #require(records.first))
    #expect(!(await relaunched.hasEvidence(for: textRoute, authorization: approval())))
}

@Test func probeDoesNotRecordToolsWebOrInvalidSchema() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let attempts = [
        codexProbe(#"{"ok":"true"}"#), codexProbe(#"{"ok":true,"extra":1}"#),
        codexProbe(extraEvent: #"{"type":"item.completed","item":{"type":"web_search","id":"web"}}"# + "\n"),
        codexProbe(extraEvent: #"{"type":"item.completed","item":{"type":"command_execution","id":"shell"}}"# + "\n"),
    ]
    for stream in attempts {
        let child = try files.script("printf '%s' '\(stream)'")
        let service = ProviderQualificationService(process: ProviderProcess(storage: files.root), testExecutable: child, version: "0.180.0")
        let request = try await service.prepare(textRoute, authorization: approval()).get()
        #expect(await service.qualify(request, authorization: approval(),
                                      consent: ProviderConsent(approving: request.operation)).failure == .invalidOutput)
        #expect(!(await service.hasEvidence(for: textRoute, authorization: approval())))
    }
}

@Test func openCodeRouteHasNoContainmentProfileUntilGoSignInIsAvailable() throws {
    let route = try #require(ProviderRoute(provider: .opencode, capability: .text))
    #expect(NativeCLIProfile.forRoute(route) == nil)
    #expect(ProviderRoute(provider: .opencode, capability: .still) == nil)
}
