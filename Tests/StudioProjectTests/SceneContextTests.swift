import Foundation
import StudioCore
import StudioProject
import Testing

@Suite struct SceneContextTests {
    @Test func fixtureAdmitsPendingPhotoAndExercisesDraftRightsAndReferences() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let package = try ProjectPackageReader.read(from: url)
            #expect(package.graph.project.episodeIDs == [fixture.firstID, fixture.secondID])
            #expect(package.media[fixture.pendingPhoto.digest] == fixture.package.media[fixture.pendingPhoto.digest])
            let episode = try #require(package.episodes.values.first { $0.id == fixture.secondID })
            let context = episode.sceneValidationContext(assets: package.graph.assets, releasedStyles: [.flat])
            let candidate = fixture.candidate().canonicalBytes
            #expect(SceneValidator.validate(candidate, context: context).isPass)
            #expect(!SceneValidator.validate(candidate, context: context, mode: .export).isPass)
            #expect(SceneValidator.validate(fixture.candidate(style: .motion).canonicalBytes, context: context)
                .issues.map(\.reason) == [.styleNotReleased])
            let invalid = fixture.candidate(photoDigest: String(repeating: "0", count: 64), lineID: UUID()).canonicalBytes
            #expect(SceneValidator.validate(invalid, context: context).issues.map(\.reason) == [.badReference, .badReference])
        }
    }

    @Test func rejectsOutOfBoundsPackageBeforeDecoding() throws {
        try SceneFixtures().withSavedPackage { url in
            let manifest = url.appending(path: "manifest.json")
            let handle = try FileHandle(forWritingTo: manifest)
            try handle.truncate(atOffset: 4 * 1024 * 1024 + 1)
            try handle.close()
            #expect(throws: ProjectPackageReader.Issue.boundsExceeded) {
                try ProjectPackageReader.read(from: url)
            }
        }
    }

    @Test func refusesPackageWithMissingAdmittedMedia() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            try FileManager.default.removeItem(at: url.appending(path: fixture.pendingPhoto.relativePath()))
            #expect(throws: ProjectPackageReader.Issue.invalidLayout) {
                try ProjectPackageReader.read(from: url)
            }
        }
    }
}
