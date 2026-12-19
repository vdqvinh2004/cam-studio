import Darwin
import Foundation
import Testing
@testable import StudioProviders

private let text = ProviderRoute(provider: .claude, capability: .text)!

struct FakeProcessDirectory {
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

private final class ControlledProcessClock: @unchecked Sendable {
    private let lock = NSLock()
    private let base = SuspendingClock.now
    private var offset: Duration = .zero

    var elapsed: Duration { lock.withLock { offset } }
    var processClock: ProcessClock {
        ProcessClock(now: { [self] in lock.withLock { base.advanced(by: offset) } })
    }

    func advance(by duration: Duration) { lock.withLock { offset += duration } }
}

private final class AsyncSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var signaled = false
    private var waiter: CheckedContinuation<Void, Never>?

    var isSignaled: Bool { lock.withLock { signaled } }

    func signal() {
        let waiter = lock.withLock {
            signaled = true
            let waiter = self.waiter
            self.waiter = nil
            return waiter
        }
        waiter?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                if signaled { return true }
                waiter = continuation
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

private func operation(_ prompt: String = "Private $(false)\nTiếng Việt") -> ProviderOperation {
    ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: text, purpose: .plan, prompt: prompt)
}

@Test func privatePromptUsesStdinFreshScratchAndMinimalEnvironment() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let child = try files.script("""
        [ "$#" = 1 ] && [ "$1" = fixed ] || exit 10
        [ "$HOME" -ef . ] && [ "$TMPDIR" -ef . ] && [ ! . -ef / ] || exit 11
        [ -z "$(ls -A)" ] || exit 12
        [ -z "$OPENAI_API_KEY$ANTHROPIC_API_KEY$SSH_AUTH_SOCK" ] || exit 13
        printf 'secret prompt plus credential\\n' >&2
        exec /bin/cat
        """)
    let runner = ProviderProcess(storage: files.root)
    let request = operation()
    let result = try await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: child, arguments: ["fixed"])).get()
    #expect(result.exitStatus == 0)
    #expect(result.stdout == Data(request.prompt.utf8))
    #expect(result.stderrSummary == "[provider stderr omitted]")
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).count == 2)
}

@Test func mismatchedExpiredAndReusedConsentNeverSpawn() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let executable = try files.script("printf started")
    let command = ProcessCommand(executable: executable, arguments: [])
    let runner = ProviderProcess(storage: files.root)
    let request = operation()
    let consent = ProviderConsent(approving: request)
    let changed = ProviderOperation(id: request.id, baseRevisionID: request.baseRevisionID, route: request.route,
                                    purpose: request.purpose, prompt: "different")
    #expect(await runner.run(changed, consent: consent, command: command).failure == .denied)
    #expect(await runner.run(request, consent: ProviderConsent(approving: request, validFor: .zero),
                             command: command).failure == .denied)
    _ = try await runner.run(request, consent: consent, command: command).get()
    #expect(await runner.run(request, consent: consent, command: command).failure == .denied)
    let oversized = operation(String(repeating: "a", count: 65_537))
    #expect(await runner.run(oversized, consent: ProviderConsent(approving: oversized),
                             command: command).failure == .invalidOutput)
}

@Test(arguments: [ProviderPurpose.sceneDraft, .sceneRepair, .sceneRevise])
func scenePurposesRequireAnExactOneUseConsentAndKeepSeparateDeadline(purpose: ProviderPurpose) async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let executable = try files.script("exec /bin/cat")
    let changedExecutable = try files.script("exit 12")
    let command = ProcessCommand(executable: executable, arguments: [])
    let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
    let request = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: purpose, prompt: "approved scene")
    let runner = ProviderProcess(storage: files.root)
    let consent = ProviderConsent(approvingScene: request, identity: .init(executable: executable, version: "1.2.3")) { true }
    #expect(route.capability.timeout == .seconds(240))
    #expect(ProviderCapability.text.timeout == .seconds(120) && ProviderCapability.still.timeout == .seconds(300))
    #expect(ProviderRoute(provider: .opencode, capability: .scene) == nil)
    let wrongPurpose = ProviderOperation(id: request.id, baseRevisionID: request.baseRevisionID, route: route,
                                         purpose: .plan, prompt: request.prompt)
    #expect(await runner.run(wrongPurpose, consent: consent, command: command).failure == .denied)
    #expect(await runner.run(request, consent: ProviderConsent(approving: request), command: command).failure == .denied)
    #expect(await runner.run(request, consent: consent,
                             command: ProcessCommand(executable: changedExecutable, arguments: [])).failure == .denied)
    let result = try await runner.run(request, consent: consent, command: command).get()
    #expect(result.stdout == Data(request.prompt.utf8))
    #expect(await runner.run(request, consent: consent, command: command).failure == .denied)
}

