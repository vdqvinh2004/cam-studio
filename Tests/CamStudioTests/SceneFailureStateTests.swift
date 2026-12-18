import Foundation
import StudioCore
import StudioMedia
import Testing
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

    @Test(.disabled("T044 pending: SceneShotView failure states and distinct EN/VI closed-refusal reason text and recovery actions are not implemented yet"))
    func failureReasonsAreDistinctInEnglishAndVietnamese() {
        Issue.record("Enable when T044 adds EN and VI failure reason and recovery strings.")
    }
}
