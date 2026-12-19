import Darwin
import Foundation
import StudioCore
import StudioMedia

struct ProjectPackage: Sendable {
    let graph: PackageGraph
    let media: [String: Data]
    var episodes: [EpisodeReference: Episode] = [:]
    let canon: [CanonRevision]

    static func empty() -> Self {
        let graph = PackageGraph.empty()
        return Self(graph: graph, media: [:], canon: graph.canonRevisionIDs.map { CanonRevision(id: $0, facts: []) })
    }

    func validate(extending previous: Self? = nil, checkingCancellation: Bool = false) throws {
        if checkingCancellation { try Task.checkCancellation() }
        try graph.validate(extending: previous?.graph, checkingCancellation: checkingCancellation)
        if checkingCancellation { try Task.checkCancellation() }
        try graph.validateCanon(canon, extending: previous?.canon ?? [], checkingCancellation: checkingCancellation)
        guard episodes.count == graph.episodes.count else { throw ProjectPackageIO.Issue.invalidLayout }
        if let previous, !previous.episodes.allSatisfy({ episodes[$0.key] == $0.value }) {
            throw ProjectValidationError.acceptedHistoryChanged
        }
        let canonByID = Dictionary(uniqueKeysWithValues: canon.map { ($0.id, $0) })
        for record in graph.episodes {
            if checkingCancellation { try Task.checkCancellation() }
            guard let episode = episodes[record.reference],
                  episode.record(revisionID: record.reference.revisionID) == record,
                  let canon = canonByID[episode.canonRevisionID] else { throw ProjectPackageIO.Issue.invalidLayout }
            let approved = try canon.approved(assets: graph.assets)
            try episode.validateDraft(expectedBrief: episode.brief, approvedFacts: approved.productFacts, assets: graph.assets,
                                      characters: approved.characters, requirePairedScriptLines: false,
                                      validateScenes: false)
            for shot in episode.shots where shot.visual.template != .scene
                && (shot.sceneValidation != nil || shot.hasUnreadableSceneValidation) {
                throw ProjectPackageIO.Issue.invalidLayout
            }
        }
    }

    func selecting(head: UUID, token: UUID? = nil) throws -> Self {
        guard let revision = graph.revisions.first(where: { $0.id == head }) else {
            throw ProjectValidationError.missingHead
        }
        let project = Project(id: graph.project.id, headRevisionID: head, saveToken: token ?? graph.project.saveToken,
                              episodeIDs: revision.snapshot.episodes.map(\.episodeID))
        return Self(graph: PackageGraph(project: project, revisions: graph.revisions, episodes: graph.episodes,
                                       canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets), media: media, episodes: episodes, canon: canon)
    }
}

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
    }

    /// Legacy packages predate persisted scene validation: recompute a passing report so the next save stores it.
    mutating func restoreMissingSceneValidation() {
        var updated = episodes
        for (reference, episode) in episodes {
            guard let canon = canon.first(where: { $0.id == episode.canonRevisionID }),
                  let approved = try? canon.approved(assets: graph.assets) else { continue }
            let context = episode.sceneValidationContext(approvedFacts: approved.productFacts, assets: graph.assets,
                                                          characters: approved.characters)
            var shots = episode.shots
            var changed = false
            for index in shots.indices where shots[index].sceneValidation == nil
                && !shots[index].hasUnreadableSceneValidation {
                guard let scene = shots[index].sceneLayer else { continue }
                let report = SceneValidator.validate(scene, context: context, mode: .draft)
                guard report.isPass else { continue }
                let shot = shots[index]
                shots[index] = Shot(id: shot.id, range: shot.range, visual: shot.visual,
                                    renderAssetDigest: shot.renderAssetDigest, sceneValidation: report)
                changed = true
            }
            if changed {
                updated[reference] = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                                             shots: shots, editions: episode.editions)
            }
        }
        episodes = updated
    }
}

