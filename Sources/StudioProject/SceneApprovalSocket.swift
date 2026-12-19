import Darwin
import Foundation

package enum SceneApprovalSocketError: Error, Equatable {
    case unsafeEndpoint, unavailable, peer, deadline, closed, io, transmissionStarted
}

/// A private per-login Unix endpoint. The app creates the directory, the CLI only opens it.
package struct SceneApprovalEndpoint: Sendable {
    package let directory: URL
    package var socketURL: URL { directory.appending(path: "broker.sock") }

    package init(directory: URL) { self.directory = directory }

    package static func currentLogin() throws -> Self {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let count = confstr(_CS_DARWIN_USER_TEMP_DIR, &path, path.count)
        guard count > 1, count <= path.count,
              let physical = realpath(path, nil) else { throw SceneApprovalSocketError.unavailable }
        defer { free(physical) }
        let root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        return .init(directory: root.appending(path: "cs-approval-\(try ownSession())", directoryHint: .isDirectory))
    }

    package func connect(until: ContinuousClock.Instant) async throws -> SceneApprovalSocket {
        try SocketIO.check(until)
        let root = try openDirectory(create: false)
        defer { Darwin.close(root) }
        let original = try checkedSocket(in: root)
        let fd = try SocketIO.makeSocket()
        do {
            let result = try SocketIO.withAddress(socketURL) { Darwin.connect(fd, $0, $1) }
            if result != 0 {
                let code = errno
                guard code == EINPROGRESS || code == EAGAIN else { throw SceneApprovalSocketError.unavailable }
                try await SocketIO.waitForConnection(fd, until: until)
            }
            let current = try checkedSocket(in: root)
            guard original.st_dev == current.st_dev, original.st_ino == current.st_ino else {
                throw SceneApprovalSocketError.unsafeEndpoint
            }
            _ = try SocketIO.checkedPeer(fd)
            return SceneApprovalSocket(fd: fd)
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    fileprivate func openDirectory(create: Bool) throws -> Int32 {
        let parent = open(directory.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else { throw SceneApprovalSocketError.unsafeEndpoint }
        defer { Darwin.close(parent) }
        guard Self.isPrivateDirectory(parent) else { throw SceneApprovalSocketError.unsafeEndpoint }
        let name = directory.lastPathComponent
        if create, mkdirat(parent, name, 0o700) != 0, errno != EEXIST {
            throw SceneApprovalSocketError.unsafeEndpoint
        }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw errno == ENOENT ? SceneApprovalSocketError.unavailable : SceneApprovalSocketError.unsafeEndpoint
        }
        guard Self.isPrivateDirectory(fd) else {
            Darwin.close(fd)
            throw SceneApprovalSocketError.unsafeEndpoint
        }
        return fd
    }

    fileprivate func checkedSocket(in directory: Int32) throws -> stat {
        var info = stat()
        guard fstatat(directory, socketURL.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw errno == ENOENT ? SceneApprovalSocketError.unavailable : SceneApprovalSocketError.unsafeEndpoint
        }
        guard info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFSOCK,
              info.st_mode & 0o7777 == 0o600, info.st_nlink == 1 else { throw SceneApprovalSocketError.unsafeEndpoint }
        return info
    }

    private static func isPrivateDirectory(_ fd: Int32) -> Bool {
        var info = stat(), volume = statfs()
        return fstat(fd, &info) == 0 && fstatfs(fd, &volume) == 0
            && info.st_uid == geteuid() && info.st_mode & 0o7777 == 0o700
            && volume.f_flags & UInt32(MNT_LOCAL) != 0
    }

    fileprivate static func ownSession() throws -> au_asid_t {
        var token = audit_token_t()
        let capacity = MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &token) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count == capacity else { throw SceneApprovalSocketError.peer }
        return audit_token_to_asid(token)
    }
}

/// Holds an exclusive, owner-only endpoint lock from bind until shutdown.
package actor SceneApprovalListener {
    private var fd: Int32
    private var root: Int32
    private var lock: Int32
    private let name: String
    private let identity: stat

    package init(endpoint: SceneApprovalEndpoint) throws {
        let directory = try endpoint.openDirectory(create: true)
        var keep = false
        defer { if !keep { Darwin.close(directory) } }
        let lockFD = openat(directory, "listener.lock", O_RDONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard lockFD >= 0 else { throw SceneApprovalSocketError.unsafeEndpoint }
        defer { if !keep { Darwin.close(lockFD) } }
        var attributes = stat()
        guard fstat(lockFD, &attributes) == 0, attributes.st_uid == geteuid(),
              attributes.st_mode & S_IFMT == S_IFREG, attributes.st_mode & 0o7777 == 0o600,
              attributes.st_nlink == 1 else { throw SceneApprovalSocketError.unsafeEndpoint }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { throw SceneApprovalSocketError.unavailable }

        let socketName = endpoint.socketURL.lastPathComponent
        if let stale = try Self.existingSocket(endpoint, directory: directory) {
            let probe = try SocketIO.makeSocket()
            defer { Darwin.close(probe) }
            let connected = try SocketIO.withAddress(endpoint.socketURL) { Darwin.connect(probe, $0, $1) }
            guard connected != 0, errno == ECONNREFUSED else { throw SceneApprovalSocketError.unavailable }
            let current = try endpoint.checkedSocket(in: directory)
            guard current.st_dev == stale.st_dev, current.st_ino == stale.st_ino,
                  unlinkat(directory, socketName, 0) == 0 else { throw SceneApprovalSocketError.unsafeEndpoint }
        }

        let socket = try SocketIO.makeSocket()
        defer { if !keep { Darwin.close(socket) } }
        guard try SocketIO.withAddress(endpoint.socketURL, { Darwin.bind(socket, $0, $1) }) == 0 else {
            throw SceneApprovalSocketError.unavailable
        }
        var bound = stat()
        guard fstatat(directory, socketName, &bound, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw SceneApprovalSocketError.unsafeEndpoint
        }
        defer { if !keep { Self.unlink(directory, socketName, bound) } }
        guard fchmodat(directory, socketName, 0o600, AT_SYMLINK_NOFOLLOW) == 0,
              listen(socket, 8) == 0 else { throw SceneApprovalSocketError.unsafeEndpoint }
        let checked = try endpoint.checkedSocket(in: directory)
        guard checked.st_dev == bound.st_dev, checked.st_ino == bound.st_ino else {
            throw SceneApprovalSocketError.unsafeEndpoint
        }
        name = socketName
        identity = checked
        fd = socket
        root = directory
        lock = lockFD
        keep = true
    }

    package func accept() async throws -> SceneApprovalSocket {
        while fd >= 0 {
            try Task.checkCancellation()
            let child = Darwin.accept(fd, nil, nil)
            if child >= 0 {
                do {
                    try SocketIO.configure(child)
                    _ = try SocketIO.checkedPeer(child)
                    return SceneApprovalSocket(fd: child)
                } catch {
                    Darwin.close(child)
                    continue
                }
            }
            let code = errno
            if code == EINTR || code == ECONNABORTED { continue }
            guard code == EAGAIN || code == EWOULDBLOCK else { throw SceneApprovalSocketError.io }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw SceneApprovalSocketError.closed
    }

    package func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        Self.unlink(root, name, identity)
        Darwin.close(lock)
        Darwin.close(root)
        fd = -1
    }

    deinit {
        if fd >= 0 {
            Darwin.close(fd)
            Self.unlink(root, name, identity)
            Darwin.close(lock)
            Darwin.close(root)
        }
    }

    private static func existingSocket(_ endpoint: SceneApprovalEndpoint, directory: Int32) throws -> stat? {
        do { return try endpoint.checkedSocket(in: directory) }
        catch SceneApprovalSocketError.unavailable { return nil }
    }

    private static func unlink(_ directory: Int32, _ name: String, _ expected: stat) {
        var current = stat()
        if fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
           current.st_dev == expected.st_dev, current.st_ino == expected.st_ino {
            _ = unlinkat(directory, name, 0)
        }
    }
}

/// A single ordered stream. The actor keeps the descriptor pinned across suspension and shutdown.
package actor SceneApprovalSocket {
    private var fd: Int32
    private var reading = false
    private var writing = false

    fileprivate init(fd: Int32) { self.fd = fd }

    package func peerUserID() throws -> uid_t { try SocketIO.checkedPeer(fd) }

    package func receive(until: ContinuousClock.Instant) async throws -> Data? {
        guard !reading else { throw SceneApprovalSocketError.io }
        reading = true
        defer { reading = false }
        guard let header = try await read(4, allowEOF: true, until: until) else { return nil }
        let length = try SceneApprovalProtocol.payloadLength(header)
        guard let payload = try await read(length, allowEOF: false, until: until) else {
            throw SceneApprovalSocketError.closed
        }
        return header + payload
    }

    package func send(_ data: Data, until: ContinuousClock.Instant) async throws {
        guard !writing else { throw SceneApprovalSocketError.io }
        writing = true
        defer { writing = false }
        var written = 0
        do {
            while written < data.count {
                try SocketIO.check(until)
                guard fd >= 0 else { throw SceneApprovalSocketError.closed }
                let count = data.withUnsafeBytes {
                    Darwin.send(fd, $0.baseAddress!.advanced(by: written), $0.count - written, 0)
                }
                if count > 0 {
                    written += count
                } else {
                    let code = errno
                    if count < 0, code == EINTR { continue }
                    guard count < 0, code == EAGAIN || code == EWOULDBLOCK else {
                        throw SceneApprovalSocketError.closed
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
        } catch {
            if written > 0 { throw SceneApprovalSocketError.transmissionStarted }
            throw error
        }
    }

    /// Between messages, either an EOF or unexpected pending input invalidates the exchange.
    package func isIdle() -> Bool {
        guard fd >= 0 else { return false }
        var peek: UInt8 = 0
        let count = recv(fd, &peek, 1, MSG_PEEK | MSG_DONTWAIT)
        return count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)
    }

    package func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    private func read(_ length: Int, allowEOF: Bool, until: ContinuousClock.Instant) async throws -> Data? {
        var data = Data(count: length)
        var offset = 0
        while offset < length {
            try SocketIO.check(until)
            guard fd >= 0 else { throw SceneApprovalSocketError.closed }
            let count = data.withUnsafeMutableBytes {
                recv(fd, $0.baseAddress!.advanced(by: offset), length - offset, 0)
            }
            if count > 0 {
                offset += count
            } else if count == 0 {
                if offset == 0, allowEOF { return nil }
                throw SceneApprovalSocketError.closed
            } else {
                let code = errno
                if code == EINTR { continue }
                guard code == EAGAIN || code == EWOULDBLOCK else { throw SceneApprovalSocketError.io }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        return data
    }
}

private enum SocketIO {
    static func check(_ deadline: ContinuousClock.Instant) throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw SceneApprovalSocketError.deadline }
    }

    static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SceneApprovalSocketError.io }
        do { try configure(fd) }
        catch {
            Darwin.close(fd)
            throw error
        }
        return fd
    }

    static func configure(_ fd: Int32) throws {
        var enabled: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0
        else { throw SceneApprovalSocketError.io }
    }

    static func withAddress<T>(_ url: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        let bytes = Array(url.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw SceneApprovalSocketError.unsafeEndpoint
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes + [0]) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func waitForConnection(_ fd: Int32, until: ContinuousClock.Instant) async throws {
        while true {
            try check(until)
            var readiness = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let status = poll(&readiness, 1, 0)
            if status > 0 {
                var issue: Int32 = 0
                var size = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &issue, &size) == 0, issue == 0 else {
                    throw SceneApprovalSocketError.unavailable
                }
                return
            }
            if status < 0, errno != EINTR { throw SceneApprovalSocketError.unavailable }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func checkedPeer(_ fd: Int32) throws -> uid_t {
        var user: uid_t = 0, group: gid_t = 0
        var audit = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getpeereid(fd, &user, &group) == 0, user == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &audit, &size) == 0,
              size == MemoryLayout<audit_token_t>.size,
              audit_token_to_asid(audit) == (try SceneApprovalEndpoint.ownSession()) else {
            throw SceneApprovalSocketError.peer
        }
        return user
    }
}
