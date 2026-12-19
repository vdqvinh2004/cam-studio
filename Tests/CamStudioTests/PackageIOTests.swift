import CamKit
import Darwin
import Foundation
import StudioCore
import Testing
import os
@testable import CamStudio

@Suite struct PackageIOTests {
    @Test func movedPackageReopensWithItsPublishedIdentity() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let original = ProjectPackage.empty()
            let saved = try saveAndReopen(original, to: url)
            #expect(saved.graph.project.saveToken != original.graph.project.saveToken)
            let moved = directory.appending(path: "Moved.camstudio")
            try FileManager.default.moveItem(at: url, to: moved)
            let reopened = try ProjectPackageIO.read(from: moved)
            #expect(reopened.graph.project == saved.graph.project)
            #expect(reopened.graph.revisions == original.graph.revisions)
            #expect(reopened.graph.canonRevisionIDs == original.graph.canonRevisionIDs)
        }
    }

    @Test(arguments: [Data("not JSON".utf8), Data(#"{"formatVersion":2}"#.utf8)])
    func invalidManifestNeverGetsOverwritten(bytes: Data) throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let original = try saveAndReopen(.empty(), to: url)
            let manifest = url.appending(path: "manifest.json")
            try bytes.write(to: manifest)
            #expect(throws: (any Error).self) { try ProjectPackageIO.read(from: url) }
            #expect(throws: (any Error).self) {
                try ProjectPackageIO.save(original, to: url, expecting: original.graph.project.saveToken)
            }
            #expect(try Data(contentsOf: manifest) == bytes)
        }
    }

    @Test func aNewerCompleteManifestGetsItsOwnError() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let saved = try saveAndReopen(.empty(), to: url).graph.project
            let manifest = Project(formatVersion: Project.supportedFormatVersions.upperBound + 1, id: saved.id,
                                   headRevisionID: saved.headRevisionID, saveToken: saved.saveToken,
                                   episodeIDs: saved.episodeIDs)
            try JSONEncoder().encode(manifest).write(to: url.appending(path: "manifest.json"))
            #expect(throws: ProjectPackageIO.Issue.unsupportedVersion) {
                try ProjectPackageIO.read(from: url)
            }
        }
    }

    @Test func newerSceneVersionPackageRefusesWithUnsupportedVersion() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Scene.camstudio")
            let base = try exportFixturePackage()
            let reference = try #require(base.episodes.keys.first)
            let episode = try #require(base.episodes[reference])
            let fact = try #require(episode.brief.facts.first)
            let scene = SceneV1(style: .review, palette: ["#0B0D14"], nodes: [
                SceneNode(id: "fact", kind: .text, x: 0.5, y: 0.5, slot: .fact(fact.id.uuidString),
                          size: 0.08, color: "p0", align: .center, weight: .bold),
            ])
            var shots = episode.shots
            let first = shots[0]
            shots[0] = Shot(id: first.id, range: first.range,
                            visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                          keyframes: scene.cameraKeyframes(frameCount: first.range.end - first.range.start)),
                            renderAssetDigest: first.renderAssetDigest, sceneValidation: .init())
            let updated = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                                  shots: shots, editions: episode.editions)
            var episodes = base.episodes
            episodes[reference] = updated
            let package = ProjectPackage(graph: base.graph, media: base.media, episodes: episodes, canon: base.canon)
            try saveAndReopen(package, to: url)

            let enumerator = try #require(FileManager.default.enumerator(
                at: url.appending(path: "episodes"), includingPropertiesForKeys: nil))
            var edited = false
            for case let file as URL in enumerator where file.pathExtension == "json" {
                let text = try String(contentsOf: file, encoding: .utf8)
                guard let range = text.range(of: #""version":1"#) else { continue }
                try Data(text.replacingCharacters(in: range, with: #""version":2"#).utf8).write(to: file, options: .atomic)
                edited = true
                break
            }
            #expect(edited)
            #expect(throws: ProjectPackageIO.Issue.unsupportedVersion) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test(arguments: ["alien.json", "assets/sha256/zz", "assets/sha256/00/extra.jpg"])
    func rejectsUnexpectedLeaves(path: String) throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            try saveAndReopen(.empty(), to: url)
            let leaf = url.appending(path: path)
            try FileManager.default.createDirectory(at: leaf.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: leaf)
            #expect(throws: (any Error).self) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test(arguments: [true, false])
    func rejectsLinkInPlaceOfRegularLeaf(symbolic: Bool) throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            try saveAndReopen(.empty(), to: url)
            let manifest = url.appending(path: "manifest.json")
            let outside = directory.appending(path: "outside.json")
            let manager = FileManager.default
            try manager.moveItem(at: manifest, to: outside)
            if symbolic { try manager.createSymbolicLink(at: manifest, withDestinationURL: outside) }
            else { try manager.linkItem(at: outside, to: manifest) }
            #expect(throws: (any Error).self) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test func refusesOversizedJSONBeforeDecoding() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            try saveAndReopen(.empty(), to: url)
            let manifest = url.appending(path: "manifest.json")
            let handle = try FileHandle(forWritingTo: manifest)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 4 * 1024 * 1024 + 1)
            #expect(throws: ProjectPackageIO.Issue.boundsExceeded) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test(arguments: [1, 5])
    func mediaAndTotalByteLimitsPrecedeDecode(fileCount: Int) throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            try saveAndReopen(.empty(), to: url)
            let leaves = url.appending(path: "assets/sha256/00")
            try FileManager.default.createDirectory(at: leaves, withIntermediateDirectories: true)
            for i in 0..<fileCount {
                let path = leaves.appending(path: String(repeating: "0", count: 63) + "\(i).png")
                try Data().write(to: path)
                let handle = try FileHandle(forWritingTo: path)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 256 * 1024 * 1024 + (fileCount == 1 ? 1 : 0))
            }
            #expect(throws: ProjectPackageIO.Issue.boundsExceeded) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test func refusesTooManyRecognizableFilesBeforeDecodingThem() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            try saveAndReopen(.empty(), to: url)
            for _ in 0..<1024 {
                try Data().write(to: url.appending(path: "revisions/\(UUID().uuidString.lowercased()).json"))
            }
            #expect(throws: ProjectPackageIO.Issue.boundsExceeded) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test func copiedPhotoReopensButChangedBytesDoNot() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Photo.camstudio")
            let package = try saveAndReopen(packageWithPhoto(), to: url)
            let asset = try #require(package.graph.assets.first)
            let bytes = try #require(package.media[asset.digest])
            try Data(repeating: 0, count: bytes.count).write(to: url.appending(path: asset.relativePath()))
            #expect(throws: ProjectValidationError.assetDigestMismatch) { try ProjectPackageIO.read(from: url) }
        }
    }

    @Test(arguments: ["same-size", "shorter", "empty", "missing"])
    func changedDiskAssetIsRewrittenFromSnapshot(change: String) throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Photo.camstudio")
            let snapshot = try saveAndReopen(packageWithPhoto(), to: url)
            let asset = try #require(snapshot.graph.assets.first)
            let path = try asset.relativePath()
            let leaf = url.appending(path: path)
            switch change {
            case "same-size":
                var corrupted = try #require(snapshot.media[asset.digest])
                corrupted[0] ^= 0xff
                try corrupted.write(to: leaf)
            case "shorter": try Data([0x01]).write(to: leaf)
            case "empty": try Data().write(to: leaf)
            default: try FileManager.default.removeItem(at: leaf)
            }
            var fullWrites: [String] = []
            let repaired = try ProjectPackageIO.save(snapshot, to: url, expecting: snapshot.graph.project.saveToken,
                                                      onAssetWrite: { fullWrites.append($0) })
            #expect(fullWrites == [path])
            try expectReopened(repaired, at: url)
            #expect(repaired.media == snapshot.media)
            #expect(repaired.graph.project.saveToken != snapshot.graph.project.saveToken)
        }
    }

    @Test func badSnapshotBytesCannotBeMaskedByAnUnchangedDiskAsset() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Photo.camstudio")
            let snapshot = try saveAndReopen(packageWithPhoto(), to: url)
            let asset = try #require(snapshot.graph.assets.first)
            var bytes = try #require(snapshot.media[asset.digest])
            bytes[0] ^= 0xff
            let invalid = ProjectPackage(graph: snapshot.graph, media: [asset.digest: bytes],
                                         episodes: snapshot.episodes, canon: snapshot.canon)
            #expect(throws: ProjectValidationError.assetDigestMismatch) {
                try ProjectPackageIO.save(invalid, to: url, expecting: snapshot.graph.project.saveToken)
            }
            try expectReopened(snapshot, at: url)
        }
    }

    @Test func sameHeadPublicationsInvalidateOtherWriters() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let initial = try saveAndReopen(.empty(), to: url)
            let stale = try ProjectPackageIO.read(from: url)
            let root = initial.graph.project.headRevisionID
            let extended = try appendingRevision(to: initial)
            let advanced = try saveAndReopen(extended, to: url, expecting: initial.graph.project.saveToken)
            let undone = try saveAndReopen(advanced.selecting(head: root), to: url,
                                           expecting: advanced.graph.project.saveToken)
            #expect(undone.graph.project.headRevisionID == stale.graph.project.headRevisionID)
            #expect(throws: ProjectPackageIO.Issue.saveConflict) {
                try ProjectPackageIO.save(stale, to: url, expecting: stale.graph.project.saveToken)
            }
            #expect(try ProjectPackageIO.read(from: url).graph.project == undone.graph.project)
        }
    }

    @Test func interruptedStagingLeavesOldPackageAndNoPartialSibling() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let manager = FileManager.default
            let initial = try saveAndReopen(.empty(), to: url)
            let manifest = url.appending(path: "manifest.json")
            let oldBytes = try Data(contentsOf: manifest)
            #expect(throws: CancellationError.self) {
                try ProjectPackageIO.save(appendingRevision(to: initial), to: url,
                                          expecting: initial.graph.project.saveToken, beforePublish: { throw CancellationError() })
            }
            #expect(try Data(contentsOf: manifest) == oldBytes)
            #expect(try manager.contentsOfDirectory(atPath: directory.path) == [url.lastPathComponent])
            try expectReopened(initial, at: url)
        }
    }

    @Test func secondSaveWithNoChangesWritesNoAssets() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let first = try reviewFixture(in: .empty())
            let saved = try saveAndReopen(first, to: url)
            var writes: [String] = []
            let resaved = try ProjectPackageIO.save(saved, to: url, expecting: saved.graph.project.saveToken,
                                                    onAssetWrite: { writes.append($0) })
            #expect(writes.isEmpty)
            #expect(resaved.graph.project.saveToken != saved.graph.project.saveToken)
            try expectReopened(resaved, at: url)
            #expect(resaved.media == first.media)
        }
    }

    @Test(arguments: [false, true])
    func flushesEveryStagedEntryBeforeRenameAndParentAfter(replacing: Bool) throws {
        try withPackageDirectory { directory in
            let parent = directory.resolvingSymlinksInPath()
            let url = parent.appending(path: "Photo.camstudio")
            let fixture = try packageWithPhoto()
            let cache = ProjectPackageIO.VolumeProbeCache()
            let original: ProjectPackage?
            if replacing {
                original = try ProjectPackageIO.save(fixture, to: url, expecting: nil, volumeCache: cache)
            } else {
                let prime = parent.appending(path: "Prime.camstudio")
                _ = try ProjectPackageIO.save(fixture, to: prime, expecting: nil, volumeCache: cache)
                try FileManager.default.removeItem(at: prime)
                original = nil
            }
            let originalToken = original?.graph.project.saveToken
            let parentInode = try inode(at: parent.path)
            var flushed: [ino_t] = []
            var stagedCount = 0
            var publishedToken: UUID?
            let saved = try ProjectPackageIO.save(original ?? fixture, to: url, expecting: originalToken,
                beforePublish: {
                    let siblings = try FileManager.default.contentsOfDirectory(atPath: parent.path)
                    let stage = try #require(siblings.first { $0.hasSuffix(".tmp") })
                    let root = parent.appending(path: stage).path
                    let contents = try #require(FileManager.default.enumerator(atPath: root))
                    let paths = [root] + contents.compactMap { ($0 as? String).map { root + "/" + $0 } }
                    let byInode = try Dictionary(uniqueKeysWithValues: paths.map { (try inode(at: $0), $0) })
                    stagedCount = paths.count
                    #expect(Set(flushed) == Set(byInode.keys))
                    #expect(flushed.count == stagedCount)
                    var seen: [String] = []
                    for item in flushed {
                        let path = try #require(byInode[item])
                        #expect(!seen.contains { path.hasPrefix($0 + "/") })
                        seen.append(path)
                    }
                }, sync: { fd, command in
                    #expect(command == F_FULLFSYNC)
                    let item = try inode(of: fd)
                    if item == parentInode {
                        #expect(flushed.count == stagedCount)
                        publishedToken = try ProjectPackageIO.manifestCoordinated(at: url).saveToken
                        #expect(publishedToken != originalToken)
                    } else {
                        #expect((try? ProjectPackageIO.manifestCoordinated(at: url).saveToken) == originalToken)
                    }
                    flushed.append(item)
                }, volumeCache: cache)
            #expect(flushed.last == parentInode)
            #expect(flushed.count == stagedCount + 1)
            #expect(publishedToken == saved.graph.project.saveToken)
            try expectReopened(saved, at: url)
        }
    }

    @Test(arguments: [false, true])
    func distinguishesSyncFailureBeforeAndAfterRename(failAfterRename: Bool) throws {
        try withPackageDirectory { directory in
            let parent = directory.resolvingSymlinksInPath()
            let url = parent.appending(path: "Photo.camstudio")
            let original = try saveAndReopen(packageWithPhoto(), to: url)
            let next = try appendingRevision(to: original)
            let parentInode = try inode(at: parent.path)
            let cache = ProjectPackageIO.VolumeProbeCache()
            var parentSyncs = 0
            let sync: ProjectPackageIO.Sync = { fd, _ in
                if try inode(of: fd) == parentInode {
                    parentSyncs += 1
                    // The first parent flush probes the volume; the second follows publication.
                    if failAfterRename && parentSyncs > 1 { throw POSIXError(.EIO) }
                } else if !failAfterRename {
                    throw POSIXError(.EIO)
                }
            }
            func save() throws {
                try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken,
                                          sync: sync, volumeCache: cache)
            }
            let siblings: () throws -> [String] = { try FileManager.default.contentsOfDirectory(atPath: parent.path) }
            if failAfterRename {
                #expect(throws: ProjectPackageIO.Issue.saveDurabilityUnconfirmed, performing: save)
                #expect(try ProjectPackageIO.read(from: url).graph.project.headRevisionID == next.graph.project.headRevisionID)
                let backup = try #require(try siblings().first { $0.hasSuffix(".tmp") })
                try expectReopened(original, at: parent.appending(path: backup))
                #expect(parentSyncs == 2)
            } else {
                #expect(throws: POSIXError(.EIO), performing: save)
                try expectReopened(original, at: url)
                #expect(try siblings() == [url.lastPathComponent])
                #expect(parentSyncs == 1)
            }
        }
    }

    @Test func parentOnlyUnsupportedFullSyncRefusesBeforeStagingOrSwap() throws {
        try withPackageDirectory { directory in
            let parent = directory.resolvingSymlinksInPath()
            let url = parent.appending(path: "Photo.camstudio")
            let original = try saveAndReopen(packageWithPhoto(), to: url)
            let next = try appendingRevision(to: original)
            let before = try ProjectPackageIO.read(from: url).graph.project
            let parentInode = try inode(at: parent.path)
            let cache = ProjectPackageIO.VolumeProbeCache()
            var synced: [ino_t] = []
            let sync: ProjectPackageIO.Sync = { fd, _ in
                let item = try inode(of: fd)
                synced.append(item)
                if item == parentInode {
                    #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == [url.lastPathComponent])
                    throw POSIXError(.ENOTSUP)
                }
            }
            #expect(throws: ProjectPackageIO.Issue.unsupportedSaveVolume) {
                try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken,
                                          sync: sync, volumeCache: cache)
            }
            #expect(synced == [parentInode])
            #expect(throws: ProjectPackageIO.Issue.unsupportedSaveVolume) {
                try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken,
                                          sync: sync, volumeCache: cache)
            }
            #expect(synced == [parentInode])
            #expect(try ProjectPackageIO.read(from: url).graph.project == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == [url.lastPathComponent])
        }
    }

    @Test(arguments: [POSIXErrorCode.ENOTSUP, .ENOTTY, .EINVAL, .EIO])
    func unsupportedFullSyncVolumeIsDistinctFromIOFailure(code: POSIXErrorCode) throws {
        try withPackageDirectory { directory in
            let parent = directory.resolvingSymlinksInPath()
            let url = parent.appending(path: "Photo.camstudio")
            let original = try saveAndReopen(packageWithPhoto(), to: url)
            let next = try appendingRevision(to: original)
            let before = try ProjectPackageIO.read(from: url).graph.project
            let parentInode = try inode(at: parent.path)
            let sync: ProjectPackageIO.Sync = { fd, _ in
                if try inode(of: fd) != parentInode { throw POSIXError(code) }
            }
            if code == .EIO {
                #expect(throws: POSIXError(.EIO)) {
                    try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken, sync: sync)
                }
            } else {
                #expect(throws: ProjectPackageIO.Issue.unsupportedSaveVolume) {
                    try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken, sync: sync)
                }
            }
            #expect(try ProjectPackageIO.read(from: url).graph.project == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == [url.lastPathComponent])
        }
    }

    @Test func unsupportedFullSyncDuringStagingLeavesPackageIntact() throws {
        try withPackageDirectory { directory in
            let parent = directory.resolvingSymlinksInPath()
            let url = parent.appending(path: "Photo.camstudio")
            let original = try saveAndReopen(packageWithPhoto(), to: url)
            let next = try appendingRevision(to: original)
            let before = try ProjectPackageIO.read(from: url).graph.project
            let parentInode = try inode(at: parent.path)
            let sync: ProjectPackageIO.Sync = { fd, _ in
                if try inode(of: fd) != parentInode { throw POSIXError(.ENOTSUP) }
            }
            #expect(throws: ProjectPackageIO.Issue.unsupportedSaveVolume) {
                try ProjectPackageIO.save(next, to: url, expecting: original.graph.project.saveToken, sync: sync)
            }
            #expect(try ProjectPackageIO.read(from: url).graph.project == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == [url.lastPathComponent])
        }
    }

    @Test func unsupportedSaveVolumeExplainsLocalVolumeInBothLanguages() {
        CamLanguage.$override.withValue(false) {
            #expect(ProjectPackageIO.Issue.unsupportedSaveVolume.errorDescription ==
                    "CamStudio can’t save to this volume because it doesn’t support secure disk flushes. Save the project to a supported local volume.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(ProjectPackageIO.Issue.unsupportedSaveVolume.errorDescription ==
                    "CamStudio không thể lưu vào ổ đĩa này vì ổ đĩa không hỗ trợ ghi đồng bộ an toàn xuống đĩa. Hãy lưu dự án vào một ổ đĩa cục bộ được hỗ trợ.")
        }
    }

    @Test func cancellationDuringHistoryValidationDoesNotPublish() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let url = directory.appending(path: "Review.camstudio")
        let initial = try saveAndReopen(.empty(), to: url)
        let next = try appendingRevision(to: initial)
        let task = Task {
            try ProjectPackageIO.save(next, to: url, expecting: initial.graph.project.saveToken,
                                      beforePublish: {
                                          withUnsafeCurrentTask { $0?.cancel() }
                                          return ()
                                      })
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try ProjectPackageIO.read(from: url).graph.project == initial.graph.project)
        #expect(try manager.contentsOfDirectory(atPath: directory.path) == [url.lastPathComponent])
    }

    @Test func cancelledReadOfHealthyPackageDoesNotReportDamage() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let url = directory.appending(path: "Review.camstudio")
        let saved = try saveAndReopen(.empty(), to: url)
        let progress = ProgressManager(totalCount: 1)
        let reader = StudioDocument.Reader()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.read(from: url, progress: progress.subprogress(assigningCount: 1))
        }
        let snapshot = try await task.value
        #expect(snapshot.package.graph.project == saved.graph.project)
        #expect(snapshot.openedToken == saved.graph.project.saveToken)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_MEASURE_PACKAGE_SAVE"] == "1"))
    func measurePackageResave() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "TwoEpisodes.camstudio")
            let series = try reviewFixture(in: reviewFixture(in: .empty()))
            var media = series.media
            var assets = series.graph.assets
            for index in 0..<46 {
                let bytes = fixtureToneWAV(frequency: Double(500 + index), frames: 48_000)
                let digest = Asset.sha256(of: bytes)
                media[digest] = bytes
                assets.append(Asset(digest: digest, kind: .music, format: .wav,
                                    provenance: .init(origin: .userImport, source: "Test", rights: "Original"),
                                    exportUse: .cleared))
            }
            let graph = series.graph
            try #require(assets.count == 50 && media.count == 50 && graph.project.episodeIDs.count == 2)
            let fixture = ProjectPackage(graph: .init(project: graph.project, revisions: graph.revisions,
                                                       episodes: graph.episodes, canonRevisionIDs: graph.canonRevisionIDs,
                                                       assets: assets), media: media, episodes: series.episodes, canon: series.canon)
            var saved = try saveAndReopen(fixture, to: url)
            var samples: [Double] = []
            for index in 0...10 {
                let start = ContinuousClock.now
                saved = try ProjectPackageIO.save(saved, to: url, expecting: saved.graph.project.saveToken)
                let components = start.duration(to: .now).components
                if index > 0 { samples.append(Double(components.seconds) * 1e3 + Double(components.attoseconds) / 1e15) }
                try expectReopened(saved, at: url)
            }
            print("package-resave total_media_bytes=\(media.values.reduce(0) { $0 + $1.count }) save_ms=\(samples)")
        }
    }

    @Test func assetFailureMidSaveLeavesOldPackageIntact() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            let first = try reviewFixture(in: .empty())
            let saved = try saveAndReopen(first, to: url)
            let manifest = url.appending(path: "manifest.json")
            let oldManifest = try Data(contentsOf: manifest)
            let bytes = fixtureToneWAV(frequency: 1_234, frames: 4_800)
            let extra = Asset(digest: Asset.sha256(of: bytes), kind: .music, format: .wav,
                              provenance: .init(origin: .userImport, source: "Test", rights: "Original"),
                              exportUse: .cleared)
            var media = saved.media
            media[extra.digest] = bytes
            let withExtra = ProjectPackage(
                graph: PackageGraph(project: saved.graph.project, revisions: saved.graph.revisions,
                                    episodes: saved.graph.episodes, canonRevisionIDs: saved.graph.canonRevisionIDs,
                                    assets: saved.graph.assets + [extra]),
                media: media, episodes: saved.episodes, canon: saved.canon)
            let next = try appendingRevision(to: withExtra)
            var writes = 0
            #expect(throws: CancellationError.self) {
                try ProjectPackageIO.save(next, to: url, expecting: saved.graph.project.saveToken,
                                          onAssetWrite: { _ in
                                              writes += 1
                                              throw CancellationError()
                                          })
            }
            #expect(writes == 1)
            #expect(try Data(contentsOf: manifest) == oldManifest)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [url.lastPathComponent])
            let reopened = try ProjectPackageIO.read(from: url)
            #expect(reopened.graph.project == saved.graph.project)
            #expect(reopened.media == saved.media)
        }
    }

    @Test(.serialized, .timeLimit(.minutes(1)), arguments: [false, true])
    func killedWriterLeavesPreviousPackageReadableAndCanBeRetried(midWrite: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let url = directory.appending(path: "Photo.camstudio")
        let original = try saveAndReopen(packageWithPhoto(), to: url)

        try await #require(processExitsWith: .signal(SIGKILL)) { [url = url as URL, midWrite = midWrite as Bool] in
            let snapshot = try ProjectPackageIO.read(from: url)
            var next = try appendingRevision(to: snapshot)
            if midWrite {
                let newMedia = [440.0, 880.0].map { fixtureToneWAV(frequency: $0, frames: 4_800) }
                let newAssets = newMedia.map { bytes in
                    Asset(digest: Asset.sha256(of: bytes), kind: .music, format: .wav,
                          provenance: .init(origin: .userImport, source: "Fixture", rights: "Original"), exportUse: .cleared)
                }
                var media = next.media
                for (asset, bytes) in zip(newAssets, newMedia) { media[asset.digest] = bytes }
                let graph = next.graph
                next = ProjectPackage(graph: .init(project: graph.project, revisions: graph.revisions,
                                                   episodes: graph.episodes, canonRevisionIDs: graph.canonRevisionIDs,
                                                   assets: graph.assets + newAssets),
                                      media: media, episodes: next.episodes, canon: next.canon)
                try ProjectPackageIO.save(next, to: url, expecting: snapshot.graph.project.saveToken,
                                          onAssetWrite: { _ in try killWriterProcess() })
            } else {
                try ProjectPackageIO.save(next, to: url, expecting: snapshot.graph.project.saveToken,
                                          beforePublish: { try killWriterProcess() })
            }
        }

        // SIGKILL skips defer. The staged package is not the live path and recovery never promotes it.
        let siblings = try manager.contentsOfDirectory(atPath: directory.path)
        let stage = try #require(siblings.first { $0.hasPrefix(".camstudio-") && $0.hasSuffix(".tmp") })
        #expect(siblings.count == 2)
        let stagedURL = directory.appending(path: stage)
        let staged = try ProjectPackageIO.manifestCoordinated(at: stagedURL)
        #expect(staged.headRevisionID != original.graph.project.headRevisionID)
        if midWrite {
            #expect(throws: ProjectPackageIO.Issue.invalidLayout) { try ProjectPackageIO.read(from: stagedURL) }
        } else {
            #expect(try ProjectPackageIO.read(from: stagedURL).media == original.media)
        }
        try expectReopened(original, at: url)

        let replacement = try saveAndReopen(appendingRevision(to: original), to: url,
                                            expecting: original.graph.project.saveToken)
        #expect(replacement.graph.project.headRevisionID != staged.headRevisionID)
    }

    @Test func nativeWriterChecksOriginalBeforeWritingToAnEmptyReplacementDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appending(path: "Original.camstudio")
        let replacement = root.appending(path: "Replacement.camstudio")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: false)
        let initial = try saveAndReopen(.empty(), to: original)
        let token = initial.graph.project.saveToken
        let progress = ProgressManager(totalCount: 2)
        let reader = StudioDocument.Reader()
        let previous = try await reader.read(from: original, progress: progress.subprogress(assigningCount: 1))
        let snapshot = StudioDocument.Snapshot(package: try appendingRevision(to: initial), publicationToken: UUID(),
                                               openedToken: token, documentURL: original)
        try await StudioDocument.Writer().write(snapshot: snapshot, to: replacement, previous: previous,
                                                progress: progress.subprogress(assigningCount: 1))
        try expectReopened(snapshot.package.selecting(head: snapshot.package.graph.project.headRevisionID,
                                                      token: snapshot.publicationToken), at: replacement)
        try expectReopened(initial, at: original)
    }

    enum NativeHandoffCase: String, CaseIterable {
        case paired, duplicate, preexistingPair, expiredWitness, thirdLink, wrongInode, symlink, extraLeaf, stale, rewrittenHistory
    }

    @Test(arguments: NativeHandoffCase.allCases)
    func nativeWriterChecksPopulatedAppKitReplacement(_ mode: NativeHandoffCase) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let original = root.appending(path: "Original.camstudio")
        let replacement: URL
        if mode == .duplicate {
            let directory = root.appending(path: "TemporaryItems", directoryHint: .isDirectory)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            replacement = directory.appending(path: "Unsaved AppKit Document.camstudio")
        } else {
            replacement = root.appending(path: "Original.camstudio.sb-01234567-Fixture")
        }
        let initial = try saveAndReopen(packageWithPhoto(), to: original)
        let presenter = NativeSaveHandoff(url: original)
        let reacquire = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
        func beginCoordination() {
            presenter.relinquishPresentedItem(toWriter: { release in reacquire.withLock { $0 = release } })
        }
        if mode != .preexistingPair { beginCoordination() }
        let initialTicket = presenter.ticket()
        if mode == .expiredWitness { reacquire.withLock { $0 }?() }
        defer { reacquire.withLock { $0 }?() }
        try fm.copyItem(at: original, to: replacement)
        let members = try #require(fm.enumerator(atPath: original.path)?.allObjects as? [String])
        for path in members {
            let source = original.appending(path: path)
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let mirror = replacement.appending(path: path)
            if mode == .wrongInode, path == "manifest.json" { continue }
            try fm.removeItem(at: mirror)
            if mode == .symlink, path == "manifest.json" {
                try fm.createSymbolicLink(at: mirror, withDestinationURL: source)
            } else {
                try fm.linkItem(at: source, to: mirror)
            }
        }
        if mode == .thirdLink {
            try fm.linkItem(at: original.appending(path: "manifest.json"), to: root.appending(path: "third"))
        } else if mode == .extraLeaf {
            try Data().write(to: replacement.appending(path: "unexpected"))
        }
        if mode == .preexistingPair { beginCoordination() }
        let progress = ProgressManager(totalCount: 1)
        let token = mode == .stale ? UUID() : initial.graph.project.saveToken
        let next: ProjectPackage
        if mode == .rewrittenHistory {
            let graph = initial.graph
            let root = Revision(id: graph.project.headRevisionID, parentID: nil,
                                snapshot: .init(episodes: [], canonRevisionID: graph.canonRevisionIDs[0], assetDigests: []))
            next = ProjectPackage(graph: .init(project: graph.project, revisions: [root], episodes: [],
                                               canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets),
                                  media: initial.media, canon: initial.canon)
            try next.validate()
        } else {
            next = try appendingRevision(to: initial)
        }
        let ticket = mode == .preexistingPair ? presenter.ticket() : initialTicket
        let snapshot = StudioDocument.Snapshot(package: next, publicationToken: UUID(), openedToken: token,
                                               documentURL: original, nativeHandoff: ticket)
        if mode == .paired || mode == .duplicate {
            #expect(throws: ProjectPackageIO.Issue.unsafeFile) { try ProjectPackageIO.read(from: original) }
            try await StudioDocument.Writer().write(snapshot: snapshot, to: replacement, previous: nil,
                                                    progress: progress.subprogress(assigningCount: 1))
            try expectReopened(next.selecting(head: next.graph.project.headRevisionID, token: snapshot.publicationToken),
                               at: replacement)
            try expectReopened(initial, at: original)
            #expect(ticket?.claim() == nil)
        } else {
            let live = original.appending(path: "manifest.json")
            let staged = replacement.appending(path: "manifest.json")
            let liveBytes = try Data(contentsOf: live)
            let stagedBytes = try Data(contentsOf: staged)
            await #expect(throws: ProjectPackageIO.Issue.self) {
                try await StudioDocument.Writer().write(snapshot: snapshot, to: replacement, previous: nil,
                                                        progress: progress.subprogress(assigningCount: 1))
            }
            #expect(try Data(contentsOf: live) == liveBytes)
            #expect(try Data(contentsOf: staged) == stagedBytes)
        }
    }

    @MainActor @Test func undoAndRedoRegisterNativeChangesWithoutDeletingHistory() async throws {
        let document = StudioDocument()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let root = document.package.graph.project.headRevisionID
        let candidate = try appendingRevision(to: document.package)
        undo.beginUndoGrouping()
        try document.accept(candidate, undoManager: undo)
        undo.endUndoGrouping()
        #expect(undo.canUndo)
        undo.undo()
        let undone = try await document.snapshot(contentType: CamStudioApp.projectType)
        #expect(undone.package.graph.project.headRevisionID == root)
        #expect(undone.package.graph.revisions == candidate.graph.revisions)
        #expect(undo.canRedo)
        undo.redo()
        let redone = try await document.snapshot(contentType: CamStudioApp.projectType)
        #expect(redone.package.graph.project.headRevisionID == candidate.graph.project.headRevisionID)
        #expect(redone.package.graph.project.saveToken != undone.package.graph.project.saveToken)
    }
}

