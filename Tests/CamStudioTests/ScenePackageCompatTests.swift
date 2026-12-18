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
    }

    private func sceneData(factID: UUID) throws -> Data {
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
                node("fact", ["slot": "fact", "id": factID.uuidString], 0.4),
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
