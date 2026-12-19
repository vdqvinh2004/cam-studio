import Foundation
import StudioCLI
import StudioCore
import StudioProject
import Testing
import os

/// Minimal two-episode saved package written with the shared layout; synthetic data only.
private struct ContextFixture {
    let package: ProjectPackage
    let firstID = UUID(), secondID = UUID()
    let firstShotID = UUID(), secondShotID = UUID()
    let firstLineID = UUID(), secondLineID = UUID()
    let firstFactID = UUID(), secondFactID = UUID()

    init() {
        func approved(_ value: CanonValue, id: UUID) -> CanonFact {
            .init(id: id, version: 1, status: .approved, value: value, source: "Hidden synthetic canon source")
        }
        let firstText = LocalizedText(en: "First episode claim", vi: "Thông tin tập một")
        let secondText = LocalizedText(en: "Second episode claim", vi: "Thông tin tập hai")
        let firstCanon = CanonRevision(id: UUID(), facts: [
            approved(.productClaim(key: "episode-one", text: firstText), id: firstFactID),
        ])
        let secondCanon = CanonRevision(id: UUID(), facts: [
            approved(.productClaim(key: "episode-two", text: secondText), id: secondFactID),
        ])
        let card = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let first = Episode(id: firstID,
                            brief: .init(text: "Hidden first brief", productName: "First Product"),
                            canonRevisionID: firstCanon.id, shots: [
                                .init(id: firstShotID, range: .init(start: 0, end: 300), visual: card),
                                .init(id: UUID(), range: .init(start: 300, end: 600), visual: card),
                                .init(id: UUID(), range: .init(start: 600, end: 900), visual: card),
                            ], editions: [
                                .init(language: .en, script: [.init(id: firstLineID, text: firstText.en, factID: firstFactID)]),
                                .init(language: .vi, script: [.init(id: firstLineID, text: firstText.vi, factID: firstFactID)]),
                            ])
        let second = Episode(id: secondID,
                             brief: .init(text: "Hidden second brief", productName: "Second Product"),
                             canonRevisionID: secondCanon.id, shots: [
                                 .init(id: secondShotID, range: .init(start: 0, end: 300), visual: card),
                                 .init(id: UUID(), range: .init(start: 300, end: 600), visual: card),
                                 .init(id: UUID(), range: .init(start: 600, end: 900), visual: card),
                             ], editions: [
                                 .init(language: .vi, script: [.init(id: secondLineID, text: secondText.vi, factID: secondFactID)]),
                                 .init(language: .en, script: [.init(id: secondLineID, text: secondText.en, factID: secondFactID)]),
                             ])
        let root = Revision(id: UUID(), parentID: nil, snapshot: .init(episodes: [], canonRevisionID: firstCanon.id))
        let old = first.record(revisionID: UUID())
        let latest = second.record(revisionID: UUID())
        let addedFirst = Revision(id: old.reference.revisionID, parentID: root.id,
                                  snapshot: .init(episodes: [old.reference], canonRevisionID: firstCanon.id,
                                                  assetDigests: old.assetDigests))
        let head = Revision(id: latest.reference.revisionID, parentID: addedFirst.id,
                            snapshot: .init(episodes: [old.reference, latest.reference], canonRevisionID: secondCanon.id,
                                            assetDigests: (old.assetDigests + latest.assetDigests).sorted()))
        let graph = PackageGraph(project: Project(id: UUID(), headRevisionID: head.id, episodeIDs: [firstID, secondID]),
                                 revisions: [root, addedFirst, head], episodes: [old, latest],
                                 canonRevisionIDs: [firstCanon.id, secondCanon.id], assets: [])
        package = ProjectPackage(graph: graph, media: [:], episodes: [old.reference: first, latest.reference: second],
                                 canon: [firstCanon, secondCanon])
    }

    func withSavedPackage(_ test: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appending(path: "ContextCommand-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Fixture.camstudio", directoryHint: .isDirectory)
        let encoder = JSONEncoder()
        func putData(_ data: Data, at path: String) throws {
            let target = url.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
        }
        func put<T: Encodable>(_ value: T, at path: String) throws {
            try putData(try encoder.encode(value), at: path)
        }
        try put(package.graph.project, at: "manifest.json")
        try put(package.graph.assets, at: "assets/manifest.json")
        for revision in package.graph.revisions {
            try put(revision, at: ProjectPackageReader.revisionPath(revision.id))
        }
        for canon in package.canon {
            try put(canon, at: ProjectPackageReader.canonPath(canon.id))
        }
        for (reference, episode) in package.episodes {
            try putData(try episode.encodePackageJSON(using: encoder, maxBytes: ProjectPackageReader.jsonLimit),
                        at: ProjectPackageReader.episodePath(reference))
        }
        try test(url)
    }
}