private func inode(at path: String) throws -> ino_t {
    var info = stat()
    try #require(lstat(path, &info) == 0)
    return info.st_ino
}

private func inode(of fd: Int32) throws -> ino_t {
    var info = stat()
    try #require(fstat(fd, &info) == 0)
    return info.st_ino
}

private func killWriterProcess() throws -> Never {
    // A self-signal can be pending after kill returns; never let the save resume or the child return success.
    if kill(getpid(), SIGKILL) == 0 { _ = pause() }
    throw CancellationError()
}

private func packageWithPhoto() throws -> ProjectPackage {
    let bytes = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jOVsAAAAASUVORK5CYII="))
    let empty = ProjectPackage.empty()
    let asset = Asset(digest: Asset.sha256(of: bytes), kind: .photo, format: .png,
                      provenance: .init(origin: .userImport, source: "Fixture", rights: "Original"), exportUse: .cleared)
    let revision = Revision(id: empty.graph.project.headRevisionID, parentID: nil,
                            snapshot: .init(episodes: [], canonRevisionID: empty.graph.canonRevisionIDs[0],
                                            assetDigests: [asset.digest]))
    return ProjectPackage(graph: .init(project: empty.graph.project, revisions: [revision], episodes: [],
                                       canonRevisionIDs: empty.graph.canonRevisionIDs, assets: [asset]),
                          media: [asset.digest: bytes], canon: empty.canon)
}

