import Darwin
import Foundation

struct ProcessCommand: Sendable {
    let executable: ExecutableIdentity
    let arguments: [String]
    var native: NativeCLIProfile? = nil
    var piEventStream: Bool = false
}

struct ProviderTranscript: Sendable {
    let exitStatus: Int32
    let stdout: Data
    let stderrSummary: String?
}

struct ProcessClock: Sendable {
    let now: @Sendable () -> SuspendingClock.Instant

    static let live = ProcessClock(now: { .now })
}

struct ProviderProcess: Sendable {
    static let killGrace: Duration = .seconds(1)
    let storage: URL
    private let confirmCleanup: @Sendable (pid_t) -> Bool
    private let clock: ProcessClock

    init(storage: URL, confirmCleanup: @escaping @Sendable (pid_t) -> Bool = { _ in true },
         clock: ProcessClock = .live) {
        self.storage = storage
        self.confirmCleanup = confirmCleanup
        self.clock = clock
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
        // Suspending clock excludes Mac sleep so a sleeping host neither consumes the provider deadline nor inflates duration.
        let deadline = clock.now().advanced(by: min(timeout ?? operation.route.capability.timeout,
                                                    operation.route.capability.timeout))
        let admission = try Admission(storage: storage)
        // close() alone keeps the flock while another thread's concurrent posix_spawn briefly shares the fd table.
        defer { flock(admission.fd, LOCK_UN); close(admission.fd) }

        let attempt = UUID()
        let scratch = storage.resolvingSymlinksInPath().appending(path: "Attempt-\(attempt.uuidString)", directoryHint: .isDirectory)
        guard mkdir(scratch.path, 0o700) == 0 else { throw .providerUnavailable }
        var safeToRemoveScratch = true
        defer { if safeToRemoveScratch { try? FileManager.default.removeItem(at: scratch) } }
        if let failure = prepare(scratch) { throw failure }
        let pipes = try JobPipes()
        defer { pipes.closeAll() }
        guard command.executable.matchesCurrentFile(),
              command.native?.matchesRuntime(command.executable) != false else { throw .notCleared }
        guard !Task.isCancelled else { throw .cancelled }
        guard clock.now() < deadline else { throw .timeout }
        guard let boot = SystemProcess.bootSession(),
              admission.persistClaimed(attempt: attempt, boot: boot) else { throw .ownershipUncertain }

        let pid: pid_t
        do throws(ProviderFailure) {
            guard !Task.isCancelled else { throw .cancelled }
            guard clock.now() < deadline else { throw .timeout }
            pid = try pipes.spawn(command, in: scratch)
        } catch {
            // No child PID was returned; nothing can still own this admission.
            guard admission.persistReleased() else { throw .ownershipUncertain }
            throw error
        }
        // The spawn starts suspended: record its process group and leader start time before the provider can run.
        let stopUnrecorded = { () -> Bool in
            let stopped = pipes.stopAndReap(pid, clock: clock)
            safeToRemoveScratch = stopped
            return stopped && admission.persistReleased()
        }
        guard let start = SystemProcess.startTime(of: pid).found,
              admission.persistOwned(attempt: attempt, pgid: pid, start: start) else {
            guard stopUnrecorded() else {
                safeToRemoveScratch = false
                throw .ownershipUncertain
            }
            throw .providerUnavailable
        }
        guard kill(pid, SIGCONT) == 0 else {
            guard stopUnrecorded() else {
                safeToRemoveScratch = false
                throw .ownershipUncertain
            }
            throw .providerUnavailable
        }
        spawned = true
        consent.reportSpawned()
        progress(.running)
        let result = pipes.collect(pid, input: stdin, until: deadline, clock: clock, progress: progress,
                                   piEventStream: command.piEventStream)
        guard pipes.stopAndReap(pid, clock: clock), confirmCleanup(pid) else {
            safeToRemoveScratch = false
            throw .ownershipUncertain
        }
        guard admission.persistReleased() else { throw .ownershipUncertain }
        guard !Task.isCancelled else { throw .cancelled }
        let transcript = try result.get()
        guard clock.now() < deadline else { throw .timeout }
        let artifact = finish(transcript, scratch)
        guard !Task.isCancelled else { throw .cancelled }
        guard clock.now() < deadline else { throw .timeout }
        return try artifact.get()
    }
}