@Test func outputLimitsDrainBothStreamsAndNegotiateNoRetry() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let runner = ProviderProcess(storage: files.root)
    let request = operation()
    let tooLong = try files.script("/usr/bin/head -c 262145 /dev/zero | /usr/bin/tr '\\000' a")
    let tooMuch = try files.script("/usr/bin/yes a")
    // Exercise a pipeline exiting near the limit as well as a child still flooding when stopped.
    for executable in [tooLong, tooLong] {
        let result = await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: executable, arguments: []))
        #expect(result.failure == .invalidOutput(at: "stdout", rule: "JSONL record too long"))
    }
    for executable in [tooMuch, tooMuch] {
        let result = await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: executable, arguments: []))
        #expect(result.failure == .invalidOutput(at: "stdout", rule: "transcript exceeds 2 MiB"))
    }
    let aboveReplyCap = try files.script("/usr/bin/head -c 200000 /dev/zero | /usr/bin/tr '\\000' a")
    let longLine = try await runner.run(request, consent: ProviderConsent(approving: request),
                                        command: ProcessCommand(executable: aboveReplyCap, arguments: [])).get()
    #expect(longLine.stdout.count == 200_000)
    let invalidUTF8 = try files.script("printf '\\377'")
    #expect(await runner.run(request, consent: ProviderConsent(approving: request),
                             command: ProcessCommand(executable: invalidUTF8, arguments: [])).failure
            == .invalidOutput(at: "stdout", rule: "expected UTF-8"))
    let ignored = try files.script("/usr/bin/head -c 3000000 /dev/zero >&2; printf done")
    let result = try await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: ignored, arguments: [])).get()
    #expect(result.stdout == Data("done".utf8))
    #expect(result.stderrSummary == "[provider stderr omitted]")
}

@Test func cancellationDiscardsLateTerminalAndReapsOwnedGroupOnly() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let child = try files.script("""
        trap 'printf late; exit 0' TERM
        /bin/sleep 20 &
        printf '%s %s' "$$" "$!" >"\(files.root.appending(path: "pids").path)"
        wait
        """)
    let unrelated = Process()
    unrelated.executableURL = URL(filePath: "/bin/sleep")
    unrelated.arguments = ["20"]
    try unrelated.run()
    defer { unrelated.terminate(); unrelated.waitUntilExit() }
    let runner = ProviderProcess(storage: files.root)
    let request = operation()
    let task = Task {
        await runner.run(request, consent: ProviderConsent(approving: request),
                         command: ProcessCommand(executable: child, arguments: []))
    }
    let pidsFile = files.root.appending(path: "pids")
    let clock = ContinuousClock()
    let limit = clock.now.advanced(by: .seconds(60))
    var pids: [pid_t] = []
    while clock.now < limit && pids.count != 2 {
        pids = (try? String(contentsOf: pidsFile, encoding: .utf8))?.split(separator: " ").compactMap { pid_t($0) } ?? []
        if pids.count != 2 { try await Task.sleep(for: .milliseconds(10)) }
    }
    if pids.count != 2 { task.cancel() }
    try #require(pids.count == 2)
    #expect(await ProviderProcess(storage: files.root).run(request, consent: ProviderConsent(approving: request),
                       command: ProcessCommand(executable: child, arguments: [])).failure == .busy)
    task.cancel()
    #expect(await task.value.failure == .cancelled)
    #expect(kill(pids[0], 0) == -1 && errno == ESRCH)
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pids[1]]
    var childStatus = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.size
    #expect(sysctl(&mib, 4, &childStatus, &size, nil, 0) == 0)
    #expect(size == 0 || childStatus.kp_proc.p_stat == SZOMB)
    #expect(unrelated.isRunning)
    let next = try files.script("printf next")
    let result = try await ProviderProcess(storage: files.root).run(request, consent: ProviderConsent(approving: request),
                     command: ProcessCommand(executable: next, arguments: [])).get()
    #expect(result.stdout == Data("next".utf8))
}

