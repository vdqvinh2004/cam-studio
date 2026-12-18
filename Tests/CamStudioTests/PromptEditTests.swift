import CamKit
import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite @MainActor struct PromptEditTests {
    @Test func unqualifiedNarratorChangeShowsAReasonInBothLanguages() {
        CamLanguage.$override.withValue(false) {
            #expect(PromptEditView.narratorTitle == "Change Narrator…")
            #expect(PromptEditView.narratorUnavailableReason == "Voice pack is not qualified for this build.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(PromptEditView.narratorTitle == "Đổi giọng đọc…")
            #expect(PromptEditView.narratorUnavailableReason == "Gói giọng đọc chưa được thẩm định cho bản dựng này.")
        }
    }

    @Test func sceneShotScopePreviewNamesTheSingleRegeneratedShotInBothLanguages() throws {
        let scene = SceneV1(style: .review, palette: ["#0B0D14"], nodes: [
            SceneNode(id: "card", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
        ])
        let sceneID = UUID()
        let episode = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"),
                              canonRevisionID: UUID(), shots: [
                                Shot(id: sceneID, range: .init(start: 0, end: 225),
                                     visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)])),
                                Shot(id: UUID(), range: .init(start: 225, end: 450),
                                     visual: .init(template: .productCard, palette: .warm, layers: [.productName])),
                              ], editions: [])
        let scope = try ArtifactGraph.review(episode).scope(target: .shotRender(shotID: sceneID))
        CamLanguage.$override.withValue(false) {
            #expect(PromptEditView.scopePreview(scope: scope, shots: episode.shots) ==
                    "Only Scene 1 is regenerated. Other shots and accepted files stay unchanged, and you can undo this.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(PromptEditView.scopePreview(scope: scope, shots: episode.shots) ==
                    "Chỉ Cảnh 1 được dựng lại. Các cảnh khác và tệp đã duyệt được giữ nguyên, và bạn có thể hoàn tác.")
        }
    }

    @Test func editStatusTextUpdatesAfterUndoInBothLanguages() {
        CamLanguage.$override.withValue(false) {
            #expect(PromptEditView.editStatusMessage(.accepted) == "Change applied. Choose Undo to revert it.")
            #expect(PromptEditView.editStatusMessage(.undone) == "Change undone. Choose Redo to reapply it.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(PromptEditView.editStatusMessage(.accepted) == "Đã áp dụng thay đổi. Chọn Hoàn tác để khôi phục.")
            #expect(PromptEditView.editStatusMessage(.undone) == "Đã hoàn tác thay đổi. Chọn Làm lại để áp dụng lại.")
        }
    }

    @Test func proposedGradeLeavesAcceptedPackageIntactUntilConfirmationAndSupportsUndoRedo() async throws {
        try await withPreparedEdit { document, url, saved in
            let before = try #require(document.activeEpisode)
            let target = before.shots[2]
            let intent = EditIntent(baseRevisionID: saved.graph.project.headRevisionID, episodeID: before.id,
                                    operation: .gradeScene(shotID: target.id, grade: .darker))
            let scope = try intent.scope(in: before, acceptedHead: saved.graph.project.headRevisionID, assets: saved.graph.assets)
            #expect(scope.targetIDs == [.shotRender(shotID: target.id)])
            #expect(scope.preservedIDs.contains(.narration(language: .vi)))
            #expect(try ProjectPackageIO.read(from: url).graph.project == saved.graph.project)
            #expect(document.activeEpisode == before)

            let edited = graded(before)
            try intent.validateResult(edited, against: before, acceptedHead: saved.graph.project.headRevisionID, assets: saved.graph.assets)
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            try document.accept(packageWithEpisode(edited, extending: saved), undoManager: undo)
            undo.endUndoGrouping()
            let accepted = try ProjectPackageIO.save(document.package, to: url, expecting: saved.graph.project.saveToken)
            #expect(document.activeEpisode == edited)
            undo.undo()
            let undone = try ProjectPackageIO.save(document.package, to: url, expecting: accepted.graph.project.saveToken)
            #expect(document.activeEpisode == before)
            #expect(undone.media == saved.media)
            undo.redo()
            let redone = try ProjectPackageIO.save(document.package, to: url, expecting: undone.graph.project.saveToken)
            #expect(try ProjectPackageIO.read(from: url).graph.project.headRevisionID == redone.graph.project.headRevisionID)
            #expect(document.activeEpisode == edited)
            #expect(redone.media == saved.media)
        }
    }

    @Test func aCancelledRevisionDoesNotPublishAndAReopenedStaleResultLoses() async throws {
        try await withPreparedEdit { document, url, saved in
            let before = try #require(document.activeEpisode)
            let cancelled = try packageWithEpisode(graded(before), extending: saved)
            #expect(throws: CancellationError.self) {
                try ProjectPackageIO.save(cancelled, to: url, expecting: saved.graph.project.saveToken,
                                          beforePublish: { throw CancellationError() })
            }
            #expect(try ProjectPackageIO.read(from: url).graph.project == saved.graph.project)
            let competing = try ProjectPackageIO.save(appendingRevision(to: saved), to: url,
                                                      expecting: saved.graph.project.saveToken)
            let reopened = try ProjectPackageIO.read(from: url)
            let newer = StudioDocument()
            let token = reopened.graph.project.saveToken
            try await newer.apply(snapshot: .init(package: reopened, publicationToken: token, openedToken: token, documentURL: nil), previous: nil)
            #expect(throws: (any Error).self) { try newer.accept(cancelled, undoManager: UndoManager()) }
            #expect(throws: ProjectPackageIO.Issue.saveConflict) {
                try ProjectPackageIO.save(cancelled, to: url, expecting: saved.graph.project.saveToken)
            }
            #expect(try ProjectPackageIO.read(from: url).graph.project == competing.graph.project)
        }
    }

    private func withPreparedEdit(_ exercise: @MainActor (StudioDocument, URL, ProjectPackage) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Prepared.camstudio")
        let saved = try ProjectPackageIO.save(reviewFixture(in: .empty()), to: url, expecting: nil)
        let package = try ProjectPackageIO.read(from: url)
        let document = StudioDocument()
        let token = package.graph.project.saveToken
        try await document.apply(snapshot: .init(package: package, publicationToken: token, openedToken: token, documentURL: nil), previous: nil)
        try await exercise(document, url, saved)
    }

    private func graded(_ episode: Episode) -> Episode {
        var shots = episode.shots
        let target = shots[2]
        let visual = target.visual
        shots[2] = Shot(id: target.id, range: target.range, visual: .init(template: visual.template, palette: visual.palette,
                                                                         layers: visual.layers, keyframes: visual.keyframes, grade: .darker))
        return Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                       shots: shots, editions: episode.editions)
    }
}
