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
        let package = try exportFixturePackage()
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
        let exporter = ReviewExportController()
        let task = try #require(exporter.export(in: document, workspace: workspace, to: exportRoot))
        await task.value
        guard case .finished(let folder, let movie, let captions, let frames) = exporter.exportStatus else {
            return #expect(Bool(false), "expected finished export, got \(exporter.exportStatus)")
        }
        #expect(frames == Episode.frameCount)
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

    @Test(.disabled("T017: ShotVisual.Template.scene and scene shot validation are not implemented yet"))
    func scenePackageRoundTripsOfflineAfterMove() {
        Issue.record("Enable when T017 adds scene shots: save a scene package, move the folder, reopen offline and compare records and media bytes.")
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
