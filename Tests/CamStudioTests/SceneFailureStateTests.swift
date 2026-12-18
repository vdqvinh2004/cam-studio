import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import StudioProviders
@testable import CamStudio

private enum FailureStateFixture {
    static let scenesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)
    static let referenceURL = scenesRoot.appending(path: "reference/review.json")
    static let badReplyURL = scenesRoot.appending(path: "corpus/02-unknown-top-key.json")
    static let pngBytes = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jOVsAAAAASUVORK5CYII=")!

    static func scene() throws -> SceneV1 {
        try SceneV1.decode(Data(contentsOf: referenceURL))
    }

    /// An accepted pre-scene cut with one accepted render asset and visible product-card fallback shots.
    static func acceptedPackage() throws -> (package: ProjectPackage, renderBytes: Data, renderDigest: String) {
        let base = try exportFixturePackage(extending: .empty())
        let digest = Asset.sha256(of: pngBytes)
        let render = Asset(digest: digest, kind: .shotRender, format: .png,
                           provenance: .init(origin: .rendered(engine: "SceneRenderer", revision: "1"),
                                             source: "Fixture accepted render", rights: "Owned"),
                           exportUse: .cleared)
        let episode = try #require(base.episodes.values.first)
        var shots = episode.shots
        let first = shots[0]
        shots[0] = Shot(id: first.id, range: first.range, visual: first.visual, renderAssetDigest: digest)
        let updated = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                              shots: shots, editions: episode.editions)
        let package = try packageWithEpisode(updated, extending: base, assets: [render], media: [digest: pngBytes])
        return (package, pngBytes, digest)
    }
}

@Suite @MainActor struct SceneFailureStateTests {
    /// A refused or failed scene creates no candidate and leaves the prior accepted picture and the visible
    /// product-card fallback untouched.
    @Test func refusedOrFailedSceneKeepsAcceptedPictureAndProductCardFallback() throws {
        let fixture = try FailureStateFixture.acceptedPackage()
        let document = StudioDocument(package: fixture.package)
        let head = try #require(document.head)
        let episode = try #require(document.activeEpisode)
        let shot = episode.shots[0]
        #expect(shot.renderAssetDigest == fixture.renderDigest)
        let scene = try FailureStateFixture.scene()

        let failedReport = ValidationReport(issues: [.init(reason: .unknownKey, path: "shadow")])
        #expect(throws: Candidate.Failure.validationFailed) {
            _ = try Candidate(shotID: shot.id, baseRevisionID: head.id, scene: scene, validation: failedReport)
        }

        var attempt = SceneAttempt(requestID: UUID(), baseRevisionID: head.id, shotID: shot.id, style: .review)
        try attempt.recordCall()
        try attempt.finish(.failed)
        #expect(attempt.isTerminal)
        #expect(attempt.outcome == .failed)
        #expect(Candidate.Store().isEmpty)

        #expect(document.head?.id == head.id)
        #expect(document.activeEpisode == episode)
        #expect(document.activeEpisode?.shots[0].renderAssetDigest == fixture.renderDigest)
        #expect(document.package.media[fixture.renderDigest] == fixture.renderBytes)

