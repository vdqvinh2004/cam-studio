import CoreGraphics
import Foundation
import StudioCore
@testable import StudioMedia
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
            #expect(batch.callsUsed == 0)
            draftClaim.consent.reportSpawned()
            #expect(batch.callsUsed == 1)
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
            #expect(batch.recordReply(draftReply, lint: [lint])?.validation.isPass == true)
            let revise = try #require(SceneFlowFixture.claim(copy, request))
            #expect(revise.operation.purpose == .sceneRevise && !revise.operation.prompt.contains(marker))
            #expect(revise.consent.consume(for: revise.operation, executable: executable))
            revise.consent.reportSpawned()
            #expect(batch.recordReply(draftReply, lint: [lint]) == nil)

            let invalid = ProviderSceneReply(operationID: revise.operation.id, payload: Data(#"{"version":2}"#.utf8))
            #expect(copy.recordReply(invalid)?.validation.isPass == false)
            let repair = try #require(SceneFlowFixture.claim(batch, request))
            #expect(repair.operation.purpose == .sceneRepair && repair.operation.prompt.contains("unsupportedVersion"))
            #expect(repair.consent.consume(for: repair.operation, executable: executable))
            repair.consent.reportSpawned()
            #expect(batch.callsUsed == 3 && copy.callsUsed == 3)
            #expect(copy.recordReply(.init(operationID: repair.operation.id, payload: data), lint: [lint])?.validation.isPass == true)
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

    @Test func exportedSceneContainsStyledFramesInBothEditions() async throws {
        let package = try exportFixturePackage()
        var episode = try #require(package.episodes.values.first)
        let fact = try #require(episode.brief.facts.first)
        let scene = SceneV1(style: .review, palette: ["#101010", "#F0F0F0"], nodes: [
            .init(id: "bg", kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "p0", bottom: "p1"),
            .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
            .init(id: "fact", kind: .text, x: 0.5, y: 0.4, slot: .fact(fact.id.uuidString),
                  size: 0.05, color: "#FFFFFF", align: .center),
            .init(id: "motion", kind: .rect, anim: [.init(prop: "x", keys: [
                .init(t: 0, value: .number(0.1)), .init(t: 1, value: .number(0.6)),
            ], ease: .inOut)], x: 0.1, y: 0.6, w: 0.2, h: 0.1, fill: "#E08020"),
        ], camera: [
            .init(t: 0, scale: 1, x: 0, y: 0, ease: .inOut),
            .init(t: 1, scale: 1.05, x: 0.02, y: -0.01, ease: .inOut),
        ])
        let first = try #require(episode.shots.first)
        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                keyframes: scene.cameraKeyframes(frameCount: first.range.end - first.range.start))
        var shots = episode.shots
        shots[0] = Shot(id: first.id, range: first.range, visual: visual)
        episode = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                          shots: shots, editions: episode.editions)
        let assets = try package.graph.assets.map { asset in
            try MediaAdmission.admit(asset, bytes: try #require(package.media[asset.digest]))
        }
        let facts = [fact.id.uuidString: fact.text]
        let english = try ShotRenderer.prepare(shots[0], productName: episode.brief.productName,
                                               assets: assets, mode: .photoAndNative,
                                               language: .en, facts: facts)
        let vietnamese = try ShotRenderer.prepare(shots[0], productName: episode.brief.productName,
                                                  assets: assets, mode: .photoAndNative,
                                                  language: .vi, facts: facts)
        let enStart = try sceneFlowPixels(english.frame(at: shots[0].range.start))
        let enEnd = try sceneFlowPixels(english.frame(at: shots[0].range.end - 1))
        let viStart = try sceneFlowPixels(vietnamese.frame(at: shots[0].range.start))
        #expect(enStart != enEnd)
        #expect(enStart != viStart)

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for language in [EditionLanguage.en, .vi] {
            let result = try await ReviewExport.export(episode, language: language, assets: assets,
                                                       approvedFacts: episode.brief.facts,
                                                       to: root, folderName: "Scene-\(language.rawValue)",
                                                       mode: .photoAndNative,
                                                       frameCount: ExportFixtureSupport.shortFrameCount)
            #expect(result.frameCount == ExportFixtureSupport.shortFrameCount)
            #expect(try !Data(contentsOf: result.movie).isEmpty)
        }
    }

    /// T035/T052: the fixture provider runs through ReviewSession/ReviewWorkspace scene approval, validation,
    /// lint findings, optional follow-up inside the approved three-call batch, and candidate acceptance that commits
    /// one new revision only when accepted.
    @Test func fixtureProviderFlowCommitsOnlyAfterAccept() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let package = try exportFixturePackage()
            let document = StudioDocument(package: package)
            let base = try #require(document.head)
            let episode = try #require(document.activeEpisode)
            let shot = try #require(episode.shots.first)
            let workspace = ReviewWorkspace()
            let session = ReviewSession()
            let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
            let identity = ProviderCLIIdentity(executable: try SceneFlowFixture.executable(), version: "1.2.3")
            let proposal = try workspace.prepareScene(shotID: shot.id, via: route, identity: identity,
                                                      style: .review, in: document, session: session)
            #expect(workspace.sceneShotID == shot.id)
            #expect(workspace.sceneStyle == .review)
            #expect(proposal.request.baseRevisionID == base.id)
            #expect(proposal.request.shotID == shot.id)
            #expect(proposal.request.callCap == 3)

            let scene = SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                                background: .init(top: "p0", bottom: "p0"),
                                nodes: [
                                    .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                                    .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                                          size: 0.08, color: "p0", align: .center, weight: .bold),
                                ])
            let revised = SceneV1(style: .review, palette: scene.palette,
                                  background: scene.background,
                                  nodes: [
                                    .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                                    .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                                          size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
                                  ])
            let report = SceneValidator.validate(scene, context: proposal.request.context, mode: .draft)
            #expect(report.isPass)
            final class Recorder: @unchecked Sendable {
                private let lock = NSLock()
                private var values: [ProviderPurpose] = []
                func add(_ purpose: ProviderPurpose) { lock.lock(); values.append(purpose); lock.unlock() }
                var purposes: [ProviderPurpose] { lock.lock(); defer { lock.unlock() }; return values }
            }
            let recorder = Recorder()
            let request = proposal.request
            let authorization = SceneFlowFixture.authorization(request)
            let client = ReviewProviderClient(
                plan: { _, _, _, _, _ in .failure(.denied) },
                still: { _, _, _, _ in .failure(.denied) },
                sceneDraft: { operation, batch, auth, _ in
                    recorder.add(operation.purpose)
                    guard batch.descriptor.draftOperation.id == operation.id, auth == authorization else {
                        return .failure(.denied)
                    }
                    return .success(scene)
                },
                sceneRepair: { operation, _, _, _ in
                    recorder.add(operation.purpose)
                    return .success(scene)
                },
                sceneRevise: { operation, _, _, _ in
                    recorder.add(operation.purpose)
                    return .success(revised)
                })
            let confirmed = session.confirmScene(proposal, in: document, client: client,
                                                 activity: ProviderActivity(),
                                                 authorize: { $0 == route ? authorization : nil })
            let job = try #require(confirmed)
            await job.value
            #expect(recorder.purposes == [.sceneDraft])
            #expect(session.sceneStatus == .ready)
            #expect(session.sceneCallsUsed == 1)
            let firstCandidate = try #require(session.sceneCandidate)
            #expect(firstCandidate.scene == scene)
            #expect(!firstCandidate.findings.isEmpty)
            #expect(firstCandidate.findings.contains { $0.source == .lint && $0.kind == .contrast })
            #expect(session.sceneFollowUpKind == .revise)
            #expect(session.canFollowUpScene)

            let repair = session.confirmSceneFollowUp(proposal, kind: .sceneRepair, previousScene: "{}",
                                                      in: document, client: client, activity: ProviderActivity(),
                                                      authorize: { $0 == route ? authorization : nil })
            let repairJob = try #require(repair)
            await repairJob.value
            #expect(session.sceneCallsUsed == 2)
            #expect(session.sceneFollowUpKind == .revise)
            let revise = session.followUpScene(proposal, in: document, client: client, activity: ProviderActivity(),
                                               authorize: { $0 == route ? authorization : nil })
            let reviseJob = try #require(revise)
            await reviseJob.value
            #expect(recorder.purposes == [.sceneDraft, .sceneRepair, .sceneRevise])
            #expect(session.sceneCallsUsed == 3)
            #expect(session.sceneStatus == .ready)
            #expect(session.sceneFollowUpKind == nil)
            #expect(!session.canFollowUpScene)
            let noFourth = session.followUpScene(proposal, in: document, client: client, activity: ProviderActivity(),
                                                 authorize: { $0 == route ? authorization : nil })
            #expect(noFourth == nil)
            let candidate = try #require(session.sceneCandidate)
            #expect(candidate.scene == revised)
            #expect(candidate.findings.isEmpty)
            #expect(candidate.shotID == shot.id)
            #expect(candidate.baseRevisionID == base.id)
            #expect(candidate.validation.isPass)
            #expect(document.head?.id == base.id)
            #expect(document.activeEpisode?.shots.first?.visual.template != .scene)

            let undo = UndoManager()
            let acceptTask = session.acceptSceneCandidate(candidate, in: document, undo: undo,
                                                           activity: ProviderActivity())
            let accept = try #require(acceptTask)
            await accept.value
            #expect(session.sceneStatus == .accepted)
            #expect(session.sceneCandidate == nil)
            let newHead = try #require(document.head)
            #expect(newHead.id != base.id)
            #expect(newHead.parentID == base.id)
            let acceptedEpisode = try #require(document.activeEpisode)
            let acceptedShot = try #require(acceptedEpisode.shots.first)
            #expect(acceptedShot.visual.template == .scene)
            let layers = acceptedShot.visual.layers
            #expect(layers.contains { if case let .scene(value) = $0 { value == revised } else { false } })
            let digest = try #require(acceptedShot.renderAssetDigest)
            let bytes = try #require(document.package.media[digest])
            #expect(Asset.sha256(of: bytes) == digest)
            #expect(document.package.graph.assets.contains { $0.digest == digest && $0.kind == .shotRender })
        }
    }
}

private func sceneFlowPixels(_ image: CGImage) throws -> Data {
    try #require(image.dataProvider?.data as Data?)
}