@discardableResult
private func saveAndReopen(_ package: ProjectPackage, to url: URL, expecting token: UUID? = nil) throws -> ProjectPackage {
    let saved = try ProjectPackageIO.save(package, to: url, expecting: token)
    try expectReopened(saved, at: url)
    return saved
}

private func expectReopened(_ saved: ProjectPackage, at url: URL) throws {
    let reopened = try ProjectPackageIO.read(from: url)
    #expect(reopened.graph.project == saved.graph.project)
    #expect(reopened.graph.assets == saved.graph.assets)
    #expect(reopened.graph.revisions.sorted { $0.id < $1.id } == saved.graph.revisions.sorted { $0.id < $1.id })
    #expect(reopened.canon.sorted { $0.id < $1.id } == saved.canon.sorted { $0.id < $1.id })
    #expect(reopened.episodes == saved.episodes)
    #expect(reopened.media == saved.media)
}

func withPackageDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: url) }
    return try body(url)
}

func appendingRevision(to package: ProjectPackage) throws -> ProjectPackage {
    let graph = package.graph
    let parent = try #require(graph.revisions.first { $0.id == graph.project.headRevisionID })
    let revision = Revision(id: UUID(), parentID: parent.id, snapshot: parent.snapshot)
    return ProjectPackage(graph: PackageGraph(
        project: Project(id: graph.project.id, headRevisionID: revision.id, episodeIDs: graph.project.episodeIDs),
        revisions: graph.revisions + [revision], episodes: graph.episodes,
        canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets
    ), media: package.media, episodes: package.episodes, canon: package.canon)
}
