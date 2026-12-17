import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite struct SeriesWorkflowTests {
    @Test func movedPackageReusesApprovedCanonAndKeepsEpisodeOneBytesAfterRejectingConflict() throws {
        try withPackageDirectory { directory in
            let fixture = try reviewFixture(in: .empty())
            let firstRef = try #require(fixture.graph.episodes.first?.reference)
            let first = try #require(fixture.episodes[firstRef])
            let firstVoice = try #require(first.edition(.en)?.voice)
            let rootCanon = try #require(fixture.graph.canonRevisionIDs.first)
            let photoBytes = try #require(Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jOVsAAAAASUVORK5CYII="))
            let photo = Asset(digest: Asset.sha256(of: photoBytes), kind: .photo, format: .png,
                              provenance: .init(origin: .userImport, source: "Original test photo", rights: "Original"), exportUse: .cleared)
            let base = CanonRevision(id: rootCanon, facts: [])
            let values: [CanonValue] = [.productIdentity(name: first.brief.productName), .visualReference(assetDigest: photo.digest),
                                        .palette(.warm), .narrator(language: .en, voice: firstVoice)]
            let assets = fixture.graph.assets + [photo]
            let canon = try base.approving(.init(baseRevisionID: base.id, facts: values.map { draft($0) }), assets: assets)
            let approvedHead = Revision(id: UUID(), parentID: fixture.graph.project.headRevisionID,
                                        snapshot: .init(episodes: [firstRef], canonRevisionID: canon.id, assetDigests: [photo.digest]))
            let graph = PackageGraph(project: .init(id: fixture.graph.project.id, headRevisionID: approvedHead.id,
                                                    episodeIDs: [first.id]), revisions: fixture.graph.revisions + [approvedHead],
                                     episodes: fixture.graph.episodes, canonRevisionIDs: [rootCanon, canon.id], assets: assets)
            let package = ProjectPackage(graph: graph, media: fixture.media.merging([photo.digest: photoBytes]) { _, new in new },
                                         episodes: fixture.episodes, canon: [base, canon])
            let start = directory.appending(path: "Episode One.camstudio")
            let moved = directory.appending(path: "Moved.camstudio")
            _ = try ProjectPackageIO.save(package, to: start, expecting: nil)
            try FileManager.default.moveItem(at: start, to: moved)
            let reopened = try ProjectPackageIO.read(from: moved)
            let persistedCanon = try #require(reopened.canon.first { $0.id == canon.id })
            let approved = try persistedCanon.approved(assets: reopened.graph.assets)
            #expect(approved.productName == first.brief.productName)
            #expect(approved.visualReferences == [photo.digest])
            #expect(approved.palette == .warm)
            #expect(approved.narrators[.en] == firstVoice)

            let second = try nextEpisode(approved: approved, canonID: persistedCanon.id, first: first)
            let nextGraph = try persistedCanon.continuing(with: second, in: reopened.graph)
            let secondRef = try #require(nextGraph.episodes.first { $0.reference.episodeID == second.id }?.reference)
            var payloads = reopened.episodes
            payloads[secondRef] = second
            let twoEpisodes = ProjectPackage(graph: nextGraph, media: reopened.media, episodes: payloads, canon: reopened.canon)
            let oldEpisodeURL = moved.appending(path: "episodes/\(first.id.uuidString.lowercased())/\(firstRef.revisionID.uuidString.lowercased()).json")
            let canonURL = moved.appending(path: "canon/\(canon.id.uuidString.lowercased()).json")
            let oldEpisodeBytes = try Data(contentsOf: oldEpisodeURL)
            let oldCanonBytes = try Data(contentsOf: canonURL)
            let saved = try ProjectPackageIO.save(twoEpisodes, to: moved, expecting: reopened.graph.project.saveToken)

            let contrary = CanonProposal(baseRevisionID: canon.id, facts: [draft(.palette(.cool))])
            let conflicts = try persistedCanon.review(contrary, assets: assets)
            #expect(conflicts.count == 1)
            #expect(throws: CanonError.unconfirmedConflicts) { try persistedCanon.approving(contrary, assets: assets) }
            let final = try ProjectPackageIO.read(from: moved)
            #expect(final.graph.project.episodeIDs == [first.id, second.id])
            #expect(final.graph.project.saveToken == saved.graph.project.saveToken)
            #expect(final.episodes[firstRef] == first)
            #expect(final.episodes[secondRef] == second)
            #expect(final.media[photo.digest] == photoBytes)
            #expect(try Data(contentsOf: oldEpisodeURL) == oldEpisodeBytes)
            #expect(try Data(contentsOf: canonURL) == oldCanonBytes)
        }
    }

    private func draft(_ value: CanonValue) -> CanonFact {
        CanonFact(id: UUID(), version: 1, status: .draft, value: value, source: "Original fixture")
    }

    private func nextEpisode(approved: ApprovedCanon, canonID: UUID, first: Episode) throws -> Episode {
        let digest = try #require(approved.visualReferences.first)
        let palette = try #require(approved.palette)
        let name = try #require(approved.productName)
        let english = try #require(first.edition(.en))
        let secondEdition = CutEdition(language: .en, script: english.script, voice: approved.narrators[.en])
        let shots = first.shots.enumerated().map { index, shot in
            Shot(id: UUID(), range: shot.range,
                 visual: .init(template: index == 0 ? .photoMotion : .productCard, palette: palette,
                               layers: index == 0 ? [.photo(.init(assetDigest: digest, illustrative: false))] : [.productName]))
        }
        return Episode(id: UUID(), brief: .init(text: "Episode two", productName: name),
                       canonRevisionID: canonID, shots: shots, editions: [secondEdition])
    }
}
