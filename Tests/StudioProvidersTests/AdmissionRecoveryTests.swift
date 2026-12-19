import Darwin
import Foundation
import Testing
@testable import StudioProviders

private let textRoute = ProviderRoute(provider: .claude, capability: .text)!

private func request() -> ProviderOperation {
    ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: textRoute, purpose: .plan, prompt: "next")
}

private func makeScratch(in root: URL, id: UUID) throws -> URL {
    let url = root.resolvingSymlinksInPath().appending(path: "Attempt-\(id.uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try Data("old".utf8).write(to: url.appending(path: "payload"))
    return url
}

private func writeAdmissionState(in root: URL, bytes: [UInt8]) throws {
    let directory = root.appending(path: "ProviderAdmission", directoryHint: .isDirectory)
    if !FileManager.default.fileExists(atPath: directory.path) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    let state = directory.appending(path: "state")
    try Data(bytes).write(to: state)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: state.path)
}

private func claimedState(_ record: AdmissionRecord) -> [UInt8] {
    [Character("C").asciiValue!] + record.encodedBody()
}

private func stateBytes(in root: URL) throws -> [UInt8] {
    try Array(Data(contentsOf: root.appending(path: "ProviderAdmission/state")))
}

private func spawnGrouped(_ executable: String, _ arguments: [String], inheriting fd: Int32? = nil) throws -> pid_t {
    var flags: posix_spawnattr_t?
    guard posix_spawnattr_init(&flags) == 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { posix_spawnattr_destroy(&flags) }
    guard posix_spawnattr_setflags(&flags, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
          posix_spawnattr_setpgroup(&flags, 0) == 0 else { throw CocoaError(.fileWriteUnknown) }
    var actions: posix_spawn_file_actions_t?
    guard posix_spawn_file_actions_init(&actions) == 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let fd {
        // A distinct destination clears close-on-exec on the child's copy.
        let childFD: Int32 = fd == 9 ? 8 : 9
        guard posix_spawn_file_actions_adddup2(&actions, fd, childFD) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
    let strings = ([executable] + arguments).map { strdup($0) } + [nil]
    defer { for value in strings { free(value) } }
    var pid: pid_t = 0
    guard posix_spawn(&pid, executable, &actions, &flags, strings, environ) == 0 else {
        throw CocoaError(.fileWriteUnknown)
    }
    return pid
}

private func deadProcessGroup() throws -> pid_t {
    let pid = try spawnGrouped("/usr/bin/true", [])
    var status: Int32 = 0
    _ = waitpid(pid, &status, 0)
    guard SystemProcess.startTime(of: pid) == .absent, kill(-pid, 0) == -1, errno == ESRCH else {
        throw CocoaError(.fileWriteUnknown)
    }
    return pid
}

private func startTime(of pid: pid_t) throws -> ProcessStartTime {
    try #require(SystemProcess.startTime(of: pid).found)
}

private func stopGroup(_ pid: pid_t) {
    _ = kill(-pid, SIGKILL)
    var status: Int32 = 0
    _ = waitpid(pid, &status, 0)
}

private func mtimeStart() -> ProcessStartTime {
    ProcessStartTime(seconds: 1, microseconds: 0)
}

private func runCommand(storage: URL, executable: ExecutableIdentity) async -> Result<ProviderTranscript, ProviderFailure> {
    let operation = request()
    return await ProviderProcess(storage: storage).run(operation, consent: ProviderConsent(approving: operation),
                                                       command: ProcessCommand(executable: executable, arguments: []))
}

@Suite(.serialized) struct AdmissionRecoveryTests {
    @Test func staleOwnedStateWithDeadGroupRecoversAndRemovesOnlyMatchingScratch() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let attempt = UUID(), other = UUID()
        let stale = try makeScratch(in: files.root, id: attempt)
        let unrelated = try makeScratch(in: files.root, id: other)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: try deadProcessGroup(), start: mtimeStart()))
        try writeAdmissionState(in: files.root, bytes: claimedState(record))
        #expect(ProviderAdmission.check(storage: files.root) == .blocked(.staleRecord))

        let script = try files.script("printf recovered")
        let result = await runCommand(storage: files.root, executable: script)
        #expect(try result.get().stdout == Data("recovered".utf8))
        #expect(try stateBytes(in: files.root) == [Character("R").asciiValue!])
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test func liveRecordedGroupStaysBlockedUntilItStops() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let pid = try spawnGrouped("/bin/sleep", ["30"])
        defer { if kill(pid, 0) == 0 { stopGroup(pid) } }
        let attempt = UUID()
        let scratch = try makeScratch(in: files.root, id: attempt)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: pid, start: try startTime(of: pid)))
        try writeAdmissionState(in: files.root, bytes: claimedState(record))
        #expect(ProviderAdmission.check(storage: files.root) == .blocked(.liveProcess))
        #expect(ProviderAdmission.recover(storage: files.root) == .blocked(.liveProcess))
        let marker = files.root.appending(path: "ran")
        let script = try files.script("printf ran > '\(marker.path)'")
        let result = await runCommand(storage: files.root, executable: script)
        #expect(result.failure == .ownershipUncertain)
        #expect(try stateBytes(in: files.root) == claimedState(record))
        #expect(FileManager.default.fileExists(atPath: scratch.path))
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        stopGroup(pid)
        #expect(ProviderAdmission.recover(storage: files.root) == .recovered)
        #expect(try stateBytes(in: files.root) == [Character("R").asciiValue!])
        #expect(!FileManager.default.fileExists(atPath: scratch.path))
    }

    @Test func reusedIdentifierWithDifferentStartTimeStaysBlocked() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let pid = try spawnGrouped("/bin/sleep", ["30"])
        defer { if kill(pid, 0) == 0 { stopGroup(pid) } }
        let attempt = UUID()
        _ = try makeScratch(in: files.root, id: attempt)
        let actual = try startTime(of: pid)
        let reused = ProcessStartTime(seconds: actual.seconds - 1, microseconds: actual.microseconds)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: pid, start: reused))
        try writeAdmissionState(in: files.root, bytes: claimedState(record))
        #expect(ProviderAdmission.check(storage: files.root) == .blocked(.processIdentityMismatch))
        #expect(ProviderAdmission.recover(storage: files.root) == .blocked(.processIdentityMismatch))
        let script = try files.script("printf shouldNotRun")
        let result = await runCommand(storage: files.root, executable: script)
        #expect(result.failure == .ownershipUncertain)
        #expect(try stateBytes(in: files.root) == claimedState(record))
    }

    @Test(arguments: [[UInt8(ascii: "C")], [UInt8(ascii: "C"), 0xEE], []])
    func unidentifiableStateRequiresProofOfRestart(bytes: [UInt8]) async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let scratch = try makeScratch(in: files.root, id: UUID())
        let boot = try #require(SystemProcess.bootSession())
        try writeAdmissionState(in: files.root, bytes: bytes)
        let initial: ProviderAdmissionBlock = bytes.count == 1 ? .legacyState : .unreadableState
        #expect(ProviderAdmission.check(storage: files.root) == .blocked(initial))

        // A legacy child need not retain any link to the scratch directory.
        let pid = try spawnGrouped("/bin/sleep", ["30"])
        defer { stopGroup(pid) }
        let marker = files.root.appending(path: "ran")
        let script = try files.script("printf ran > '\(marker.path)'")
        let blocked = await runCommand(storage: files.root, executable: script)
        #expect(blocked.failure == .ownershipUncertain)
        #expect(try stateBytes(in: files.root) == claimedState(.unidentified(boot: boot)))
        #expect(ProviderAdmission.recover(storage: files.root) == .blocked(.restartRequired))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(FileManager.default.fileExists(atPath: scratch.path))
    }

    @Test func recordFromPreviousBootRecoversWithoutDeletingUnidentifiedScratch() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let scratch = try makeScratch(in: files.root, id: UUID())
        let boot = try #require(SystemProcess.bootSession())
        let previousBoot = UUID()
        try #require(previousBoot != boot)
        try writeAdmissionState(in: files.root, bytes: claimedState(.unidentified(boot: previousBoot)))

        let script = try files.script("printf recovered")
        let recovered = await runCommand(storage: files.root, executable: script)
        #expect(try recovered.get().stdout == Data("recovered".utf8))
        #expect(try stateBytes(in: files.root) == [UInt8(ascii: "R")])
        #expect(FileManager.default.fileExists(atPath: scratch.path))
    }

    @Test func aGroupMemberKeepsAdmissionBlockedAfterLeaderExits() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let leader = try spawnGrouped("/bin/sh", ["-c", "/bin/sleep 30 &"])
        defer { _ = kill(-leader, SIGKILL) }
        var status: Int32 = 0
        try #require(waitpid(leader, &status, 0) == leader)
        try #require(SystemProcess.startTime(of: leader) == .absent)
        try #require(kill(-leader, 0) == 0)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: UUID(), pgid: leader, start: mtimeStart()))
        try writeAdmissionState(in: files.root, bytes: claimedState(record))
        #expect(ProviderAdmission.recover(storage: files.root) == .blocked(.liveProcess))
        #expect(try stateBytes(in: files.root) == claimedState(record))
    }

    @Test func recoveryKeepsFlockSerializationAcrossProcesses() async throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let attempt = UUID()
        _ = try makeScratch(in: files.root, id: attempt)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: try deadProcessGroup(), start: mtimeStart()))
        try writeAdmissionState(in: files.root, bytes: claimedState(record))
        let state = files.root.appending(path: "ProviderAdmission/state")
        let fd = open(state.path, O_RDWR | O_CLOEXEC)
        try #require(fd >= 0)
        var ownsFD = true
        defer { if ownsFD { close(fd) } }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        let holder = try spawnGrouped("/bin/sleep", ["30"], inheriting: fd)
        var holderRunning = true
        defer { if holderRunning { stopGroup(holder) } }
        close(fd)
        ownsFD = false
        #expect(ProviderAdmission.check(storage: files.root) == .active)
        #expect(ProviderAdmission.recover(storage: files.root) == .active)
        let script = try files.script("printf blocked")
        let result = await runCommand(storage: files.root, executable: script)
        #expect(result.failure == .busy)
        stopGroup(holder)
        holderRunning = false
        #expect(ProviderAdmission.recover(storage: files.root) == .recovered)
    }

    @Test func interruptedClaimWithoutChildIdentityRequiresProofOfRestart() throws {
        let files = try FakeProcessDirectory()
        defer { files.clean() }
        let attempt = UUID()
        let scratch = try makeScratch(in: files.root, id: attempt)
        let boot = try #require(SystemProcess.bootSession())
        let previousBoot = UUID()
        try #require(previousBoot != boot)
        try writeAdmissionState(in: files.root, bytes: claimedState(.pending(attempt: attempt, boot: boot)))
        #expect(ProviderAdmission.recover(storage: files.root) == .blocked(.restartRequired))
        #expect(FileManager.default.fileExists(atPath: scratch.path))

        try writeAdmissionState(in: files.root, bytes: claimedState(.pending(attempt: attempt, boot: previousBoot)))
        #expect(ProviderAdmission.recover(storage: files.root) == .recovered)
        #expect(!FileManager.default.fileExists(atPath: scratch.path))
    }
}
