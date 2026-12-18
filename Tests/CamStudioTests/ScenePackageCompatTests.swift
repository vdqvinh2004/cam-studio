import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite @MainActor struct ScenePackageCompatTests {
    /// A package written before 002 uses format 1 and the existing shot templates. It must open and export
    /// unchanged, and reading/exporting must not write to the package.
    @Test func pre002PackageOpensAndExportsUnchanged() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneCompat-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Pre002.camstudio")
        let package = try exportFixturePackage(separateEditionLineIDs: true)
        let saved = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let before = try packageFiles(at: url)

        let reopened = try ProjectPackageIO.read(from: url)
        #expect(reopened.graph.project == saved.graph.project)
        #expect(reopened.graph.revisions.sorted { $0.id < $1.id } == saved.graph.revisions.sorted { $0.id < $1.id })
        #expect(reopened.graph.episodes.sorted { $0.reference.episodeID.uuidString < $1.reference.episodeID.uuidString }
                == saved.graph.episodes.sorted { $0.reference.episodeID.uuidString < $1.reference.episodeID.uuidString })
        #expect(reopened.graph.canonRevisionIDs == saved.graph.canonRevisionIDs)
        #expect(reopened.graph.assets == saved.graph.assets)
        #expect(reopened.episodes == package.episodes)
        #expect(reopened.canon.sorted { $0.id < $1.id } == package.canon.sorted { $0.id < $1.id })
        #expect(reopened.media == package.media)
        #expect(reopened.graph.project.formatVersion == 1)
        #expect(try packageFiles(at: url) == before)

        let document = StudioDocument(package: reopened)
        let workspace = ReviewWorkspace()
        workspace.language = .en
        let exportRoot = root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportRoot, withIntermediateDirectories: false)
        let shared = try await ExportFixtureSupport.sharedShortRenderedExport(key: "standard", package: package, language: .en)
        let exporter = ReviewExportController(exportOperation: ExportFixtureSupport.operationCopying(shared))
        let task = try #require(exporter.export(in: document, workspace: workspace, to: exportRoot))
        await task.value
        guard case .finished(let folder, let movie, let captions, let frames) = exporter.exportStatus else {
            return #expect(Bool(false), "expected finished export, got \(exporter.exportStatus)")
        }
        #expect(frames == ExportFixtureSupport.shortFrameCount)
        #expect(FileManager.default.fileExists(atPath: movie.path))
        #expect(folder.lastPathComponent == "Review-en")
        #expect(try String(contentsOf: captions, encoding: .utf8).contains("Đèn Mini"))
        #expect(try packageFiles(at: url) == before)
    }

    /// R-08 outcome: the pre-002 Template enum has no `scene` case, so the pre-002 reader refuses a package
    /// whose shot template was hand-edited to `scene` and leaves every package byte unchanged.
    @Test(.enabled(if: ShotVisual.Template(rawValue: "scene") == nil,
                   "T017 adds ShotVisual.Template.scene; this fixture covers the pre-002 reader only"))
    func pre002ReaderRefusesSceneTemplateFixtureWithoutWriting() throws {
        try withPackageDirectory { directory in
            let url = directory.appending(path: "Pre002Scene.camstudio")
            _ = try ProjectPackageIO.save(try exportFixturePackage(), to: url, expecting: nil)
            let episodes = url.appending(path: "episodes", directoryHint: .isDirectory)
            let enumerator = try #require(FileManager.default.enumerator(at: episodes, includingPropertiesForKeys: nil))
            var edited = 0
            for case let file as URL in enumerator where file.pathExtension == "json" {
                let text = try String(contentsOf: file, encoding: .utf8)
                let count = text.components(separatedBy: "\"template\":\"productCard\"").count - 1
                #expect(count > 0)
                edited += count
                try Data(text.replacingOccurrences(of: "\"template\":\"productCard\"",
                                                   with: "\"template\":\"scene\"").utf8)
                    .write(to: file, options: .atomic)
            }
            #expect(edited == 3)
            let editedBytes = try packageFiles(at: url)
            do {
                _ = try ProjectPackageIO.read(from: url)
                Issue.record("pre-002 reader accepted a scene shot template")
            } catch let error as DecodingError {
                guard case .dataCorrupted(let context) = error else {
                    Issue.record("unexpected DecodingError: \(error)")
                    return
                }
                #expect(context.codingPath.map(\.stringValue).contains("template"))
                #expect(context.debugDescription.contains("scene"))
            }
            #expect(try packageFiles(at: url) == editedBytes)
        }
    }

    @Test func scenePackageRoundTripsOfflineAfterMove() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneCompat-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = try exportFixturePackage()
        let reference = try #require(base.episodes.keys.first)
        let episode = try #require(base.episodes[reference])
        let fact = try #require(episode.brief.facts.first)
        let scene = try SceneV1.decode(try sceneData(factID: fact.id))
        var shots = episode.shots
        let first = shots[0]
        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                keyframes: scene.cameraKeyframes(frameCount: first.range.end - first.range.start))
        shots[0] = Shot(id: first.id, range: first.range, visual: visual, renderAssetDigest: first.renderAssetDigest,
                        sceneValidation: .init())
        let updated = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                              shots: shots, editions: episode.editions)
        var episodes = base.episodes
        episodes[reference] = updated
        let scenePackage = ProjectPackage(graph: base.graph, media: base.media, episodes: episodes, canon: base.canon)

        let originalURL = root.appending(path: "Scene.camstudio", directoryHint: .isDirectory)
        let saved = try ProjectPackageIO.save(scenePackage, to: originalURL, expecting: nil)
        let before = try packageFiles(at: originalURL)
        let movedURL = root.appending(path: "Moved.camstudio", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: originalURL, to: movedURL)
        let reopened = try ProjectPackageIO.read(from: movedURL)

        #expect(reopened.graph.project == saved.graph.project)
        #expect(reopened.graph.revisions.sorted { $0.id < $1.id } == saved.graph.revisions.sorted { $0.id < $1.id })
        #expect(reopened.graph.episodes.sorted { $0.reference.episodeID.uuidString < $1.reference.episodeID.uuidString }
                == saved.graph.episodes.sorted { $0.reference.episodeID.uuidString < $1.reference.episodeID.uuidString })
        #expect(reopened.graph.canonRevisionIDs == saved.graph.canonRevisionIDs)
        #expect(reopened.graph.assets == saved.graph.assets)
        #expect(reopened.canon.sorted { $0.id < $1.id } == saved.canon.sorted { $0.id < $1.id })
        #expect(reopened.media == saved.media)
        #expect(reopened.episodes == episodes)
        let reopenedShot = try #require(reopened.episodes[reference]?.shots.first)
        #expect(reopenedShot.visual == visual)
        #expect(reopenedShot.visual.layers == [.scene(scene)])
        #expect(try packageFiles(at: movedURL) == before)

        let path = try #require(before.keys.first { $0.hasPrefix("episodes/") })
        let original = String(decoding: try #require(before[path]), as: UTF8.self)
        #expect(original.contains(#""scene":{"_0":{"#))
        for (mutation, reason) in [(#""version":1,"\u0076ersion":1"#, SceneRefusalReason.unknownKey),
                                   (#""version":01"#, .badNumber)] {
            let changed = original.replacingOccurrences(of: #""version":1"#, with: mutation)
            #expect(changed != original)
            let file = movedURL.appending(path: path)
            try Data(changed.utf8).write(to: file)
            let failure = #expect(throws: SceneDecodeError.self) { try ProjectPackageIO.read(from: movedURL) }
            #expect(failure?.reason == reason && failure?.path.hasSuffix(".scene._0.version") == true)
            #expect(try Data(contentsOf: file) == Data(changed.utf8))
        }
        let future = original.replacingOccurrences(of: #""version":1"#, with: #""version":2"#)
        try #require(future != original)
        let file = movedURL.appending(path: path)
        try Data(future.utf8).write(to: file)
        #expect(throws: ProjectPackageIO.Issue.unsupportedVersion) { try ProjectPackageIO.read(from: movedURL) }
        #expect(try Data(contentsOf: file) == Data(future.utf8))
    }

    /// Finding 1: a real format-1 scene package saved before 4dbf6e0 can have a scene shot and
    /// different claim line UUIDs per edition with no stored sceneValidation. It opens, restores
    /// the passing report for the fact scene without rewriting history, and re-saves.
    @Test func prePairingScenePackageWithFactSlotOpensAndResaves() throws {
        let fixture = try prePairingSceneFixture { fact, _ in
            [try SceneV1.decode(try sceneData(factID: fact.id))]
        }
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let before = try packageFiles(at: fixture.url)

        let reopened = try ProjectPackageIO.read(from: fixture.url)
        #expect(try packageFiles(at: fixture.url) == before)
        let episode = try #require(reopened.episodes[fixture.reference])
        let enClaimID = try #require(episode.edition(.en)?.script.last?.id)
        let viClaimID = try #require(episode.edition(.vi)?.script.last?.id)
        #expect(enClaimID != viClaimID)
        #expect(episode.shots[0].sceneValidation == ValidationReport())
        let document = StudioDocument(package: reopened)
        #expect(document.sceneShotIssues.isEmpty)
        let workspace = ReviewWorkspace()
        workspace.language = .en
        if case .ready = ReviewExportController().readiness(in: document, workspace: workspace) {
            // Legacy scene that does not address line slots remains exportable.
        } else {
            Issue.record("legacy fact scene should be ready")
        }

        _ = try ProjectPackageIO.save(reopened, to: fixture.url, expecting: reopened.graph.project.saveToken)
        let saved = try ProjectPackageIO.read(from: fixture.url)
        let savedEpisode = try #require(saved.episodes[fixture.reference])
        #expect(savedEpisode.edition(.en)?.script.last?.id == enClaimID)
        #expect(savedEpisode.edition(.vi)?.script.last?.id == viClaimID)
        #expect(savedEpisode.shots[0].sceneValidation == ValidationReport())
    }

    /// Finding 1: on a legacy package, an unresolved `.line` slot fails only its own shot; scripts
    /// validate individually and no aliases are invented for the remaining scene.
    @Test func prePairingUnresolvedLineSlotFailsOnlyItsShot() throws {
        let fixture = try prePairingSceneFixture { fact, lineID in
            [
                try SceneV1.decode(try sceneData(slot: ["slot": "line", "id": lineID.uuidString])),
                try SceneV1.decode(try sceneData(factID: fact.id)),
            ]
        }
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let reopened = try ProjectPackageIO.read(from: fixture.url)
        let episode = try #require(reopened.episodes[fixture.reference])
        let enClaimID = try #require(episode.edition(.en)?.script.last?.id)
        let viClaimID = try #require(episode.edition(.vi)?.script.last?.id)
        #expect(enClaimID != viClaimID)
        #expect(episode.sceneLineTexts[enClaimID.uuidString] == nil)
        #expect(episode.sceneLineTexts[viClaimID.uuidString] == nil)
        #expect(episode.sceneLineIDs(for: .en).contains(enClaimID.uuidString) == false)
        #expect(episode.sceneLineIDs(for: .vi).contains(viClaimID.uuidString) == false)
        #expect(episode.shots[0].sceneValidation == nil)
        #expect(episode.shots[1].sceneValidation == ValidationReport())

        let document = StudioDocument(package: reopened)
        let lineShot = episode.shots[0], factShot = episode.shots[1]
        let issue = try #require(document.sceneShotIssues[lineShot.id])
        guard case let .invalid(report) = issue else {
            return #expect(Bool(false), "expected invalid scene issue for the unresolved line shot")
        }
        #expect(report.issues.contains { $0.reason == .badReference })
        #expect(document.sceneShotIssues[factShot.id] == nil)
        #expect(Set(document.sceneShotIssues.keys) == [lineShot.id])

        _ = try ProjectPackageIO.save(reopened, to: fixture.url, expecting: reopened.graph.project.saveToken)
        let saved = try ProjectPackageIO.read(from: fixture.url)
        let savedEpisode = try #require(saved.episodes[fixture.reference])
        #expect(savedEpisode.shots[0].sceneValidation == nil)
        #expect(savedEpisode.shots[1].sceneValidation == ValidationReport())
        #expect(savedEpisode.edition(.en)?.script.last?.id == enClaimID)
        #expect(savedEpisode.edition(.vi)?.script.last?.id == viClaimID)
        #expect(Set(StudioDocument(package: saved).sceneShotIssues.keys) == [lineShot.id])
    }

    /// Saves a paired scene package, then writes the on-disk pre-pairing shape by giving the VI claim
    /// line its own UUID. The scene shots carry no stored validation when saved.
    private func prePairingSceneFixture(_ makeScenes: (ProductFact, UUID) throws -> [SceneV1])
        throws -> (root: URL, url: URL, reference: EpisodeReference) {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneCompat-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let base = try exportFixturePackage()
        let reference = try #require(base.episodes.keys.first)
        let episode = try #require(base.episodes[reference])
        let fact = try #require(episode.brief.facts.first)
        let claimLineID = try #require(episode.edition(.en)?.script.last?.id)
        var shots = episode.shots
        for (index, scene) in try makeScenes(fact, claimLineID).enumerated() {
            let original = shots[index]
            shots[index] = Shot(id: original.id, range: original.range,
                                visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                              keyframes: scene.cameraKeyframes(frameCount: original.range.end - original.range.start)),
                                renderAssetDigest: original.renderAssetDigest)
        }
        let updated = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                              shots: shots, editions: episode.editions)
        var episodes = base.episodes
        episodes[reference] = updated
        let package = ProjectPackage(graph: base.graph, media: base.media, episodes: episodes, canon: base.canon)
        let url = root.appending(path: "PrePairing.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(package, to: url, expecting: nil)

        let episodeURL = url.appending(path: "episodes/\(reference.episodeID.uuidString.lowercased())/\(reference.revisionID.uuidString.lowercased()).json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: episodeURL)) as? [String: Any])
        var editions = try #require(object["editions"] as? [[String: Any]])
        var viScript = try #require(editions[1]["script"] as? [[String: Any]])
        let oldClaimID = try #require(viScript[1]["id"] as? String)
        let newClaimID = UUID().uuidString
        viScript[1]["id"] = newClaimID
        editions[1]["script"] = viScript
        var viCaptions = try #require(editions[1]["captions"] as? [[String: Any]])
        for index in viCaptions.indices where viCaptions[index]["lineID"] as? String == oldClaimID {
            viCaptions[index]["lineID"] = newClaimID
        }
        editions[1]["captions"] = viCaptions
        object["editions"] = editions
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: episodeURL, options: .atomic)
        return (root, url, reference)
    }

    private func sceneData(factID: UUID) throws -> Data {
        try sceneData(slot: ["slot": "fact", "id": factID.uuidString])
    }

    private func sceneData(slot: [String: Any]) throws -> Data {
        let node: (String, [String: Any], Double) -> [String: Any] = { id, slot, y in
            ["id": id, "kind": "text", "slot": slot, "x": 0.5, "y": y, "size": 0.08,
             "color": "p1", "align": "center", "weight": "bold"]
        }
        let object: [String: Any] = [
            "version": 1,
            "style": "review",
            "palette": ["#0B0D14", "#F2F2F5"],
            "nodes": [
                node("product", ["slot": "productName"], 0.2),
                node("fact", slot, 0.4),
                node("price", ["slot": "label", "name": "price"], 0.6),
            ],
            "camera": [
                ["t": 0.0, "scale": 1.0, "x": 0.0, "y": 0.0, "ease": "linear"],
                ["t": 1.0, "scale": 1.05, "x": 0.0, "y": 0.0, "ease": "linear"],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func packageFiles(at root: URL) throws -> [String: Data] {
        let base = root.standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return [:]
        }
        var files: [String: Data] = [:]
        for case let file as URL in enumerator {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = String(file.standardizedFileURL.path.dropFirst(base.count + 1))
            files[path] = try Data(contentsOf: file)
        }
        return files
    }
}
