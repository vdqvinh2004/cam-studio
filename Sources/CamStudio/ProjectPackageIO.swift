import Darwin
import Foundation
import StudioCore
import StudioMedia
import StudioProject

typealias ProjectPackage = StudioProject.ProjectPackage
typealias ProjectPackageIO = ProjectPackageReader

/// A persisted scene shot whose validation cannot be trusted as-is until regenerated or repaired.
enum SceneShotIssue: Equatable, Sendable {
    case invalid(ValidationReport)
    case storedValidationMismatch
    case unclearedScenePhoto
}

extension ProjectPackage {
    /// Scene shots with a missing and failing validation or a stored report inconsistent with the scene.
    /// Missing passing reports are restored by `restoreMissingSceneValidation` on read.
    func sceneShotIssues(for episode: Episode) -> [UUID: SceneShotIssue] {
        guard let canon = canon.first(where: { $0.id == episode.canonRevisionID }),
              let approved = try? canon.approved(assets: graph.assets) else { return [:] }
        let context = episode.sceneValidationContext(approvedFacts: approved.productFacts, assets: graph.assets,
                                                      characters: approved.characters)
        var issues: [UUID: SceneShotIssue] = [:]
        for shot in episode.shots {
            guard let scene = shot.sceneLayer else { continue }
            if shot.hasUnreadableSceneValidation {
                issues[shot.id] = .storedValidationMismatch
                continue
            }
            let computed = SceneValidator.validate(scene, context: context, mode: .draft)
            if let stored = shot.sceneValidation, stored != computed {
                issues[shot.id] = .storedValidationMismatch
                continue
            }
            if !computed.isPass {
                issues[shot.id] = .invalid(computed)
                continue
            }
            if !SceneValidator.validate(scene, context: context, mode: .export).isPass {
                issues[shot.id] = .unclearedScenePhoto
            }
        }
        return issues
    }}

extension Episode {
    /// 1-based scene index of the first scene shot whose photo lacks export rights, if any.
    func unclearedScenePhotoScene(approvedFacts: [ProductFact], assets: [Asset],
                                  characters: [String: CharacterDefinition]) -> Int? {
        let context = sceneValidationContext(approvedFacts: approvedFacts, assets: assets, characters: characters)
        for (index, shot) in shots.enumerated() {
            guard let scene = shot.sceneLayer else { continue }
            if !SceneValidator.validate(scene, context: context, mode: .export).isPass { return index + 1 }
        }
        return nil
    }
}

extension ProjectPackageReader.Issue: LocalizedError {
    package var errorDescription: String? {
        switch self {
        case .invalidLayout, .unsafeFile, .packagePathChanged: studioText("CamStudio can’t open this damaged or unsafe project.")
        case .boundsExceeded: studioText("This project exceeds the supported package limits.")
        case .saveConflict: studioText("This project changed on disk. Reopen it before saving again.")
        case .unsupportedVersion: studioText("This package was created by a newer version of CamStudio. Update CamStudio to open it.")
        case .saveFailed: studioText("CamStudio couldn’t save this project. The original hasn’t been replaced.")
        case .saveDurabilityUnconfirmed:
            studioText("CamStudio couldn’t confirm the save reached disk. Reopen the project before saving again.")
        case .unsupportedSaveVolume:
            studioText("CamStudio can’t save to this volume because it doesn’t support secure disk flushes. Save the project to a supported local volume.")
        }
    }
}

// Only the app links these writing operations.
extension ProjectPackageReader {
    typealias Sync = (Int32, Int32) throws -> Void

