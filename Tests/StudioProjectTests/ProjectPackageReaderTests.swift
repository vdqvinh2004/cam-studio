import Foundation
import StudioProject
import Testing

@Suite struct ProjectPackageReaderTests {
    @Test func readsValidatedSnapshotWithoutChangingPackage() throws {
        try withSavedFixture { url, expected in
            let manifest = url.appending(path: "manifest.json")
            let before = try Data(contentsOf: manifest)
            let snapshot = try ProjectPackageReader.read(from: url)
            #expect(snapshot.graph.project == expected.graph.project)
            #expect(snapshot.graph.revisions == expected.graph.revisions)
            #expect(snapshot.canon == expected.canon)
            #expect(try Data(contentsOf: manifest) == before)
        }
    }

    @Test func refusesUnexpectedPackageEntry() throws {
        try withSavedFixture { url, _ in
            try Data().write(to: url.appending(path: "agent-log.txt"))
            #expect(throws: ProjectPackageReader.Issue.invalidLayout) {
                try ProjectPackageReader.read(from: url)
            }
        }
    }

    @Test func refusesDifferentCoordinatedPackageWithAnAdmittedDirectory() throws {
        try withSavedFixture { admitted, expected in
            try withSavedFixture { different, other in
                try ProjectPackageReader.withDirectory(path: admitted.path) { directory in
                    #expect(expected.graph.project.saveToken != other.graph.project.saveToken)
                    #expect(throws: SceneProjectContext.Issue.unsafePath) {
                        try SceneProjectContext.read(from: different, admittedDirectory: directory)
                    }
                    let snapshot = try ProjectPackageReader.read(from: admitted, admittedDirectory: directory)
                    #expect(snapshot.graph.project.saveToken == expected.graph.project.saveToken)
                }
            }
        }
    }

    private func withSavedFixture(_ test: (URL, ProjectPackage) throws -> Void) throws {
        let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory).appending(path: UUID().uuidString)
        let url = root.appending(path: "Saved.camstudio")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = ProjectPackage.empty()
        let encoder = JSONEncoder()
        func put<T: Encodable>(_ value: T, at path: String) throws {
            let target = url.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: target)
        }
        try put(fixture.graph.project, at: "manifest.json")
        try put(fixture.graph.assets, at: "assets/manifest.json")
        for revision in fixture.graph.revisions {
            try put(revision, at: "revisions/\(revision.id.uuidString.lowercased()).json")
        }
        for canon in fixture.canon {
            try put(canon, at: "canon/\(canon.id.uuidString.lowercased()).json")
        }
        try test(url, fixture)
    }
}
