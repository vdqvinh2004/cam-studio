import Foundation
import StudioCore
import Testing
@testable import StudioProviders

private struct SceneBudgetChild {
    let files: FakeSceneBudgetDirectory
    let executable: ExecutableIdentity
    let countFile: URL

    static func make() throws -> (SceneBudgetChild, FakeSceneBudgetDirectory) {
        let files = try FakeSceneBudgetDirectory()
        let count = files.root.appending(path: "calls")
        let child = try files.script("""
            printf '%s\\n' "$1" >> "\(count.path)"
            printf ok
            """)
        return (SceneBudgetChild(files: files, executable: child, countFile: count), files)
    }

    func callCount() -> Int {
        guard let text = try? String(contentsOf: countFile, encoding: .utf8) else { return 0 }
        return text.split(separator: "\n").count
    }
}

private struct FakeSceneBudgetDirectory {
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

private let sceneTextRoute = ProviderRoute(provider: .codex, capability: .text)!
private let otherTextRoute = ProviderRoute(provider: .claude, capability: .text)!

private func sceneCodexProbe() throws -> String {
    let payload = String(decoding: try JSONEncoder().encode(#"{"ok":true}"#), as: UTF8.self)
    return """
    {"type":"thread.started","thread_id":"fixture"}
    {"type":"turn.started"}
    {"type":"item.completed","item":{"type":"agent_message","id":"1","text":\(payload)}}
    {"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":0,"output_tokens":1}}
    """ + "\n"
}

private func sceneOperation(_ prompt: String = "scene", route: ProviderRoute = sceneTextRoute) -> ProviderOperation {
    ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .plan, prompt: prompt)
}

private extension Result where Failure == ProviderFailure {
    var providerFailure: ProviderFailure? {
        guard case let .failure(failure) = self else { return nil }
        return failure
    }
}

@Suite struct SceneBudgetTests {
    /// One draft plus at most two follow-ups share one cap of three calls.
    @Test func attemptCapsDraftAndFollowUpsAtThreeSharedCalls() throws {
        var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        #expect(attempt.callCap == 3)
        try attempt.recordCall()
        try attempt.recordCall()
        try attempt.recordCall()
        #expect(attempt.callsUsed == 3)
        #expect(throws: SceneAttempt.Failure.callCapReached) {
            try attempt.recordCall()
        }
    }

    @Test func fakeChildRunsOnlyForRecordedApprovedCallsAndCountMatchesCallsMade() async throws {
        let (child, files) = try SceneBudgetChild.make()
        defer { files.clean() }
        let runner = ProviderProcess(storage: files.root)
        var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        for index in 1...3 {
            let operation = sceneOperation("call \(index)")
            try attempt.recordCall()
            let result = await runner.run(operation, consent: ProviderConsent(approving: operation),
                                          command: ProcessCommand(executable: child.executable, arguments: [String(index)]))
            let transcript = try result.get()
            #expect(transcript.exitStatus == 0)
            #expect(transcript.stdout == Data("ok".utf8))
        }
        #expect(attempt.callsUsed == 3)
        #expect(child.callCount() == attempt.callsUsed)
        #expect(throws: SceneAttempt.Failure.callCapReached) {
            try attempt.recordCall()
        }
        #expect(child.callCount() == 3)
    }

    @Test func noChildCallAfterCancelOrUncertainOutcome() async throws {
        let (child, files) = try SceneBudgetChild.make()
        defer { files.clean() }
        let runner = ProviderProcess(storage: files.root)

        var cancelled = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        let first = sceneOperation("first")
        try cancelled.recordCall()
        _ = try await runner.run(first, consent: ProviderConsent(approving: first),
                                 command: ProcessCommand(executable: child.executable, arguments: ["first"])).get()
        try cancelled.finish(.cancelled)
        #expect(throws: SceneAttempt.Failure.terminalOutcome) {
            try cancelled.recordCall()
        }
        #expect(child.callCount() == 1)