    fileprivate struct FileIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }

        init(descriptor: Int32) throws {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw ProjectPackageReader.posixError() }
            self.init(info)
        }
    }

    struct HandoffBaseline: Sendable {
        fileprivate let root: FileIdentity
        fileprivate let token: UUID
        fileprivate let files: [String: FileIdentity]
    }

    static func handoffBaseline(at url: URL) throws -> HandoffBaseline {
        try withDirectory(path: url.path) { fd in
            let root = try FileIdentity(descriptor: fd)
            let token = try manifest(in: fd).saveToken
            var files: [String: FileIdentity] = [:]
            _ = try scan(fd, visitFile: { files[$0] = FileIdentity($1) })
            return HandoffBaseline(root: root, token: token, files: files)
        }
    }

    /// Process-local cache of parent-volume F_FULLFSYNC support, keyed by `statfs.f_fsid`.
    final class VolumeProbeCache: @unchecked Sendable {
        struct VolumeID: Hashable {
            let first: Int32
            let second: Int32
        }

        private let lock = NSLock()
        private var states: [VolumeID: Bool] = [:]

        static let shared = VolumeProbeCache()

        func probe(_ id: VolumeID, _ body: () throws -> Void) throws {
            lock.lock()
            defer { lock.unlock() }
            if let supported = states[id] {
                if !supported { throw Issue.unsupportedSaveVolume }
                return
            }
            do { try body() } catch Issue.unsupportedSaveVolume {
                states[id] = false
                throw Issue.unsupportedSaveVolume
            }
            states[id] = true
        }
    }

    @discardableResult
    static func save(_ package: ProjectPackage, to url: URL, expecting token: UUID?,
                     beforePublish: () throws -> Void = {},
                     onAssetWrite: ((String) throws -> Void)? = nil,
                     sync: @escaping Sync = syncDescriptor,
                     volumeCache: VolumeProbeCache = .shared) throws -> ProjectPackage {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<ProjectPackage, any Error>?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            result = Result {
                try saveCoordinated(package, to: url, original: url, expecting: token, publicationToken: UUID(),
                                    beforePublish: beforePublish, onAssetWrite: onAssetWrite, sync: sync,
                                    volumeCache: volumeCache)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Issue.saveConflict }
        return try result.get()
    }

    /// Stages a new package in a private sibling and publishes it with `renameatx_np`.
    /// Cancellation is honored through staging and validation and immediately before rename;
    /// after `renameatx_np` succeeds the new package is visible and cancellation cannot roll the save back.
    static func saveCoordinated(_ package: ProjectPackage, to destination: URL, original: URL?, expecting token: UUID?,
                                publicationToken: UUID, beforePublish: () throws -> Void = {},
                                onAssetWrite: ((String) throws -> Void)? = nil,
                                sync: @escaping Sync = syncDescriptor,
                                volumeCache: VolumeProbeCache = .shared,
                                documentHandoff: NativeSaveHandoff.Ticket? = nil) throws -> ProjectPackage {
        try Task.checkCancellation()
        let target = destination.standardizedFileURL
        let base = original?.standardizedFileURL
        let sameLocation = base.map {
            $0.lastPathComponent == target.lastPathComponent &&
                $0.deletingLastPathComponent().resolvingSymlinksInPath() == target.deletingLastPathComponent().resolvingSymlinksInPath()
        } ?? false
        let manager = FileManager.default
        let prepared = try package.preparingForWrite()
        try prepared.validate(checkingCancellation: true)
        let next = try prepared.selecting(head: prepared.graph.project.headRevisionID, token: publicationToken)
        // A killed writer can leave this private sibling. Only a live writer's rename publishes it.
        let parent = target.deletingLastPathComponent().resolvingSymlinksInPath()
        try Task.checkCancellation()
        // Probe the destination volume once per process before staging so a filesystem without
        // F_FULLFSYNC fails before any staged or published bytes are written.
        try withDirectory(path: parent.path) { fd in
            var info = statfs()
            guard fstatfs(fd, &info) == 0 else { throw posixError() }
            let volume = VolumeProbeCache.VolumeID(first: info.f_fsid.val.0, second: info.f_fsid.val.1)
            try volumeCache.probe(volume) { try performSync(fd, F_FULLFSYNC, sync) }
        }
        try Task.checkCancellation()
        let staging = parent.appending(path: ".camstudio-\(UUID().uuidString).tmp")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var discardStaging = true
        defer { if discardStaging { try? manager.removeItem(at: staging) } }
        var previous: ProjectPackage?
        var handoff: (baseline: HandoffBaseline, mirror: FileIdentity)?
        if let token, let base, try entryExists(at: base) {
            if let documentHandoff, !sameLocation, try entryExists(at: target),
               try withDirectory(path: target.path, { try !directoryIsEmpty($0) }) {
                guard let baseline = documentHandoff.claim(), baseline.token == token else { throw Issue.saveConflict }
                let prepared = try withDocumentHandoff(base: base, target: target, baseline: baseline) { live, mirror, files in
                    guard try manifest(in: live, pairedWith: mirror).saveToken == token else { throw Issue.saveConflict }
                    let previous = try read(in: live, includingMedia: false, pairedWith: mirror, scanned: files)
                    guard previous.graph.project.saveToken == token else { throw Issue.saveConflict }
                    return (previous, try FileIdentity(descriptor: mirror))
                }
                previous = prepared.0
                handoff = (baseline, prepared.1)
            } else {
                previous = try readCoordinated(from: base, includingMedia: false)
            }
        }
        let finalNext: ProjectPackage
        if let previous, previous.graph.project.formatVersion > next.graph.project.formatVersion {
            finalNext = try next.withFormatVersion(previous.graph.project.formatVersion)
            try finalNext.validate(extending: previous, checkingCancellation: true)
        } else {
            finalNext = next
        }
        try write(finalNext, to: staging, base: base, previous: previous, onAssetWrite: onAssetWrite)
        try Task.checkCancellation()
        try withDirectory(path: staging.path) { root in
            _ = try scan(root, afterEntry: { try performSync($0, F_FULLFSYNC, sync) })
        }
        try Task.checkCancellation()
        try beforePublish()

        func publish(replacing targetExists: Bool, handoff: (live: Int32, mirror: Int32, base: URL)? = nil) throws {
            let flags = targetExists ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL)
            try withDirectory(path: parent.path) { fd in
                // Both names must still refer to the verified AppKit handoff directories.
                if let handoff {
                    var pinned = stat(), named = stat()
                    guard fstat(handoff.mirror, &pinned) == 0,
                          fstatat(fd, target.lastPathComponent, &named, AT_SYMLINK_NOFOLLOW) == 0,
                          pinned.st_dev == named.st_dev, pinned.st_ino == named.st_ino,
                          fstat(handoff.live, &pinned) == 0, lstat(handoff.base.path, &named) == 0,
                          pinned.st_dev == named.st_dev, pinned.st_ino == named.st_ino else { throw Issue.saveConflict }
                }
                // This is the final cancellation check. After renameatx_np succeeds the new package is
                // published and cancellation can no longer roll the save back.
                try Task.checkCancellation()
                guard renameatx_np(fd, staging.lastPathComponent, fd, target.lastPathComponent, flags) == 0 else {
                    throw posixError()
                }
                do {
                    try sync(fd, F_FULLFSYNC)
                } catch {
                    // Keep a swapped-out live package on uncertainty, not AppKit's linked aliases.
                    discardStaging = handoff != nil
                    throw Issue.saveDurabilityUnconfirmed
                }
            }
        }

        // Compare after staging, under SwiftUI's (or the standalone caller's) write coordination.
        if let token, let base, let handoff {
            try withDocumentHandoff(base: base, target: target, baseline: handoff.baseline) { live, mirror, files in
                guard try FileIdentity(descriptor: mirror) == handoff.mirror else { throw Issue.saveConflict }
                guard try manifest(in: live, pairedWith: mirror).saveToken == token else { throw Issue.saveConflict }
                let previous = try read(in: live, includingMedia: false, pairedWith: mirror, scanned: files)
                guard previous.graph.project.saveToken == token else { throw Issue.saveConflict }
                try finalNext.validate(extending: previous, checkingCancellation: true)
                try publish(replacing: true, handoff: (live, mirror, base))
            }
            return finalNext
        }
        if let token {
            guard let base, let previous, try manifestCoordinated(at: base).saveToken == token else { throw Issue.saveConflict }
            try finalNext.validate(extending: previous, checkingCancellation: true)
        }
        try Task.checkCancellation()

        let targetExists = try entryExists(at: target)
        if targetExists && !(sameLocation && token != nil) {
            // SwiftUI may hand the writer an empty replacement directory, not the live document URL.
            guard !sameLocation, try withDirectory(path: target.path, { try directoryIsEmpty($0) }) else {
                throw Issue.saveConflict
            }
        }
        try publish(replacing: targetExists)
        return finalNext
    }

    private static func write(_ snapshot: ProjectPackage, to root: URL, base: URL?,
                              previous: ProjectPackage?, onAssetWrite: ((String) throws -> Void)?) throws {
        let manager = FileManager.default
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var budget = Budget()
        func writeBytes(_ bytes: Data, to url: URL) throws {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .withoutOverwriting)
        }
        func put(_ path: String, _ bytes: Data) throws {
            try Task.checkCancellation()
            try budget.add(size: bytes.count, path: path)
            try writeBytes(bytes, to: root.appending(path: path))
        }
        let graph = snapshot.graph
        try put("manifest.json", encoder.encode(graph.project))
        try put("assets/manifest.json", encoder.encode(graph.assets))
        for canon in snapshot.canon {
            try put(canonPath(canon.id), encoder.encode(canon))
        }
        for revision in graph.revisions {
            try put(revisionPath(revision.id), encoder.encode(revision))
        }
        for (reference, episode) in snapshot.episodes {
            try put(episodePath(reference), episode.encodePackageJSON(using: encoder, maxBytes: jsonLimit))
        }
        let previousAssets = previous.map { package in
            Dictionary(uniqueKeysWithValues: package.graph.assets.map { ($0.digest, $0) })
        } ?? [:]
        guard snapshot.media.count == graph.assets.count else { throw Issue.invalidLayout }
        for asset in graph.assets {
            try Task.checkCancellation()
            guard let bytes = snapshot.media[asset.digest] else { throw ProjectValidationError.missingAsset }
            guard bytes.count <= mediaLimit else { throw Issue.boundsExceeded }
            let path = try asset.relativePath()
            try budget.add(size: bytes.count, path: path)
            try validateMedia(asset, bytes: bytes)
            let destination = root.appending(path: path)
            if let base, previousAssets[asset.digest] == asset {
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? cloneMatchesSnapshot(path, from: base, into: root, bytes: bytes)) == true { continue }
                if try entryExists(at: destination) { try manager.removeItem(at: destination) }
            }
            try writeBytes(bytes, to: destination)
            try onAssetWrite?(path)
        }
    }

    private static func cloneMatchesSnapshot(_ path: String, from base: URL, into staging: URL,
                                             bytes: Data) throws -> Bool {
        try withDirectory(path: base.path) { source in
            try withDirectory(path: staging.path) { destination in
                let cloned = try withRegularFile(at: path, in: source, size: bytes.count) { fd in
                    fclonefileat(fd, destination, path, UInt32(CLONE_NOFOLLOW_ANY | CLONE_NOOWNERCOPY)) == 0
                }
                // Compare the private staged inode, not the mutable original, with the SHA-256-verified snapshot.
                guard cloned else { return false }
                return try contents(at: path, in: destination, sizes: [path: bytes.count]) == bytes
            }
        }
    }

    // AppKit can supply a populated temporary destination. Both aliases must be the only links
    // to the same inode at the same relative path. Normal reads and standalone saves never accept it.
    private static func withDocumentHandoff<T>(base: URL, target: URL, baseline: HandoffBaseline,
                                                _ body: (Int32, Int32, [String: Int]) throws -> T) throws -> T {
        try withDirectory(path: base.path) { live in
            try withDirectory(path: target.path) { mirror in
                let left = try FileIdentity(descriptor: live), right = try FileIdentity(descriptor: mirror)
                guard left == baseline.root, left.device == right.device, left.inode != right.inode else {
                    throw Issue.unsafeFile
                }
                let files = try scan(live, pairedWith: mirror, visitFile: { path, info in
                    guard baseline.files[path] == FileIdentity(info) else { throw Issue.saveConflict }
                })
                guard files.count == baseline.files.count, try scan(mirror, pairedWith: live) == files else {
                    throw Issue.saveConflict
                }
                return try body(live, mirror, files)
            }
        }
    }

    private static func directoryIsEmpty(_ fd: Int32) throws -> Bool {
        do { try entries(in: fd) { _ in throw Issue.saveConflict } }
        catch Issue.saveConflict { return false }
        return true
    }

    private static func entryExists(at url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) == 0 { return true }
        if errno == ENOENT { return false }
        throw posixError()
    }

    private static func performSync(_ fd: Int32, _ command: Int32, _ sync: Sync) throws {
        do { try sync(fd, command) }
        catch let error where isUnsupportedFullSync(error) { throw Issue.unsupportedSaveVolume }
    }

    private static func isUnsupportedFullSync(_ error: any Error) -> Bool {
        let error = error as NSError
        guard error.domain == NSPOSIXErrorDomain else { return false }
        // XNU treats ENOTTY, ENOTSUP and EINVAL from a filesystem's VNOP_IOCTL as an unimplemented
        // sync when promoting F_BARRIERFSYNC to F_FULLFSYNC:
        // https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_descrip.c
        // Apple's WebDAV VNOP_IOCTL returns ENOTTY for ioctl commands it does not implement:
        // https://github.com/apple-oss-distributions/webdavfs/blob/a239d37d7407700119e9c92f66f38ab0a296cb0f/webdav_fs.kextproj/webdav_fs.kmodproj/webdav_vnops.c
        // EOPNOTSUPP aliases ENOTSUP on Darwin; generic I/O errors such as EIO stay distinct.
        return error.code == Int(ENOTSUP) || error.code == Int(EOPNOTSUPP)
            || error.code == Int(ENOTTY) || error.code == Int(EINVAL)
    }

    private static func syncDescriptor(_ fd: Int32, _ command: Int32) throws {
        while fcntl(fd, command) != 0 {
            if errno != EINTR { throw posixError() }
        }
    }

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
