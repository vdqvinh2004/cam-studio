import CamKit
import CoreGraphics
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

    static func validScene() -> SceneV1 {
        SceneV1(style: .review, palette: ["#FFFFFF"],
                nodes: [SceneNode(id: "shape", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF")])
    }

    static func pixels(of image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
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

@Suite(.serialized) @MainActor struct SceneFailureStateTests {
    /// A held refused reply keeps the prior accepted picture and renders its findings, refusal reason and recovery;
    /// the accepted document and a real product-card fallback frame remain intact.
    @Test func refusedOrFailedSceneKeepsAcceptedPictureAndProductCardFallback() async throws {
        let fixture = try FailureStateFixture.acceptedPackage()
        let document = StudioDocument(package: fixture.package)
        let head = try #require(document.head)
        let episode = try #require(document.activeEpisode)
        let shot = episode.shots[0]
        #expect(shot.renderAssetDigest == fixture.renderDigest)

        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let request = SceneApprovalRequest(route: route, identity: identity, shotID: shot.id, baseRevisionID: head.id,
                                           style: .review, inputs: .init(shotBrief: "Review the Cam Flask."), context: .init())
        let batch = SceneApprovalBatch(approving: request)
        let previousScene = FailureStateFixture.validScene()
        let model = SceneShotModel(approval: batch, acceptedScene: previousScene)
        #expect(model.previewScene == previousScene)
        let lint = Finding(source: .lint, kind: .textOverflow, nodeID: "shape",
                           text: .init(en: "Title text is too wide.", vi: "Chữ tiêu đề quá rộng."))
        let held = HeldSceneDraft(.init(scene: previousScene, findings: [lint], validation: .init()))
        let pending = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            let draft = await held.fetch()
            return (draft, ProviderSceneReply(operationID: claim.operation.id, payload: Data(#"{"version":2}"#.utf8)))
        })
        await held.waitForEntry()
        #expect(model.phase == .loading)
        await held.release()
        await pending.value

        #expect(model.candidate == nil)
        #expect(model.acceptedScene == previousScene)
        #expect(model.previewScene == previousScene)
        #expect(model.phase == .ready)
        guard case let .refused(issues)? = model.failure else {
            Issue.record("Expected a refused failure state")
            return
        }
        #expect(issues.contains { $0.reason == .unsupportedVersion })
        let view = SceneShotView(model: model, language: .en)
        #expect(view.previewDescription == SceneDescription.describe(previousScene)[.en])
        #expect(view.findingRows.first?.identifier == "camstudio.sceneShot.finding.0")
        #expect(view.findingRows.first?.accessibilityLabel.contains("Title text is too wide.") == true)
        #expect(view.failureCard?.identifier == "camstudio.sceneShot.failure")
        #expect(view.failureCard?.accessibilityLabel.contains(SceneRefusalReason.unsupportedVersion.reasonText.en) == true)
        #expect(view.failureCard?.accessibilityLabel.contains(SceneRefusalReason.unsupportedVersion.recoveryText.en) == true)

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
        let pixels = FailureStateFixture.pixels(of: frame)
        var hasBackground = false
        var hasAccent = false
        var hasText = false
        for y in stride(from: 0, to: ShotRenderer.height, by: 4) {
            for x in stride(from: 0, to: ShotRenderer.width, by: 4) {
                let base = y * ShotRenderer.width * 4 + x * 4
                let r = Int(pixels[base]), g = Int(pixels[base + 1]), b = Int(pixels[base + 2])
                if abs(r - 23) < 8 && abs(g - 56) < 8 && abs(b - 79) < 8 { hasBackground = true }
                if r > 200 && g > 100 && g < 200 && b < 120 { hasAccent = true }
                if r > 200 && g > 200 && b > 200 { hasText = true }
            }
        }
        #expect(hasBackground)
        #expect(hasAccent)
        #expect(hasText)
    }

    /// A held reply whose base head changed is revoked, cannot replace the accepted picture or document cut,
    /// and renders the stale failure with the preserved picture accessible.
    @Test func staleOrLateSceneResultIsDropped() async throws {
        let fixture = try FailureStateFixture.acceptedPackage()
        let document = StudioDocument(package: fixture.package)
        let oldHead = try #require(document.head)
        let episode = try #require(document.activeEpisode)
        let shot = episode.shots[0]
        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let request = SceneApprovalRequest(route: route, identity: identity, shotID: shot.id, baseRevisionID: oldHead.id,
                                           style: .review, inputs: .init(shotBrief: "Review the Cam Flask."), context: .init())
        let batch = SceneApprovalBatch(approving: request)
        let previousScene = FailureStateFixture.validScene()
        let model = SceneShotModel(approval: batch, acceptedScene: previousScene)
        let held = HeldSceneDraft(.init(scene: previousScene, findings: [], validation: .init()))
        let pending = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            let draft = await held.fetch()
            return (draft, ProviderSceneReply(operationID: claim.operation.id, payload: draft.scene.canonicalBytes))
        })
        await held.waitForEntry()

        try document.accept(appendingRevision(to: document.package), undoManager: UndoManager())
        let newHead = try #require(document.head)
        #expect(newHead.id != oldHead.id)
        #expect(model.discardStale(acceptedHead: newHead.id).isEmpty)
        #expect(model.acceptedHead == newHead.id)
        #expect(model.failure == .staleHead)
        await held.release()
        await pending.value

        #expect(model.candidate == nil)
        #expect(model.acceptedScene == previousScene)
        #expect(model.previewScene == previousScene)
        #expect(model.failure == .staleHead)
        let view = SceneShotView(model: model, language: .en)
        #expect(view.previewDescription == SceneDescription.describe(previousScene)[.en])
        #expect(view.failureCard?.identifier == "camstudio.sceneShot.failure")
        #expect(view.failureCard?.accessibilityLabel.contains(SceneFailure.staleHead.reasonText.en) == true)
        #expect(view.failureCard?.accessibilityLabel.contains(SceneFailure.staleHead.recoveryText.en) == true)
        #expect(document.activeEpisode == episode)
        #expect(document.activeEpisode?.shots[0].renderAssetDigest == fixture.renderDigest)
        #expect(document.package.media[fixture.renderDigest] == fixture.renderBytes)
        #expect(throws: Candidate.Failure.staleBase) {
            _ = try Candidate(shotID: shot.id, baseRevisionID: oldHead.id, scene: previousScene,
                              validation: ValidationReport()).accept(acceptedHead: newHead.id)
        }
    }

    /// A scene reply that arrives after the document head changed is dropped from the real ReviewSession flow.
    @Test func lateSceneResultFromReviewSessionIsDropped() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try FailureStateFixture.acceptedPackage()
            let document = StudioDocument(package: fixture.package)
            let oldHead = try #require(document.head)
            let episode = try #require(document.activeEpisode)
            let shot = try #require(episode.shots.first)
            let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
            let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
            let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
            let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                      paidFallbackDisabled: true, cliIdentity: identity)
            let session = ReviewSession()
            let workspace = ReviewWorkspace()
            let proposal = try workspace.prepareScene(shotID: shot.id, via: route, identity: identity,
                                                      style: .review, in: document, session: session)
            let scene = FailureStateFixture.validScene()
            let gate = SceneReplyGate()
            let client = ReviewProviderClient(
                plan: { _, _, _, _, _ in .failure(.denied) },
                still: { _, _, _, _ in .failure(.denied) },
                sceneDraft: { _, _, _, _ in await gate.fetch() },
                sceneRepair: { _, _, _, _ in await gate.fetch() },
                sceneRevise: { _, _, _, _ in await gate.fetch() })
            let confirmed = session.confirmScene(proposal, in: document, client: client,
                                                 activity: ProviderActivity(),
                                                 authorize: { $0 == route ? authorization : nil })
            let job = try #require(confirmed)
            await gate.waitForEntry()
            #expect(session.sceneStatus == .running)
            try document.accept(appendingRevision(to: document.package), undoManager: UndoManager())
            let newHead = try #require(document.head)
            #expect(newHead.id != oldHead.id)
            await gate.deliver(.success(scene))
            await job.value
            #expect(session.sceneStatus == .stale)
            #expect(session.sceneCandidate == nil)
            #expect(document.head?.id == newHead.id)
            #expect(document.activeEpisode?.shots.first?.visual.template != .scene)
        }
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

        let unknownModel = approvedModel()
        let unknownTask = try #require(unknownModel.runCall(acceptedHead: unknownModel.baseRevisionID, authorization: authorization) { _ in
            throw ProviderFailure.unknownCompletion
        })
        await unknownTask.value
        #expect(unknownModel.failure == .failed)
        let unknownView = SceneShotView(model: unknownModel, language: .en)
        #expect(!unknownView.showsStuckCheck)
        #expect(unknownView.stuckCheckResultText == nil)
        #expect(unknownView.failureCard?.reason == SceneFailure.failed.reasonText.en)

        let blockedModel = approvedModel()
        let blockedTask = try #require(blockedModel.runCall(acceptedHead: blockedModel.baseRevisionID, authorization: authorization) { _ in
            throw ProviderFailure.ownershipUncertain
        })
        await blockedTask.value
        #expect(blockedModel.failure == .blocked)
        #expect(blockedModel.failure?.reasonText.en.isEmpty == false)
        #expect(blockedModel.failure?.reasonText.vi.isEmpty == false)
        #expect(blockedModel.failure?.recoveryText.en == "Check for Stuck Request to verify that the old provider process has stopped.")
        #expect(blockedModel.failure?.recoveryText.vi != blockedModel.failure?.recoveryText.en)
        blockedModel.recordStuckCheck(.blocked(.liveProcess))
        let blockedView = SceneShotView(model: blockedModel, language: .en)
        #expect(blockedView.showsStuckCheck)
        CamLanguage.$override.withValue(false) {
            #expect(blockedView.failureCard?.reason == blockedModel.failure?.reasonText.en)
            #expect(blockedView.stuckCheckButtonTitle == "Check for Stuck Request")
            #expect(blockedView.stuckCheckResultText?.contains("still running") == true)
        }
        CamLanguage.$override.withValue(true) {
            #expect(blockedView.failureCard?.reason == blockedModel.failure?.reasonText.vi)
            #expect(blockedView.stuckCheckButtonTitle == "Kiểm tra yêu cầu bị kẹt")
            #expect(blockedView.stuckCheckResultText?.isEmpty == false)
        }
        blockedModel.recordStuckCheck(.recovered)
        #expect(!blockedView.showsStuckCheck)
        #expect(blockedView.failureCard == nil)
        #expect(blockedView.stuckCheckResultText?.isEmpty == false)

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

private actor SceneReplyGate {
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var delivered: Result<SceneV1, ProviderFailure>?
    private var resultWaiters: [CheckedContinuation<Result<SceneV1, ProviderFailure>, Never>] = []

    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func fetch() async -> Result<SceneV1, ProviderFailure> {
        entered = true
        for waiter in entryWaiters { waiter.resume() }
        entryWaiters.removeAll()
        if let delivered { return delivered }
        return await withCheckedContinuation { resultWaiters.append($0) }
    }

    func deliver(_ result: Result<SceneV1, ProviderFailure>) {
        delivered = result
        for waiter in resultWaiters { waiter.resume(returning: result) }
        resultWaiters.removeAll()
    }
}
