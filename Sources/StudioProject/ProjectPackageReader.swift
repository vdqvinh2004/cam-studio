import Darwin
import Foundation
import StudioCore
import StudioMedia

package struct ProjectPackage: Sendable {
    package let graph: PackageGraph
    package let media: [String: Data]
    package private(set) var episodes: [EpisodeReference: Episode]
    package let canon: [CanonRevision]

    package init(graph: PackageGraph, media: [String: Data], episodes: [EpisodeReference: Episode] = [:],
                 canon: [CanonRevision]) {
        self.graph = graph
        self.media = media
        self.episodes = episodes
        self.canon = canon
    }

    package static func empty() -> Self {
        let graph = PackageGraph.empty()
        return Self(graph: graph, media: [:], canon: graph.canonRevisionIDs.map { CanonRevision(id: $0, facts: []) })
    }

    package func validate(extending previous: Self? = nil, checkingCancellation: Bool = false) throws {
        if checkingCancellation { try Task.checkCancellation() }
        try graph.validate(extending: previous?.graph, checkingCancellation: checkingCancellation)
        if graph.project.formatVersion == Project.currentFormatVersion,
           episodes.values.contains(where: { $0.audio != nil }) {
            throw ProjectValidationError.unsupportedFormat(graph.project.formatVersion)
        }
        if checkingCancellation { try Task.checkCancellation() }
        try graph.validateCanon(canon, extending: previous?.canon ?? [], checkingCancellation: checkingCancellation)
        guard episodes.count == graph.episodes.count else { throw ProjectPackageReader.Issue.invalidLayout }
        if let previous, !previous.episodes.allSatisfy({ episodes[$0.key] == $0.value }) {
            throw ProjectValidationError.acceptedHistoryChanged
        }
        let canonByID = Dictionary(uniqueKeysWithValues: canon.map { ($0.id, $0) })
        for record in graph.episodes {
            if checkingCancellation { try Task.checkCancellation() }
            guard let episode = episodes[record.reference],
                  episode.record(revisionID: record.reference.revisionID) == record,
                  let canon = canonByID[episode.canonRevisionID] else { throw ProjectPackageReader.Issue.invalidLayout }
            let approved = try canon.approved(assets: graph.assets)
            try episode.validateDraft(expectedBrief: episode.brief, approvedFacts: approved.productFacts, assets: graph.assets,
                                      characters: approved.characters, requirePairedScriptLines: false,
                                      validateScenes: false)
            for shot in episode.shots where shot.visual.template != .scene
                && (shot.sceneValidation != nil || shot.hasUnreadableSceneValidation) {
                throw ProjectPackageReader.Issue.invalidLayout
            }
        }
    }

    package func selecting(head: UUID, token: UUID? = nil) throws -> Self {
        guard let revision = graph.revisions.first(where: { $0.id == head }) else {
            throw ProjectValidationError.missingHead
        }
        let project = Project(formatVersion: graph.project.formatVersion, id: graph.project.id, headRevisionID: head,
                              saveToken: token ?? graph.project.saveToken,
                              episodeIDs: revision.snapshot.episodes.map(\.episodeID))
        return Self(graph: PackageGraph(project: project, revisions: graph.revisions, episodes: graph.episodes,
                                       canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets), media: media, episodes: episodes, canon: canon)
    }

    package func withFormatVersion(_ version: Int) throws -> Self {
        guard Project.supportedFormatVersions.contains(version) else {
            throw ProjectValidationError.unsupportedFormat(version)
        }
        guard version != graph.project.formatVersion else { return self }
        let project = graph.project
        let updated = Project(formatVersion: version, id: project.id, headRevisionID: project.headRevisionID,
                              saveToken: project.saveToken, episodeIDs: project.episodeIDs)
        return Self(graph: PackageGraph(project: updated, revisions: graph.revisions, episodes: graph.episodes,
                                       canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets),
                    media: media, episodes: episodes, canon: canon)
    }

    package func preparingForWrite() throws -> Self {
        guard Project.supportedFormatVersions.contains(graph.project.formatVersion) else {
            throw ProjectValidationError.unsupportedFormat(graph.project.formatVersion)
        }
        let version = graph.project.formatVersion == Project.currentFormatVersion
            && episodes.values.contains(where: { $0.audio != nil })
            ? Project.audioFormatVersion : graph.project.formatVersion
        return try withFormatVersion(version)
    }
}

extension ProjectPackage {
    /// Legacy packages predate persisted scene validation: recompute a passing report so the next save stores it.
    fileprivate mutating func restoreMissingSceneValidation() {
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
                                             shots: shots, editions: episode.editions, audio: episode.audio)
            }
        }
        episodes = updated
    }
}

package extension Shot {
    var sceneLayer: SceneV1? {
        guard visual.template == .scene, case let .scene(scene)? = visual.layers.first else { return nil }
        return scene
    }
}

