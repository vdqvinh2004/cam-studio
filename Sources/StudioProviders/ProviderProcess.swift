import Darwin
import Foundation

struct ProcessCommand: Sendable {
    let executable: ExecutableIdentity
    let arguments: [String]
    var native: NativeCLIProfile? = nil
}

struct ProviderTranscript: Sendable {
    let exitStatus: Int32
    let stdout: Data
    let stderrSummary: String?
}

struct ProviderProcess: Sendable {
    let storage: URL
    private let confirmCleanup: @Sendable (pid_t) -> Bool

    init(storage: URL, confirmCleanup: @escaping @Sendable (pid_t) -> Bool = { _ in true }) {
        self.storage = storage
        self.confirmCleanup = confirmCleanup
    }

    func run(_ operation: ProviderOperation, consent: ProviderConsent, command: ProcessCommand,
             timeout: Duration? = nil, progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async
        -> Result<ProviderTranscript, ProviderFailure> {
        await run(operation, consent: consent, command: command, timeout: timeout, progress: progress) { transcript, _ in
            .success(transcript)
        }
    }

    func run<Artifact: Sendable>(_ operation: ProviderOperation, consent: ProviderConsent, command: ProcessCommand,
                                 timeout: Duration? = nil, progress: @escaping @Sendable (ProviderProgress) -> Void,
                                 prepare: @escaping @Sendable (URL) -> ProviderFailure? = { _ in nil },
                                 finish: @escaping @Sendable (ProviderTranscript, URL) -> Result<Artifact, ProviderFailure>) async
        -> Result<Artifact, ProviderFailure> {
        let worker = Task.detached {
            Result { () throws(ProviderFailure) -> Artifact in
                try execute(operation, consent: consent, command: command, timeout: timeout, progress: progress,
                            prepare: prepare, finish: finish)
            }
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    private func execute<Artifact>(_ operation: ProviderOperation, consent: ProviderConsent, command: ProcessCommand,
                                   timeout: Duration?, progress: @Sendable (ProviderProgress) -> Void,
                                   prepare: (URL) -> ProviderFailure?,
                                   finish: (ProviderTranscript, URL) -> Result<Artifact, ProviderFailure>)
        throws(ProviderFailure) -> Artifact {
        guard !Task.isCancelled else { throw .cancelled }
        guard operation.purpose.capability == operation.route.capability,
              operation.route.capability == .still || operation.attachmentDigests.isEmpty,
              // A probe runs only its own fixed prompt, with no attachments, on its own capability.
              !operation.purpose.isQualification
                  || (operation.attachmentDigests.isEmpty
                      && operation.prompt == ProviderQualificationService.prompt(for: operation.purpose)),
              consent.consume(for: operation, executable: command.executable) else { throw .denied }
        var spawned = false
        defer { if !spawned { consent.reportNotStarted() } }
        let stdin = Data(operation.prompt.utf8.prefix(65_537))
        guard !stdin.isEmpty, stdin.count <= 65_536 else { throw .invalidOutput }
        let deadline = ContinuousClock.now.advanced(by: min(timeout ?? operation.route.capability.timeout,
                                                             operation.route.capability.timeout))
        let admission = try Admission(storage: storage)
        // close() alone keeps the flock while another thread's concurrent posix_spawn briefly shares the fd table.
        defer { flock(admission.fd, LOCK_UN); close(admission.fd) }

        let scratch = storage.resolvingSymlinksInPath().appending(path: "Attempt-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard mkdir(scratch.path, 0o700) == 0 else { throw .providerUnavailable }
        var safeToRemoveScratch = true
        defer { if safeToRemoveScratch { try? FileManager.default.removeItem(at: scratch) } }
        if let failure = prepare(scratch) { throw failure }
        let pipes = try JobPipes()
        defer { pipes.closeAll() }
        guard ExecutableIdentity.inspect(command.executable.url) == command.executable else { throw .notCleared }
        guard !Task.isCancelled else { throw .cancelled }
        guard ContinuousClock.now < deadline else { throw .timeout }
        guard admission.persist("C") else { throw .ownershipUncertain }

        let pid: pid_t
        do throws(ProviderFailure) {
            guard !Task.isCancelled else { throw .cancelled }
            guard ContinuousClock.now < deadline else { throw .timeout }
            pid = try pipes.spawn(command, in: scratch)
        } catch {
            // No child PID was returned; nothing can still own this admission.
            guard admission.persist("R") else { throw .ownershipUncertain }
            throw error
        }
        spawned = true
        consent.reportSpawned()
        progress(.running)
        let result = pipes.collect(pid, input: stdin, until: deadline, progress: progress)
        guard pipes.stopAndReap(pid), confirmCleanup(pid) else {
            safeToRemoveScratch = false
            throw .unknownCompletion
        }
        guard admission.persist("R") else { throw .ownershipUncertain }
        guard !Task.isCancelled else { throw .cancelled }
        let transcript = try result.get()
        guard ContinuousClock.now < deadline else { throw .timeout }
        let artifact = finish(transcript, scratch)
        guard !Task.isCancelled else { throw .cancelled }
        guard ContinuousClock.now < deadline else { throw .timeout }
        return try artifact.get()
    }
}

/// The directory's existence distinguishes a new profile from one missing its state file.
/// One stable locked inode serializes attempts across windows and app processes.
private struct Admission {
    let fd: Int32

    init(storage: URL) throws(ProviderFailure) {
        let parent = open(storage.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard parent >= 0 else { throw .ownershipUncertain }
        defer { close(parent) }
        var info = stat()
        guard fstat(parent, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0 else {
            throw .ownershipUncertain
        }
        let created = mkdirat(parent, "ProviderAdmission", 0o700) == 0
        guard created || errno == EEXIST else { throw .ownershipUncertain }
        let directory = openat(parent, "ProviderAdmission", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard directory >= 0 else { throw .ownershipUncertain }
        defer { close(directory) }
        guard fstat(directory, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else {
            throw .ownershipUncertain
        }
        fd = openat(directory, "state", O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (created ? O_CREAT | O_EXCL : 0), 0o600)
        guard fd >= 0 else { throw .ownershipUncertain }
        var keep = false
        defer { if !keep { flock(fd, LOCK_UN); close(fd) } }
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o777 == 0o600, info.st_nlink == 1 else { throw .ownershipUncertain }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { throw errno == EWOULDBLOCK ? .busy : .ownershipUncertain }
        if created {
            // First publish the directory and inode. Later transitions only update the one byte.
            guard persist("R"), fsync(directory) == 0, fsync(parent) == 0 else { throw .ownershipUncertain }
        } else {
            var bytes: [UInt8] = [0, 0]
            guard pread(fd, &bytes, bytes.count, 0) == 1, bytes[0] == Character("R").asciiValue else {
                throw .ownershipUncertain
            }
        }
        keep = true
    }

    func persist(_ state: Character) -> Bool {
        var byte = state.asciiValue!
        return pwrite(fd, &byte, 1, 0) == 1 && fsync(fd) == 0 && fcntl(fd, F_FULLFSYNC) == 0
    }
}

/// Confined to one worker; the PID stays unreaped until signaling its private process group is finished.
private final class JobPipes {
    private var ends: [Int32] = [] // child stdin, parent stdin, parent stdout, child stdout, parent stderr, child stderr

    init() throws(ProviderFailure) {
        for _ in 0..<3 {
            var pair = [Int32](repeating: -1, count: 2)
            guard pipe(&pair) == 0 else { closeAll(); throw .providerUnavailable }
            for member in pair {
                let copy = fcntl(member, F_DUPFD_CLOEXEC, 3)
                close(member)
                ends.append(copy)
            }
        }
        guard ends.allSatisfy({ $0 >= 0 }), fcntl(ends[1], F_SETNOSIGPIPE, 1) == 0,
              [1, 2, 4].allSatisfy({ fcntl(ends[$0], F_SETFL, O_NONBLOCK) == 0 }) else {
            closeAll()
            throw .providerUnavailable
        }
    }

    func closeAll() { for index in ends.indices { closeEnd(index) } }

    private func closeEnd(_ index: Int) {
        if ends[index] >= 0 { close(ends[index]); ends[index] = -1 }
    }

    func spawn(_ command: ProcessCommand, in scratch: URL) throws(ProviderFailure) -> pid_t {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw .providerUnavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var flags: posix_spawnattr_t?
        guard posix_spawnattr_init(&flags) == 0 else { throw .providerUnavailable }
        defer { posix_spawnattr_destroy(&flags) }
        var signals = sigset_t()
        sigemptyset(&signals)
        sigaddset(&signals, SIGPIPE)
        sigaddset(&signals, SIGTERM)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        let settings = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        guard posix_spawnattr_setflags(&flags, settings) == 0,
              posix_spawnattr_setpgroup(&flags, 0) == 0,
              posix_spawnattr_setsigdefault(&flags, &signals) == 0,
              posix_spawnattr_setsigmask(&flags, &unblocked) == 0,
              posix_spawn_file_actions_addchdir(&actions, scratch.path) == 0,
              posix_spawn_file_actions_adddup2(&actions, ends[0], STDIN_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, ends[3], STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, ends[5], STDERR_FILENO) == 0 else { throw .providerUnavailable }

        let executable: String, arguments: [String], environment: [String]
        if let native = command.native {
            guard let launch = native.launch(executable: command.executable.url, arguments: command.arguments, scratch: scratch) else {
                throw .notCleared
            }
            (executable, arguments, environment) = launch
        } else {
            executable = command.executable.url.path
            arguments = command.arguments
            environment = ["HOME=\(scratch.path)", "TMPDIR=\(scratch.path)", "PATH=/usr/bin:/bin", "LANG=en_US.UTF-8"]
        }
        let args = ([executable] + arguments).map { strdup($0) } + [nil]
        let env = environment.map { strdup($0) } + [nil]
        defer { for pointer in args + env { free(pointer) } }
        guard args.dropLast().allSatisfy({ $0 != nil }), env.dropLast().allSatisfy({ $0 != nil }) else {
            throw .providerUnavailable
        }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable, &actions, &flags, args, env) == 0 else { throw .providerUnavailable }
        for index in [0, 3, 5] { closeEnd(index) }
        return pid
    }

    func collect(_ pid: pid_t, input: Data, until deadline: ContinuousClock.Instant,
                 progress: (ProviderProgress) -> Void) -> Result<ProviderTranscript, ProviderFailure> {
        var output = Data(), lineSize = 0, sent = 0
        var sawStderr = false
        var buffer = [UInt8](repeating: 0, count: 8192)
        while !Task.isCancelled && ContinuousClock.now < deadline {
            let status = terminalStatus(pid)
            if case .failure = status { return .failure(.unknownCompletion) }
            if ends[2] == -1, ends[4] == -1, case .success(let exit?) = status {
                guard sent == input.count else { return .failure(.invalidOutput(at: "stdin", rule: "short stdin write")) }
                guard String(data: output, encoding: .utf8) != nil else {
                    return .failure(.invalidOutput(at: "stdout", rule: "expected UTF-8"))
                }
                return .success(ProviderTranscript(exitStatus: exit, stdout: output,
                                                   stderrSummary: sawStderr ? "[provider stderr omitted]" : nil))
            }
            var watched = [pollfd(fd: ends[1], events: Int16(POLLOUT), revents: 0),
                           pollfd(fd: ends[2], events: Int16(POLLIN), revents: 0),
                           pollfd(fd: ends[4], events: Int16(POLLIN), revents: 0)]
            if poll(&watched, nfds_t(watched.count), 20) < 0 {
                if errno == EINTR { continue }
                return .failure(.unknownCompletion)
            }
            if watched[0].revents != 0 {
                let count = input.withUnsafeBytes { write(ends[1], $0.baseAddress!.advanced(by: sent), input.count - sent) }
                if count > 0 { sent += count }
                if sent == input.count || (count < 0 && errno != EAGAIN && errno != EINTR) { closeEnd(1) }
            }
            for (watch, index) in [(1, 2), (2, 4)] where watched[watch].revents != 0 {
                let count = read(ends[index], &buffer, buffer.count)
                if count == 0 { closeEnd(index); continue }
                if count < 0 {
                    if errno == EAGAIN || errno == EINTR { continue }
                    return .failure(.unknownCompletion)
                }
                if index == 4 { sawStderr = true; continue }
                if output.isEmpty { progress(.receivingOutput) }
                guard output.count + count <= 2_097_152 else {
                    return .failure(.invalidOutput(at: "stdout", rule: "transcript exceeds 2 MiB"))
                }
                for byte in buffer.prefix(count) {
                    if byte == 10 { lineSize = 0 } else { lineSize += 1 }
                    guard lineSize <= ProviderJSON.maxLineBytes else {
                        return .failure(.invalidOutput(at: "stdout", rule: "JSONL record too long"))
                    }
                }
                output.append(contentsOf: buffer.prefix(count))
            }
        }
        return .failure(Task.isCancelled ? .cancelled : .timeout)
    }

    func stopAndReap(_ pid: pid_t) -> Bool {
        closeEnd(1)
        // In production, each qualified runtime must prove that owned children cannot leave this group.
        guard pid > 1 else { return false }
        let limit = ContinuousClock.now.advanced(by: .seconds(1))
        var buffer = [UInt8](repeating: 0, count: 8192)
        while ContinuousClock.now < limit {
            for index in [2, 4] where ends[index] >= 0 {
                if read(ends[index], &buffer, buffer.count) == 0 { closeEnd(index) }
            }
            guard case .success(let terminal) = terminalStatus(pid) else { return false }
            if terminal != nil, Self.groupStopped(pid) {
                var status: Int32 = 0
                if waitpid(pid, &status, WNOHANG) == pid { return true }
            } else {
                // Darwin may return EPERM for a group whose last members are exiting. Only observed cleanup opens admission.
                _ = kill(-pid, SIGKILL)
            }
            usleep(10_000)
        }
        return false
    }

    private func terminalStatus(_ pid: pid_t) -> Result<Int32?, ProviderFailure> {
        var info = siginfo_t()
        guard waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 else {
            return errno == EINTR ? .success(nil) : .failure(.unknownCompletion)
        }
        guard info.si_pid == pid else { return .success(nil) }
        return .success(info.si_code == CLD_EXITED ? info.si_status : -info.si_status)
    }

    private static func groupStopped(_ pid: pid_t) -> Bool {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PGRP, pid]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0, size < 4 * 1024 * 1024 else { return false }
        var members = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 1)
        size = members.count * MemoryLayout<kinfo_proc>.stride
        return sysctl(&mib, 4, &members, &size, nil, 0) == 0 && size % MemoryLayout<kinfo_proc>.stride == 0
            && !members.prefix(size / MemoryLayout<kinfo_proc>.stride).contains { $0.kp_proc.p_stat != SZOMB }
    }
}
