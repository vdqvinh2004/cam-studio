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

    @Test func defaultContextDisclosesOnlyTheSelectedSavedEpisode() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let project = fixture.package.graph.project
            let saved = try SceneProjectContext.read(from: url, releasedStyles: [.review, .flat])
            let context = saved.context
            #expect(context.target.projectID == project.id)
            #expect(context.target.episodeID == fixture.secondID)
            #expect(context.target.shotID == nil)
            #expect(context.target.baseRevisionID == project.headRevisionID)
            #expect(context.target.saveToken == project.saveToken)
            #expect(context.productName == "Studio Sample")
            #expect(context.languages == [.en, .vi])
            #expect(context.lines == [fixture.secondLineID.uuidString: .init(en: "Second episode claim", vi: "Thông tin tập hai")])
            #expect(context.facts == [fixture.secondFactID.uuidString: .init(en: "Second episode claim", vi: "Thông tin tập hai"),
                                      fixture.briefFactID.uuidString: .init(en: "Selected product detail", vi: "Chi tiết sản phẩm")])
            #expect(context.characters["host"]?.poses == ["point"])
            #expect(context.characters["host"]?.expressions == ["neutral"])
            #expect(context.releasedStyles == [.flat, .review])
            #expect(context.shots.map(\.template) == [.productCard, .scene, .productCard])
            #expect(context.shots.map(\.startFrame) == [0, 300, 600])
            #expect(context.shots.map(\.endFrame) == [300, 600, 900])
            #expect(context.shots[1].shotID == fixture.sceneShotID)
            #expect(context.shots.map(\.acceptedStyle) == [nil, .motion, nil])
            #expect(context.photos.map(\.digest) == [fixture.pendingPhoto.digest, fixture.canonPhoto.digest].sorted())
            #expect(context.photos.first { $0.digest == fixture.pendingPhoto.digest }?.exportUse == "pending")
            #expect(context.photos.first { $0.digest == fixture.canonPhoto.digest }?.exportUse == "cleared")
            #expect(SceneValidator.validate(fixture.candidate(), context: saved.validationContext).isPass)
            #expect(SceneValidator.validate(fixture.candidate(photoDigest: fixture.otherEpisodePhoto.digest),
                                            context: saved.validationContext).issues.map(\.reason) == [.badReference])

            let data = try JSONEncoder().encode(context)
            let wire = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(wire.keys) == ["target", "productName", "languages", "lines", "facts", "characters", "photos", "shots", "releasedStyles"])
            let target = try #require(wire["target"] as? [String: Any])
            #expect(Set(target.keys) == ["projectID", "episodeID", "baseRevisionID", "saveToken"])
            let characters = try #require(wire["characters"] as? [String: [String: Any]])
            let host = try #require(characters["host"])
            #expect(Set(host.keys) == ["poses", "expressions"])
            let photos = try #require(wire["photos"] as? [[String: Any]])
            #expect(photos.allSatisfy { Set($0.keys) == ["digest", "kind", "exportUse"] && $0["kind"] as? String == "photo" })
            let shots = try #require(wire["shots"] as? [[String: Any]])
            #expect(shots.allSatisfy { Set($0.keys) == ["shotID", "startFrame", "endFrame", "template", "acceptedStyle"] })
            #expect(shots.first?["acceptedStyle"] is NSNull)
            let text = String(decoding: data, as: UTF8.self)
            for hidden in ["Hidden", "Privacy Canary One", "First episode claim", fixture.firstID.uuidString,
                           fixture.firstShotID.uuidString, fixture.otherEpisodePhoto.digest, fixture.unpairedLineID.uuidString] {
                #expect(!text.contains(hidden))
            }
        }
    }

    @Test func explicitEpisodeBindsItsOwnCanonAndRejectsAnotherEpisodesShot() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let saved = try SceneProjectContext.read(from: url, episodeID: fixture.firstID, shotID: fixture.firstShotID)
            #expect(saved.target.episodeID == fixture.firstID)
            #expect(saved.target.shotID == fixture.firstShotID)
            #expect(saved.shot?.id == fixture.firstShotID)
            #expect(saved.context.target.shotID == nil)
            #expect(saved.context.facts.keys.sorted() == [fixture.firstFactID.uuidString])
            #expect(saved.context.characters["host"]?.poses == ["idle"])
            #expect(saved.context.photos.map(\.digest) == [fixture.otherEpisodePhoto.digest])
            #expect(saved.context.releasedStyles.isEmpty)
            #expect(Set(saved.validationContext.assets.keys) == [fixture.otherEpisodePhoto.digest])
            #expect(Set(saved.photoBytes.keys) == [fixture.otherEpisodePhoto.digest])
            #expect(saved.validationContext.releasedStyles == [])
            #expect(throws: SceneProjectContext.Issue.missingShot) {
                try SceneProjectContext.read(from: url, episodeID: fixture.firstID, shotID: fixture.sceneShotID)
            }
            #expect(throws: SceneProjectContext.Issue.missingEpisode) {
                try SceneProjectContext.read(from: url, shotID: fixture.firstShotID)
            }
        }
    }

    @Test func onlySavedHeadReferencesAreSelectable() throws {
        let fixture = try SceneFixtures()
        let head = try #require(fixture.package.graph.revisions.first { $0.id == fixture.package.graph.project.headRevisionID })
        let priorHead = try #require(head.parentID)
        let witness = UUID()
        let old = try fixture.package.selecting(head: priorHead, token: witness)
        try fixture.withSavedPackage(snapshot: old) { url in
            let target = try SceneProjectContext.read(from: url).target
            #expect(target.episodeID == fixture.firstID)
            #expect(target.baseRevisionID == priorHead)
            #expect(target.saveToken == witness)
            #expect(throws: SceneProjectContext.Issue.missingEpisode) {
                try SceneProjectContext.read(from: url, episodeID: fixture.secondID)
            }
        }
        try fixture.withSavedPackage(snapshot: .empty()) { url in
            #expect(throws: SceneProjectContext.Issue.missingEpisode) {
                try SceneProjectContext.read(from: url)
            }
        }
    }

    @Test func rejectsOutOfBoundsPackageBeforeDecoding() throws {
        try SceneFixtures().withSavedPackage { url in
            let manifest = url.appending(path: "manifest.json")
            let handle = try FileHandle(forWritingTo: manifest)
            try handle.truncate(atOffset: 4 * 1024 * 1024 + 1)
            try handle.close()
            #expect(throws: SceneProjectContext.Issue.invalidPackage) {
                try SceneProjectContext.read(from: url)
            }
        }
    }

    @Test func refusesPackageWithMissingAdmittedMedia() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            try FileManager.default.removeItem(at: url.appending(path: fixture.pendingPhoto.relativePath()))
            #expect(throws: SceneProjectContext.Issue.invalidPackage) {
                try SceneProjectContext.read(from: url)
            }
        }
    }

    @Test func distinguishesUnsupportedFormatFromCorruption() throws {
        let fixture = try SceneFixtures()
        try fixture.withSavedPackage { url in
            let manifest = url.appending(path: "manifest.json")
            let project = fixture.package.graph.project
            let future = Project(formatVersion: Project.supportedFormatVersions.upperBound + 1, id: project.id,
                                 headRevisionID: project.headRevisionID, saveToken: project.saveToken, episodeIDs: project.episodeIDs)
            try JSONEncoder().encode(future).write(to: manifest)
            #expect(throws: SceneProjectContext.Issue.unsupportedPackage) {
                try SceneProjectContext.read(from: url)
            }
            try Data("{".utf8).write(to: manifest)
            #expect(throws: SceneProjectContext.Issue.invalidPackage) {
                try SceneProjectContext.read(from: url)
            }
        }
    }
}