/// Bounded package reading and validation shared by the app and the local CLI.
package enum ProjectPackageReader {
    package enum Issue: Error, Equatable {
        case invalidLayout, boundsExceeded, unsafeFile, saveConflict, unsupportedVersion, saveFailed, saveDurabilityUnconfirmed
        case unsupportedSaveVolume, packagePathChanged
    }

    package static let jsonLimit = 4 * 1024 * 1024
    package static let mediaLimit = 256 * 1024 * 1024
    private static let totalLimit = 1024 * 1024 * 1024
    private static let fileLimit = 1024

    /// Coordinates access to the saved bytes without asking a presenter to save its draft.
    /// CLI callers keep their admitted directory open for the entire read.
    package static func read(from url: URL, admittedDirectory: Int32? = nil) throws -> ProjectPackage {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<ProjectPackage, any Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { url in
            result = Result {
                guard let admittedDirectory else { return try readCoordinated(from: url) }
                let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard fd >= 0 else { throw Issue.packagePathChanged }
                defer { close(fd) }
                var expected = stat(), actual = stat()
                guard fstat(admittedDirectory, &expected) == 0, fstat(fd, &actual) == 0,
                      expected.st_dev == actual.st_dev, expected.st_ino == actual.st_ino else {
                    throw Issue.packagePathChanged
                }
                return try read(in: fd, includingMedia: true)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Issue.unsafeFile }
        return try result.get()
    }

    @concurrent package static func observedManifest(at url: URL, coordinator: sending NSFileCoordinator) async throws -> Project {
        var failure: NSError?
        var result: Result<Project, any Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &failure) { url in
            result = Result { try manifestCoordinated(at: url) }
        }
        if let failure { throw failure }
        guard let result else { throw Issue.saveConflict }
        return try result.get()
    }

    package static func manifestCoordinated(at url: URL) throws -> Project {
        try withDirectory(path: url.path) { try manifest(in: $0) }
    }

    package static func manifest(in root: Int32, pairedWith mirror: Int32? = nil) throws -> Project {
        var info = stat()
        guard fstatat(root, "manifest.json", &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, mirror != nil || info.st_nlink == 1,
              (1...4096).contains(info.st_size) else { throw Issue.saveConflict }
        let data = try contents(at: "manifest.json", in: root, sizes: ["manifest.json": Int(info.st_size)], pairedWith: mirror)
        return try JSONDecoder().decode(Project.self, from: data)
    }

    package static func readCoordinated(from url: URL, includingMedia: Bool = true) throws -> ProjectPackage {
        try withDirectory(path: url.path) { try read(in: $0, includingMedia: includingMedia) }
    }

    package static func read(in root: Int32, includingMedia: Bool, pairedWith mirror: Int32? = nil,
                             scanned: [String: Int]? = nil) throws -> ProjectPackage {
        let files = try scanned ?? scan(root, pairedWith: mirror)
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
            try decoder.decode(type, from: contents(at: path, in: root, sizes: files, pairedWith: mirror))
        }
        let project = try decode(Project.self, "manifest.json")
        guard Project.supportedFormatVersions.contains(project.formatVersion) else {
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
        if project.formatVersion == Project.currentFormatVersion,
           episodes.values.contains(where: { $0.audio != nil }) {
            throw Issue.unsupportedVersion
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

    package static func validateMedia(_ asset: Asset, bytes: Data) throws {
        _ = try MediaAdmission.admit(asset, bytes: bytes)
    }

    package struct Budget {
        private var count = 0
        private var total = 0

        package init() {}

        package mutating func add(size: Int, path: String) throws {
            let limit = path.hasPrefix("assets/sha256/") ? mediaLimit : jsonLimit
            guard count < fileLimit, (0...limit).contains(size), size <= totalLimit - total else {
                throw Issue.boundsExceeded
            }
            count += 1
            total += size
        }
    }

    package static func scan(_ root: Int32, afterEntry: ((Int32) throws -> Void)? = nil,
                             pairedWith mirror: Int32? = nil,
                             visitFile: ((String, stat) throws -> Void)? = nil) throws -> [String: Int] {
        var files: [String: Int] = [:]
        var budget = Budget()
        var directoryCount = 0
        func visit(_ fd: Int32, parts: [String]) throws {
            // Only the app staging scan supplies a callback and checks cancellation here.
            if afterEntry != nil { try Task.checkCancellation() }
            directoryCount += 1
            guard directoryCount <= fileLimit + 5 else { throw Issue.boundsExceeded }
            try entries(in: fd) { name in
                if afterEntry != nil { try Task.checkCancellation() }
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
                    try visitFile?(path, info)
                    if let afterEntry {
                        try withRegularFile(at: name, in: fd, size: size) {
                            try afterEntry($0)
                        }
                    }
                default: throw Issue.unsafeFile
                }
            }
            // Directory entries must reach disk after their files and subdirectories.
            try afterEntry?(fd)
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
    package static func canonPath(_ id: UUID) -> String { "canon/\(id.uuidString.lowercased()).json" }
    package static func revisionPath(_ id: UUID) -> String { "revisions/\(id.uuidString.lowercased()).json" }
    package static func episodePath(_ ref: EpisodeReference) -> String {
        "episodes/\(ref.episodeID.uuidString.lowercased())/\(ref.revisionID.uuidString.lowercased()).json"
    }

    package static func contents(at path: String, in root: Int32, sizes: [String: Int], pairedWith mirror: Int32? = nil) throws -> Data {
        guard let size = sizes[path] else { throw Issue.invalidLayout }
        return try withRegularFile(at: path, in: root, size: size, pairedWith: mirror) { fd in
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            let data = try handle.read(upToCount: size + 1) ?? Data()
            guard data.count == size else { throw Issue.unsafeFile }
            return data
        }
    }

    package static func withRegularFile<T>(at path: String, in root: Int32, size: Int, pairedWith mirror: Int32? = nil,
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

    package static func withDirectory<T>(path: String, parent: Int32 = AT_FDCWD, _ body: (Int32) throws -> T) throws -> T {
        let fd = openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        return try body(fd)
    }

    package static func entries(in fd: Int32, _ body: (String) throws -> Void) throws {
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

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