        let slow = try files.script("""
            printf '%s\\n' "$1" >> "\(child.countFile.path)"
            /bin/sleep 1
            printf late
            """)
        var uncertain = SceneAttempt(requestID: UUID(), baseRevisionID: UUID(), shotID: UUID(), style: .review)
        let second = sceneOperation("slow")
        try uncertain.recordCall()
        let timedOut = await runner.run(second, consent: ProviderConsent(approving: second),
                                        command: ProcessCommand(executable: slow, arguments: ["slow"]),
                                        timeout: .milliseconds(50))
        #expect(timedOut.providerFailure == .timeout)
        try uncertain.finish(.unknown)
        #expect(throws: SceneAttempt.Failure.terminalOutcome) {
            try uncertain.recordCall()
        }
        #expect(child.callCount() + 1 == 2)
    }

    /// A changed route or lost qualification is refused before the next child process starts.
    @Test func routeChangeOrQualificationLossIsRefusedBeforeAnotherFakeChildCall() async throws {
        let files = try FakeSceneBudgetDirectory()
        defer { files.clean() }
        let count = files.root.appending(path: "calls")
        let probe = try sceneCodexProbe()
        let child = SceneBudgetChild(files: files, executable: try files.script("""
            printf '%s\n' "$1" >> "\(count.path)"
            printf '%s' '\(probe)'
            """), countFile: count)
        let process = ProviderProcess(storage: files.root)
        let service = ProviderQualificationService(process: process, testExecutable: child.executable, version: "0.179.0")
        let authorization = ProviderAuthorization(route: sceneTextRoute, termsRead: true, enabled: true, paidFallbackDisabled: true)
        let prepared = try await service.prepare(sceneTextRoute, authorization: authorization).get()
        _ = try await service.qualify(prepared, authorization: authorization,
                                       consent: ProviderConsent(approving: prepared.operation)).get()
        let before = child.callCount()
        #expect(before == 1)
        let otherAuthorization = ProviderAuthorization(route: otherTextRoute, termsRead: true, enabled: true, paidFallbackDisabled: true)
        #expect(await service.authorizedInstallation(sceneTextRoute, authorization: otherAuthorization, explicitChoice: nil).providerFailure == .denied)
        #expect(await service.authorizedInstallation(sceneTextRoute,
                    authorization: ProviderAuthorization(route: sceneTextRoute, termsRead: true, enabled: false, paidFallbackDisabled: true),
                    explicitChoice: nil).providerFailure == .denied)
        let replaced = ProviderQualificationService(process: process, testExecutable: child.executable, version: "0.180.0")
        #expect(await replaced.authorizedInstallation(sceneTextRoute, authorization: authorization, explicitChoice: nil).providerFailure == .notCleared)
        #expect(child.callCount() == before)
    }

    @Test(.disabled("T051: SceneAuthoring.sceneRepair and sceneRevise shared 3-call budget is not implemented yet"))
    func sceneRepairAndSceneReviseShareTwoFollowUpCap() {
        Issue.record("Enable when T051 adds SceneAuthoring.sceneRepair and sceneRevise with the shared 3-call budget.")
    }

    @Test(.disabled("T051: SceneAuthoring.sceneRepair and sceneRevise are not implemented yet"))
    func sceneRepairAndSceneReviseStopAfterCancelOrUncertainOutcome() {
        Issue.record("Enable when T051 wires sceneRepair and sceneRevise cancellation and uncertain outcomes.")
    }

    @Test(.disabled("T051: SceneAuthoring.sceneRepair and sceneRevise are not implemented yet"))
    func sceneFollowUpsBeyondShownBatchCapNeedNewApprovalAndCallsMatchInvocations() {
        Issue.record("Enable when T051 enforces the shown batch cap, route/qualification rechecks and call counts for follow-ups.")
    }
}
