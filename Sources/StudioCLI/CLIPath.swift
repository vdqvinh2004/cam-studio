import Darwin
import Foundation

/// Bounded local file/stdin input and no-replace PNG publication for the CLI (T006).
package enum CLIPath {
    package static let maximumSceneBytes = 128 * 1024
    package static let defaultTimeout: Duration = .seconds(30)

    package enum Issue: Error, Equatable, Sendable {
        case unsafePath
        case invalidInput
        case invalidScene
        case ioFailure
        case destinationExists
        case deadlineExceeded
        case cancelled
    }

    package struct Deadline: Sendable {
        private let start: ContinuousClock.Instant
        private let limit: Duration

        package init(limit: Duration = CLIPath.defaultTimeout) {
            self.start = .now
            self.limit = limit
        }

        package init(start: ContinuousClock.Instant, limit: Duration) {
            self.start = start
            self.limit = limit
        }

        package func check() throws {
            if start.duration(to: .now) >= limit { throw Issue.deadlineExceeded }
        }

        fileprivate func pollTimeoutMilliseconds() throws -> Int32 {
            let elapsed = start.duration(to: .now)
            if elapsed >= limit { throw Issue.deadlineExceeded }
            let components = (limit - elapsed).components
            let milliseconds = Double(components.seconds) * 1000
                + Double(components.attoseconds) / 1_000_000_000_000_000
            let rounded = Int64(milliseconds.rounded(.up))
            return Int32(min(max(rounded, 1), Int64(Int32.max)))
        }
    }

    /// Reads a SceneV1 candidate from `-` (stdin) or a regular local file, capped at `limit` bytes.
    package static func readInput(_ source: String, limit: Int = maximumSceneBytes,
                                  deadline: Deadline = Deadline(), stdin: Int32 = STDIN_FILENO,
                                  beforeReading: () throws -> Void = {}) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw Issue.invalidInput }
        try deadline.check()
        if source == "-" { return try readStdin(stdin, limit: limit, deadline: deadline) }
        return try readFile(source, limit: limit, deadline: deadline, beforeReading: beforeReading)
    }

    /// Writes `data` to one new `.png` outside any package through a private sibling stage and no-replace rename.
    package static func publishPNG(_ data: Data, to destination: String,
                                   deadline: Deadline = Deadline(),
                                   beforeStage: () throws -> Void = {},
                                   beforeRename: () throws -> Void = {},
                                   beforePublish: () throws -> Void = {}) throws -> URL {
        try deadline.check()
        if Task.isCancelled { throw Issue.cancelled }
        let parsed = try parse(destination, requirePNG: true)
        guard let name = parsed.components.last else { throw Issue.invalidInput }
        let parentComponents = Array(parsed.components.dropLast())
        let baseFD = try openBase(absolute: parsed.absolute)
        defer { close(baseFD) }
        let parentFD = try openParent(parentComponents, from: baseFD, missingIsUnsafe: true)
        defer { close(parentFD) }
        try verifyLocal(parentFD)
        _ = try requireOutsidePackage(parentFD)

        var existing = stat()
        if fstatat(parentFD, name, &existing, AT_SYMLINK_NOFOLLOW) == 0 {
            if existing.st_mode & S_IFMT == S_IFLNK { throw Issue.unsafePath }
            throw Issue.destinationExists
        } else if errno != ENOENT {
            throw Issue.ioFailure
        }
        try deadline.check()
        if Task.isCancelled { throw Issue.cancelled }
        _ = try requireOutsidePackage(parentFD)
        try beforeStage()
        let staged = try stage(data, in: parentFD, deadline: deadline)
        var stageConsumed = false
        defer {
            close(staged.fd)
            if !stageConsumed {
                removeOwnFile(in: parentFD, name: staged.name, matching: staged.info)
            }
        }
        _ = try requireOutsidePackage(parentFD)
        try beforePublish()
        try verifyParentChain(parentComponents, absolute: parsed.absolute, matches: parentFD)
        _ = try requireOutsidePackage(parentFD)
        try deadline.check()
        if Task.isCancelled { throw Issue.cancelled }
        try verifyStagedFile(parentFD, staged)
        try beforeRename()

        guard renameatx_np(parentFD, staged.name, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY {
                var info = stat()
                if fstatat(parentFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                   info.st_mode & S_IFMT == S_IFLNK { throw Issue.unsafePath }
                throw Issue.destinationExists
            }
            throw Issue.ioFailure
        }
        stageConsumed = true
        do {
            try verifyPublishedFile(parentFD, name: name, staged: staged)
            try verifyParentChain(parentComponents, absolute: parsed.absolute, matches: parentFD)
            let finalParent = try requireOutsidePackage(parentFD)
            return URL(fileURLWithPath: finalParent, isDirectory: true).appending(path: name)
        } catch {
            removeOwnFile(in: parentFD, name: name, matching: staged.info)
            throw error
        }
    }

    private struct ParsedPath {
        let absolute: Bool
        let components: [String]
    }

    private static func parse(_ path: String, requirePNG: Bool) throws -> ParsedPath {
        guard !path.isEmpty, !path.utf8.contains(0), !path.hasSuffix("/") else { throw Issue.unsafePath }
        let rawComponents = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard rawComponents.last != "." else { throw Issue.unsafePath }
        let components = rawComponents.filter { $0 != "." }
        guard let leaf = components.last else { throw Issue.unsafePath }
        if requirePNG {
            guard leaf.hasSuffix(".png"), leaf != ".." else { throw Issue.invalidInput }
        }
        return ParsedPath(absolute: path.hasPrefix("/"), components: components)
    }

    private static func openBase(absolute: Bool) throws -> Int32 {
        let fd = open(absolute ? "/" : ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Issue.ioFailure }
        return fd
    }

    private static func openParent(_ components: [String], from base: Int32,
                                   missingIsUnsafe: Bool) throws -> Int32 {
        var current = dup(base)
        guard current >= 0 else { throw Issue.ioFailure }
        do {
            for component in components {
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if next < 0 {
                    let code = errno
                    if code == ELOOP { throw Issue.unsafePath }
                    if code == ENOTDIR, isSymlink(parent: current, name: component) { throw Issue.unsafePath }
                    if code == ENOENT || code == ENOTDIR {
                        throw missingIsUnsafe ? Issue.unsafePath : Issue.ioFailure
                    }
                    throw Issue.ioFailure
                }
                close(current)
                current = next
            }
            return current
        } catch {
            close(current)
            throw error
        }
    }

    private static func isSymlink(parent: Int32, name: String) -> Bool {
        var info = stat()
        return fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    private static func verifyLocal(_ fd: Int32) throws {
        var info = statfs()
        guard fstatfs(fd, &info) == 0 else { throw Issue.ioFailure }
        guard info.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Issue.unsafePath }
    }

    private static func verifyParentChain(_ components: [String], absolute: Bool,
                                          matches original: Int32) throws {
        guard let base = try? openBase(absolute: absolute) else { throw Issue.unsafePath }
        defer { close(base) }
        guard let reopened = try? openParent(components, from: base, missingIsUnsafe: true) else {
            throw Issue.unsafePath
        }
        defer { close(reopened) }
        var expected = stat(), actual = stat()
        guard fstat(original, &expected) == 0, fstat(reopened, &actual) == 0,
              sameIdentity(expected, actual) else { throw Issue.unsafePath }
    }

    private static func physicalPath(ofDirectory fd: Int32) throws -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { throw Issue.ioFailure }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard !path.isEmpty else { throw Issue.ioFailure }
        return path
    }

    private static func requireOutsidePackage(_ fd: Int32) throws -> String {
        let path = try physicalPath(ofDirectory: fd)
        guard !isInsidePackage(path) else { throw Issue.unsafePath }
        return path
    }

    private static func isInsidePackage(_ physicalPath: String) -> Bool {
        physicalPath.split(separator: "/").contains { $0.lowercased().hasSuffix(".camstudio") }
    }

    private static func readStdin(_ fd: Int32, limit: Int, deadline: Deadline) throws -> Data {
        guard isatty(fd) == 0 else { throw Issue.invalidInput }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Issue.ioFailure }
        let type = info.st_mode & S_IFMT
        guard type != S_IFDIR, type != S_IFLNK else { throw Issue.invalidInput }
        return try readBytes(fd, limit: limit, deadline: deadline)
    }

    private static func readFile(_ path: String, limit: Int, deadline: Deadline,
                                 beforeReading: () throws -> Void) throws -> Data {
        let parsed = try parse(path, requirePNG: false)
        guard let leaf = parsed.components.last else { throw Issue.unsafePath }
        let parentComponents = Array(parsed.components.dropLast())
        let baseFD = try openBase(absolute: parsed.absolute)
        defer { close(baseFD) }
        let parentFD = try openParent(parentComponents, from: baseFD, missingIsUnsafe: false)
        defer { close(parentFD) }
        try verifyLocal(parentFD)
        let leafFD = openat(parentFD, leaf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard leafFD >= 0 else {
            let code = errno
            if code == ELOOP || isSymlink(parent: parentFD, name: leaf) { throw Issue.unsafePath }
            throw Issue.ioFailure
        }
        defer { close(leafFD) }
        var before = stat()
        guard fstat(leafFD, &before) == 0 else { throw Issue.ioFailure }
        guard before.st_mode & S_IFMT == S_IFREG else { throw Issue.invalidInput }
        if before.st_size > Int64(limit) { throw Issue.invalidScene }
        try beforeReading()
        let data = try readBytes(leafFD, limit: limit, deadline: deadline)
        var after = stat()
        guard fstat(leafFD, &after) == 0, unchanged(before, after) else { throw Issue.ioFailure }
        try verifyParentChain(parentComponents, absolute: parsed.absolute, matches: parentFD)
        var current = stat()
        guard fstatat(parentFD, leaf, &current, AT_SYMLINK_NOFOLLOW) == 0 else { throw Issue.ioFailure }
        if current.st_mode & S_IFMT == S_IFLNK { throw Issue.unsafePath }
        guard unchanged(before, current) else { throw Issue.ioFailure }
        return data
    }

    private static func readBytes(_ fd: Int32, limit: Int, deadline: Deadline) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: max(1, min(65_536, limit + 1)))
        let maximum = limit + 1
        while true {
            try deadline.check()
            if Task.isCancelled { throw Issue.cancelled }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, try deadline.pollTimeoutMilliseconds())
            if ready < 0 {
                if errno == EINTR { continue }
                throw Issue.ioFailure
            }
            if ready == 0 { throw Issue.deadlineExceeded }
            if descriptor.revents & Int16(POLLNVAL) != 0 { throw Issue.ioFailure }
            let remaining = maximum - data.count
            guard remaining > 0 else { throw Issue.invalidScene }
            let wanted = min(buffer.count, remaining)
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, wanted) }
            if count < 0 {
                let code = errno
                if code == EINTR || code == EAGAIN || code == EWOULDBLOCK { continue }
                throw Issue.ioFailure
            }
            if count == 0 { return data }
            if count > limit - data.count { throw Issue.invalidScene }
            data.append(contentsOf: buffer[0..<count])
        }
    }

    private struct StagedFile {
        let fd: Int32
        let name: String
        let info: stat
    }

    private static func stage(_ data: Data, in parentFD: Int32, deadline: Deadline) throws -> StagedFile {
        var fd: Int32 = -1
        var name = ""
        for _ in 0..<8 {
            let candidate = ".camstudio-\(UUID().uuidString).tmp"
            let opened = openat(parentFD, candidate,
                                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            if opened >= 0 {
                fd = opened
                name = candidate
                break
            }
            if errno != EEXIST { throw Issue.ioFailure }
        }
        guard fd >= 0 else { throw Issue.ioFailure }
        var own = stat()
        var haveOwn = false
        var keep = false
        defer {
            if !keep {
                close(fd)
                if haveOwn { removeOwnFile(in: parentFD, name: name, matching: own) }
            }
        }
        guard fstat(fd, &own) == 0 else { throw Issue.ioFailure }
        haveOwn = true
        guard fchmod(fd, 0o600) == 0 else { throw Issue.ioFailure }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_mode & 0o777 == 0o600 else { throw Issue.ioFailure }
        try write(data, to: fd, deadline: deadline)
        while fsync(fd) != 0 {
            if errno == EINTR { continue }
            throw Issue.ioFailure
        }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_mode & 0o777 == 0o600, info.st_size == Int64(data.count) else { throw Issue.ioFailure }
        keep = true
        return StagedFile(fd: fd, name: name, info: info)
    }

    private static func verifyStagedFile(_ parentFD: Int32, _ staged: StagedFile) throws {
        var current = stat()
        guard fstatat(parentFD, staged.name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              sameStaged(staged.info, current) else { throw Issue.unsafePath }
    }

    private static func verifyPublishedFile(_ parentFD: Int32, name: String, staged: StagedFile) throws {
        var current = stat()
        guard fstatat(parentFD, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              sameStaged(staged.info, current) else { throw Issue.unsafePath }
    }

    private static func removeOwnFile(in parentFD: Int32, name: String, matching info: stat) {
        var current = stat()
        guard fstatat(parentFD, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              sameIdentity(current, info) else { return }
        _ = unlinkat(parentFD, name, 0)
    }

    private static func sameStaged(_ first: stat, _ second: stat) -> Bool {
        sameIdentity(first, second)
            && first.st_mode & S_IFMT == S_IFREG && second.st_mode & S_IFMT == S_IFREG
            && first.st_mode == second.st_mode && first.st_nlink == second.st_nlink
            && first.st_size == second.st_size
            && first.st_mtimespec.tv_sec == second.st_mtimespec.tv_sec
            && first.st_mtimespec.tv_nsec == second.st_mtimespec.tv_nsec
    }

    private static func write(_ data: Data, to fd: Int32, deadline: Deadline) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                try deadline.check()
                if Task.isCancelled { throw Issue.cancelled }
                let count = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw Issue.ioFailure
                }
                guard count > 0 else { throw Issue.ioFailure }
                offset += count
            }
        }
    }

    private static func sameIdentity(_ first: stat, _ second: stat) -> Bool {
        first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    private static func unchanged(_ first: stat, _ second: stat) -> Bool {
        sameIdentity(first, second) && first.st_mode == second.st_mode && first.st_size == second.st_size
            && first.st_mtimespec.tv_sec == second.st_mtimespec.tv_sec
            && first.st_mtimespec.tv_nsec == second.st_mtimespec.tv_nsec
            && first.st_ctimespec.tv_sec == second.st_ctimespec.tv_sec
            && first.st_ctimespec.tv_nsec == second.st_ctimespec.tv_nsec
    }
}
