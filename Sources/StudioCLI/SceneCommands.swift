import Darwin
import Foundation
import StudioCore
import StudioProject

/// `scene validate` and `scene lint`: strict candidate checks against one saved target (T012).
package enum SceneCommands {
    private struct Parsed {
        let packagePath: String
        let episodeID: UUID
        let shotID: UUID
        let sceneSource: String
    }

    private struct Failure: Error {
        let code: CommandCode

        init(_ code: CommandCode) { self.code = code }
    }

    private struct ValidateResult: Encodable {
        let validation: ValidationReport
        let sceneDigest: String
    }

    private struct LintResult: Encodable {
        let validation: ValidationReport
        let sceneDigest: String
        let findings: [Finding]
    }

    package static func validate(_ arguments: [String],
                                 releasedStyles: Set<SceneStyle> = [],
                                 deadline: CLIPath.Deadline = .init(),
                                 stdin: Int32 = STDIN_FILENO) -> Envelope {
        run(arguments, lint: false, releasedStyles: releasedStyles, deadline: deadline, stdin: stdin)
    }

    package static func lint(_ arguments: [String],
                             releasedStyles: Set<SceneStyle> = [],
                             deadline: CLIPath.Deadline = .init(),
                             stdin: Int32 = STDIN_FILENO) -> Envelope {
        run(arguments, lint: true, releasedStyles: releasedStyles, deadline: deadline, stdin: stdin)
    }

    private static func run(_ arguments: [String], lint: Bool, releasedStyles: Set<SceneStyle>,
                            deadline: CLIPath.Deadline, stdin: Int32) -> Envelope {
        let parsed: Parsed
        do {
            parsed = try parse(arguments)
        } catch let failure as Failure {
            return .failure(failure.code)
        } catch {
            return .failure(.usage)
        }

        do {
            try deadline.check()
            if Task.isCancelled { throw CLIPath.Issue.cancelled }
            let data = try CLIPath.readInput(parsed.sceneSource, deadline: deadline, stdin: stdin)
            try deadline.check()
            if Task.isCancelled { throw CLIPath.Issue.cancelled }
            let outcome = try withValidatedPackage(parsed.packagePath, deadline: deadline) { url, directory in
                let saved = try SceneProjectContext.read(from: url, admittedDirectory: directory, episodeID: parsed.episodeID,
                                                         shotID: parsed.shotID, releasedStyles: releasedStyles)
                let candidate = try SceneCandidate.validate(data, in: saved)
                return (candidate, lint ? candidate.findings(in: saved) : nil)
            }
            try deadline.check()
            if Task.isCancelled { throw CLIPath.Issue.cancelled }
            let candidate = outcome.0
            if lint {
                return .success(LintResult(validation: candidate.validation,
                                           sceneDigest: candidate.sceneDigest,
                                           findings: outcome.1 ?? []))
            }
            return .success(ValidateResult(validation: candidate.validation,
                                           sceneDigest: candidate.sceneDigest))
        } catch let failure as Failure {
            return .failure(failure.code)
        } catch let issue as SceneProjectContext.Issue {
            return .failure(code(for: issue))
        } catch let failure as SceneCandidate.Failure {
            return candidateFailure(failure.report)
        } catch let issue as CLIPath.Issue {
            return failure(for: issue)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.ioFailure)
        }
    }

    private static func parse(_ arguments: [String]) throws -> Parsed {
        guard let packagePath = arguments.first, !packagePath.isEmpty, !packagePath.hasPrefix("--") else {
            throw Failure(.usage)
        }
        let known: Set<String> = ["--episode", "--shot", "--scene"]
        var options: [String: String] = [:]
        var index = 1
        while index < arguments.count {
            let flag = arguments[index]
            guard known.contains(flag), options[flag] == nil else { throw Failure(.usage) }
            guard index + 1 < arguments.count else { throw Failure(.invalidInput) }
            let value = arguments[index + 1]
            guard !value.isEmpty else { throw Failure(.invalidInput) }
            options[flag] = value
            index += 2
        }
        guard let episodeRaw = options["--episode"], let shotRaw = options["--shot"],
              let sceneSource = options["--scene"] else { throw Failure(.usage) }
        guard let episodeID = UUID(uuidString: episodeRaw), let shotID = UUID(uuidString: shotRaw) else {
            throw Failure(.invalidInput)
        }
        return Parsed(packagePath: packagePath, episodeID: episodeID, shotID: shotID, sceneSource: sceneSource)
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

    private static func failure(for issue: CLIPath.Issue) -> Envelope {
        switch issue {
        case .unsafePath: .failure(.unsafePath)
        case .invalidInput: .failure(.invalidInput)
        case .invalidScene:
            .failure(.invalidScene, issues: [.init(reason: .sceneTooLarge, path: "nodes", limit: nil)])
        case .ioFailure: .failure(.ioFailure)
        case .destinationExists: .failure(.destinationExists)
        case .deadlineExceeded: .failure(.deadlineExceeded)
        case .cancelled: .failure(.cancelled)
        }
    }

    private static func candidateFailure(_ report: ValidationReport) -> Envelope {
        if report.issues.count == 1, report.issues.first?.reason == .styleNotReleased {
            return .failure(.styleUnavailable, issues: report.issues)
        }
        return .failure(.invalidScene, issues: report.issues)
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
