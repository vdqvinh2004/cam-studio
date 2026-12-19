import Darwin
import Foundation
import StudioCore
import StudioProject

/// Read-only `context` and `scene schema` commands (T010).
package enum ContextCommand {
    private struct Failure: Error {
        let code: CommandCode

        init(_ code: CommandCode) { self.code = code }
    }

    package static func context(_ arguments: [String],
                                releasedStyles: Set<SceneStyle> = [],
                                deadline: CLIPath.Deadline = .init()) -> Envelope {
        let parsed: (path: String, episodeID: UUID?)
        do {
            parsed = try parseContext(arguments)
        } catch let failure as Failure {
            return .failure(failure.code)
        } catch {
            return .failure(.usage)
        }
        do {
            try deadline.check()
            if Task.isCancelled { throw CLIPath.Issue.cancelled }
            let result = try withValidatedPackage(parsed.path, deadline: deadline) { url, directory in
                try SceneProjectContext.read(from: url, admittedDirectory: directory, episodeID: parsed.episodeID,
                                             releasedStyles: releasedStyles).context
            }
            try deadline.check()
            if Task.isCancelled { throw CLIPath.Issue.cancelled }
            return .success(result)
        } catch let failure as Failure {
            return .failure(failure.code)
        } catch let issue as SceneProjectContext.Issue {
            return .failure(code(for: issue))
        } catch let issue as CLIPath.Issue {
            return .failure(code(for: issue))
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.ioFailure)
        }
    }

    package static func schema(_ arguments: [String]) -> Envelope {
        do {
            let includeSpec = try parseSchema(arguments)
            return .success(SchemaResult(includeSpec: includeSpec))
        } catch let failure as Failure {
            return .failure(failure.code)
        } catch {
            return .failure(.usage)
        }
    }

    private static func parseContext(_ arguments: [String]) throws -> (path: String, episodeID: UUID?) {
        guard let path = arguments.first, !path.hasPrefix("--"), !path.isEmpty else { throw Failure(.usage) }
        var episodeID: UUID?
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--episode":
                guard episodeID == nil, index + 1 < arguments.count else { throw Failure(.usage) }
                let value = arguments[index + 1]
                guard let id = UUID(uuidString: value) else { throw Failure(.invalidInput) }
                episodeID = id
                index += 2
            default:
                throw Failure(.usage)
            }
        }
        return (path, episodeID)
    }

    private static func parseSchema(_ arguments: [String]) throws -> Bool {
        if arguments.isEmpty { return false }
        if arguments == ["--spec"] { return true }
        throw Failure(.usage)
    }

    private static func code(for issue: SceneProjectContext.Issue) -> CommandCode {
        switch issue {
        case .unsupportedPackage: .unsupportedPackage
        case .invalidPackage: .invalidPackage
        case .missingEpisode: .missingEpisode
        case .missingShot: .missingShot
        case .unsafePath: .unsafePath
        }
    }

    private static func code(for issue: CLIPath.Issue) -> CommandCode {
        switch issue {
        case .unsafePath: .unsafePath
        case .invalidInput: .invalidInput
        case .invalidScene: .invalidScene
        case .ioFailure: .ioFailure
        case .destinationExists: .destinationExists
        case .deadlineExceeded: .deadlineExceeded
        case .cancelled: .cancelled
        }
    }

    /// Opens the supplied package path without following symlinks, checks local stability and
    /// rechecks the path identity after the coordinated read.
    private static func withValidatedPackage<T>(_ path: String, deadline: CLIPath.Deadline,
                                                _ body: (URL, Int32) throws -> T) throws -> T {
        guard !path.isEmpty, !path.utf8.contains(0), !path.hasSuffix("/") else {
            throw Failure(.unsafePath)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
        guard !components.isEmpty else { throw Failure(.unsafePath) }
        let absolute = path.hasPrefix("/")
        let fd = try openPackageDirectory(components, absolute: absolute)
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw Failure(.invalidPackage) }
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0 else { throw Failure(.ioFailure) }
        guard volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Failure(.unsafePath) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { throw Failure(.ioFailure) }
        let physical = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard !physical.isEmpty else { throw Failure(.ioFailure) }

        try deadline.check()
        if Task.isCancelled { throw CLIPath.Issue.cancelled }
        let result = try body(URL(fileURLWithPath: physical, isDirectory: true), fd)
        try deadline.check()
        if Task.isCancelled { throw CLIPath.Issue.cancelled }
        try verifyPackageChain(components, absolute: absolute, matches: fd)
        return result
    }

    private static func openPackageDirectory(_ components: [String], absolute: Bool) throws -> Int32 {
        var current = open(absolute ? "/" : ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else { throw Failure(.ioFailure) }
        for (index, component) in components.enumerated() {
            let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0 {
                let code = errno
                var info = stat()
                let exists = fstatat(current, component, &info, AT_SYMLINK_NOFOLLOW) == 0
                let isSymlink = exists && (info.st_mode & S_IFMT) == S_IFLNK
                let isDirectory = exists && (info.st_mode & S_IFMT) == S_IFDIR
                let isLast = index == components.count - 1
                close(current)
                if code == ELOOP || isSymlink { throw Failure(.unsafePath) }
                if isLast, exists, !isDirectory { throw Failure(.invalidPackage) }
                throw Failure(.ioFailure)
            }
            close(current)
            current = next
        }
        return current
    }

    private static func verifyPackageChain(_ components: [String], absolute: Bool, matches original: Int32) throws {
        var reopened: Int32
        do {
            reopened = try openPackageDirectory(components, absolute: absolute)
        } catch {
            throw Failure(.unsafePath)
        }
        defer { close(reopened) }
        var expected = stat(), actual = stat()
        guard fstat(original, &expected) == 0, fstat(reopened, &actual) == 0,
              expected.st_dev == actual.st_dev, expected.st_ino == actual.st_ino else {
            throw Failure(.unsafePath)
        }
    }
}

private struct SchemaResult: Encodable {
    let includeSpec: Bool

    private enum CodingKeys: String, CodingKey { case sceneSchema, specText }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(JSONValue(SceneSchema.jsonSchema), forKey: .sceneSchema)
        if includeSpec { try fields.encode(SceneSchema.specText, forKey: .specText) }
    }
}

private struct JSONKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

/// Encodes the schema dictionary built by `SceneSchema` without changing its JSON shape.
private struct JSONValue: Encodable {
    let raw: Any

    init(_ raw: Any) { self.raw = raw }

    func encode(to encoder: any Encoder) throws {
        switch raw {
        case let value as String:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as Bool:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as Int:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as Double:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as [String: Any]:
            var container = encoder.container(keyedBy: JSONKey.self)
            for (key, child) in value { try container.encode(JSONValue(child), forKey: JSONKey(key)) }
        case let value as [Any]:
            var container = encoder.unkeyedContainer()
            for child in value { try container.encode(JSONValue(child)) }
        case is NSNull:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        default:
            throw EncodingError.invalidValue(raw, .init(codingPath: encoder.codingPath,
                                                          debugDescription: "Unsupported schema value"))
        }
    }
}