private final class DirtyContextPresenter: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let draft: URL
    private let saved: URL
    private let count = OSAllocatedUnfairLock(initialState: 0)

    init(package: URL, saved: URL, draft: URL) {
        presentedItemURL = package
        self.saved = saved
        self.draft = draft
    }

    var saveRequests: Int { count.withLock { $0 } }

    func savePresentedItemChanges(completionHandler: @escaping @Sendable (Error?) -> Void) {
        count.withLock { $0 += 1 }
        do {
            let bytes = try Data(contentsOf: draft)
            try bytes.write(to: saved, options: .atomic)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

private func contextFailureGolden(_ code: String, _ exit: Int) -> String {
    #"{"error":{"code":"\#(code)","exit":\#(exit),"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n"
}

private func runCLI(_ arguments: [String], currentDirectory: URL? = nil) throws -> (status: Int32, stdout: Data, stderr: String) {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let binary = [".build/debug/StudioCLI", ".build/arm64-apple-macosx/debug/StudioCLI"]
        .map { root.appending(path: $0) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    let executable = try #require(binary)
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    if let currentDirectory { process.currentDirectoryURL = currentDirectory }
    let stdout = Pipe(), stderr = Pipe()
    process.standardOutput = stdout
    process.standardError = stderr
    try process.run()
    let out = stdout.fileHandleForReading.readDataToEndOfFile()
    let err = stderr.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    #expect(process.terminationReason == .exit)
    return (process.terminationStatus, out, String(decoding: err, as: UTF8.self))
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func canonicalJSON(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}

@Suite struct ContextCommandTests {
    @Test func contextDoesNotRequestSaveOfDirtyPresenter() throws {
        let fixture = ContextFixture()
        try fixture.withSavedPackage { url in
            let episode = ProjectPackageReader.episodePath(fixture.package.graph.episodes[1].reference)
            let saved = url.appending(path: episode)
            let original = try Data(contentsOf: saved)
            let draft = url.deletingLastPathComponent().appending(path: "Draft.json")
            let draftText = String(decoding: original, as: UTF8.self)
                .replacingOccurrences(of: "Second Product", with: "Unsaved Product")
            try Data(draftText.utf8).write(to: draft)
            let presenter = DirtyContextPresenter(package: url, saved: saved, draft: draft)
            NSFileCoordinator.addFilePresenter(presenter)
            defer { NSFileCoordinator.removeFilePresenter(presenter) }

            let envelope = ContextCommand.context([url.path])
            let wire = try #require(try jsonObject(envelope.encoded())["result"] as? [String: Any])
            #expect(wire["productName"] as? String == "Second Product")
            let target = try #require(wire["target"] as? [String: Any])
            #expect(target["saveToken"] as? String == fixture.package.graph.project.saveToken.uuidString)
            #expect(presenter.saveRequests == 0)
            #expect(try Data(contentsOf: saved) == original)
        }
    }

    @Test func schemaSubprocessMatchesSharedSchemaAndOptionalSpec() throws {
        let plain = try runCLI(["--json", "scene", "schema"])
        #expect(plain.status == 0)
        #expect(plain.stderr.isEmpty)
        let plainEnvelope = try jsonObject(plain.stdout)
        #expect(plainEnvelope["schema"] as? String == "camstudio.v1")
        #expect(plainEnvelope["ok"] as? Bool == true)
        #expect(plainEnvelope["error"] == nil)
        let plainResult = try #require(plainEnvelope["result"] as? [String: Any])
        #expect(Set(plainResult.keys) == ["sceneSchema"])
        let plainSchema = try #require(plainResult["sceneSchema"] as? [String: Any])
        #expect(try canonicalJSON(plainSchema) == canonicalJSON(SceneSchema.jsonSchema))

        let full = try runCLI(["--json", "scene", "schema", "--spec"])
        #expect(full.status == 0)
        #expect(full.stderr.isEmpty)
        let fullEnvelope = try jsonObject(full.stdout)
        let fullResult = try #require(fullEnvelope["result"] as? [String: Any])
        #expect(Set(fullResult.keys) == ["sceneSchema", "specText"])
        let fullSchema = try #require(fullResult["sceneSchema"] as? [String: Any])
        #expect(try canonicalJSON(fullSchema) == canonicalJSON(SceneSchema.jsonSchema))
        #expect(fullResult["specText"] as? String == SceneSchema.specText)

        let unknown = try runCLI(["--json", "scene", "schema", "--strict"])
        #expect(unknown.status == 2)
        #expect(String(decoding: unknown.stdout, as: UTF8.self) == contextFailureGolden("usage", 2))
        #expect(unknown.stderr == "camstudio: usage\n")
    }

    @Test func omittedEpisodeSubprocessSelectsLastSavedEpisode() throws {
        let fixture = ContextFixture()
        try fixture.withSavedPackage { url in
            let before = try Data(contentsOf: url.appending(path: "manifest.json"))
            let expected = try SceneProjectContext.read(from: url)
            #expect(expected.context.target.episodeID == fixture.secondID)

            let result = try runCLI(["--json", "context", url.path])
            #expect(result.status == 0)
            #expect(result.stderr.isEmpty)
            let envelope = try jsonObject(result.stdout)
            #expect(envelope["schema"] as? String == "camstudio.v1")
            #expect(envelope["ok"] as? Bool == true)
            let wire = try #require(envelope["result"] as? [String: Any])
            let target = try #require(wire["target"] as? [String: Any])
            #expect(target["projectID"] as? String == fixture.package.graph.project.id.uuidString)
            #expect(target["episodeID"] as? String == fixture.secondID.uuidString)
            #expect(target["baseRevisionID"] as? String == expected.context.target.baseRevisionID.uuidString)
            #expect(target["saveToken"] as? String == fixture.package.graph.project.saveToken.uuidString)
            #expect(target["shotID"] == nil)
            #expect(wire["productName"] as? String == "Second Product")
            #expect(wire["languages"] as? [String] == ["en", "vi"])
            let lines = try #require(wire["lines"] as? [String: [String: String]])
            #expect(Set(lines.keys) == [fixture.secondLineID.uuidString])
            #expect(lines[fixture.secondLineID.uuidString]?["en"] == "Second episode claim")
            #expect(lines[fixture.secondLineID.uuidString]?["vi"] == "Thông tin tập hai")
            let shots = try #require(wire["shots"] as? [[String: Any]])
            #expect(shots.count == 3)
            #expect(shots.first?["shotID"] as? String == fixture.secondShotID.uuidString)
            #expect(wire["releasedStyles"] as? [String] == [])

            let expectedData = try JSONEncoder().encode(expected.context)
            let expectedWire = try #require(JSONSerialization.jsonObject(with: expectedData) as? [String: Any])
            #expect(try canonicalJSON(wire) == canonicalJSON(expectedWire))
            #expect(!String(decoding: result.stdout, as: UTF8.self).contains("First Product"))
            #expect(!String(decoding: result.stdout, as: UTF8.self).contains(fixture.firstID.uuidString))
            #expect(try Data(contentsOf: url.appending(path: "manifest.json")) == before)
        }
    }

    @Test func explicitEpisodeSubprocessSelectsOnlyThatEpisodeAndRefusesMissing() throws {
        let fixture = ContextFixture()
        try fixture.withSavedPackage { url in
            let other = fixture.firstID.uuidString
            let selected = try runCLI(["--json", "context", url.path, "--episode", fixture.firstID.uuidString])
            #expect(selected.status == 0)
            #expect(selected.stderr.isEmpty)
            let wire = try #require(try jsonObject(selected.stdout)["result"] as? [String: Any])
            let target = try #require(wire["target"] as? [String: Any])
            #expect(target["episodeID"] as? String == fixture.firstID.uuidString)
            #expect(wire["productName"] as? String == "First Product")
            #expect(Set((wire["lines"] as? [String: Any])?.keys.map { $0 } ?? []) == [fixture.firstLineID.uuidString])
            let text = String(decoding: selected.stdout, as: UTF8.self)
            #expect(!text.contains("Second Product"))
            #expect(!text.contains(fixture.secondID.uuidString))

            let missing = try runCLI(["--json", "context", url.path, "--episode", UUID().uuidString])
            #expect(missing.status == 5)
            #expect(String(decoding: missing.stdout, as: UTF8.self) == contextFailureGolden("missingEpisode", 5))
            #expect(missing.stderr == "camstudio: missingEpisode\n")
            #expect(!String(decoding: missing.stdout, as: UTF8.self).contains(other))

            let malformed = try runCLI(["--json", "context", url.path, "--episode", "not-a-uuid"])
            #expect(malformed.status == 2)
            #expect(String(decoding: malformed.stdout, as: UTF8.self) == contextFailureGolden("invalidInput", 2))
            #expect(malformed.stderr == "camstudio: invalidInput\n")
        }
    }

    @Test func contextRejectsUnsafePackagePathAndSupportsInjectedReleaseEvidence() throws {
        let fixture = ContextFixture()
        try fixture.withSavedPackage { url in
            let link = url.deletingLastPathComponent().appending(path: "Link.camstudio")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            let linked = try runCLI(["--json", "context", link.path])
            #expect(linked.status == 2)
            #expect(String(decoding: linked.stdout, as: UTF8.self) == contextFailureGolden("unsafePath", 2))
            #expect(linked.stderr == "camstudio: unsafePath\n")

            let direct = ContextCommand.context([url.path], releasedStyles: [.review, .flat])
            #expect(direct.exit == 0)
            let data = direct.encoded()
            let wire = try #require(try jsonObject(data)["result"] as? [String: Any])
            #expect(wire["releasedStyles"] as? [String] == ["flat", "review"])
        }
    }
}