@Test func fakeChildSleepingPastDeadlineIsStoppedWithinDeadlinePlusGrace() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let clock = ControlledProcessClock()
    let runner = ProviderProcess(storage: files.root, clock: clock.processClock)
    let request = operation()
    let timeout: Duration = .milliseconds(500)
    let child = try files.script("exec /bin/sleep 30")
    let running = AsyncSignal()
    let finished = AsyncSignal()
    let invocation = Task {
        let result = await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: child, arguments: []), timeout: timeout) { stage in
            if case .running = stage { running.signal() }
        }
        finished.signal()
        return result
    }
    await running.wait()
    #expect(!finished.isSignaled)
    clock.advance(by: timeout)
    let result = await invocation.value
    #expect(finished.isSignaled)
    #expect(result.failure == .timeout)
    #expect(clock.elapsed == timeout)
    #expect(clock.elapsed <= timeout + ProviderProcess.killGrace)
}

@Test func deadlineRejectsLateOutputAndSpawnFailureIsNotAnAdmissionLockout() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let runner = ProviderProcess(storage: files.root)
    let request = operation()
    let late = try files.script("/bin/sleep 1; printf success")
    #expect(await runner.run(request, consent: ProviderConsent(approving: request),
                             command: ProcessCommand(executable: late, arguments: []), timeout: .milliseconds(50)).failure == .timeout)
    let missingInterpreter = files.root.appending(path: "broken")
    try Data("#!/nonexistent/camstudio-fake-shell\n".utf8).write(to: missingInterpreter)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: missingInterpreter.path)
    let broken = try #require(ExecutableIdentity.inspect(missingInterpreter))
    #expect(await runner.run(request, consent: ProviderConsent(approving: request),
                             command: ProcessCommand(executable: broken, arguments: [])).failure == .providerUnavailable)
    let next = try files.script("printf next")
    #expect(await runner.run(request, consent: ProviderConsent(approving: request),
                             command: ProcessCommand(executable: next, arguments: [])).failure == nil)
}

@Test func uncertainOwnershipSurvivesNewRunnerAndMissingEvidenceFailsClosed() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let command = ProcessCommand(executable: try files.script("printf done"), arguments: [])
    let request = operation()
    let runner = ProviderProcess(storage: files.root, confirmCleanup: { _ in false })
    #expect(await runner.run(request, consent: ProviderConsent(approving: request), command: command).failure == .ownershipUncertain)
    let scratchLeft = try FileManager.default.contentsOfDirectory(atPath: files.root.path).filter { $0.hasPrefix("Attempt-") }
    #expect(scratchLeft.count == 1)
    let reopened = ProviderProcess(storage: files.root)
    let recovered = await reopened.run(request, consent: ProviderConsent(approving: request), command: command)
    #expect(try recovered.get().stdout == Data("done".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.root.path).filter { $0.hasPrefix("Attempt-") }.isEmpty)
    // Simulate external loss of the admitted record, not an approved state transition.
    try FileManager.default.removeItem(at: files.root.appending(path: "ProviderAdmission/state"))
    #expect(await reopened.run(request, consent: ProviderConsent(approving: request), command: command).failure == .ownershipUncertain)
}

extension Result where Failure == ProviderFailure {
    var failure: ProviderFailure? {
        guard case let .failure(failure) = self else { return nil }
        return failure
    }
}