        let fallbackIndex = try #require(episode.shots.firstIndex {
            $0.visual.template == .productCard && $0.renderAssetDigest == nil
        })
        let fallbackShot = episode.shots[fallbackIndex]
        let prepared = try ShotRenderer.prepare(fallbackShot, productName: episode.brief.productName,
                                                assets: [], mode: .photoAndNative)
        let frame = try prepared.frame(at: fallbackShot.range.start)
        #expect(frame.width == ShotRenderer.width)
        #expect(frame.height == ShotRenderer.height)
    }

    /// A late scene candidate whose base head changed is dropped and cannot replace the accepted cut.
    @Test func staleOrLateSceneResultIsDropped() throws {
        let fixture = try FailureStateFixture.acceptedPackage()
        let document = StudioDocument(package: fixture.package)
        let oldHead = try #require(document.head)
        let episode = try #require(document.activeEpisode)
        let shot = episode.shots[0]
        let scene = try FailureStateFixture.scene()
        let candidate = try Candidate(shotID: shot.id, baseRevisionID: oldHead.id,
                                      scene: scene, validation: ValidationReport())
        var store = Candidate.Store()
        #expect(store.offer(candidate) == nil)
        #expect(store.count == 1)

        try document.accept(appendingRevision(to: document.package), undoManager: UndoManager())
        let newHead = try #require(document.head)
        #expect(newHead.id != oldHead.id)

        #expect(store.discardStale(acceptedHead: newHead.id) == [candidate])
        #expect(store.isEmpty)
        #expect(throws: Candidate.Failure.staleBase) {
            _ = try candidate.accept(acceptedHead: newHead.id)
        }
        #expect(document.activeEpisode == episode)
        #expect(document.activeEpisode?.shots[0].renderAssetDigest == fixture.renderDigest)
        #expect(document.package.media[fixture.renderDigest] == fixture.renderBytes)
    }

    @Test func refusedSceneReportCannotBecomeCandidateAndKeepsAcceptedShot() throws {
        let fixture = try FailureStateFixture.acceptedPackage()
        let document = StudioDocument(package: fixture.package)
        let head = try #require(document.head)
        let episode = try #require(document.activeEpisode)
        let scene = try FailureStateFixture.scene()
        let report = SceneValidator.validate(try Data(contentsOf: FailureStateFixture.badReplyURL), mode: .draft)
        #expect(!report.isPass)
        #expect(report.issues.first?.reason == .unknownKey)
        #expect(report.issues.first?.path == "shadow")

        #expect(throws: Candidate.Failure.validationFailed) {
            _ = try Candidate(shotID: episode.shots[0].id, baseRevisionID: head.id,
                              scene: scene, validation: report)
        }
        #expect(document.head?.id == head.id)
        #expect(document.activeEpisode == episode)
        #expect(document.activeEpisode?.shots[0].renderAssetDigest == fixture.renderDigest)
        #expect(document.package.media[fixture.renderDigest] == fixture.renderBytes)
    }

    @Test(.disabled("T029 pending (also needs T017): scene renderer and shot dispatch are not implemented; a prior accepted scene picture cannot be kept yet"))
    func failedSceneKeepsPriorAcceptedScenePicture() {
        Issue.record("Enable when T029 renders and dispatches scene shots.")
    }

    @Test(.disabled("T035 pending (also needs T017): ReviewSession/ReviewWorkspace scene generation wiring is not implemented; late app results cannot be exercised yet"))
    func lateSceneResultFromReviewSessionIsDropped() {
        Issue.record("Enable when T035 wires scene generation results into ReviewSession.")
    }

    /// Every closed refusal reason has its own EN and VI reason and recovery text, and the pane model
    /// surfaces refused, failed, cancelled and stale results without replacing the accepted scene.
    @Test func failureReasonsAreDistinctInEnglishAndVietnamese() async throws {
        var englishReasons = Set<String>()
        var vietnameseReasons = Set<String>()
        var englishRecoveries = Set<String>()
        var vietnameseRecoveries = Set<String>()
        for reason in SceneRefusalReason.allCases {
            let reasonText = reason.reasonText
            let recoveryText = reason.recoveryText
            #expect(!reasonText.en.isEmpty)
            #expect(!reasonText.vi.isEmpty)
            #expect(!recoveryText.en.isEmpty)
            #expect(!recoveryText.vi.isEmpty)
            #expect(reasonText.en != reasonText.vi)
            #expect(recoveryText.en != recoveryText.vi)
            englishReasons.insert(reasonText.en)
            vietnameseReasons.insert(reasonText.vi)
            englishRecoveries.insert(recoveryText.en)
            vietnameseRecoveries.insert(recoveryText.vi)
        }
        #expect(englishReasons.count == SceneRefusalReason.allCases.count)
        #expect(vietnameseReasons.count == SceneRefusalReason.allCases.count)
        #expect(englishRecoveries.count == SceneRefusalReason.allCases.count)
        #expect(vietnameseRecoveries.count == SceneRefusalReason.allCases.count)

        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        func approvedModel() -> SceneShotModel {
            let request = SceneApprovalRequest(route: route, identity: identity, shotID: UUID(), baseRevisionID: UUID(),
                                               style: .review, inputs: .init(shotBrief: "Review the Cam Flask."), context: .init())
            return SceneShotModel(approval: SceneApprovalBatch(approving: request))
        }
        let model = approvedModel()
        let acceptedScene = try FailureStateFixture.scene()
        _ = try model.present(.init(scene: acceptedScene, validation: .init()))
        _ = try model.accept(acceptedHead: model.baseRevisionID)
        #expect(model.acceptedScene == acceptedScene)
        #expect(model.failure == nil)

        let report = ValidationReport(issues: [
            .init(reason: .costOverBudget, path: "nodes[0]"),
            .init(reason: .deadlineExceeded, path: "nodes[1]", limit: 250),
        ])
        let refused = try model.present(.init(scene: acceptedScene, validation: report))
        #expect(refused == nil)
        #expect(model.failure == .refused(report.issues))
        #expect(model.acceptedScene == acceptedScene)
        #expect(model.previewScene == acceptedScene)
        #expect(model.candidate == nil)
        #expect(model.failure?.reasonText.en.contains(SceneRefusalReason.costOverBudget.reasonText.en) == true)
        #expect(model.failure?.reasonText.vi.contains(SceneRefusalReason.deadlineExceeded.reasonText.vi) == true)
        #expect(model.failure?.recoveryText.en.contains(SceneRefusalReason.deadlineExceeded.recoveryText.en) == true)
        #expect(model.failure?.recoveryText.vi.contains(SceneRefusalReason.costOverBudget.recoveryText.vi) == true)
        _ = SceneShotView(model: model, language: .en)
        _ = SceneShotView(model: model, language: .vi)

        struct Offline: Error {}
        let failedModel = approvedModel()
        let failedTask = try #require(failedModel.runCall(acceptedHead: failedModel.baseRevisionID, authorization: authorization) { _ in
            throw Offline()
        })
        await failedTask.value
        #expect(failedModel.failure == .failed)
        #expect(failedModel.previewScene == nil)
        #expect(failedModel.candidate == nil)
        #expect(failedModel.attempt.outcome == .failed)
        #expect(failedModel.failure?.recoveryText.en.isEmpty == false)
        #expect(failedModel.failure?.recoveryText.vi.isEmpty == false)

        let decodeModel = approvedModel()
        let decodeTask = try #require(decodeModel.runCall(acceptedHead: decodeModel.baseRevisionID, authorization: authorization) { _ in
            throw SceneDecodeError(reason: .textSource, path: "nodes[0].text")
        })
        await decodeTask.value
        #expect(decodeModel.failure == .refused([.init(reason: .textSource, path: "nodes[0].text")]))
        #expect(decodeModel.failure?.reasonText.vi.contains(SceneRefusalReason.textSource.reasonText.vi) == true)

        let cancelModel = approvedModel()
        let pending = try #require(cancelModel.runCall(acceptedHead: cancelModel.baseRevisionID, authorization: authorization) { operation in
            try await Task.sleep(for: .seconds(30))
            return (.init(scene: acceptedScene), .init(operationID: operation.operation.id, payload: acceptedScene.canonicalBytes))
        })
        cancelModel.cancel()
        await pending.value
        #expect(cancelModel.failure == .cancelled)
        #expect(cancelModel.phase == .empty)
        #expect(cancelModel.candidate == nil)
        #expect(cancelModel.attempt.outcome == .cancelled)

        let staleModel = SceneShotModel(shotID: UUID(), baseRevisionID: UUID(), style: .review)
        _ = try staleModel.present(.init(scene: acceptedScene, validation: .init()))
        #expect(staleModel.candidate != nil)
        #expect(throws: Candidate.Failure.staleBase) {
            _ = try staleModel.accept(acceptedHead: UUID())
        }
        #expect(staleModel.failure == .staleHead)
        #expect(staleModel.candidate == nil)
        #expect(staleModel.previewScene == nil)
        #expect(staleModel.acceptedScene == nil)
        #expect(staleModel.phase == .empty)
        #expect(staleModel.failure?.reasonText.en.isEmpty == false)
        #expect(staleModel.failure?.recoveryText.vi.isEmpty == false)
    }
}
