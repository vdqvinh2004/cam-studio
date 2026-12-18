import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import StudioProviders
@testable import CamStudio

private enum SceneFlowFixture {
    static let scenesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes", directoryHint: .isDirectory)
    static let root = scenesRoot.appending(path: "reference", directoryHint: .isDirectory)
    static let route = ProviderRoute(provider: .claude, capability: .scene)!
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
        let identity = ProviderCLIIdentity(executable: try executable(), version: "1.2.3")
        return SceneApprovalRequest(route: route, identity: identity, shotID: shotID, baseRevisionID: baseRevisionID,
                                    style: releaseStyle, inputs: inputs, context: try context())
    }

    static func executable() throws -> ExecutableIdentity {
        try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
    }

    static func authorization(_ request: SceneApprovalRequest, route: ProviderRoute? = nil,
                              identity: ProviderCLIIdentity? = nil, enabled: Bool = true) -> ProviderAuthorization {
        ProviderAuthorization(route: route ?? request.route, termsRead: true, enabled: enabled,
                              paidFallbackDisabled: true, cliIdentity: identity ?? request.identity)
    }

    static func claim(_ batch: SceneApprovalBatch, _ request: SceneApprovalRequest) -> SceneApprovalBatch.Claim? {
        batch.claimCall(shotID: request.shotID, baseRevisionID: request.baseRevisionID, authorization: authorization(request))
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
            let batch = SceneApprovalBatch(approving: request)
            let copy = SceneApprovalBatch(approving: request)
            #expect(batch.callsRemaining == 3)

            // The fixture provider admits exactly the approved draft call and returns the stored reply.
            let draftClaim = try #require(SceneFlowFixture.claim(batch, request))
            #expect(draftClaim.operation.purpose == .sceneDraft)
            #expect(draftClaim.operation.prompt.contains(request.inputs.approvedFacts[0]))
            #expect(draftClaim.operation.attachmentDigests.isEmpty)
            let executable = try SceneFlowFixture.executable()
            #expect(draftClaim.consent.consume(for: draftClaim.operation, executable: executable))
            #expect(SceneFlowFixture.claim(copy, request) == nil)
            let draft = try SceneV1.decode(data)
            #expect(draft == scene)

            let report = SceneValidator.validate(draft, context: try SceneFlowFixture.context(), mode: .draft)
            #expect(report.isPass, "\(String(describing: style)): \(report.issues)")
            let candidate = try Candidate(shotID: request.shotID, baseRevisionID: request.baseRevisionID,
                                          scene: draft, validation: report)
            #expect(candidate.sceneDigest == Asset.sha256(of: draft.canonicalBytes))

            // Known lint targets may authorize one revision; no supplied prose leaves the app.
            let marker = "new unapproved project data"
            let lint = Finding(source: .lint, kind: .margin, nodeID: try #require(draft.nodes.first?.id),
                               text: .init(en: marker, vi: marker))
            let draftReply = ProviderSceneReply(operationID: draftClaim.operation.id, payload: data)
            #expect(batch.recordReply(draftReply, lint: [lint]))
            let revise = try #require(SceneFlowFixture.claim(copy, request))
            #expect(revise.operation.purpose == .sceneRevise && !revise.operation.prompt.contains(marker))
            #expect(revise.consent.consume(for: revise.operation, executable: executable))
            #expect(!batch.recordReply(draftReply, lint: [lint]))

            let invalid = ProviderSceneReply(operationID: revise.operation.id, payload: Data(#"{"version":2}"#.utf8))
            #expect(copy.recordReply(invalid))
            let repair = try #require(SceneFlowFixture.claim(batch, request))
            #expect(repair.operation.purpose == .sceneRepair && repair.operation.prompt.contains("unsupportedVersion"))
            #expect(repair.consent.consume(for: repair.operation, executable: executable))
            #expect(batch.callsUsed == 3 && copy.callsUsed == 3)
            #expect(copy.recordReply(.init(operationID: repair.operation.id, payload: data), lint: [lint]))
            #expect(SceneFlowFixture.claim(batch, request) == nil)

            let accepted = try candidate.accept(acceptedHead: request.baseRevisionID)
            #expect(accepted == scene)
            #expect(throws: Candidate.Failure.staleBase) {
                _ = try candidate.accept(acceptedHead: UUID())
            }
        }
    }

    @Test func changedRouteCLIShotHeadOrSettingsCloseBatch() throws {
        let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
        let alternate = ProviderCLIIdentity(executable: try SceneFlowFixture.executable(), version: "1.2.4")
        for change in ["route", "cli", "shot", "head", "settings"] {
            let request = try SceneFlowFixture.request(style: .review, language: .en)
            let batch = SceneApprovalBatch(approving: request)
            let authorization = SceneFlowFixture.authorization(request, route: change == "route" ? route : nil,
                                                                 identity: change == "cli" ? alternate : nil, enabled: change != "settings")
            #expect(batch.claimCall(shotID: change == "shot" ? UUID() : request.shotID,
                                    baseRevisionID: change == "head" ? UUID() : request.baseRevisionID,
                                    authorization: authorization) == nil)
            #expect(batch.isClosed && batch.callsUsed == 0)
            #expect(SceneFlowFixture.claim(batch, request) == nil)
        }
    }

    @Test func simultaneousClaimsShareOneSlotAndCancellationRevokesAnOutstandingClaim() async throws {
        let request = try SceneFlowFixture.request(style: .review, language: .en)
        let batch = SceneApprovalBatch(approving: request)
        let alias = SceneApprovalBatch(approving: request)
        let authorization = SceneFlowFixture.authorization(request)
        let contenders = await withTaskGroup(of: SceneApprovalBatch.Claim?.self) { group in
            for copy in [batch, alias] {
                group.addTask { copy.claimCall(shotID: request.shotID, baseRevisionID: request.baseRevisionID, authorization: authorization) }
            }
            var claims: [SceneApprovalBatch.Claim] = []
            for await claim in group { if let claim { claims.append(claim) } }
            return claims
        }
        try #require(contenders.count == 1)
        let claim = contenders[0]
        let op = claim.operation
        let executable = try SceneFlowFixture.executable()
        let changed = ProviderOperation(id: op.id, baseRevisionID: op.baseRevisionID, route: op.route, purpose: op.purpose,
                                        prompt: op.prompt + "new data", attachmentDigests: ["new attachment"])
        #expect(!claim.consent.consume(for: changed, executable: executable))
        alias.cancel()
        #expect(batch.isClosed)
        #expect(!claim.consent.consume(for: op, executable: executable))
        #expect(batch.callsUsed == 0 && SceneFlowFixture.claim(batch, request) == nil)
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
