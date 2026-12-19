import CoreGraphics
import Darwin
import Foundation
import ImageIO
import StudioCore
import StudioMedia
import StudioProject
import UniformTypeIdentifiers

/// One guarded external PNG preview. `path` and `sha256` describe the published bytes, never the source JSON.
package struct PreviewResult: Encodable, Equatable, Sendable {
    package let path: String
    package let sha256: String
    package let width: Int
    package let height: Int
    package let time: Double
    package let frame: Int
    package let language: EditionLanguage
    package let target: Target
}

/// `render preview` (T013): renders the accepted scene or a validated candidate through the
/// guarded native frame path and publishes one external PNG without replacing or writing a package.
package enum PreviewCommand {
    /// `arguments` are the tokens after `render preview`. `releasedStyles` is synthetic test evidence
    /// or the shipped passing-release union; the default is fail-closed until a shared loader exists.
    package static func run(arguments: [String], releasedStyles: Set<SceneStyle> = []) -> Envelope {
        let start = ContinuousClock.now
        let deadline = CLIPath.Deadline(start: start, limit: CLIPath.defaultTimeout)
        let box = CompletionBox()
        Task.detached(priority: .userInitiated) {
            let envelope = await execute(arguments: arguments, releasedStyles: releasedStyles,
                                         start: start, deadline: deadline)
            box.finish(envelope)
        }
        return box.wait()
    }

    private struct Arguments {
        let package: String
        let episodeID: UUID
        let shotID: UUID
        let scene: String?
        let out: String
        let time: Double
        let language: EditionLanguage
    }

    private enum Rejection: Error {
        case code(CommandCode)
        case issues(CommandCode, [ValidationReport.Issue])
    }

    private static func parse(_ arguments: [String]) throws -> Arguments {
        guard let package = arguments.first, !package.hasPrefix("--") else { throw Rejection.code(.usage) }
        let known: Set<String> = ["--episode", "--shot", "--out", "--language", "--time", "--scene"]
        var options: [String: String] = [:]
        var index = 1
        while index < arguments.count {
            let flag = arguments[index]
            guard known.contains(flag), index + 1 < arguments.count, options[flag] == nil,
                  !known.contains(arguments[index + 1]) else {
                throw Rejection.code(.usage)
            }
            options[flag] = arguments[index + 1]
            index += 2
        }
        guard let episode = options["--episode"], let shot = options["--shot"],
              let out = options["--out"], let languageText = options["--language"] else {
            throw Rejection.code(.usage)
        }
        guard !out.isEmpty, let episodeID = UUID(uuidString: episode), let shotID = UUID(uuidString: shot) else {
            throw Rejection.code(.invalidInput)
        }
        if let scene = options["--scene"], scene.isEmpty { throw Rejection.code(.invalidInput) }
        guard let language = EditionLanguage(rawValue: languageText) else { throw Rejection.code(.invalidInput) }
        let timeText = options["--time"] ?? "0.5"
        guard let time = Double(timeText), time.isFinite, (0...1).contains(time) else {
            throw Rejection.code(.invalidInput)
        }
        return Arguments(package: package, episodeID: episodeID, shotID: shotID, scene: options["--scene"],
                         out: out, time: time, language: language)
    }

    private static func execute(arguments: [String], releasedStyles: Set<SceneStyle>,
                                start: ContinuousClock.Instant, deadline: CLIPath.Deadline) async -> Envelope {
        do {
            return try await perform(arguments: arguments, releasedStyles: releasedStyles,
                                     start: start, deadline: deadline)
        } catch let rejection as Rejection {
            switch rejection {
            case let .code(code): return .failure(code)
            case let .issues(code, issues): return .failure(code, issues: issues)
            }
        } catch let issue as CLIPath.Issue {
            return .failure(code(for: issue))
        } catch let issue as SceneProjectContext.Issue {
            return .failure(code(for: issue))
        } catch let issue as SceneDecodeError {
            return .failure(.invalidScene, issues: [ValidationReport.Issue(reason: issue.reason, path: issue.path)])
        } catch let issue as SceneDeadline.Issue {
            switch issue {
            case .costOverBudget:
                return .failure(.invalidScene, issues: [.init(reason: .costOverBudget, path: "$")])
            case .deadlineExceeded:
                return .failure(.deadlineExceeded)
            }
        } catch let issue as ShotRenderer.Issue {
            return .failure(issue == .invalidTime ? .invalidInput : .internalFailure)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.internalFailure)
        }
    }

    private static func perform(arguments: [String], releasedStyles: Set<SceneStyle>,
                                start: ContinuousClock.Instant, deadline: CLIPath.Deadline) async throws -> Envelope {
        let args = try parse(arguments)
        try deadline.check()
        if Task.isCancelled { throw CLIPath.Issue.cancelled }

        let saved = try PackagePath.withChecked(args.package) { verified, directory in
            let saved = try SceneProjectContext.read(from: verified.url, admittedDirectory: directory,
                                                     episodeID: args.episodeID, shotID: args.shotID,
                                                     releasedStyles: releasedStyles)
            try verified.verifyStable()
            return saved
        }
        try deadline.check()
        guard let shot = saved.shot else { throw SceneProjectContext.Issue.missingShot }
        guard saved.episode.edition(args.language) != nil else { throw Rejection.code(.unavailableEdition) }

        let scene: SceneV1
        let stagedShot: Shot
        if let sceneSource = args.scene {
            let data = try CLIPath.readInput(sceneSource, deadline: deadline)
            let candidate: SceneCandidate
            do {
                candidate = try SceneCandidate.validate(data, in: saved)
            } catch let failure as SceneCandidate.Failure {
                if failure.issues.contains(where: { $0.reason == .styleNotReleased }) {
                    throw Rejection.issues(.styleUnavailable, failure.issues)
                }
                throw Rejection.issues(.invalidScene, failure.issues)
            }
            scene = candidate.scene
            let visual = shot.visual
            let replacement = ShotVisual(template: .scene, palette: visual.palette, layers: [.scene(scene)],
                                         keyframes: scene.cameraKeyframes(frameCount: shot.range.end - shot.range.start),
                                         grade: visual.grade)
            stagedShot = Shot(id: shot.id, range: shot.range, visual: replacement)
        } else {
            guard let accepted = shot.sceneLayer else { throw Rejection.code(.noAcceptedScene) }
            let base = saved.validationContext
            // Existing accepted scenes were admitted under the release policy of their time.
            let context = SceneValidationContext(lines: base.lines, facts: base.facts, characters: base.characters,
                                                 assets: base.assets, releasedStyles: nil, productName: base.productName,
                                                 lineTexts: base.lineTexts, factTexts: base.factTexts)
            let report = SceneValidator.validate(accepted, context: context, mode: .draft)
            guard report.isPass else { throw Rejection.issues(.invalidScene, report.issues) }
            guard !SceneCost.estimate(accepted).isOverBudget else {
                throw Rejection.issues(.invalidScene, [.init(reason: .costOverBudget, path: "$")])
            }
            scene = accepted
            stagedShot = shot
        }
        try deadline.check()
        let admitted = try saved.photos.map { asset -> MediaAdmission.Admitted in
            guard let bytes = saved.photoBytes[asset.digest] else { throw SceneProjectContext.Issue.invalidPackage }
            return try MediaAdmission.admit(asset, bytes: bytes)
        }
        let slots = saved.episode.sceneTextSlots(approvedFacts: saved.approvedCanon.productFacts)
        let prepared = try ShotRenderer.prepare(stagedShot, productName: saved.episode.brief.productName,
                                                assets: admitted, mode: .photoAndNative, language: args.language,
                                                lines: slots.lines, facts: slots.facts,
                                                characters: saved.approvedCanon.characters)
        let shotClock = SceneDeadline.ShotClock(start: start, limit: CLIPath.defaultTimeout)
        let frame = try await prepared.previewFrame(time: args.time, shotClock: shotClock)
        try deadline.check()
        if Task.isCancelled { throw CancellationError() }
        let png = try encodePNG(frame.image)
        let published = try CLIPath.publishPNG(png, to: args.out, deadline: deadline)
        return .success(PreviewResult(path: published.path, sha256: Asset.sha256(of: png),
                                      width: frame.image.width, height: frame.image.height,
                                      time: frame.time, frame: frame.frame, language: args.language,
                                      target: saved.target))
    }

    private static func encodePNG(_ image: CGImage) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw Rejection.code(.internalFailure)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Rejection.code(.internalFailure) }
        return bytes as Data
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

    private static func code(for issue: SceneProjectContext.Issue) -> CommandCode {
        switch issue {
        case .unsupportedPackage: .unsupportedPackage
        case .invalidPackage: .invalidPackage
        case .missingEpisode: .missingEpisode
        case .missingShot: .missingShot
        case .unsafePath: .unsafePath
        }
    }
}