public enum ProviderAdmissionBlock: Equatable, Sendable {
    case staleRecord
    case liveProcess
    case processIdentityMismatch
    case processUnverified
    case legacyState
    case unreadableState
    case restartRequired
    case cleanupFailed
    case storageUnverified
}

public enum ProviderAdmissionCheck: Equatable, Sendable {
    case clear
    case active
    case blocked(ProviderAdmissionBlock)
}

public enum ProviderAdmissionRecovery: Equatable, Sendable {
    case clear
    case recovered
    case active
    case blocked(ProviderAdmissionBlock)
}

public enum ProviderAdmission {
    public static func check(storage: URL) -> ProviderAdmissionCheck {
        Admission.inspect(storage: storage)
    }

    public static func recover(storage: URL) -> ProviderAdmissionRecovery {
        Admission.recover(storage: storage)
    }
}

struct ProcessStartTime: Equatable, Sendable {
    let seconds: Int64
    let microseconds: Int32
}

enum SystemProcess {
    enum Lookup: Equatable, Sendable {
        case found(ProcessStartTime)
        case absent
        case unavailable

        var found: ProcessStartTime? {
            if case let .found(start) = self { return start }
            return nil
        }
    }

    static func bootSession() -> UUID? {
        var bytes = [UInt8](repeating: 0, count: 37)
        var size = bytes.count
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0,
              size == bytes.count, bytes.last == 0,
              let value = String(validating: bytes.dropLast(), as: UTF8.self) else { return nil }
        return UUID(uuidString: value)
    }

    static func startTime(of pid: pid_t) -> Lookup {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return .unavailable }
        if size == 0 { return .absent }
        guard size == MemoryLayout<kinfo_proc>.size, info.kp_proc.p_pid == pid else { return .unavailable }
        return .found(ProcessStartTime(seconds: Int64(info.kp_proc.p_starttime.tv_sec),
                                       microseconds: Int32(info.kp_proc.p_starttime.tv_usec)))
    }
}

struct AdmissionOwner: Equatable, Sendable {
    let attempt: UUID
    let pgid: pid_t
    let start: ProcessStartTime
}

enum AdmissionRecord: Equatable, Sendable {
    case pending(attempt: UUID, boot: UUID)
    case owned(AdmissionOwner)
    case unidentified(boot: UUID)

    // Header (4), kind (1), attempt UUID (36), process identity (16), boot UUID (36), checksum (4).
    private static let checksumOffset = 93
    static let bodySize = checksumOffset + 4
    static let fileSize = bodySize + 1

    func encodedBody() -> [UInt8] {
        let kind: UInt8, attempt: UUID?, owner: AdmissionOwner?, boot: UUID?
        switch self {
        case .pending(let id, let session):
            (kind, attempt, owner, boot) = (1, id, nil, session)
        case .owned(let value):
            (kind, attempt, owner, boot) = (2, value.attempt, value, nil)
        case .unidentified(let session):
            (kind, attempt, owner, boot) = (3, nil, nil, session)
        }
        var body = Array("CSR2".utf8) + [kind]
        body += attempt.map { Array($0.uuidString.utf8) } ?? Array(repeating: 0, count: 36)
        Self.appendUInt32(&body, UInt32(bitPattern: owner?.pgid ?? 0))
        Self.appendUInt64(&body, UInt64(bitPattern: owner?.start.seconds ?? 0))
        Self.appendUInt32(&body, UInt32(bitPattern: owner?.start.microseconds ?? 0))
        body += boot.map { Array($0.uuidString.utf8) } ?? Array(repeating: 0, count: 36)
        Self.appendUInt32(&body, Self.checksum(body))
        return body
    }