private extension Shot {
    var sceneLayer: SceneV1? {
        guard visual.template == .scene, case let .scene(scene)? = visual.layers.first else { return nil }
        return scene
    }
}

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

enum ProjectPackageIO {
    enum Issue: LocalizedError, Equatable {
        case invalidLayout, boundsExceeded, unsafeFile, saveConflict, unsupportedVersion, saveFailed, saveDurabilityUnconfirmed
        case unsupportedSaveVolume

        var errorDescription: String? {
            switch self {
            case .invalidLayout, .unsafeFile: studioText("CamStudio can’t open this damaged or unsafe project.")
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

    typealias Sync = (Int32, Int32) throws -> Void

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

    private static let jsonLimit = 4 * 1024 * 1024
    private static let mediaLimit = 256 * 1024 * 1024
    private static let totalLimit = 1024 * 1024 * 1024
    private static let fileLimit = 1024

    static func read(from url: URL) throws -> ProjectPackage {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<ProjectPackage, any Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try readCoordinated(from: url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Issue.unsafeFile }
        return try result.get()
    }

    @concurrent static func observedManifest(at url: URL, coordinator: sending NSFileCoordinator) async throws -> Project {
        var failure: NSError?
        var result: Result<Project, any Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &failure) { url in
            result = Result { try manifestCoordinated(at: url) }
        }
        if let failure { throw failure }
        guard let result else { throw Issue.saveConflict }
        return try result.get()
    }

    static func manifestCoordinated(at url: URL) throws -> Project {
        try withDirectory(path: url.path) { try manifest(in: $0) }
    }

    private static func manifest(in root: Int32, pairedWith mirror: Int32? = nil) throws -> Project {
        var info = stat()
        guard fstatat(root, "manifest.json", &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, mirror != nil || info.st_nlink == 1,
              (1...4096).contains(info.st_size) else { throw Issue.saveConflict }
        let data = try contents(at: "manifest.json", in: root, sizes: ["manifest.json": Int(info.st_size)], pairedWith: mirror)
        return try JSONDecoder().decode(Project.self, from: data)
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

    static func readCoordinated(from url: URL) throws -> ProjectPackage {
        try readCoordinated(from: url, includingMedia: true)
    }

    private static func readCoordinated(from url: URL, includingMedia: Bool) throws -> ProjectPackage {
        try withDirectory(path: url.path) { try read(in: $0, includingMedia: includingMedia) }
    }

    private static func read(in root: Int32, includingMedia: Bool, pairedWith mirror: Int32? = nil,
                             scanned: [String: Int]? = nil) throws -> ProjectPackage {
        do {
            let files = try scanned ?? scan(root, pairedWith: mirror)
            let decoder = JSONDecoder()
            func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
                try decoder.decode(type, from: contents(at: path, in: root, sizes: files, pairedWith: mirror))
            }
            let project = try decode(Project.self, "manifest.json")
            guard project.formatVersion == Project.currentFormatVersion else {
                throw Issue.unsupportedVersion
            }
            let assets = try decode([Asset].self, "assets/manifest.json")
            var canon: [CanonRevision] = [], episodes: [EpisodeReference: Episode] = [:], revisions: [Revision] = []
            var consumed: Set<String> = ["manifest.json", "assets/manifest.json"]
            for path in files.keys {
                let parts = path.split(separator: "/").map(String.init)
                switch parts[0] {
                case "canon":
                    let file = try decode(CanonRevision.self, path)
                    guard path == canonPath(file.id) else { throw Issue.invalidLayout }
                    canon.append(file)
                case "episodes":
                    let data = try contents(at: path, in: root, sizes: files, pairedWith: mirror)
                    let episode: Episode
                    do {
                        episode = try Episode.decodePackageJSON(data, maxBytes: jsonLimit)
                    } catch let error as SceneDecodeError where error.reason == .unsupportedVersion {
                        throw Issue.unsupportedVersion
                    }
                    guard let revisionID = UUID(uuidString: String(parts[2].dropLast(5))) else { throw Issue.invalidLayout }
                    let ref = EpisodeReference(episodeID: episode.id, revisionID: revisionID)
                    guard path == episodePath(ref) else { throw Issue.invalidLayout }
                    episodes[ref] = episode
                case "revisions":
                    let revision = try decode(Revision.self, path)
                    guard path == revisionPath(revision.id) else { throw Issue.invalidLayout }
                    revisions.append(revision)
                default: continue
                }
                consumed.insert(path)
            }
            let graph = PackageGraph(project: project, revisions: revisions.sorted { $0.id < $1.id },
                                     episodes: episodes.map { $0.value.record(revisionID: $0.key.revisionID) },
                                     canonRevisionIDs: canon.map(\.id), assets: assets)
            var package = ProjectPackage(graph: graph, media: [:], episodes: episodes, canon: canon)
            try package.validate()
            package.restoreMissingSceneValidation()
            guard includingMedia else {
                var expected = consumed
                // The snapshot can restore missing or damaged media, but not unrecognized package entries.
                for asset in assets { expected.insert(try asset.relativePath()) }
                guard files.keys.allSatisfy(expected.contains) else { throw Issue.invalidLayout }
                return package
            }
            var media: [String: Data] = [:]
            for asset in assets {
                let path = try asset.relativePath()
                let bytes = try contents(at: path, in: root, sizes: files, pairedWith: mirror)
                try validateMedia(asset, bytes: bytes)
                media[asset.digest] = bytes
                consumed.insert(path)
            }
            guard consumed.count == files.count else { throw Issue.invalidLayout }
            return ProjectPackage(graph: graph, media: media, episodes: package.episodes, canon: canon)
        }
    }

    /// Stages a new package in a private sibling and publishes it with `renameatx_np`.
    /// Cancellation is honored through staging and validation and immediately before rename;
    /// after `renameatx_np` succeeds the new package is visible and cancellation cannot roll the save back.
    static func saveCoordinated(_ package: ProjectPackage, to destination: URL, original: URL?, expecting token: UUID?,
                                publicationToken: UUID, beforePublish: () throws -> Void = {},
                                onAssetWrite: ((String) throws -> Void)? = nil,
                                sync: @escaping Sync = syncDescriptor,
                                volumeCache: VolumeProbeCache = .shared,
                                documentHandoff: Bool = false) throws -> ProjectPackage {
        try Task.checkCancellation()
        let target = destination.standardizedFileURL
        let base = original?.standardizedFileURL
        let sameLocation = base.map {
            $0.lastPathComponent == target.lastPathComponent &&
                $0.deletingLastPathComponent().resolvingSymlinksInPath() == target.deletingLastPathComponent().resolvingSymlinksInPath()
        } ?? false
        let manager = FileManager.default
        try package.validate(checkingCancellation: true)
        let next = try package.selecting(head: package.graph.project.headRevisionID, token: publicationToken)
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
        var handoff: URL?
        if let token, let base, try entryExists(at: base) {
            if documentHandoff, !sameLocation, try entryExists(at: target),
               try withDirectory(path: target.path, { try !directoryIsEmpty($0) }) {
                previous = try withDocumentHandoff(base: base, target: target) { live, mirror, files in
                    guard try manifest(in: live, pairedWith: mirror).saveToken == token else { throw Issue.saveConflict }
                    return try read(in: live, includingMedia: false, pairedWith: mirror, scanned: files)
                }
                handoff = target
            } else {
                previous = try readCoordinated(from: base, includingMedia: false)
            }
        }
        try write(next, to: staging, base: base, previous: previous, onAssetWrite: onAssetWrite)
        try Task.checkCancellation()
        try withDirectory(path: staging.path) { _ = try scan($0, sync: sync) }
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
            try withDocumentHandoff(base: base, target: handoff) { live, mirror, files in
                guard try manifest(in: live, pairedWith: mirror).saveToken == token else { throw Issue.saveConflict }
                try next.validate(extending: read(in: live, includingMedia: false, pairedWith: mirror, scanned: files),
                                  checkingCancellation: true)
                try publish(replacing: true, handoff: (live, mirror, base))
            }
            return next
        }
        if let token {
            guard let base, let previous, try manifestCoordinated(at: base).saveToken == token else { throw Issue.saveConflict }
            try next.validate(extending: previous, checkingCancellation: true)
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
        return next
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

    private static func validateMedia(_ asset: Asset, bytes: Data) throws {
        _ = try MediaAdmission.admit(asset, bytes: bytes)
    }

    private struct Budget {
        var count = 0
        var total = 0

        mutating func add(size: Int, path: String) throws {
            let limit = path.hasPrefix("assets/sha256/") ? mediaLimit : jsonLimit
            guard count < fileLimit, (0...limit).contains(size), size <= totalLimit - total else {
                throw Issue.boundsExceeded
            }
            count += 1
            total += size
        }
    }

    // AppKit can supply a populated temporary destination. Both aliases must be the only links
    // to the same inode at the same relative path. Normal reads and standalone saves never accept it.
    private static func withDocumentHandoff<T>(base: URL, target: URL,
                                                _ body: (Int32, Int32, [String: Int]) throws -> T) throws -> T {
        try withDirectory(path: base.path) { live in
            try withDirectory(path: target.path) { mirror in
                var left = stat(), right = stat()
                guard fstat(live, &left) == 0, fstat(mirror, &right) == 0,
                      left.st_dev == right.st_dev, left.st_ino != right.st_ino else { throw Issue.unsafeFile }
                let files = try scan(live, pairedWith: mirror)
                guard try scan(mirror, pairedWith: live) == files else { throw Issue.saveConflict }
                return try body(live, mirror, files)
            }
        }
    }

    private static func scan(_ root: Int32, sync: Sync? = nil, pairedWith mirror: Int32? = nil) throws -> [String: Int] {
        var files: [String: Int] = [:]
        var budget = Budget()
        var directoryCount = 0
        func visit(_ fd: Int32, parts: [String]) throws {
            // Cancellation checkpoints belong to the save staging flush, not ordinary package reads.
            if sync != nil { try Task.checkCancellation() }
            directoryCount += 1
            guard directoryCount <= fileLimit + 5 else { throw Issue.boundsExceeded }
            try entries(in: fd) { name in
                if sync != nil { try Task.checkCancellation() }
                let components = parts + [name]
                let path = components.joined(separator: "/")
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    guard allowedDirectory(components) else { throw Issue.invalidLayout }
                    try withDirectory(path: name, parent: fd) { try visit($0, parts: components) }
                case S_IFREG:
                    guard allowedFile(components) else { throw Issue.invalidLayout }
                    guard let size = Int(exactly: info.st_size) else { throw Issue.boundsExceeded }
                    try budget.add(size: size, path: path)
                    files[path] = size
                    if let mirror {
                        try checkPairedLeaf(info, path: path, in: mirror)
                    } else if info.st_nlink != 1 {
                        throw Issue.unsafeFile
                    }
                    if let sync {
                        try withRegularFile(at: name, in: fd, size: size) {
                            try performSync($0, F_FULLFSYNC, sync)
                        }
                    }
                default: throw Issue.unsafeFile
                }
            }
            // Directory entries must reach disk after their files and subdirectories.
            if let sync { try performSync(fd, F_FULLFSYNC, sync) }
        }
        try visit(root, parts: [])
        return files
    }

    private static func allowedDirectory(_ parts: [String]) -> Bool {
        switch parts.count {
        case 1: return ["assets", "revisions", "episodes", "canon"].contains(parts[0])
        case 2: return parts == ["assets", "sha256"] || (parts[0] == "episodes" && canonicalUUID(parts[1]))
        case 3: return parts[0] == "assets" && parts[1] == "sha256" && hex(parts[2], count: 2)
        default: return false
        }
    }

    private static func allowedFile(_ parts: [String]) -> Bool {
        let name = parts[parts.count - 1]
        switch parts.count {
        case 1: return name == "manifest.json"
        case 2: return parts == ["assets", "manifest.json"] ||
            (["revisions", "canon"].contains(parts[0]) && uuidJSON(name))
        case 3: return parts[0] == "episodes" && uuidJSON(name)
        case 4:
            let fields = name.split(separator: ".", omittingEmptySubsequences: false)
            return parts[0] == "assets" && fields.count == 2 && fields[0].hasPrefix(parts[2]) &&
                hex(String(fields[0]), count: 64) && Asset.Format(rawValue: String(fields[1])) != nil
        default: return false
        }
    }

    private static func hex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func canonicalUUID(_ name: String) -> Bool { UUID(uuidString: name)?.uuidString.lowercased() == name }
    private static func uuidJSON(_ name: String) -> Bool { name.hasSuffix(".json") && canonicalUUID(String(name.dropLast(5))) }
    private static func canonPath(_ id: UUID) -> String { "canon/\(id.uuidString.lowercased()).json" }
    private static func revisionPath(_ id: UUID) -> String { "revisions/\(id.uuidString.lowercased()).json" }
    private static func episodePath(_ ref: EpisodeReference) -> String {
        "episodes/\(ref.episodeID.uuidString.lowercased())/\(ref.revisionID.uuidString.lowercased()).json"
    }

    private static func contents(at path: String, in root: Int32, sizes: [String: Int], pairedWith mirror: Int32? = nil) throws -> Data {
        guard let size = sizes[path] else { throw Issue.invalidLayout }
        return try withRegularFile(at: path, in: root, size: size, pairedWith: mirror) { fd in
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            let data = try handle.read(upToCount: size + 1) ?? Data()
            guard data.count == size else { throw Issue.unsafeFile }
            return data
        }
    }

    private static func withRegularFile<T>(at path: String, in root: Int32, size: Int, pairedWith mirror: Int32? = nil,
                                           _ body: (Int32) throws -> T) throws -> T {
        try withLeaf(at: path, in: root) { fd, info in
            guard info.st_size == size else { throw Issue.unsafeFile }
            if let mirror { try checkPairedLeaf(info, path: path, in: mirror) }
            else if info.st_nlink != 1 { throw Issue.unsafeFile }
            return try body(fd)
        }
    }

    private static func checkPairedLeaf(_ info: stat, path: String, in mirror: Int32) throws {
        guard info.st_nlink == 2 else { throw Issue.unsafeFile }
        try withLeaf(at: path, in: mirror) { _, other in
            guard other.st_nlink == 2, other.st_dev == info.st_dev, other.st_ino == info.st_ino,
                  other.st_size == info.st_size else { throw Issue.unsafeFile }
        }
    }

    private static func withLeaf<T>(at path: String, in root: Int32, _ body: (Int32, stat) throws -> T) throws -> T {
        let parts = path.split(separator: "/").map(String.init)
        func openLeaf(_ parent: Int32, _ i: Int) throws -> T {
            if i < parts.count - 1 {
                return try withDirectory(path: parts[i], parent: parent) { try openLeaf($0, i + 1) }
            }
            let fd = openat(parent, parts[i], O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw posixError() }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Issue.unsafeFile }
            return try body(fd, info)
        }
        return try openLeaf(root, 0)
    }

    private static func withDirectory<T>(path: String, parent: Int32 = AT_FDCWD, _ body: (Int32) throws -> T) throws -> T {
        let fd = openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        return try body(fd)
    }

    private static func entries(in fd: Int32, _ body: (String) throws -> Void) throws {
        let streamFD = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        guard streamFD >= 0 else { throw posixError() }
        guard let stream = fdopendir(streamFD) else { close(streamFD); throw posixError() }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw posixError() }
                return
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name else { throw Issue.invalidLayout }
            if name != ".", name != ".." { try body(name) }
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