private final class CompletionBox: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var envelope: Envelope?

    func finish(_ value: Envelope) {
        lock.lock()
        envelope = value
        lock.unlock()
        semaphore.signal()
    }

    func wait() -> Envelope {
        semaphore.wait()
        lock.lock()
        defer { lock.unlock() }
        return envelope ?? .failure(.internalFailure)
    }
}

/// Local physical package-path check with no symlink components and stable identity across the read.
private enum PackagePath {
    struct Checked: Sendable {
        let url: URL
        let absolute: Bool
        let components: [String]
        let device: dev_t
        let inode: ino_t

        func verifyStable() throws {
            let fd = try PackagePath.openChain(absolute: absolute, components: components)
            defer { close(fd) }
            try PackagePath.verifyLocal(fd)
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw CLIPath.Issue.ioFailure }
            guard info.st_dev == device, info.st_ino == inode else { throw CLIPath.Issue.unsafePath }
        }
    }

    static func withChecked<T>(_ path: String, _ body: (Checked, Int32) throws -> T) throws -> T {
        guard !path.isEmpty, !path.utf8.contains(0), !path.hasSuffix("/") else { throw CLIPath.Issue.unsafePath }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
        guard !components.isEmpty else { throw CLIPath.Issue.unsafePath }
        let absolute = path.hasPrefix("/")
        let fd = try openChain(absolute: absolute, components: components)
        defer { close(fd) }
        try verifyLocal(fd)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw CLIPath.Issue.ioFailure }
        let physical = try physicalPath(fd)
        let checked = Checked(url: URL(fileURLWithPath: physical, isDirectory: true), absolute: absolute,
                              components: components, device: info.st_dev, inode: info.st_ino)
        return try body(checked, fd)
    }

    private static func openChain(absolute: Bool, components: [String]) throws -> Int32 {
        let base = open(absolute ? "/" : ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard base >= 0 else { throw CLIPath.Issue.ioFailure }
        var current = base
        do {
            for component in components {
                let next = openat(current, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if next < 0 {
                    let code = errno
                    if code == ELOOP || (code == ENOTDIR && isSymlink(parent: current, name: component)) {
                        throw CLIPath.Issue.unsafePath
                    }
                    if code == ENOTDIR { throw CLIPath.Issue.invalidInput }
                    throw CLIPath.Issue.ioFailure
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
        guard fstatfs(fd, &info) == 0 else { throw CLIPath.Issue.ioFailure }
        guard info.f_flags & UInt32(MNT_LOCAL) != 0 else { throw CLIPath.Issue.unsafePath }
    }

    private static func physicalPath(_ fd: Int32) throws -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { throw CLIPath.Issue.ioFailure }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard !path.isEmpty else { throw CLIPath.Issue.ioFailure }
        return path
    }
}