    static func parse(_ body: [UInt8]) -> AdmissionRecord? {
        guard body.count == bodySize, body.prefix(4).elementsEqual("CSR2".utf8),
              let stored = readUInt32(body, at: checksumOffset),
              stored == checksum(Array(body[..<checksumOffset])),
              let rawPID = readUInt32(body, at: 41), let rawSeconds = readUInt64(body, at: 45),
              let rawMicros = readUInt32(body, at: 53) else { return nil }
        let pgid = Int32(bitPattern: rawPID)
        let seconds = Int64(bitPattern: rawSeconds)
        let microseconds = Int32(bitPattern: rawMicros)
        let attemptField = body[5..<41]
        let bootField = body[57..<checksumOffset]
        let attempt = UUID(uuidString: String(decoding: attemptField, as: UTF8.self))
        let boot = UUID(uuidString: String(decoding: bootField, as: UTF8.self))
        let noProcess = pgid == 0 && seconds == 0 && microseconds == 0
        switch body[4] {
        case 1:
            guard noProcess, let attempt, let boot else { return nil }
            return .pending(attempt: attempt, boot: boot)
        case 2:
            guard let attempt, bootField.allSatisfy({ $0 == 0 }), pgid > 1, seconds > 0,
                  (0..<1_000_000).contains(microseconds) else { return nil }
            return .owned(AdmissionOwner(attempt: attempt, pgid: pgid,
                                         start: ProcessStartTime(seconds: seconds, microseconds: microseconds)))
        case 3:
            guard noProcess, attemptField.allSatisfy({ $0 == 0 }), let boot else { return nil }
            return .unidentified(boot: boot)
        default:
            return nil
        }
    }

