import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import CamStudio

@Suite @MainActor struct ReviewEditTests {
    @Test func confirmedGradeRendersOneSceneAndUndoRedoSpanAcceptedRevisions() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try await ReviewFixture.makeProject(in: root).document
        let before = try #require(document.activeEpisode)
        let beforeHead = try #require(document.head).id
        let beforeMedia = Set(document.package.media.keys)
        let session = ReviewSession()
        let undo = UndoManager()
        undo.groupsByEvent = false

        let proposal = try session.prepareEdit(.gradeScene(shotID: before.shots[1].id, grade: .brighter), in: document)
        #expect(document.activeEpisode == before)
        #expect(proposal.scope.targetIDs == [.shotRender(shotID: before.shots[1].id)])
        #expect(proposal.scope.preservedIDs.contains(.narration(language: .vi)))

        undo.beginUndoGrouping()
        let task = try #require(session.confirmEdit(proposal, in: document, undo: undo, activity: StudioActivity()))
        #expect(session.isEditing)
        await task.value
        undo.endUndoGrouping()
        #expect(session.editStatus == .accepted)
        let edited = try #require(document.activeEpisode)
        #expect(edited.shots[1].visual.grade == .brighter)
        #expect(edited.shots[0] == before.shots[0] && edited.shots[2] == before.shots[2])
        #expect(edited.editions == before.editions)
        #expect(document.head?.parentID == beforeHead)
        #expect(beforeMedia.isSubset(of: Set(document.package.media.keys)))

        undo.undo()
        #expect(document.activeEpisode == before)
        #expect(document.head?.id == beforeHead)
        #expect(session.editStatus == .undone)
        undo.redo()
        #expect(document.activeEpisode == edited)
        #expect(session.editStatus == .accepted)
    }

    @Test func aProposalGoesStaleWhenTheDocumentMovesOrIsDismissed() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try await ReviewFixture.makeProject(in: root).document
        let session = ReviewSession()
        let shot = try #require(document.activeEpisode?.shots.first).id
        let dismissed = try session.prepareEdit(.gradeScene(shotID: shot, grade: .darker), in: document)
        session.dismissEdit()
        #expect(session.confirmEdit(dismissed, in: document, undo: UndoManager(), activity: StudioActivity()) == nil)

        let stale = try session.prepareEdit(.gradeScene(shotID: shot, grade: .darker), in: document)
        let before = document.editEpoch
        try document.accept(appendingRevision(to: document.package), undoManager: UndoManager())
        #expect(document.editEpoch != before)
        #expect(session.confirmEdit(stale, in: document, undo: UndoManager(), activity: StudioActivity()) == nil)
        #expect(session.editStatus == .stale)
        #expect(throws: ScopedEditError.noChange) {
            try session.prepareEdit(.gradeScene(shotID: shot, grade: document.activeEpisode!.shots[0].visual.grade), in: document)
        }
    }

    @Test func commitReusesIdenticalAssetRecordAndRefusesADifferentRecordForTheSameHash() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try await ReviewFixture.makeProject(in: root).document
        let episode = try #require(document.activeEpisode)
        let stored = try #require(document.package.graph.assets.first)
        let bytes = try #require(document.package.media[stored.digest])
        let session = ReviewSession()
        let undo = UndoManager()

        let different = Asset(digest: stored.digest, kind: stored.kind, format: stored.format,
                              provenance: .init(origin: .userImport, source: "Other source", rights: "Other rights"),
                              exportUse: stored.exportUse)
        #expect(different != stored)
        let before = document.package.graph.assets
        #expect(throws: (any Error).self) {
            try session.commit(episode, adding: [try MediaAdmission.admit(different, bytes: bytes)], in: document, undo: undo)
        }
        #expect(document.package.graph.assets == before)

        let headBefore = document.head?.id
        try session.commit(episode, adding: [try MediaAdmission.admit(stored, bytes: bytes)], in: document, undo: undo)
        #expect(document.head?.id != headBefore)
        #expect(document.package.graph.assets == before)
        #expect(document.package.graph.assets.filter { $0.digest == stored.digest } == [stored])
    }
}
