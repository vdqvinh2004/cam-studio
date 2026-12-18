import Foundation
import StudioCore
import StudioMedia
import StudioProviders
import Testing
@testable import CamStudio

private enum SceneFlowFixture {
    static let scenesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)
    static let root = scenesRoot.appending(path: "reference", directoryHint: .isDirectory)
    static let route = ProviderRoute(provider: .claude, capability: .text)!
    static let shotID = UUID()
    static let baseRevisionID = UUID()
    static let facts = ["It holds 500 mL.", "Bình chứa được 500 mL."]

    static func data(style: SceneStyle) throws -> Data {
        try Data(contentsOf: root.appending(path: "\(style.rawValue).json"))
    }

    static func context() throws -> SceneValidationContext {
        try JSONDecoder().decode(SceneValidationContext.self,
                                 from: Data(contentsOf: scenesRoot.appending(path: "context.json")))
    }

    static func request(style: SceneStyle, language: EditionLanguage) throws -> SceneApprovalRequest {
        let releaseStyle = try #require(StyleRelease.Style(rawValue: style.rawValue))
        let fact = language == .en ? facts[0] : facts[1]
        let inputs = SceneApprovalInputs(shotBrief: "Review the Cam Flask for \(language.rawValue).",
                                         approvedFacts: [fact], characterNames: [],
                                         permittedPoseExpressionIDs: [])
        return SceneApprovalRequest(route: route, shotID: shotID, baseRevisionID: baseRevisionID,
                                    style: releaseStyle, inputs: inputs)
    }
}

@Suite @MainActor struct SceneShotFlowTests {
    /// Stored replies stand in for the fixture provider: one reference scene per style, decoded by Core,
    /// approved once for up to three calls, accepted as a candidate, for both language editions.
    @Test(arguments: [SceneStyle.pixel, .flat, .motion, .review])
    func storedReplyFlowsThroughApprovalDraftCandidateAcceptForBothEditions(style: SceneStyle) throws {
        let data = try SceneFlowFixture.data(style: style)
        let scene = try SceneV1.decode(data)
        #expect(scene.style == style)
        #expect(!scene.nodes.isEmpty)
        #expect(scene.canonicalBytes.count <= SceneLimits.maxCanonicalBytes)
        #expect(try SceneV1.decode(scene.canonicalBytes) == scene)

        for language in [EditionLanguage.en, .vi] {
            let request = try SceneFlowFixture.request(style: style, language: language)
            #expect(request.callCap == 3)
            var batch = SceneApprovalBatch(approving: request)
            #expect(batch.callsRemaining == 3)

            // The fixture provider admits exactly the approved draft call and returns the stored reply.
            let draftClaimed = batch.claimCall(route: request.route, dataFingerprint: request.dataFingerprint, followUp: false)
            #expect(draftClaimed)
            let draft = try SceneV1.decode(data)
            #expect(draft == scene)

            let report = SceneValidator.validate(draft, context: try SceneFlowFixture.context(), mode: .draft)
            #expect(report.isPass, "\(String(describing: style)): \(report.issues)")
            let candidate = try Candidate(shotID: request.shotID, baseRevisionID: request.baseRevisionID,
                                          scene: draft, validation: report)
            #expect(candidate.sceneDigest == Asset.sha256(of: draft.canonicalBytes))

            // Both follow-ups share the same shown approval; the fourth call needs a new approval.
            let firstFollowUp = batch.claimCall(route: request.route, dataFingerprint: request.dataFingerprint, followUp: true)
            let secondFollowUp = batch.claimCall(route: request.route, dataFingerprint: request.dataFingerprint, followUp: true)
            #expect(firstFollowUp)
            #expect(secondFollowUp)
            #expect(batch.callsUsed == 3)
            let overCap = batch.claimCall(route: request.route, dataFingerprint: request.dataFingerprint, followUp: true)
            #expect(!overCap)

            let accepted = try candidate.accept(acceptedHead: request.baseRevisionID)
            #expect(accepted == scene)
            #expect(throws: Candidate.Failure.staleBase) {
                _ = try candidate.accept(acceptedHead: UUID())
            }
        }
    }

    @Test func approvalRefusesAnotherRouteAnotherVendorNewDataOrCancelledBatch() throws {
        let request = try SceneFlowFixture.request(style: .review, language: .en)
        let codex = try #require(ProviderRoute(provider: .codex, capability: .text))

        var vendorBatch = SceneApprovalBatch(approving: request)
        let vendorRefused = vendorBatch.claimCall(route: codex, dataFingerprint: request.dataFingerprint, followUp: false)
        #expect(!vendorRefused)
        #expect(vendorBatch.isClosed)

        var dataBatch = SceneApprovalBatch(approving: request)
        let dataRefused = dataBatch.claimCall(route: request.route, dataFingerprint: "new-data", followUp: false)
        #expect(!dataRefused)
        #expect(dataBatch.isClosed)

        var cancelled = SceneApprovalBatch(approving: request)
        cancelled.cancel()
        let cancelledRefused = cancelled.claimCall(route: request.route, dataFingerprint: request.dataFingerprint, followUp: false)
        #expect(!cancelledRefused)
        #expect(cancelled.callsUsed == 0)
    }

    @Test(arguments: [SceneStyle.pixel, .flat, .motion, .review])
    func referenceScenesPassDraftValidation(style: SceneStyle) throws {
        let report = SceneValidator.validate(try SceneFlowFixture.data(style: style),
                                             context: try SceneFlowFixture.context(), mode: .draft)
        #expect(report.isPass, "\(String(describing: style)): \(report.issues)")
    }

    @Test(.disabled("T029 pending (also needs T017): ShotRenderer scene dispatch and SceneRenderer are not implemented; styled frames cannot be exported yet"))
    func exportedSceneContainsStyledFramesInBothEditions() {
        Issue.record("Enable when T029 routes scene shots through the renderer and export.")
    }

    @Test(.disabled("T035 pending (also needs T017): ReviewSession/ReviewWorkspace scene generation, candidate acceptance and document commit are not wired yet"))
    func fixtureProviderFlowCommitsOnlyAfterAccept() {
        Issue.record("Enable when T035 wires the fixture-provider scene flow into the document.")
    }
}
