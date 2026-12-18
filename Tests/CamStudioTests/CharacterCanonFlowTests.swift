import Foundation
import StudioCore
import Testing
@testable import CamStudio

private enum CanonFlowFixture {
    static let palette = ["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]

    static func character(name: String = "mika", proportions: [String: Double] = ["headScale": 1, "legLength": 1, "shoulderWidth": 1],
                          palette: [String: String] = palette, outfit: [String: String] = ["top": "jacket", "bottom": "trousers"],
                          poses: [String] = ["idle", "think", "walk"],
                          expressions: [String] = ["focused", "happy", "neutral"]) -> CharacterDefinition {
        .init(name: name, base: "host-v1", proportions: proportions, palette: palette, outfit: outfit,
              poses: poses, expressions: expressions)
    }

    static func draft(_ value: CanonValue) -> CanonFact {
        .init(id: UUID(), version: 1, status: .draft, value: value, source: "Original character proposal")
    }
}

@Suite @MainActor struct CharacterCanonFlowTests {
    @Test func approvedCharacterIsReusedByEpisodeTwoAndUnconfirmedConflictChangesNothing() throws {
        try withPackageDirectory { directory in
            let fixture = try reviewFixture(in: .empty())
            let document = StudioDocument(package: fixture)
            let episodeOne = try #require(document.activeEpisode)
            let firstRef = try #require(document.head?.snapshot.episodes.first)
            let rootCanonID = episodeOne.canonRevisionID
            let undo = UndoManager()

            // Episode facts must be approved before episode two can continue from canon.
            let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
            try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
            let baseCanon = try #require(SeriesStore.currentCanon(in: document))
            #expect(try baseCanon.approved(assets: document.package.graph.assets).characters.isEmpty)

            let mika = CanonFlowFixture.character()
            let draft = CanonFlowFixture.draft(.character(mika))
            let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id, facts: [draft]), in: document)
            #expect(review.conflicts.isEmpty)
            #expect(SeriesStore.currentCanon(in: document) == baseCanon)
            #expect(document.package.episodes[firstRef] == episodeOne)

            try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
            let approvedCanon = try #require(SeriesStore.currentCanon(in: document))
            let approved = try approvedCanon.approved(assets: document.package.graph.assets)
            #expect(approved.characters["mika"] == mika)
            let approvedFact = try #require(approvedCanon.facts.first { $0.id == draft.id })
            #expect(approvedFact.status == .approved)
            #expect(approvedFact.version == 1)

            // Episode one keeps its original pinned canon version and payload.
            #expect(episodeOne.canonRevisionID == rootCanonID)
            #expect(document.package.episodes[firstRef] == episodeOne)
            let pinnedOne = try SeriesStore.pinnedCanon(in: document, for: episodeOne)
            #expect(pinnedOne?.characters.isEmpty == true)

            try SeriesStore.startEpisodeTwo(brief: "Episode two", in: document, undoManager: undo)
            let episodeTwo = try #require(document.activeEpisode)
            #expect(episodeTwo.id != episodeOne.id)
            #expect(episodeTwo.canonRevisionID == approvedCanon.id)
            let pinnedTwoValue = try SeriesStore.pinnedCanon(in: document, for: episodeTwo)
            let pinnedTwo = try #require(pinnedTwoValue)
            #expect(pinnedTwo.characters["mika"] == mika)
            for pose in mika.poses {
                for expression in mika.expressions {
                    let reference = CharacterReference(ref: "mika", pose: pose, expression: expression, x: 0.5, y: 0.5, size: 1)
                    try reference.validate(in: pinnedTwo)
                }
            }
            #expect(throws: CanonError.invalidReference) {
                try CharacterReference(ref: "mika", pose: "carry", expression: "happy", x: 0.5, y: 0.5, size: 1).validate(in: pinnedTwo)
            }
            #expect(document.head?.snapshot.episodes.first == firstRef)
            #expect(document.package.episodes[firstRef] == episodeOne)

            let url = directory.appending(path: "CharacterCanon.camstudio")
            let saved = try ProjectPackageIO.save(document.package, to: url, expecting: nil)
            let episodeURL = url.appending(path:
                "episodes/\(episodeOne.id.uuidString.lowercased())/\(firstRef.revisionID.uuidString.lowercased()).json")
            let episodeBytes = try Data(contentsOf: episodeURL)

            let changedPalette = CanonFlowFixture.palette.merging(["top": "#8A1C1C"]) { _, new in new }
            let changed = CanonFlowFixture.character(palette: changedPalette)
            let conflictProposal = CanonProposal(baseRevisionID: approvedCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(changed))])
            let conflictReview = try SeriesStore.review(conflictProposal, in: document)
            #expect(conflictReview.conflicts.map(\.accepted.id) == [draft.id])
            #expect(throws: CanonError.unconfirmedConflicts) {
                try SeriesStore.approve(conflictReview, confirming: [], in: document, undoManager: undo)
            }
            #expect(SeriesStore.currentCanon(in: document) == approvedCanon)
            #expect(document.package.episodes[firstRef] == episodeOne)
            #expect(try Data(contentsOf: episodeURL) == episodeBytes)
            let final = try ProjectPackageIO.read(from: url)
            #expect(final.graph.project.saveToken == saved.graph.project.saveToken)
            #expect(final.episodes[firstRef] == episodeOne)
            #expect(final.graph.project.episodeIDs == [episodeOne.id, episodeTwo.id])
        }
    }

    @Test func rejectedProposalChangesNeitherCanonNorEpisodeOne() throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let episodeOne = try #require(document.activeEpisode)
        let firstRef = try #require(document.head?.snapshot.episodes.first)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let mika = CanonFlowFixture.character()
        let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(mika))]), in: document)
        try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        let approvedCanon = try #require(SeriesStore.currentCanon(in: document))
        let head = try #require(document.head)
        let token = document.package.graph.project.saveToken

        // A proposal shown to the user and not approved (rejected) changes nothing.
        let rejected = CanonProposal(baseRevisionID: approvedCanon.id,
                                     facts: [CanonFlowFixture.draft(.character(CanonFlowFixture.character(name: "ken")))])
        let rejectedReview = try SeriesStore.review(rejected, in: document)
        #expect(rejectedReview.conflicts.isEmpty)
        #expect(rejectedReview.proposal.facts.allSatisfy { $0.status == .draft })
        #expect(SeriesStore.currentCanon(in: document) == approvedCanon)
        #expect(document.head == head)
        #expect(document.package.graph.project.saveToken == token)
        #expect(document.package.episodes[firstRef] == episodeOne)
        let pinnedOne = try SeriesStore.pinnedCanon(in: document, for: episodeOne)
        #expect(pinnedOne?.characters.isEmpty == true)
        #expect(pinnedOne?.productName == nil)
    }

    @Test(.disabled("T061: characterPropose is not implemented in StudioProviders/SceneAuthoring.swift yet"))
    func proposedCharacterComesFromProviderWithSeparateApproval() {
        Issue.record("Enable this flow when T061 characterPropose and T062 character propose/review UI land.")
    }

    @Test(.disabled("T062: CharacterCanonView and series view character approval UI are not implemented yet"))
    func characterReviewSurfaceRejectsAndApprovesProposals() {
        Issue.record("Enable this flow when T062 CharacterCanonView and SeriesView character actions land.")
    }
}