    private static func appendUInt32(_ bytes: inout [UInt8], _ value: UInt32) {
        for shift in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func appendUInt64(_ bytes: inout [UInt8], _ value: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func readUInt32(_ bytes: [UInt8], at index: Int) -> UInt32? {
        guard bytes.count - index >= 4 else { return nil }
        return bytes[index..<index + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func readUInt64(_ bytes: [UInt8], at index: Int) -> UInt64? {
        guard bytes.count - index >= 8 else { return nil }
        return bytes[index..<index + 8].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in bytes { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return hash
    }
}

private enum AdmissionStateReading {
    case released
    case legacyC
    case unreadable
    case record(AdmissionRecord)
}

/// The directory's existence distinguishes a new profile from one missing its state file.
/// One stable locked inode serializes attempts across windows and app processes.
private struct Admission {
    let fd: Int32

    init(storage: URL) throws(ProviderFailure) {
        switch Self.openLocked(storage: storage, create: true) {
        case .active: throw .busy
        case .clear, .blocked: throw .ownershipUncertain
        case let .opened(fd, parent, reading):
            defer { close(parent) }
            if Self.recoverLocked(reading, fd: fd, parent: parent) != nil {
                flock(fd, LOCK_UN)
                close(fd)
                throw .ownershipUncertain
            }
            self.fd = fd
        }
    }

    func persistReleased() -> Bool { Self.writeStateReleased(fd: fd) }

    func persistClaimed(attempt: UUID, boot: UUID) -> Bool {
        Self.writeStateClaimed(fd: fd, record: .pending(attempt: attempt, boot: boot))
    }

    func persistOwned(attempt: UUID, pgid: pid_t, start: ProcessStartTime) -> Bool {
        Self.writeStateClaimed(fd: fd, record: .owned(AdmissionOwner(attempt: attempt, pgid: pgid, start: start)))
    }

    // MARK: Admission recovery

    private static func writeStateByte(_ byte: UInt8, fd: Int32) -> Bool {
        var value = byte
        guard pwrite(fd, &value, 1, 0) == 1 else { return false }
        return fsync(fd) == 0 && fcntl(fd, F_FULLFSYNC) == 0
    }

    static func writeStateReleased(fd: Int32) -> Bool {
        var byte = Character("R").asciiValue!
        guard pwrite(fd, &byte, 1, 0) == 1, ftruncate(fd, 1) == 0 else { return false }
        return fsync(fd) == 0 && fcntl(fd, F_FULLFSYNC) == 0
    }

    static func writeStateClaimed(fd: Int32, record: AdmissionRecord) -> Bool {
        let body = record.encodedBody()
        let written = body.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < body.count {
                let count = pwrite(fd, raw.baseAddress!.advanced(by: offset), body.count - offset, off_t(1 + offset))
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard written, ftruncate(fd, off_t(1 + body.count)) == 0,
              fsync(fd) == 0, fcntl(fd, F_FULLFSYNC) == 0 else { return false }
        return writeStateByte(Character("C").asciiValue!, fd: fd)
    }

    private static func readState(fd: Int32) -> AdmissionStateReading {
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .unreadable }
        var first: UInt8 = 0
        guard pread(fd, &first, 1, 0) == 1 else { return .unreadable }
        if first == Character("R").asciiValue, info.st_size == 1 { return .released }
        guard first == Character("C").asciiValue else { return .unreadable }
        if info.st_size == 1 { return .legacyC }
        guard info.st_size == off_t(AdmissionRecord.fileSize) else { return .unreadable }
        var bytes = [UInt8](repeating: 0, count: AdmissionRecord.fileSize)
        let count = bytes.withUnsafeMutableBytes { raw -> Int in
            var offset = 0
            while offset < raw.count {
                let got = pread(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset, off_t(offset))
                if got < 0 && errno == EINTR { continue }
                guard got > 0 else { return -1 }
                offset += got
            }
            return offset
        }
        guard count == AdmissionRecord.fileSize, bytes[0] == first, let record = AdmissionRecord.parse(Array(bytes[1...])) else {
            return .unreadable
        }
        return .record(record)
    }

    private enum GroupState { case dead, live, identityMismatch, unavailable }

    private static func groupState(for owner: AdmissionOwner) -> GroupState {
        switch SystemProcess.startTime(of: owner.pgid) {
        case .found(let start):
            return start == owner.start ? .live : .identityMismatch
        case .unavailable:
            return .unavailable
        case .absent:
            if kill(-owner.pgid, 0) == 0 { return .live }
            guard errno == ESRCH else { return .unavailable }
            // A PID may be reused by a process in a different group between the first lookup and kill.
            switch SystemProcess.startTime(of: owner.pgid) {
            case .absent: return .dead
            case .found(let start): return start == owner.start ? .live : .identityMismatch
            case .unavailable: return .unavailable
            }
        }
    }

    private static func bootBlock(since savedBoot: UUID) -> ProviderAdmissionBlock? {
        guard let current = SystemProcess.bootSession() else { return .storageUnverified }
        return current == savedBoot ? .restartRequired : nil
    }

    private static func recoverLocked(_ reading: AdmissionStateReading, fd: Int32, parent: Int32)
        -> ProviderAdmissionBlock? {
        let attempt: UUID?
        switch reading {
        case .released:
            return nil
        case .record(.pending(let id, let boot)):
            if let block = bootBlock(since: boot) { return block }
            attempt = id
        case .record(.owned(let owner)):
            switch groupState(for: owner) {
            case .dead: break
            case .live: return .liveProcess
            case .identityMismatch: return .processIdentityMismatch
            case .unavailable: return .processUnverified
            }
            attempt = owner.attempt
        case .record(.unidentified(let boot)):
            if let block = bootBlock(since: boot) { return block }
            attempt = nil
        case .legacyC, .unreadable:
            // With no reliable PID, a later boot is the proof. Record the baseline under flock.
            // Older builds also reject this record and cannot run while it is in place.
            guard let boot = SystemProcess.bootSession(),
                  writeStateClaimed(fd: fd, record: .unidentified(boot: boot)) else { return .storageUnverified }
            return .restartRequired
        }
        // Bare C and damaged records lack a trustworthy scratch ID. Leave their folders untouched.
        if let attempt {
            guard removeAttemptDirectory(parent: parent, name: "Attempt-\(attempt.uuidString)"),
                  fsync(parent) == 0 else { return .cleanupFailed }
        }
        guard writeStateReleased(fd: fd) else { return .storageUnverified }
        return nil
    }

    private static func removeAttemptDirectory(parent: Int32, name: String) -> Bool {
        var info = stat()
        if fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0 { return errno == ENOENT }
        var parentInfo = stat()
        guard fstat(parent, &parentInfo) == 0, info.st_dev == parentInfo.st_dev,
              info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              info.st_mode & 0o777 == 0o700 else { return false }
        let directory = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return false }
        var opened = stat()
        guard fstat(directory, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino else {
            close(directory)
            return false
        }
        let cleared = clearDirectory(directory, device: info.st_dev)
        close(directory)
        guard cleared else { return false }
        return unlinkat(parent, name, AT_REMOVEDIR) == 0 || errno == ENOENT
    }

    private static func clearDirectory(_ directory: Int32, device: dev_t) -> Bool {
        guard let names = directoryNames(directory) else { return false }
        for name in names {
            var info = stat()
            if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno == ENOENT { continue }
                return false
            }
            guard info.st_uid == getuid(), info.st_dev == device else { return false }
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(directory, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { return false }
                var opened = stat()
                let matches = fstat(child, &opened) == 0 && opened.st_dev == info.st_dev && opened.st_ino == info.st_ino
                let cleared = matches && clearDirectory(child, device: device)
                close(child)
                guard cleared, unlinkat(directory, name, AT_REMOVEDIR) == 0 else { return false }
            } else {
                guard unlinkat(directory, name, 0) == 0 else { return false }
            }
        }
        return true
    }

    private static func directoryNames(_ directory: Int32) -> [String]? {
        let streamFD = fcntl(directory, F_DUPFD_CLOEXEC, 3)
        guard streamFD >= 0 else { return nil }
        guard let stream = fdopendir(streamFD) else { close(streamFD); return nil }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else { return errno == 0 ? names : nil }
            let length = Int(entry.pointee.d_namlen)
            guard let name = withUnsafeBytes(of: entry.pointee.d_name, {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }) else { return nil }
            if name != ".", name != ".." { names.append(name) }
        }
    }

    // MARK: Read-only inspection and explicit user recovery

    private enum LockedState {
        case clear
        case active
        case blocked(ProviderAdmissionBlock)
        case opened(fd: Int32, parent: Int32, reading: AdmissionStateReading)
    }

    private static func openLocked(storage: URL, create: Bool = false) -> LockedState {
        let parent = open(storage.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        if parent < 0 { return errno == ENOENT ? .clear : .blocked(.storageUnverified) }
        var keepParent = false
        defer { if !keepParent { close(parent) } }
        var info = stat()
        guard fstat(parent, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0 else {
            return .blocked(.storageUnverified)
        }
        var created = false
        if create {
            created = mkdirat(parent, "ProviderAdmission", 0o700) == 0
            guard created || errno == EEXIST else { return .blocked(.storageUnverified) }
        }
        let directory = openat(parent, "ProviderAdmission", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        if directory < 0 {
            if errno == ENOENT { return .clear }
            return .blocked(.storageUnverified)
        }
        defer { close(directory) }
        guard fstat(directory, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else {
            return .blocked(.storageUnverified)
        }
        let flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (created ? O_CREAT | O_EXCL : 0)
        let fd = openat(directory, "state", flags, 0o600)
        guard fd >= 0 else { return .blocked(.storageUnverified) }
        var stateKept = false
        defer { if !stateKept { close(fd) } }
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o777 == 0o600, info.st_nlink == 1 else {
            return .blocked(.storageUnverified)
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            return errno == EWOULDBLOCK ? .active : .blocked(.storageUnverified)
        }
        if created {
            // Publish the directory and the stable lock inode before using it.
            guard writeStateReleased(fd: fd), fsync(directory) == 0, fsync(parent) == 0 else {
                flock(fd, LOCK_UN)
                return .blocked(.storageUnverified)
            }
        }
        stateKept = true
        keepParent = true
        return .opened(fd: fd, parent: parent, reading: readState(fd: fd))
    }

    static func inspect(storage: URL) -> ProviderAdmissionCheck {
        switch openLocked(storage: storage) {
        case .clear: return .clear
        case .active: return .active
        case .blocked(let block): return .blocked(block)
        case let .opened(fd, parent, reading):
            defer { flock(fd, LOCK_UN); close(fd); close(parent) }
            switch reading {
            case .released: return .clear
            case .legacyC: return .blocked(.legacyState)
            case .unreadable: return .blocked(.unreadableState)
            case .record(.pending(_, let boot)), .record(.unidentified(let boot)):
                return .blocked(bootBlock(since: boot) ?? .staleRecord)
            case .record(.owned(let owner)):
                switch groupState(for: owner) {
                case .dead: return .blocked(.staleRecord)
                case .live: return .blocked(.liveProcess)
                case .identityMismatch: return .blocked(.processIdentityMismatch)
                case .unavailable: return .blocked(.processUnverified)
                }
            }
        }
    }

    static func recover(storage: URL) -> ProviderAdmissionRecovery {
        switch openLocked(storage: storage) {
        case .clear: return .clear
        case .active: return .active
        case .blocked(let block): return .blocked(block)
        case let .opened(fd, parent, reading):
            defer { flock(fd, LOCK_UN); close(fd); close(parent) }
            if case .released = reading { return .clear }
            if let block = recoverLocked(reading, fd: fd, parent: parent) {
                return .blocked(block)
            }
            return .recovered
        }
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
        let settings = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF
            | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_START_SUSPENDED)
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

    func collect(_ pid: pid_t, input: Data, until deadline: SuspendingClock.Instant, clock: ProcessClock,
                 progress: (ProviderProgress) -> Void,
                 piEventStream: Bool = false) -> Result<ProviderTranscript, ProviderFailure> {
        var output = Data(), line = Data(), lineSize = 0, rawIndex = 0, retained = 0, sent = 0
        var sawStderr = false, sawOutput = false
        var buffer = [UInt8](repeating: 0, count: 8192)
        func consume(_ bytes: ArraySlice<UInt8>) -> ProviderFailure? {
            if !sawOutput, !bytes.isEmpty {
                sawOutput = true
                progress(.receivingOutput)
            }
            if piEventStream {
                for byte in bytes {
                    if byte != 10 {
                        lineSize += 1
                        guard lineSize <= ProviderJSON.maxLineBytes else {
                            return .invalidOutput(at: "stdout", rule: "JSONL record too long")
                        }
                        line.append(byte)
                        continue
                    }
                    let parsed = Result { () throws(ProviderFailure) -> [String: Any] in
                        try ProviderJSON.object(line, at: "stdout[\(rawIndex)]")
                    }
                    switch parsed {
                    case .failure(let failure): return failure
                    case .success(let record):
                        if record["type"] as? String == "message_update" {
                            guard PiProfile.validMessageUpdate(record) else { return .refused }
                        } else {
                            guard retained < 4096 else {
                                return .invalidOutput(at: "stdout", rule: "too many JSONL records")
                            }
                            guard output.count + line.count + 1 <= 2_097_152 else {
                                return .invalidOutput(at: "stdout", rule: "transcript exceeds 2 MiB")
                            }
                            output.append(line)
                            output.append(10)
                            retained += 1
                        }
                        rawIndex += 1
                    }
                    line.removeAll(keepingCapacity: true)
                    lineSize = 0
                }
            } else {
                guard output.count + bytes.count <= 2_097_152 else {
                    return .invalidOutput(at: "stdout", rule: "transcript exceeds 2 MiB")
                }
                for byte in bytes {
                    if byte == 10 { lineSize = 0 } else { lineSize += 1 }
                    guard lineSize <= ProviderJSON.maxLineBytes else {
                        return .invalidOutput(at: "stdout", rule: "JSONL record too long")
                    }
                }
                output.append(contentsOf: bytes)
            }
            return nil
        }
        while !Task.isCancelled && clock.now() < deadline {
            let status = terminalStatus(pid)
            if case .failure = status { return .failure(.unknownCompletion) }
            if ends[2] == -1, ends[4] == -1, case .success(let exit?) = status {
                guard sent == input.count else { return .failure(.invalidOutput(at: "stdin", rule: "short stdin write")) }
                if piEventStream {
                    guard line.isEmpty else { return .failure(.invalidOutput(at: "stdout", rule: "unterminated JSONL record")) }
                } else {
                    guard String(data: output, encoding: .utf8) != nil else {
                        return .failure(.invalidOutput(at: "stdout", rule: "expected UTF-8"))
                    }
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
                if let failure = consume(buffer.prefix(count)) { return .failure(failure) }
            }
        }
        return .failure(Task.isCancelled ? .cancelled : .timeout)
    }

    func stopAndReap(_ pid: pid_t, clock: ProcessClock) -> Bool {
        closeEnd(1)
        // In production, each qualified runtime must prove that owned children cannot leave this group.
        guard pid > 1 else { return false }
        let limit = clock.now().advanced(by: ProviderProcess.killGrace)
        var buffer = [UInt8](repeating: 0, count: 8192)
        while clock.now() < limit {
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
