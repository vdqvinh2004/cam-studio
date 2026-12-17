import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite @MainActor struct SeriesWorkflowTests {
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
            let base = try #require(fixture.canon.first { $0.id == rootCanon })
            let values: [CanonValue] = [.productIdentity(name: first.brief.productName), .visualReference(assetDigest: photo.digest),
                                        .palette(.warm), .narrator(language: .en, voice: firstVoice)]
            let assets = fixture.graph.assets + [photo]
            let graph = PackageGraph(project: fixture.graph.project, revisions: fixture.graph.revisions,
                                     episodes: fixture.graph.episodes, canonRevisionIDs: fixture.graph.canonRevisionIDs, assets: assets)
            let package = ProjectPackage(graph: graph, media: fixture.media.merging([photo.digest: photoBytes]) { _, new in new },
                                         episodes: fixture.episodes, canon: fixture.canon)
            let document = StudioDocument(package: package)
            let proposed = CanonProposal(baseRevisionID: base.id, facts: values.map { draft($0) })
            let review = try SeriesStore.review(proposed, in: document)
            #expect(document.package.canon == fixture.canon)
            try SeriesStore.approve(review, confirming: [], in: document, undoManager: UndoManager())
            let canon = try #require(SeriesStore.currentCanon(in: document))
            let start = directory.appending(path: "Episode One.camstudio")
            let moved = directory.appending(path: "Moved.camstudio")
            _ = try ProjectPackageIO.save(document.package, to: start, expecting: nil)
            try FileManager.default.moveItem(at: start, to: moved)
            let reopened = try ProjectPackageIO.read(from: moved)
            let movedDocument = StudioDocument(package: reopened)
            let persistedCanon = try #require(SeriesStore.currentCanon(in: movedDocument))
            let approved = try persistedCanon.approved(assets: reopened.graph.assets)
            #expect(approved.productName == first.brief.productName)
            #expect(approved.visualReferences == [photo.digest])
            #expect(approved.palette == .warm)
            #expect(approved.narrators[.en] == firstVoice)

            let second = try nextEpisode(approved: approved, canonID: persistedCanon.id, first: first)
            try SeriesStore.startEpisodeTwo(second, in: movedDocument, undoManager: UndoManager())
            #expect(movedDocument.activeEpisode?.id == second.id)
            let secondRef = try #require(movedDocument.head?.snapshot.episodes.last)
            let oldEpisodeURL = moved.appending(path: "episodes/\(first.id.uuidString.lowercased())/\(firstRef.revisionID.uuidString.lowercased()).json")
            let canonURL = moved.appending(path: "canon/\(canon.id.uuidString.lowercased()).json")
            let oldEpisodeBytes = try Data(contentsOf: oldEpisodeURL)
            let oldCanonBytes = try Data(contentsOf: canonURL)
            let saved = try ProjectPackageIO.save(movedDocument.package, to: moved, expecting: reopened.graph.project.saveToken)

            let contrary = CanonProposal(baseRevisionID: canon.id, facts: [draft(.palette(.cool))])
            let conflictReview = try SeriesStore.review(contrary, in: movedDocument)
            #expect(conflictReview.conflicts.count == 1)
            #expect(throws: CanonError.unconfirmedConflicts) {
                try SeriesStore.approve(conflictReview, confirming: [], in: movedDocument, undoManager: UndoManager())
            }
            #expect(SeriesStore.currentCanon(in: movedDocument) == persistedCanon)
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

    @Test func episodeReviewAndBriefActionsPinTheApprovedCanonIndependently() throws {
        let document = StudioDocument(package: try reviewFixture(in: .empty()))
        let first = try #require(document.activeEpisode)
        let firstRef = try #require(document.head?.snapshot.episodes.first)
        let undo = UndoManager()
        #expect(throws: CanonError.continuityMismatch) {
            try SeriesStore.startEpisodeTwo(brief: "A second angle", in: document, undoManager: undo)
        }
        let review = try SeriesStore.reviewActiveEpisode(in: document)
        #expect(review.proposal.facts.contains { $0.value == .productIdentity(name: first.brief.productName) })
        #expect(review.proposal.facts.allSatisfy { $0.status == .draft })
        try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        let canon = try #require(SeriesStore.currentCanon(in: document))
        try SeriesStore.startEpisodeTwo(brief: "  A second angle  ", in: document, undoManager: undo)
        let second = try #require(document.activeEpisode)
        #expect(second.brief.text == "A second angle")
        #expect(second.brief.productName == first.brief.productName)
        #expect(second.canonRevisionID == canon.id)
        #expect(document.head?.snapshot.episodes.first == firstRef)
        #expect(document.package.episodes[firstRef] == first)

        document.selectEpisode(first.id)
        #expect(document.activeEpisode == first)
        document.selectEpisode(second.id)
        let workspace = ReviewWorkspace()
        workspace.loadBrief(from: document)
        workspace.prompt = "Revise the angle"
        try workspace.saveBrief(in: document, undoManager: undo)
        #expect(document.activeEpisode?.id == second.id)
        #expect(document.activeEpisode?.canonRevisionID == canon.id)
        #expect(document.head?.snapshot.episodes.first == firstRef)
        #expect(document.package.episodes[firstRef] == first)
    }

    @Test func aReviewDoesNotSurviveAnUndoBackToTheSameHead() throws {
        let document = StudioDocument()
        let base = try #require(SeriesStore.currentCanon(in: document))
        let head = try #require(document.head)
        let review = try SeriesStore.review(.init(baseRevisionID: base.id, facts: [draft(.palette(.neutral))]), in: document)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try document.accept(appendingRevision(to: document.package), undoManager: undo)
        undo.endUndoGrouping()
        undo.undo()
        #expect(document.head?.id == head.id)
        #expect(throws: CanonError.staleBase) {
            try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        }
        #expect(SeriesStore.currentCanon(in: document) == base)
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
