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

@Test func preparedProbeRefusesAChangedBinaryOrVersionBeforeAdmission() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let original = try files.script("exit 12")
    let replacement = try files.script("exit 13")
    let process = ProviderProcess(storage: files.root)
    let service = ProviderQualificationService(process: process, testExecutable: original, version: "0.179.0")
    let request = try await service.prepare(textRoute).get()
    for (binary, version) in [(replacement, "0.179.0"), (original, "0.180.0")] {
        let changed = ProviderQualificationService(process: process, testExecutable: binary, version: version)
        #expect(await changed.qualify(request, authorization: approval(),
                                      consent: ProviderConsent(approving: request.operation)).failure == .notCleared)
    }
    #expect(!FileManager.default.fileExists(atPath: files.root.appending(path: "ProviderAdmission").path))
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
    let attempts: [(String, ProviderFailure)] = [
        (codexProbe(#"{"ok":"true"}"#), .invalidOutput(at: "$.ok", rule: "expected boolean")),
        (codexProbe(#"{"ok":true,"extra":1}"#), .invalidOutput(at: "$", rule: "additional property not allowed")),
        (codexProbe(extraEvent: #"{"type":"item.completed","item":{"type":"web_search","id":"web"}}"# + "\n"), .invalidOutput),
        (codexProbe(extraEvent: #"{"type":"item.completed","item":{"type":"command_execution","id":"shell"}}"# + "\n"), .invalidOutput),
    ]
    for (stream, expected) in attempts {
        let child = try files.script("printf '%s' '\(stream)'")
        let service = ProviderQualificationService(process: ProviderProcess(storage: files.root), testExecutable: child, version: "0.180.0")
        let request = try await service.prepare(textRoute, authorization: approval()).get()
        #expect(await service.qualify(request, authorization: approval(),
                                      consent: ProviderConsent(approving: request.operation)).failure == expected)
        #expect(!(await service.hasEvidence(for: textRoute, authorization: approval())))
    }
}

@Test func openCodeProfileKeepsGoLiveQualificationClosed() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let route = try #require(ProviderRoute(provider: .opencode, capability: .text))
    #expect(NativeCLIProfile.forRoute(route) == .opencode)
    #expect(ProviderRoute(provider: .opencode, capability: .still) == nil)
    let service = ProviderQualificationService(storage: files.root)
    #expect(await service.prepare(route, authorization: approval(route)).failure == .signInNeeded)
    #expect(!(await service.hasEvidence(for: route, authorization: approval(route))))
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).isEmpty)
}

@Test func openCodeFakeChildUsesPrivateConfigFixedArgumentsAndOnlyStdin() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let outside = files.root.appending(path: "outside")
    try Data("not readable\n".utf8).write(to: outside)
    let route = try #require(ProviderRoute(provider: .opencode, capability: .text))
    let profile = try #require(NativeCLIProfile.forRoute(route))
    let request = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .qualification,
                                    prompt: ProviderQualificationService.prompt(for: .qualification) ?? "")
    let argv = TextCLICommand.arguments(for: .opencode, schema: Data())
    #expect(argv == ["run", "--standalone", "--format", "json", "--model", "opencode-go/kimi-k3",
                     "--agent", "camstudio", "--title", "CamStudio", "--archived"])
    let child = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
    let script = """
        [ "$#" = 11 ] && [ "$1" = run ] && [ "${11}" = --archived ] || exit 10
        [ "$HOME" -ef . ] && [ "$TMPDIR" -ef . ] && [ "$OPENCODE_CONFIG_DIR" -ef . ] || exit 11
        [ "$OPENCODE_DISABLE_FREE_MODELS" = 1 ] && [ -r opencode.json ] || exit 12
        if IFS= read -r outside < ../outside; then exit 13; fi
        IFS= read -r prompt || :
        printf '%s' "$prompt"
        """
    let result: Result<ProviderTranscript, ProviderFailure> = await ProviderProcess(storage: files.root)
        .run(request, consent: ProviderConsent(approving: request),
        command: ProcessCommand(executable: child, arguments: ["-f", "-c", script, "fixture"] + argv, native: profile),
        progress: { _ in }, prepare: { scratch in
            let launch = profile.launch(executable: child.url, arguments: argv, scratch: scratch)
            #expect(launch?.env.compactMap { $0.split(separator: "=", maxSplits: 1).first.map(String.init) }
                == ["HOME", "OPENCODE_CONFIG_DIR", "OPENCODE_DISABLE_FREE_MODELS", "TMPDIR", "PATH", "LANG"])
            return OpenCodeProfile.prepare(scratch)
        }, finish: { transcript, scratch in
            let file = scratch.appending(path: "opencode.json")
            guard let bytes = try? Data(contentsOf: file), let config = try? ProviderJSON.object(bytes) else {
                return .failure(.invalidOutput)
            }
            let assets = config["mcp"] as? [String: [String: String]]
            #expect(assets == ["servers": [:]])
            #expect(config["plugins"] as? [String] == [])
            let agent = (config["agents"] as? [String: [String: Any]])?["camstudio"]
            #expect(ProviderJSON.integer(agent?["steps"]) == 1)
            #expect(agent?["permissions"] as? [[String: String]] == [["action": "*", "resource": "*", "effect": "deny"]])
            let policies = config["policies"] as? [[String: String]] ?? []
            for action in ["tool.use", "mcp.use", "skill.use", "plugin.use", "websearch.use"] {
                #expect(policies.contains(["action": action, "resource": "*", "effect": "deny"]))
            }
            return .success(transcript)
        })
    let transcript = try result.get()
    #expect(transcript.exitStatus == 0)
    #expect(transcript.stdout == Data(request.prompt.utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).sorted() == ["ProviderAdmission", "outside"])
}
